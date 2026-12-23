# Package the windowed desktop separately from the installation image.
[CmdletBinding()]
param([string]$Bin,[string]$Directory,[switch]$PackageOnly)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot\..").Path
if(!$Directory){$Directory="$root\build\out\CoreX-Glass"}
if($Bin){
    $null=& "$root\deployment\Stage.ps1" -Bin $Bin -Destination $Directory -Profile minimal
    [IO.File]::WriteAllText("$Directory\windowed.flag","0.9")
    $hostPath=(Get-Command pwsh.exe -ErrorAction Stop).Source
    $launch=@('@echo off','setlocal',('set "COREX_PREVIEW_PWSH='+$hostPath+'"'),
        'if not exist "%COREX_PREVIEW_PWSH%" for %%i in (pwsh.exe) do set "COREX_PREVIEW_PWSH=%%~$PATH:i"',
        'start "" "%~dp0cx-desktop.exe" --windowed')
    $launch| Set-Content -LiteralPath "$Directory\CoreX.cmd" -Encoding ascii
}
if(!(Test-Path -LiteralPath "$Directory\windowed.flag")){throw 'Missing windowed launch guard'}
if($PackageOnly){return}
$env:COREX_PREVIEW_PWSH=(Get-Command pwsh.exe -ErrorAction Stop).Source
$app=Start-Process -FilePath "$Directory\cx-desktop.exe" -WorkingDirectory $Directory -ArgumentList '--windowed' -PassThru -WindowStyle Normal
if(!$app.WaitForInputIdle(10000)){throw 'Startup timed out'}
$app.Refresh()
$app | Select-Object Id,MainWindowHandle,MainWindowTitle,Responding
