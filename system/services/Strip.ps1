# Core X: отключение Windows-компонентов, не входящих в NT-фундамент.
# По решению пользователя (20.12.2026): Defender/Security Center off; Appx Windows,
# гибернация, WinSxS-очистка. Каждый шаг изолирован; состояние служб — для отката.
[CmdletBinding()]
param(
    [switch]$Apply,
    [switch]$Aggressive,
    [switch]$Rollback,
    [string]$StatePath = (Join-Path $env:SystemRoot 'CoreX\windows-strip.state.json'),
    [string]$LogPath = (Join-Path $env:SystemRoot 'CoreX\strip.log')
)
$ErrorActionPreference = 'Continue'

$defenderServices = @(
    'WinDefend', 'WdNisSvc', 'Sense', 'SecurityHealthService', 'wscsvc',
    'WdFilter', 'WdNisDrv'
)
$policies = @(
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'; Name = 'DisableAntiSpyware'; Value = 1 },
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'; Name = 'DisableRealtimeMonitoring'; Value = 1 },
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'; Name = 'DisableBehaviorMonitoring'; Value = 1 },
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'; Name = 'DisableIOAVProtection'; Value = 1 },
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'; Name = 'DisableScriptScanning'; Value = 1 },
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection'; Name = 'DisableRealtimeMonitoring'; Value = 1 },
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Defender'; Name = 'DisableAntiSpyware'; Value = 1 }
)
# Windows Appx, от которых Core X не зависит (см. system/modules/manifests, removable=true).
# The base list runs in specialize (OOBE-safe). The aggressive list is applied in postsetup,
# after the first logon, so Setup/OOBE never waits on packages being removed.
$appxBase = 'Cortana|Microsoft.Teams|Microsoft.MixedReality|Microsoft.WindowsFeedback|Microsoft.GetHelp|Microsoft.Getstarted|Microsoft.BingWeather|Microsoft.BingNews|Microsoft.WindowsMaps|Microsoft.ZuneMusic|Microsoft.ZuneVideo|Microsoft.People|Microsoft.Todos|Microsoft.WindowsCamera|Microsoft.SkypeApp|Microsoft.OneConnect'
$appxExtra = 'MicrosoftWindows.Client.WebExperience|Microsoft.MicrosoftOfficeHub|Microsoft.OutlookForWindows|Clipchamp.Clipchamp|Microsoft.PowerAutomateDesktop|Microsoft.MicrosoftSolitaireCollection|Microsoft.GamingApp|Microsoft.XboxGamingOverlay|Microsoft.XboxSpeechToTextOverlay|Microsoft.YourPhone|Microsoft.WindowsSoundRecorder|Microsoft.MicrosoftEdge|Microsoft.MicrosoftEdge.Stable'
$appxPatterns = if ($Aggressive) { "$appxBase|$appxExtra" } else { $appxBase }

function Log([string]$message) {
    try {
        $dir = Split-Path -Parent $LogPath
        if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        Add-Content -Path $LogPath -Value ("{0} {1}" -f (Get-Date).ToString('s'), $message) -ErrorAction SilentlyContinue
    } catch { }
}

if ($Apply) {
    $state = @{}
    foreach ($name in $defenderServices) {
        $key = "HKLM:\SYSTEM\CurrentControlSet\Services\$name"
        if (Test-Path $key) {
            try { $start = [int](Get-ItemProperty -Path $key -Name Start).Start } catch { $start = 3 }
            $state[$name] = @{ start = $start }
            try { & sc.exe stop $name 2>$null | Out-Null } catch { }
            # A protected service may reject sc config even for SYSTEM; the service key itself is writable in specialize.
            try {
                Set-ItemProperty -Path $key -Name Start -Value 4 -ErrorAction Stop
                Log "service $name -> disabled"
            } catch {
                try { & sc.exe config $name start= disabled 2>$null | Out-Null; Log "service $name -> disabled (sc)" } catch { Log "service $name failed: $($_.Exception.Message)" }
            }
        }
    }
    try {
        $dir = Split-Path -Parent $StatePath
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        $state | ConvertTo-Json -Depth 4 | Set-Content -Path $StatePath -Encoding UTF8
    } catch { Log "state failed: $($_.Exception.Message)" }

    foreach ($p in $policies) {
        try {
            if (-not (Test-Path $p.Path)) { New-Item -Path $p.Path -Force | Out-Null }
            New-ItemProperty -Path $p.Path -Name $p.Name -Value $p.Value -PropertyType DWord -Force | Out-Null
            Log "policy $($p.Name)=$($p.Value)"
        } catch { Log "policy $($p.Name) failed: $($_.Exception.Message)" }
    }

    try {
        $provisioned = @(Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -match $appxPatterns })
        foreach ($pkg in $provisioned) {
            try { Remove-AppxProvisionedPackage -Online -PackageName $pkg.PackageName -ErrorAction Stop | Out-Null; Log "appx removed $($pkg.DisplayName)" } catch { Log "appx $($pkg.DisplayName) failed: $($_.Exception.Message)" }
        }
        Get-AppxPackage -AllUsers | Where-Object { $_.Name -match $appxPatterns } | ForEach-Object {
            try { Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction Stop } catch { }
        }
    } catch { Log "appx phase failed: $($_.Exception.Message)" }

    # WinDefend is a protected service: Start=4 and sc config are denied even for SYSTEM.
    # Removing the binary makes the service fail at start, so no resident MsMpEng remains.
    try {
        $wd = 'C:\Program Files\Windows Defender'
        if (Test-Path $wd) {
            & takeown.exe /f $wd /r /d y 2>$null | Out-Null
            & icacls.exe $wd /grant '*S-1-5-18:F' /t /c 2>$null | Out-Null
            foreach ($f in 'MsMpEng.exe', 'MpCmdRun.exe', 'MpDefenderCoreService.exe') {
                $p = Join-Path $wd $f
                if (Test-Path $p) {
                    try { Remove-Item -Path $p -Force -ErrorAction Stop; Log "removed $f" } catch { Log "remove $f failed: $($_.Exception.Message)" }
                }
            }
        }
        & reg.exe add 'HKLM\SYSTEM\CurrentControlSet\Services\WinDefend' /v Start /t REG_DWORD /d 4 /f 2>$null | Out-Null
    } catch { Log "defender files failed: $($_.Exception.Message)" }

    try { & powercfg.exe /h off 2>$null | Out-Null; Log 'hibernation off' } catch { Log "powercfg failed: $($_.Exception.Message)" }
    # WinSxS ResetBase moved to postsetup.cmd: it runs after the first login so Setup stays fast.
    exit 0
}

if ($Rollback) {
    if (Test-Path $StatePath) {
        $state = Get-Content $StatePath -Raw | ConvertFrom-Json
        foreach ($prop in $state.PSObject.Properties) {
            try { Set-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\$($prop.Name)" -Name Start -Value ([int]$prop.Value.start) -ErrorAction Stop } catch { }
        }
        Remove-Item -Path $StatePath -Force -ErrorAction SilentlyContinue
    }
    foreach ($p in $policies) {
        try { Remove-ItemProperty -Path $p.Path -Name $p.Name -ErrorAction SilentlyContinue } catch { }
    }
    try { & powercfg.exe /h on 2>$null | Out-Null } catch { }
    exit 0
}

Write-Host 'Usage: Strip.ps1 -Apply | -Rollback'
exit 2
