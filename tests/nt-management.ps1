# Standalone offline tests. No DISM operations, launches, or system configuration changes.
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot\..").Path
$work=Join-Path ([IO.Path]::GetTempPath()) ("cx-management-"+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($work)
$profileRoot=$env:LOCALAPPDATA
function Assert-Condition([bool]$Value,[string]$Reason){if(!$Value){throw $Reason}}
function Assert-Refused([scriptblock]$Operation,[string]$Expected){
    try{& $Operation}catch{if($_.Exception.Message -like $Expected){return};throw}
    throw "Operation was accepted, expected $Expected"
}
try {
    Import-Module "$root\system\modules\ModuleManager.psm1" -Force
    $catalog=Test-CxManifests
    Assert-Condition $catalog.Ok ($catalog.Issues -join ', ')
    Assert-Refused {Get-CxModule -Id '..\win32'} '*Invalid module id*'
    Assert-Refused {Remove-CxModule -Id 'win32' -ImagePath $work -DryRun} '*protected*'
    $bad=Join-Path $work 'catalog'
    [void][IO.Directory]::CreateDirectory($bad)
    foreach($id in 'win32','nt-kernel'){
        $m=Get-CxModule -Id $id
        $m.dependsOn=@($(if($id -eq 'win32'){'nt-kernel'}else{'win32'}))
        $m | Select-Object * -ExcludeProperty _path | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath "$bad\$id.json"
    }
    $cycle=Test-CxManifests -ManifestRoot $bad
    Assert-Condition (!$cycle.Ok -and ($cycle.Issues -join ', ') -like '*cycle*') 'Cycle accepted'
    $env:LOCALAPPDATA=$work
    Import-Module "$root\system\packages\Packages.psm1" -Force
    foreach($id in 'base','app'){
        $file=Join-Path $work "$id.exe"
        # Deliberately inert bytes. This test exercises storage and never launches payloads.
        [IO.File]::WriteAllText($file,$id)
        $manifest=@{id=$id;arch='x64';version='1.0.0';file="$id.exe";sha256=(Get-FileHash $file).Hash;dependsOn=@()}
        if($id -eq 'app'){$manifest.dependsOn=@('base')}
        $manifest | ConvertTo-Json | Set-Content -LiteralPath "$work\$id.json"
        Set-CxPackage Install -Manifest "$work\$id.json"
    }
    Assert-Refused {Set-CxPackage Disable -Id 'base'} '*needs enabled*'
    Assert-Refused {Set-CxPackage Remove -Id 'base'} '*needs base*'
    Set-CxPackage Remove -Id 'app'
    Set-CxPackage Rollback
    $packages=@(Get-CxPackage)
    Assert-Condition ($packages.Count -eq 2 -and !@($packages | Where-Object {!$_.Healthy}).Count) 'Bad rollback'
    [IO.File]::WriteAllText("$work\app.exe",'changed')
    Assert-Refused {Set-CxPackage Repair -Manifest "$work\app.json"} '*hash mismatch*'
} finally {
    $env:LOCALAPPDATA=$profileRoot
    Remove-Module Packages,ModuleManager -ErrorAction SilentlyContinue
    Write-Host "Fixture directory: $work"
}
