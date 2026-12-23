# Core X in-guest baseline collector (runs inside the verification VM only).
# Downloads nothing; gathers real counters and POSTs JSON to the host listener at 10.0.2.2:18080.

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
$server = 'http://10.0.2.2:18080'

function Send-Report([string]$Phase, [hashtable]$Data) {
    $json = $Data | ConvertTo-Json -Depth 6 -Compress
    for ($attempt = 0; $attempt -lt 10; $attempt++) {
        try {
            Invoke-RestMethod -Uri "$server/report?phase=$Phase" -Method Post -Body $json -ContentType 'application/json' -TimeoutSec 20 | Out-Null
            return $true
        } catch {
            Start-Sleep -Seconds 5
        }
    }
    return $false
}

function Get-Snapshot([string]$Phase) {
    $os = Get-CimInstance Win32_OperatingSystem
    $totalMB = [math]::Round($os.TotalVisibleMemorySize / 1024, 1)
    $freeMB = [math]::Round($os.FreePhysicalMemory / 1024, 1)
    $procs = @(Get-Process | Sort-Object WorkingSet64 -Descending)
    $svcAll = @(Get-Service)
    $svcRunning = @($svcAll | Where-Object { $_.Status -eq 'Running' })
    $cpu = Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'"
    $mem = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory
    $psDrive = Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':')) -ErrorAction SilentlyContinue
    $diskUsedMB = if ($psDrive) { [math]::Round($psDrive.Used / 1MB, 1) } else { $null }
    $diskFreeMB = if ($psDrive) { [math]::Round($psDrive.Free / 1MB, 1) } else { $null }
    $diskTotalMB = if ($psDrive) { [math]::Round(($psDrive.Used + $psDrive.Free) / 1MB, 1) } else { $null }

    $defender = @{ error = 'unavailable' }
    try {
        $mp = Get-MpComputerStatus
        $defender = @{
            antivirusEnabled      = [bool]$mp.AntivirusEnabled
            realtimeEnabled       = [bool]$mp.RealTimeProtectionEnabled
            antispywareEnabled    = [bool]$mp.AntispywareEnabled
            tamperProtected       = [bool]$mp.IsTamperProtected
        }
    } catch { $defender = @{ error = $_.Exception.Message } }

    $firewall = @(Get-NetFirewallProfile | ForEach-Object { @{ name = $_.Name; enabled = [bool]$_.Enabled } })
    $appx = @(Get-AppxProvisionedPackage -Online | ForEach-Object { $_.DisplayName })
    $caps = @(Get-WindowsCapability -Online | Where-Object { $_.State -eq 'Installed' } | ForEach-Object { $_.Name })
    $features = @(Get-WindowsOptionalFeature -Online | Where-Object { $_.State -eq 'Enabled' } | ForEach-Object { $_.FeatureName })

    return @{
        phase                 = $Phase
        timestamp             = (Get-Date).ToString('o')
        os                    = @{
            caption       = $os.Caption
            version       = $os.Version
            build         = $os.BuildNumber
            arch          = $os.OSArchitecture
            totalRAM_MB   = $totalMB
            freeRAM_MB    = $freeMB
            usedRAM_MB    = [math]::Round($totalMB - $freeMB, 1)
            commitLimit_MB = [math]::Round($os.TotalVirtualMemorySize / 1024, 1)
            commitFree_MB = [math]::Round($os.FreeVirtualMemory / 1024, 1)
            uptimeSec     = [int]((Get-Date) - $os.LastBootUpTime).TotalSeconds
            diskUsedMB    = $diskUsedMB
            diskFreeMB    = $diskFreeMB
            diskTotalMB   = $diskTotalMB
        }
        cpuLoadPercent        = if ($cpu) { [int]$cpu.PercentProcessorTime } else { $null }
        availableMBytes       = if ($mem) { [int]$mem.AvailableMBytes } else { $null }
        processCount          = $procs.Count
        topProcesses          = @($procs | Select-Object -First 12 | ForEach-Object {
                @{ name = $_.ProcessName; pid = $_.Id; wsMB = [math]::Round($_.WorkingSet64 / 1MB, 1) }
            })
        serviceCount          = $svcAll.Count
        runningServiceCount   = $svcRunning.Count
        runningServices       = @($svcRunning | ForEach-Object { $_.Name } | Sort-Object)
        defender              = $defender
        firewall              = $firewall
        provisionedAppx       = $appx
        installedCapabilities = $caps
        enabledFeatures       = $features
    }
}

# First snapshot shortly after the desktop appears, second one after 10 minutes of idle.
Start-Sleep -Seconds 30
[void](Send-Report 'boot' (Get-Snapshot 'boot'))

Start-Sleep -Seconds 600
[void](Send-Report 'idle10m' (Get-Snapshot 'idle10m'))
