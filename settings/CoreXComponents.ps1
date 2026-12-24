# Core X Components backend: удалить/вернуть компоненты Windows. Запускается elevated.
param([string]$Action='')
$ErrorActionPreference = 'Continue'
$root = $env:SystemRoot
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]'Administrator')) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Action `"$Action`""
    exit
}

$log = Join-Path $root 'CoreX\components.log'
$store = Join-Path $root 'CoreX\store.ps1'
$payload = Join-Path $root 'CoreX\shell'
function L([string]$m) { try { Add-Content -Path $log -Value ("{0} {1}" -f (Get-Date).ToString('s'), $m) } catch {} }
function Run([scriptblock]$b) { try { & $b; L 'ok' } catch { L ("fail: " + $_.Exception.Message); [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Core X') | Out-Null } }

function Appx-Installed([string]$name) { return [bool](Get-AppxPackage -Name $name -ErrorAction SilentlyContinue) }
function Feature-Name([string]$n) { (Get-WindowsOptionalFeature -Online -FeatureName $n -ErrorAction SilentlyContinue).State -eq 'Enabled' }
function Edge-Path { Test-Path "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe" }
function OneDrive-Path { Test-Path "$env:SystemRoot\System32\OneDriveSetup.exe" -or (Test-Path "$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe") }
function Defender-On { (Get-Service WinDefend -ErrorAction SilentlyContinue).Status -eq 'Running' }

function Remove-Store {
    L 'remove store'
    foreach ($n in 'InstallService','storsvc','ClipSVC','wlidsvc') { Stop-Svc $n }
    foreach ($n in 'Microsoft.WindowsStore','Microsoft.StorePurchaseApp','Microsoft.DesktopAppInstaller') {
        Get-AppxPackage -AllUsers -Name $n -ErrorAction SilentlyContinue | ForEach-Object { Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction SilentlyContinue }
        Get-AppxProvisionedPackage -Online | Where-Object DisplayName -eq $n | ForEach-Object { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction SilentlyContinue }
    }
}
function Restore-Store { L 'restore store'; foreach ($n in 'InstallService','storsvc','ClipSVC','wlidsvc') { & sc.exe config $n start= demand 2>$null | Out-Null }; if (Test-Path $store) { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $store } }
function Remove-Xbox {
    L 'remove xbox'
    foreach ($n in 'XblAuthManager','XblGameSave','XboxNetApiSvc','XboxGipSvc','GamingServices','GameInputSvc') { Stop-Svc $n }
    foreach ($n in 'Microsoft.GamingServices','Microsoft.XboxIdentityProvider','Microsoft.Xbox.TCUI','Microsoft.GamingApp') {
        Get-AppxPackage -AllUsers -Name $n -ErrorAction SilentlyContinue | ForEach-Object { Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction SilentlyContinue }
        Get-AppxProvisionedPackage -Online | Where-Object DisplayName -eq $n | ForEach-Object { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction SilentlyContinue }
    }
    $msi = Join-Path $payload 'GameInputRedist.msi'
    if (Test-Path $msi) { Start-Process msiexec.exe -ArgumentList "/x `"$msi`" /qn /norestart" -Wait }
}
function Restore-Xbox { L 'restore xbox'; foreach ($n in 'XblAuthManager','XblGameSave','XboxNetApiSvc','XboxGipSvc','GamingServices','GameInputSvc') { & sc.exe config $n start= demand 2>$null | Out-Null }; if (Test-Path $store) { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $store }; $msi = Join-Path $payload 'GameInputRedist.msi'; if (Test-Path $msi) { Start-Process msiexec.exe -ArgumentList "/i `"$msi`" /qn /norestart" -Wait } }
function Remove-Apps {
    L 'remove apps'
    foreach ($n in 'Microsoft.Windows.Photos','Microsoft.WindowsCalculator','Microsoft.WindowsNotepad','Microsoft.Paint','Microsoft.WindowsTerminal') {
        Get-AppxPackage -AllUsers -Name $n -ErrorAction SilentlyContinue | ForEach-Object { Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction SilentlyContinue }
        Get-AppxProvisionedPackage -Online | Where-Object DisplayName -eq $n | ForEach-Object { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction SilentlyContinue }
    }
}
function Restore-Apps { L 'restore apps'; Restore-Store }
function Remove-Edge {
    L 'remove edge'
    foreach ($s in 'edgeupdate','edgeupdatem','MicrosoftEdgeElevationService') { & sc.exe stop $s 2>$null | Out-Null; & sc.exe config $s start= disabled 2>$null | Out-Null }
    & taskkill.exe /f /im msedge.exe 2>$null | Out-Null; & taskkill.exe /f /im MicrosoftEdgeUpdate.exe 2>$null | Out-Null
    foreach ($d in "${env:ProgramFiles(x86)}\Microsoft\Edge","${env:ProgramFiles(x86)}\Microsoft\EdgeUpdate","${env:ProgramFiles(x86)}\Microsoft\EdgeCore") { if (Test-Path $d) { Remove-Item -Recurse -Force $d -ErrorAction SilentlyContinue } }
    foreach ($u in 'Edge','Microsoft Edge') { Get-ChildItem "$env:ProgramData\Microsoft\Windows\Start Menu\Programs","$env:PUBLIC\Desktop" -Filter "$u.lnk" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue }
}
function Restore-Edge {
    L 'restore edge'
    $wg = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($wg) { & $wg.Source install --id Microsoft.Edge -e --silent --accept-package-agreements --accept-source-agreements }
    else { Start-Process 'https://www.microsoft.com/edge' }
}
function Remove-Defender {
    L 'disable defender'
    foreach ($s in 'WinDefend','WdNisSvc','Sense','SecurityHealthService','wscsvc') { & sc.exe stop $s 2>$null | Out-Null; & sc.exe config $s start= disabled 2>$null | Out-Null }
    New-Item 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender' -Force | Out-Null
    Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender' DisableAntiSpyware 1 -Type DWord -Force
    Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection' DisableRealtimeMonitoring 1 -Type DWord -Force -ErrorAction SilentlyContinue
}
function Restore-Defender {
    L 'enable defender'
    foreach ($p in 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender','HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection') { if (Test-Path $p) { Remove-ItemProperty $p DisableAntiSpyware,DisableRealtimeMonitoring -ErrorAction SilentlyContinue } }
    foreach ($s in 'WinDefend','WdNisSvc','Sense','SecurityHealthService','wscsvc') { & sc.exe config $s start= auto 2>$null | Out-Null }
    Start-Service WinDefend -ErrorAction SilentlyContinue
}
function Remove-OneDrive {
    L 'remove onedrive'
    & taskkill.exe /f /im OneDrive.exe 2>$null | Out-Null
    if (Test-Path "${env:SystemRoot}\System32\OneDriveSetup.exe") { Start-Process "${env:SystemRoot}\System32\OneDriveSetup.exe" -ArgumentList '/uninstall' -Wait }
    Remove-Item "$env:LOCALAPPDATA\Microsoft\OneDrive" -Recurse -Force -ErrorAction SilentlyContinue
}
function Restore-OneDrive {
    L 'restore onedrive'
    $exe = Join-Path $payload 'OneDriveSetup.exe'
    if (-not (Test-Path $exe)) { $exe = Join-Path $env:TEMP 'OneDriveSetup.exe'; Invoke-WebRequest -Uri 'https://go.microsoft.com/fwlink/?linkid=844652' -OutFile $exe -UseBasicParsing }
    Start-Process -FilePath $exe -ArgumentList '/silent' -Wait
}
function Disable-Feature([string]$n) { L "disable $n"; Disable-WindowsOptionalFeature -Online -FeatureName $n -Remove -NoRestart -ErrorAction SilentlyContinue | Out-Null }
function Enable-Feature([string]$n) { L "enable $n"; Enable-WindowsOptionalFeature -Online -FeatureName $n -NoRestart -ErrorAction SilentlyContinue | Out-Null }
function Remove-BitLocker { L 'disable bitlocker'; & sc.exe config BDESVC start= disabled 2>$null | Out-Null; New-Item 'HKLM:\SOFTWARE\Policies\Microsoft\FVE' -Force | Out-Null; Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\FVE' DisableFVE 1 -Type DWord -Force }
function Restore-BitLocker { L 'enable bitlocker'; & sc.exe config BDESVC start= demand 2>$null | Out-Null; Remove-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\FVE' DisableFVE -ErrorAction SilentlyContinue }
function Remove-HyperV { Disable-Feature 'Microsoft-Hyper-V-All' }
function Restore-HyperV { Enable-Feature 'Microsoft-Hyper-V-All' }
function Remove-WSL { Disable-Feature 'Microsoft-Windows-Subsystem-Linux'; Disable-Feature 'VirtualMachinePlatform' }
function Restore-WSL { Enable-Feature 'VirtualMachinePlatform'; Enable-Feature 'Microsoft-Windows-Subsystem-Linux' }
function Remove-Speech { Disable-Feature 'Speech'; Disable-Feature 'Speech_OneCore' }
function Restore-Speech { Enable-Feature 'Speech'; Enable-Feature 'Speech_OneCore' }
function Remove-SmartScreen { L 'disable smartscreen'; New-Item 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Force | Out-Null; Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' EnableSmartScreen 0 -Type DWord -Force; Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' SmartScreenEnabled 'Off' -Force }
function Restore-SmartScreen { L 'enable smartscreen'; Remove-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' EnableSmartScreen,SmartScreenEnabled -ErrorAction SilentlyContinue }
function Remove-WU { L 'disable wu'; if (Test-Path (Join-Path $root 'CoreX\wublock.cmd')) { & cmd.exe /c "`"$(Join-Path $root 'CoreX\wublock.cmd')`"" } }
function Restore-WU {
    L 'enable wu'
    foreach ($s in 'wuauserv','UsoSvc','DoSvc','WaaSMedicSvc') { & sc.exe config $s start= demand 2>$null | Out-Null }
    Start-Service wuauserv -ErrorAction SilentlyContinue
    Remove-Item 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -Recurse -Force -ErrorAction SilentlyContinue
    foreach ($t in 'Microsoft Compatibility Appraiser','ProgramDataUpdater','StartupAppTask','QueueReporting') { Get-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue | Enable-ScheduledTask -ErrorAction SilentlyContinue }
}
function Remove-WinSxS { L 'winsxs cleanup'; & dism.exe /Online /Cleanup-Image /StartComponentCleanup /ResetBase /NoRestart | Out-String | Out-Null }
function Restore-WinSxS { [Windows.Forms.MessageBox]::Show('Component Store нельзя вернуть кнопкой: он удаляется безвозвратно. Восстановление возможно только установкой/обновлением Windows или из ISO (DISM /RestoreHealth /Source).', 'Core X') | Out-Null }
function Stop-Svc([string]$n, [string]$start='disabled') { & sc.exe stop $n 2>$null | Out-Null; & sc.exe config $n start= $start 2>$null | Out-Null }
function Start-Svc([string]$n, [string]$start='demand') { & sc.exe config $n start= $start 2>$null | Out-Null; Start-Service $n -ErrorAction SilentlyContinue }
function Remove-PrintSpooler { L 'disable spooler'; Stop-Svc Spooler }
function Restore-PrintSpooler { L 'enable spooler'; Start-Svc Spooler 'auto' }
function Remove-WER { L 'disable wer'; Stop-Svc WerSvc }
function Restore-WER { L 'enable wer'; Start-Svc WerSvc 'manual' }
function Remove-RemoteRegistry { L 'disable remoteregistry'; Stop-Svc RemoteRegistry }
function Restore-RemoteRegistry { L 'enable remoteregistry'; Start-Svc RemoteRegistry 'demand' }
function Remove-MediaSharing { L 'disable wmpnetworksvc'; Stop-Svc WMPNetworkSvc }
function Restore-MediaSharing { L 'enable wmpnetworksvc'; Start-Svc WMPNetworkSvc 'manual' }
function Remove-GameDVR {
    L 'disable gamedvr'
    New-Item 'HKCU:\System\GameConfigStore' -Force | Out-Null
    Set-ItemProperty 'HKCU:\System\GameConfigStore' GameDVR_Enabled 0 -Type DWord -Force
    New-Item 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' -Force | Out-Null
    Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' AllowGameDVR 0 -Type DWord -Force
}
function Restore-GameDVR {
    L 'enable gamedvr'
    Set-ItemProperty 'HKCU:\System\GameConfigStore' GameDVR_Enabled 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Remove-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' AllowGameDVR -ErrorAction SilentlyContinue
}
function Remove-Hibernation { L 'hibernation off'; & powercfg.exe /h off }
function Restore-Hibernation { L 'hibernation on'; & powercfg.exe /h on }
function Remove-Search { L 'disable wsearch'; Stop-Svc WSearch }
function Restore-Search { L 'enable wsearch'; Start-Svc WSearch 'auto' }
$bgServices = @(
    @('CDPSvc','demand'), @('WpnService','demand'), @('MapsBroker','auto'), @('RetailDemo','demand'),
    @('WalletService','demand'), @('SCardSvr','demand'), @('ScDeviceEnum','demand'), @('WbioSrvc','demand'),
    @('SensorService','demand'), @('SensorDataService','demand'), @('SensrSvc','demand'), @('PhoneSvc','demand'),
    @('RmSvc','demand'), @('WpcMonSvc','demand'), @('DPS','auto'), @('WdiServiceHost','demand'),
    @('WdiSystemHost','auto'), @('diagtrack','auto'), @('UnistoreSvc','demand'), @('UserDataSvc','demand'),
    @('OneSyncSvc','demand'), @('PimIndexMaintenanceSvc','demand'), @('BcastDVRUserService','demand'),
    @('XblAuthManager','demand'), @('XblGameSave','demand'), @('XboxNetApiSvc','demand'), @('XboxGipSvc','demand'),
    @('GamingServices','demand'), @('GameInputSvc','demand'), @('InstallService','demand'), @('storsvc','demand'),
    @('ClipSVC','demand'), @('wlidsvc','demand')
)
function Remove-BackgroundServices {
    L 'disable background services'
    foreach ($s in $bgServices) { Stop-Svc $s[0] }
    New-Item 'HKLM:\SOFTWARE\CoreX' -Force | Out-Null
    Set-ItemProperty 'HKLM:\SOFTWARE\CoreX' ServicesTrim 1 -Type DWord -Force
}
function Restore-BackgroundServices {
    L 'enable background services'
    foreach ($s in $bgServices) { & sc.exe config $s[0] start= $s[1] 2>$null | Out-Null }
    New-Item 'HKLM:\SOFTWARE\CoreX' -Force | Out-Null
    Set-ItemProperty 'HKLM:\SOFTWARE\CoreX' ServicesTrim 0 -Type DWord -Force
}

$items = @(
    @{Name='Microsoft Store'; Status={ if (Appx-Installed 'Microsoft.WindowsStore') {'Установлен'} else {'Удалён'} }; Del='Remove-Store'; Res='Restore-Store'},
    @{Name='Xbox / GamingServices / GameInput'; Status={ if ((Appx-Installed 'Microsoft.GamingServices') -and (Appx-Installed 'Microsoft.XboxIdentityProvider')) {'Установлен'} else {'Удалён'} }; Del='Remove-Xbox'; Res='Restore-Xbox'},
    @{Name='Базовые UWP-приложения'; Status={ if (Appx-Installed 'Microsoft.Windows.Photos') {'Установлены'} else {'Удалены'} }; Del='Remove-Apps'; Res='Restore-Apps'},
    @{Name='Microsoft Edge'; Status={ if (Edge-Path) {'Установлен'} else {'Удалён'} }; Del='Remove-Edge'; Res='Restore-Edge'},
    @{Name='Windows Defender'; Status={ if (Defender-On) {'Включён'} else {'Выключен'} }; Del='Remove-Defender'; Res='Restore-Defender'},
    @{Name='OneDrive'; Status={ if (OneDrive-Path) {'Есть'} else {'Удалён'} }; Del='Remove-OneDrive'; Res='Restore-OneDrive'},
    @{Name='SmartScreen'; Status={ if ((Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Name EnableSmartScreen -ErrorAction SilentlyContinue).EnableSmartScreen -eq 0) {'Выключен'} else {'Включён'} }; Del='Remove-SmartScreen'; Res='Restore-SmartScreen'},
    @{Name='BitLocker'; Status={ if ((Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\FVE' -Name DisableFVE -ErrorAction SilentlyContinue).DisableFVE -eq 1) {'Выключен'} else {'Включён'} }; Del='Remove-BitLocker'; Res='Restore-BitLocker'},
    @{Name='Hyper-V'; Status={ if (Feature-Name 'Microsoft-Hyper-V-All') {'Включён'} else {'Отключён'} }; Del='Remove-HyperV'; Res='Restore-HyperV'},
    @{Name='WSL2'; Status={ if (Feature-Name 'Microsoft-Windows-Subsystem-Linux') {'Включён'} else {'Отключён'} }; Del='Remove-WSL'; Res='Restore-WSL'},
    @{Name='Speech'; Status={ if (Feature-Name 'Speech') {'Включён'} else {'Отключён'} }; Del='Remove-Speech'; Res='Restore-Speech'},
    @{Name='Windows Update'; Status={ if ((Get-Service wuauserv -ErrorAction SilentlyContinue).StartType -eq 'Disabled') {'Выключен'} else {'Включён'} }; Del='Remove-WU'; Res='Restore-WU'},
    @{Name='Print Spooler'; Status={ if ((Get-Service Spooler -ErrorAction SilentlyContinue).StartType -eq 'Disabled') {'Выключен'} else {'Включён'} }; Del='Remove-PrintSpooler'; Res='Restore-PrintSpooler'},
    @{Name='Windows Error Reporting'; Status={ if ((Get-Service WerSvc -ErrorAction SilentlyContinue).StartType -eq 'Disabled') {'Выключен'} else {'Включён'} }; Del='Remove-WER'; Res='Restore-WER'},
    @{Name='Remote Registry'; Status={ if ((Get-Service RemoteRegistry -ErrorAction SilentlyContinue).StartType -eq 'Disabled') {'Выключен'} else {'Включён'} }; Del='Remove-RemoteRegistry'; Res='Restore-RemoteRegistry'},
    @{Name='Media Sharing'; Status={ if ((Get-Service WMPNetworkSvc -ErrorAction SilentlyContinue).StartType -eq 'Disabled') {'Выключен'} else {'Включён'} }; Del='Remove-MediaSharing'; Res='Restore-MediaSharing'},
    @{Name='Game DVR / Game Bar'; Status={ if ((Get-ItemProperty 'HKCU:\System\GameConfigStore' -Name GameDVR_Enabled -ErrorAction SilentlyContinue).GameDVR_Enabled -eq 0) {'Выключен'} else {'Включён'} }; Del='Remove-GameDVR'; Res='Restore-GameDVR'},
    @{Name='Hibernation'; Status={ if (Test-Path "$env:SystemRoot\hiberfil.sys") {'Включена'} else {'Выключена'} }; Del='Remove-Hibernation'; Res='Restore-Hibernation'},
    @{Name='Windows Search'; Status={ if ((Get-Service WSearch -ErrorAction SilentlyContinue).StartType -eq 'Disabled') {'Выключен'} else {'Включён'} }; Del='Remove-Search'; Res='Restore-Search'},
    @{Name='Background services'; Status={ if ((Get-ItemProperty 'HKLM:\SOFTWARE\CoreX' -Name ServicesTrim -ErrorAction SilentlyContinue).ServicesTrim -eq 1) {'Выключены'} else {'Включены'} }; Del='Remove-BackgroundServices'; Res='Restore-BackgroundServices'},
    @{Name='Component Store (WinSxS)'; Status={ if ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -Name 'ClearPageFileAtShutdown' -ErrorAction SilentlyContinue)) {'Очищен'} else {'Присутствует'} }; Del='Remove-WinSxS'; Res='Restore-WinSxS'}
)

if ($Action) { & $Action; exit }

$form = New-Object Windows.Forms.Form
$form.Text = 'Core X Components — удалить / вернуть'
$form.Size = New-Object Drawing.Size(980, 720)
$form.StartPosition = 'CenterScreen'
$form.BackColor = [Drawing.Color]::FromArgb(20, 22, 28)
$form.ForeColor = [Drawing.Color]::WhiteSmoke
$form.Font = New-Object Drawing.Font('Segoe UI', 10)
$panel = New-Object Windows.Forms.Panel
$panel.Dock = 'Fill'; $panel.AutoScroll = $true; $form.Controls.Add($panel)
$y = 14
foreach ($it in $items) {
    $lbl = New-Object Windows.Forms.Label
    $lbl.Text = $it.Name; $lbl.Location = New-Object Drawing.Point(18, $y); $lbl.Size = New-Object Drawing.Size(330, 26)
    $lbl.ForeColor = [Drawing.Color]::WhiteSmoke; $panel.Controls.Add($lbl)
    $st = New-Object Windows.Forms.Label
    $st.Text = (& $it.Status); $st.Location = New-Object Drawing.Point(355, $y); $st.Size = New-Object Drawing.Size(130, 26)
    $st.ForeColor = [Drawing.Color]::LightSteelBlue; $panel.Controls.Add($st)
    $del = New-Object Windows.Forms.Button
    $del.Text = 'Удалить'; $del.Location = New-Object Drawing.Point(500, $y - 2); $del.Size = New-Object Drawing.Size(105, 30)
    $del.BackColor = [Drawing.Color]::FromArgb(70, 30, 32); $del.ForeColor = [Drawing.Color]::MistyRose; $del.FlatStyle = 'Flat'
    $panel.Controls.Add($del)
    $res = New-Object Windows.Forms.Button
    $res.Text = 'Вернуть'; $res.Location = New-Object Drawing.Point(615, $y - 2); $res.Size = New-Object Drawing.Size(105, 30)
    $res.BackColor = [Drawing.Color]::FromArgb(28, 58, 46); $res.ForeColor = [Drawing.Color]::Honeydew; $res.FlatStyle = 'Flat'
    $panel.Controls.Add($res)
    $del.Tag = $it; $st.Tag = $it; $res.Tag = $it
    $del.Add_Click({
        $it = $this.Tag; L ("button remove " + $it.Name)
        Run ([scriptblock]::Create($it.Del))
        $st = $panel.Controls | Where-Object { $_.Tag -eq $it -and $_ -is [Windows.Forms.Label] } | Select-Object -First 1
        if ($st) { $st.Text = (& $it.Status) }
    }.GetNewClosure())
    $res.Add_Click({
        $it = $this.Tag; L ("button restore " + $it.Name)
        Run ([scriptblock]::Create($it.Res))
        $st = $panel.Controls | Where-Object { $_.Tag -eq $it -and $_ -is [Windows.Forms.Label] } | Select-Object -First 1
        if ($st) { $st.Text = (& $it.Status) }
    }.GetNewClosure())
    $y += 42
}
$note = New-Object Windows.Forms.Label
$note.Text = "Действия выполняются от администратора. Store/Xbox/приложения восстанавливаются из C:\Windows\CoreX\shell\store; Edge/OneDrive — установщиками. WinSxS/BitLocker/Hyper-V/WSL2/Speech после -Remove могут потребовать исходный ISO."
$note.Location = New-Object Drawing.Point(18, $y + 10); $note.Size = New-Object Drawing.Size(900, 60); $note.ForeColor = [Drawing.Color]::Silver
$panel.Controls.Add($note)
[void]$form.ShowDialog()
