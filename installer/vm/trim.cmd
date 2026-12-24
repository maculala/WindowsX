@echo off
rem Runs once per logon from HKCU Run: removes the stock shell helpers that Windows starts
rem again even though WinRust replaced the shell (saves ~250 MB RAM).
ping.exe -n 15 127.0.0.1 >nul
taskkill.exe /f /im StartMenuExperienceHost.exe >nul 2>&1
taskkill.exe /f /im SearchHost.exe >nul 2>&1
taskkill.exe /f /im ShellExperienceHost.exe >nul 2>&1
taskkill.exe /f /im WindowsTerminal.exe >nul 2>&1
sc.exe stop wuauserv >nul 2>&1
sc.exe config wuauserv start= disabled >nul 2>&1
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\wuauserv" /v Start /t REG_DWORD /d 4 /f >nul 2>&1
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "if (-not (Get-AppxPackage -Name 'Microsoft.Xbox.TCUI')) { Add-AppxPackage -Path 'C:\Windows\CoreX\shell\store\Microsoft.Xbox.TCUI_8wekyb3d8bbwe.appxbundle' }" >> "%SystemRoot%\CoreX\trim.log" 2>&1
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "if (-not (Get-AppxPackage -Name 'Microsoft.WindowsTerminal')) { Add-AppxPackage -Path 'C:\Windows\CoreX\shell\store\Microsoft.WindowsTerminal_8wekyb3d8bbwe.msixbundle' }" >> "%SystemRoot%\CoreX\trim.log" 2>&1
exit /b 0
