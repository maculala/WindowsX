@echo off
rem Core X Shell installer: WinRust v0.8.8 (topbar, rust-explorer, search, task manager,
rem settings, shortcuts). Runs elevated in the interactive corex session from the
rem one-shot CoreXShell task created by postsetup.cmd.
setlocal
set "log=%SystemRoot%\CoreX\shell-install.log"
set "done=%SystemRoot%\CoreX\shell.done"
set "rc=0"
echo [%date% %time%] winrust start > "%log%"
if exist "%done%" del /f /q "%done%" >nul 2>&1
for /l %%i in (1,1,45) do (
  if exist "%SystemRoot%\CoreX\theme.done" goto theme_ready
  ping.exe -n 2 127.0.0.1 >nul
)
:theme_ready
echo [%date% %time%] theme-ready >> "%log%"
ping.exe -n 5 127.0.0.1 >nul
taskkill.exe /f /im StartMenuExperienceHost.exe >> "%log%" 2>&1
taskkill.exe /f /im SearchHost.exe >> "%log%" 2>&1
set "cfg=%ProgramData%\WinRust"
if not exist "%cfg%" mkdir "%cfg%" >> "%log%" 2>&1
if not exist "%~dp0shell\WinRust.exe" (echo no-winrust >> "%log%" & set "rc=2" & goto finish)
if not exist "%~dp0shell\style.txt" (echo no-config >> "%log%" & set "rc=3" & goto finish)
for %%f in (style.txt glass.txt colors.txt floating.txt bar-opacity.txt bar-size.txt ui-font.txt lang.txt) do copy /y "%~dp0shell\%%f" "%cfg%\%%f" >> "%log%" 2>&1
if not exist "%ProgramFiles%\topbar" mkdir "%ProgramFiles%\topbar" >> "%log%" 2>&1
copy /y "%~dp0shell\InterVariable.ttf" "%ProgramFiles%\topbar\InterVariable.ttf" >> "%log%" 2>&1
copy /y "%~dp0shell\InterVariable.ttf" "%SystemRoot%\Fonts\InterVariable.ttf" >> "%log%" 2>&1
reg.exe add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts" /v "Inter Variable (TrueType)" /t REG_SZ /d "InterVariable.ttf" /f >> "%log%" 2>&1
call "%~dp0shell\options.cmd" >> "%log%" 2>&1
echo [%date% %time%] installing >> "%log%"
"%~dp0shell\WinRust.exe" install topbar rust-explorer rust-search rtaskmgr-win32 rust-settings rust-shortcuts debloat purge --yes --lang ru >> "%log%" 2>&1
set "rc=%errorlevel%"
echo [%date% %time%] install-rc=%rc% >> "%log%"
if not "%rc%"=="0" (echo install-failed >> "%log%" & goto finish)
taskkill.exe /f /im topbar.exe >> "%log%" 2>&1
ping.exe -n 2 127.0.0.1 >nul
for %%f in (style.txt glass.txt colors.txt floating.txt bar-opacity.txt bar-size.txt ui-font.txt lang.txt) do copy /y "%~dp0shell\%%f" "%cfg%\%%f" >> "%log%" 2>&1
copy /y "%~dp0shell\InterVariable.ttf" "%ProgramFiles%\topbar\InterVariable.ttf" >> "%log%" 2>&1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0shell\shortcuts.ps1" >> "%log%" 2>&1
schtasks.exe /run /tn topbar >> "%log%" 2>&1
ping.exe -n 3 127.0.0.1 >nul
schtasks.exe /run /tn rs-overlay >> "%log%" 2>&1
reg.exe delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v CoreXBar /f >> "%log%" 2>&1
taskkill.exe /f /im StartMenuExperienceHost.exe >> "%log%" 2>&1
taskkill.exe /f /im SearchHost.exe >> "%log%" 2>&1
taskkill.exe /f /im ShellAppRuntime.exe >> "%log%" 2>&1
taskkill.exe /f /im ShellExperienceHost.exe >> "%log%" 2>&1
schtasks.exe /create /tn CoreXTrim /tr "cmd.exe /c C:\Windows\CoreX\trim.cmd" /sc onlogon /ru "%COMPUTERNAME%\corex" /rp CoreX!123 /rl highest /it /f >> "%log%" 2>&1
schtasks.exe /run /tn CoreXTrim >> "%log%" 2>&1
:finish
echo %rc%>"%done%"
echo [%date% %time%] done rc=%rc% >> "%log%"
schtasks.exe /delete /tn CoreXShell /f >> "%log%" 2>&1
exit /b %rc%
