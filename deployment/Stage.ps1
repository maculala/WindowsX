# Stage the Core X C runtime for the WIM/ISO build paths. ASCII-only file; PowerShell 5.1/7 compatible.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Bin,[Parameter(Mandatory)][string]$Destination,
      [ValidateSet('minimal','full','custom')][string]$Profile='full',[switch]$WindowsShell,
      [string]$ShellDir='',
      [string]$OfflineExe='',[string]$TiExe='',[string]$Catalog='',[string]$VaultWim='',[string]$VaultManifest='',
      [string]$EngineSource='',[string]$WimlibDir='',[string]$ComponentsExe='')
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot\..").Path
if(Test-Path -LiteralPath $Destination){throw "Refusing to overwrite an existing deployment $Destination"}
$dest=[IO.Directory]::CreateDirectory($Destination).FullName
if($Profile -eq 'minimal'){[IO.File]::WriteAllText((Join-Path $dest 'minimal.flag'),'0.9')}
$utf8=[Text.UTF8Encoding]::new($true)
if($WindowsShell){[IO.File]::WriteAllText((Join-Path $dest 'windows.flag'),'0.10')}
if(!$OfflineExe){$OfflineExe=Join-Path $root 'run\offline-target\release\corex-offline.exe'}
if(!$TiExe){$TiExe=Join-Path $root 'run\ti-target\release\corex-ti.exe'}
if(!$Catalog){$Catalog=Join-Path $root 'catalog\components.json'}
if(!$VaultWim){$VaultWim=Join-Path $root 'run\vault\vault.wim'}
if(!$VaultManifest){$VaultManifest=Join-Path $root 'catalog\vault.manifest.json'}
if(!$EngineSource){$EngineSource=Join-Path $root 'system\engine'}
if(!$WimlibDir){$WimlibDir=Join-Path $root 'run\wimlib145'}
if(!$ComponentsExe){$ComponentsExe=Join-Path $root 'run\components-target\release\CoreXComponents.exe'}
foreach($f in $OfflineExe,$TiExe,$Catalog,$VaultWim,$VaultManifest,(Join-Path $WimlibDir 'wimlib-imagex.exe'),(Join-Path $WimlibDir 'libwim-15.dll'),(Join-Path $EngineSource 'CoreXEngine.ps1'),(Join-Path $EngineSource 'CoreXEngine.psm1'),$ComponentsExe){
    if(!(Test-Path -LiteralPath $f)){throw "Required A2 file not found: $f"}
}
# Theme assets only; the Stage C UI is the single native CoreXComponents.exe (no legacy desktop/control binaries).
$binaries='summit.jpg','glass.jpg'
foreach($file in $binaries){
    [IO.File]::Copy((Join-Path $Bin $file),(Join-Path $dest $file),$false)
}
# Thin provisioning scripts: offline phase is corex-offline.exe in WinPE; postsetup only calls CoreXEngine.ps1.
foreach($file in 'provision.cmd','postsetup.cmd','theme.cmd'){
    [IO.File]::WriteAllText((Join-Path $dest $file),[IO.File]::ReadAllText("$root\installer\vm\$file"),[Text.Encoding]::ASCII)
}
[IO.File]::WriteAllText((Join-Path $dest 'theme.ps1'),[IO.File]::ReadAllText("$root\installer\vm\theme.ps1"),$utf8)
# Engine + catalog + bin + vault.
$engDest=Join-Path $dest 'system\engine'
[void][IO.Directory]::CreateDirectory($engDest)
foreach($f in 'CoreXEngine.psm1','CoreXEngine.ps1'){
    [IO.File]::Copy((Join-Path $EngineSource $f),(Join-Path $engDest $f),$false)
}
$catDest=Join-Path $dest 'catalog'
[void][IO.Directory]::CreateDirectory("$catDest\selections")
[IO.File]::Copy($Catalog,(Join-Path $catDest 'components.json'),$false)
[IO.File]::Copy($VaultManifest,(Join-Path $catDest 'vault.manifest.json'),$false)
foreach($f in Get-ChildItem (Join-Path $root 'catalog\selections') -File -Filter '*.json'){
    [IO.File]::Copy($f.FullName,(Join-Path (Join-Path $catDest 'selections') $f.Name),$false)
}
$binDest=Join-Path $dest 'bin'
[void][IO.Directory]::CreateDirectory($binDest)
[IO.File]::Copy($OfflineExe,(Join-Path $binDest 'corex-offline.exe'),$false)
[IO.File]::Copy($TiExe,(Join-Path $binDest 'corex-ti.exe'),$false)
[IO.File]::Copy((Join-Path $WimlibDir 'wimlib-imagex.exe'),(Join-Path $binDest 'wimlib-imagex.exe'),$false)
[IO.File]::Copy((Join-Path $WimlibDir 'libwim-15.dll'),(Join-Path $binDest 'libwim-15.dll'),$false)
$vaultDest=Join-Path $dest 'vault.wim'
try { New-Item -ItemType HardLink -Path $vaultDest -Target $VaultWim -ErrorAction Stop | Out-Null } catch { [IO.File]::Copy($VaultWim,$vaultDest,$false) }
# Shell payload (WinRust, configs, shortcuts). MAS_AIO.cmd must never be staged.
if($ShellDir -and (Test-Path -LiteralPath $ShellDir)){
    $shellDest=Join-Path $dest 'shell'
    [void][IO.Directory]::CreateDirectory($shellDest)
    $shellRoot=(Resolve-Path -LiteralPath $ShellDir).Path
    foreach($f in Get-ChildItem -LiteralPath $shellRoot -Recurse -File){
        if($f.Name -ieq 'MAS_AIO.cmd'){continue}
        if($f.Name -ieq 'CoreXComponents.exe'){continue}
        $rel=$f.FullName.Substring($shellRoot.Length+1)
        $t=Join-Path $shellDest $rel
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($t))
        [IO.File]::Copy($f.FullName,$t,$false)
    }
}
# Stage C: the native CoreXComponents.exe is the only UI; legacy PowerShell services/security/settings
# modules and old manifests are intentionally no longer staged.
$shellDest=Join-Path $dest 'shell'
[void][IO.Directory]::CreateDirectory($shellDest)
[IO.File]::Copy($ComponentsExe,(Join-Path $shellDest 'CoreXComponents.exe'),$false)
Get-ChildItem -LiteralPath $dest -Recurse -File | Sort-Object FullName | ForEach-Object {
    [ordered]@{name=$_.FullName.Substring($dest.Length+1);bytes=$_.Length;sha256=(Get-FileHash -LiteralPath $_.FullName).Hash}
}
