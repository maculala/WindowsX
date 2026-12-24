# Core X: provision Microsoft Store, Xbox Identity/TCUI, Desktop App Installer and
# the basic inbox apps missing from the LTSC base (x64 packages staged in CoreX\shell\store).
$ErrorActionPreference = 'Continue'
$log = Join-Path $env:SystemRoot 'CoreX\store.log'
function Log([string]$m) { try { Add-Content -Path $log -Value ("{0} {1}" -f (Get-Date).ToString('s'), $m) } catch { } }
$d = Join-Path $env:SystemRoot 'CoreX\shell\store'
Log 'store start'
$deps = @(
    'Microsoft.VCLibs.x64.14.00.appx',
    'Microsoft.VCLibs.x64.14.00.UWPDesktop.appx',
    'Microsoft.NET.Native.Framework.x64.2.2.appx',
    'Microsoft.NET.Native.Runtime.x64.2.2.appx',
    'Microsoft.UI.Xaml.x64.2.8.appx'
)
$depPaths = @()
foreach ($f in $deps) {
    $p = Join-Path $d $f
    if (Test-Path $p) {
        $depPaths += $p
        try { Add-AppxPackage -Path $p -ErrorAction Stop; Log "dep ok $f" } catch { Log "dep fail $f : $($_.Exception.Message)" }
    }
}
$keepStore = ($env:keep_store -ne '0')
$keepXbox  = ($env:keep_xbox -ne '0')
$keepApps  = ($env:keep_apps -ne '0')
$pkgs = @()
if ($keepStore) {
    $pkgs += ,@('Microsoft.WindowsStore_8wekyb3d8bbwe.msixbundle', 'Microsoft.WindowsStore_8wekyb3d8bbwe.xml')
    $pkgs += ,@('Microsoft.StorePurchaseApp_8wekyb3d8bbwe.appxbundle', 'Microsoft.StorePurchaseApp_8wekyb3d8bbwe.xml')
    $pkgs += ,@('Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle', 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.xml')
}
if ($keepXbox) {
    $pkgs += ,@('Microsoft.XboxIdentityProvider_8wekyb3d8bbwe.appxbundle', 'Microsoft.XboxIdentityProvider_8wekyb3d8bbwe.xml')
    $pkgs += ,@('Microsoft.Xbox.TCUI_8wekyb3d8bbwe.appxbundle', 'Microsoft.Xbox.TCUI_8wekyb3d8bbwe.xml')
    $pkgs += ,@('Microsoft.GamingServices_8wekyb3d8bbwe.msixbundle', '')
}
if ($keepApps) {
    $pkgs += ,@('Microsoft.Windows.Photos_8wekyb3d8bbwe.msixbundle', 'Microsoft.Windows.Photos_8wekyb3d8bbwe.xml')
    $pkgs += ,@('Microsoft.WindowsCalculator_8wekyb3d8bbwe.msixbundle', 'Microsoft.WindowsCalculator_8wekyb3d8bbwe.xml')
    $pkgs += ,@('Microsoft.WindowsNotepad_8wekyb3d8bbwe.msixbundle', 'Microsoft.WindowsNotepad_8wekyb3d8bbwe.xml')
    $pkgs += ,@('Microsoft.Paint_8wekyb3d8bbwe.msixbundle', 'Microsoft.Paint_8wekyb3d8bbwe.xml')
    $pkgs += ,@('Microsoft.WindowsTerminal_8wekyb3d8bbwe.msixbundle', 'Microsoft.WindowsTerminal_8wekyb3d8bbwe.xml')
}
foreach ($k in $pkgs) {
    $p = Join-Path $d $k[0]; $x = if ($k[1]) { Join-Path $d $k[1] } else { $null }
    if (-not (Test-Path $p)) { Log "missing $($k[0])"; continue }
    if ($x -and (Test-Path $x)) {
        try { Add-AppxProvisionedPackage -Online -PackagePath $p -DependencyPackagePath $depPaths -LicensePath $x -ErrorAction Stop | Out-Null; Log "prov ok $($k[0])" } catch { Log "prov fail $($k[0]) : $($_.Exception.Message)" }
    } else {
        try { Add-AppxProvisionedPackage -Online -PackagePath $p -DependencyPackagePath $depPaths -SkipLicense -ErrorAction Stop | Out-Null; Log "prov ok $($k[0])" } catch { Log "prov fail $($k[0]) : $($_.Exception.Message)" }
    }
    for ($try = 1; $try -le 3; $try++) {
        try { Add-AppxPackage -Path $p -ErrorAction Stop; Log "user ok $($k[0])"; break }
        catch { Log "user fail $($k[0]) try $try : $($_.Exception.Message)"; Start-Sleep -Seconds 5 }
    }
}
Log 'store end'
try { Set-Content -Path (Join-Path $env:SystemRoot 'CoreX\store.done') -Value 'ok' -Encoding ASCII } catch { }
