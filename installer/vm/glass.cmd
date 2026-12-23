@echo off
setlocal
rem Glass shell (C profile): runs once at first logon via HKLM RunOnce, after OOBE.
if exist "%SystemRoot%\CoreX\shell\CoreX.Shell.exe" (
  reg.exe add "HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\System" /v Shell /t REG_SZ /d "%SystemRoot%\CoreX\shell\CoreX.Shell.exe" /f
) else if exist "%SystemRoot%\CoreX\cx-init.exe" (
  reg.exe add "HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\System" /v Shell /t REG_SZ /d "%SystemRoot%\CoreX\cx-init.exe" /f
) else (
  exit /b 0
)
shutdown.exe /r /t 10 /c "Core X: switching to the Glass shell"
exit /b 0
