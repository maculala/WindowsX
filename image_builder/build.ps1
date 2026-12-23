<#
.SYNOPSIS
    Core X image builder. Wraps DISM + oscdimg into one reproducible pipeline.

.DESCRIPTION
    Requires an elevated shell (DISM mount/apply and VHD creation need admin).
    Source ISO is expected in .\_iso\ or passed with -IsoPath.

    Steps: Preflight -> Extract -> Mount -> Unattend -> Modules -> Payload -> Commit -> Export.

.NOTES
    Everything is written under <repo>\build. No changes are made to the host OS.
#>
[CmdletBinding()]
param(
    [ValidateSet('minimal', 'full', 'custom')]
    [string]$Profile = 'minimal',

    [string]$IsoPath,
    [string]$WorkRoot,
    [string]$OutRoot,

    [ValidateSet('Iso', 'Wim')]
    [string]$Output = 'Iso',

    [ValidateRange(1,65535)][int]$ImageIndex = 1,
    [string[]]$RemoveModule=@(),
    [string]$DriverPath,
    [switch]$Compact,

    [switch]$Preflight,
    [switch]$SkipModules,
    [switch]$KeepWork
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if (-not $WorkRoot) { $WorkRoot = Join-Path $repoRoot 'build' }
if (-not $OutRoot) { $OutRoot = Join-Path $repoRoot 'build\out' }
$stamp=(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)
$logDir = Join-Path $WorkRoot ('logs\' + $stamp)
$work = Join-Path $WorkRoot ("work-"+$stamp)
$script:logFile = Join-Path $logDir 'build.log'

function Write-Step([string]$Message) {
    $line = "[{0:HH:mm:ss}] {1}" -f (Get-Date), $Message
    Write-Host $line -ForegroundColor Cyan
    Add-Content -LiteralPath $script:logFile -Value $line
}

function Write-Detail([string]$Message) {
    $line = "           $Message"
    Write-Host $line -ForegroundColor DarkGray
    Add-Content -LiteralPath $script:logFile -Value $line
}

function Fail([string]$Message) {
    Add-Content -LiteralPath $script:logFile -Value "ERROR: $Message"
    throw $Message
}

function Test-Admin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-FreeGB([string]$Path) {
    $drive = (Get-Item -LiteralPath $Path).PSDrive
    if (-not $drive) { $drive = Get-PSDrive -Name ([IO.Path]::GetPathRoot($Path).TrimEnd('\').TrimEnd(':')) }
    [math]::Round($drive.Free / 1GB, 1)
}

function Find-SourceIso {
    if ($IsoPath) {
        if (-not (Test-Path -LiteralPath $IsoPath)) { Fail "ISO not found: $IsoPath" }
        return (Resolve-Path -LiteralPath $IsoPath).Path
    }
    $candidates = @(Get-ChildItem -LiteralPath (Join-Path $repoRoot '_iso') -Filter '*.iso' -ErrorAction SilentlyContinue)
    if (-not $candidates) { Fail 'No ISO in .\_iso. Pass -IsoPath or download the LTSC 2024 image.' }
    if ($candidates.Count -gt 1) {
        Write-Detail "Multiple ISOs found, using newest: $($candidates[0].Name)"
        $candidates = @($candidates | Sort-Object LastWriteTime -Descending)
    }
    $candidates[0].FullName
}

function Find-Oscdimg {
    # 1. Project-local copy extracted by scripts\get-oscdimg.ps1 (no admin needed).
    $direct = Join-Path $repoRoot 'tools\oscdimg\oscdimg.exe'
    if (Test-Path -LiteralPath $direct) { return $direct }
    $local = Get-ChildItem -LiteralPath (Join-Path $repoRoot 'tools\oscdimg') -Filter 'oscdimg.exe' -Recurse -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($local) { return $local.FullName }
    # 2. System-wide ADK installation.
    $kits = 'C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools'
    $found = Get-ChildItem -LiteralPath $kits -Recurse -Filter 'oscdimg.exe' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match 'amd64' } | Select-Object -First 1
    if ($found) { return $found.FullName }
    $cmd = Get-Command oscdimg.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $null
}

function New-RequiredSpace([string]$Path, [double]$Gigabytes, [string]$Reason) {
    $free = Get-FreeGB $Path
    Write-Detail ("free on {0}: {1} GB, required: {2} GB ({3})" -f (Split-Path -Qualifier $Path), $free, $Gigabytes, $Reason)
    if ($free -lt $Gigabytes) {
        Fail "Not enough space on $(Split-Path -Qualifier $Path): $free GB free, $Gigabytes GB required"
    }
}

# ---------------------------------------------------------------- preflight

New-Item -ItemType Directory -Force -Path $logDir, $OutRoot | Out-Null
Write-Step "Core X NT image builder 0.7"
Write-Detail "profile=$Profile output=$Output index=$ImageIndex"

$iso = Find-SourceIso
Write-Detail "source ISO: $iso ($([math]::Round((Get-Item $iso).Length / 1GB, 2)) GB)"

$admin = Test-Admin
Write-Detail "elevated: $admin"
$oscdimg = Find-Oscdimg
Write-Detail "oscdimg: $(if ($oscdimg) { $oscdimg } else { 'NOT FOUND' })"
Write-Detail "dism: $((Get-Command dism.exe).Source)"

Import-Module "$repoRoot\system\modules\ModuleManager.psm1" -Force
$validation=Test-CxManifests
if(!$validation.Ok){Fail ($validation.Issues -join ', ')}
if($Profile -eq 'custom'){
    $omit=@($RemoveModule | Sort-Object -Unique)
} else {
    if($RemoveModule.Count){Fail 'Use custom for manual removal'}
    $config=Get-Content -LiteralPath "$PSScriptRoot\config\$Profile.json" -Raw | ConvertFrom-Json
    $omit=@($config.remove)
    foreach($id in $config.keep){
        if($id -in $omit){Fail "Conflict in profile: $id"}
        $null=Get-CxModule -Id $id
    }
}
foreach($id in $omit){
    $item=Get-CxModule -Id $id
    if(!$item.removable -or $item.protected -or @(Get-CxModuleDependents -Id $id).Count){
        Fail "Cannot remove protected or required component $id"
    }
}
if($DriverPath){
    $DriverPath=(Resolve-Path -LiteralPath $DriverPath).Path
    if(!(Test-Path -LiteralPath $DriverPath -PathType Container)){Fail 'DriverPath must be a directory of signed INF packages'}
    $drivers=@(Get-ChildItem -LiteralPath $DriverPath -Filter '*.inf' -Recurse -File)
    if(!$drivers.Count){Fail 'No INF drivers found'}
}
if($Output -eq 'Wim' -and $Compact){Fail 'Compact is a Windows Setup option. Select ISO.'}
Write-Detail ("Selected optional removals: "+($omit -join ', '))
# ISO 4.8 + extracted 5.5 + mounted 6.5 + output 4.8
$required = 22.0
if ($Output -eq 'Wim') { $required = 16.0 }

if ($Preflight) {
    New-RequiredSpace $WorkRoot $required 'work + image'
    if (-not $admin) { Write-Host 'PREFLIGHT: FAIL - not elevated' -ForegroundColor Yellow }
    if ($Output -eq 'Iso' -and -not $oscdimg) { Write-Host 'PREFLIGHT: WARN - oscdimg missing, ISO export will fail' -ForegroundColor Yellow }
    if ($admin -and $Output -eq 'Iso' -and $oscdimg) { Write-Host 'PREFLIGHT: OK for ISO' -ForegroundColor Green }
    return
}

if (-not $admin) { Fail 'Administrator rights required for DISM. Re-run in an elevated PowerShell.' }
New-RequiredSpace $WorkRoot $required 'work + image'
if ($Output -eq 'Iso' -and -not $oscdimg) {
    Fail 'oscdimg.exe not found. Install Windows ADK Deployment Tools or use -Output Wim.'
}

# ---------------------------------------------------------------- extract

$extractDir = Join-Path $work 'media'
$mountDir = Join-Path $work 'mount'
if(Test-Path -LiteralPath $work){Fail 'Build staging directory already exists'}
& "$repoRoot\scripts\build-desktop.ps1" -Destination "$work\bin"

if (Test-Path $extractDir) {
    Fail 'Unexpected pre-existing media'
} else {
    Write-Step 'Mounting source ISO'
    $image=Get-DiskImage -ImagePath $iso
    $alreadyMounted=$image.Attached
    if(!$alreadyMounted){$image = Mount-DiskImage -ImagePath $iso -PassThru}
    try {
        $volume = $image | Get-Volume
        $letter = $volume.DriveLetter
        if (-not $letter) { Fail 'Mounted ISO has no drive letter' }
        Write-Step "Copying media from ${letter}:"
        New-Item -ItemType Directory -Force -Path $extractDir | Out-Null
        Copy-Item -Path "${letter}:\*" -Destination $extractDir -Recurse -Force
    }
    finally {
        if(!$alreadyMounted){Dismount-DiskImage -ImagePath $iso | Out-Null}
    }
}

$wimPath = Join-Path $extractDir 'sources\install.wim'
if (-not (Test-Path $wimPath)) {
    $esd = Join-Path $extractDir 'sources\install.esd'
    if (Test-Path $esd) {
        Write-Step 'Converting install.esd to install.wim'
        & dism.exe /Export-Image /SourceImageFile:$esd /SourceIndex:$ImageIndex /DestinationImageFile:$wimPath /Compress:max /CheckIntegrity
        if ($LASTEXITCODE -ne 0) { Fail 'ESD to WIM conversion failed' }
        $ImageIndex=1
        Move-Item -LiteralPath $esd -Destination (Join-Path $work 'original.esd')
    }
    else { Fail 'install.wim/esd not found in media' }
}

# Files copied from the mounted ISO keep the ReadOnly attribute; DISM cannot mount
# a read-only WIM. Clear it on the image files before mounting.
Get-ChildItem -LiteralPath (Join-Path $extractDir 'sources') -Include '*.wim','*.esd' -File -ErrorAction SilentlyContinue |
    ForEach-Object { $_.IsReadOnly = $false }
if (Test-Path -LiteralPath $wimPath) { (Get-Item -LiteralPath $wimPath).IsReadOnly = $false }

Write-Step 'Available images'
& dism.exe /Get-WimInfo /WimFile:$wimPath | Tee-Object -FilePath (Join-Path $logDir 'wiminfo.txt') | Out-Host
if ($LASTEXITCODE -ne 0) { Fail 'DISM Get-WimInfo failed' }

# ---------------------------------------------------------------- mount

if (Test-Path -LiteralPath $mountDir) { Fail 'Refusing to discard an existing mount' }
New-Item -ItemType Directory -Force -Path $mountDir | Out-Null

Write-Step "Mounting image index $ImageIndex"
& dism.exe /Mount-Image /ImageFile:$wimPath /Index:$ImageIndex /MountDir:$mountDir
if ($LASTEXITCODE -ne 0) { Fail 'Mount-Image failed' }

try {
    # ------------------------------------------------------------ unattend
    Write-Step 'Applying unattend.xml'
    $panther = Join-Path $mountDir 'Windows\Panther'
    New-Item -ItemType Directory -Force -Path $panther | Out-Null
    [xml]$answer=Get-Content -LiteralPath "$repoRoot\installer\vm\autounattend.xml" -Raw
    if(!$Compact){$answer.unattend.settings[0].component.ImageInstall.OSImage.Compact='false'}
    if ($Output -eq 'Iso'){
        $answerFile=Join-Path $extractDir 'autounattend.xml'
    } else {
        $answerFile=Join-Path $panther 'unattend.xml'
    }
    if(Test-Path -LiteralPath $answerFile){throw "Existing answer file $answerFile"}
    $answer.Save($answerFile)
    if($DriverPath){
        Write-Step 'Injecting signed INF drivers into the offline OS only'
        & dism.exe /Image:$mountDir /Add-Driver /Driver:$DriverPath /Recurse
        if($LASTEXITCODE){throw 'Driver integration failed'}
    }

    # ------------------------------------------------------------ modules
    if (-not $SkipModules) {
        Write-Step "Applying module profile '$Profile'"
        foreach ($id in $omit) {
            $result = Remove-CxModule -Id $id -ImagePath $mountDir -JournalPath (Join-Path $logDir 'module-journal.jsonl') -Confirm:$false
            Write-Detail ("module {0}: planned={1} removed={2}" -f $id, $result.Planned, $result.Removed)
        }
        Write-Detail ("profile '{0}' processed: {1} modules listed" -f $Profile, @($omit).Count)
    }

    # ------------------------------------------------------------ payload
    $payload = Join-Path $mountDir 'Windows\CoreX'
    $manifest=@(& "$repoRoot\deployment\Stage.ps1" -Bin "$work\bin" -Destination $payload -Profile $Profile)
    $manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath "$logDir\payload.json" -Encoding UTF8

    # ------------------------------------------------------------ commit
    Write-Step 'Committing image'
    & dism.exe /Unmount-Image /MountDir:$mountDir /Commit
    if ($LASTEXITCODE -ne 0) { Fail 'Unmount/Commit failed' }
}
catch {
    Write-Step "Failure, discarding mount: $($_.Exception.Message)"
    & dism.exe /Unmount-Image /MountDir:$mountDir /Discard | Out-Null
    throw
}

# ---------------------------------------------------------------- export

$name = "CoreX-NT-0_7-$Profile-$stamp"
New-RequiredSpace $OutRoot 6.0 'output image'
if(Test-Path -LiteralPath (Join-Path $OutRoot "$name.$Output")){Fail 'Output already exists'}

switch ($Output) {
    'Wim' {
        $out = Join-Path $OutRoot "$name.wim"
        [IO.File]::Copy($wimPath,$out,$false)
        Write-Step "Done: $out"
    }
    'Iso' {
        $out = Join-Path $OutRoot "$name.iso"
        Write-Step 'Preparing bootable ISO'
        $media = $extractDir
        # Replace install.wim with the modified one (DISM already updated the copy in media? no: we mounted media\sources\install.wim, so it is updated in place)
        $etfsboot = Join-Path $media 'boot\etfsboot.com'
        $efisys = Join-Path $media 'efi\microsoft\boot\efisys.bin'
        $args = @(
            "-m", "-o", "-u2", "-udfver102",
            "-bootdata:2#p0,e,b$etfsboot#pEF,e,b$efisys",
            $media, $out
        )
        & $oscdimg @args
        if ($LASTEXITCODE -ne 0) { Fail "oscdimg failed with exit code $LASTEXITCODE" }
        Write-Step "Done: $out ($([math]::Round((Get-Item $out).Length / 1GB, 2)) GB)"
    }
}

$digest=(Get-FileHash -LiteralPath $out).Hash
"$digest  $([IO.Path]::GetFileName($out))" | Set-Content -LiteralPath "$out.sha256" -Encoding ascii
if (-not $KeepWork) {
    $expected=Join-Path (Resolve-Path -LiteralPath $WorkRoot).Path ("work-"+$stamp)
    $actual=(Resolve-Path -LiteralPath $work).Path
    if ($actual -ne $expected -or (Get-Item -LiteralPath $actual).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        Fail 'Refusing to clean unexpected staging path'
    }
    if(Get-ChildItem -LiteralPath $mountDir -Force){Fail 'Mount directory is not empty'}
    Write-Step 'Cleaning current staging only'
    Remove-Item -LiteralPath $actual -Recurse -Force
}
Write-Step 'Build finished'
