# Build a standalone NT shell and the resource probe. Never install on this host.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Destination,[switch]$WindowsShell)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot\..").Path
if (Test-Path -LiteralPath $Destination) { throw "Destination already exists: $Destination" }
$dest = (New-Item -ItemType Directory -Path $Destination).FullName
if ((Get-Item -LiteralPath $dest).PSDrive.Free -lt 256MB) { throw 'Need 256 MiB for build.' }
$env:CARGO_TARGET_DIR = "$root\run\nt-target"
. "$root\scripts\devshell.ps1"
Initialize-MsvcEnv
Push-Location $dest
try {
    $flags = @('/nologo','/std:c++20','/permissive-','/utf-8','/EHsc','/MT','/O2','/W3','/DUNICODE','/D_UNICODE')
    & cl.exe @flags "$root\tests\desktop.cpp" /Fe:desktop-tests.exe /link /Brepro
    if ($LASTEXITCODE) { throw 'Cannot build desktop tests.' }
    & "$dest\desktop-tests.exe"
    if ($LASTEXITCODE) { throw 'Desktop model tests failed.' }
    if($WindowsShell){
        ('1 ICON "'+($root+'\shell\windows\control.ico').Replace('\','\\')+'"') |Set-Content -LiteralPath 'control.rc' -Encoding ascii
        & rc.exe /nologo control.rc
        if($LASTEXITCODE){throw 'Control icon build failed'}
        & cl.exe @flags "$root\shell\windows\control.cpp" control.res /Focx-control.obj /Fe:cx-control.exe /link /Brepro /subsystem:windows gdiplus.lib user32.lib gdi32.lib advapi32.lib shell32.lib dwmapi.lib ole32.lib uuid.lib
        if($LASTEXITCODE){throw 'Control Center build failed'}
    } else {
    & cl.exe @flags "$root\system\init\main.cpp" /Focx-init.obj /Fe:cx-init.exe /link /Brepro /subsystem:windows user32.lib
    if ($LASTEXITCODE) { throw 'Session supervisor build failed.' }
    & cl.exe @flags "$root\shell\desktop\main.cpp" /Fe:cx-desktop.exe /link /Brepro /subsystem:windows gdiplus.lib user32.lib gdi32.lib advapi32.lib
    if ($LASTEXITCODE) { throw 'Desktop build failed.' }
    }
    if (Test-Path "$root\shell\corex-bar\main.cpp") {
        & cl.exe @flags "$root\shell\corex-bar\main.cpp" /Fe:CoreXBar.exe /link /Brepro /subsystem:windows gdiplus.lib user32.lib gdi32.lib advapi32.lib shell32.lib shlwapi.lib ole32.lib oleaut32.lib uuid.lib psapi.lib comctl32.lib
        if ($LASTEXITCODE) { throw 'CoreXBar build failed.' }
    }
    $wall='summit'
    foreach ($asset in 'summit.jpg','glass.jpg') {
        Copy-Item -LiteralPath "$root\shell\desktop\$asset" -Destination "$dest\$asset"
    }
    $program=if($WindowsShell){'cx-control.exe'}else{'cx-desktop.exe'}
    $launch = [Diagnostics.ProcessStartInfo]::new("$dest\$program",'--preview')
    $launch.UseShellExecute = $false
    $launch.WorkingDirectory = $dest
    $launch.WindowStyle = 'Hidden'
    $preview = [Diagnostics.Process]::Start($launch)
    if (!$preview.WaitForExit(30000)) { $preview.Kill(); throw 'Desktop render timeout.' }
    if ($preview.ExitCode -or !(Test-Path -LiteralPath "$dest\desktop.png")) { throw 'Offscreen render failed.' }
} finally { Pop-Location }
Push-Location $root
try {
    & cargo build --locked --offline --release -p cx-bench
    if ($LASTEXITCODE) { throw 'cx-bench build failed.' }
    Copy-Item -LiteralPath "$env:CARGO_TARGET_DIR\release\cx-bench.exe" -Destination $dest
} finally { Pop-Location }
