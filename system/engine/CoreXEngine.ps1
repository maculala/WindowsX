# Core X Engine entry point. ASCII-only, Windows PowerShell 5.1 compatible.
# Usage examples:
#   powershell -NoProfile -ExecutionPolicy Bypass -File CoreXEngine.ps1 -ApplyPlan -Selection C:\Windows\CoreX\selection.json -Phases postsetup,runtime
#   CoreXEngine.ps1 -RestoreAll
#   CoreXEngine.ps1 -VerifyAll
#   CoreXEngine.ps1 -UndoLast
[CmdletBinding()]
param(
    [switch]$ApplyPlan,
    [switch]$RestoreAll,
    [switch]$UndoLast,
    [switch]$VerifyAll,
    [switch]$VerifySelection,
    [switch]$VerifyDrift,
    [string]$Selection = '',
    [string]$Profile = '',
    [string]$Catalog = 'C:\Windows\CoreX\catalog\components.json',
    [string]$StateDir = 'C:\Windows\CoreX',
    [string]$CoreXRoot = 'C:\Windows\CoreX',
    [string]$VaultPath = '',
    [string]$ManifestPath = '',
    [string]$OfflineBaseline = '',
    [string]$FakeSystem = '',
    [string]$Phases = 'all',
    [switch]$DryRun,
    [switch]$NoReboot,
    [switch]$SkipIfNoChange,
    [switch]$UseTi,
    [switch]$NoTi,
    [switch]$VerboseTi,
    [string]$InteractiveUser = '',
    [string]$HistoryTag = '',
    [string]$OutFile = ''
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'CoreXEngine.psm1') -Force
$r = Invoke-CxMain -ApplyPlan:$ApplyPlan -RestoreAll:$RestoreAll -UndoLast:$UndoLast -VerifyAll:$VerifyAll -VerifySelection:$VerifySelection -VerifyDrift:$VerifyDrift `
    -Selection $Selection -Profile $Profile -Catalog $Catalog -StateDir $StateDir -CoreXRoot $CoreXRoot `
    -VaultPath $VaultPath -ManifestPath $ManifestPath -OfflineBaseline $OfflineBaseline -FakeSystem $FakeSystem `
    -Phases $Phases -DryRun:$DryRun -NoReboot:$NoReboot -SkipIfNoChange:$SkipIfNoChange -UseTi:$UseTi -NoTi:$NoTi -VerboseTi:$VerboseTi -InteractiveUser $InteractiveUser -HistoryTag $HistoryTag
$json = $r.result | ConvertTo-Json -Depth 14
if ($OutFile) {
    $dir = Split-Path -Parent $OutFile
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    [System.IO.File]::WriteAllText($OutFile, $json, (New-Object System.Text.UTF8Encoding($false)))
}
Write-Output $json
exit $r.exitCode
