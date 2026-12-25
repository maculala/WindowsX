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
    foreach($f in Get-ChildItem deployment,diagnostics,gaming,installer,system,image_builder,scripts,tests -File -Recurse -Include *.ps1,*.psm1) {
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
        & cargo test --manifest-path "$root\shell\components\Cargo.toml" --locked --offline --quiet
        if($LASTEXITCODE){throw 'Components crate tests failed'}
    }
    $pesterScript = Join-Path $temp 'pester-run.ps1'
    @"
Import-Module Pester -Force
`$r = Invoke-Pester -Script '$root\tests\CoreXEngine.Tests.ps1' -PassThru -Quiet
if (`$r.FailedCount -gt 0) {
    `$r.TestResult | ForEach-Object { (`$_.Name + '|' + `$_.Result + '|' + `$_.FailureMessage) } | Out-File (Join-Path `$env:TEMP 'pester-fail.txt') -Encoding utf8
    exit 1
}
"@ | Set-Content -LiteralPath $pesterScript -Encoding UTF8
    $pesterOut = Join-Path $temp 'pester.out'
    $pesterErr = Join-Path $temp 'pester.err'
    $savedModulePath = $env:PSModulePath
    $env:PSModulePath = "$env:ProgramFiles\WindowsPowerShell\Modules;$env:SystemRoot\System32\WindowsPowerShell\v1.0\Modules"
    $pester = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',$pesterScript) -WindowStyle Hidden -RedirectStandardOutput $pesterOut -RedirectStandardError $pesterErr -Wait -PassThru
    $env:PSModulePath = $savedModulePath
    if($pester.ExitCode -ne 0){
        if(Test-Path -LiteralPath $pesterOut){Get-Content -LiteralPath $pesterOut | Out-Host}
        if(Test-Path -LiteralPath $pesterErr){Get-Content -LiteralPath $pesterErr | Out-Host}
        if(Test-Path -LiteralPath (Join-Path $temp 'pester-fail.txt')){Get-Content -LiteralPath (Join-Path $temp 'pester-fail.txt') | Out-Host}
        throw 'CoreXEngine Pester tests failed'
    }
    Write-Host 'Local tests passed. Checking optional DISM prerequisites separately.'
    # Preflight is advisory only (DISM/WIM tooling may be unavailable or ACL-restricted on
    # the build host). Local tests above are the gate.
    try {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\installer\Build-NT.ps1" -Preflight 2>&1 | Out-Host
    } catch {
        Write-Warning ("DISM preflight skipped: " + $_.Exception.Message)
    }
} finally {
    foreach($key in $original.Keys){[Environment]::SetEnvironmentVariable($key,$original[$key],'Process')}
    Pop-Location
}
