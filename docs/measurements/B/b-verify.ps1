param([string]$ReportName='b',[switch]$Elevated)
$principal=New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
  if(-not $Elevated){
    $a = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -ReportName "' + $ReportName + '" -Elevated'
    Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -ArgumentList $a | Out-Null
    exit
  }
}
$ErrorActionPreference='Continue'
function RT([string]$p){ if(Test-Path -LiteralPath $p){ return [IO.File]::ReadAllText($p) } else { return '' } }
function Tail([string]$t,[int]$n){ if($t.Length -le $n){ return $t } else { return $t.Substring($t.Length-$n) } }
$r=@{ name=$ReportName }
try {
  $r.computer=$env:COMPUTERNAME
  $r.user="$env:USERDOMAIN\$env:USERNAME"
  $r.time=(Get-Date).ToString('o')
  $r.admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  $base='C:\Windows\CoreX'
  $r.selection=RT "$base\selection.json"
  $r.state=RT "$base\state.json"
  $r.history=Tail (RT "$base\history.json") 4000
  $r.postsetupDone=RT "$base\postsetup.done"
  $r.postsetupLog=Tail (RT "$base\postsetup.log") 6000
  $r.engineLog=Tail (RT "$base\engine.log") 7000
  $r.installLog=Tail (RT "$base\install.log") 7000
  $r.provisionLog=RT "$base\provision.log"
  $r.provisionPs1Exists=Test-Path -LiteralPath "$base\provision.ps1"
  $r.installLogX=RT 'C:\install.log'
  $r.localeFlag=RT "$base\locale.flag"
  $r.shellModeFile=RT "$base\shell.mode"
  $r.offlineReport=Tail (RT "$base\offline-report.json") 4000
  $r.baselineOfflineExists=Test-Path -LiteralPath "$base\baseline-offline.json"
  $r.baselineOnlineExists=Test-Path -LiteralPath "$base\baseline-online.json"
  try {
    $rep=RT "$base\offline-report.json"
    if($rep){ $o=$rep | ConvertFrom-Json; $r.offlineApplySummary=@{errors=@($o.errors);warnings=@($o.warnings);activeControlSet=$o.activeControlSet;selectCurrent=$o.selectCurrent} }
  } catch { $r.offlineSummaryError=$_.Exception.Message }
  $u=RT 'C:\Windows\Panther\Unattend.xml'
  $r.unattendExists=($u.Length -gt 0)
  if($u){
    function Pick([string]$pat){ $m=[regex]::Match($u,$pat,[Text.RegularExpressions.RegexOptions]::Singleline); if($m.Success){ return $m.Groups[1].Value } else { return '' } }
    $r.unattend=@{
      computerName=(Pick '<ComputerName>([^<]*)</ComputerName>')
      timeZone=(Pick '<TimeZone>([^<]*)</TimeZone>')
      name=(Pick '<LocalAccount[^>]*>.*?<Name>([^<]*)</Name>')
      inputLocale=(Pick '<InputLocale>([^<]*)</InputLocale>')
      userLocale=(Pick '<UserLocale>([^<]*)</UserLocale>')
      systemLocale=(Pick '<SystemLocale>([^<]*)</SystemLocale>')
      autoLogon=($u -match '<AutoLogon>')
      autoLogonEnabled=(Pick '<AutoLogon>.*?<Enabled>([^<]*)</Enabled>')
      productKey=($u -match '<ProductKey>')
      productKeyValue=(Pick '<ProductKey><Key>([^<]*)</Key>')
      imageIndex=(Pick '<Key>/IMAGE/INDEX</Key><Value>([^<]*)</Value>')
      placeholdersLeft=($u -match '\{\{')
      passwordPresent=($u -match '<Password>\s*<Value>')
    }
  }
  $wl=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -ErrorAction SilentlyContinue
  $r.winlogon=@{
    autoAdminLogon=$wl.AutoAdminLogon; defaultUserName=$wl.DefaultUserName; defaultDomainName=$wl.DefaultDomainName;
    defaultPasswordPresent=($null -ne $wl.DefaultPassword); defaultPasswordLength=$(if($wl.DefaultPassword){("$($wl.DefaultPassword)").Length}else{0})
    shell=$wl.Shell; autoRestartShell=$wl.AutoRestartShell
  }
  $r.hkcuWinlogonShell=(Get-ItemProperty 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Winlogon' -ErrorAction SilentlyContinue).Shell
  $r.hkcuLocaleName=(Get-ItemProperty 'HKCU:\Control Panel\International' -ErrorAction SilentlyContinue).LocaleName
  $r.systemLocale=(Get-WinSystemLocale -ErrorAction SilentlyContinue).Name
  $r.culture=(Get-Culture).Name
  $r.timeZone=(Get-TimeZone -ErrorAction SilentlyContinue).Id
  $r.tasks=@()
  foreach($t in 'CoreXPostSetup','topbar','rs-overlay','WinRust-update','CoreXTheme','CoreXSelfHeal'){
    & "$env:SystemRoot\System32\schtasks.exe" /query /tn $t *> $null
    $r.tasks += @{ name=$t; exists=($LASTEXITCODE -eq 0) }
  }
  $r.scheduledTasks=@()
  foreach($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue)){
    if($t.TaskName -match 'CoreX|topbar|rs-|WinRust'){ $r.scheduledTasks += @{ name=$t.TaskName; path=$t.TaskPath; state=[string]$t.State; runLevel=[string]$t.Principal.RunLevel; logonType=[string]$t.Principal.LogonType; userId=[string]$t.Principal.UserId } }
  }
  $svc=@{}
  foreach($n in 'wuauserv','UsoSvc','WaaSMedicSvc','DoSvc','InventorySvc','WinDefend','WdFilter','WdNisDrv','WdNisSvc','Sense','SecurityHealthService','MDCoreSvc','Spooler','PrintNotify','edgeupdate','edgeupdatem','MicrosoftEdgeElevationService'){
    $p="HKLM:\SYSTEM\CurrentControlSet\Services\$n"
    if(Test-Path -LiteralPath $p){ $o=Get-ItemProperty -LiteralPath $p -ErrorAction SilentlyContinue; $svc[$n]=@($o.Start) } else { $svc[$n]=$null }
  }
  $r.services=$svc
  $r.threshold=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -ErrorAction SilentlyContinue).SvcHostSplitThresholdInKB
  $r.defenderBin=(Test-Path -LiteralPath 'C:\Program Files\Windows Defender\MsMpEng.exe')
  $pol=@{}
  foreach($k in @('HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender','HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection','HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Defender')){
    if(Test-Path -LiteralPath $k){ $o=Get-ItemProperty -LiteralPath $k; foreach($pr in $o.PSObject.Properties){ if($pr.Name -notmatch '^PS'){ $pol[$k+'\'+$pr.Name]=$pr.Value } } } else { $pol[$k]='missing' }
  }
  $r.defenderPolicies=$pol
  $r.perUser=@()
  foreach($k in @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services' -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^(WpnUserService|CDPUserSvc|BcastDVRUserService|PrintWorkflowUserSvc|BluetoothUserService)(_[0-9a-fA-F]{4,12})?$' })){ $r.perUser += @{ name=$k.PSChildName; start=(Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue).Start } }
  $r.edgeQuarantine=@(Get-ChildItem 'C:\Windows\CoreX\quarantine\edge\dirs' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
  $r.edgeMsedge=(Test-Path -LiteralPath 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe')
  $r.winrustDirs=@()
  foreach($d in 'C:\Program Files\rust-explorer','C:\Program Files\rtaskmgr','C:\Program Files\rust-settings','C:\Program Files\rust-shortcuts','C:\Program Files\topbar'){ $r.winrustDirs += @{ dir=$d; exists=(Test-Path -LiteralPath $d) } }
  $r.rsProcesses=@(Get-Process -Name 'rs-shell','rust-explorer','topbar' -ErrorAction SilentlyContinue | ForEach-Object { $_.ProcessName })
  $r.userProfile=Test-Path -LiteralPath "$env:USERPROFILE"
  $eng="$base\system\engine\CoreXEngine.ps1"
  if(Test-Path -LiteralPath $eng){
    $v=& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $eng -VerifySelection -Selection "$base\selection.json" 2>&1 | Out-String
    $r.verifySelectionCode=$LASTEXITCODE
    $r.verifySelectionOut=Tail $v 5000
  }
  $r.corexFiles=@(Get-ChildItem "$base" -File -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
  $r.files=@()
  foreach($f in 'C:\Windows\CoreX\selection.json','C:\Windows\CoreX\baseline-offline.json','C:\Windows\CoreX\baseline-online.json','C:\Windows\CoreX\state.json','C:\Windows\CoreX\history.json','C:\Windows\CoreX\install.log','C:\Windows\CoreX\postsetup.done','C:\Windows\CoreX\provision.log','C:\Windows\Panther\Unattend.xml'){ $exf=Test-Path -LiteralPath $f; $bf=0; if($exf){ $bf=(Get-Item -LiteralPath $f).Length }; $r.files += @{ path=$f; exists=$exf; bytes=$bf } }
} catch { $r.error=$_.Exception.Message; $r.stack=$_.ScriptStackTrace }
try {
  $body=$r | ConvertTo-Json -Depth 6
  $bytes=[Text.Encoding]::UTF8.GetBytes($body)
  Invoke-WebRequest -Uri ('http://10.0.2.2:18080/report?name='+$ReportName) -Method Post -Body $bytes -ContentType 'application/json; charset=utf-8' -UseBasicParsing | Out-Null
  Write-Output "report posted: $ReportName"
} catch { Write-Output ("report post failed: " + $_.Exception.Message) }
