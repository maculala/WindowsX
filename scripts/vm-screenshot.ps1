param([Parameter(Mandatory)][string]$Name, [string]$Dir = '', [int]$MonitorPort = 4444)
# Captures the QEMU monitor screendump (port 4444) and converts PPM to PNG.
$dir = $Dir
if (-not $dir) { $dir = (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..')).Path 'build\verify') }
if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
$ppm = Join-Path $dir "$Name.ppm"
$png = Join-Path $dir "$Name.png"
if (Test-Path $ppm) { Remove-Item $ppm -Force }
$c = New-Object Net.Sockets.TcpClient('127.0.0.1', $MonitorPort)
$s = $c.GetStream(); $s.ReadTimeout = 1500
Start-Sleep -Milliseconds 250
$buf = New-Object byte[] 16384
try { [void]$s.Read($buf, 0, 16384) } catch {}
# Drain until prompt so the next response belongs to our command.
$qemuDir = $dir -replace '\\', '/'
$cmd = "screendump $qemuDir/$Name.ppm"
$b = [Text.Encoding]::ASCII.GetBytes("$cmd`n"); $s.Write($b, 0, $b.Length)
Start-Sleep -Milliseconds 800
try { [void]$s.Read($buf, 0, 16384) } catch {}
$c.Close()
if (-not (Test-Path $ppm)) { throw "screendump failed: $ppm not created" }

# P6 header is ASCII tokens followed by exactly one whitespace byte and RGB rows.
# Parse raw bytes: BinaryReader.ReadChar would consume UTF-8 characters and lose
# the exact data offset (that used to shift every pixel by one byte).
$raw = [IO.File]::ReadAllBytes($ppm)
$tokens = New-Object System.Collections.Generic.List[string]
$pos = 0
$isSpace = { param($byte) $byte -eq 32 -or $byte -eq 9 -or $byte -eq 10 -or $byte -eq 13 }
while ($tokens.Count -lt 4) {
    while ($pos -lt $raw.Length -and (& $isSpace $raw[$pos])) { $pos++ }
    $start = $pos
    while ($pos -lt $raw.Length -and -not (& $isSpace $raw[$pos])) { $pos++ }
    $tokens.Add([Text.Encoding]::ASCII.GetString($raw, $start, $pos - $start))
}
if ($tokens[0] -ne 'P6') { Remove-Item $ppm -Force; throw "unexpected PPM magic: $($tokens[0])" }
$pos++
$w = [int]$tokens[1]; $h = [int]$tokens[2]
if ($raw.Length -lt $pos + $w * $h * 3) { Remove-Item $ppm -Force; throw 'truncated PPM' }

Add-Type -AssemblyName System.Drawing
$bmp = New-Object Drawing.Bitmap($w, $h, [Drawing.Imaging.PixelFormat]::Format24bppRgb)
$rect = New-Object Drawing.Rectangle(0, 0, $w, $h)
$bd = $bmp.LockBits($rect, [Drawing.Imaging.ImageLockMode]::WriteOnly, [Drawing.Imaging.PixelFormat]::Format24bppRgb)
$row = New-Object byte[] $bd.Stride
for ($y = 0; $y -lt $h; $y++) {
    $src = $pos + $y * $w * 3
    for ($x = 0; $x -lt $w * 3; $x += 3) {
        $row[$x] = $raw[$src + $x + 2]; $row[$x + 1] = $raw[$src + $x + 1]; $row[$x + 2] = $raw[$src + $x]
    }
    [Runtime.InteropServices.Marshal]::Copy($row, 0, [IntPtr]::Add($bd.Scan0, $y * $bd.Stride), $bd.Stride)
}
$bmp.UnlockBits($bd); $bmp.Save($png, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
Remove-Item $ppm -Force
"saved $png ($w x $h, $((Get-Item $png).Length) bytes)"
