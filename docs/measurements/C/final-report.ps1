param([string]$Name='runC-final',[switch]$Elevated)
$ErrorActionPreference='Continue'
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $a = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Name ' + $Name + ' -Elevated'
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $a | Out-Null
    exit 0
}
function RT([string]$p){ if(Test-Path -LiteralPath $p){ [IO.File]::ReadAllText($p) } else { '' } }
function J([string]$p){ $t=RT $p; if($t){ try { $t | ConvertFrom-Json } catch { $null } } else { $null } }
function H([string]$p){ if(Test-Path -LiteralPath $p){ (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash } else { '' } }
$root='C:\Windows\CoreX'; $eng="$root\system\engine\CoreXEngine.ps1"
$r=[ordered]@{ name=$Name; time=(Get-Date).ToString('o'); user="$env:USERDOMAIN\$env:USERNAME"; computer=$env:COMPUTERNAME }
$r.exeHash=H "$root\shell\CoreXComponents.exe"; $r.psm1Hash=H "$root\system\engine\CoreXEngine.psm1"; $r.ps1Hash=H "$root\system\engine\CoreXEngine.ps1"; $r.tiHash=H "$root\bin\corex-ti.exe"
$r.applied=(RT "$root\c-applied.txt").Trim()
$r.state=J "$root\state.json"
$h=J "$root\history.json"
$r.history=@(); if($h){ $i=0; foreach($t in @($h.transactions)){ $i++; if($i -gt @($h.transactions).Count-10){ $r.history += [ordered]@{ id=$t.id; action=$t.action; status=$t.status; undone=$t.undone; changes=@($t.changes).Count; errors=@($t.errors).Count; started=$t.startedAtUtc; finished=$t.finishedAtUtc; target=$t.targetTransaction; prevShell=$t.prevShellMode; prevRestored=$t.prevRestoredAll; tag=$t.tag } } } }
$r.selection=J "$root\selection.json"; $r.uiSelection=J (Join-Path $env:LOCALAPPDATA 'CoreX\selection.json'); $r.uiResult=J (Join-Path $env:LOCALAPPDATA 'CoreX\ui-result.json')
$r.shellMode=(Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name Shell -ErrorAction SilentlyContinue).Shell
$r.native=[ordered]@{ dps=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\DPS' -Name Start -ErrorAction SilentlyContinue).Start; wlan=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\WlanSvc' -Name Start -ErrorAction SilentlyContinue).Start; spooler=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\Spooler' -Name Start -ErrorAction SilentlyContinue).Start; wsearch=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\WSearch' -Name Start -ErrorAction SilentlyContinue).Start; edge=(Test-Path 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'); edgeDesktop=(Test-Path 'C:\Users\Public\Desktop\Microsoft Edge.lnk'); hiberfil=(Test-Path 'C:\hiberfil.sys'); onedrive=(Test-Path 'C:\Program Files\Microsoft OneDrive\OneDrive.exe') }
$r.processes=@(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'CoreXComponents|corex-ti|rs-shell|rust-explorer|topbar' } | ForEach-Object { $_.ProcessName })
$r.corexServices=@(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'CoreXComponents' } | ForEach-Object { $_.Name })
$r.selfHealTask=((cmd.exe /c "schtasks /query /tn CoreXSelfHeal 2>&1") | Out-String).Trim()
function Run-Engine([string[]]$Extra,[string]$OutFile){
    Remove-Item -LiteralPath $OutFile -ErrorAction SilentlyContinue
    $a=@('-NoProfile','-ExecutionPolicy','Bypass','-File',$eng)+$Extra+@('-OutFile',$OutFile)
    $p=Start-Process -FilePath 'powershell.exe' -ArgumentList $a -WindowStyle Hidden -PassThru
    if(-not $p.WaitForExit(180000)){ try{$p.Kill()}catch{}; return @{timeout=$true} }
    return (J $OutFile)
}
$r.verifyAll=Run-Engine @('-VerifyAll') (Join-Path $env:TEMP 'f-all.json')
$r.verifyDrift=Run-Engine @('-VerifyDrift') (Join-Path $env:TEMP 'f-drift.json')
$r.engineLogTail=if(Test-Path "$root\engine.log"){ [string](Get-Content "$root\engine.log" -Tail 20 | Out-String) } else { '' }
$r.baselineExists=(Test-Path "$root\baseline-online.json")
$json=$r | ConvertTo-Json -Depth 12
Set-Content -LiteralPath "$root\c-final-report.json" -Value $json -Encoding UTF8
try { $bytes=[Text.Encoding]::UTF8.GetBytes($json); Invoke-RestMethod -Uri ("http://10.0.2.2:18080/report?name=" + $Name) -Method Post -Body $bytes -ContentType 'application/json; charset=utf-8' -TimeoutSec 10 | Out-Null } catch { }
exit 0
