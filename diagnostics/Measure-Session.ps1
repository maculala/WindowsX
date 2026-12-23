# Explicitly invoked comparison tool. No autostart, scheduled task or background service.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Windows','CoreX')][string]$Variant,
    [ValidateRange(1,3600)][int]$Seconds=600,
    [string]$Destination=(Join-Path $env:LOCALAPPDATA 'CoreX\Reports')
)
$ErrorActionPreference='Stop'
$session=[Diagnostics.Process]::GetCurrentProcess().SessionId
$names=if($Variant -eq 'Windows'){@('explorer')}else{@('cx-init','cx-desktop')}
function Read-ShellSample {
    $rows=@(foreach($name in $names){
        foreach($p in Get-Process -Name $name -ErrorAction SilentlyContinue){
            try {
                if($p.SessionId -ne $session){continue}
                [pscustomobject]@{
                    Name=$p.ProcessName;Pid=$p.Id;Start=$p.StartTime.ToUniversalTime().Ticks
                    WorkingSetBytes=$p.WorkingSet64;PrivateBytes=$p.PrivateMemorySize64
                    CpuTicks=$p.TotalProcessorTime.Ticks;Threads=$p.Threads.Count
                    Handles=$p.HandleCount
                }
            } finally {$p.Dispose()}
        }
    })
    foreach($name in $names){
        if(!($rows | Where-Object Name -eq $name)){throw "Missing $name in this session"}
    }
    [pscustomobject]@{Utc=[datetime]::UtcNow.ToString('o');Rows=$rows}
}
[void][IO.Directory]::CreateDirectory($Destination)
$path=Join-Path $Destination ("session-$Variant-"+[guid]::NewGuid().ToString('N')+'.json')
$before=Read-ShellSample
$timer=[Diagnostics.Stopwatch]::StartNew()
Start-Sleep -Seconds $Seconds
$after=Read-ShellSample
$timer.Stop()
$elapsed=$timer.Elapsed.TotalSeconds
if($before.Rows.Count -ne $after.Rows.Count){throw 'Shell process set changed during capture'}
$usage=@(foreach($p in $after.Rows){
    $start=@($before.Rows | Where-Object {$_.Pid -eq $p.Pid -and $_.Start -eq $p.Start})
    if($start.Count -ne 1){throw 'Shell was restarted during capture'}
    $cpuSeconds=($p.CpuTicks-$start[0].CpuTicks)/10000000.0
    [pscustomobject]@{Name=$p.Name;Pid=$p.Pid;CpuSeconds=$cpuSeconds
        CpuPercentOfOneCore=100.0*$cpuSeconds/$elapsed
        WorkingSetDeltaBytes=$p.WorkingSetBytes-$start[0].WorkingSetBytes
        PrivateDeltaBytes=$p.PrivateBytes-$start[0].PrivateBytes}
})
$report=[ordered]@{
    Schema='core-x/session.v1';Variant=$Variant;Seconds=$elapsed
    LogicalProcessors=[Environment]::ProcessorCount
    Before=$before;After=$after;Usage=$usage
}
$bytes=[Text.Encoding]::UTF8.GetBytes(($report | ConvertTo-Json -Depth 6))
$file=[IO.File]::Open($path,'CreateNew','Write','None')
try{$file.Write($bytes,0,$bytes.Length)}finally{$file.Dispose()}
$path
