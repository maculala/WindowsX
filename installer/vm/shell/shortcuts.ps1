$ErrorActionPreference = 'Stop'
$start = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Core X'
New-Item -ItemType Directory -Force -Path $start | Out-Null
$wsh = New-Object -ComObject WScript.Shell
function New-Shortcut([string]$name, [string]$target, [string]$arguments = '') {
    $path = Join-Path $start ($name + '.lnk')
    $shortcut = $wsh.CreateShortcut($path)
    $shortcut.TargetPath = $target
    $shortcut.Arguments = $arguments
    $shortcut.Save()
    return $path
}
$pins = @()
$pins += New-Shortcut 'Explorer' 'C:\Program Files\rust-explorer\rust-explorer.exe'
$pins += New-Shortcut 'cmd' (Join-Path $env:SystemRoot 'System32\cmd.exe')
$pins += New-Shortcut 'PowerShell' (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')
$pins += New-Shortcut 'Settings' 'C:\Program Files\rust-settings\rust-settings.exe'
$pins += New-Shortcut 'Task Manager' 'C:\Program Files\rtaskmgr\rtaskmgr-win32.exe'
$pins += New-Shortcut 'Brave' 'C:\Program Files\BraveSoftware\Brave-Browser\Application\brave.exe'
$pins += New-Shortcut 'Notepad' (Join-Path $env:SystemRoot 'System32\notepad.exe')
$pins += New-Shortcut 'Calculator' (Join-Path $env:SystemRoot 'System32\calc.exe')
$pins += New-Shortcut 'Control' (Join-Path $env:SystemRoot 'System32\control.exe')
$pins += New-Shortcut 'Registry' (Join-Path $env:SystemRoot 'System32\regedit.exe')
$pins += New-Shortcut 'Paint' (Join-Path $env:SystemRoot 'System32\mspaint.exe')
$pins += New-Shortcut 'Core X Components' 'C:\Windows\CoreX\shell\CoreXComponents.exe'
$desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
if ([string]::IsNullOrWhiteSpace($desktop)) { $desktop = Join-Path $env:PUBLIC 'Desktop' }
if (-not [string]::IsNullOrWhiteSpace($desktop)) {
    try {
        New-Item -ItemType Directory -Force -Path $desktop | Out-Null
        $deskShortcut = $wsh.CreateShortcut((Join-Path $desktop 'Core X Components.lnk'))
        $deskShortcut.TargetPath = 'C:\Windows\CoreX\shell\CoreXComponents.exe'
        $deskShortcut.WorkingDirectory = 'C:\Windows\CoreX\shell'
        $deskShortcut.Description = 'Core X Components - remove/restore Windows components'
        $deskShortcut.Save()
    } catch { }
}
foreach ($old in 'Edge', 'Windows') {
    $stale = Join-Path $start ($old + '.lnk')
    if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Force }
}
if (-not (Test-Path 'C:\Program Files\rust-explorer\rust-explorer.exe')) { Write-Host 'rust-explorer missing' }
$profileDir = $env:APPDATA
if ([string]::IsNullOrWhiteSpace($profileDir)) { $profileDir = Join-Path $env:USERPROFILE 'AppData\Roaming' }
New-Item -ItemType Directory -Force -Path $profileDir | Out-Null
[IO.File]::WriteAllLines((Join-Path $profileDir 'topbar-start.txt'), $pins, [Text.UTF8Encoding]::new($false))
Write-Host ('pins: ' + $pins.Count)
