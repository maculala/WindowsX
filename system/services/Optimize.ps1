# Core X service budget: apply or roll back start types with a recorded state.
# Runs during Windows Setup specialize (SYSTEM) from C:\Windows\CoreX\system\services.
# Policy lives next to this script in policy.json. Idempotent: the first recorded
# original start type wins, so a second -Apply does not overwrite it.
[CmdletBinding()]
param([switch]$Apply, [switch]$Rollback, [string]$PolicyPath)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $PolicyPath) { $PolicyPath = Join-Path $here 'policy.json' }
$state = Join-Path $env:SystemRoot 'CoreX\service-policy.state.json'
$log = Join-Path $env:SystemRoot 'CoreX\service-policy.log'

function Write-PolicyLog([string]$message) {
    Add-Content -LiteralPath $log -Value ("{0} {1}" -f (Get-Date -Format o), $message)
}

function Get-StartName([string]$value) {
    switch -Regex ($value) {
        ':\s*2\b' { return 'auto' }
        ':\s*3\b' { return 'demand' }
        ':\s*4\b' { return 'disabled' }
        ':\s*1\b' { return 'system' }
        ':\s*0\b' { return 'boot' }
        default { return 'auto' }
    }
}

if ($Rollback) {
    if (-not (Test-Path -LiteralPath $state)) { Write-PolicyLog 'rollback: no state file'; exit 2 }
    $saved = Get-Content -LiteralPath $state -Raw | ConvertFrom-Json
    $failed = 0
    foreach ($item in $saved.services) {
        & sc.exe config $item.name start= $item.original | Out-Null
        if ($LASTEXITCODE -ne 0) { $failed++; Write-PolicyLog ("rollback failed: {0}" -f $item.name) }
        else { Write-PolicyLog ("rollback {0} -> {1}" -f $item.name, $item.original) }
    }
    if ($failed -eq 0) { Remove-Item -LiteralPath $state -Force }
    exit $failed
}

if (-not $Apply) { exit 0 }
if (-not (Test-Path -LiteralPath $PolicyPath)) { Write-PolicyLog 'no policy file'; exit 3 }

$policy = Get-Content -LiteralPath $PolicyPath -Raw | ConvertFrom-Json
$recorded = @{}
if (Test-Path -LiteralPath $state) {
    $old = Get-Content -LiteralPath $state -Raw | ConvertFrom-Json
    foreach ($item in $old.services) { $recorded[$item.name] = $item.original }
}
$newItems = @()
foreach ($svc in $policy.services) {
    $query = & sc.exe qc $svc.name 2>$null
    if ($LASTEXITCODE -ne 0) { Write-PolicyLog ("skip {0}: service not present" -f $svc.name); continue }
    $line = @($query | Where-Object { $_ -match 'START_TYPE' } | Select-Object -First 1)
    $original = if ($line.Count) { Get-StartName ([string]$line[0]) } else { 'auto' }
    if ($original -eq 'boot' -or $original -eq 'system') {
        Write-PolicyLog ("skip {0}: core start type {1}" -f $svc.name, $original); continue
    }
    $want = switch ([int]$svc.start) { 4 { 'disabled' } 3 { 'demand' } default { 'auto' } }
    if ($recorded.ContainsKey($svc.name)) { $original = $recorded[$svc.name] }
    & sc.exe config $svc.name start= $want | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-PolicyLog ("failed {0} -> {1}" -f $svc.name, $want); continue }
    Write-PolicyLog ("{0}: {1} -> {2} ({3})" -f $svc.name, $original, $want, $svc.reason)
    $newItems += [pscustomobject]@{ name = $svc.name; original = $original }
}
[pscustomobject]@{ version = $policy.version; services = $newItems } | ConvertTo-Json -Depth 4 |
    Set-Content -LiteralPath $state -Encoding UTF8
exit 0
