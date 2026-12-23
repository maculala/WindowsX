Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$script:Modes=@('Balanced Gaming','Maximum Performance','Low Latency','Battery Gaming','Custom')

function Find-CxGame {
    $steam=Get-ItemPropertyValue 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction SilentlyContinue
    if($steam) {
        $lib=Join-Path $steam 'steamapps\libraryfolders.vdf'
        $folders=@($steam)
        if(Test-Path -LiteralPath $lib) {
            foreach($line in Get-Content -LiteralPath $lib -Encoding UTF8) {
                if($line -match '^\s*"path"\s+"([^"]+)"'){$folders+=$Matches[1].Replace('\\','\')}
            }
        }
        foreach($place in ($folders | Sort-Object -Unique)) {
            $apps=Join-Path $place 'steamapps'
            foreach($file in Get-ChildItem -LiteralPath $apps -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue){
                $data=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
                if($data -match '"installdir"\s+"([^"]+)"') {
                    $dir=Join-Path $apps ('common\'+$Matches[1])
                    if($data -match '"name"\s+"([^"]+)"' -and (Test-Path -LiteralPath $dir -PathType Container)){
                        [pscustomobject]@{Platform='Steam';Title=$Matches[1];Directory=$dir}
                    }
                }
            }
        }
    }
    $epic=Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    foreach($file in Get-ChildItem -LiteralPath $epic -File -Filter '*.item' -ErrorAction SilentlyContinue){
        try {
            $m=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            if(Test-Path -LiteralPath $m.InstallLocation -PathType Container) {
                [pscustomobject]@{Platform='Epic';Title=$m.DisplayName;Directory=$m.InstallLocation}
            }
        } catch {Write-Warning "Unreadable manifest $($file.Name)"}
    }
}
function Set-CxGameMode {
    param([Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][int]$Mode)
    $game=Get-Item -LiteralPath $Path
    if($game.PSIsContainer -or $game.Extension -ne '.exe' -or $game.FullName.Length -gt 1023){throw 'Choose a local EXE'}
    if($Mode -lt -1 -or $Mode -ge $script:Modes.Count){throw 'Unknown game mode'}
    $key=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\CoreX\Games')
    try {
        if($Mode -eq -1){$key.DeleteValue($game.FullName,$false)}
        else {$key.SetValue($game.FullName,$Mode,[Microsoft.Win32.RegistryValueKind]::DWord)}
    } finally {$key.Close()}
}
function Get-CxGameMode {
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\CoreX\Games')
    if(!$key){return}
    try {
        foreach($exe in $key.GetValueNames()){
            $i=[int]$key.GetValue($exe)
            if($i -ge 0 -and $i -lt $script:Modes.Count){
                [pscustomobject]@{Path=$exe;Profile=$script:Modes[$i]}
            }
        }
    } finally {$key.Close()}
}

function Start-CxFrameCapture {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$PresentMon,
        [Parameter(Mandatory)][ValidateRange(1,2147483647)][int]$ProcessId,
        [ValidateRange(5,600)][int]$Seconds=30
    )
    $tool=Get-Item -LiteralPath $PresentMon
    if($tool.Name -notmatch '^PresentMon[^\\]*\.exe$'){throw 'Choose the standalone PresentMon executable.'}
    $process=Get-Process -Id $ProcessId -ErrorAction Stop
    $dir=Join-Path $env:LOCALAPPDATA 'CoreX\Frames'
    [void][IO.Directory]::CreateDirectory($dir)
    $log=Join-Path $dir ("$ProcessId-"+[guid]::NewGuid().ToString('N')+'.csv')
    $cmd="--process_id $ProcessId --v1_metrics --timed $Seconds --terminate_after_timed --output_file "+[char]34+$log+[char]34
    $si=[Diagnostics.ProcessStartInfo]::new($tool.FullName,$cmd)
    $si.UseShellExecute=$false
    $si.WorkingDirectory=$tool.DirectoryName
    [pscustomobject]@{Process=[Diagnostics.Process]::Start($si);Log=$log;Name=$process.ProcessName;Id=$ProcessId}
}
function Read-CxFrames {
    param([Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][string]$Bench)
    $result=& $Bench frames $Path
    if($LASTEXITCODE){throw 'Invalid frame log. Use PresentMon --v1_metrics or one positive ms value per line.'}
    $samples=[Collections.Generic.Queue[double]]::new()
    $csv=(Get-Content -LiteralPath $Path -TotalCount 1) -match ','
    function Add-FrameSample([string]$Value){
        $n=0.0
        if([double]::TryParse($Value,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$n) -and $n -gt 0){
            if($samples.Count -eq 240){[void]$samples.Dequeue()}
            $samples.Enqueue($n)
        }
    }
    if($csv){
        Import-Csv -LiteralPath $Path | ForEach-Object {Add-FrameSample $_.MsBetweenPresents}
    }else{
        Get-Content -LiteralPath $Path | ForEach-Object {Add-FrameSample $_}
    }
    [pscustomobject]@{Summary=($result | ConvertFrom-Json);Values=$samples.ToArray()}
}
Export-ModuleMember -Function Find-CxGame,Set-CxGameMode,Get-CxGameMode,Start-CxFrameCapture,Read-CxFrames
