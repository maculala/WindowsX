@echo off
rem Core X: keep Windows Update off. Run from provision (SYSTEM) and postsetup (admin +
rem once as SYSTEM via the one-shot CoreXWUBlock task). The protected UpdateOrchestrator
rem tasks and WaaSMedic re-enable wuauserv a few minutes after logon; the OOBE/USO update
rem workflow also starts it even when disabled, so we additionally cut its network:
rem Windows Firewall outbound block rules for the wuauserv/DoSvc/UsoSvc services and
rem hosts entries for the Windows Update endpoints.
setlocal
set "log=%SystemRoot%\CoreX\wublock.log"
if not "%~1"=="" set "log=%~1"
set "hosts=%SystemRoot%\System32\drivers\etc\hosts"
echo [%date% %time%] wublock start > "%log%"
findstr.exe /i /c:"# CoreX-WU-Block" "%hosts%" >nul 2>&1
if errorlevel 1 (
  echo.>> "%hosts%"
  echo # CoreX-WU-Block>> "%hosts%"
  for %%d in (windowsupdate.microsoft.com update.microsoft.com download.windowsupdate.com download.microsoft.com delivery.mp.microsoft.com tlu.dl.delivery.mp.microsoft.com dl.delivery.mp.microsoft.com fe2.update.microsoft.com fe3.delivery.mp.microsoft.com settings-win.data.microsoft.com ctdl.windowsupdate.com wustat.windows.com emdl.ws.microsoft.com au.download.windowsupdate.com definitionupdates.microsoft.com) do echo 127.0.0.1 %%d>> "%hosts%"
  echo hosts entries added >> "%log%"
)
sc.exe start mpssvc >nul 2>&1
ping.exe -n 3 127.0.0.1 >nul
netsh.exe advfirewall firewall delete rule name="CoreX-WU-Block" >> "%log%" 2>&1
netsh.exe advfirewall firewall delete rule name="CoreX-DO-Block" >> "%log%" 2>&1
netsh.exe advfirewall firewall delete rule name="CoreX-USO-Block" >> "%log%" 2>&1
netsh.exe advfirewall firewall add rule name="CoreX-WU-Block" dir=out action=block program="%SystemRoot%\System32\svchost.exe" service=wuauserv >> "%log%" 2>&1
netsh.exe advfirewall firewall add rule name="CoreX-DO-Block" dir=out action=block program="%SystemRoot%\System32\svchost.exe" service=DoSvc >> "%log%" 2>&1
netsh.exe advfirewall firewall add rule name="CoreX-USO-Block" dir=out action=block program="%SystemRoot%\System32\svchost.exe" service=UsoSvc >> "%log%" 2>&1
for %%t in (
 "\Microsoft\Windows\UpdateOrchestrator\Report policies"
 "\Microsoft\Windows\UpdateOrchestrator\Schedule Scan Static Task"
 "\Microsoft\Windows\UpdateOrchestrator\Start Oobe Expedite Work"
 "\Microsoft\Windows\UpdateOrchestrator\StartOobeAppsScanAfterUpdate"
 "\Microsoft\Windows\UpdateOrchestrator\StartOobeAppsScan_LicenseAccepted"
 "\Microsoft\Windows\UpdateOrchestrator\StartOobeAppsScan_OobeAppReady"
 "\Microsoft\Windows\UpdateOrchestrator\USO_UxBroker"
 "\Microsoft\Windows\UpdateOrchestrator\UUS Failover Task"
 "\Microsoft\Windows\WaaSMedic\PerformRemediation"
 "\Microsoft\Windows\WindowsUpdate\Scheduled Start"
 "\Microsoft\Windows\WindowsUpdate\Refresh Group Policy Cache"
) do (
  echo == %%t >> "%log%"
  schtasks.exe /change /tn %%t /disable >> "%log%" 2>&1
)
sc.exe stop wuauserv >> "%log%" 2>&1
sc.exe stop UsoSvc >> "%log%" 2>&1
sc.exe stop WaaSMedicSvc >> "%log%" 2>&1
sc.exe stop DoSvc >> "%log%" 2>&1
sc.exe stop BITS >> "%log%" 2>&1
sc.exe stop InstallService >> "%log%" 2>&1
sc.exe config wuauserv start= disabled >> "%log%" 2>&1
sc.exe config UsoSvc start= disabled >> "%log%" 2>&1
sc.exe config WaaSMedicSvc start= disabled >> "%log%" 2>&1
sc.exe config DoSvc start= disabled >> "%log%" 2>&1
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\wuauserv" /v Start /t REG_DWORD /d 4 /f >> "%log%" 2>&1
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\UsoSvc" /v Start /t REG_DWORD /d 4 /f >> "%log%" 2>&1
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\WaaSMedicSvc" /v Start /t REG_DWORD /d 4 /f >> "%log%" 2>&1
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\DoSvc" /v Start /t REG_DWORD /d 4 /f >> "%log%" 2>&1
echo [%date% %time%] wublock done >> "%log%"
exit /b 0
