@echo off
setlocal
if /i not "%~dp0"=="%SystemRoot%\CoreX\" exit /b 1
set "key=HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\System"
set "reg=%SystemRoot%\System32\reg.exe"
for /f "tokens=1,2,*" %%a in ('%SystemRoot%\System32\reg.exe query "%key%" /v Shell') do (
  if /i "%%a"=="Shell" if /i "%%c"=="%~dp0cx-desktop.exe" goto confirm
  if /i "%%a"=="Shell" if /i "%%c"=="%~dp0cx-init.exe" goto confirm
)
echo No matching Core X policy in this account.
exit /b 2
:confirm
echo Remove Core X custom shell policy for the current VM account?
echo This takes effect on your next sign-in.
"%reg%" delete "%key%" /v Shell
exit /b %errorlevel%
