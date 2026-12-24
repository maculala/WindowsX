# Stage the same allowlisted runtime for the WIM and cached-ISO build paths.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Bin,[Parameter(Mandatory)][string]$Destination,
      [ValidateSet('minimal','full','custom')][string]$Profile='full',[switch]$WindowsShell,
      [string]$ShellDir)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot\..").Path
if(Test-Path -LiteralPath $Destination){throw "Refusing to overwrite an existing deployment $Destination"}
$dest=[IO.Directory]::CreateDirectory($Destination).FullName
if($Profile -eq 'minimal'){[IO.File]::WriteAllText((Join-Path $dest 'minimal.flag'),'0.9')}
$utf8=[Text.UTF8Encoding]::new($true)
$binaries=if($WindowsShell){'cx-control.exe','cx-bench.exe','summit.jpg','glass.jpg'}else{'cx-init.exe','cx-desktop.exe','cx-bench.exe','CoreXBar.exe','summit.jpg','glass.jpg'}
if($WindowsShell){[IO.File]::WriteAllText((Join-Path $dest 'windows.flag'),'0.10')}
foreach($file in $binaries){
    [IO.File]::Copy((Join-Path $Bin $file),(Join-Path $dest $file),$false)
}
$commands=if($WindowsShell){'windows.cmd'}else{'provision.cmd','recover.cmd'}
foreach($file in $commands){
    $body=[IO.File]::ReadAllText("$root\installer\vm\$file").Replace([string][char]13,'').Replace([string][char]10,[Environment]::NewLine)
    $targetName=if($WindowsShell){"provision.cmd"}else{$file}
    [IO.File]::WriteAllText("$dest\$targetName",$body,[Text.Encoding]::ASCII)
}
[IO.File]::WriteAllText((Join-Path $dest 'theme.cmd'),[IO.File]::ReadAllText((Join-Path $root 'installer\vm\theme.cmd')),[Text.Encoding]::ASCII)
[IO.File]::WriteAllText((Join-Path $dest 'theme.ps1'),[IO.File]::ReadAllText((Join-Path $root 'installer\vm\theme.ps1')),$utf8)
[IO.File]::WriteAllText((Join-Path $dest 'postsetup.cmd'),[IO.File]::ReadAllText((Join-Path $root 'installer\vm\postsetup.cmd')),[Text.Encoding]::ASCII)
[IO.File]::WriteAllText((Join-Path $dest 'winrust.cmd'),[IO.File]::ReadAllText((Join-Path $root 'installer\vm\winrust.cmd')).Replace([string][char]13,'').Replace([string][char]10,[Environment]::NewLine),[Text.Encoding]::ASCII)
[IO.File]::WriteAllText((Join-Path $dest 'activate.cmd'),[IO.File]::ReadAllText((Join-Path $root 'installer\vm\activate.cmd')).Replace([string][char]13,'').Replace([string][char]10,[Environment]::NewLine),[Text.Encoding]::ASCII)
[IO.File]::WriteAllText((Join-Path $dest 'store.ps1'),[IO.File]::ReadAllText((Join-Path $root 'installer\vm\store.ps1')),[Text.UTF8Encoding]::new($true))
[IO.File]::WriteAllText((Join-Path $dest 'trim.cmd'),[IO.File]::ReadAllText((Join-Path $root 'installer\vm\trim.cmd')).Replace([string][char]13,'').Replace([string][char]10,[Environment]::NewLine),[Text.Encoding]::ASCII)
[IO.File]::WriteAllText((Join-Path $dest 'CoreXComponents.ps1'),[IO.File]::ReadAllText((Join-Path $root 'settings\CoreXComponents.ps1')),[Text.UTF8Encoding]::new($true))
[IO.File]::WriteAllText((Join-Path $dest 'wublock.cmd'),[IO.File]::ReadAllText((Join-Path $root 'installer\vm\wublock.cmd')).Replace([string][char]13,'').Replace([string][char]10,[Environment]::NewLine),[Text.Encoding]::ASCII)
[IO.File]::WriteAllText((Join-Path $dest 'tasks-off.cmd'),[IO.File]::ReadAllText((Join-Path $root 'installer\vm\tasks-off.cmd')).Replace([string][char]13,'').Replace([string][char]10,[Environment]::NewLine),[Text.Encoding]::ASCII)
[IO.File]::WriteAllText((Join-Path $dest 'glass.cmd'),[IO.File]::ReadAllText((Join-Path $root 'installer\vm\glass.cmd')),[Text.Encoding]::ASCII)
[IO.File]::WriteAllText((Join-Path $dest 'measure.cmd'),[IO.File]::ReadAllText((Join-Path $root 'installer\vm\measure.cmd')),[Text.Encoding]::ASCII)
if($ShellDir -and (Test-Path -LiteralPath $ShellDir)){
    $shellDest=Join-Path $dest 'shell'
    [void][IO.Directory]::CreateDirectory($shellDest)
    $shellRoot=(Resolve-Path -LiteralPath $ShellDir).Path
    foreach($f in Get-ChildItem -LiteralPath $shellRoot -Recurse -File){
        $rel=$f.FullName.Substring($shellRoot.Length+1)
        $t=Join-Path $shellDest $rel
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($t))
        [IO.File]::Copy($f.FullName,$t,$false)
    }
}
foreach($file in 'diagnostics\Measure-Session.ps1','settings\Control.ps1','security\Status.psm1','gaming\Games.psm1',
    'system\services\Services.psm1','system\services\Optimize.ps1','system\services\policy.json','system\services\Pagefile.ps1',
    'system\services\Strip.ps1',
    'system\packages\Packages.psm1','system\modules\ModuleManager.psm1'){
    $target=Join-Path $dest $file
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
    [IO.File]::WriteAllText($target,[IO.File]::ReadAllText((Join-Path $root $file)),$utf8)
}
$catalog=Join-Path $dest 'system\modules\manifests'
[void][IO.Directory]::CreateDirectory($catalog)
foreach($file in Get-ChildItem "$root\system\modules\manifests" -File -Filter '*.json'){
    if($file.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Linked manifest'}
    [IO.File]::Copy($file.FullName,(Join-Path $catalog $file.Name),$false)
}
Get-ChildItem -LiteralPath $dest -Recurse -File | Sort-Object FullName | ForEach-Object {
    [ordered]@{name=$_.FullName.Substring($dest.Length+1);bytes=$_.Length;sha256=(Get-FileHash -LiteralPath $_.FullName).Hash}
}
