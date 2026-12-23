# Launch the Core X verification VM in a visible QEMU GTK window (TCG; WHPX is unstable here).
param(
    [string]$Disk = (Join-Path $PSScriptRoot '..\run\CoreX-11-0_55-c\disk.qcow2'),
    [string]$Qemu = 'D:\windowsx\tools\qemu\qemu-system-x86_64.exe',
    [string]$Firmware,
    [int]$MonitorPort = 4449,
    [int]$QmpPort = 4450,
    [int]$MemoryMB = 6144,
    [int]$Cpus = 4,
    [string]$Name = 'CoreX-C55',
    [string]$Iso = ''
)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $Qemu)) { throw "QEMU not found: $Qemu (install QEMU 11.2 x86_64 or pass -Qemu)" }
if (-not (Test-Path -LiteralPath $Disk)) { throw "Disk not found: $Disk (unpack the archive or pass -Disk)" }
$qdir = Split-Path -Parent $Qemu
if (-not $Firmware) { $Firmware = Join-Path $qdir 'share\edk2-x86_64-code.fd' }
if (-not (Test-Path -LiteralPath $Firmware)) { throw "EDK2 firmware not found: $Firmware (pass -Firmware)" }
$qemuArgs = @(
    '-name', $Name,
    '-machine', 'q35',
    '-accel', 'tcg,thread=multi',
    '-cpu', 'max',
    '-smp', "$Cpus",
    '-m', "$MemoryMB",
    '-drive', "if=pflash,format=raw,readonly=on,file=$Firmware",
    '-drive', "file=$Disk,if=ide,format=qcow2",
    '-device', 'qemu-xhci,id=xhci',
    '-device', 'usb-tablet,bus=xhci.0',
    '-netdev', 'user,id=net0',
    '-device', 'e1000e,netdev=net0',
    '-display', 'gtk',
    '-monitor', "tcp:127.0.0.1:$MonitorPort,server,nowait",
    '-qmp', "tcp:127.0.0.1:$QmpPort,server,nowait"
)
if ($Iso) {
    if (-not (Test-Path -LiteralPath $Iso)) { throw "ISO not found: $Iso" }
    $qemuArgs += @('-drive', "file=$Iso,media=cdrom,format=raw,readonly=on", '-boot', 'd')
} else {
    $qemuArgs += @('-boot', 'c')
}
Write-Host "Launching $Name (TCG) - monitor $MonitorPort, QMP $QmpPort"
& $Qemu @qemuArgs
