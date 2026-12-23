# Inspect the actual UDF container and compare every Core X file to its build record.
param([Parameter(Mandatory)][string]$Iso,[switch]$SkipImageHash)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot\..").Path
$archive=(Resolve-Path -LiteralPath $Iso).Path
$manifest=Get-Content -LiteralPath "$archive.json" -Raw | ConvertFrom-Json
$tool="$root\tools\7zip\7z.exe"
if (!$SkipImageHash -and (Get-FileHash -LiteralPath $archive).Hash -ne $manifest.sha256) { throw 'ISO hash mismatch' }
$dir=(New-Item -ItemType Directory -Path "$root\run\inspect-$([guid]::NewGuid().ToString('N'))").FullName
$list=& $tool l -ba $archive
if ($LASTEXITCODE) {throw 'Cannot read ISO file list'}
foreach ($f in 'boot\etfsboot.com','efi\microsoft\boot\efisys.bin','sources\boot.wim','sources\install.wim','setup.exe') {
    if (!($list -match ('\s'+[regex]::Escape($f)+'$'))) { throw "Missing $f" }
}
& $tool x $archive "-o$dir" 'autounattend.xml' 'sources\$OEM$\$$\CoreX\*' -r | Out-Null
if ($LASTEXITCODE) {throw 'Cannot extract package'}
$answer=Join-Path $dir 'autounattend.xml'
if ((Get-FileHash -LiteralPath $answer).Hash -ne $manifest.answer_sha256) {throw 'Unexpected setup policy'}
[xml]$xml=Get-Content -LiteralPath $answer -Raw
if ($xml.OuterXml -match 'WillWipeDisk|UserAccounts|AutoLogon|Bypass|InstallTo|Password' -or
    $xml.OuterXml -notmatch $(if($manifest.customized_pe){'<Compact>false</Compact>'}else{'<Compact>true</Compact>'}) -or $xml.OuterXml -notmatch 'provision.cmd') { throw 'Unexpected setup behavior' }
$windows=[bool]$manifest.windows_shell
function Assert-CxTheme([xml]$Answer){
    if(!$windows){return}
    $theme=@($Answer.unattend.settings|Where-Object pass -eq 'oobeSystem'|ForEach-Object {$_.component}|Where-Object name -eq 'Microsoft-Windows-Shell-Setup')
    if($theme.Count -ne 1 -or $theme[0].Themes.ThemeName -ne 'Core X Blue' -or
       $theme[0].Themes.DesktopBackground -ne '%WINDIR%\CoreX\summit.jpg' -or
       $theme[0].Themes.UWPAppsUseLightTheme -ne 'false'){throw 'Windows theme missing'}
}
Assert-CxTheme $xml
$package=Join-Path $dir 'sources\$OEM$\$$\CoreX'
if($manifest.customized_pe){
    & $tool x $archive "-o$dir" 'sources\boot.wim' | Out-Null
    if($LASTEXITCODE -or (Get-FileHash "$dir\sources\boot.wim").Hash -ne $manifest.boot_sha256){throw 'Wrong WinPE image'}
    & $tool x "$dir\sources\boot.wim" "-o$dir" '2\CoreXSetup\*' '2\Windows\System32\winpeshl.ini' | Out-Null
    if($LASTEXITCODE -or !(Test-Path "$dir\2\CoreXSetup\cx-setup.exe") -or
       (Get-Content "$dir\2\Windows\System32\winpeshl.ini" -Raw) -notmatch 'CoreXSetup\\cx-setup.exe'){throw 'Custom setup is missing'}
    foreach($code in 'ru','us'){
        foreach($style in 'compact','normal'){
            [xml]$policy=Get-Content "$dir\2\CoreXSetup\$code-$style.xml" -Raw
            Assert-CxTheme $policy
            if($policy.OuterXml -match 'WillWipeDisk|InstallTo|UserAccounts|AutoLogon|Bypass|Password' -or
               $policy.OuterXml -notmatch 'provision.cmd'){throw 'Unexpected WinPE policy'}
        }
    }
}
$required=@('cx-desktop.exe','cx-bench.exe','glass.jpg','summit.jpg','provision.cmd','recover.cmd')
if ($manifest.payload.Count -gt 6) {
    $required+=@('cx-init.exe','settings\Control.ps1','security\Status.psm1','gaming\Games.psm1','system\services\Services.psm1','system\packages\Packages.psm1','system\modules\ModuleManager.psm1')
}
if($windows){
    $required=@($required|Where-Object {$_ -notin 'cx-init.exe','cx-desktop.exe','recover.cmd'})
    $required+='windows.flag','cx-control.exe'
    $provision=Get-Content -LiteralPath "$package\provision.cmd" -Raw
    if($provision -match 'Policies\\System|cx-init|cx-desktop|\\RunOnce|\\Run ' -or
       ($manifest.payload.name -contains 'cx-desktop.exe') -or ($manifest.payload.name -contains 'cx-init.exe')){throw 'Unexpected shell replacement'}
    foreach($check in 'SystemSetupInProgress','TaskbarAl /t REG_DWORD /d 1','EnableTransparency /t REG_DWORD /d 1','SystemUsesLightTheme /t REG_DWORD /d 0','AppsUseLightTheme /t REG_DWORD /d 0','--install-link'){
        if(!$provision.Contains($check)){throw "Missing personalization step $check"}
    }
}
foreach($name in $required){if($name -notin $manifest.payload.name){throw "Missing $name"}}
if (@(Get-ChildItem -LiteralPath $package -Recurse -File).Count -ne $manifest.payload.Count) {throw 'Unexpected package contents'}
foreach($entry in $manifest.payload) {
    $file=Join-Path $package $entry.name
    if ((Get-FileHash -LiteralPath $file).Hash -ne $entry.sha256) {throw "Mismatch: $file"}
}
& "$package\cx-bench.exe" budget --json "$dir\probe.json"
if ($LASTEXITCODE) { throw 'Cannot run cx-bench' }
$probe=Get-Content -LiteralPath "$dir\probe.json" -Raw | ConvertFrom-Json
if ($probe.ram.target_bytes -ne 500MB -or $probe.system_volume.target_bytes -ne 5GB) {throw 'Budget mismatch'}
$program=if($windows){'cx-control.exe'}else{'cx-desktop.exe'}
$si=[Diagnostics.ProcessStartInfo]::new("$package\$program",'--preview')
$si.WorkingDirectory=$dir
$si.UseShellExecute=$false
$si.WindowStyle='Hidden'
$proc=[Diagnostics.Process]::Start($si)
if (!$proc.WaitForExit(30000)) { $proc.Kill(); throw 'Desktop render timeout' }
if ($proc.ExitCode -or !(Test-Path -LiteralPath "$dir\desktop.png")) { throw 'Desktop smoke test failed' }
Write-Host "PASS: ISO layout, answer file, package checksums, benchmark, desktop. Evidence: $dir"
