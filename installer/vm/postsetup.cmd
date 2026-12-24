@echo off
rem Runs once from the CoreXPostSetup logon task (elevated corex, session 0). Keeps the desktop fast:
rem heavy disk work (WinSxS ResetBase, Compact OS) happens here, not during Setup.
setlocal
set "log=%SystemRoot%\CoreX\postsetup.log"
set "keep_store=1"
set "keep_xbox=1"
set "keep_apps=1"
set "keep_defender=1"
set "keep_edge=0"
set "keep_onedrive=0"
set "keep_features=0"
set "keep_speech=0"
set "keep_wu=0"
set "keep_winrust=1"
if exist "%SystemRoot%\CoreX\components.cmd" call "%SystemRoot%\CoreX\components.cmd"
echo [%date% %time%] postsetup start > "%log%"
:wait_theme
if exist "%SystemRoot%\CoreX\theme.done" goto theme_ready
ping.exe -n 6 127.0.0.1 >nul
goto wait_theme
:theme_ready
ping.exe -n 46 127.0.0.1 >nul
echo [%date% %time%] desktop-ready >> "%log%"
rem Windows Update / CloudContent policies are applied after OOBE: they can stall the first-boot OOBE.
if "%keep_wu%"=="1" goto wu_skip
reg.exe add "HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU" /v NoAutoUpdate /t REG_DWORD /d 1 /f >> "%log%" 2>&1
reg.exe add "HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent" /v DisableCloudOptimizedContent /t REG_DWORD /d 1 /f >> "%log%" 2>&1
rem Windows Update must stay off: the protected UpdateOrchestrator tasks (only SYSTEM can
rem change them) re-enable wuauserv a few minutes after logon. wublock.cmd is run here
rem directly and once more as SYSTEM via a one-shot CoreXWUBlock task.
echo [%date% %time%] wu-block >> "%log%"
call "%SystemRoot%\CoreX\wublock.cmd" >> "%log%" 2>&1
schtasks.exe /create /tn CoreXWUBlock /tr C:\Windows\CoreX\wublock.cmd /sc once /st 00:00 /ru SYSTEM /f >> "%log%" 2>&1
ping.exe -n 3 127.0.0.1 >nul
schtasks.exe /run /tn CoreXWUBlock >> "%log%" 2>&1
ping.exe -n 15 127.0.0.1 >nul
schtasks.exe /delete /tn CoreXWUBlock /f >> "%log%" 2>&1
reg.exe add "HKLM\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings" /v PauseUpdatesExpiryTime /t REG_SZ /d "2099-12-31T00:00:00Z" /f >> "%log%" 2>&1
reg.exe add "HKLM\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings" /v PauseFeatureUpdatesStartTime /t REG_SZ /d "2026-12-21T00:00:00Z" /f >> "%log%" 2>&1
reg.exe add "HKLM\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings" /v PauseQualityUpdatesStartTime /t REG_SZ /d "2026-12-21T00:00:00Z" /f >> "%log%" 2>&1
:wu_skip
echo [%date% %time%] winsxs >> "%log%"
rem Disable/remove optional features BEFORE ResetBase removes their payloads
rem (otherwise BitLocker/Hyper-V cannot be turned off: source files are gone).
if "%keep_features%"=="0" (
  dism.exe /Online /Disable-Feature /FeatureName:BitLocker /Remove /NoRestart >> "%log%" 2>&1
  dism.exe /Online /Disable-Feature /FeatureName:Microsoft-Hyper-V-All /Remove /NoRestart >> "%log%" 2>&1
  dism.exe /Online /Disable-Feature /FeatureName:Microsoft-Windows-Subsystem-Linux /Remove /NoRestart >> "%log%" 2>&1
  dism.exe /Online /Disable-Feature /FeatureName:VirtualMachinePlatform /Remove /NoRestart >> "%log%" 2>&1
)
if "%keep_speech%"=="0" (
  dism.exe /Online /Disable-Feature /FeatureName:Speech /Remove /NoRestart >> "%log%" 2>&1
  dism.exe /Online /Disable-Feature /FeatureName:Speech_OneCore /Remove /NoRestart >> "%log%" 2>&1
)
rem BitLocker returns 0x800f0813 on this LTSC build for /Disable-Feature (with or
rem without /Remove). Disable it functionally: service + policy; the feature state
rem stays Enabled, but BitLocker cannot be used or managed.
sc.exe config BDESVC start= disabled >> "%log%" 2>&1
reg.exe add "HKLM\SOFTWARE\Policies\Microsoft\FVE" /v DisableFVE /t REG_DWORD /d 1 /f >> "%log%" 2>&1
dism.exe /Online /Cleanup-Image /StartComponentCleanup /ResetBase /Quiet /NoRestart >> "%log%" 2>&1
echo [%date% %time%] winre >> "%log%"
reagentc.exe /disable >> "%log%" 2>&1
if exist "%SystemRoot%\System32\Recovery\WinRE.wim" del /f /q "%SystemRoot%\System32\Recovery\WinRE.wim" >> "%log%" 2>&1
echo [%date% %time%] cleanup >> "%log%"
del /f /s /q "%SystemRoot%\SoftwareDistribution\Download\*" >> "%log%" 2>&1
del /f /s /q "%SystemRoot%\Temp\*" >> "%log%" 2>&1
echo [%date% %time%] compact >> "%log%"
compact.exe /compactos:always >> "%log%" 2>&1
echo [%date% %time%] poststrip >> "%log%"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SystemRoot%\CoreX\system\services\Strip.ps1" -Apply -Aggressive >> "%log%" 2>&1
if "%keep_edge%"=="0" del /f /q "%Public%\Desktop\Microsoft Edge.lnk" >> "%log%" 2>&1
if "%keep_edge%"=="0" del /f /q "%ProgramData%\Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk" >> "%log%" 2>&1
rem Ultra options selected in the installer.
if "%keep_defender%"=="1" (
  sc.exe config WinDefend start= auto >> "%log%" 2>&1
  sc.exe config WdNisSvc start= auto >> "%log%" 2>&1
  sc.exe config Sense start= auto >> "%log%" 2>&1
  reg.exe delete "HKLM\SOFTWARE\Policies\Microsoft\Windows Defender" /f >> "%log%" 2>&1
)
if "%keep_onedrive%"=="0" (
  taskkill.exe /f /im OneDrive.exe >> "%log%" 2>&1
  if exist "%SystemRoot%\System32\OneDriveSetup.exe" "%SystemRoot%\System32\OneDriveSetup.exe" /uninstall >> "%log%" 2>&1
  if exist "%LOCALAPPDATA%\Microsoft\OneDrive" rd /s /q "%LOCALAPPDATA%\Microsoft\OneDrive" >> "%log%" 2>&1
)
if "%keep_features%"=="0" (
  dism.exe /Online /Disable-Feature /FeatureName:BitLocker /Remove /NoRestart >> "%log%" 2>&1
  dism.exe /Online /Disable-Feature /FeatureName:Microsoft-Hyper-V-All /Remove /NoRestart >> "%log%" 2>&1
  dism.exe /Online /Disable-Feature /FeatureName:Microsoft-Windows-Subsystem-Linux /Remove /NoRestart >> "%log%" 2>&1
  dism.exe /Online /Disable-Feature /FeatureName:VirtualMachinePlatform /Remove /NoRestart >> "%log%" 2>&1
)
if "%keep_speech%"=="0" (
  dism.exe /Online /Disable-Feature /FeatureName:Speech /Remove /NoRestart >> "%log%" 2>&1
  dism.exe /Online /Disable-Feature /FeatureName:Speech_OneCore /Remove /NoRestart >> "%log%" 2>&1
)
reg.exe add "HKLM\SOFTWARE\Policies\Microsoft\Windows\System" /v EnableSmartScreen /t REG_DWORD /d 0 /f >> "%log%" 2>&1
reg.exe add "HKLM\SOFTWARE\Policies\Microsoft\Windows\System" /v SmartScreenEnabled /t REG_SZ /d Off /f >> "%log%" 2>&1
rem Ultra: safe services off by default; Core X Components restores them.
for %%S in (Spooler WerSvc RemoteRegistry WMPNetworkSvc) do (
  sc.exe stop %%S >> "%log%" 2>&1
  sc.exe config %%S start= disabled >> "%log%" 2>&1
)
reg.exe add "HKCU\System\GameConfigStore" /v GameDVR_Enabled /t REG_DWORD /d 0 /f >> "%log%" 2>&1
reg.exe add "HKLM\SOFTWARE\Policies\Microsoft\Windows\GameDVR" /v AllowGameDVR /t REG_DWORD /d 0 /f >> "%log%" 2>&1
rem Background services: off by default, restored by "Background services" in Core X Components.
for %%S in (CDPSvc WpnService MapsBroker RetailDemo WalletService SCardSvr ScDeviceEnum WbioSrvc SensorService SensorDataService SensrSvc PhoneSvc RmSvc WpcMonSvc DPS WdiServiceHost WdiSystemHost diagtrack) do (
  sc.exe stop %%S >> "%log%" 2>&1
  sc.exe config %%S start= disabled >> "%log%" 2>&1
)
if "%keep_xbox%"=="0" for %%S in (XblAuthManager XblGameSave XboxNetApiSvc XboxGipSvc GamingServices GameInputSvc) do (
  sc.exe stop %%S >> "%log%" 2>&1
  sc.exe config %%S start= disabled >> "%log%" 2>&1
)
if "%keep_store%"=="0" for %%S in (InstallService storsvc ClipSVC wlidsvc) do (
  sc.exe stop %%S >> "%log%" 2>&1
  sc.exe config %%S start= disabled >> "%log%" 2>&1
)
if "%keep_store%%keep_xbox%%keep_apps%"=="000" for %%S in (UnistoreSvc UserDataSvc OneSyncSvc PimIndexMaintenanceSvc BcastDVRUserService) do (
  sc.exe stop %%S >> "%log%" 2>&1
  sc.exe config %%S start= disabled >> "%log%" 2>&1
)
reg.exe add "HKLM\SOFTWARE\CoreX" /v ServicesTrim /t REG_DWORD /d 1 /f >> "%log%" 2>&1
echo [%date% %time%] tasks-off >> "%log%"
call "%SystemRoot%\CoreX\tasks-off.cmd" >> "%log%" 2>&1
echo [%date% %time%] store >> "%log%"
if "%keep_store%%keep_xbox%%keep_apps%"=="000" goto store_skip
echo [%date% %time%] gameinput >> "%log%"
if not "%keep_xbox%"=="0" if exist "%SystemRoot%\CoreX\shell\GameInputRedist.msi" msiexec.exe /i "%SystemRoot%\CoreX\shell\GameInputRedist.msi" /qn /norestart >> "%log%" 2>&1
rem AppX deployment for the signed-in user must happen in the interactive session.
if exist "%SystemRoot%\CoreX\store.done" del /f /q "%SystemRoot%\CoreX\store.done" >nul 2>&1
schtasks.exe /create /tn CoreXStore /tr "powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\CoreX\store.ps1" /sc once /st 00:00 /ru "%COMPUTERNAME%\corex" /rp CoreX!123 /rl highest /it /f >> "%log%" 2>&1
schtasks.exe /run /tn CoreXStore >> "%log%" 2>&1
set "wstore=0"
:store_wait
if exist "%SystemRoot%\CoreX\store.done" goto store_done
set /a wstore+=1
if %wstore% geq 180 goto store_timeout
ping.exe -n 6 127.0.0.1 >nul
goto store_wait
:store_timeout
echo [%date% %time%] store-timeout >> "%log%"
goto store_after
:store_done
echo [%date% %time%] store-done >> "%log%"
:store_after
schtasks.exe /delete /tn CoreXStore /f >> "%log%" 2>&1
:store_skip
if "%keep_winrust%"=="0" goto shell_skip
echo [%date% %time%] winrust >> "%log%"
rem WinRust CLI needs the interactive user session: CoreXPostSetup runs in session 0,
rem so a one-shot elevated /it task (CoreXShell) runs winrust.cmd in corex's session.
if exist "%SystemRoot%\CoreX\shell.done" del /f /q "%SystemRoot%\CoreX\shell.done" >nul 2>&1
schtasks.exe /create /tn CoreXShell /tr "cmd.exe /c C:\Windows\CoreX\winrust.cmd" /sc once /st 00:00 /ru "%COMPUTERNAME%\corex" /rp CoreX!123 /rl highest /it /f >> "%log%" 2>&1
schtasks.exe /run /tn CoreXShell >> "%log%" 2>&1
set "wait=0"
:wait_shell
if exist "%SystemRoot%\CoreX\shell.done" goto shell_done
set /a wait+=1
if %wait% geq 300 goto shell_timeout
ping.exe -n 6 127.0.0.1 >nul
goto wait_shell
:shell_timeout
echo [%date% %time%] shell-timeout >> "%log%"
goto shell_after
:shell_done
echo [%date% %time%] shell-done >> "%log%"
:shell_after
if exist "%SystemRoot%\CoreX\shell.done" type "%SystemRoot%\CoreX\shell.done" >> "%log%" 2>&1
schtasks.exe /delete /tn CoreXShell /f >> "%log%" 2>&1
:shell_skip
if "%keep_winrust%"=="0" (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Windows\CoreX\shell\shortcuts.ps1" >> "%log%" 2>&1
  if exist "C:\Windows\CoreX\shell\CoreXComponents.lnk" (
    copy /y "C:\Windows\CoreX\shell\CoreXComponents.lnk" "%PUBLIC%\Desktop\Core X Components.lnk" >> "%log%" 2>&1
    mkdir "%ProgramData%\Microsoft\Windows\Start Menu\Programs\Core X" >> "%log%" 2>&1
    copy /y "C:\Windows\CoreX\shell\CoreXComponents.lnk" "%ProgramData%\Microsoft\Windows\Start Menu\Programs\Core X\Core X Components.lnk" >> "%log%" 2>&1
  )
)
echo [%date% %time%] edge-purge >> "%log%"
if "%keep_edge%"=="1" goto edge_skip
sc.exe stop edgeupdate >> "%log%" 2>&1
sc.exe stop edgeupdatem >> "%log%" 2>&1
sc.exe config edgeupdate start= disabled >> "%log%" 2>&1
sc.exe config edgeupdatem start= disabled >> "%log%" 2>&1
taskkill.exe /f /im MicrosoftEdgeUpdate.exe >> "%log%" 2>&1
taskkill.exe /f /im msedge.exe >> "%log%" 2>&1
ping.exe -n 3 127.0.0.1 >nul
taskkill.exe /f /im msedge.exe >> "%log%" 2>&1
ping.exe -n 3 127.0.0.1 >nul
if exist "%ProgramFiles(x86)%\Microsoft\Edge" rd /s /q "%ProgramFiles(x86)%\Microsoft\Edge" >> "%log%" 2>&1
if exist "%ProgramFiles(x86)%\Microsoft\EdgeUpdate" rd /s /q "%ProgramFiles(x86)%\Microsoft\EdgeUpdate" >> "%log%" 2>&1
if exist "%ProgramFiles(x86)%\Microsoft\EdgeCore" rd /s /q "%ProgramFiles(x86)%\Microsoft\EdgeCore" >> "%log%" 2>&1
:edge_skip
echo [%date% %time%] brave >> "%log%"
if exist "%SystemRoot%\CoreX\shell\BraveSetup.exe" "%SystemRoot%\CoreX\shell\BraveSetup.exe" /silent /install >> "%log%" 2>&1
echo [%date% %time%] activation >> "%log%"
rem TSforge must run in the interactive user session; session 0 hangs in the activation script.
if not exist "%SystemRoot%\CoreX\shell\MAS_AIO.cmd" goto act_after
if exist "%SystemRoot%\CoreX\activation.done" del /f /q "%SystemRoot%\CoreX\activation.done" >nul 2>&1
schtasks.exe /create /tn CoreXActivate /tr "cmd.exe /c C:\Windows\CoreX\activate.cmd" /sc once /st 00:00 /ru "%COMPUTERNAME%\corex" /rp CoreX!123 /rl highest /it /f >> "%log%" 2>&1
schtasks.exe /run /tn CoreXActivate >> "%log%" 2>&1
set "wact=0"
:act_wait
if exist "%SystemRoot%\CoreX\activation.done" goto act_done
set /a wact+=1
if %wact% geq 180 goto act_timeout
ping.exe -n 6 127.0.0.1 >nul
goto act_wait
:act_timeout
echo [%date% %time%] activation-timeout >> "%log%"
goto act_after
:act_done
echo [%date% %time%] activation-done >> "%log%"
type "%SystemRoot%\CoreX\activation.done" >> "%log%" 2>&1
:act_after
schtasks.exe /delete /tn CoreXActivate /f >> "%log%" 2>&1
rem TSforge starts wuauserv again; apply the update block one more time after activation.
if not "%keep_wu%"=="1" call "%SystemRoot%\CoreX\wublock.cmd" >> "%log%" 2>&1
rem WinRust blocks SearchHost via IFEO; re-assert after Store/activation in case an app update removed it.
reg.exe add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\SearchHost.exe" /v Debugger /t REG_SZ /d "cmd.exe /c exit" /f >> "%log%" 2>&1
echo [%date% %time%] done >> "%log%"
schtasks.exe /delete /tn CoreXPostSetup /f >nul 2>&1
rem Reserved storage (7 GB hold) only stays off when disabled after all servicing/DISM work.
echo [%date% %time%] reserved >> "%log%"
dism.exe /Online /Set-ReservedStorageState /State:Disabled >> "%log%" 2>&1
echo [%date% %time%] cleanup >> "%log%"
rd /s /q "%SystemRoot%\SoftwareDistribution\Download" >> "%log%" 2>&1
md "%SystemRoot%\SoftwareDistribution\Download" >> "%log%" 2>&1
rd /s /q "%SystemRoot%\SoftwareDistribution\DataStore" >> "%log%" 2>&1
md "%SystemRoot%\SoftwareDistribution\DataStore" >> "%log%" 2>&1
echo [%date% %time%] end >> "%log%"
exit /b 0
