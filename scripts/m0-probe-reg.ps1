# Core X M0 secondary probe: registry settings that explain svchost grouping and memory management.
# ASCII only, PowerShell 5.1 compatible. POSTs JSON to the M0 report server.
param([string]$Name = 'reg-probe', [string]$PostUrl = 'http://10.0.2.2:18080/report?name=')
$ErrorActionPreference = 'Continue'
function Get-Bag([string]$path, [string]$filter = '') {
    $bag = [ordered]@{}
    try {
        $item = Get-ItemProperty -LiteralPath $path -ErrorAction Stop
        foreach ($pr in $item.PSObject.Properties) {
            if ($pr.Name -like 'PS*') { continue }
            if ($filter -and $pr.Name -notmatch $filter) { continue }
            $v = $pr.Value
            if ($v -is [byte[]]) { $v = [BitConverter]::ToString($v) }
            $bag[$pr.Name] = $v
        }
    } catch { $bag['_error'] = $_.Exception.Message }
    return $bag
}
$svchostGroups = [ordered]@{}
try {
    $sv = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Svchost' -ErrorAction Stop
    foreach ($pr in $sv.PSObject.Properties) {
        if ($pr.Name -like 'PS*') { continue }
        $svchostGroups[$pr.Name] = @($pr.Value)
    }
} catch { $svchostGroups['_error'] = $_.Exception.Message }
$pagefiles = @()
try { $pagefiles = @(Get-CimInstance Win32_PageFileUsage -ErrorAction Stop | ForEach-Object { [ordered]@{ name = $_.Name; allocatedMB = $_.AllocatedBaseSize; currentUsageMB = $_.CurrentUsage; peakUsageMB = $_.PeakUsage } }) } catch { }
$osVer = Get-Bag 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' '^(CurrentBuild|UBR|DisplayVersion|ProductName|EditionID|InstallationType|BuildLabEx)$'
$res = [ordered]@{
    schema             = 'corex/m0-reg-probe.v1'
    name               = $Name
    computerName       = $env:COMPUTERNAME
    collectedAtUtc     = (Get-Date).ToUniversalTime().ToString('o')
    osVersion          = $osVer
    memoryManagement   = Get-Bag 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
    controlSplitValues = Get-Bag 'HKLM:\SYSTEM\CurrentControlSet\Control' 'SvcHost|Split'
    deviceGuard        = Get-Bag 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard'
    pagefiles          = $pagefiles
    svchostGroups      = $svchostGroups
}
$json = $res | ConvertTo-Json -Depth 8
try {
    Invoke-RestMethod -Uri ($PostUrl + $Name) -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($json)) -ContentType 'application/json; charset=utf-8' -TimeoutSec 30 | Out-Null
    Write-Output ("reg probe posted: " + $Name)
} catch {
    Write-Output ("reg probe post failed: " + $_.Exception.Message)
}
