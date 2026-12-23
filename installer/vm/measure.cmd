@echo off
rem VM-only measurement helper: runs after the first logon and pushes boot/idle10m to the host collector.
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Sleep 75; try { iwr http://10.0.2.2:18080/collect.ps1 -OutFile C:\Users\Public\c.ps1; & C:\Users\Public\c.ps1 } catch { }"
exit /b 0
