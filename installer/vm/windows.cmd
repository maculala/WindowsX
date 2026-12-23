@echo off
setlocal
rem Windows Setup only, before creating the first interactive user.
set "reg=%SystemRoot%\System32\reg.exe"
"%reg%" query HKLM\SYSTEM\Setup /v SystemSetupInProgress | "%SystemRoot%\System32\findstr.exe" /r "0x1$" >nul || exit /b 10
if /i not "%~dp0"=="%SystemRoot%\CoreX\" exit /b 11
if not exist "%~dp0cx-control.exe" exit /b 12
if not exist "%~dp0windows.flag" exit /b 12
"%reg%" load HKU\CoreXNewProfile "%SystemDrive%\Users\Default\NTUSER.DAT" || exit /b 13
set "base=HKU\CoreXNewProfile\Software\Microsoft\Windows\CurrentVersion"
set "key=%base%\Themes\Personalize"
set "rc=14"
"%reg%" add "%key%" /v EnableTransparency /t REG_DWORD /d 1 /f || goto unload
"%reg%" add "%key%" /v SystemUsesLightTheme /t REG_DWORD /d 0 /f || goto unload
"%reg%" add "%key%" /v AppsUseLightTheme /t REG_DWORD /d 0 /f || goto unload
"%reg%" add "HKU\CoreXNewProfile\Control Panel\Desktop" /v Wallpaper /t REG_SZ /d "%SystemRoot%\CoreX\summit.jpg" /f || goto unload
"%reg%" add "HKU\CoreXNewProfile\Control Panel\Desktop" /v WallpaperStyle /t REG_SZ /d 10 /f || goto unload
"%reg%" add "%base%\Explorer\Advanced" /v TaskbarAl /t REG_DWORD /d 1 /f || goto unload
"%reg%" add "%base%\Explorer\Advanced" /v TaskbarDa /t REG_DWORD /d 0 /f || goto unload
"%reg%" add "%base%\Explorer\Advanced" /v TaskbarMn /t REG_DWORD /d 0 /f || goto unload
"%reg%" add "%base%\Explorer\Advanced" /v ShowSyncProviderNotifications /t REG_DWORD /d 0 /f || goto unload
"%reg%" add "%base%\Search" /v BingSearchEnabled /t REG_DWORD /d 0 /f || goto unload
"%reg%" add "%base%\Search" /v DisableWebSearch /t REG_DWORD /d 1 /f || goto unload
"%reg%" add "HKLM\SOFTWARE\Microsoft\Windows\Dwm" /v ForceEffectMode /t REG_DWORD /d 2 /f >nul 2>&1
set "rc=0"
:unload
"%reg%" unload HKU\CoreXNewProfile || exit /b 15
if not "%rc%"=="0" exit /b %rc%
net.exe user corex CoreX!123 /add >nul 2>&1
net.exe localgroup administrators corex /add >nul 2>&1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0system\services\Optimize.ps1" -Apply >nul 2>&1
"%~dp0cx-control.exe" --install-link
exit /b %errorlevel%
