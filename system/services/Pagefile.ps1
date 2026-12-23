# Core X pagefile policy: low-RAM machines keep a real pagefile for Setup/OOBE and heavy apps;
# 8 GB+ machines keep a small 1 GB pagefile to save disk space.
$ramGB = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
$sizeMB = if ($ramGB -lt 6) { 3072 } else { 1024 }
$key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
New-ItemProperty -LiteralPath $key -Name PagingFiles -Value @("C:\pagefile.sys $sizeMB $sizeMB") -PropertyType MultiString -Force | Out-Null
New-ItemProperty -LiteralPath $key -Name AutomaticManagedPagefile -Value 0 -PropertyType DWord -Force | Out-Null
Write-Output ("pagefile {0} MB (RAM {1} GB)" -f $sizeMB, $ramGB)
