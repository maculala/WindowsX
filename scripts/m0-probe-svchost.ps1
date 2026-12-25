# Core X M0 secondary probe: which services carry SvcHostSplitDisable (mechanism behind grouped svchost).
# ASCII only, PowerShell 5.1 compatible. POSTs JSON to the M0 report server.
param([string]$Name = 'svchost-probe', [string]$PostUrl = 'http://10.0.2.2:18080/report?name=')
$ErrorActionPreference = 'Continue'
$keys = @(Get-ChildItem -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services' -ErrorAction SilentlyContinue)
$rows = New-Object System.Collections.ArrayList
foreach ($k in $keys) {
    $p = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue
    if ($p -and ($p.PSObject.Properties.Name -contains 'SvcHostSplitDisable')) {
        [void]$rows.Add([ordered]@{ name = [string]$k.PSChildName; value = [int]$p.SvcHostSplitDisable })
    }
}
$res = [ordered]@{
    schema                 = 'corex/m0-svchost-probe.v1'
    name                   = $Name
    computerName           = $env:COMPUTERNAME
    collectedAtUtc         = (Get-Date).ToUniversalTime().ToString('o')
    totalServiceKeys       = $keys.Count
    withSvcHostSplitDisable = $rows.Count
    value1                 = @($rows | Where-Object { $_.value -eq 1 }).Count
    value0                 = @($rows | Where-Object { $_.value -eq 0 }).Count
    services               = @($rows | Sort-Object name)
}
$json = $res | ConvertTo-Json -Depth 6
try {
    Invoke-RestMethod -Uri ($PostUrl + $Name) -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($json)) -ContentType 'application/json; charset=utf-8' -TimeoutSec 30 | Out-Null
    Write-Output ("probe posted: " + $Name + " rows=" + $rows.Count)
} catch {
    Write-Output ("probe post failed: " + $_.Exception.Message)
}
