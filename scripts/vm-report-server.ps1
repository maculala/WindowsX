# Tiny HTTP listener for the verification VM (no admin, TcpListener on loopback).
#   GET  /collect.ps1        -> serves verification\collect.ps1
#   POST /report?phase=NAME  -> saves JSON body to reports\NAME.json
#   GET  /ping               -> "pong"
# Guest reaches the host at 10.0.2.2:$Port through QEMU user-mode networking.

param(
    [int]$Port = 18080,
    [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path,
    [string]$ReportDir = ''
)

$ErrorActionPreference = 'Stop'
$collectFile = Join-Path $RepoRoot 'verification\collect.ps1'
$reportDir = $ReportDir
if (-not $reportDir) { $reportDir = Join-Path $RepoRoot 'build\verify\reports' }
New-Item -ItemType Directory -Force -Path $reportDir | Out-Null

$listener = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, $Port)
$listener.Start()
Write-Host "report server listening on 127.0.0.1:$Port"

while ($true) {
    $client = $listener.AcceptTcpClient()
    try {
        $client.ReceiveTimeout = 5000
        $stream = $client.GetStream()
        $reader = New-Object IO.StreamReader($stream, [Text.Encoding]::ASCII, $false, 8192, $true)

        $requestLine = $reader.ReadLine()
        if (-not $requestLine) { $client.Close(); continue }
        $parts = $requestLine.Split(' ')
        $method = $parts[0]; $target = $parts[1]

        $contentLength = 0
        while ($true) {
            $line = $reader.ReadLine()
            if (-not $line) { break }
            if ($line -match '^Content-Length:\s*(\d+)') { $contentLength = [int]$Matches[1] }
        }

        $bodyBytes = New-Object byte[] $contentLength
        $read = 0
        while ($read -lt $contentLength) {
            $n = $stream.Read($bodyBytes, $read, $contentLength - $read)
            if ($n -le 0) { break }
            $read += $n
        }

        $status = '200 OK'
        $contentType = 'text/plain'
        $response = [byte[]]@()

        if ($method -eq 'GET' -and $target -like '/collect.ps1*') {
            if (Test-Path -LiteralPath $collectFile) {
                $response = [IO.File]::ReadAllBytes($collectFile)
                $contentType = 'text/plain; charset=utf-8'
            } else { $status = '404 Not Found' }
        }
        elseif ($method -eq 'GET' -and $target -like '/ping*') {
            $response = [Text.Encoding]::ASCII.GetBytes('pong')
        }
        elseif ($method -eq 'POST' -and $target -like '/report*') {
            $phase = 'unknown'
            if ($target -match 'phase=([A-Za-z0-9_\-]+)') { $phase = $Matches[1] }
            $outFile = Join-Path $reportDir "$phase.json"
            [IO.File]::WriteAllBytes($outFile, $bodyBytes)
            Write-Host ("[{0:HH:mm:ss}] report '{1}' saved: {2} bytes -> {3}" -f (Get-Date), $phase, $bodyBytes.Length, $outFile)
            $response = [Text.Encoding]::ASCII.GetBytes('ok')
        }
        else {
            $status = '404 Not Found'
        }

        $header = "HTTP/1.1 $status`r`nContent-Type: $contentType`r`nContent-Length: $($response.Length)`r`nConnection: close`r`n`r`n"
        $headerBytes = [Text.Encoding]::ASCII.GetBytes($header)
        $stream.Write($headerBytes, 0, $headerBytes.Length)
        if ($response.Length -gt 0) { $stream.Write($response, 0, $response.Length) }
        $stream.Flush()
    }
    catch {
        Write-Warning "request error: $($_.Exception.Message)"
    }
    finally {
        $client.Close()
    }
}
