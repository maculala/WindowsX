# Applies the Core X wallpaper to the current interactive session immediately.
$path = Join-Path $env:SystemRoot 'CoreX\summit.jpg'
if (Test-Path -LiteralPath $path) {
    Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class CoreXWallpaper {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern bool SystemParametersInfo(uint action, uint param, string value, uint flags);
}
"@
    [CoreXWallpaper]::SystemParametersInfo(20, 0, $path, 3) | Out-Null
}
