@echo off
setlocal
rem Windows Setup only. C profile: Core X theme base, service policy, admin account.
set "log=%SystemRoot%\CoreX\provision.log"
echo [%date% %time%] provisioning start > "%log%"
set "reg=%SystemRoot%\System32\reg.exe"
"%reg%" query HKLM\SYSTEM\Setup /v SystemSetupInProgress | "%SystemRoot%\System32\findstr.exe" /r "0x1$" >nul
if errorlevel 1 (echo not-setup >> "%log%" & exit /b 10)
if /i not "%~dp0"=="%SystemRoot%\CoreX\" (echo wrong-dir >> "%log%" & exit /b 11)
if not exist "%~dp0cx-init.exe" (echo no-cx-init >> "%log%" & exit /b 12)
if not exist "%~dp0cx-desktop.exe" (echo no-cx-desktop >> "%log%" & exit /b 12)
"%reg%" add "HKLM\SOFTWARE\Microsoft\Windows\Dwm" /v ForceEffectMode /t REG_DWORD /d 2 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Windows Defender" /v DisableAntiSpyware /t REG_DWORD /d 1 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Windows Defender" /v DisableRealtimeMonitoring /t REG_DWORD /d 1 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection" /v DisableRealtimeMonitoring /t REG_DWORD /d 1 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Edge" /v StartupBoostEnabled /t REG_DWORD /d 0 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Edge" /v BackgroundModeEnabled /t REG_DWORD /d 0 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Edge" /v MetricsReportingEnabled /t REG_DWORD /d 0 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search" /v DisableWebSearch /t REG_DWORD /d 1 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search" /v ConnectedSearchUseWeb /t REG_DWORD /d 0 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search" /v AllowCortana /t REG_DWORD /d 0 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search" /v AllowSearchToUseLocation /t REG_DWORD /d 0 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot" /v TurnOffWindowsCopilot /t REG_DWORD /d 1 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Dsh" /v AllowNewsAndInterests /t REG_DWORD /d 0 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Windows\GameDVR" /v AllowGameDVR /t REG_DWORD /d 0 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Windows\OneDrive" /v DisableFileSyncNGSC /t REG_DWORD /d 1 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsAI" /v DisableAIDataAnalysis /t REG_DWORD /d 1 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent" /v DisableWindowsSpotlightFeatures /t REG_DWORD /d 1 /f >> "%log%" 2>&1
findstr.exe /i /c:"sdx.microsoft.com" "%SystemRoot%\System32\drivers\etc\hosts" >nul 2>&1
if errorlevel 1 (echo 127.0.0.1 sdx.microsoft.com>> "%SystemRoot%\System32\drivers\etc\hosts")
"%reg%" add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore" /v DisableSR /t REG_DWORD /d 1 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SYSTEM\CurrentControlSet\Control\CrashControl" /v CrashDumpEnabled /t REG_DWORD /d 0 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP" /v LockScreenImagePath /t REG_SZ /d "C:\Windows\CoreX\summit.jpg" /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP" /v LockScreenImageUrl /t REG_SZ /d "C:\Windows\CoreX\summit.jpg" /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP" /v LockScreenImageStatus /t REG_DWORD /d 1 /f >> "%log%" 2>&1
"%reg%" add "HKLM\SOFTWARE\Policies\Microsoft\Windows\Personalization" /v LockScreenImage /t REG_SZ /d "C:\Windows\CoreX\summit.jpg" /f >> "%log%" 2>&1
echo [%date% %time%] pagefile >> "%log%"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0system\services\Pagefile.ps1" >> "%log%" 2>&1
echo [%date% %time%] optimize >> "%log%"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0system\services\Optimize.ps1" -Apply >> "%log%" 2>&1
echo [%date% %time%] strip >> "%log%"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0system\services\Strip.ps1" -Apply >> "%log%" 2>&1
sc.exe config WSearch start= disabled >> "%log%" 2>&1
sc.exe stop WSearch >> "%log%" 2>&1
sc.exe config wlidsvc start= demand >> "%log%" 2>&1
net.exe user corex CoreX!123 /add >> "%log%" 2>&1
net.exe localgroup administrators corex /add >> "%log%" 2>&1
powershell.exe -NoProfile -Command "try { Add-LocalGroupMember -SID S-1-5-32-545 -Member corex -ErrorAction Stop } catch { }" >> "%log%" 2>&1
echo [%date% %time%] wu-block >> "%log%"
rem Keep Windows Update off before OOBE (Optimize.ps1 runs before this and sets wuauserv/UsoSvc to demand).
call "%~dp0wublock.cmd" >> "%log%" 2>&1
echo [%date% %time%] postsetup-task >> "%log%"
schtasks.exe /create /tn CoreXPostSetup /tr "cmd.exe /c C:\Windows\CoreX\postsetup.cmd" /sc onlogon /rl highest /ru corex /rp CoreX!123 /f >> "%log%" 2>&1
set "shellmode=stock"
if exist "%~dp0shell.mode" set /p shellmode=<"%~dp0shell.mode"
echo [%date% %time%] done >> "%log%"
exit /b 0
