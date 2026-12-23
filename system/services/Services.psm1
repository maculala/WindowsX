# One request, one row per host process. Do not assign shared process RAM to a single service.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Get-CxServiceHost {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object[]]$Modules)
    $owners=@{}
    foreach($module in $Modules){
        foreach($name in $module.services){
            if(!$owners.ContainsKey($name)){ $owners[$name]=@() }
            $owners[$name]+=$module.id
        }
    }
    $groups=@{}
    $seen=@{}
    foreach($service in Get-CimInstance Win32_Service -Property Name,State,ProcessId){
        $seen[$service.Name]=$true
        $key=if($service.ProcessId){"pid-$($service.ProcessId)"}else{"svc-$($service.Name)"}
        if(!$groups.ContainsKey($key)){$groups[$key]=[Collections.Generic.List[object]]::new()}
        $groups[$key].Add($service)
    }
    foreach($group in $groups.Values){
        $number=$group[0].ProcessId
        $names=@($group | ForEach-Object {$_.Name} | Sort-Object)
        $modulesForGroup=@(foreach($name in $names){if($owners.ContainsKey($name)){$owners[$name]}})
        $memory=$null
        if($number){
            $process=Get-Process -Id $number -ErrorAction SilentlyContinue
            if($process){
                try { $memory=[Math]::Round($process.WorkingSet64/1MB,1) }
                catch { $memory=$null }
                finally {$process.Dispose()}
            }
        }
        [pscustomobject]@{
            PID=$number; HostMiB=$memory
            State=(($group | ForEach-Object {$_.State} | Sort-Object -Unique) -join ',')
            Modules=(($modulesForGroup | Sort-Object -Unique) -join ',')
            Services=($names -join ', ')
        }
    }
    foreach($name in $owners.Keys){
        if(!$seen.ContainsKey($name)){
            [pscustomobject]@{PID=$null;HostMiB=$null;State='Not reported';Modules=($owners[$name] -join ',');Services=$name}
        }
    }
}

function Get-CxResourceUse {
    [CmdletBinding()]
    param()
    $root=[IO.Path]::GetFullPath("$PSScriptRoot\..\..")
    foreach($exe in 'cx-init','cx-desktop','cx-bench'){
        $path=Join-Path $root "$exe.exe"
        $file=Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
        $total=0L
        $count=0
        foreach($process in Get-Process -Name $exe -ErrorAction SilentlyContinue){
            try {
                if($process.Path -eq $path){
                    $total+=$process.WorkingSet64
                    $count++
                }
            }catch{continue}finally{$process.Dispose()}
        }
        [pscustomobject]@{
            Executable=$exe;Bytes=if($file){$file.Length};VisibleProcesses=$count
            WorkingSetMiB=if($count){[Math]::Round($total/1MB,2)}
        }
    }
}
Export-ModuleMember -Function Get-CxServiceHost,Get-CxResourceUse
