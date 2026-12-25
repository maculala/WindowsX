# Core X M0 memory attribution collector. Runs inside the guest VM, PowerShell 5.1 compatible.
# ASCII only. Produces one JSON snapshot: GetPerformanceInfo, processes, svchost -> services,
# normalized per-user service names, kernel pool counters, driver pool usage, VBS/HVCI,
# SvcHostSplitThresholdInKB and MemoryCompression.
# Usage (guest):
#   powershell -NoProfile -ExecutionPolicy Bypass -File C:\path\measure-memory.ps1 -Name c80
#   powershell -NoProfile -ExecutionPolicy Bypass -Command "iex((iwr http://10.0.2.2:18080/measure-memory.ps1 -UseBasicParsing).Content)"
[CmdletBinding()]
param(
    [string]$Name = 'idle',
    [string]$OutFile = '',
    [string]$PostUrl = 'http://10.0.2.2:18080/report?name=',
    [switch]$NoPost,
    [switch]$NoElevate,
    [string]$Note = ''
)
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$script:errors = New-Object System.Collections.ArrayList

# Self-elevate when launched from a non-elevated shell (needed for Get-MMAgent, bcdedit, Secure Boot).
if (-not $NoElevate) {
    $curPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $curPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and $PSCommandPath) {
        $argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Name "' + $Name + '" -NoElevate'
        if ($OutFile) { $argLine += ' -OutFile "' + $OutFile + '"' }
        if ($NoPost) { $argLine += ' -NoPost' }
        if ($Note) { $argLine += ' -Note "' + ($Note -replace '"', '') + '"' }
        try {
            Start-Process -FilePath 'powershell.exe' -ArgumentList $argLine -Verb RunAs
        } catch {
            Write-Output ("elevation-failed: " + $_.Exception.Message)
        }
        return
    }
}

function Add-Err([string]$where, [string]$msg) {
    [void]$script:errors.Add([ordered]@{ where = $where; message = $msg })
}
function Try-Get([scriptblock]$block, [string]$where, $fallback = $null) {
    try { return (& $block) } catch { Add-Err $where $_.Exception.Message; return $fallback }
}
function Reg-Val([string]$path, [string]$name) {
    try {
        $item = Get-ItemProperty -LiteralPath $path -Name $name -ErrorAction Stop
        return $item.$name
    } catch { return $null }
}
function Base-ServiceName([string]$n) {
    if ($n -match '^(.+)_([0-9a-fA-F]{4,12})$') { return $Matches[1] }
    return $n
}
function Prop-Bag($obj, [string[]]$names) {
    $bag = [ordered]@{}
    if ($null -eq $obj) { return $bag }
    foreach ($n in $names) {
        try { $bag[$n] = $obj.$n } catch { $bag[$n] = $null }
    }
    return $bag
}

$collectedLocal = (Get-Date).ToString('o')
$collectedUtc = (Get-Date).ToUniversalTime().ToString('o')

