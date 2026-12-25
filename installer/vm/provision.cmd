@echo off
setlocal
rem Core X thin provision (specialize pass, SYSTEM).
rem Offline phase is applied in WinPE by corex-offline.exe. cx-setup writes provision.ps1
rem with the installer-selected account; this script contains no credentials.
set "log=%SystemRoot%\CoreX\provision.log"
echo [%date% %time%] provisioning start > "%log%"
"%SystemRoot%\System32\reg.exe" query HKLM\SYSTEM\Setup /v SystemSetupInProgress | "%SystemRoot%\System32\findstr.exe" /r "0x1$" >nul
if errorlevel 1 (echo not-setup >> "%log%" & exit /b 10)
if not exist "%SystemRoot%\CoreX\provision.ps1" (echo provision.ps1-missing >> "%log%" & exit /b 11)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%SystemRoot%\CoreX\provision.ps1" >> "%log%" 2>&1
if errorlevel 1 (echo provision-ps-failed >> "%log%" & exit /b 13)
echo [%date% %time%] done >> "%log%"
exit /b 0
