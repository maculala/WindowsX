# Package pinned LTSC or the legacy 0.2 Minimal media, leaving WIMs unchanged.
# Requires PowerShell 7, NTFS and the project-local ADK Oscdimg.
#Requires -Version 7.0
[CmdletBinding()]
param(
    [string]$Media,
    [switch]$Stock,
    [switch]$CustomSetup,
    [switch]$WindowsShell,
    [ValidatePattern('^[a-zA-Z0-9_-]+$')][string]$Name = 'CoreX-Glass-0_9-x64',
    [switch]$Preflight
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = (Resolve-Path "$PSScriptRoot\..").Path
if($WindowsShell -and (!$Stock -or !$CustomSetup)){throw 'WindowsShell requires -Stock -CustomSetup'}
if($WindowsShell -and !$PSBoundParameters.ContainsKey('Name')){$Name='CoreX-11-0_10-x64'}
$stage = "$root\run\$Name"
$dest = "$root\build\out\$Name.iso"
if (!$Preflight) {
    foreach ($path in @($stage,$dest,"$dest.sha256","$dest.json")) {
        if (Test-Path -LiteralPath $path) { throw "Output exists. Choose a new -Name. $path" }
    }
}
$missing = @()
if ($Stock -and !$Media) {
    $Media = "$root\run\stock-ltsc-26100"
    if (!(Test-Path -LiteralPath $Media)) {
        $base = "$root\_iso\win11_ltsc2024_eval_en-us_x64.iso"
        if ((Get-Item -LiteralPath $root).PSDrive.Free -lt 12GB) { throw 'Need 12 GiB for original media and output.' }
        if ((Get-FileHash -LiteralPath $base).Hash -ne '67CEC5865EAA037A72DDC633A717A10A2BED50778862267223DDB9C60EF5DA68') {throw 'Unexpected LTSC ISO'}
        if ($Preflight) {Write-Host 'Input ISO verified. File tree will be checked after extraction.';return}
        & "$root\tools\7zip\7z.exe" x -aos "-o$Media" $base
        if ($LASTEXITCODE) {throw 'LTSC extraction failed'}
    }
}
if (!$Media) {
    $Media = "$root\build\verify\media"
    $base = "$root\build\out\CoreX-minimal-20261219-1021.iso"
    $missing = @(@('sources\install.wim','sources\boot.wim') | Where-Object { !(Test-Path -LiteralPath (Join-Path $Media $_)) })
    if ($missing) {
        if ((Get-FileHash -LiteralPath $base).Hash -ne 'D6AB647A012802E30FE4928AA949E22ED4F3FB94781DDD8F8CC5E83BE1B45118') {
            throw 'Unexpected Minimal 0.2 image.'
        }
        if ((Get-Item -LiteralPath $root).PSDrive.Free -lt 11GB) { throw 'Need 11 GiB for WIM cache and VM ISO.' }
        if ($Preflight) {
            Write-Host 'Minimal ISO hash verified. WIM cache will be restored and the full tree validated at build time.'
        } else {
            & "$root\tools\7zip\7z.exe" x -aos "-o$Media" $base @missing
            if ($LASTEXITCODE) {throw 'Cannot restore WIM cache.'}
        }
    }
}
$restorePending = $Preflight -and $missing
$source = (Resolve-Path -LiteralPath $Media).Path.TrimEnd('\')
$oscdimg = "$root\tools\oscdimg\oscdimg.exe"
$pin = '43FC4989174EE207DD4F13C1621BFF4538A155063A4F874B9CB0253BA54B0C84'
if ($Stock) { $pin='DCAE0B3676D9BA4DB81CC54FAC0E970753E8AAD9C78560194566492D144E9D08' }
$xml = "$root\installer\vm\autounattend.xml"
function Assert-Space {
    $free = (Get-Item -LiteralPath $root).PSDrive.Free
    Write-Host ("Available {0:N2} GiB, required {1:N2} GiB" -f ($free/1GB),($required/1GB))
    if ($free -lt $required) { throw 'Insufficient space for ISO and 1 GiB reserve.' }
}
if ([IO.Path]::GetPathRoot($root) -ne [IO.Path]::GetPathRoot($source)) { throw 'NTFS hardlinks need the same volume.' }
if ((Get-AuthenticodeSignature -LiteralPath $oscdimg).Status -ne 'Valid') { throw 'Oscdimg signature check failed.' }
$files = @(Get-ChildItem -LiteralPath $source -Force -File -Recurse |
    Where-Object { $_.FullName -ne "$source\autounattend.xml" })
if ($restorePending) {
    $files = @($files | Where-Object { $_.Name -notin 'install.wim','boot.wim' })
}
$required = ($files | Measure-Object Length -Sum).Sum + 1GB + 64MB
if ($restorePending) { $required=11GB }
Assert-Space
Write-Host 'Checking pinned file tree (no legacy answer file)...'
$lines = [string[]]@(
    foreach ($file in $files) {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse points are not supported.' }
        $file.FullName.Substring($source.Length+1) + '|' + (Get-FileHash -LiteralPath $file.FullName).Hash
    }
)
if ($restorePending) {
    $pin='8AC661E750943767C6B7FA76B8521DA668F851B3865D91229138FE3FEA053FD9'
}
[Array]::Sort($lines,[StringComparer]::Ordinal)
$actual = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash(
    [Text.Encoding]::UTF8.GetBytes(($lines -join "`n")))).Replace('-','')
if ($actual -ne $pin) { throw "Unexpected source media. Computed tree hash $actual" }
[xml]$answer = Get-Content -LiteralPath $xml -Raw
if ($answer.OuterXml -match 'DiskConfiguration|InstallTo|UserAccounts|AutoLogon|Bypass|ProductKey|Password') {
    throw 'Unsafe or unattended setup settings detected.'
}
Write-Host "Verified $($files.Count) files. Tree SHA256 $pin"
if ($Preflight) { return }
New-Item -ItemType Directory -Force -Path "$root\build\out","$root\run" | Out-Null
New-Item -ItemType Directory -Path $stage | Out-Null
& "$root\scripts\build-desktop.ps1" -Destination "$stage\bin" -WindowsShell:$WindowsShell
$tree = "$stage\media"
New-Item -ItemType Directory -Path $tree | Out-Null
try {
    foreach ($file in $files) {
        $to = Join-Path $tree $file.FullName.Substring($source.Length+1)
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to))
        if($CustomSetup -and $file.FullName -eq "$source\sources\boot.wim"){
            & "$root\image_builder\pe.ps1" -SourceWim $file.FullName -NewWim $to -Work "$stage\pe" -WindowsShell:$WindowsShell
        } else {
            New-Item -ItemType HardLink -Path $to -Target $file.FullName | Out-Null
        }
    }
    if($CustomSetup){
        $xml="$stage\pe\CoreXSetup\ru-normal.xml"
    }
    Copy-Item -LiteralPath $xml -Destination (Join-Path $tree 'autounattend.xml')
    $peHash=(Get-FileHash -LiteralPath "$tree\sources\boot.wim").Hash
    $payload = Join-Path $tree 'sources\$OEM$\$$\CoreX'
    $manifest=@(& "$root\deployment\Stage.ps1" -Bin "$stage\bin" -Destination $payload -Profile minimal -WindowsShell:$WindowsShell)
    Assert-Space
    $boot = "-bootdata:2#p0,e,b$tree\boot\etfsboot.com#pEF,e,b$tree\efi\microsoft\boot\efisys_noprompt.bin"
    $temp = "$stage\image.iso"
    $volume=if($WindowsShell){'-lCOREX_11_010'}else{'-lCOREX_VM_09'}
    & $oscdimg '-m' '-o' '-h' '-u2' '-udfver102' '-g' '-t12/19/2026,00:00:00' $volume $boot $tree $temp
    if ($LASTEXITCODE) { throw "Oscdimg failed ($LASTEXITCODE)" }
    $sum = (Get-FileHash -LiteralPath $temp).Hash
    [IO.File]::Move($temp,$dest)
    "$sum  $Name.iso" | Set-Content -LiteralPath "$dest.sha256" -Encoding ascii
    [ordered]@{
        image="$Name.iso";sha256=$sum;source_tree_sha256=$pin
        answer_sha256=(Get-FileHash -LiteralPath $xml).Hash
        source=if($Stock){'LTSC 2024 Evaluation x64 en-US'}else{'Minimal 0.2'}
        windows_shell=[bool]$WindowsShell;customized_pe=[bool]$CustomSetup;boot_sha256=$peHash
        payload=$manifest
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath "$dest.json" -Encoding utf8
    Write-Host "$dest  SHA256 $sum"
} finally {
    # Never recursively delete a supplied path. Unlink only this build's temporary tree.
    $resolved = (Resolve-Path -LiteralPath $tree).Path
    if ($resolved -eq "$root\run\$Name\media" -and !((Get-Item -LiteralPath $resolved).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        [IO.Directory]::Delete($resolved,$true)
    }
}
