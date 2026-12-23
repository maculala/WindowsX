@echo off
rem Launch the Core X verification VM in a visible window (TCG).
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0vm-launch.ps1" %*
