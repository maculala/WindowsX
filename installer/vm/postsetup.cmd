@echo off
rem Runs once from the CoreXPostSetup logon task (elevated corex, session 0). Keeps the desktop fast:
rem heavy disk work (WinSxS ResetBase, Compact OS) happens here, not during Setup.
setlocal
set "log=%SystemRoot%\CoreX\postsetup.log"
echo [%date% %time%] postsetup start > "%log%"
:wait_theme
if exist "%SystemRoot%\CoreX\theme.done" goto theme_ready
ping.exe -n 6 127.0.0.1 >nul
goto wait_theme
:theme_ready
ping.exe -n 46 127.0.0.1 >nul
echo [%date% %time%] desktop-ready >> "%log%"
rem Windows Update / CloudContent policies are applied after OOBE: they can stall the first-boot OOBE.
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
echo [%date% %time%] winsxs >> "%log%"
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
del /f /q "%Public%\Desktop\Microsoft Edge.lnk" >> "%log%" 2>&1
del /f /q "%ProgramData%\Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk" >> "%log%" 2>&1
echo [%date% %time%] tasks-off >> "%log%"
call "%SystemRoot%\CoreX\tasks-off.cmd" >> "%log%" 2>&1
echo [%date% %time%] winrust >> "%log%"
rem WinRust CLI needs the interactive user session: CoreXPostSetup runs in session 0,
rem so a one-shot elevated /it task (CoreXShell) runs winrust.cmd in corex's session.
if exist "%SystemRoot%\CoreX\shell.done" del /f /q "%SystemRoot%\CoreX\shell.done" >nul 2>&1
schtasks.exe /create /tn CoreXShell /tr "cmd.exe /c C:\Windows\CoreX\winrust.cmd" /sc once /st 00:00 /ru corex /rp CoreX!123 /rl highest /it /f >> "%log%" 2>&1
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
echo [%date% %time%] edge-purge >> "%log%"
if exist "%ProgramFiles%\purge\purge.exe" "%ProgramFiles%\purge\purge.exe" --apply --edge >> "%log%" 2>&1
taskkill.exe /f /im msedge.exe >> "%log%" 2>&1
ping.exe -n 3 127.0.0.1 >nul
if exist "%ProgramFiles(x86)%\Microsoft\Edge" rd /s /q "%ProgramFiles(x86)%\Microsoft\Edge" >> "%log%" 2>&1
if exist "%ProgramFiles(x86)%\Microsoft\EdgeUpdate" rd /s /q "%ProgramFiles(x86)%\Microsoft\EdgeUpdate" >> "%log%" 2>&1
if exist "%ProgramFiles(x86)%\Microsoft\EdgeCore" rd /s /q "%ProgramFiles(x86)%\Microsoft\EdgeCore" >> "%log%" 2>&1
echo [%date% %time%] brave >> "%log%"
if exist "%SystemRoot%\CoreX\shell\BraveSetup.exe" "%SystemRoot%\CoreX\shell\BraveSetup.exe" /silent /install >> "%log%" 2>&1
echo [%date% %time%] activation >> "%log%"
if exist "%SystemRoot%\CoreX\shell\MAS_AIO.cmd" call "%SystemRoot%\CoreX\shell\MAS_AIO.cmd" /Z-Windows /S >> "%log%" 2>&1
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
