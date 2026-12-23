# Checks the toolchain and tells you exactly what is missing.
# Does not install anything silently. Run elevated for the full check.

$ErrorActionPreference = 'Continue'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

function Check([string]$Name, [scriptblock]$Probe, [string]$Fix) {
    $ok = $false
    $detail = ''
    try {
        $result = & $Probe
        $ok = [bool]$result
        if ($result -is [string]) { $detail = $result }
    } catch { $detail = $_.Exception.Message }
    [pscustomobject]@{ Tool = $Name; Ok = $ok; Detail = $detail; Fix = $Fix }
}

$results = @(
    Check 'PowerShell 5.1+' { $PSVersionTable.PSVersion.ToString() } 'Windows built-in'
    Check 'git' { (Get-Command git).Source } 'winget install Git.Git'
    Check 'Rust (cargo)' { (Get-Command cargo).Source } 'rustup default stable'
    Check 'MSVC linker (vcvars64)' {
        @(
            'C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\VC\Auxiliary\Build\vcvars64.bat',
            'C:\Program Files\Microsoft Visual Studio\18\BuildTools\VC\Auxiliary\Build\vcvars64.bat'
        ) | Where-Object { Test-Path $_ } | Select-Object -First 1
    } 'winget install Microsoft.VisualStudio.2022.BuildTools (C++ workload)'
    Check 'DISM' { (Get-Command dism.exe).Source } 'Windows built-in'
    Check 'ADK Deployment Tools (oscdimg)' {
        (Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools' -Recurse -Filter oscdimg.exe -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
    } 'Install Windows ADK + Deployment Tools: https://learn.microsoft.com/windows-hardware/get-started/adk-install'
    Check 'Administrator' {
        (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } 'Run PowerShell as Administrator'
    Check 'Source ISO' {
        (Get-ChildItem (Join-Path $repo '_iso') -Filter '*.iso' -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
    } 'Download LTSC 2024 eval ISO into .\_iso'
)

$results | Format-Table -AutoSize -Wrap Tool, Ok, Detail

$missing = @($results | Where-Object { -not $_.Ok })
if ($missing.Count -eq 0) {
    Write-Host 'All checks passed.' -ForegroundColor Green
    exit 0
}

Write-Host ''
Write-Host 'Missing prerequisites:' -ForegroundColor Yellow
foreach ($item in $missing) {
    Write-Host (" - {0}: {1}" -f $item.Tool, $item.Fix)
}

$free = (Get-PSDrive -Name ((Split-Path -Qualifier $repo).TrimEnd(':'))).Free / 1GB
Write-Host ('Free space on {0}: {1:N1} GB' -f (Split-Path -Qualifier $repo), $free)
exit 1