# ---- GetPerformanceInfo (psapi) ----
if (-not ('CoreXM0.Native' -as [type])) {
    $typeCode = @'
using System;
using System.Runtime.InteropServices;
namespace CoreXM0 {
  [StructLayout(LayoutKind.Sequential)]
  public struct PERFORMANCE_INFORMATION {
    public uint cb;
    public UIntPtr CommitTotal;
    public UIntPtr CommitLimit;
    public UIntPtr CommitPeak;
    public UIntPtr PhysicalTotal;
    public UIntPtr PhysicalAvailable;
    public UIntPtr SystemCache;
    public UIntPtr KernelTotal;
    public UIntPtr KernelPaged;
    public UIntPtr KernelNonpaged;
    public UIntPtr PageSize;
    public uint HandleCount;
    public uint ProcessCount;
    public uint ThreadCount;
  }
  public static class Native {
    [DllImport("psapi.dll", SetLastError = true)]
    public static extern bool GetPerformanceInfo(out PERFORMANCE_INFORMATION pi, uint cb);
    [DllImport("kernel32.dll")]
    public static extern bool GetFirmwareType(out uint firmwareType);
  }
}
'@
    try { Add-Type -TypeDefinition $typeCode -ErrorAction Stop } catch { Add-Err 'addType' $_.Exception.Message }
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
$isElevated = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$selfProc = Get-Process -Id $PID -ErrorAction SilentlyContinue
$selfWsBytes = $null
if ($selfProc) { try { $selfWsBytes = [int64]$selfProc.WorkingSet64 } catch { } }

$performanceInfo = Try-Get {
    $pi = New-Object CoreXM0.PERFORMANCE_INFORMATION
    $pi.cb = [uint32][Runtime.InteropServices.Marshal]::SizeOf([type][CoreXM0.PERFORMANCE_INFORMATION])
    $ok = [CoreXM0.Native]::GetPerformanceInfo([ref]$pi, $pi.cb)
    if (-not $ok) { throw ('GetPerformanceInfo failed, win32=' + [Runtime.InteropServices.Marshal]::GetLastWin32Error()) }
    $page = [uint64]$pi.PageSize.ToUInt64()
    $totalPages = [uint64]$pi.PhysicalTotal.ToUInt64()
    $availPages = [uint64]$pi.PhysicalAvailable.ToUInt64()
    $usedPages = $totalPages - $availPages
    [ordered]@{
        pageSizeBytes            = $page
        physicalTotalPages       = $totalPages
        physicalAvailablePages   = $availPages
        usedPages                = $usedPages
        physicalTotalBytes       = $totalPages * $page
        physicalAvailableBytes   = $availPages * $page
        usedBytes                = $usedPages * $page
        physicalTotalMB          = [math]::Round(($totalPages * $page) / 1MB, 2)
        physicalAvailableMB      = [math]::Round(($availPages * $page) / 1MB, 2)
        usedMB                   = [math]::Round(($usedPages * $page) / 1MB, 2)
        commitTotalPages         = [uint64]$pi.CommitTotal.ToUInt64()
        commitLimitPages         = [uint64]$pi.CommitLimit.ToUInt64()
        commitPeakPages          = [uint64]$pi.CommitPeak.ToUInt64()
        commitTotalBytes         = ([uint64]$pi.CommitTotal.ToUInt64()) * $page
        commitLimitBytes         = ([uint64]$pi.CommitLimit.ToUInt64()) * $page
        commitPeakBytes          = ([uint64]$pi.CommitPeak.ToUInt64()) * $page
        commitTotalMB            = [math]::Round((([uint64]$pi.CommitTotal.ToUInt64()) * $page) / 1MB, 2)
        commitLimitMB            = [math]::Round((([uint64]$pi.CommitLimit.ToUInt64()) * $page) / 1MB, 2)
        systemCachePages         = [uint64]$pi.SystemCache.ToUInt64()
        systemCacheBytes         = ([uint64]$pi.SystemCache.ToUInt64()) * $page
        systemCacheMB            = [math]::Round((([uint64]$pi.SystemCache.ToUInt64()) * $page) / 1MB, 2)
        kernelTotalPages         = [uint64]$pi.KernelTotal.ToUInt64()
        kernelPagedPages         = [uint64]$pi.KernelPaged.ToUInt64()
        kernelNonpagedPages      = [uint64]$pi.KernelNonpaged.ToUInt64()
        kernelTotalBytes         = ([uint64]$pi.KernelTotal.ToUInt64()) * $page
        kernelPagedBytes         = ([uint64]$pi.KernelPaged.ToUInt64()) * $page
        kernelNonpagedBytes      = ([uint64]$pi.KernelNonpaged.ToUInt64()) * $page
        kernelTotalMB            = [math]::Round((([uint64]$pi.KernelTotal.ToUInt64()) * $page) / 1MB, 2)
        kernelPagedMB            = [math]::Round((([uint64]$pi.KernelPaged.ToUInt64()) * $page) / 1MB, 2)
        kernelNonpagedMB         = [math]::Round((([uint64]$pi.KernelNonpaged.ToUInt64()) * $page) / 1MB, 2)
        handleCount              = [int]$pi.HandleCount
        processCount             = [int]$pi.ProcessCount
        threadCount              = [int]$pi.ThreadCount
        collectorSelfWorkingSetBytesAtSample = $selfWsBytes
        usedExcludingCollectorSelfMB = if ($null -ne $selfWsBytes) { [math]::Round((($usedPages * $page) - $selfWsBytes) / 1MB, 2) } else { $null }
        note                     = 'GetPerformanceInfo is sampled before CIM/WMI queries; collectorSelfWorkingSet is the measurement PowerShell process at sample time'
    }
} 'performanceInfo'

# ---- OS / firmware ----
$os = Try-Get { Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop } 'os'
$osInfo = [ordered]@{}
if ($os) {
    $uptimeSec = $null
    try { $uptimeSec = [int]((Get-Date) - $os.LastBootUpTime).TotalSeconds } catch { }
    $osInfo = [ordered]@{
        caption                = [string]$os.Caption
        version                = [string]$os.Version
        buildNumber            = [string]$os.BuildNumber
        architecture           = [string]$os.OSArchitecture
        totalVisibleMemoryMB   = [math]::Round($os.TotalVisibleMemorySize / 1024, 2)
        freePhysicalMemoryMB   = [math]::Round($os.FreePhysicalMemory / 1024, 2)
        totalVirtualMemoryMB   = [math]::Round($os.TotalVirtualMemorySize / 1024, 2)
        freeVirtualMemoryMB    = [math]::Round($os.FreeVirtualMemory / 1024, 2)
        lastBootUpTime         = [string]$os.LastBootUpTime
        installDate            = [string]$os.InstallDate
        uptimeSeconds          = $uptimeSec
    }
}
$cs = Try-Get { Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop } 'computerSystem'
$csInfo = [ordered]@{}
if ($cs) {
    $csInfo = [ordered]@{
        manufacturer              = [string]$cs.Manufacturer
        model                     = [string]$cs.Model
        totalPhysicalMemoryBytes  = [uint64]$cs.TotalPhysicalMemory
        totalPhysicalMemoryMB     = [math]::Round($cs.TotalPhysicalMemory / 1MB, 2)
        logicalProcessors         = [int]$cs.NumberOfLogicalProcessors
        hypervisorPresent         = [bool]$cs.HypervisorPresent
    }
}
$peFirmware = Reg-Val 'HKLM:\SYSTEM\CurrentControlSet\Control' 'PEFirmwareType'
$fwApi = $null
try { [uint32]$ft = 0; if ([CoreXM0.Native]::GetFirmwareType([ref]$ft)) { $fwApi = [int]$ft } } catch { }
$fwEnv = $env:firmware_type
$firmwareName = 'unknown'
$firmwareSource = 'none'
if ($fwApi -eq 1) { $firmwareName = 'BIOS'; $firmwareSource = 'GetFirmwareType' }
elseif ($fwApi -eq 2) { $firmwareName = 'UEFI'; $firmwareSource = 'GetFirmwareType' }
elseif ($peFirmware -eq 1) { $firmwareName = 'BIOS'; $firmwareSource = 'PEFirmwareType' }
elseif ($peFirmware -eq 2) { $firmwareName = 'UEFI'; $firmwareSource = 'PEFirmwareType' }
elseif ($fwEnv) {
    if ([string]$fwEnv -match 'UEFI') { $firmwareName = 'UEFI' } elseif ([string]$fwEnv -match 'BIOS') { $firmwareName = 'BIOS' }
    $firmwareSource = 'env:firmware_type'
}
$secureBoot = $null
$secureBootSource = 'none'
try { $secureBoot = [bool](Confirm-SecureBootUEFI -ErrorAction Stop); $secureBootSource = 'Confirm-SecureBootUEFI' } catch {
    $sbReg = Reg-Val 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' 'UEFISecureBootEnabled'
    if ($null -ne $sbReg) { $secureBoot = [bool]$sbReg; $secureBootSource = 'registry' }
}
$firmware = [ordered]@{
    peFirmwareType    = $peFirmware
    firmware          = $firmwareName
    firmwareSource    = $firmwareSource
    firmwareEnv       = $fwEnv
    secureBoot        = $secureBoot
    secureBootSource  = $secureBootSource
}

# ---- Memory counters (perf raw) ----
$memRaw = Try-Get { Get-CimInstance -ClassName Win32_PerfRawData_PerfOS_Memory -ErrorAction Stop } 'memoryCounters'
$memCtr = Prop-Bag $memRaw @(
    'AvailableBytes', 'AvailableMBytes', 'CommittedBytes', 'CommitLimit', 'CommitPeak',
    'PoolPagedBytes', 'PoolPagedResidentBytes', 'PoolNonpagedBytes',
    'CacheBytes', 'SystemCacheResidentBytes', 'SystemDriverTotalBytes', 'SystemDriverResidentBytes',
    'ModifiedPageListBytes', 'StandbyCacheCoreBytes', 'StandbyCacheNormalPriorityBytes',
    'StandbyCacheReserveBytes', 'FreeAndZeroPageListBytes'
)

# ---- Services ----
$svcRaw = Try-Get { @(Get-CimInstance -ClassName Win32_Service -ErrorAction Stop | Select-Object Name, DisplayName, State, StartMode, ProcessId, PathName) } 'services' @()
$services = New-Object System.Collections.ArrayList
$perUserServices = New-Object System.Collections.ArrayList
$svcByPid = @{}
$splitDisableCount = 0
foreach ($s in $svcRaw) {
    $n = [string]$s.Name
    $b = Base-ServiceName $n
    $splitDisable = Reg-Val ("HKLM:\SYSTEM\CurrentControlSet\Services\" + $n) 'SvcHostSplitDisable'
    $entry = [ordered]@{
        name                = $n
        baseName            = $b
        displayName         = [string]$s.DisplayName
        state               = [string]$s.State
        startMode           = [string]$s.StartMode
        processId           = [int]$s.ProcessId
        pathName            = [string]$s.PathName
        svcHostSplitDisable = if ($null -ne $splitDisable) { [int]$splitDisable } else { $null }
    }
    if ($null -ne $splitDisable) { $splitDisableCount++ }
    [void]$services.Add($entry)
    if ($b -ne $n) { [void]$perUserServices.Add($entry) }
    $spid = [int]$s.ProcessId
    if ($spid -gt 0) {
        if (-not $svcByPid.ContainsKey($spid)) { $svcByPid[$spid] = New-Object System.Collections.ArrayList }
        [void]$svcByPid[$spid].Add($entry)
    }
}

# ---- Processes ----
$gp = Try-Get { @(Get-Process -ErrorAction SilentlyContinue) } 'processes' @()
$procRows = New-Object System.Collections.ArrayList
foreach ($p in $gp) {
    $ws = $null; $priv = $null; $thr = $null; $hnd = $null; $sid = $null; $start = $null
    try { $ws = [int64]$p.WorkingSet64 } catch { }
    try { $priv = [int64]$p.PrivateMemorySize64 } catch { }
    try { $thr = [int]$p.Threads.Count } catch { }
    try { $hnd = [int]$p.HandleCount } catch { }
    try { $sid = [int]$p.SessionId } catch { }
    try { $start = $p.StartTime.ToUniversalTime().ToString('o') } catch { }
    $pname = [string]$p.ProcessName
    $row = [ordered]@{
        pid          = [int]$p.Id
        name         = $pname
        isCollector  = ([int]$p.Id -eq $PID)
        workingSetBytes = $ws
        workingSetMB = if ($null -ne $ws) { [math]::Round($ws / 1MB, 2) } else { $null }
        privateBytes = $priv
        privateMB    = if ($null -ne $priv) { [math]::Round($priv / 1MB, 2) } else { $null }
        threads      = $thr
        handles      = $hnd
        sessionId    = $sid
        startTimeUtc = $start
    }
    if ($pname -ieq 'svchost') {
        $list = @()
        if ($svcByPid.ContainsKey([int]$p.Id)) { $list = @($svcByPid[[int]$p.Id]) }
        $row['serviceCount'] = $list.Count
        $row['services'] = @($list | ForEach-Object { $_.name })
        $row['serviceBaseNames'] = @($list | ForEach-Object { $_.baseName } | Sort-Object -Unique)
    }
    [void]$procRows.Add($row)
}
$procSorted = @($procRows | Sort-Object @{ Expression = { if ($null -eq $_.workingSetBytes) { 0 } else { $_.workingSetBytes } }; Descending = $true })
$svchostRows = @($procRows | Where-Object { $_.name -ieq 'svchost' } | Sort-Object @{ Expression = { if ($null -eq $_.workingSetBytes) { 0 } else { $_.workingSetBytes } }; Descending = $true })
$svchostGroups = New-Object System.Collections.ArrayList
$svcWsTotal = 0
foreach ($r in $svchostRows) {
    $wsVal = 0
    if ($null -ne $r.workingSetBytes) { $wsVal = [int64]$r.workingSetBytes }
    $svcWsTotal += $wsVal
    $sv = @()
    if ($svcByPid.ContainsKey([int]$r.pid)) { $sv = @($svcByPid[[int]$r.pid]) }
    [void]$svchostGroups.Add([ordered]@{
        pid              = $r.pid
        workingSetBytes  = $r.workingSetBytes
        workingSetMB     = $r.workingSetMB
        privateBytes     = $r.privateBytes
        privateMB        = $r.privateMB
        serviceCount     = $sv.Count
        services         = @($sv | ForEach-Object { $_.name })
        serviceBaseNames = @($sv | ForEach-Object { $_.baseName } | Sort-Object -Unique)
    })
}
$threadsTotal = 0; $handlesTotal = 0
foreach ($r in $procRows) {
    if ($null -ne $r.threads) { $threadsTotal += [int]$r.threads }
    if ($null -ne $r.handles) { $handlesTotal += [int]$r.handles }
}
$svchostSummary = [ordered]@{
    processCount           = $svchostRows.Count
    workingSetBytes        = $svcWsTotal
    workingSetMB           = [math]::Round($svcWsTotal / 1MB, 2)
    servicesAttached       = @($svchostRows | ForEach-Object { if ($_.serviceCount) { $_.serviceCount } else { 0 } } | Measure-Object -Sum).Sum
}

# ---- Drivers / pool ----
$drvRaw = Try-Get { @(Get-CimInstance -ClassName Win32_SystemDriver -ErrorAction Stop | Select-Object Name, DisplayName, State, StartMode, PathName) } 'drivers' @()
$driverRows = New-Object System.Collections.ArrayList
foreach ($d in $drvRaw) {
    [void]$driverRows.Add([ordered]@{
        name        = [string]$d.Name
        displayName = [string]$d.DisplayName
        state       = [string]$d.State
        startMode   = [string]$d.StartMode
        pathName    = [string]$d.PathName
    })
}
$driversInfo = [ordered]@{
    total    = $driverRows.Count
    running  = @($driverRows | Where-Object { $_.state -ieq 'Running' }).Count
    byStartMode = [ordered]@{}
    list     = @($driverRows | Sort-Object name)
}
foreach ($g in ($driverRows | Group-Object startMode | Sort-Object Name)) {
    $key = [string]$g.Name
    if ([string]::IsNullOrEmpty($key)) { $key = 'Unknown' }
    $driversInfo.byStartMode[$key] = $g.Count
}

$driverPoolTop = New-Object System.Collections.ArrayList
$driverQueryOk = $false
$driverQueryError = $null
try {
    $raw = & "$env:SystemRoot\System32\driverquery.exe" /v /fo csv 2>$null
    if ($LASTEXITCODE -ne 0) { throw ('driverquery exit ' + $LASTEXITCODE) }
    $rows = @($raw | ConvertFrom-Csv)
    if ($rows.Count -eq 0) { throw 'driverquery returned no rows' }
    $parsed = foreach ($r in $rows) {
        $p = [string]$r.'Paged Pool(bytes)'
        $c = [string]$r.'Code(bytes)'
        $po = 0; $co = 0
        $pd = ($p -replace '[^0-9]', ''); $cd = ($c -replace '[^0-9]', '')
        if ($pd) { $po = [int64]$pd }
        if ($cd) { $co = [int64]$cd }
        [ordered]@{
            module        = [string]$r.'Module Name'
            displayName   = [string]$r.'Display Name'
            state         = [string]$r.'State'
            startMode     = [string]$r.'Start Mode'
            pagedPoolBytes = $po
            codeBytes     = $co
            path          = [string]$r.'Path'
        }
    }
    foreach ($x in ($parsed | Sort-Object @{ Expression = { $_.pagedPoolBytes }; Descending = $true } | Select-Object -First 20)) {
        [void]$driverPoolTop.Add($x)
    }
    $driverQueryOk = $true
} catch {
    $driverQueryError = $_.Exception.Message
    Add-Err 'driverquery' $driverQueryError
}

$poolmonPaths = @(
    (Join-Path $env:SystemRoot 'System32\poolmon.exe'),
    (Join-Path $env:ProgramFiles 'Windows Kits\10\Tools\x64\poolmon.exe'),
    (Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\Tools\x64\poolmon.exe'),
    (Join-Path $env:ProgramFiles 'Windows Kits\10\Tools\x86\poolmon.exe')
)
$poolmonPath = $null
foreach ($cand in $poolmonPaths) { if (Test-Path -LiteralPath $cand) { $poolmonPath = $cand; break } }
$poolmonCmd = Get-Command poolmon.exe -ErrorAction SilentlyContinue
if (-not $poolmonPath -and $poolmonCmd) { $poolmonPath = $poolmonCmd.Source }
$poolmon = [ordered]@{
    available = [bool]$poolmonPath
    path      = $poolmonPath
    note      = if ($poolmonPath) { 'poolmon found; per-tag pool attribution not collected by this script' } else { 'poolmon.exe not present; per-tag pool attribution unavailable' }
}

# ---- VBS / HVCI ----
$dgRaw = Try-Get { Get-CimInstance -Namespace 'root\Microsoft\Windows\DeviceGuard' -ClassName Win32_DeviceGuard -ErrorAction Stop } 'deviceGuard'
$dg = Prop-Bag $dgRaw @(
    'VirtualizationBasedSecurityStatus', 'SecurityServicesConfigured', 'SecurityServicesRunning',
    'AvailableSecurityProperties', 'RequiredSecurityProperties',
    'CodeIntegrityPolicyEnforcementStatus', 'UsermodeCodeIntegrityPolicyEnforcementStatus'
)
$bcdLines = @()
$bcdCommand = $null
$bcdNote = $null
foreach ($argSet in @(@('/enum', '{current}'), @('/enum'))) {
    try {
        $out = @(& "$env:SystemRoot\System32\bcdedit.exe" @argSet 2>&1 | ForEach-Object { [string]$_ })
        $joined = ($out -join ' ')
        if ($out.Count -gt 0 -and $joined -notmatch 'invalid|denied|could not|not found|unable') {
            $bcdLines = $out
            $bcdCommand = 'bcdedit ' + ($argSet -join ' ')
            break
        }
        if (-not $bcdNote) { $bcdNote = $joined }
    } catch { if (-not $bcdNote) { $bcdNote = $_.Exception.Message } }
}
if (-not $bcdLines -and $bcdNote) { Add-Err 'bcdedit' $bcdNote }
$hypervisorLaunchType = $null
foreach ($line in $bcdLines) {
    if ($line -match 'hypervisorlaunchtype\s+(\S+)') { $hypervisorLaunchType = $Matches[1] }
}
$vbsRegistry = [ordered]@{
    deviceGuardEnableVirtualizationBasedSecurity = Reg-Val 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard' 'EnableVirtualizationBasedSecurity'
    deviceGuardRequirePlatformSecurityFeatures   = Reg-Val 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard' 'RequirePlatformSecurityFeatures'
    deviceGuardLocked                             = Reg-Val 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard' 'Locked'
    hvciEnabled                                   = Reg-Val 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' 'Enabled'
    hvciLocked                                    = Reg-Val 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' 'Locked'
    credentialGuardEnabled                        = Reg-Val 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\CredentialGuard' 'Enabled'
    lsaRunAsPPL                                   = Reg-Val 'HKLM:\SYSTEM\CurrentControlSet\Control\LSA' 'RunAsPPL'
}
$vbsHvci = [ordered]@{
    deviceGuard                     = $dg
    hypervisorLaunchType            = $hypervisorLaunchType
    bcdeditCommand                  = $bcdCommand
    bcdeditCurrent                  = $bcdLines
    registry                        = $vbsRegistry
}

# ---- SvcHostSplitThresholdInKB / MemoryCompression ----
# The real value lives directly under Control (verified on host and X-Lite); Memory Management is checked as fallback.
$splitControl = Reg-Val 'HKLM:\SYSTEM\CurrentControlSet\Control' 'SvcHostSplitThresholdInKB'
$splitMM = Reg-Val 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' 'SvcHostSplitThresholdInKB'
$splitRaw = $null
$splitLocation = 'absent'
if ($null -ne $splitControl) { $splitRaw = $splitControl; $splitLocation = 'HKLM\SYSTEM\CurrentControlSet\Control' }
elseif ($null -ne $splitMM) { $splitRaw = $splitMM; $splitLocation = 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' }
$splitInfo = [ordered]@{
    svcHostSplitThresholdInKB           = $splitRaw
    svcHostSplitThresholdInKBHex        = if ($null -ne $splitRaw) { ('0x{0:X}' -f [uint64]$splitRaw) } else { $null }
    location                            = $splitLocation
    controlValueInKB                    = $splitControl
    memoryManagementValueInKB           = $splitMM
    note                                = if ($null -ne $splitRaw) { 'explicit value at ' + $splitLocation } else { 'value absent; Windows default 0x380000 (3.5 GB) applies' }
}
$mmAgentRaw = Try-Get { Get-MMAgent -ErrorAction Stop } 'mmAgent'
$mmAgent = Prop-Bag $mmAgentRaw @('MemoryCompression', 'PageCombining', 'ApplicationLaunchPrefetching', 'ApplicationPreLaunch', 'OperationAPI', 'MaxOperationAPIFiles')
$osRelease = Try-Get {
    $vr = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
    [ordered]@{
        productName     = [string]$vr.ProductName
        displayVersion  = [string]$vr.DisplayVersion
        editionID       = [string]$vr.EditionID
        installationType = [string]$vr.InstallationType
        currentBuild    = [string]$vr.CurrentBuild
        ubr             = $vr.UBR
        buildLabEx      = [string]$vr.BuildLabEx
    }
} 'osRelease'
$pagefiles = Try-Get {
    @(Get-CimInstance -ClassName Win32_PageFileUsage -ErrorAction Stop | ForEach-Object {
        [ordered]@{ name = [string]$_.Name; allocatedMB = [int]$_.AllocatedBaseSize; currentUsageMB = [int]$_.CurrentUsage; peakUsageMB = [int]$_.PeakUsage }
    })
} 'pagefiles' @()
$pagingFilesSetting = Reg-Val 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' 'PagingFiles'

# ---- Output ----
$outPath = $OutFile
if (-not $outPath) {
    $pub = $env:PUBLIC
    if (-not $pub -or -not (Test-Path -LiteralPath $pub)) { $pub = $env:TEMP }
    $outPath = Join-Path $pub ("corex-m0-" + $Name + '.json')
}
$report = [ordered]@{
    schema             = 'corex/m0-memory.v1'
    collectorVersion   = '1.0'
    name               = $Name
    note               = $Note
    collectedAtLocal   = $collectedLocal
    collectedAtUtc     = $collectedUtc
    computerName       = $env:COMPUTERNAME
    user               = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    collector          = [ordered]@{
        selfPid                     = $PID
        elevated                    = $isElevated
        selfWorkingSetAtSampleBytes = $selfWsBytes
        selfWorkingSetAtSampleMB    = if ($null -ne $selfWsBytes) { [math]::Round($selfWsBytes / 1MB, 2) } else { $null }
        note                        = 'Processes with isCollector=true and WmiPrvSE processes started by this script are part of the snapshot'
    }
    os                 = $osInfo
    osRelease          = $osRelease
    computerSystem     = $csInfo
    firmware           = $firmware
    performanceInfo    = $performanceInfo
    memoryCounters     = $memCtr
    processSummary     = [ordered]@{
        processCount      = $procRows.Count
        threadsTotal      = $threadsTotal
        handlesTotal      = $handlesTotal
        perfProcessCount  = if ($performanceInfo) { $performanceInfo.processCount } else { $null }
        perfThreadCount   = if ($performanceInfo) { $performanceInfo.threadCount } else { $null }
        perfHandleCount   = if ($performanceInfo) { $performanceInfo.handleCount } else { $null }
    }
    processes          = $procSorted
    svchostSummary     = $svchostSummary
    svchostGroups      = @($svchostGroups)
    serviceSummary     = [ordered]@{
        total        = $services.Count
        running      = @($services | Where-Object { $_.state -ieq 'Running' }).Count
        perUserCount = $perUserServices.Count
        withSvcHostSplitDisable = $splitDisableCount
    }
    services           = @($services | Sort-Object name)
    perUserServices    = @($perUserServices | Sort-Object name)
    drivers            = $driversInfo
    driverPoolTop      = @($driverPoolTop)
    driverQuery        = [ordered]@{ ok = $driverQueryOk; error = $driverQueryError }
    poolmon            = $poolmon
    vbsHvci            = $vbsHvci
    memoryManagement   = $splitInfo
    pagefiles          = @($pagefiles)
    pagingFilesSetting = $pagingFilesSetting
    mmAgent            = $mmAgent
    errors             = @($script:errors)
}
$json = $report | ConvertTo-Json -Depth 10
try {
    $dir = Split-Path -Parent $outPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [IO.File]::WriteAllText($outPath, $json, (New-Object System.Text.UTF8Encoding($false)))
} catch {
    Write-Output ("save-failed: " + $_.Exception.Message)
}
$posted = $false
$postError = $null
if (-not $NoPost) {
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($json)
        Invoke-RestMethod -Uri ($PostUrl + $Name) -Method Post -Body $bytes -ContentType 'application/json; charset=utf-8' -TimeoutSec 30 | Out-Null
        $posted = $true
    } catch {
        $postError = $_.Exception.Message
    }
}
Write-Output ("m0-report name=" + $Name + " bytes=" + $json.Length + " file=" + $outPath + " posted=" + $posted + " postError=" + $postError)
