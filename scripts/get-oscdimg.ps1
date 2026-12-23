# Downloads the Windows ADK installer, fetches only Deployment Tools via /layout
# (no installation into the OS, no administrator rights needed) and extracts
# oscdimg.exe into .\tools\oscdimg.
#
# Everything stays inside .\build\adk and .\tools of the repository.

[CmdletBinding()]
param(
    [string]$AdkLink = 'https://go.microsoft.com/fwlink/?linkid=2289980',
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$adkDir = Join-Path $repo 'build\adk'
$layoutDir = Join-Path $adkDir 'layout'
$extractDir = Join-Path $adkDir 'extract'
$toolsDir = Join-Path $repo 'tools\oscdimg'
$setup = Join-Path $adkDir 'adksetup.exe'

function Find-OscdimgExe {
    $direct = Join-Path $toolsDir 'oscdimg.exe'
    if (Test-Path -LiteralPath $direct) { return $direct }
    $kits = 'C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools'
    $installed = Get-ChildItem -LiteralPath $kits -Recurse -Filter 'oscdimg.exe' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match 'amd64' } | Select-Object -First 1
    if ($installed) { return $installed.FullName }
    $null
}

if (-not $Force) {
    $existing = Find-OscdimgExe
    if ($existing -and $existing.StartsWith($toolsDir, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Host "oscdimg already present: $existing" -ForegroundColor Green
        exit 0
    }
}

New-Item -ItemType Directory -Force -Path $adkDir | Out-Null

if (-not (Test-Path -LiteralPath $setup)) {
    Write-Host "Downloading ADK setup..." -ForegroundColor Cyan
    & curl.exe -sS -L --fail -o $setup $AdkLink
    if ($LASTEXITCODE -ne 0) { throw "ADK setup download failed ($LASTEXITCODE)" }
}
$version = (Get-Item -LiteralPath $setup).VersionInfo.FileVersion
Write-Host "ADK setup: $version"

if (-not (Test-Path -LiteralPath (Join-Path $layoutDir 'adksetup.exe'))) {
    Write-Host "Fetching Deployment Tools payload (/layout, no install)..." -ForegroundColor Cyan
    # /layout does not accept /features: it downloads the full ADK payload; we extract
    # only oscdimg.exe from it afterwards.
    $process = Start-Process -FilePath $setup -PassThru -Wait -ArgumentList @(
        '/quiet', '/layout', $layoutDir, '/ceip', 'off'
    )
    if ($process.ExitCode -ne 0) { throw "adksetup /layout failed with exit code $($process.ExitCode)" }
}

Write-Host 'Extracting MSI payloads (msiexec /a, user-writable target)...' -ForegroundColor Cyan
New-Item -ItemType Directory -Force -Path $extractDir | Out-Null
$msis = @(Get-ChildItem -LiteralPath $layoutDir -Recurse -Filter '*.msi' -ErrorAction SilentlyContinue)
if ($msis.Count -eq 0) { throw 'No MSI files found in ADK layout' }
foreach ($msi in $msis) {
    Write-Host "  $($msi.Name)"
    $p = Start-Process -FilePath 'msiexec.exe' -PassThru -Wait -ArgumentList @(
        '/a', "`"$($msi.FullName)`"", '/qn', "TARGETDIR=`"$extractDir`""
    )
    if ($p.ExitCode -ne 0) { Write-Warning "msiexec /a returned $($p.ExitCode) for $($msi.Name)" }
}

$found = Get-ChildItem -LiteralPath $extractDir -Recurse -Filter 'oscdimg.exe' -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match 'amd64' } | Select-Object -First 1
if (-not $found) { $found = Get-ChildItem -LiteralPath $extractDir -Recurse -Filter 'oscdimg.exe' -ErrorAction SilentlyContinue | Select-Object -First 1 }
if (-not $found) { throw 'oscdimg.exe was not found in extracted ADK payload' }

New-Item -ItemType Directory -Force -Path $toolsDir | Out-Null
Copy-Item -LiteralPath $found.FullName -Destination (Join-Path $toolsDir 'oscdimg.exe') -Force
# Copy companion files from the same folder (etfsboot helpers are not needed, but keep any DLLs).
Get-ChildItem -LiteralPath $found.DirectoryName -File | Where-Object { $_.Name -ne 'oscdimg.exe' } |
    Copy-Item -Destination $toolsDir -Force -ErrorAction SilentlyContinue

Write-Host "Done: $(Join-Path $toolsDir 'oscdimg.exe')" -ForegroundColor Green
& (Join-Path $toolsDir 'oscdimg.exe') 2>&1 | Select-Object -First 1
