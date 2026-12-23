@echo off
rem Core X: turn off telemetry/compatibility/background maintenance tasks.
rem Gaming, Store, Xbox identity/TCUI, GameInput and update-independent tasks stay as is.
setlocal
set "log=%SystemRoot%\CoreX\tasks-off.log"
if not "%~1"=="" set "log=%~1"
echo [%date% %time%] tasks-off start > "%log%"
for %%t in (
 "\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser"
 "\Microsoft\Windows\Application Experience\ProgramDataUpdater"
 "\Microsoft\Windows\Application Experience\StartupAppTask"
 "\Microsoft\Windows\Application Experience\PcaPatchDbTask"
 "\Microsoft\Windows\Customer Experience Improvement Program\Consolidator"
 "\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip"
 "\Microsoft\Windows\Feedback\Siuf\DmClient"
 "\Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload"
 "\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector"
 "\Microsoft\Windows\Maintenance\WinSAT"
 "\Microsoft\Windows\Windows Error Reporting\QueueReporting"
 "\Microsoft\Windows\CloudExperienceHost\CreateObjectTask"
 "\Microsoft\Windows\Autochk\Proxy"
 "\Microsoft\Windows\WDI\ResolutionHost"
 "\Microsoft\Windows\MemoryDiagnostic\ProcessMemoryDiagnosticEvents"
 "\Microsoft\Windows\MemoryDiagnostic\RunFullMemoryDiagnostic"
 "\Microsoft\Windows\Power Efficiency Diagnostics\AnalyzeSystem"
 "\Microsoft\Windows\Diagnosis\Scheduled"
) do (
  schtasks.exe /change /tn %%t /disable >> "%log%" 2>&1
)
echo [%date% %time%] tasks-off done >> "%log%"
exit /b 0
