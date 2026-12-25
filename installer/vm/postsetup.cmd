@echo off
setlocal
rem Core X thin postsetup: one-shot elevated task in the interactive corex session.
rem All component logic is executed by CoreXEngine.ps1 from catalog/components.json + selection.json.
set "log=%SystemRoot%\CoreX\postsetup.log"
echo [%date% %time%] postsetup start > "%log%"
for /l %%i in (1,1,90) do (
  if exist "%SystemRoot%\CoreX\theme.done" goto theme_ready
  ping.exe -n 2 127.0.0.1 >nul
)
:theme_ready
ping.exe -n 15 127.0.0.1 >nul
echo [%date% %time%] engine start >> "%log%"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Windows\CoreX\system\engine\CoreXEngine.ps1" -ApplyPlan -Selection "C:\Windows\CoreX\selection.json" -Phases postsetup,runtime -UseTi >> "%log%" 2>&1
set "rc=%errorlevel%"
echo [%date% %time%] engine rc=%rc% >> "%log%"
if exist "C:\Windows\CoreX\engine.log" type "C:\Windows\CoreX\engine.log" >> "%log%" 2>&1
schtasks.exe /delete /tn CoreXPostSetup /f >> "%log%" 2>&1
echo [%date% %time%] done rc=%rc% > "C:\Windows\CoreX\postsetup.done"
exit /b %rc%
