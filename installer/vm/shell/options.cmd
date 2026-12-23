@echo off
rem WinRust topbar options live in the user's %APPDATA% (read once at topbar start).
set "dir=%APPDATA%"
if not defined dir set "dir=%USERPROFILE%\AppData\Roaming"
if not exist "%dir%" mkdir "%dir%" 2>nul
echo 1> "%dir%\topbar-no-store.txt"
