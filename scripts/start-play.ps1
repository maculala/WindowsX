# Interactive local NT session on a differencing disk. No networking or host drives.
[CmdletBinding()]
param([switch]$Software,[switch]$Inspect)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot\..").Path
$dir=[IO.Directory]::CreateDirectory("$root\run\play07").FullName
$qemu="$root\tools\qemu"
$base="$root\run\verify\disk-whpx.qcow2"
$iso="$root\build\out\CoreX-VM-0_7-x64.iso"
$disk="$dir\session.qcow2"
foreach($file in $base,$iso,"$qemu\qemu-system-x86_64.exe","$qemu\share\edk2-x86_64-code.fd"){
    if(!(Test-Path -LiteralPath $file -PathType Leaf)){throw "Not found: $file"}
}
if((Get-Item $dir).PSDrive.Free -lt 6GB){throw 'Insufficient space on project volume'}
if(!(Test-Path -LiteralPath $disk)){
    & "$qemu\qemu-img.exe" create -f qcow2 -F qcow2 -b $base $disk
    if($LASTEXITCODE){throw 'Could not create session disk'}
}
$accel=if($Software){'tcg,thread=multi'}else{'whpx'}
$command=@('-name','Core-X-0.7','-machine','q35','-accel',$accel,'-smp','4','-m','3072',
    '-drive',"if=pflash,format=raw,readonly=on,file=$qemu\share\edk2-x86_64-code.fd",
    '-drive',"file=$disk,if=ide,format=qcow2",'-cdrom',$iso,'-boot','c',
    '-nic','none','-display','sdl','-device','qemu-xhci','-device','usb-tablet')
if($Software){$command+=@('-cpu','max')}
if($Inspect){
    $pipe='cx07'+[guid]::NewGuid().ToString('N')
    $command+=@('-qmp',"pipe:$pipe")
    $pipe | Set-Content -LiteralPath "$dir\pipe.txt" -Encoding ascii
}
$log=Join-Path $dir ("qemu-"+[guid]::NewGuid().ToString('N')+'.log')
$proc=Start-Process -FilePath "$qemu\qemu-system-x86_64.exe" -WorkingDirectory $dir -ArgumentList ($command | ForEach-Object {'"'+$_+'"'}) -PassThru -RedirectStandardError $log -WindowStyle Normal
if($proc.WaitForExit(2600)){Get-Content $log -Tail 10;throw 'QEMU did not start'}
$proc.Id | Set-Content "$dir\qemu.pid"
"Interactive QEMU process $($proc.Id), error log $log"
