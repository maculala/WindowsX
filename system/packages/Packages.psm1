# User-owned, single-file packages. No setup scripts, no elevation, no service installation.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$script:Root=Join-Path $env:LOCALAPPDATA 'CoreX\Packages'

function Assert-CxId([string]$Id) {
    if($Id -cnotmatch '^[a-z][a-z0-9-]{0,47}$' -or $Id -match '^(con|prn|aux|nul|com\d|lpt\d)$'){throw "Invalid ID $Id"}
}

function Read-CxState {
    $file=Join-Path $script:Root 'active.json'
    if(Test-Path -LiteralPath $file){return (Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json)}
    [pscustomobject]@{revision=0;packages=@()}
}

function Get-CxPayload($Package) {
    Assert-CxId $Package.id
    if($Package.sha256 -notmatch '^[0-9A-Fa-f]{64}$'){throw 'Invalid hash'}
    Join-Path $script:Root ("objects\"+$Package.sha256+".exe")
}

function Get-CxPackage {
    foreach($p in (Read-CxState).packages) {
        $path=Get-CxPayload $p
        $file=Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
        $ok=$false
        $length=$null
        if($file){$ok=(Get-FileHash -LiteralPath $path).Hash -eq $p.sha256;$length=$file.Length}
        [pscustomobject]@{Id=$p.id;Version=$p.version;Enabled=$p.enabled;Healthy=$ok;Bytes=$length;DependsOn=($p.dependsOn -join ', ')}
    }
}

function Assert-CxGraph($State) {
    $index=@{}
    foreach($p in $State.packages) {
        Assert-CxId $p.id
        if($index.ContainsKey($p.id)){throw 'Duplicate package'}
        $index[$p.id]=$p
    }
    $done=@{}
    function Visit-CxPackage([string]$Id,[string[]]$Chain) {
        if($Chain -contains $Id){throw "Cycle at $Id"}
        if($done[$Id]){return}
        $node=$index[$Id]
        foreach($dep in $node.dependsOn) {
            if(!$index.ContainsKey($dep)){throw "$Id needs $dep"}
            if($node.enabled -and !$index[$dep].enabled){throw "$Id needs enabled $dep"}
            Visit-CxPackage $dep ($Chain+@($Id))
        }
        $done[$Id]=$true
    }
    foreach($id in $index.Keys){Visit-CxPackage $id @()}
}

function Set-CxPackage {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][ValidateSet('Install','Repair','Enable','Disable','Remove','Rollback')][string]$Action,
        [string]$Id,[string]$Manifest
    )
    if(![Environment]::Is64BitOperatingSystem){throw 'Requires x64 Windows'}
    if(!$PSCmdlet.ShouldProcess("$Id $Manifest",$Action)){return}
    [void][IO.Directory]::CreateDirectory((Join-Path $script:Root 'objects'))
    $lock=[IO.File]::Open((Join-Path $script:Root 'write.lock'),'OpenOrCreate','ReadWrite','None')
    try {
        $active=Join-Path $script:Root 'active.json'
        $state=Read-CxState
        $rev=[long]$state.revision
        $current=@($state.packages)
        if($Action -eq 'Rollback'){
            if($rev -lt 1){throw 'No earlier revision'}
            $before=Join-Path $script:Root "state-$($rev-1).json"
            if($rev -eq 1){$state.packages=@()}
            else {$state=Get-Content -LiteralPath $before -Raw -Encoding UTF8 | ConvertFrom-Json}
        } elseif($Action -in 'Install','Repair'){
            $source=(Resolve-Path -LiteralPath $Manifest).Path
            $m=Get-Content -LiteralPath $source -Raw -Encoding UTF8 | ConvertFrom-Json
            Assert-CxId $m.id
            if ($m.version -notmatch '^\d+\.\d+\.\d+$' -or $m.arch -ne 'x64' -or
                $m.file -notmatch '^[a-zA-Z0-9_-]+\.exe$' -or $m.dependsOn -isnot [array]){throw 'Invalid manifest'}
            $id=$m.id
            $dst=Get-CxPayload $m
            $exe=Join-Path (Split-Path -Parent $source) $m.file
            $old=$current | Where-Object id -eq $id
            if($Action -eq 'Repair' -and (!$old -or $old.sha256 -ne $m.sha256)){throw 'Repair requires the installed version and hash'}
            $entry=[pscustomobject]@{id=$Id;version=$m.version;sha256=$m.sha256;dependsOn=@($m.dependsOn);enabled=$true}
            if($old){$entry.enabled=$old.enabled}
            if($Action -eq 'Repair'){$entry=$old}
            $state.packages=@($current | Where-Object id -ne $id)+@($entry)
            Assert-CxGraph $state
            $staging=Join-Path $script:Root ([guid]::NewGuid().ToString('N')+'.part')
            [IO.File]::Copy($exe,$staging,$false)
            try {
                if((Get-FileHash -LiteralPath $staging).Hash -ne $m.sha256){throw 'Payload hash mismatch'}
                if(!(Test-Path -LiteralPath $dst)){[IO.File]::Move($staging,$dst)}
                elseif((Get-FileHash -LiteralPath $dst).Hash -ne $m.sha256){
                    [IO.File]::Replace($staging,$dst,"$dst.$([guid]::NewGuid()).damaged")
                }
            } finally {if([IO.File]::Exists($staging)){[IO.File]::Delete($staging)}}
        } else {
            Assert-CxId $Id
            $entry=$current | Where-Object id -eq $Id
            if(!$entry){throw "Package $Id not installed"}
            if($Action -eq 'Remove'){$state.packages=@($current | Where-Object id -ne $Id)}
            else {$entry.enabled=($Action -eq 'Enable')}
        }
        Assert-CxGraph $state
        foreach($p in $state.packages){
            if($p.enabled -and (Get-FileHash -LiteralPath (Get-CxPayload $p)).Hash -ne $p.sha256){throw "Damaged $($p.id)"}
        }
        $state.revision=$rev+1
        $next=Join-Path $script:Root ([guid]::NewGuid().ToString('N')+'.json')
        $state | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $next -Encoding UTF8
        if($rev){[IO.File]::Replace($next,$active,(Join-Path $script:Root "state-$rev.json"))}
        else {[IO.File]::Move($next,$active)}
        [pscustomobject]@{revision=$state.revision;action=$Action;id=$Id;utc=[datetime]::UtcNow.ToString('o')} |
            ConvertTo-Json -Compress | Add-Content -LiteralPath (Join-Path $script:Root 'events.jsonl') -Encoding UTF8
    } finally {$lock.Dispose()}
}

function Start-CxPackage {
    [CmdletBinding(SupportsShouldProcess,ConfirmImpact='High')]
    param([Parameter(Mandatory)][string]$Id)
    Assert-CxId $Id
    $state=Read-CxState
    Assert-CxGraph $state
    $p=$state.packages | Where-Object id -eq $Id
    if(!$p -or !$p.enabled){throw 'Package absent or disabled'}
    $path=Get-CxPayload $p
    if((Get-FileHash -LiteralPath $path).Hash -ne $p.sha256){throw 'Damaged package'}
    if($PSCmdlet.ShouldProcess($path,'Launch application')){
        $si=[Diagnostics.ProcessStartInfo]::new($path)
        $si.UseShellExecute=$false
        $si.WorkingDirectory=Split-Path -Parent $path
        [Diagnostics.Process]::Start($si)
    }
}
Export-ModuleMember -Function Get-CxPackage,Set-CxPackage,Start-CxPackage
