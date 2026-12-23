# Relaunches the image build in an elevated shell (one UAC prompt).
# Usage:  .\scripts\build-elevated.ps1 -Profile minimal

param(
    [ValidateSet('minimal', 'full')]
    [string]$Profile = 'minimal',
    [ValidateSet('Iso', 'Wim')]
    [string]$Output = 'Iso',
    [string]$IsoPath
)

$build = Join-Path $PSScriptRoot '..\image_builder\build.ps1'
$quotedBuild = "& '$build' -Profile '$Profile' -Output '$Output'; if (`$?) { exit 0 } else { exit 1 }"
if ($IsoPath) { $quotedBuild = "& '$build' -Profile '$Profile' -Output '$Output' -IsoPath '$IsoPath'; if (`$?) { exit 0 } else { exit 1 }" }
$command = $quotedBuild

Write-Host 'Requesting elevation (UAC prompt)...' -ForegroundColor Yellow
$process = Start-Process -FilePath 'powershell.exe' `
    -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $command `
    -Verb RunAs -PassThru -Wait

if ($process.ExitCode -eq 0) {
    Write-Host 'Build finished successfully.' -ForegroundColor Green
} else {
    Write-Host "Build failed or was cancelled (exit $($process.ExitCode))." -ForegroundColor Red
    exit $process.ExitCode
}
