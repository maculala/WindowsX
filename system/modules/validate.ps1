# Validates every module manifest without touching the OS. Safe to run unelevated.
Import-Module (Join-Path $PSScriptRoot 'ModuleManager.psm1') -Force

$root = Join-Path $PSScriptRoot 'manifests'
$result = Test-CxManifests -ManifestRoot $root

Write-Host ("Modules: {0}" -f $result.ModuleCount)
if ($result.Ok) {
    Write-Host 'Manifest validation: OK' -ForegroundColor Green
    exit 0
}
$result.Issues | ForEach-Object { Write-Host " - $_" -ForegroundColor Red }
Write-Host 'Manifest validation: FAILED' -ForegroundColor Red
exit 1
