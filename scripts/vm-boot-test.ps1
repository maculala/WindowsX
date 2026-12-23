# Boots a Core X ISO in portable QEMU (UEFI, TCG software emulation) and leaves it running.
# Capture screenshots with:  .\scripts\vm-screenshot.ps1 -Name shotN
# Stop the VM with:          Stop-Process -Id (Get-Content .\build\verify\qemu.pid)
#
# WHPX is not used by default: on the current host it dies with "Unexpected VP exit code 4".
# TCG is slower (Setup screen ~90-120 s) but stable.
# User-mode networking (e1000e) publishes the host at 10.0.2.2, so the in-guest collector
# can reach the report server on http://10.0.2.2:18080.

param(
    [string]$Iso = '',
    [int]$MemoryMB = 4096,
    [int]$Cpus = 4,
    [string]$DiskPath = '',
    [string]$VerifyDir = '',
    [switch]$SendKey
)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$qemu = Join-Path $repo 'tools\qemu'
$verify = Join-Path $repo 'build\verify'
if ($VerifyDir) { $verify = $VerifyDir }
New-Item -ItemType Directory -Force -Path $verify | Out-Null
if (-not $Iso) {
    $Iso = (Get-ChildItem (Join-Path $repo 'build\out') -Filter '*.iso' | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
}

if (-not (Test-Path $qemu\qemu-system-x86_64.exe)) { throw 'QEMU not installed in tools\qemu' }
if (-not (Test-Path -LiteralPath $Iso)) { throw "ISO not found: $Iso" }

# Stop a previous test VM if its pid file is still around.
$pidFile = Join-Path $verify 'qemu.pid'
if (Test-Path $pidFile) {
    $old = Get-Content $pidFile -ErrorAction SilentlyContinue
    if ($old) { Stop-Process -Id $old -Force -ErrorAction SilentlyContinue; Start-Sleep -Seconds 1 }
}

$args = @(
    '-accel', 'tcg,thread=multi', '-cpu', 'max', '-machine', 'q35',
    '-m', "$MemoryMB", '-smp', "$Cpus",
    '-drive', "if=pflash,format=raw,readonly=on,file=$(Join-Path $qemu 'share\edk2-x86_64-code.fd')",
    '-cdrom', $Iso, '-boot', 'd',
    '-display', 'none',
    '-monitor', 'tcp:127.0.0.1:4444,server,nowait',
    '-netdev', 'user,id=net0',
    '-device', 'e1000e,netdev=net0',
    '-name', 'CoreX-Verify'
)
if ($DiskPath) {
    $args += @('-drive', "file=$DiskPath,format=qcow2,if=ide")
}

$process = Start-Process -FilePath (Join-Path $qemu 'qemu-system-x86_64.exe') -ArgumentList $args -PassThru `
    -RedirectStandardError (Join-Path $verify 'qemu.err') -RedirectStandardOutput (Join-Path $verify 'qemu.out')
$process.Id | Set-Content $pidFile
Write-Host "QEMU started: pid=$($process.Id) iso=$Iso"

if ($SendKey) {
    Start-Sleep -Seconds 6
    $client = New-Object Net.Sockets.TcpClient('127.0.0.1', 4444)
    $stream = $client.GetStream(); $stream.ReadTimeout = 300
    Start-Sleep -Milliseconds 300
    $buf = New-Object byte[] 8192
    try { [void]$stream.Read($buf, 0, 8192) } catch {}
    for ($i = 0; $i -lt 20; $i++) {
        $bytes = [Text.Encoding]::ASCII.GetBytes("sendkey spc`n")
        $stream.Write($bytes, 0, $bytes.Length)
        Start-Sleep -Milliseconds 500
        try { [void]$stream.Read($buf, 0, 8192) } catch {}
    }
    $client.Close()
    Write-Host 'Boot keypresses sent.'
}
