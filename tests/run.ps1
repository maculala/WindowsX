# Run the portable suite and report DISM readiness separately.
# Run from PowerShell 7: .\tests\run.ps1
#Requires -Version 7.0
param([switch]$SkipRust)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot\..").Path
$original=@{TEMP=$env:TEMP;TMP=$env:TMP;CARGO_TARGET_DIR=$env:CARGO_TARGET_DIR}
Push-Location $root
try {
    $temp=[IO.Directory]::CreateDirectory("$root\run\test-temp").FullName
    $env:TMP=$env:TEMP=$temp
    $env:CARGO_TARGET_DIR="$root\run\nt-target"
    foreach($f in Get-ChildItem deployment,diagnostics,gaming,installer,settings,security,system,image_builder,scripts,tests -File -Recurse -Include *.ps1,*.psm1) {
        $errors=$null
        $null=[Management.Automation.Language.Parser]::ParseFile($f.FullName,[ref]$null,[ref]$errors)
        if($errors){throw "$($f.FullName) $errors"}
    }
    Write-Host 'PASS: PowerShell syntax'
    & "$root\system\modules\validate.ps1"
    if($LASTEXITCODE){throw 'Module validation failed'}
    & "$root\tests\nt-management.ps1"
    Write-Host 'PASS: modules, package integrity and rollback'
    if(!$SkipRust){
        . "$root\scripts\devshell.ps1"
        Initialize-MsvcEnv
        & cargo test --workspace --locked --offline --quiet
        if($LASTEXITCODE){throw 'Rust tests failed'}
        & cargo test --manifest-path "$root\shell\offline\Cargo.toml" --locked --offline --quiet
        if($LASTEXITCODE){throw 'Offline crate tests failed'}
        & cargo test --manifest-path "$root\shell\ti\Cargo.toml" --locked --offline --quiet
        if($LASTEXITCODE){throw 'TrustedInstaller helper tests failed'}
    }
    $pesterCmd = "Import-Module Pester -Force; `$r = Invoke-Pester -Script '$root\tests\CoreXEngine.Tests.ps1' -PassThru -Quiet; if (`$r.FailedCount -gt 0) { exit 1 }"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command $pesterCmd
    if($LASTEXITCODE){throw 'CoreXEngine Pester tests failed'}
    Write-Host 'Local tests passed. Checking optional DISM prerequisites separately.'
    & "$root\installer\Build-NT.ps1" -Preflight
} finally {
    foreach($key in $original.Keys){[Environment]::SetEnvironmentVariable($key,$original[$key],'Process')}
    Pop-Location
}
