# Select a Windows NT profile and optional offline driver directory.
[CmdletBinding()]
param(
    [ValidateSet('minimal','full','custom')][string]$Profile='minimal',
    [string[]]$RemoveModule=@(),
    [string]$IsoPath,
    [string]$DriverPath,
    [switch]$Interactive,
    [switch]$Compact,
    [switch]$Preflight
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot\..").Path
Import-Module "$root\system\modules\ModuleManager.psm1" -Force
if($Interactive){
    $Profile=Read-Host 'Profile (minimal/full/custom)'
    if($Profile -notin 'minimal','full','custom'){throw 'Unknown profile'}
    if($Profile -eq 'custom'){
        Get-CxModule | Where-Object removable | Format-Table id,description | Out-Host
        $selection=Read-Host 'Optional modules to omit, separated by commas. Enter keeps all'
        $RemoveModule=@($selection.Split(',') | ForEach-Object {$_.Trim()} | Where-Object {$_})
    }
}
if($Profile -ne 'custom' -and $RemoveModule.Count){throw 'Manual component selection requires custom'}
$params=@{Profile=$Profile;RemoveModule=$RemoveModule;Compact=$Compact;Preflight=$Preflight}
if($IsoPath){$params.IsoPath=$IsoPath}
if($DriverPath){$params.DriverPath=$DriverPath}
& "$root\image_builder\build.ps1" @params
