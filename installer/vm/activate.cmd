@echo off
rem Runs elevated in the interactive corex session from the one-shot CoreXActivate task.
setlocal
set "log=%SystemRoot%\CoreX\activation.log"
set "done=%SystemRoot%\CoreX\activation.done"
set "keep_wu=0"
if exist "%SystemRoot%\CoreX\components.cmd" call "%SystemRoot%\CoreX\components.cmd"
if exist "%done%" del /f /q "%done%" >nul 2>&1
echo [%date% %time%] activation start > "%log%"
if exist "%SystemRoot%\CoreX\shell\MAS_AIO.cmd" call "%SystemRoot%\CoreX\shell\MAS_AIO.cmd" /Z-Windows /S >> "%log%" 2>&1
if errorlevel 1 (echo 1>"%done%") else (echo 0>"%done%")
set "rc=%errorlevel%"
if "%keep_wu%"=="1" goto wu_keep
sc.exe stop wuauserv >nul 2>&1
sc.exe stop UsoSvc >nul 2>&1
sc.exe config wuauserv start= disabled >nul 2>&1
sc.exe config UsoSvc start= disabled >nul 2>&1
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\wuauserv" /v Start /t REG_DWORD /d 4 /f >nul 2>&1
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\UsoSvc" /v Start /t REG_DWORD /d 4 /f >nul 2>&1
:wu_keep
echo [%date% %time%] done rc=%rc% >> "%log%"
schtasks.exe /delete /tn CoreXActivate /f >> "%log%" 2>&1
exit /b 0
