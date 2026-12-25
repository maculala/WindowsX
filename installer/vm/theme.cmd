@echo off
rem Core X theme for the interactive user. Runs once at first logon (HKLM RunOnce).
setlocal
if exist "%SystemRoot%\CoreX\theme.done" exit /b 0
set "reg=%SystemRoot%\System32\reg.exe"
set "key=HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
"%reg%" add "%key%" /v EnableTransparency /t REG_DWORD /d 1 /f
"%reg%" add "%key%" /v SystemUsesLightTheme /t REG_DWORD /d 0 /f
"%reg%" add "%key%" /v AppsUseLightTheme /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Control Panel\Desktop" /v Wallpaper /t REG_SZ /d "%SystemRoot%\CoreX\summit.jpg" /f
"%reg%" add "HKCU\Control Panel\Desktop" /v WallpaperStyle /t REG_SZ /d 10 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v TaskbarAl /t REG_DWORD /d 1 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v TaskbarDa /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v TaskbarMn /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v ShowTaskViewButton /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v ShowCopilotButton /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Search" /v SearchboxTaskbarMode /t REG_DWORD /d 1 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel" /v "{645FF040-5081-101B-9F08-00AA002F954E}" /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\ClassicStartMenu" /v "{645FF040-5081-101B-9F08-00AA002F954E}" /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel" /v "{20D04FE0-3AEA-1069-A2D8-08002B30309D}" /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\ClassicStartMenu" /v "{20D04FE0-3AEA-1069-A2D8-08002B30309D}" /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v HideIcons /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Control Panel\Desktop\WindowMetrics" /v MinAnimate /t REG_SZ /d 1 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects" /v VisualFXSetting /t REG_DWORD /d 3 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications" /v GlobalUserDisabled /t REG_DWORD /d 1 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Search" /v BackgroundAppGlobalToggle /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\System\GameConfigStore" /v GameDVR_Enabled /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR" /v AppCaptureEnabled /t REG_DWORD /d 0 /f
"%reg%" delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v OneDrive /f >nul 2>&1
"%reg%" delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v MicrosoftTeams /f >nul 2>&1
"%reg%" delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v com.squirrel.Teams.Teams /f >nul 2>&1
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v ShowSyncProviderNotifications /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v Start_IrisRecommendations /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v Start_TrackDocs /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v Start_TrackProgs /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Search" /v BingSearchEnabled /t REG_DWORD /d 0 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Search" /v DisableWebSearch /t REG_DWORD /d 1 /f
"%reg%" add "HKCU\Software\Microsoft\Windows\CurrentVersion\Search" /v ConnectedSearchUseWeb /t REG_DWORD /d 0 /f
set "cxlang=ru"
if exist "%SystemRoot%\CoreX\locale.flag" set /p cxlang=<"%SystemRoot%\CoreX\locale.flag"
if /i "%cxlang%"=="en" goto locale_en
"%reg%" add "HKCU\Control Panel\International" /v LocaleName /t REG_SZ /d "ru-RU" /f
"%reg%" add "HKCU\Control Panel\International" /v Locale /t REG_SZ /d "00000419" /f
"%reg%" add "HKCU\Control Panel\International" /v sShortDate /t REG_SZ /d "dd.MM.yyyy" /f
"%reg%" add "HKCU\Control Panel\International" /v sLongDate /t REG_SZ /d "d MMMM yyyy" /f
"%reg%" add "HKCU\Control Panel\International" /v sTimeFormat /t REG_SZ /d "HH:mm" /f
"%reg%" add "HKCU\Control Panel\International" /v sShortTime /t REG_SZ /d "HH:mm" /f
"%reg%" add "HKCU\Control Panel\International" /v iTime /t REG_SZ /d "1" /f
goto locale_done
:locale_en
"%reg%" add "HKCU\Control Panel\International" /v LocaleName /t REG_SZ /d "en-US" /f
"%reg%" add "HKCU\Control Panel\International" /v Locale /t REG_SZ /d "00000409" /f
"%reg%" add "HKCU\Control Panel\International" /v sShortDate /t REG_SZ /d "M/d/yyyy" /f
"%reg%" add "HKCU\Control Panel\International" /v sLongDate /t REG_SZ /d "dddd, MMMM d, yyyy" /f
"%reg%" add "HKCU\Control Panel\International" /v sTimeFormat /t REG_SZ /d "h:mm tt" /f
"%reg%" add "HKCU\Control Panel\International" /v sShortTime /t REG_SZ /d "h:mm tt" /f
"%reg%" add "HKCU\Control Panel\International" /v iTime /t REG_SZ /d "0" /f
:locale_done
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0theme.ps1" >nul 2>&1
echo done> "%SystemRoot%\CoreX\theme.done"
exit /b 0
