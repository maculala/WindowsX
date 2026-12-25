@echo off
setlocal
rem Core X thin provision (specialize pass, SYSTEM).
rem Offline phase (services, Defender policies, WU, threshold) is already applied in WinPE by corex-offline.exe.
rem This script only creates the VM account and registers the one-shot interactive logon task for CoreXEngine.
set "log=%SystemRoot%\CoreX\provision.log"
echo [%date% %time%] provisioning start > "%log%"
"%SystemRoot%\System32\reg.exe" query HKLM\SYSTEM\Setup /v SystemSetupInProgress | "%SystemRoot%\System32\findstr.exe" /r "0x1$" >nul
if errorlevel 1 (echo not-setup >> "%log%" & exit /b 10)
net.exe user corex CoreX!123 /add >> "%log%" 2>&1
net.exe localgroup administrators corex /add >> "%log%" 2>&1
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "try { $sid=(New-Object System.Security.Principal.NTAccount('corex')).Translate([System.Security.Principal.SecurityIdentifier]).Value; $a=New-ScheduledTaskAction -Execute 'cmd.exe' -Argument '/c C:\Windows\CoreX\postsetup.cmd'; $t=New-ScheduledTaskTrigger -AtLogOn; $p=New-ScheduledTaskPrincipal -UserId $sid -LogonType Interactive -RunLevel Highest; Register-ScheduledTask -TaskName 'CoreXPostSetup' -Action $a -Trigger $t -Principal $p -Force | Out-Null } catch { Write-Output $_.Exception.Message; exit 1 }" >> "%log%" 2>&1
if errorlevel 1 (echo postsetup-task-failed >> "%log%" & exit /b 13)
echo [%date% %time%] done >> "%log%"
exit /b 0
