# Run only on a fresh, private copy of WinPE. No DISM mount or online servicing.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$SourceWim,[Parameter(Mandatory)][string]$NewWim,
      [Parameter(Mandatory)][string]$Work,[string]$Tool,[switch]$WindowsShell,
      [Parameter(Mandatory)][string]$InstallWim,[string]$Catalog='')
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot\..").Path
if(!$Tool){$Tool="$root\run\wimlib145\wimlib-imagex.exe"}
if(!(Test-Path -LiteralPath $Tool)){throw 'wimlib 1.14.5 x64 required. See BUILD.md'}
if((Get-Item $root).PSDrive.Free -lt 3GB){throw 'Need space for a private copy of boot.wim'}
if(Test-Path -LiteralPath $NewWim){throw 'Existing output WIM'}
$workDir=(New-Item -ItemType Directory -Path $Work).FullName
$app=(New-Item -ItemType Directory -Path "$workDir\CoreXSetup").FullName
. "$root\scripts\devshell.ps1"
Initialize-MsvcEnv
Push-Location $workDir
try {
    $defines=@()
    if($WindowsShell){$defines+='/DCX_WINDOWS'}
    & cl.exe @defines /nologo /std:c++20 /utf-8 /EHsc /MT /O2 /W3 /DUNICODE /D_UNICODE "$root\installer\pe\main.cpp" "/Fe:$app\cx-setup.exe" /link /Brepro /subsystem:windows gdiplus.lib user32.lib gdi32.lib advapi32.lib
    if($LASTEXITCODE){throw 'WinPE UI compilation failed'}
}finally{Pop-Location}
Copy-Item "$root\shell\desktop\summit.jpg" "$app\summit.jpg"
Copy-Item "$root\shell\desktop\glass.jpg" "$app\glass.jpg"
Copy-Item "$root\run\wimlib145\wimlib-imagex.exe" "$app\wimlib-imagex.exe"
Copy-Item "$root\run\wimlib145\libwim-15.dll" "$app\libwim-15.dll"
Copy-Item "$root\installer\vm\answer-full.xml" "$app\answer-full.xml"
if(!$Catalog){$Catalog=Join-Path $root 'catalog\components.json'}
if(!(Test-Path -LiteralPath $Catalog)){throw "Catalog not found: $Catalog"}
Copy-Item -LiteralPath $Catalog -Destination "$app\components.json"
if(!(Test-Path -LiteralPath $InstallWim)){throw "Install WIM not found: $InstallWim"}
$wimHash=(Get-FileHash -LiteralPath $InstallWim -Algorithm SHA256).Hash.ToLower()
[IO.File]::WriteAllText("$app\expected-wim.sha256",$wimHash,[Text.Encoding]::ASCII)
foreach($locale in 'ru','us'){
    $keys=if($locale -eq 'ru'){'0419:00000419;0409:00000409'}else{'0409:00000409'}
    foreach($storage in 'compact','normal'){
        $xml=Get-Content "$root\installer\vm\autounattend.xml" -Raw
        if($storage -eq 'normal'){$xml=$xml.Replace('<Compact>true</Compact>','<Compact>false</Compact>')}
        $attr='processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS"'
        $pe='<component name="Microsoft-Windows-International-Core-WinPE" '+$attr+'><SetupUILanguage><UILanguage>en-US</UILanguage></SetupUILanguage><InputLocale>'+$keys+'</InputLocale><SystemLocale>en-US</SystemLocale><UILanguage>en-US</UILanguage><UserLocale>en-US</UserLocale></component>'
        $oobe='<settings pass="oobeSystem"><component name="Microsoft-Windows-International-Core" '+$attr+'><InputLocale>'+$keys+'</InputLocale></component></settings>'
        $xml=$xml.Replace('<settings pass="windowsPE">','<settings pass="windowsPE">'+$pe).Replace('</unattend>',$oobe+'</unattend>')
        if($WindowsShell){
            $theme='<component name="Microsoft-Windows-Shell-Setup" '+$attr+'><Themes><ThemeName>Core X Blue</ThemeName><DesktopBackground>%WINDIR%\CoreX\summit.jpg</DesktopBackground><UWPAppsUseLightTheme>false</UWPAppsUseLightTheme></Themes></component>'
            $xml=$xml.Replace('</settings></unattend>',$theme+'</settings></unattend>')
            $xml=$xml.Replace('Core X Desktop for new VM profiles','Core X personalization for new VM profiles')
            if($xml -notmatch 'Core X Blue'){throw 'Missing Windows theme'}
        }
        if($xml -match 'InstallTo|WillWipeDisk|UserAccounts|AutoLogon|Bypass|ProductKey|Password'){throw 'Unexpected setup policy'}
        ([xml]$xml).Save("$app\$locale-$storage.xml")
    }
}
@('[LaunchApp]','AppPath = %SYSTEMDRIVE%\CoreXSetup\cx-setup.exe') | Set-Content "$workDir\winpeshl.ini" -Encoding ascii
[IO.File]::Copy($SourceWim,$NewWim,$false)
(Get-Item -LiteralPath $NewWim).IsReadOnly=$false
$commands=@('add "'+$app+'" "\CoreXSetup"')
$commands+=('add "'+$workDir+'\winpeshl.ini" "\Windows\System32\winpeshl.ini"')
$commands | & $Tool update $NewWim 2 --no-acls --threads=2
if($LASTEXITCODE){throw 'WinPE customization failed'}
& $Tool info $NewWim | Select-String 'Boot Index'
& $Tool dir $NewWim 2 --path=/CoreXSetup
if($LASTEXITCODE){throw 'WinPE image verification failed'}
