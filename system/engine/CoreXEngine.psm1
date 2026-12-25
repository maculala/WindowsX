# Core X Engine module. ASCII-only, Windows PowerShell 5.1 compatible.
# Single owner of component state: baseline-online (with offline originals imported),
# atomic state.json/history.json, apply/restore/undo/verify, vault verification, WinRust integration.

$script:Cx = $null

function Get-CxProp {
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $Default
    }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p) { return $Default }
    return $p.Value
}

function ConvertTo-CxPlain {
    param($Object)
    if ($null -eq $Object) { return $null }
    if ($Object -is [System.Management.Automation.PSCustomObject]) {
        $h = @{}
        foreach ($p in $Object.PSObject.Properties) { $h[$p.Name] = ConvertTo-CxPlain $p.Value }
        return ,$h
    }
    if ($Object -is [System.Collections.IEnumerable] -and $Object -isnot [string] -and $Object -isnot [byte[]]) {
        $list = New-Object System.Collections.ArrayList
        foreach ($item in $Object) { [void]$list.Add((ConvertTo-CxPlain $item)) }
        return ,$list
    }
    return $Object
}

function Write-CxTextAtomic {
    param([string]$Path, [string]$Text)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    $tmp = "$Path.tmp"
    $enc = New-Object System.Text.UTF8Encoding($false)
    $bytes = $enc.GetBytes($Text)
    $fs = [System.IO.File]::Open($tmp, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $fs.Write($bytes, 0, $bytes.Length)
        $fs.Flush($true)
    } finally {
        $fs.Close()
    }
    if (Test-Path -LiteralPath $Path) {
        try {
            [System.IO.File]::Replace($tmp, $Path, $null, $true)
        } catch {
            Remove-Item -LiteralPath $Path -Force
            [System.IO.File]::Move($tmp, $Path)
        }
    } else {
        [System.IO.File]::Move($tmp, $Path)
    }
}

function Write-CxJsonAtomic {
    param([string]$Path, $Object)
    $json = $Object | ConvertTo-Json -Depth 20
    Write-CxTextAtomic -Path $Path -Text $json
}

function Write-CxLog {
    param([string]$Message)
    if ($null -eq $script:Cx) { return }
    $line = "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    try { [System.IO.File]::AppendAllText($script:Cx.LogPath, $line + "`r`n", (New-Object System.Text.UTF8Encoding($false))) } catch { }
}

function Initialize-CxEngine {
    param(
        [string]$StateDir = 'C:\Windows\CoreX',
        [string]$CoreXRoot = 'C:\Windows\CoreX',
        [string]$CatalogPath = '',
        [string]$VaultPath = '',
        [string]$ManifestPath = '',
        [string]$OfflineBaselinePath = '',
        [string]$FakeSystemPath = '',
        [string[]]$Phases = @('offline', 'postsetup', 'runtime'),
        [switch]$UseTi
    )
    if (-not $CatalogPath) { $CatalogPath = Join-Path $CoreXRoot 'catalog\components.json' }
    if (-not $VaultPath) { $VaultPath = Join-Path $CoreXRoot 'vault.wim' }
    if (-not $ManifestPath) { $ManifestPath = Join-Path $CoreXRoot 'catalog\vault.manifest.json' }
    if (-not $OfflineBaselinePath) { $OfflineBaselinePath = Join-Path $CoreXRoot 'baseline-offline.json' }
    $phaseList = New-Object System.Collections.ArrayList
    foreach ($p in $Phases) {
        foreach ($part in ($p -split ',')) {
            $t = $part.Trim().ToLowerInvariant()
            if ($t -eq 'all') { foreach ($x in 'offline', 'postsetup', 'runtime') { if ($phaseList -notcontains $x) { [void]$phaseList.Add($x) } } }
            elseif ($t -and $phaseList -notcontains $t) { [void]$phaseList.Add($t) }
        }
    }
    $script:Cx = @{
        StateDir = $StateDir
        CoreXRoot = $CoreXRoot
        CatalogPath = $CatalogPath
        VaultPath = $VaultPath
        ManifestPath = $ManifestPath
        OfflineBaselinePath = $OfflineBaselinePath
        FakeSystemPath = $FakeSystemPath
        Fake = $null
        Mode = if ($FakeSystemPath) { 'Fake' } else { 'Live' }
        Phases = @($phaseList)
        UseTi = [bool]$UseTi
        LogPath = Join-Path $StateDir 'engine.log'
        StatePath = Join-Path $StateDir 'state.json'
        HistoryPath = Join-Path $StateDir 'history.json'
        BaselinePath = Join-Path $StateDir 'baseline-online.json'
        BaselineDir = Join-Path $StateDir 'baseline'
        Changes = New-Object System.Collections.ArrayList
        Warnings = New-Object System.Collections.ArrayList
        TxId = $null
        TxDir = $null
        VaultManifest = $null
        FeatureCache = @{}
        FakeDirty = $false
    }
    if (-not (Test-Path -LiteralPath $StateDir)) { [void](New-Item -ItemType Directory -Path $StateDir -Force) }
    if ($FakeSystemPath) {
        if (-not (Test-Path -LiteralPath $FakeSystemPath)) { throw "fake system file not found: $FakeSystemPath" }
        $raw = Get-Content -LiteralPath $FakeSystemPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $fake = ConvertTo-CxPlain $raw
        if ($null -eq $fake) { $fake = @{} }
        foreach ($section in 'registry', 'tasks', 'files', 'features', 'appx', 'firewalls', 'winrust') {
            if ($null -eq $fake[$section]) { $fake[$section] = @{} }
        }
        if ($null -eq $fake['hosts']) { $fake['hosts'] = '' }
        $script:Cx.Fake = $fake
    }
    Write-CxLog ("engine initialized mode={0} phases={1} stateDir={2}" -f $script:Cx.Mode, ($script:Cx.Phases -join ','), $StateDir)
}

function Save-CxFake {
    if ($script:Cx.Mode -ne 'Fake' -or -not $script:Cx.FakeDirty) { return }
    Write-CxJsonAtomic -Path $script:Cx.FakeSystemPath -Object $script:Cx.Fake
    $script:Cx.FakeDirty = $false
}

function Add-CxWarning {
    param([string]$Message)
    if ($script:Cx.Warnings -notcontains $Message) { [void]$script:Cx.Warnings.Add($Message) }
    Write-CxLog ("WARN: " + $Message)
}

function Invoke-CxNative {
    param([string]$File, [string[]]$Arguments)
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $File @Arguments 2>&1
        $code = $LASTEXITCODE
        return @{ Code = $code; Output = (($out | Out-String).Trim()) }
    } catch {
        return @{ Code = 1; Output = $_.Exception.Message }
    } finally {
        $ErrorActionPreference = $old
    }
}

function Get-CxCatalog {
    param([string]$SelectionPath = '')
    if (-not (Test-Path -LiteralPath $script:Cx.CatalogPath)) { throw "catalog not found: $($script:Cx.CatalogPath)" }
    $raw = Get-Content -LiteralPath $script:Cx.CatalogPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $cat = @{
        Raw = $raw
        Modules = @($raw.modules)
        Profiles = @($raw.profiles)
        ShellModes = $raw.shellModes
        CatalogVersion = [string]$raw.catalogVersion
        CatalogSha256 = (Get-FileHash -LiteralPath $script:Cx.CatalogPath -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    return $cat
}

function Get-CxModule {
    param($Catalog, [string]$Id)
    foreach ($m in $Catalog.Modules) { if ($m.id -eq $Id) { return $m } }
    return $null
}

function Resolve-CxSelection {
    param($Catalog, [string]$SelectionPath, [string]$Profile = '')
    if ($Profile) {
        $sel = $null
        foreach ($p in $Catalog.Profiles) {
            if ($p.id -eq $Profile) {
                $enabled = New-Object System.Collections.ArrayList
                foreach ($m in $Catalog.Modules) {
                    if ($m.default -and ($null -eq $m.group -or $m.group -ne $Catalog.ShellModes.group)) { [void]$enabled.Add($m.id) }
                }
                foreach ($k in @($p.keep)) { if ($enabled -notcontains $k) { [void]$enabled.Add($k) } }
                $shellModule = $null
                foreach ($o in $Catalog.ShellModes.options) { if ($o.id -eq $p.shellMode) { $shellModule = $o.module } }
                if (-not $shellModule) { throw "unknown shell mode in profile $Profile" }
                if ($enabled -notcontains $shellModule) { [void]$enabled.Add($shellModule) }
                $sel = @{ schema = 'corex/selection.v1'; profile = $p.id; shellMode = $p.shellMode; enabled = @($enabled) }
                break
            }
        }
        if ($null -eq $sel) { throw "unknown profile: $Profile" }
    } else {
        if (-not (Test-Path -LiteralPath $SelectionPath)) { throw "selection not found: $SelectionPath" }
        $raw = Get-Content -LiteralPath $SelectionPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $sel = @{
            schema = [string]$raw.schema
            profile = Get-CxProp $raw 'profile'
            shellMode = [string]$raw.shellMode
            enabled = @($raw.enabled)
            path = $SelectionPath
            sha256 = (Get-FileHash -LiteralPath $SelectionPath -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    }
    # closure over requires to be tolerant of hand-edited selections
    $enabledSet = @{}
    foreach ($id in $sel.enabled) { $enabledSet[$id] = $true }
    $changed = $true
    while ($changed) {
        $changed = $false
        foreach ($id in @($enabledSet.Keys)) {
            $m = Get-CxModule $Catalog $id
            if ($null -eq $m) { continue }
            foreach ($r in @($m.requires)) {
                if (-not $enabledSet.ContainsKey($r)) { $enabledSet[$r] = $true; $changed = $true }
            }
        }
    }
    $ordered = New-Object System.Collections.ArrayList
    foreach ($m in $Catalog.Modules) { if ($enabledSet.ContainsKey($m.id)) { [void]$ordered.Add($m.id) } }
    $sel.enabled = @($ordered)
    $shellGroup = $Catalog.ShellModes.group
    $shells = @()
    foreach ($id in $sel.enabled) { $m = Get-CxModule $Catalog $id; if ($m -and $m.group -eq $shellGroup) { $shells += $id } }
    if ($shells.Count -ne 1) { throw "selection must enable exactly one shell module, got $($shells.Count)" }
    $opt = $null
    foreach ($o in $Catalog.ShellModes.options) { if ($o.id -eq $sel.shellMode) { $opt = $o } }
    if ($null -eq $opt) { throw "selection shellMode is unknown: $($sel.shellMode)" }
    if ($shells[0] -ne $opt.module) { throw "selection shellMode $($sel.shellMode) expects $($opt.module), got $($shells[0])" }
    foreach ($id in $sel.enabled) {
        $m = Get-CxModule $Catalog $id
        if ($null -eq $m) { throw "selection contains unknown module: $id" }
        foreach ($r in @($m.requires)) { if ($sel.enabled -notcontains $r) { throw "module $id requires $r" } }
        foreach ($c in @($m.conflicts)) { if ($sel.enabled -contains $c) { throw "conflicting modules enabled: $id and $c" } }
    }
    return $sel
}

# ---------------- value helpers ----------------

function Get-CxValueCanon {
    param($Existed, [string]$Type, $Value)
    if (-not $Existed) { return 'absent' }
    if ($Type -eq 'multi_sz') {
        $parts = @()
        foreach ($v in @($Value)) { $parts += [string]$v }
        return 'multi_sz:' + ($parts -join '|')
    }
    return ("{0}:{1}" -f $Type, [string]$Value)
}

function ConvertTo-CxRegObject {
    param($Entry)
    if ($null -eq $Entry -or -not $Entry.existed) { return $null }
    return @{ type = $Entry.type; value = $Entry.value }
}

# ---------------- fake/live registry ----------------

function Get-CxDefenderTargetHint {
    param([string]$Hive, [string]$Key, [string]$Name)
    if ($Hive -eq 'SYSTEM' -and $Key -match '\\Services\\(WinDefend|WdNisSvc|WdNisDrv|WdFilter|Sense|MDCoreSvc|SecurityHealthService)$' -and $Name -eq 'Start') { return 'defender' }
    if ($Hive -eq 'SOFTWARE' -and $Key -match 'Policies\\Microsoft\\Windows( Defender|\\Windows Defender)') { return 'defender' }
    return ''
}

function Get-CxActiveControlSet {
    $cur = Get-CxRegEntryRaw -Hive 'SYSTEM' -Key 'Select' -Name 'Current'
    if ($cur.existed -and $cur.type -eq 'dword') { return ('ControlSet{0:D3}' -f [int]$cur.value) }
    throw 'SYSTEM\Select\Current not found: cannot determine active ControlSet'
}

function Resolve-CxKey {
    param([string]$Key, [string]$ControlSet = '')
    if ($Key -notmatch '\{ControlSet\}') { return $Key }
    if (-not $ControlSet) { $ControlSet = Get-CxActiveControlSet }
    return $Key.Replace('{ControlSet}', $ControlSet)
}

function Get-CxHiveRoot {
    param([string]$Hive)
    switch ($Hive) {
        'SYSTEM' { return 'HKLM:\SYSTEM' }
        'SOFTWARE' { return 'HKLM:\SOFTWARE' }
        'HKCU' { return 'HKCU:' }
    }
    throw "unknown hive: $Hive"
}

function Get-CxRegEntryRaw {
    param([string]$Hive, [string]$Key, [string]$Name)
    if ($script:Cx.Mode -eq 'Fake') {
        $full = "$Hive\$Key"
        $obj = $script:Cx.Fake.registry[$full]
        if ($null -eq $obj) { return @{ existed = $false; type = ''; value = $null } }
        $v = $obj[$Name]
        if ($null -eq $v) { return @{ existed = $false; type = ''; value = $null } }
        return @{ existed = $true; type = [string]$v.type; value = $v.value }
    }
    $path = (Get-CxHiveRoot $Hive) + '\' + $Key.TrimStart('\')
    $rk = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    if ($null -eq $rk) { return @{ existed = $false; type = ''; value = $null } }
    try {
        $kind = $rk.GetValueKind($Name)
        $val = $rk.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    } catch {
        return @{ existed = $false; type = ''; value = $null }
    } finally {
        $rk.Close()
    }
    $t = switch ([string]$kind) {
        'DWord' { 'dword' }
        'String' { 'sz' }
        'ExpandString' { 'sz' }
        'MultiString' { 'multi_sz' }
        default { throw "unsupported registry type $kind at $Hive\$Key\$Name" }
    }
    if ($t -eq 'dword') { $val = [int]$val }
    if ($t -eq 'multi_sz') { $val = @($val | ForEach-Object { [string]$_ }) }
    return @{ existed = $true; type = $t; value = $val }
}

function Get-CxRegEntry {
    param([string]$Hive, [string]$Key, [string]$Name)
    $resolved = Resolve-CxKey -Key $Key
    return Get-CxRegEntryRaw -Hive $Hive -Key $resolved -Name $Name
}

function Set-CxRegEntryRaw {
    param([string]$Hive, [string]$Key, [string]$Name, [string]$Type, $Value)
    if ($script:Cx.Mode -eq 'Fake') {
        $full = "$Hive\$Key"
        if ($null -eq $script:Cx.Fake.registry[$full]) { $script:Cx.Fake.registry[$full] = @{} }
        $v = $Value
        if ($Type -eq 'dword') { $v = [int]$Value }
        elseif ($Type -eq 'multi_sz') { $v = @($Value | ForEach-Object { [string]$_ }) }
        else { $v = [string]$Value }
        $script:Cx.Fake.registry[$full][$Name] = @{ type = $Type; value = $v }
        $script:Cx.FakeDirty = $true
        return
    }
    $sub = $Key.TrimStart('\')
    switch ($Hive) {
        'SYSTEM' { $rk = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SYSTEM\' + $sub) }
        'SOFTWARE' { $rk = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\' + $sub) }
        'HKCU' { $rk = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub) }
        default { throw "unknown hive: $Hive" }
    }
    if ($null -eq $rk) { throw "cannot open registry key for write: $Hive\$sub" }
    try {
        $kind = switch ($Type) {
            'dword' { [Microsoft.Win32.RegistryValueKind]::DWord }
            'sz' { [Microsoft.Win32.RegistryValueKind]::String }
            'multi_sz' { [Microsoft.Win32.RegistryValueKind]::MultiString }
            default { throw "unsupported registry type $Type" }
        }
        $v = $Value
        if ($Type -eq 'dword') { $v = [int]$Value }
        elseif ($Type -eq 'multi_sz') { $v = [string[]]@($Value | ForEach-Object { [string]$_ }) }
        else { $v = [string]$Value }
        $rk.SetValue($Name, $v, $kind)
    } finally {
        $rk.Close()
    }
}

function Remove-CxRegEntryRaw {
    param([string]$Hive, [string]$Key, [string]$Name)
    if ($script:Cx.Mode -eq 'Fake') {
        $full = "$Hive\$Key"
        if ($null -ne $script:Cx.Fake.registry[$full] -and $script:Cx.Fake.registry[$full].ContainsKey($Name)) {
            $script:Cx.Fake.registry[$full].Remove($Name)
            $script:Cx.FakeDirty = $true
        }
        return
    }
    $sub = $Key.TrimStart('\')
    switch ($Hive) {
        'SYSTEM' { $rk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\' + $sub, $true) }
        'SOFTWARE' { $rk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\' + $sub, $true) }
        'HKCU' { $rk = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($sub, $true) }
        default { throw "unknown hive: $Hive" }
    }
    if ($null -eq $rk) { return }
    try { $rk.DeleteValue($Name, $false) } catch { } finally { $rk.Close() }
}

function Get-CxRegSubKeys {
    param([string]$Hive, [string]$Key)
    $resolved = Resolve-CxKey -Key $Key
    if ($script:Cx.Mode -eq 'Fake') {
        $prefix = "$Hive\$resolved\"
        $set = @{}
        foreach ($k in @($script:Cx.Fake.registry.Keys)) {
            if ($k.Length -gt $prefix.Length -and $k.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                $rest = $k.Substring($prefix.Length)
                $leaf = $rest.Split('\')[0]
                if (-not $set.ContainsKey($leaf)) { $set[$leaf] = $true }
            }
        }
        return @($set.Keys | Sort-Object)
    }
    $path = (Get-CxHiveRoot $Hive) + '\' + $resolved.TrimStart('\')
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    return @(Get-ChildItem -LiteralPath $path -ErrorAction SilentlyContinue | ForEach-Object { $_.PSChildName } | Sort-Object)
}

function Get-CxServiceLeafKeys {
    param([string]$BaseName, [bool]$Template)
    $cs = Get-CxActiveControlSet
    $names = @(Get-CxRegSubKeys -Hive 'SYSTEM' -Key "$cs\Services")
    $out = @()
    $pattern = '^' + [regex]::Escape($BaseName) + '_[0-9a-fA-F]{4,12}$'
    foreach ($n in $names) {
        if ($n -ieq $BaseName) { $out += $n; continue }
        if ($Template -and $n -match $pattern) { $out += $n }
    }
    return @($out | Sort-Object)
}

function Get-CxServiceLeafKeysForOps {
    param([string]$BaseName, [bool]$Template)
    return @(Get-CxServiceLeafKeys -BaseName $BaseName -Template $Template)
}

# ---------------- change log ----------------

function Add-CxChange {
    param([hashtable]$Change)
    [void]$script:Cx.Changes.Add($Change)
}

function Set-CxRegChange {
    param([string]$Hive, [string]$Key, [string]$Name, [string]$Type, $Value, [string]$Module, [switch]$Raw)
    $resolved = Resolve-CxKey -Key $Key
    $before = Get-CxRegEntryRaw -Hive $Hive -Key $resolved -Name $Name
    if ($before.existed -and $before.type -eq $Type -and (Compare-CxValueEquals -Current $before -Expected $Value)) {
        return
    }
    Add-CxChange @{ kind = 'registry'; hive = $Hive; key = $resolved; name = $Name; module = $Module; before = $before }
    if ($Raw -and $script:Cx.Mode -eq 'Live' -and $script:Cx.UseTi -and $script:Cx.TiPath -and $Module -and $script:Cx.Tier4Modules -contains $Module -and $Hive -ne 'HKCU') {
        $ok = Invoke-CxTiRegSet -Hive $Hive -Key $resolved -Name $Name -Type $Type -Value $Value
        if (-not $ok) { Set-CxRegEntryRaw -Hive $Hive -Key $resolved -Name $Name -Type $Type -Value $Value }
    } else {
        Set-CxRegEntryRaw -Hive $Hive -Key $resolved -Name $Name -Type $Type -Value $Value
    }
    Write-CxLog ("reg {0}\{1}\{2} := {3}:{4} [{5}]" -f $Hive, $resolved, $Name, $Type, $Value, $Module)
}

function Remove-CxRegChange {
    param([string]$Hive, [string]$Key, [string]$Name, [string]$Module)
    $resolved = Resolve-CxKey -Key $Key
    $before = Get-CxRegEntryRaw -Hive $Hive -Key $resolved -Name $Name
    if (-not $before.existed) { return }
    Add-CxChange @{ kind = 'registry'; hive = $Hive; key = $resolved; name = $Name; module = $Module; before = $before }
    Remove-CxRegEntryRaw -Hive $Hive -Key $resolved -Name $Name
    Write-CxLog ("reg delete {0}\{1}\{2} [{3}]" -f $Hive, $resolved, $Name, $Module)
}

# ---------------- tasks ----------------

function Get-CxTaskRaw {
    param([string]$Path)
    if ($script:Cx.Mode -eq 'Fake') {
        $t = $script:Cx.Fake.tasks[$Path]
        if ($null -eq $t) { return @{ existed = $false; enabled = $false; xml = $null } }
        return @{ existed = [bool]$t.existed; enabled = [bool]$t.enabled; xml = $null }
    }
    $r = Invoke-CxNative -File "$env:SystemRoot\System32\schtasks.exe" -Arguments @('/query', '/tn', $Path, '/xml')
    if ($r.Code -ne 0) { return @{ existed = $false; enabled = $false; xml = $null } }
    $xml = [string]$r.Output
    $enabled = $true
    if ($xml -match '(?s)<Settings>.*?<Enabled>\s*false\s*</Enabled>.*?</Settings>') { $enabled = $false }
    return @{ existed = $true; enabled = $enabled; xml = $xml }
}

function Get-CxTaskSnapshotFile {
    param([string]$Path, [hashtable]$Before)
    if ($script:Cx.Mode -ne 'Live' -or -not $Before.existed) { return $null }
    $txDir = Ensure-CxTxDir
    $name = ($Path.Trim('\') -replace '[^A-Za-z0-9._-]', '_') + '.xml'
    $file = Join-Path $txDir ('tasks\' + $name)
    $dir = Split-Path -Parent $file
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    [System.IO.File]::WriteAllText($file, [string]$Before.xml, (New-Object System.Text.UTF8Encoding($false)))
    return $file
}

function Ensure-CxTxDir {
    if (-not $script:Cx.TxId) {
        $script:Cx.TxId = (Get-Date -Format 'yyyyMMddTHHmmssfff') + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
    }
    if (-not $script:Cx.TxDir) {
        $script:Cx.TxDir = Join-Path $script:Cx.StateDir ('transactions\' + $script:Cx.TxId)
        if (-not (Test-Path -LiteralPath $script:Cx.TxDir)) { [void](New-Item -ItemType Directory -Path $script:Cx.TxDir -Force) }
    }
    return $script:Cx.TxDir
}

function Invoke-CxSchtasks {
    param([string[]]$Arguments)
    if ($script:Cx.Mode -eq 'Live' -and $script:Cx.UseTi -and $script:Cx.TiPath) {
        $ti = Invoke-CxTiExec -Exe (Join-Path $env:SystemRoot 'System32\schtasks.exe') -Arguments $Arguments
        if ($null -ne $ti) { return $ti }
        Write-CxLog 'schtasks via TrustedInstaller failed, falling back to direct'
    }
    return (Invoke-CxNative -File (Join-Path $env:SystemRoot 'System32\schtasks.exe') -Arguments $Arguments)
}

function Stop-CxTaskRaw {
    param([string]$Path)
    if ($script:Cx.Mode -eq 'Fake') {
        if ($script:Cx.Fake.tasks.ContainsKey($Path)) { $script:Cx.Fake.tasks[$Path].enabled = $false; $script:Cx.FakeDirty = $true }
        return
    }
    [void](Invoke-CxSchtasks -Arguments @('/change', '/tn', $Path, '/disable'))
}

function Start-CxTaskRaw {
    param([string]$Path)
    if ($script:Cx.Mode -eq 'Fake') {
        if ($script:Cx.Fake.tasks.ContainsKey($Path)) { $script:Cx.Fake.tasks[$Path].enabled = $true; $script:Cx.FakeDirty = $true }
        return
    }
    [void](Invoke-CxSchtasks -Arguments @('/change', '/tn', $Path, '/enable'))
}

function Remove-CxTaskRaw {
    param([string]$Path)
    if ($script:Cx.Mode -eq 'Fake') {
        if ($script:Cx.Fake.tasks.ContainsKey($Path)) { $script:Cx.Fake.tasks.Remove($Path); $script:Cx.FakeDirty = $true }
        return
    }
    [void](Invoke-CxSchtasks -Arguments @('/delete', '/tn', $Path, '/f'))
}

function Restore-CxTaskRaw {
    param([string]$Path, [hashtable]$BaselineEntry)
    if (-not $BaselineEntry.existed) { Remove-CxTaskRaw -Path $Path; return }
    if ($script:Cx.Mode -eq 'Fake') {
        $script:Cx.Fake.tasks[$Path] = @{ existed = $true; enabled = [bool]$BaselineEntry.enabled }
        $script:Cx.FakeDirty = $true
        return
    }
    if ($BaselineEntry.xmlFile -and (Test-Path -LiteralPath $BaselineEntry.xmlFile)) {
        Remove-CxTaskRaw -Path $Path
        $r = Invoke-CxSchtasks -Arguments @('/create', '/tn', $Path, '/xml', $BaselineEntry.xmlFile, '/f')
        if ($r.Code -ne 0) { throw "schtasks /create /xml failed for $Path : $($r.Output)" }
        if (-not $BaselineEntry.enabled) { Stop-CxTaskRaw -Path $Path }
    } else {
        if ($BaselineEntry.enabled) { Start-CxTaskRaw -Path $Path } else { Stop-CxTaskRaw -Path $Path }
    }
}

function Set-CxTaskDisabled {
    param([string]$Path, [string]$Module)
    $before = Get-CxTaskRaw -Path $Path
    if (-not $before.existed) { Write-CxLog "task not present: $Path [$Module]"; return }
    if (-not $before.enabled) { return }
    $file = Get-CxTaskSnapshotFile -Path $Path -Before $before
    Add-CxChange @{ kind = 'task'; path = $Path; module = $Module; before = @{ existed = $true; enabled = $before.enabled }; beforeXml = $file }
    if ($before.enabled) { Stop-CxTaskRaw -Path $Path; Write-CxLog "task disabled: $Path [$Module]" }
}

function Restore-CxTaskBaseline {
    param([string]$Path, [string]$Module, $Baseline)
    $entry = Find-CxBaselineTask -Baseline $Baseline -Path $Path
    if ($null -eq $entry) { Add-CxWarning "no task baseline for $Path"; return }
    $before = Get-CxTaskRaw -Path $Path
    if ([bool]$entry.existed) {
        if ($before.existed -and ($before.enabled -eq [bool]$entry.enabled)) { return }
    } elseif (-not $before.existed) {
        return
    }
    $file = Get-CxTaskSnapshotFile -Path $Path -Before $before
    Add-CxChange @{ kind = 'task'; path = $Path; module = $Module; before = @{ existed = $before.existed; enabled = $before.enabled }; beforeXml = $file }
    Restore-CxTaskRaw -Path $Path -BaselineEntry $entry
    Write-CxLog "task restored to baseline: $Path [$Module]"
}

# ---------------- hosts ----------------

function Get-CxHostsPath {
    if ($script:Cx.Mode -eq 'Fake') { return 'FAKE_HOSTS' }
    return (Join-Path $env:SystemRoot 'System32\drivers\etc\hosts')
}

function Read-CxHosts {
    if ($script:Cx.Mode -eq 'Fake') { return [string]$script:Cx.Fake.hosts }
    $p = Get-CxHostsPath
    if (-not (Test-Path -LiteralPath $p)) { return '' }
    return [System.IO.File]::ReadAllText($p)
}

function Write-CxHostsRaw {
    param([string]$Text)
    if ($script:Cx.Mode -eq 'Fake') { $script:Cx.Fake.hosts = $Text; $script:Cx.FakeDirty = $true; return }
    $p = Get-CxHostsPath
    [System.IO.File]::WriteAllText($p, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

function Set-CxHostsBlock {
    param([string]$Marker, [string[]]$Domains, [string]$Module)
    $before = Read-CxHosts
    if ($before -match [regex]::Escape($Marker)) { return }
    $file = Join-Path (Ensure-CxTxDir) ('hosts-' + ([guid]::NewGuid().ToString('N').Substring(0, 8)) + '.orig')
    [System.IO.File]::WriteAllText($file, $before, (New-Object System.Text.UTF8Encoding($false)))
    Add-CxChange @{ kind = 'hosts'; module = $Module; beforeFile = $file }
    if ($before -notmatch [regex]::Escape($Marker)) {
        $block = "`r`n$Marker`r`n"
        foreach ($d in $Domains) { $block += "127.0.0.1 $d`r`n" }
        Write-CxHostsRaw -Text ($before.TrimEnd() + $block)
        Write-CxLog "hosts block added: $Marker [$Module]"
    }
}

function Remove-CxHostsMarker {
    param([string]$Marker, [string]$Module)
    $before = Read-CxHosts
    if ($before -notmatch [regex]::Escape($Marker)) { return }
    $file = Join-Path (Ensure-CxTxDir) ('hosts-' + ([guid]::NewGuid().ToString('N').Substring(0, 8)) + '.orig')
    [System.IO.File]::WriteAllText($file, $before, (New-Object System.Text.UTF8Encoding($false)))
    Add-CxChange @{ kind = 'hosts'; module = $Module; beforeFile = $file }
    $lines = $before -split "`r?`n"
    $out = New-Object System.Collections.ArrayList
    $skip = $false
    $escaped = [regex]::Escape($Marker)
    foreach ($line in $lines) {
        if ($line -match $escaped) { $skip = $true; continue }
        if ($skip -and $line -match '^\s*127\.0\.0\.1\s+\S+') { continue }
        $skip = $false
        [void]$out.Add($line)
    }
    Write-CxHostsRaw -Text (($out -join "`r`n").TrimEnd() + "`r`n")
    Write-CxLog "hosts marker removed: $Marker [$Module]"
}

# ---------------- firewall ----------------

function Get-CxFirewallRuleExists {
    param([string]$Rule)
    if ($script:Cx.Mode -eq 'Fake') { return [bool]$script:Cx.Fake.firewalls[$Rule] }
    $r = Invoke-CxNative -File "$env:SystemRoot\System32\netsh.exe" -Arguments @('advfirewall', 'firewall', 'show', 'rule', "name=$Rule")
    return ($r.Code -eq 0)
}

function Add-CxFirewallRule {
    param([string]$Rule, [string]$Service)
    if ($script:Cx.Mode -eq 'Fake') { $script:Cx.Fake.firewalls[$Rule] = @{ existed = $true; service = $Service }; $script:Cx.FakeDirty = $true; return }
    $prog = Join-Path $env:SystemRoot 'System32\svchost.exe'
    [void](Invoke-CxNative -File "$env:SystemRoot\System32\netsh.exe" -Arguments @('advfirewall', 'firewall', 'add', 'rule', "name=$Rule", 'dir=out', 'action=block', "program=$prog", "service=$Service", 'enable=yes'))
}

function Remove-CxFirewallRule {
    param([string]$Rule)
    if ($script:Cx.Mode -eq 'Fake') { if ($script:Cx.Fake.firewalls.ContainsKey($Rule)) { $script:Cx.Fake.firewalls.Remove($Rule); $script:Cx.FakeDirty = $true }; return }
    [void](Invoke-CxNative -File "$env:SystemRoot\System32\netsh.exe" -Arguments @('advfirewall', 'firewall', 'delete', 'rule', "name=$Rule"))
}

function Set-CxFirewallBlock {
    param([string]$Rule, [string]$Service, [string]$Module)
    $before = Get-CxFirewallRuleExists -Rule $Rule
    if ($before) { return }
    Add-CxChange @{ kind = 'firewall'; rule = $Rule; service = $Service; module = $Module; beforeExisted = $false }
    Add-CxFirewallRule -Rule $Rule -Service $Service
    Write-CxLog "firewall block added: $Rule ($Service) [$Module]"
}

function Remove-CxFirewallBlock {
    param([string]$Rule, [string]$Module)
    $before = Get-CxFirewallRuleExists -Rule $Rule
    if (-not $before) { return }
    Add-CxChange @{ kind = 'firewall'; rule = $Rule; service = ''; module = $Module; beforeExisted = $true }
    Remove-CxFirewallRule -Rule $Rule
    Write-CxLog "firewall rule removed: $Rule [$Module]"
}

# ---------------- features ----------------

function Get-CxFeatureState {
    param([string]$Name)
    if ($script:Cx.Mode -eq 'Fake') {
        if ($script:Cx.Fake.features.ContainsKey($Name)) { return [string]$script:Cx.Fake.features[$Name] }
        return 'Enabled'
    }
    if ($script:Cx.FeatureCache.ContainsKey($Name)) { return $script:Cx.FeatureCache[$Name] }
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $f = Get-WindowsOptionalFeature -Online -FeatureName $Name -ErrorAction SilentlyContinue
        if ($null -eq $f -or $null -eq $f.State) { return 'Unknown' }
        $state = [string]$f.State
    } catch {
        return 'Unknown'
    } finally {
        $ErrorActionPreference = $old
    }
    $script:Cx.FeatureCache[$Name] = $state
    return $state
}

function Set-CxFeatureStateRaw {
    param([string]$Name, [bool]$Enabled)
    if ($script:Cx.Mode -eq 'Fake') {
        $script:Cx.Fake.features[$Name] = if ($Enabled) { 'Enabled' } else { 'Disabled' }
        $script:Cx.FakeDirty = $true
        return
    }
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        if ($Enabled) {
            Enable-WindowsOptionalFeature -Online -FeatureName $Name -NoRestart -ErrorAction SilentlyContinue | Out-Null
        } else {
            Disable-WindowsOptionalFeature -Online -FeatureName $Name -NoRestart -ErrorAction SilentlyContinue | Out-Null
        }
    } catch {
        Add-CxWarning ("feature change failed: {0}: {1}" -f $Name, $_.Exception.Message)
    } finally {
        $ErrorActionPreference = $old
    }
    $script:Cx.FeatureCache[$Name] = Get-CxFeatureState -Name $Name
}

function Set-CxFeatureChange {
    param([string]$Name, [bool]$Enabled, [string]$Module)
    $before = Get-CxFeatureState -Name $Name
    if ($before -eq 'Unknown') { Add-CxWarning "feature unknown, skipped: $Name [$Module]"; return }
    $desired = if ($Enabled) { 'Enabled' } else { 'Disabled' }
    if ($before -eq $desired) { return }
    Add-CxChange @{ kind = 'feature'; name = $Name; module = $Module; before = $before }
    Set-CxFeatureStateRaw -Name $Name -Enabled $Enabled
    $after = Get-CxFeatureState -Name $Name
    if ($after -ne $desired -and -not (($after -eq 'DisabledWithPayloadRemoved') -and -not $Enabled)) { Add-CxWarning "feature $Name state is $after after change [$Module]" }
    Write-CxLog "feature $Name -> $desired (was $before) [$Module]"
}

# ---------------- appx / onedrive / msi ----------------

function Get-CxAppxPresentRaw {
    param([string]$Name)
    if ($script:Cx.Mode -eq 'Fake') { return [bool]$script:Cx.Fake.appx[$Name] }
    $p = @(Get-AppxPackage -AllUsers -Name "$Name*" -ErrorAction SilentlyContinue)
    if ($p.Count -gt 0) { return $true }
    $prov = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like "$Name*" })
    return ($prov.Count -gt 0)
}

function Remove-CxAppxRaw {
    param([string]$Name)
    if ($script:Cx.Mode -eq 'Fake') { $script:Cx.Fake.appx[$Name] = $false; $script:Cx.FakeDirty = $true; return }
    foreach ($p in @(Get-AppxPackage -AllUsers -Name "$Name*" -ErrorAction SilentlyContinue)) {
        try { Remove-AppxPackage -Package $p.PackageFullName -AllUsers -ErrorAction SilentlyContinue } catch { }
    }
    foreach ($prov in @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like "$Name*" })) {
        try { Remove-AppxProvisionedPackage -Online -PackageName $prov.PackageName -ErrorAction SilentlyContinue | Out-Null } catch { }
    }
}

function Test-CxVault {
    $manifestPath = $script:Cx.ManifestPath
    if (-not (Test-Path -LiteralPath $script:Cx.VaultPath)) { throw "vault not found: $($script:Cx.VaultPath)" }
    if (-not (Test-Path -LiteralPath $manifestPath)) { throw "vault manifest not found: $manifestPath" }
    $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $expected = ([string]$manifest.wim.sha256).ToLowerInvariant()
    $actual = (Get-FileHash -LiteralPath $script:Cx.VaultPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $expected) { throw "vault SHA-256 mismatch: expected $expected, got $actual" }
    $script:Cx.VaultManifest = $manifest
    return $manifest
}

function Expand-CxVaultFiles {
    param([string[]]$ManifestPaths, [string]$DestDir)
    [void](Test-CxVault)
    if (-not (Test-Path -LiteralPath $DestDir)) { [void](New-Item -ItemType Directory -Path $DestDir -Force) }
    $wimlib = Join-Path $script:Cx.CoreXRoot 'bin\wimlib-imagex.exe'
    if (-not (Test-Path -LiteralPath $wimlib)) { throw "wimlib-imagex.exe not found: $wimlib" }
    foreach ($rel in $ManifestPaths) {
        $wimPath = if ($rel.Contains('/')) { '/' + $rel.TrimStart('/') } else { '\' + $rel.TrimStart('\') }
        & $wimlib extract $script:Cx.VaultPath 1 $wimPath "--dest-dir=$DestDir" 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "vault extract failed for $wimPath (exit $LASTEXITCODE)" }
    }
}

function Get-CxManifestFiles {
    param([string]$Pattern)
    [void](Test-CxVault)
    return @($script:Cx.VaultManifest.files | Where-Object { $_.path -like $Pattern } | ForEach-Object { [string]$_.path })
}

function Install-CxAppxRaw {
    param([string]$Name)
    if ($script:Cx.Mode -eq 'Fake') { $script:Cx.Fake.appx[$Name] = $true; $script:Cx.FakeDirty = $true; return }
    $files = @(Get-CxManifestFiles -Pattern "store/$Name*")
    if ($files.Count -eq 0) { throw "no vault files for appx $Name" }
    $tmp = Join-Path $script:Cx.StateDir ('vault-tmp\' + $Name)
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    Expand-CxVaultFiles -ManifestPaths $files -DestDir $tmp
    foreach ($f in @(Get-ChildItem -LiteralPath $tmp -File | Where-Object { $_.Name -match '\.(msixbundle|appxbundle|msix|appx)$' } | Sort-Object Name)) {
        $installed = $false
        try { Add-AppxProvisionedPackage -Online -PackagePath $f.FullName -SkipLicense -ErrorAction Stop | Out-Null; $installed = $true } catch { }
        try { Add-AppxPackage -Path $f.FullName -ForceApplicationShutdown -ErrorAction Stop; $installed = $true } catch { }
        if (-not $installed) { Add-CxWarning "appx install failed: $($f.Name)" }
    }
    $present = Get-CxAppxPresentRaw -Name $Name
    if (-not $present) { throw "appx $Name is still absent after vault restore" }
}

function Set-CxAppxChange {
    param([string]$Name, [bool]$Present, [string]$Module)
    $before = Get-CxAppxPresentRaw -Name $Name
    if ($before -eq $Present) { return }
    Add-CxChange @{ kind = 'appx'; name = $Name; module = $Module; beforePresent = $before }
    if ($Present) { Install-CxAppxRaw -Name $Name } else { Remove-CxAppxRaw -Name $Name }
    Write-CxLog "appx $Name present=$Present (was $before) [$Module]"
}

function Invoke-CxOneDriveChange {
    param([bool]$Present, [string]$Module, [switch]$NoLog)
    $path = Join-Path $env:ProgramFiles 'Microsoft OneDrive\OneDrive.exe'
    if ($script:Cx.Mode -eq 'Fake') { $before = [bool]$script:Cx.Fake.files[$path] } else { $before = Test-Path -LiteralPath $path }
    if ($before -eq $Present) { return }
    if (-not $NoLog) { Add-CxChange @{ kind = 'onedrive'; module = $Module; beforePresent = $before } }
    if ($script:Cx.Mode -eq 'Fake') { $script:Cx.Fake.files[$path] = $Present; $script:Cx.FakeDirty = $true; return }
    [void](Test-CxVault)
    $files = @(Get-CxManifestFiles -Pattern 'OneDriveSetup.exe')
    if ($files.Count -eq 0) { throw 'OneDriveSetup.exe not found in vault manifest' }
    $tmp = Join-Path $script:Cx.StateDir 'vault-tmp\onedrive'
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    Expand-CxVaultFiles -ManifestPaths $files -DestDir $tmp
    $setup = Join-Path $tmp 'OneDriveSetup.exe'
    if ($Present) {
        $p = Start-Process -FilePath $setup -ArgumentList '/install' -PassThru -WindowStyle Hidden
        [void]$p.WaitForExit(180000)
        if (-not (Test-Path -LiteralPath $path)) { Add-CxWarning 'OneDrive install did not create OneDrive.exe' }
    } else {
        [void](Invoke-CxNative -File "$env:SystemRoot\System32\taskkill.exe" -Arguments @('/f', '/im', 'OneDrive.exe'))
        $p = Start-Process -FilePath $setup -ArgumentList '/uninstall' -PassThru -WindowStyle Hidden
        [void]$p.WaitForExit(180000)
    }
    Write-CxLog ("onedrive present={0} [{1}]" -f $Present, $Module)
}

function Invoke-CxMsiChange {
    param([string]$Name, [bool]$Install, [string]$Module)
    if ($script:Cx.Mode -eq 'Fake') { Write-CxLog ("msi {0} install={1} (fake) [{2}]" -f $Name, $Install, $Module); return }
    $pattern = '*' + ($Name -replace 'Redist$', '') + '*'
    $installed = $false
    foreach ($root in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall') {
        foreach ($k in @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)) {
            $props = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue
            if ($props -and $props.DisplayName -and ([string]$props.DisplayName -like $pattern)) { $installed = $true; break }
        }
        if ($installed) { break }
    }
    if ($installed -eq $Install) { Write-CxLog ("msi {0} install={1}: already in desired state, skipped [{2}]" -f $Name, $Install, $Module); return }
    [void](Test-CxVault)
    $files = @(Get-CxManifestFiles -Pattern "$Name*.msi")
    if ($files.Count -eq 0) { throw "no vault msi matching $Name" }
    $tmp = Join-Path $script:Cx.StateDir ('vault-tmp\' + $Name)
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    Expand-CxVaultFiles -ManifestPaths $files -DestDir $tmp
    $msi = Get-ChildItem -LiteralPath $tmp -File -Filter '*.msi' | Select-Object -First 1
    if ($null -eq $msi) { throw "extracted msi not found for $Name" }
    $arg = if ($Install) { "/i `"$($msi.FullName)`" /qn /norestart" } else { "/uninstall `"$($msi.FullName)`" /qn /norestart" }
    $p = Start-Process -FilePath "$env:SystemRoot\System32\msiexec.exe" -ArgumentList $arg -PassThru -WindowStyle Hidden
    [void]$p.WaitForExit(180000)
    Write-CxLog ("msi {0} install={1} exit={2} [{3}]" -f $Name, $Install, $p.ExitCode, $Module)
}

# ---------------- edge quarantine ----------------

function Get-CxEdgeQuarantineInfo {
    # Returns the dirs/quarantine paths from the catalog edge module ops.
    param($Catalog)
    $dirs = @()
    $quarantine = ''
    $links = @()
    foreach ($m in $Catalog.Modules) {
        if ($m.id -ne 'edge') { continue }
        foreach ($op in @($m.remove) + @($m.restore)) {
            if ($op.op -eq 'edge_quarantine' -or $op.op -eq 'edge_restore') {
                $dirs = @($op.dirs)
                $quarantine = [string]$op.quarantine
            }
        }
    }
    $links = @(
        (Join-Path $env:PUBLIC 'Desktop\Microsoft Edge.lnk'),
        (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk')
    )
    return @{ dirs = $dirs; quarantine = $quarantine; links = $links }
}

function Test-CxPathExists {
    param([string]$Path)
    if ($script:Cx.Mode -eq 'Fake') { return [bool]$script:Cx.Fake.files[$Path] }
    return (Test-Path -LiteralPath $Path)
}

function Set-CxPathMoveChange {
    param([string]$From, [string]$To, [string]$Module, [switch]$CopyOnly)
    $fromExists = Test-CxPathExists -Path $From
    if (-not $fromExists) { return }
    Add-CxChange @{ kind = 'move'; from = $From; to = $To; module = $Module; beforeExists = $true; copyOnly = [bool]$CopyOnly }
    if ($script:Cx.Mode -eq 'Fake') {
        $script:Cx.Fake.files[$From] = $false
        $script:Cx.Fake.files[$To] = $true
        $script:Cx.FakeDirty = $true
        return
    }
    $dir = Split-Path -Parent $To
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    if (Test-Path -LiteralPath $To) { Remove-Item -LiteralPath $To -Recurse -Force }
    if ($CopyOnly) { Copy-Item -LiteralPath $From -Destination $To -Force; Remove-Item -LiteralPath $From -Force }
    else { Move-Item -LiteralPath $From -Destination $To -Force }
}

function Stop-CxEdgeProcesses {
    if ($script:Cx.Mode -eq 'Fake') { return }
    foreach ($svc in 'edgeupdate', 'edgeupdatem', 'MicrosoftEdgeElevationService') {
        [void](Invoke-CxNative -File (Join-Path $env:SystemRoot 'System32\sc.exe') -Arguments @('stop', $svc))
    }
    Start-Sleep -Milliseconds 600
    foreach ($proc in 'MicrosoftEdgeUpdate.exe', 'msedge.exe') {
        [void](Invoke-CxNative -File (Join-Path $env:SystemRoot 'System32\taskkill.exe') -Arguments @('/f', '/im', $proc))
    }
    Start-Sleep -Milliseconds 400
}

function Invoke-CxEdgeDirection {
    param($Catalog, [bool]$ToQuarantine, [string]$Module)
    $info = Get-CxEdgeQuarantineInfo -Catalog $Catalog
    if (-not $info.quarantine) { Add-CxWarning 'edge quarantine path missing in catalog'; return }
    if ($ToQuarantine -and $script:Cx.Mode -eq 'Live') { Stop-CxEdgeProcesses }
    foreach ($d in $info.dirs) {
        $leaf = Split-Path -Leaf $d
        $q = Join-Path (Join-Path $info.quarantine 'dirs') $leaf
        if ($ToQuarantine) {
            if (Test-CxPathExists -Path $d) {
                $moved = $false
                for ($try = 1; $try -le 4 -and -not $moved; $try++) {
                    try {
                        Set-CxPathMoveChange -From $d -To $q -Module $Module
                        $moved = $true
                    } catch {
                        Add-CxWarning ("edge quarantine retry {0}: {1}: {2}" -f $try, $d, $_.Exception.Message)
                        if ($try -lt 4) { Stop-CxEdgeProcesses }
                    }
                }
                if (-not $moved) { Add-CxWarning ("edge quarantine incomplete: {0} is locked" -f $d) }
            }
        } else {
            if ((Test-CxPathExists -Path $q) -and -not (Test-CxPathExists -Path $d)) {
                Add-CxChange @{ kind = 'move'; from = $d; to = $q; module = $Module; beforeExists = $false; copyOnly = $false }
                if ($script:Cx.Mode -eq 'Fake') { $script:Cx.Fake.files[$d] = $true; $script:Cx.Fake.files[$q] = $false; $script:Cx.FakeDirty = $true }
                else { Move-Item -LiteralPath $q -Destination $d -Force }
            }
        }
    }
    foreach ($link in $info.links) {
        $leaf = Split-Path -Leaf $link
        $q = Join-Path (Join-Path $info.quarantine 'links') $leaf
        if ($ToQuarantine) {
            if (Test-CxPathExists -Path $link) { Set-CxPathMoveChange -From $link -To $q -Module $Module -CopyOnly }
        } else {
            if ((Test-CxPathExists -Path $q) -and -not (Test-CxPathExists -Path $link)) {
                Add-CxChange @{ kind = 'move'; from = $link; to = $q; module = $Module; beforeExists = $false; copyOnly = $true }
                if ($script:Cx.Mode -eq 'Fake') { $script:Cx.Fake.files[$link] = $true; $script:Cx.Fake.files[$q] = $false; $script:Cx.FakeDirty = $true }
                else {
                    $dir = Split-Path -Parent $link
                    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
                    Copy-Item -LiteralPath $q -Destination $link -Force
                }
            }
        }
    }
    Write-CxLog ("edge quarantine toQuarantine={0} [{1}]" -f $ToQuarantine, $Module)
}

# ---------------- WinRust / shell ----------------

function Get-CxWinRustExe {
    $candidates = @(
        (Join-Path $script:Cx.CoreXRoot 'shell\WinRust.exe'),
        (Join-Path $script:Cx.CoreXRoot 'WinRust.exe')
    )
    foreach ($c in $candidates) { if (Test-Path -LiteralPath $c) { return $c } }
    return $null
}

function Test-CxWinRustPluginInstalled {
    param([string]$Plugin)
    if ($script:Cx.Mode -eq 'Fake') {
        return (@($script:Cx.Fake.winrust.installedPlugins) -contains $Plugin)
    }
    switch ($Plugin) {
        'topbar' { return (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'topbar\topbar.exe')) }
        'rust-explorer' { return (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'rust-explorer\rust-explorer.exe')) }
        'rtaskmgr-win32' { return (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'rtaskmgr\rtaskmgr-win32.exe')) }
        'rust-settings' { return (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'rust-settings\rust-settings.exe')) }
        'rust-shortcuts' { return (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'rust-shortcuts\rust-shortcuts.exe')) }
        'rust-search' { return (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'rs-search\rs.exe')) }
    }
    # Fallback: if WinRust reports the plugin as installed via task/list is not parsed; false.
    return $false
}

function Get-CxShellBinary {
    $rs = Join-Path $env:ProgramFiles 'rust-explorer\rs-shell.exe'
    if (Test-Path -LiteralPath $rs) { return $rs }
    return $null
}

function Get-CxCurrentShellMode {
    if ($script:Cx.Mode -eq 'Fake') {
        $hkcu = Get-CxRegEntryRaw -Hive 'HKCU' -Key 'Software\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name 'Shell'
        if ($hkcu.existed -and ([string]$hkcu.value) -match 'rs-shell') { return 'winrust_only' }
        $a = Get-CxRegEntryRaw -Hive 'SOFTWARE' -Key 'Policies\Microsoft\Dsh' -Name 'AllowNewsAndInterests'
        $b = Get-CxRegEntryRaw -Hive 'SOFTWARE' -Key 'Policies\Microsoft\Windows\WindowsCopilot' -Name 'TurnOffWindowsCopilot'
        $c = Get-CxRegEntryRaw -Hive 'SOFTWARE' -Key 'Policies\Microsoft\Windows\Windows Search' -Name 'DisableSearchBoxSuggestions'
        if ($a.existed -and [int]$a.value -eq 0 -and $b.existed -and [int]$b.value -eq 1 -and $c.existed -and [int]$c.value -eq 1) { return 'light_explorer' }
        return 'stock_explorer'
    }
    $hkcu = Get-CxRegEntryRaw -Hive 'HKCU' -Key 'Software\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name 'Shell'
    if ($hkcu.existed -and ([string]$hkcu.value) -match 'rs-shell') { return 'winrust_only' }
    $procs = @(Get-Process -Name 'rs-shell', 'rust-explorer' -ErrorAction SilentlyContinue)
    if ($procs.Count -gt 0) { return 'winrust_only' }
    $a = Get-CxRegEntryRaw -Hive 'SOFTWARE' -Key 'Policies\Microsoft\Dsh' -Name 'AllowNewsAndInterests'
    $b = Get-CxRegEntryRaw -Hive 'SOFTWARE' -Key 'Policies\Microsoft\Windows\WindowsCopilot' -Name 'TurnOffWindowsCopilot'
    $c = Get-CxRegEntryRaw -Hive 'SOFTWARE' -Key 'Policies\Microsoft\Windows\Windows Search' -Name 'DisableSearchBoxSuggestions'
    if ($a.existed -and [int]$a.value -eq 0 -and $b.existed -and [int]$b.value -eq 1 -and $c.existed -and [int]$c.value -eq 1) { return 'light_explorer' }
    return 'stock_explorer'
}

function Copy-CxWinRustConfig {
    if ($script:Cx.Mode -eq 'Fake') { return }
    $shellDir = Join-Path $script:Cx.CoreXRoot 'shell'
    if (-not (Test-Path -LiteralPath $shellDir)) { return }
    $cfg = Join-Path $env:ProgramData 'WinRust'
    if (-not (Test-Path -LiteralPath $cfg)) { [void](New-Item -ItemType Directory -Path $cfg -Force) }
    foreach ($f in 'style.txt', 'glass.txt', 'colors.txt', 'floating.txt', 'bar-opacity.txt', 'bar-size.txt', 'ui-font.txt', 'lang.txt') {
        $src = Join-Path $shellDir $f
        if (Test-Path -LiteralPath $src) {
            try { Copy-Item -LiteralPath $src -Destination (Join-Path $cfg $f) -Force -ErrorAction Stop }
            catch { Add-CxWarning ("config copy failed: {0}: {1}" -f $f, $_.Exception.Message) }
        }
    }
    $font = Join-Path $shellDir 'InterVariable.ttf'
    if (Test-Path -LiteralPath $font) {
        $top = Join-Path $env:ProgramFiles 'topbar'
        if (-not (Test-Path -LiteralPath $top)) { [void](New-Item -ItemType Directory -Path $top -Force) }
        $fontDst = Join-Path $top 'InterVariable.ttf'
        $same = $false
        if (Test-Path -LiteralPath $fontDst) {
            try { $same = ((Get-FileHash -LiteralPath $font -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $fontDst -Algorithm SHA256).Hash) } catch { $same = $false }
        }
        if (-not $same) {
            try { Copy-Item -LiteralPath $font -Destination $fontDst -Force -ErrorAction Stop }
            catch { Add-CxWarning ("topbar font copy failed: {0}" -f $_.Exception.Message) }
        }
        $fonts = Join-Path $env:SystemRoot 'Fonts'
        $fontSys = Join-Path $fonts 'InterVariable.ttf'
        $sameSys = $false
        if (Test-Path -LiteralPath $fontSys) {
            try { $sameSys = ((Get-FileHash -LiteralPath $font -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $fontSys -Algorithm SHA256).Hash) } catch { $sameSys = $false }
        }
        if (-not $sameSys) {
            try { Copy-Item -LiteralPath $font -Destination $fontSys -Force -ErrorAction Stop }
            catch { Add-CxWarning ("system font copy failed: {0}" -f $_.Exception.Message) }
        }
        try { Set-CxRegEntryRaw -Hive 'SOFTWARE' -Key 'Microsoft\Windows NT\CurrentVersion\Fonts' -Name 'Inter Variable (TrueType)' -Type 'sz' -Value 'InterVariable.ttf' } catch { Add-CxWarning ("font registry failed: {0}" -f $_.Exception.Message) }
    }
    $options = Join-Path $shellDir 'options.cmd'
    if (Test-Path -LiteralPath $options) { [void](Invoke-CxNative -File (Join-Path $env:SystemRoot 'System32\cmd.exe') -Arguments @('/c', $options)) }
}

function Get-CxTrimDesired {
    param([string]$Target)
    $enabled = @()
    if ($script:Cx.ContainsKey('Selection') -and $script:Cx.Selection) { $enabled = @($script:Cx.Selection.enabled) }
    $b = Get-CxBaseline
    switch ($Target) {
        'SvcHostSplitThresholdInKB' {
            if ($enabled -contains 'svchost_split_threshold') { return 0x4000000 }
            if ($b) { foreach ($r in @($b.registry)) { if ($r.hive -eq 'SYSTEM' -and $r.name -eq 'SvcHostSplitThresholdInKB') { return [int]$r.value } } }
            return $null
        }
        'DoSvc' {
            if ($enabled.Count -gt 0 -and ($enabled -notcontains 'windows_update')) { return 4 }
            if ($b) { foreach ($sv in @($b.services)) { if (-not $sv.template -and $sv.name -eq $Target -and $null -ne $sv.start) { return [int]$sv.start } } }
            return $null
        }
        'InventorySvc' {
            if ($enabled -contains 'background_services') { return 4 }
            if ($b) { foreach ($sv in @($b.services)) { if (-not $sv.template -and $sv.name -eq $Target -and $null -ne $sv.start) { return [int]$sv.start } } }
            return $null
        }
    }
    return $null
}

function Restore-CxTrimOwnership {
    # WinRust first setup can run its own apply_service_trim (DoSvc=3, InventorySvc=4, threshold=0x4000000).
    # CoreXEngine is the single owner: immediately re-assert catalog/baseline values for those targets.
    param([string]$Module = 'trim_ownership')
    if ($script:Cx.Mode -ne 'Live') { return }
    $ctl = Get-CxActiveControlSet
    $t = Get-CxTrimDesired -Target 'SvcHostSplitThresholdInKB'
    if ($null -ne $t) {
        $key = "$ctl\Control"
        $cur = Get-CxRegEntryRaw -Hive 'SYSTEM' -Key $key -Name 'SvcHostSplitThresholdInKB'
        if ($cur.existed -and [int]$cur.value -ne [int]$t) {
            Set-CxRegEntryRaw -Hive 'SYSTEM' -Key $key -Name 'SvcHostSplitThresholdInKB' -Type 'dword' -Value ([int]$t)
            Write-CxLog ("trim ownership: SvcHostSplitThresholdInKB := {0} [{1}]" -f $t, $Module)
        }
    }
    foreach ($n in 'DoSvc', 'InventorySvc') {
        $d = Get-CxTrimDesired -Target $n
        if ($null -eq $d) { continue }
        $key = "$ctl\Services\$n"
        $cur = Get-CxRegEntryRaw -Hive 'SYSTEM' -Key $key -Name 'Start'
        if ($cur.existed -and [int]$cur.value -ne [int]$d) {
            Set-CxRegEntryRaw -Hive 'SYSTEM' -Key $key -Name 'Start' -Type 'dword' -Value ([int]$d)
            Write-CxLog ("trim ownership: {0} Start := {1} [{2}]" -f $n, $d, $Module)
        }
    }
    Write-CxLog ("trim ownership enforced: DoSvc/InventorySvc/SvcHostSplitThresholdInKB [{0}]" -f $Module)
}

function Invoke-CxWinRustInstall {
    param([string[]]$Plugins, [string]$ExplorerPlugin, [string[]]$Exclude, [string]$Module)
    $plugins = @($Plugins)
    if ($ExplorerPlugin -and ($plugins -notcontains $ExplorerPlugin)) { $plugins = @($plugins) + $ExplorerPlugin }
    foreach ($x in @($Exclude)) {
        if ($plugins -contains $x) { throw "winrust_install must not include excluded plugin $x" }
    }
    $installedBefore = @()
    foreach ($p in $plugins) { if (Test-CxWinRustPluginInstalled -Plugin $p) { $installedBefore += $p } }
    $missing = @($plugins | Where-Object { $installedBefore -notcontains $_ })
    if ($missing.Count -eq 0) { Write-CxLog "winrust plugins already installed: $($plugins -join ',') [$Module]"; return }
    Add-CxChange @{ kind = 'winrust'; action = 'install'; plugins = @($plugins); installedBefore = @($installedBefore); module = $Module }
    if ($script:Cx.Mode -eq 'Fake') {
        $cur = @($script:Cx.Fake.winrust.installedPlugins)
        foreach ($p in $plugins) { if ($cur -notcontains $p) { $cur += $p } }
        $script:Cx.Fake.winrust.installedPlugins = @($cur)
        $script:Cx.FakeDirty = $true
        return
    }
    $exe = Get-CxWinRustExe
    if (-not $exe) { throw 'WinRust.exe not found in payload (corex\shell\WinRust.exe)' }
    if ($ExplorerPlugin -eq 'rust-explorer' -and -not (Test-CxWinRustPluginInstalled -Plugin 'rust-explorer')) {
        # A stale WinRust snapshot without rust-explorer.exe makes rx_installed() true and skips extraction.
        foreach ($vn in 'AutoRestartShell', 'AutoRestartShellAbsent', 'SetupPending') {
            $rv = Get-CxRegEntryRaw -Hive 'SOFTWARE' -Key 'plugin-launcher\rust-explorer' -Name $vn
            if ($rv.existed) {
                Remove-CxRegEntryRaw -Hive 'SOFTWARE' -Key 'plugin-launcher\rust-explorer' -Name $vn
                Write-CxLog "winrust stale snapshot cleanup: $vn"
            }
        }
    }
    Copy-CxWinRustConfig
    $winArgs = @('install') + $plugins + @('--yes', '--lang', 'ru')
    $p = Start-Process -FilePath $exe -ArgumentList $winArgs -PassThru -WindowStyle Hidden
    [void]$p.WaitForExit(600000)
    Write-CxLog ("winrust install exit={0} plugins={1} [{2}]" -f $p.ExitCode, ($plugins -join ','), $Module)
    Copy-CxWinRustConfig
    # WinRust creates the updater task after every install; CoreX owns it (delete it immediately).
    Remove-CxTaskRaw -Path '\WinRust-update'
    foreach ($task in 'topbar', 'rs-overlay') {
        [void](Invoke-CxNative -File "$env:SystemRoot\System32\schtasks.exe" -Arguments @('/run', '/tn', $task))
    }
    $shortcuts = Join-Path $script:Cx.CoreXRoot 'shell\shortcuts.ps1'
    if (Test-Path -LiteralPath $shortcuts) {
        [void](Invoke-CxNative -File "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $shortcuts))
    }
    if ($p.ExitCode -ne 0) { throw "WinRust install failed with exit $($p.ExitCode)" }
    if ($ExplorerPlugin -eq 'rust-explorer' -and -not (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'rust-explorer\rust-explorer.exe'))) {
        throw 'WinRust install did not produce rust-explorer.exe'
    }
    Restore-CxTrimOwnership -Module $Module
}

function Invoke-CxWinRustRemove {
    param([string[]]$Plugins, [string]$Module)
    $plugins = @($Plugins)
    $installedBefore = @()
    foreach ($p in $plugins) { if (Test-CxWinRustPluginInstalled -Plugin $p) { $installedBefore += $p } }
    if ($installedBefore.Count -eq 0) { Write-CxLog "no winrust plugins to remove [$Module]"; return }
    Add-CxChange @{ kind = 'winrust'; action = 'remove'; plugins = @($installedBefore); module = $Module }
    if ($script:Cx.Mode -eq 'Fake') {
        $script:Cx.Fake.winrust.installedPlugins = @(@($script:Cx.Fake.winrust.installedPlugins) | Where-Object { $installedBefore -notcontains $_ })
        $script:Cx.FakeDirty = $true
        return
    }
    $exe = Get-CxWinRustExe
    if ($exe) {
        foreach ($p in $installedBefore) {
            $proc = Start-Process -FilePath $exe -ArgumentList @('uninstall', $p) -PassThru -WindowStyle Hidden
            [void]$proc.WaitForExit(300000)
            Write-CxLog ("winrust uninstall {0} exit={1} [{2}]" -f $p, $proc.ExitCode, $Module)
        }
    }
    Remove-CxTaskRaw -Path '\WinRust-update'
    Restore-CxTrimOwnership -Module $Module
}

function Invoke-CxWinRustShell {
    param([string]$Action, [string]$Module)
    $hkcuKey = 'Software\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $hkcuBefore = Get-CxRegEntryRaw -Hive 'HKCU' -Key $hkcuKey -Name 'Shell'
    if ($Action -eq 'enable') {
        Add-CxChange @{ kind = 'shell'; module = $Module; hkcuBefore = $hkcuBefore }
        if ($script:Cx.Mode -eq 'Fake') {
            Set-CxRegEntryRaw -Hive 'HKCU' -Key $hkcuKey -Name 'Shell' -Type 'sz' -Value '"C:\Program Files\rust-explorer\rs-shell.exe"'
            return
        }
        $rs = Get-CxShellBinary
        if ($rs) { [void](Invoke-CxNative -File $rs -Arguments @('--enable')) }
        else { Add-CxWarning 'rs-shell.exe not found: cannot enable WinRust shell' }
    } elseif ($Action -eq 'disable') {
        Add-CxChange @{ kind = 'shell'; module = $Module; hkcuBefore = $hkcuBefore }
        if ($script:Cx.Mode -eq 'Fake') {
            if ($hkcuBefore.existed) { Remove-CxRegEntryRaw -Hive 'HKCU' -Key $hkcuKey -Name 'Shell' }
            return
        }
        $rs = Get-CxShellBinary
        if ($rs) { [void](Invoke-CxNative -File $rs -Arguments @('--disable')) }
        if ($hkcuBefore.existed -and ([string]$hkcuBefore.value) -match 'rs-shell') {
            Remove-CxRegEntryRaw -Hive 'HKCU' -Key $hkcuKey -Name 'Shell'
        }
    } else {
        throw "unknown winrust_shell action: $Action"
    }
    Write-CxLog "winrust_shell $Action [$Module]"
}

function Invoke-CxShellExplorer {
    param([int]$AutoRestartShell, [bool]$StartExplorer, [string]$Module)
    $winlogon = 'Microsoft\Windows NT\CurrentVersion\Winlogon'
    Set-CxRegChange -Hive 'SOFTWARE' -Key $winlogon -Name 'Shell' -Type 'sz' -Value 'explorer.exe' -Module $Module
    Set-CxRegChange -Hive 'SOFTWARE' -Key $winlogon -Name 'AutoRestartShell' -Type 'dword' -Value $AutoRestartShell -Module $Module
    $hkcuKey = 'Software\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $hkcu = Get-CxRegEntryRaw -Hive 'HKCU' -Key $hkcuKey -Name 'Shell'
    if ($hkcu.existed) { Remove-CxRegChange -Hive 'HKCU' -Key $hkcuKey -Name 'Shell' -Module $Module }
    if ($StartExplorer -and $script:Cx.Mode -ne 'Fake') {
        $running = @(Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)
        if ($running.Count -eq 0) { try { Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') } catch { } }
    }
    Write-CxLog "shell_explorer AutoRestartShell=$AutoRestartShell [$Module]"
}

# ---------------- TI helper ----------------

function Invoke-CxTiExec {
    param([string]$Exe, [string[]]$Arguments)
    $ti = Join-Path $script:Cx.CoreXRoot 'bin\corex-ti.exe'
    if (-not (Test-Path -LiteralPath $ti)) { return $null }
    $all = @('--', $Exe) + $Arguments
    if ($script:Cx.TiVerbose) { Write-CxLog ("corex-ti " + ($all -join ' ')) }
    $r = Invoke-CxNative -File $ti -Arguments $all
    if ($r.Code -ne 0) {
        Write-CxLog ("corex-ti failed exit={0}: {1}" -f $r.Code, $r.Output)
        return $null
    }
    return @{ Code = $r.Code; Output = $r.Output }
}

function Invoke-CxTiCommand {
    param([string[]]$Arguments)
    $exe = Join-Path $env:SystemRoot 'System32\reg.exe'
    return ($null -ne (Invoke-CxTiExec -Exe $exe -Arguments $Arguments))
}

function Invoke-CxTiRegSet {
    param([string]$Hive, [string]$Key, [string]$Name, [string]$Type, $Value)
    $root = if ($Hive -eq 'SYSTEM') { 'HKLM\SYSTEM\' } elseif ($Hive -eq 'SOFTWARE') { 'HKLM\SOFTWARE\' } else { return $false }
    $full = $root + $Key
    $t = switch ($Type) { 'dword' { 'REG_DWORD' } 'sz' { 'REG_SZ' } 'multi_sz' { 'REG_MULTI_SZ' } default { return $false } }
    $v = [string]$Value
    if ($Type -eq 'multi_sz') { $v = (@($Value) -join '\0') }
    return (Invoke-CxTiCommand -Arguments @('add', $full, '/v', $Name, '/t', $t, '/d', $v, '/f'))
}

function Invoke-CxTiRegDelete {
    param([string]$Hive, [string]$Key, [string]$Name)
    $root = if ($Hive -eq 'SYSTEM') { 'HKLM\SYSTEM\' } elseif ($Hive -eq 'SOFTWARE') { 'HKLM\SOFTWARE\' } else { return $false }
    $full = $root + $Key
    return (Invoke-CxTiCommand -Arguments @('delete', $full, '/v', $Name, '/f'))
}

# ---------------- baseline ----------------

function New-CxList { return ,(New-Object System.Collections.ArrayList) }

function New-CxBaselineObject {
    return @{
        schema = 'corex/baseline-online.v1'
        createdAtUnix = [long][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        activeControlSet = (Get-CxActiveControlSet)
        offlineBaselineImported = $false
        registry = New-CxList
        services = New-CxList
        tasks = New-CxList
        files = New-CxList
        hosts = New-CxList
        firewalls = New-CxList
        features = New-CxList
        appx = New-CxList
        winrust = New-CxList
        notes = New-CxList
    }
}

function Import-CxOfflineBaseline {
    param([hashtable]$Baseline)
    if ($Baseline.offlineBaselineImported) { return }
    $Baseline.offlineBaselineImported = $true
    if (-not (Test-Path -LiteralPath $script:Cx.OfflineBaselinePath)) { return }
    $off = Get-Content -LiteralPath $script:Cx.OfflineBaselinePath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($off.schema -ne 'corex/baseline-offline.v1') { throw "unsupported offline baseline schema: $($off.schema)" }
    foreach ($r in @($off.registry)) {
        $val = $null
        if ($r.existed -and $null -ne $r.value) { $val = @{ type = [string]$r.value.type; value = $r.value.value } }
        [void]$Baseline.registry.Add(@{ hive = [string]$r.hive; key = [string]$r.key; name = [string]$r.name; existed = [bool]$r.existed; type = if ($val) { $val.type } else { '' }; value = if ($val) { $val.value } else { $null }; origin = 'offline' })
    }
    foreach ($s in @($off.services)) {
        [void]$Baseline.services.Add(@{ name = [string]$s.name; baseName = [string]$s.baseName; template = [bool]$s.template; existed = [bool]$s.existed; start = $s.start; origin = 'offline' })
    }
    $Baseline.notes = New-CxList
}

function Get-CxBaseline {
    param([switch]$CreateIfMissing)
    if (Test-Path -LiteralPath $script:Cx.BaselinePath) {
        $raw = Get-Content -LiteralPath $script:Cx.BaselinePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $b = ConvertTo-CxPlain $raw
        foreach ($k in 'registry', 'services', 'tasks', 'files', 'hosts', 'firewalls', 'features', 'appx', 'winrust', 'notes') {
            if ($null -eq $b[$k]) { $b[$k] = New-Object System.Collections.ArrayList }
        }
        Import-CxOfflineBaseline -Baseline $b
        return $b
    }
    if (-not $CreateIfMissing) { return $null }
    $b = New-CxBaselineObject
    Import-CxOfflineBaseline -Baseline $b
    return $b
}

function Save-CxBaseline {
    param([hashtable]$Baseline)
    Write-CxJsonAtomic -Path $script:Cx.BaselinePath -Object $Baseline
}

function Find-CxBaselineRegistry {
    param([hashtable]$Baseline, [string]$Hive, [string]$Key, [string]$Name)
    $rk = Resolve-CxKey -Key $Key
    foreach ($r in $Baseline.registry) {
        if ($r.hive -eq $Hive -and $r.key -ieq $rk -and $r.name -ieq $Name) { return $r }
    }
    return $null
}

function Add-CxBaselineRegistry {
    param([hashtable]$Baseline, [string]$Hive, [string]$Key, [string]$Name)
    $rk = Resolve-CxKey -Key $Key
    if ($null -ne (Find-CxBaselineRegistry -Baseline $Baseline -Hive $Hive -Key $rk -Name $Name)) { return $false }
    $cur = Get-CxRegEntryRaw -Hive $Hive -Key $rk -Name $Name
    [void]$Baseline.registry.Add(@{ hive = $Hive; key = $rk; name = $Name; existed = [bool]$cur.existed; type = if ($cur.existed) { $cur.type } else { '' }; value = if ($cur.existed) { $cur.value } else { $null }; origin = 'online' })
    return $true
}

function Find-CxBaselineService {
    param([hashtable]$Baseline, [string]$Name, [bool]$Template = $false, [switch]$ByBase)
    $out = @()
    $pattern = '^' + [regex]::Escape($Name) + '_[0-9a-fA-F]{4,12}$'
    foreach ($s in $Baseline.services) {
        if ($ByBase) {
            if ($s.baseName -ieq $Name -and [bool]$s.template -eq $Template) { $out += $s }
        } else {
            if ($s.name -ieq $Name) { $out += $s; continue }
            if ($Template -and $s.name -match $pattern) { $out += $s }
        }
    }
    return @($out)
}

function Add-CxBaselineService {
    param([hashtable]$Baseline, [string]$Name, [bool]$Template)
    $keys = @(Get-CxServiceLeafKeys -BaseName $Name -Template $Template)
    if ($keys.Count -eq 0) {
        $exists = $false
        foreach ($s in $Baseline.services) { if ($s.name -ieq $Name -and [bool]$s.existed -eq $false) { $exists = $true } }
        if (-not $exists) {
            [void]$Baseline.services.Add(@{ name = $Name; baseName = $Name; template = [bool]$Template; existed = $false; start = $null; origin = 'online' })
            return $true
        }
        return $false
    }
    $added = $false
    foreach ($leaf in $keys) {
        $have = $false
        foreach ($s in $Baseline.services) { if ($s.name -ieq $leaf) { $have = $true } }
        if ($have) { continue }
        $st = Get-CxRegEntryRaw -Hive 'SYSTEM' -Key ((Get-CxActiveControlSet) + '\Services\' + $leaf) -Name 'Start'
        $start = $null
        if ($st.existed -and $st.type -eq 'dword') { $start = [int]$st.value }
        [void]$Baseline.services.Add(@{ name = $leaf; baseName = $Name; template = [bool]$Template; existed = $true; start = $start; origin = 'online' })
        $added = $true
    }
    return $added
}

function Add-CxBaselineTask {
    param([hashtable]$Baseline, [string]$Path)
    foreach ($t in $Baseline.tasks) { if ($t.path -ieq $Path) { return $false } }
    $cur = Get-CxTaskRaw -Path $Path
    $xmlFile = $null
    if ($cur.existed -and $script:Cx.Mode -eq 'Live') {
        if (-not (Test-Path -LiteralPath $script:Cx.BaselineDir)) { [void](New-Item -ItemType Directory -Path $script:Cx.BaselineDir -Force) }
        $xmlFile = Join-Path $script:Cx.BaselineDir (($Path.Trim('\') -replace '[^A-Za-z0-9._-]', '_') + '.xml')
        [System.IO.File]::WriteAllText($xmlFile, [string]$cur.xml, (New-Object System.Text.UTF8Encoding($false)))
    }
    [void]$Baseline.tasks.Add(@{ path = $Path; existed = [bool]$cur.existed; enabled = [bool]$cur.enabled; xmlFile = $xmlFile; origin = 'online' })
    return $true
}

function Find-CxBaselineTask {
    param([hashtable]$Baseline, [string]$Path)
    foreach ($t in $Baseline.tasks) { if ($t.path -ieq $Path) { return $t } }
    return $null
}

function Add-CxBaselineFile {
    param([hashtable]$Baseline, [string]$Path, [string]$Kind = 'file')
    foreach ($f in $Baseline.files) { if ($f.path -ieq $Path) { return $false } }
    $exists = Test-CxPathExists -Path $Path
    [void]$Baseline.files.Add(@{ path = $Path; kind = $Kind; existed = [bool]$exists; origin = 'online' })
    return $true
}

function Find-CxBaselineFile {
    param([hashtable]$Baseline, [string]$Path)
    foreach ($f in $Baseline.files) { if ($f.path -ieq $Path) { return $f } }
    return $null
}

function Add-CxBaselineHosts {
    param([hashtable]$Baseline)
    foreach ($h in $Baseline.hosts) { return $false }
    if (-not (Test-Path -LiteralPath $script:Cx.BaselineDir)) { [void](New-Item -ItemType Directory -Path $script:Cx.BaselineDir -Force) }
    $file = Join-Path $script:Cx.BaselineDir 'hosts.orig'
    [System.IO.File]::WriteAllText($file, (Read-CxHosts), (New-Object System.Text.UTF8Encoding($false)))
    [void]$Baseline.hosts.Add(@{ file = $file; origin = 'online' })
    return $true
}

function Add-CxBaselineFirewall {
    param([hashtable]$Baseline, [string]$Rule, [string]$Service)
    foreach ($f in $Baseline.firewalls) { if ($f.rule -ieq $Rule) { return $false } }
    $exists = Get-CxFirewallRuleExists -Rule $Rule
    [void]$Baseline.firewalls.Add(@{ rule = $Rule; service = $Service; existed = [bool]$exists; origin = 'online' })
    return $true
}

function Add-CxBaselineFeature {
    param([hashtable]$Baseline, [string]$Name)
    foreach ($f in $Baseline.features) { if ($f.name -ieq $Name) { return $false } }
    [void]$Baseline.features.Add(@{ name = $Name; state = (Get-CxFeatureState -Name $Name); origin = 'online' })
    return $true
}

function Add-CxBaselineAppx {
    param([hashtable]$Baseline, [string]$Name)
    foreach ($a in $Baseline.appx) { if ($a.name -ieq $Name) { return $false } }
    $present = Get-CxAppxPresentRaw -Name $Name
    [void]$Baseline.appx.Add(@{ name = $Name; present = [bool]$present; origin = 'online' })
    return $true
}

function Add-CxBaselineWinRust {
    param([hashtable]$Baseline, [string]$Plugin)
    foreach ($w in $Baseline.winrust) { if ($w.plugin -ieq $Plugin) { return $false } }
    $installed = Test-CxWinRustPluginInstalled -Plugin $Plugin
    [void]$Baseline.winrust.Add(@{ plugin = $Plugin; installed = [bool]$installed; origin = 'online' })
    return $true
}

function Get-CxOpPhase {
    param($Module, $Op)
    $p = Get-CxProp $Op 'phase'
    if ($p) { return [string]$p }
    return [string]$Module.phase
}

function Register-CxBaselineForCatalog {
    param([hashtable]$Baseline, $Catalog)
    $added = 0
    $shellWinlogon = 'Microsoft\Windows NT\CurrentVersion\Winlogon'
    $hkcuWinlogon = 'Software\Microsoft\Windows NT\CurrentVersion\Winlogon'
    foreach ($m in $Catalog.Modules) {
        foreach ($op in @($m.remove) + @($m.restore)) {
            $phase = Get-CxOpPhase -Module $m -Op $op
            if ($script:Cx.Phases -notcontains $phase) { continue }
            switch ([string]$op.op) {
                'registry_set' { if (Add-CxBaselineRegistry -Baseline $Baseline -Hive ([string]$op.hive) -Key ([string]$op.key) -Name ([string]$op.name)) { $added++ } }
                'registry_delete' { if (Add-CxBaselineRegistry -Baseline $Baseline -Hive ([string]$op.hive) -Key ([string]$op.key) -Name ([string]$op.name)) { $added++ } }
                'registry_restore_baseline' { if (Add-CxBaselineRegistry -Baseline $Baseline -Hive ([string]$op.hive) -Key ([string]$op.key) -Name ([string]$op.name)) { $added++ } }
                'service_start_set' { if (Add-CxBaselineService -Baseline $Baseline -Name ([string]$op.name) -Template ([bool](Get-CxProp $op 'template' $false))) { $added++ } }
                'service_restore_baseline' { if (Add-CxBaselineService -Baseline $Baseline -Name ([string]$op.name) -Template ([bool](Get-CxProp $op 'template' $false))) { $added++ } }
                'task_disable' { if (Add-CxBaselineTask -Baseline $Baseline -Path ([string]$op.path)) { $added++ } }
                'task_restore_baseline' { if (Add-CxBaselineTask -Baseline $Baseline -Path ([string]$op.path)) { $added++ } }
                'hosts_block' { if (Add-CxBaselineHosts -Baseline $Baseline) { $added++ } }
                'hosts_unblock' { if (Add-CxBaselineHosts -Baseline $Baseline) { $added++ } }
                'firewall_block' { if (Add-CxBaselineFirewall -Baseline $Baseline -Rule ([string]$op.rule) -Service ([string]$op.service)) { $added++ } }
                'firewall_unblock' { if (Add-CxBaselineFirewall -Baseline $Baseline -Rule ([string]$op.rule) -Service '') { $added++ } }
                'feature_disable' { if (Add-CxBaselineFeature -Baseline $Baseline -Name ([string]$op.name)) { $added++ } }
                'feature_enable' { if (Add-CxBaselineFeature -Baseline $Baseline -Name ([string]$op.name)) { $added++ } }
                'appx_remove' { foreach ($n in @($op.names)) { if (Add-CxBaselineAppx -Baseline $Baseline -Name ([string]$n)) { $added++ } } }
                'appx_restore_vault' { foreach ($n in @($op.names)) { if (Add-CxBaselineAppx -Baseline $Baseline -Name ([string]$n)) { $added++ } } }
                'onedrive_uninstall' { if (Add-CxBaselineFile -Baseline $Baseline -Path (Join-Path $env:ProgramFiles 'Microsoft OneDrive\OneDrive.exe')) { $added++ } }
                'onedrive_restore_vault' { if (Add-CxBaselineFile -Baseline $Baseline -Path (Join-Path $env:ProgramFiles 'Microsoft OneDrive\OneDrive.exe')) { $added++ } }
                'edge_quarantine' {
                    foreach ($d in @($op.dirs)) { if (Add-CxBaselineFile -Baseline $Baseline -Path ([string]$d) -Kind 'dir') { $added++ } }
                    if (Add-CxBaselineFile -Baseline $Baseline -Path (Join-Path $env:PUBLIC 'Desktop\Microsoft Edge.lnk')) { $added++ }
                    if (Add-CxBaselineFile -Baseline $Baseline -Path (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk')) { $added++ }
                }
                'edge_restore' {
                    foreach ($d in @($op.dirs)) { if (Add-CxBaselineFile -Baseline $Baseline -Path ([string]$d) -Kind 'dir') { $added++ } }
                    if (Add-CxBaselineFile -Baseline $Baseline -Path (Join-Path $env:PUBLIC 'Desktop\Microsoft Edge.lnk')) { $added++ }
                    if (Add-CxBaselineFile -Baseline $Baseline -Path (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk')) { $added++ }
                }
                'hibernate_off' { if (Add-CxBaselineFile -Baseline $Baseline -Path (Join-Path $env:SystemDrive 'hiberfil.sys')) { $added++ } }
                'hibernate_on' { if (Add-CxBaselineFile -Baseline $Baseline -Path (Join-Path $env:SystemDrive 'hiberfil.sys')) { $added++ } }
                'winrust_install' {
                    foreach ($p in @($op.plugins)) { if (Add-CxBaselineWinRust -Baseline $Baseline -Plugin ([string]$p)) { $added++ } }
                    if (Get-CxProp $op 'explorer_plugin') { if (Add-CxBaselineWinRust -Baseline $Baseline -Plugin ([string]$op.explorer_plugin)) { $added++ } }
                }
                'winrust_remove' { foreach ($p in @($op.plugins)) { if (Add-CxBaselineWinRust -Baseline $Baseline -Plugin ([string]$p)) { $added++ } } }
                'winrust_shell' {
                    if (Add-CxBaselineRegistry -Baseline $Baseline -Hive 'HKCU' -Key $hkcuWinlogon -Name 'Shell') { $added++ }
                    if (Add-CxBaselineRegistry -Baseline $Baseline -Hive 'SOFTWARE' -Key $shellWinlogon -Name 'Shell') { $added++ }
                    if (Add-CxBaselineRegistry -Baseline $Baseline -Hive 'SOFTWARE' -Key $shellWinlogon -Name 'AutoRestartShell') { $added++ }
                }
                'shell_explorer' {
                    if (Add-CxBaselineRegistry -Baseline $Baseline -Hive 'HKCU' -Key $hkcuWinlogon -Name 'Shell') { $added++ }
                    if (Add-CxBaselineRegistry -Baseline $Baseline -Hive 'SOFTWARE' -Key $shellWinlogon -Name 'Shell') { $added++ }
                    if (Add-CxBaselineRegistry -Baseline $Baseline -Hive 'SOFTWARE' -Key $shellWinlogon -Name 'AutoRestartShell') { $added++ }
                }
                'winlogon_shell' {
                    if (Add-CxBaselineRegistry -Baseline $Baseline -Hive 'HKCU' -Key $hkcuWinlogon -Name 'Shell') { $added++ }
                    if (Add-CxBaselineRegistry -Baseline $Baseline -Hive 'SOFTWARE' -Key $shellWinlogon -Name 'Shell') { $added++ }
                    if (Add-CxBaselineRegistry -Baseline $Baseline -Hive 'SOFTWARE' -Key $shellWinlogon -Name 'AutoRestartShell') { $added++ }
                }
            }
        }
    }
    return $added
}

function Get-CxOfflineBaselineRegistryValue {
    param($Baseline, [string]$Hive, [string]$Key, [string]$Name)
    return Find-CxBaselineRegistry -Baseline $Baseline -Hive $Hive -Key $Key -Name $Name
}

# ---------------- catalog verify conditions ----------------

function Compare-CxValueEquals {
    param($Current, $Expected)
    $expType = ''
    $expVal = $Expected
    if ($Expected -is [int] -or $Expected -is [long]) { $expType = 'dword'; $expVal = [int]$Expected }
    elseif ($Expected -is [string]) { $expType = 'sz'; $expVal = [string]$Expected }
    elseif ($Expected -is [System.Collections.IEnumerable]) { $expType = 'multi_sz'; $expVal = @($Expected | ForEach-Object { [string]$_ }) }
    elseif ($null -eq $Expected) { return (-not $Current.existed) }
    else { $expType = 'sz'; $expVal = [string]$Expected }
    if (-not $Current.existed) { return $false }
    if ($Current.type -ne $expType) { return $false }
    if ($expType -eq 'multi_sz') {
        $a = @($Current.value | ForEach-Object { [string]$_ }) -join '|'
        $b = @($expVal) -join '|'
        return ($a -eq $b)
    }
    return ([string]$Current.value -eq [string]$expVal)
}

function Test-CxCondition {
    param($Condition, $Catalog, [hashtable]$Baseline)
    $op = [string]$Condition.op
    switch ($op) {
        'registry_get' {
            $cur = Get-CxRegEntry -Hive ([string]$Condition.hive) -Key ([string]$Condition.key) -Name ([string]$Condition.name)
            $any = $false; $ok = $true
            if ($null -ne (Get-CxProp $Condition 'absent')) { $any = $true; $a = [bool]$Condition.absent; $ok = $ok -and (($cur.existed) -eq (-not $a)) }
            if ($null -ne (Get-CxProp $Condition 'equals')) { $any = $true; $ok = $ok -and (Compare-CxValueEquals -Current $cur -Expected $Condition.equals) }
            if ($null -ne (Get-CxProp $Condition 'not_equals')) { $any = $true; $ok = $ok -and (-not (Compare-CxValueEquals -Current $cur -Expected $Condition.not_equals)) }
            if (-not $any) { throw "registry_get $($Condition.name) has no predicate" }
            return [bool]$ok
        }
        'service_start_get' {
            $template = [bool](Get-CxProp $Condition 'template' $false)
            $keys = @(Get-CxServiceLeafKeys -BaseName ([string]$Condition.name) -Template $template)
            $starts = @()
            foreach ($leaf in $keys) {
                $st = Get-CxRegEntryRaw -Hive 'SYSTEM' -Key ((Get-CxActiveControlSet) + '\Services\' + $leaf) -Name 'Start'
                if ($st.existed -and $st.type -eq 'dword') { $starts += [int]$st.value } else { $starts += $null }
            }
            $any = $false; $ok = $true
            if ($null -ne (Get-CxProp $Condition 'equals')) {
                $any = $true
                $eq = [int]$Condition.equals
                if ($starts.Count -eq 0) { $ok = $true } else { $ok = $ok -and (@($starts | Where-Object { $_ -ne $eq }).Count -eq 0) }
            }
            if ($null -ne (Get-CxProp $Condition 'not_equals')) {
                $any = $true
                $ne = [int]$Condition.not_equals
                if ($starts.Count -gt 0) { $ok = $ok -and (@($starts | Where-Object { $_ -eq $ne }).Count -eq 0) }
            }
            if (-not $any) { throw "service_start_get $($Condition.name) has no predicate" }
            return [bool]$ok
        }
        'baseline_equals' {
            $entry = Find-CxBaselineRegistry -Baseline $Baseline -Hive ([string]$Condition.hive) -Key ([string]$Condition.key) -Name ([string]$Condition.name)
            if ($null -eq $entry) { throw "baseline has no entry for $($Condition.hive)\$($Condition.key)\$($Condition.name)" }
            $cur = Get-CxRegEntry -Hive ([string]$Condition.hive) -Key ([string]$Condition.key) -Name ([string]$Condition.name)
            $exp = @{ existed = [bool]$entry.existed; type = [string]$entry.type; value = $entry.value }
            if (-not $entry.existed) { return (-not $cur.existed) }
            return (Compare-CxValueEquals -Current $cur -Expected $entry.value) -and ($cur.type -eq $entry.type)
        }
        'service_baseline_equals' {
            $template = [bool](Get-CxProp $Condition 'template' $false)
            $entries = @(Find-CxBaselineService -Baseline $Baseline -Name ([string]$Condition.name) -Template $template -ByBase)
            if ($entries.Count -eq 0) { return $false }
            foreach ($e in $entries) {
                if (-not $e.existed) {
                    $keys = @(Get-CxServiceLeafKeys -BaseName ([string]$Condition.name) -Template $template)
                    if ($keys.Count -gt 0) { return $false }
                    continue
                }
                $st = Get-CxRegEntryRaw -Hive 'SYSTEM' -Key ((Get-CxActiveControlSet) + '\Services\' + $e.name) -Name 'Start'
                if ($null -eq $e.start) { if ($st.existed) { return $false } }
                elseif (-not ($st.existed -and $st.type -eq 'dword' -and [int]$st.value -eq [int]$e.start)) { return $false }
            }
            return $true
        }
        'appx_get' { return ((Get-CxAppxPresentRaw -Name ([string]$Condition.name)) -eq [bool]$Condition.present) }
        'feature_get' {
            $state = Get-CxFeatureState -Name ([string]$Condition.name)
            $isEnabled = ($state -eq 'Enabled' -or $state -eq 'EnablePending')
            return ($isEnabled -eq [bool]$Condition.enabled)
        }
        'path_exists' { return ((Test-CxPathExists -Path ([string]$Condition.path)) -eq [bool]$Condition.exists) }
        'task_enabled' {
            $t = Get-CxTaskRaw -Path ([string]$Condition.path)
            if (-not $t.existed) { return $true }
            return ($t.enabled -eq [bool]$Condition.enabled)
        }
        'shell_get' { return ((Get-CxCurrentShellMode) -eq [string]$Condition.mode) }
    }
    throw "unsupported condition op: $op"
}

# ---------------- op execution ----------------

function Invoke-CxOp {
    param($Module, $OperationObj, $Catalog, [hashtable]$Baseline)
    $mid = [string]$Module.id
    $opName = [string]$OperationObj.op
    switch ($opName) {
        'registry_set' {
            Set-CxRegChange -Hive ([string]$OperationObj.hive) -Key ([string]$OperationObj.key) -Name ([string]$OperationObj.name) -Type ([string]$OperationObj.type) -Value $OperationObj.value -Module $mid -Raw
        }
        'registry_delete' {
            Remove-CxRegChange -Hive ([string]$OperationObj.hive) -Key ([string]$OperationObj.key) -Name ([string]$OperationObj.name) -Module $mid
        }
        'registry_restore_baseline' {
            $e = Find-CxBaselineRegistry -Baseline $Baseline -Hive ([string]$OperationObj.hive) -Key ([string]$OperationObj.key) -Name ([string]$OperationObj.name)
            if ($null -eq $e) { throw "no baseline registry entry for $($OperationObj.hive)\$($OperationObj.key)\$($OperationObj.name)" }
            if ($e.existed) { Set-CxRegChange -Hive ([string]$OperationObj.hive) -Key ([string]$OperationObj.key) -Name ([string]$OperationObj.name) -Type ([string]$e.type) -Value $e.value -Module $mid }
            else { Remove-CxRegChange -Hive ([string]$OperationObj.hive) -Key ([string]$OperationObj.key) -Name ([string]$OperationObj.name) -Module $mid }
        }
        'service_start_set' {
            $template = [bool](Get-CxProp $OperationObj 'template' $false)
            $keys = @(Get-CxServiceLeafKeys -BaseName ([string]$OperationObj.name) -Template $template)
            if ($keys.Count -eq 0) { Add-CxWarning "service not found: $($OperationObj.name) [$mid]"; return }
            foreach ($leaf in $keys) {
                Set-CxRegChange -Hive 'SYSTEM' -Key ((Get-CxActiveControlSet) + '\Services\' + $leaf) -Name 'Start' -Type 'dword' -Value ([int]$OperationObj.start) -Module $mid -Raw
            }
        }
        'service_restore_baseline' {
            $template = [bool](Get-CxProp $OperationObj 'template' $false)
            $entries = @(Find-CxBaselineService -Baseline $Baseline -Name ([string]$OperationObj.name) -Template $template -ByBase)
            if ($entries.Count -eq 0) { Add-CxWarning "no baseline service entries for $($OperationObj.name) [$mid]"; return }
            foreach ($e in $entries) {
                if (-not $e.existed) { continue }
                $key = (Get-CxActiveControlSet) + '\Services\' + $e.name
                if ($null -ne $e.start) { Set-CxRegChange -Hive 'SYSTEM' -Key $key -Name 'Start' -Type 'dword' -Value ([int]$e.start) -Module $mid }
                else { Remove-CxRegChange -Hive 'SYSTEM' -Key $key -Name 'Start' -Module $mid }
            }
        }
        'task_disable' { Set-CxTaskDisabled -Path ([string]$OperationObj.path) -Module $mid }
        'task_restore_baseline' { Restore-CxTaskBaseline -Path ([string]$OperationObj.path) -Module $mid -Baseline $Baseline }
        'hosts_block' { Set-CxHostsBlock -Marker ([string]$OperationObj.marker) -Domains ([string[]]@($OperationObj.domains)) -Module $mid }
        'hosts_unblock' { Remove-CxHostsMarker -Marker ([string]$OperationObj.marker) -Module $mid }
        'firewall_block' { Set-CxFirewallBlock -Rule ([string]$OperationObj.rule) -Service ([string]$OperationObj.service) -Module $mid }
        'firewall_unblock' { Remove-CxFirewallBlock -Rule ([string]$OperationObj.rule) -Module $mid }
        'feature_disable' { Set-CxFeatureChange -Name ([string]$OperationObj.name) -Enabled $false -Module $mid }
        'feature_enable' { Set-CxFeatureChange -Name ([string]$OperationObj.name) -Enabled $true -Module $mid }
        'appx_remove' { foreach ($n in @($OperationObj.names)) { Set-CxAppxChange -Name ([string]$n) -Present $false -Module $mid } }
        'appx_restore_vault' { foreach ($n in @($OperationObj.names)) { Set-CxAppxChange -Name ([string]$n) -Present $true -Module $mid } }
        'onedrive_uninstall' { Invoke-CxOneDriveChange -Present $false -Module $mid }
        'onedrive_restore_vault' { Invoke-CxOneDriveChange -Present $true -Module $mid }
        'msi_uninstall' { Invoke-CxMsiChange -Name ([string]$OperationObj.name) -Install $false -Module $mid }
        'msi_install_vault' {
            $file = [string]$OperationObj.file
            $base = [System.IO.Path]::GetFileNameWithoutExtension($file)
            Invoke-CxMsiChange -Name $base -Install $true -Module $mid
        }
        'edge_quarantine' { Invoke-CxEdgeDirection -Catalog $Catalog -ToQuarantine $true -Module $mid }
        'edge_restore' { Invoke-CxEdgeDirection -Catalog $Catalog -ToQuarantine $false -Module $mid }
        'hibernate_off' { Invoke-CxHibernateChange -Enable $false -Module $mid }
        'hibernate_on' { Invoke-CxHibernateChange -Enable $true -Module $mid }
        'winrust_install' {
            Invoke-CxWinRustInstall -Plugins ([string[]]@($OperationObj.plugins)) -ExplorerPlugin ([string](Get-CxProp $OperationObj 'explorer_plugin' '')) -Exclude ([string[]]@($OperationObj.exclude)) -Module $mid
        }
        'winrust_remove' { Invoke-CxWinRustRemove -Plugins ([string[]]@($OperationObj.plugins)) -Module $mid }
        'winrust_shell' { Invoke-CxWinRustShell -Action ([string]$OperationObj.action) -Module $mid }
        'shell_explorer' { Invoke-CxShellExplorer -AutoRestartShell ([int](Get-CxProp $OperationObj 'auto_restart_shell' 0)) -StartExplorer ([bool](Get-CxProp $OperationObj 'start_explorer' $false)) -Module $mid }
        default { throw "unsupported op: $op [$mid]" }
    }
}

function Invoke-CxHibernateChange {
    param([bool]$Enable, [string]$Module)
    $path = Join-Path $env:SystemDrive 'hiberfil.sys'
    $before = Test-CxPathExists -Path $path
    if ($before -eq $Enable) { return }
    Add-CxChange @{ kind = 'hibernate'; module = $Module; before = [bool]$before }
    if ($script:Cx.Mode -eq 'Fake') { $script:Cx.Fake.files[$path] = $Enable; $script:Cx.FakeDirty = $true; return }
    $mode = if ($Enable) { 'on' } else { 'off' }
    [void](Invoke-CxNative -File "$env:SystemRoot\System32\powercfg.exe" -Arguments @('/hibernate', $mode))
    Write-CxLog ("hibernate enable={0} [{1}]" -f $Enable, $Module)
}

# ---------------- undo primitives ----------------

function Invoke-CxUndoChange {
    param([hashtable]$Change, [switch]$NoRecord)
    switch ($Change.kind) {
        'registry' {
            $b = $Change.before
            $useTi = ($script:Cx.Mode -eq 'Live' -and $script:Cx.UseTi -and $script:Cx.TiPath -and ([string]$Change.module -eq 'defender') -and $Change.hive -ne 'HKCU')
            if ($b.existed) {
                if ($useTi) { [void](Invoke-CxTiRegSet -Hive $Change.hive -Key $Change.key -Name $Change.name -Type $b.type -Value $b.value) }
                else { Set-CxRegEntryRaw -Hive $Change.hive -Key $Change.key -Name $Change.name -Type $b.type -Value $b.value }
            } else {
                if ($useTi) { [void](Invoke-CxTiRegDelete -Hive $Change.hive -Key $Change.key -Name $Change.name) }
                else { Remove-CxRegEntryRaw -Hive $Change.hive -Key $Change.key -Name $Change.name }
            }
        }
        'task' {
            $b = $Change.before
            Restore-CxTaskRaw -Path $Change.path -BaselineEntry @{ existed = [bool]$b.existed; enabled = [bool]$b.enabled; xmlFile = $Change.beforeXml }
        }
        'hosts' {
            if ($Change.beforeFile -and (Test-Path -LiteralPath $Change.beforeFile)) {
                $content = [System.IO.File]::ReadAllText($Change.beforeFile)
                Write-CxHostsRaw -Text $content
            }
        }
        'firewall' {
            if ($Change.beforeExisted) { Add-CxFirewallRule -Rule $Change.rule -Service ([string]$Change.service) }
            else { Remove-CxFirewallRule -Rule $Change.rule }
        }
        'feature' {
            $enabled = ([string]$Change.before -eq 'Enabled' -or [string]$Change.before -eq 'EnablePending')
            Set-CxFeatureStateRaw -Name $Change.name -Enabled $enabled
        }
        'appx' {
            if ([bool]$Change.beforePresent) { Install-CxAppxRaw -Name $Change.name } else { Remove-CxAppxRaw -Name $Change.name }
        }
        'move' {
            # beforeExists = state of `from` before the logged operation
            if ($script:Cx.Mode -eq 'Fake') {
                $script:Cx.Fake.files[$Change.from] = [bool]$Change.beforeExists
                $script:Cx.Fake.files[$Change.to] = -not [bool]$Change.beforeExists
                $script:Cx.FakeDirty = $true
                return
            }
            if ($Change.beforeExists) {
                if ((Test-Path -LiteralPath $Change.to) -and -not (Test-Path -LiteralPath $Change.from)) {
                    $dir = Split-Path -Parent $Change.from
                    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
                    Move-Item -LiteralPath $Change.to -Destination $Change.from -Force
                }
            } else {
                if ((Test-Path -LiteralPath $Change.from) -and -not (Test-Path -LiteralPath $Change.to)) {
                    $dir = Split-Path -Parent $Change.to
                    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
                    if ($Change.copyOnly) { Copy-Item -LiteralPath $Change.from -Destination $Change.to -Force; Remove-Item -LiteralPath $Change.from -Force }
                    else { Move-Item -LiteralPath $Change.from -Destination $Change.to -Force }
                }
            }
        }
        'onedrive' { Invoke-CxOneDriveChange -Present ([bool]$Change.beforePresent) -Module ([string]$Change.module) -NoLog }
        'hibernate' { Invoke-CxHibernateChange -Enable ([bool]$Change.before) -Module ([string]$Change.module) }
        'winrust' {
            if ($Change.action -eq 'install') {
                $before = @($Change.installedBefore)
                $toRemove = @(@($Change.plugins) | Where-Object { $before -notcontains $_ })
                if ($toRemove.Count -gt 0) { Invoke-CxWinRustRemove -Plugins $toRemove -Module ([string]$Change.module) }
            } else {
                $toInstall = @(@($Change.plugins) | Where-Object { Test-CxWinRustPluginInstalled -Plugin $_ })
                if ($toInstall.Count -gt 0) {
                    # reinstall the plugins that were installed before the removal
                    $exe = Get-CxWinRustExe
                    if ($script:Cx.Mode -eq 'Fake') {
                        $cur = @($script:Cx.Fake.winrust.installedPlugins)
                        foreach ($p in @($Change.plugins)) { if ($cur -notcontains $p) { $cur += $p } }
                        $script:Cx.Fake.winrust.installedPlugins = @($cur); $script:Cx.FakeDirty = $true
                    }
                }
            }
        }
        'shell' {
            $hkcu = 'Software\Microsoft\Windows NT\CurrentVersion\Winlogon'
            $b = $Change.hkcuBefore
            if ($b.existed) { Set-CxRegEntryRaw -Hive 'HKCU' -Key $hkcu -Name 'Shell' -Type $b.type -Value $b.value }
            else { Remove-CxRegEntryRaw -Hive 'HKCU' -Key $hkcu -Name 'Shell' }
        }
    }
}

function Undo-CxChanges {
    param($Changes)
    $arr = @($Changes)
    for ($i = $arr.Count - 1; $i -ge 0; $i--) {
        try { Invoke-CxUndoChange -Change $arr[$i] } catch { Add-CxWarning ("undo change failed: " + $_.Exception.Message) }
    }
}

# ---------------- plan / apply / restore / verify / undo ----------------

function Get-CxSelectionEnabledSet {
    param($Selection)
    $set = @{}
    foreach ($id in @($Selection.enabled)) { $set[$id] = $true }
    return $set
}

function Test-CxPlanNeedsVault {
    param($Plan, $Catalog)
    foreach ($p in $Plan) {
        $o = [string]$p.op
        if ($o -in @('appx_restore_vault', 'onedrive_restore_vault', 'msi_install_vault')) { return $true }
        if ($o -eq 'winrust_install') {
            # WinRust.exe comes from the payload, not vault.wim; no vault requirement.
            continue
        }
    }
    return $false
}

function Get-CxApplyPlan {
    param($Catalog, $Selection)
    $enabled = Get-CxSelectionEnabledSet -Selection $Selection
    $currentShell = Get-CxCurrentShellMode
    $shellGroup = [string]$Catalog.ShellModes.group
    $plan = New-Object System.Collections.ArrayList
    foreach ($m in $Catalog.Modules) {
        $isEnabled = $enabled.ContainsKey([string]$m.id)
        $isShell = ($m.group -eq $shellGroup)
        if ($isShell) {
            if ([string]$Selection.shellMode -eq $currentShell) { continue }
            if (-not $isEnabled) { continue }
        }
        $ops = if ($isEnabled) { @($m.restore) } else { @($m.remove) }
        foreach ($op in $ops) {
            $phase = Get-CxOpPhase -Module $m -Op $op
            if ($script:Cx.Phases -notcontains $phase) { continue }
            [void]$plan.Add(@{ module = [string]$m.id; moduleEnabled = $isEnabled; phase = $phase; action = if ($isEnabled) { 'restore' } else { 'remove' }; op = [string]$op.op; opObj = $op; moduleObj = $m })
        }
    }
    return @($plan)
}

function Get-CxModuleRebootNeed {
    param($Plan, $Catalog)
    $ids = @{}
    foreach ($p in $Plan) { if ($p.moduleEnabled) { $ids[$p.module] = $true } }
    foreach ($m in $Catalog.Modules) { if ($ids.ContainsKey([string]$m.id) -and [bool]$m.rebootRequired) { return $true } }
    return $false
}

function Remove-CxSelfHealTask {
    if ($script:Cx.Mode -ne 'Live') { return }
    try {
        $q = Invoke-CxNative -File "$env:SystemRoot\System32\schtasks.exe" -Arguments @('/query', '/tn', 'CoreXSelfHeal')
        if ($q.Code -eq 0) {
            [void](Invoke-CxNative -File "$env:SystemRoot\System32\schtasks.exe" -Arguments @('/delete', '/tn', 'CoreXSelfHeal', '/f'))
            Write-CxLog 'self-heal task removed'
        }
    } catch { }
}

function Invoke-CxApplyPlan {
    param([string]$SelectionPath = '', [string]$Profile = '', [switch]$DryRun, [switch]$NoReboot, [string]$InteractiveUser = '', [switch]$SkipIfNoChange, [string]$HistoryTag = '')
    $Catalog = Get-CxCatalog
    $Selection = Resolve-CxSelection -Catalog $Catalog -SelectionPath $SelectionPath -Profile $Profile
    $script:Cx.Selection = $Selection
    $Baseline = Get-CxBaseline -CreateIfMissing
    $baselineAdded = Register-CxBaselineForCatalog -Baseline $Baseline -Catalog $Catalog
    $Plan = @(Get-CxApplyPlan -Catalog $Catalog -Selection $Selection)
    $needsVault = Test-CxPlanNeedsVault -Plan $Plan -Catalog $Catalog
    $planSummary = @()
    foreach ($p in $Plan) { $planSummary += ("{0}:{1}:{2}" -f $p.module, $p.action, $p.op) }
    if ($DryRun) {
        return @{ ok = $true; dryRun = $true; activeControlSet = (Get-CxActiveControlSet); baselineEntriesAdded = $baselineAdded; phases = @($script:Cx.Phases); shellMode = $Selection.shellMode; currentShellMode = (Get-CxCurrentShellMode); needsVault = $needsVault; ops = @($planSummary); changes = @() }
    }
    if ($needsVault) { [void](Test-CxVault) }
    $prevState = Get-CxState
    $prevModules = @{}
    if ($null -ne $prevState -and $null -ne (Get-CxProp $prevState 'modules')) { $prevModules = $prevState.modules }
    $prevShell = if ($prevState) { [string](Get-CxProp $prevState 'shellMode' '') } else { '' }
    $prevRestored = if ($prevState) { [bool](Get-CxProp $prevState 'restoredAll' $false) } else { $false }
    $script:Cx.Changes = New-Object System.Collections.ArrayList
    $script:Cx.Warnings = New-Object System.Collections.ArrayList
    $script:Cx.TxId = $null; $script:Cx.TxDir = $null
    $txId = Ensure-CxTxDir
    $started = [DateTime]::UtcNow.ToString('o')
    $errors = @()
    Save-CxBaseline -Baseline $Baseline
    $executed = 0
    foreach ($p in $Plan) {
        try {
            Invoke-CxOp -Module $p.moduleObj -Op $p.opObj -Catalog $Catalog -Baseline $Baseline
            $executed++
        } catch {
            $errors += ("{0}:{1}:{2}: {3}" -f $p.module, $p.action, $p.op, $_.Exception.Message)
            Write-CxLog ("ERROR " + $errors[-1])
            break
        }
    }
    $finished = [DateTime]::UtcNow.ToString('o')
    if ($SkipIfNoChange -and $errors.Count -eq 0 -and $script:Cx.Changes.Count -eq 0) {
        if ($NoReboot -and $script:Cx.Mode -eq 'Live') {
            $selfheal = Invoke-CxNative -File "$env:SystemRoot\System32\schtasks.exe" -Arguments @('/query', '/tn', 'CoreXSelfHeal')
            if ($selfheal.Code -eq 0) {
                [void](Invoke-CxNative -File "$env:SystemRoot\System32\schtasks.exe" -Arguments @('/delete', '/tn', 'CoreXSelfHeal', '/f'))
                Write-CxLog 'self-heal task removed: no changes needed'
            }
        }
        Write-CxLog ("apply skipped: no changes for selection (profile={0})" -f (Get-CxProp $Selection 'profile'))
        return @{ ok = $true; skipped = $true; errors = @(); warnings = @($script:Cx.Warnings); activeControlSet = (Get-CxActiveControlSet); opsPlanned = $Plan.Count; opsApplied = $executed; changes = @(); stateChanged = $false; rebootScheduled = $false; transactionId = $null }
    }
    $stateObj = @{
        schema = 'corex/state.v1'
        catalogVersion = $Catalog.CatalogVersion
        catalogSha256 = $Catalog.CatalogSha256
        activeControlSet = (Get-CxActiveControlSet)
        shellMode = $Selection.shellMode
        modules = @{}
        appliedPhases = @($script:Cx.Phases)
        baselineFile = $script:Cx.BaselinePath
        lastTransaction = $txId
        restoredAll = $false
        updatedAtUtc = $finished
    }
    $stateModules = @{}
    foreach ($m in $Catalog.Modules) { $stateModules[[string]$m.id] = [bool]($Selection.enabled -contains [string]$m.id) }
    $stateObj.modules = $stateModules
    if ($errors.Count -gt 0) {
        Undo-CxChanges -Changes $script:Cx.Changes
        Save-CxFake
        $hist = @{ schema = 'corex/history.v1'; transactions = New-CxList }
        $oldHist = Get-CxHistory
        if ($oldHist -and $oldHist.transactions) { $hist.transactions = $oldHist.transactions }
        [void]$hist.transactions.Add(@{ id = $txId; action = 'apply'; startedAtUtc = $started; finishedAtUtc = $finished; status = 'failed'; undone = $false; shellMode = $Selection.shellMode; selectionProfile = (Get-CxProp $Selection 'profile'); changes = @($script:Cx.Changes); errors = @($errors); prevModules = $prevModules; prevShellMode = $prevShell; prevRestoredAll = $prevRestored; tag = $HistoryTag })
        Write-CxHistory -History $hist
        return @{ ok = $false; errors = @($errors); warnings = @($script:Cx.Warnings); activeControlSet = (Get-CxActiveControlSet); opsApplied = $executed; changes = @($script:Cx.Changes); stateChanged = $false }
    }
    $hist = @{ schema = 'corex/history.v1'; transactions = New-CxList }
    $oldHist = Get-CxHistory
    if ($oldHist -and $oldHist.transactions) { $hist.transactions = $oldHist.transactions }
    [void]$hist.transactions.Add(@{ id = $txId; action = 'apply'; startedAtUtc = $started; finishedAtUtc = $finished; status = 'applied'; undone = $false; shellMode = $Selection.shellMode; selectionProfile = (Get-CxProp $Selection 'profile'); changes = @($script:Cx.Changes); errors = @(); prevModules = $prevModules; prevShellMode = $prevShell; prevRestoredAll = $prevRestored; tag = $HistoryTag })
    Write-CxHistory -History $hist
    Write-CxState -State $stateObj
    Save-CxFake
    if ($NoReboot -and $script:Cx.Mode -eq 'Live') {
        $selfheal = Invoke-CxNative -File "$env:SystemRoot\System32\schtasks.exe" -Arguments @('/query', '/tn', 'CoreXSelfHeal')
        if ($selfheal.Code -eq 0) {
            [void](Invoke-CxNative -File "$env:SystemRoot\System32\schtasks.exe" -Arguments @('/delete', '/tn', 'CoreXSelfHeal', '/f'))
            Write-CxLog 'self-heal task removed after post-reboot run'
        }
    }
    $reboot = $false
    if (-not $NoReboot -and $script:Cx.Mode -ne 'Fake' -and (Get-CxModuleRebootNeed -Plan $Plan -Catalog $Catalog)) {
        # First boot after WinRust/offline can reset a protected service start type (wuauserv observed on 26100).
        # RunOnce is not processed when WinRust rs-shell replaces Explorer, so queue a one-shot highest logon task instead.
        $selArg = ''
        if ($SelectionPath) { $selArg = ' -Selection "' + $SelectionPath + '"' }
        elseif ($Profile) { $selArg = ' -Profile "' + $Profile + '"' }
        try {
            $taskArg = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $env:SystemRoot + '\CoreX\system\engine\CoreXEngine.ps1" -ApplyPlan' + $selArg + ' -Phases all -NoReboot -SkipIfNoChange -HistoryTag self-heal'
            $selfHealUser = if ($InteractiveUser) { $InteractiveUser } else { [System.Security.Principal.WindowsIdentity]::GetCurrent().Name }
            $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $taskArg
            $trg = New-ScheduledTaskTrigger -AtLogOn
            $prn = New-ScheduledTaskPrincipal -UserId $selfHealUser -LogonType Interactive -RunLevel Highest
            Register-ScheduledTask -TaskName 'CoreXSelfHeal' -Action $act -Trigger $trg -Principal $prn -Force | Out-Null
            [void](Invoke-CxNative -File "$env:SystemRoot\System32\schtasks.exe" -Arguments @('/delete', '/tn', 'CoreXPostReboot', '/f'))
            [void](Remove-CxRegEntryRaw -Hive 'SOFTWARE' -Key 'Microsoft\Windows\CurrentVersion\RunOnce' -Name 'CoreXPostReboot')
            Write-CxLog 'post-reboot self-heal queued (CoreXSelfHeal at logon)'
        } catch {
            Add-CxWarning ("self-heal task registration failed: " + $_.Exception.Message)
        }
        & "$env:SystemRoot\System32\shutdown.exe" /r /t 15 /d p:4:1 /c "Core X: single reboot for applied modules" 2>$null | Out-Null
        $reboot = $true
    }
    return @{ ok = $true; errors = @(); warnings = @($script:Cx.Warnings); activeControlSet = (Get-CxActiveControlSet); shellMode = $Selection.shellMode; needsVault = $needsVault; baselineEntriesAdded = $baselineAdded; opsPlanned = $Plan.Count; opsApplied = $executed; transactionId = $txId; changes = @($script:Cx.Changes); stateChanged = $true; rebootScheduled = $reboot; phases = @($script:Cx.Phases) }
}

function Get-CxState {
    if (-not (Test-Path -LiteralPath $script:Cx.StatePath)) { return $null }
    $raw = Get-Content -LiteralPath $script:Cx.StatePath -Raw -Encoding UTF8 | ConvertFrom-Json
    return ConvertTo-CxPlain $raw
}

function Write-CxState {
    param([hashtable]$State)
    Write-CxJsonAtomic -Path $script:Cx.StatePath -Object $State
}

function Get-CxHistory {
    if (-not (Test-Path -LiteralPath $script:Cx.HistoryPath)) { return $null }
    $raw = Get-Content -LiteralPath $script:Cx.HistoryPath -Raw -Encoding UTF8 | ConvertFrom-Json
    return ConvertTo-CxPlain $raw
}

function Write-CxHistory {
    param([hashtable]$History)
    Write-CxJsonAtomic -Path $script:Cx.HistoryPath -Object $History
}

function Get-CxBaselineNeedsVault {
    param([hashtable]$Baseline)
    foreach ($a in $Baseline.appx) { if ([bool]$a.present) { return $true } }
    foreach ($f in $Baseline.files) { if ($f.path -like '*OneDrive.exe' -and [bool]$f.existed) { return $true } }
    return $false
}

function Invoke-CxRestoreAll {
    param([switch]$NoReboot)
    $Catalog = Get-CxCatalog
    Remove-CxSelfHealTask
    $Baseline = Get-CxBaseline
    if ($null -eq $Baseline) { throw 'baseline-online.json not found: nothing to restore' }
    if (Get-CxBaselineNeedsVault -Baseline $Baseline) { [void](Test-CxVault) }
    $prevState = Get-CxState
    $prevModules = @{}
    if ($null -ne $prevState -and $null -ne (Get-CxProp $prevState 'modules')) { $prevModules = $prevState.modules }
    $prevShell = if ($prevState) { [string](Get-CxProp $prevState shellMode '') } else { '' }
    $prevRestored = if ($prevState) { [bool](Get-CxProp $prevState 'restoredAll' $false) } else { $false }
    $script:Cx.Changes = New-Object System.Collections.ArrayList
    $script:Cx.Warnings = New-Object System.Collections.ArrayList
    $script:Cx.TxId = $null; $script:Cx.TxDir = $null
    $txId = Ensure-CxTxDir
    $started = [DateTime]::UtcNow.ToString('o')
    $errors = @()
    # registry + services
    foreach ($r in @($Baseline.registry)) {
        try {
            $cur = Get-CxRegEntryRaw -Hive $r.hive -Key $r.key -Name $r.name
            if ($r.existed) {
                $same = $cur.existed -and $cur.type -eq $r.type
                if ($same) { $same = (Compare-CxValueEquals -Current $cur -Expected $r.value) }
                if (-not $same) {
                    $hint = Get-CxDefenderTargetHint -Hive $r.hive -Key $r.key -Name $r.name
                    $modName = if ($hint) { $hint } else { 'restore_all' }
                    Set-CxRegChange -Hive $r.hive -Key $r.key -Name $r.name -Type $r.type -Value $r.value -Module $modName -Raw
                }
            } else {
                if ($cur.existed) {
                    $hint = Get-CxDefenderTargetHint -Hive $r.hive -Key $r.key -Name $r.name
                    $modName = if ($hint) { $hint } else { 'restore_all' }
                    Remove-CxRegChange -Hive $r.hive -Key $r.key -Name $r.name -Module $modName
                }
            }
        } catch { $errors += ("registry {0}\{1}\{2}: {3}" -f $r.hive, $r.key, $r.name, $_.Exception.Message) }
    }
    foreach ($s in @($Baseline.services)) {
        if (-not $s.existed) { continue }
        try {
            $key = (Get-CxActiveControlSet) + '\Services\' + $s.name
            $cur = Get-CxRegEntryRaw -Hive 'SYSTEM' -Key $key -Name 'Start'
            # Per-user template instances are ephemeral; restore them only if they still exist,
            # never create stale Name_<hex> service keys.
            if ([string]$s.name -match '_[0-9a-fA-F]{4,12}$' -and -not $cur.existed) { continue }
            $hint = Get-CxDefenderTargetHint -Hive 'SYSTEM' -Key $key -Name 'Start'
            $modName = if ($hint) { $hint } else { 'restore_all' }
            if ($null -ne $s.start) {
                if (-not ($cur.existed -and $cur.type -eq 'dword' -and [int]$cur.value -eq [int]$s.start)) {
                    Set-CxRegChange -Hive 'SYSTEM' -Key $key -Name 'Start' -Type 'dword' -Value ([int]$s.start) -Module $modName -Raw
                }
            } else {
                if ($cur.existed) { Remove-CxRegChange -Hive 'SYSTEM' -Key $key -Name 'Start' -Module $modName }
            }
        } catch { $errors += ("service {0}: {1}" -f $s.name, $_.Exception.Message) }
    }
    # tasks
    foreach ($t in @($Baseline.tasks)) {
        try {
            $cur = Get-CxTaskRaw -Path $t.path
            $same = ($cur.existed -eq [bool]$t.existed)
            if ($same -and $t.existed) { $same = ($cur.enabled -eq [bool]$t.enabled) }
            if (-not $same) {
                $file = Get-CxTaskSnapshotFile -Path $t.path -Before $cur
                Add-CxChange @{ kind = 'task'; path = $t.path; module = 'restore_all'; before = @{ existed = $cur.existed; enabled = $cur.enabled }; beforeXml = $file }
                Restore-CxTaskRaw -Path $t.path -BaselineEntry $t
            }
        } catch { $errors += ("task {0}: {1}" -f $t.path, $_.Exception.Message) }
    }
    # hosts
    foreach ($h in @($Baseline.hosts)) {
        try {
            $curText = Read-CxHosts
            $orig = if ($h.file -and (Test-Path -LiteralPath $h.file)) { [System.IO.File]::ReadAllText($h.file) } else { '' }
            if ($curText -ne $orig) {
                $file = Join-Path (Ensure-CxTxDir) ('hosts-' + ([guid]::NewGuid().ToString('N').Substring(0, 8)) + '.orig')
                [System.IO.File]::WriteAllText($file, $curText, (New-Object System.Text.UTF8Encoding($false)))
                Add-CxChange @{ kind = 'hosts'; module = 'restore_all'; beforeFile = $file }
                Write-CxHostsRaw -Text $orig
            }
        } catch { $errors += ("hosts: " + $_.Exception.Message) }
    }
    # firewalls
    foreach ($f in @($Baseline.firewalls)) {
        try {
            $exists = Get-CxFirewallRuleExists -Rule $f.rule
            if ([bool]$f.existed -and -not $exists) {
                Add-CxChange @{ kind = 'firewall'; rule = $f.rule; service = [string]$f.service; module = 'restore_all'; beforeExisted = $false }
                Add-CxFirewallRule -Rule $f.rule -Service ([string]$f.service)
            } elseif (-not [bool]$f.existed -and $exists) {
                Add-CxChange @{ kind = 'firewall'; rule = $f.rule; service = ''; module = 'restore_all'; beforeExisted = $true }
                Remove-CxFirewallRule -Rule $f.rule
            }
        } catch { $errors += ("firewall {0}: {1}" -f $f.rule, $_.Exception.Message) }
    }
    # features
    foreach ($f in @($Baseline.features)) {
        try {
            if ([string]$f.state -eq 'Unknown') { continue }
            $cur = Get-CxFeatureState -Name $f.name
            if ($cur -ne [string]$f.state) {
                Add-CxChange @{ kind = 'feature'; name = $f.name; module = 'restore_all'; before = $cur }
                $enabled = ([string]$f.state -eq 'Enabled' -or [string]$f.state -eq 'EnablePending')
                Set-CxFeatureStateRaw -Name $f.name -Enabled $enabled
            }
        } catch { $errors += ("feature {0}: {1}" -f $f.name, $_.Exception.Message) }
    }
    # edge quarantine restore (dirs + links)
    try {
        $info = Get-CxEdgeQuarantineInfo -Catalog $Catalog
        if ($info.quarantine) {
            foreach ($d in $info.dirs) {
                $bf = Find-CxBaselineFile -Baseline $Baseline -Path $d
                if ($bf -and [bool]$bf.existed -and -not (Test-CxPathExists -Path $d)) {
                    $q = Join-Path (Join-Path $info.quarantine 'dirs') (Split-Path -Leaf $d)
                    if (Test-CxPathExists -Path $q) {
                        Add-CxChange @{ kind = 'move'; from = $d; to = $q; module = 'restore_all'; beforeExists = $false; copyOnly = $false }
                        if ($script:Cx.Mode -eq 'Fake') { $script:Cx.Fake.files[$d] = $true; $script:Cx.Fake.files[$q] = $false; $script:Cx.FakeDirty = $true }
                        else { Move-Item -LiteralPath $q -Destination $d -Force }
                    }
                }
            }
            foreach ($link in $info.links) {
                $bf = Find-CxBaselineFile -Baseline $Baseline -Path $link
                if ($bf -and [bool]$bf.existed -and -not (Test-CxPathExists -Path $link)) {
                    $q = Join-Path (Join-Path $info.quarantine 'links') (Split-Path -Leaf $link)
                    if (Test-CxPathExists -Path $q) {
                        Add-CxChange @{ kind = 'move'; from = $link; to = $q; module = 'restore_all'; beforeExists = $false; copyOnly = $true }
                        if ($script:Cx.Mode -eq 'Fake') { $script:Cx.Fake.files[$link] = $true; $script:Cx.Fake.files[$q] = $false; $script:Cx.FakeDirty = $true }
                        else {
                            $dir = Split-Path -Parent $link
                            if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
                            Copy-Item -LiteralPath $q -Destination $link -Force
                        }
                    }
                }
            }
        }
    } catch { $errors += ("edge restore: " + $_.Exception.Message) }
    # onedrive
    foreach ($f in @($Baseline.files)) {
        if ($f.path -like '*OneDrive.exe') {
            try { Invoke-CxOneDriveChange -Present ([bool]$f.existed) -Module 'restore_all' } catch { $errors += ("onedrive: " + $_.Exception.Message) }
        }
        if ($f.path -like '*hiberfil.sys') {
            try {
                $cur = Test-CxPathExists -Path $f.path
                if ($cur -ne [bool]$f.existed) { Invoke-CxHibernateChange -Enable ([bool]$f.existed) -Module 'restore_all' }
            } catch { $errors += ("hibernate: " + $_.Exception.Message) }
        }
    }
    # appx
    foreach ($a in @($Baseline.appx)) {
        try {
            $cur = Get-CxAppxPresentRaw -Name $a.name
            if ($cur -ne [bool]$a.present) { Set-CxAppxChange -Name $a.name -Present ([bool]$a.present) -Module 'restore_all' }
        } catch { $errors += ("appx {0}: {1}" -f $a.name, $_.Exception.Message) }
    }
    # winrust
    $wantInstall = @()
    $wantRemove = @()
    foreach ($w in @($Baseline.winrust)) {
        $cur = Test-CxWinRustPluginInstalled -Plugin $w.plugin
        if ([bool]$w.installed -and -not $cur) { $wantInstall += $w.plugin }
        if (-not [bool]$w.installed -and $cur) { $wantRemove += $w.plugin }
    }
    try {
        if ($wantInstall.Count -gt 0) {
            $order = @('topbar', 'rust-explorer', 'rtaskmgr-win32', 'rust-settings', 'rust-shortcuts') | Where-Object { $wantInstall -contains $_ }
            $exp = if ($wantInstall -contains 'rust-explorer') { 'rust-explorer' } else { '' }
            Invoke-CxWinRustInstall -Plugins @($order | Where-Object { $_ -ne 'rust-explorer' }) -ExplorerPlugin $exp -Exclude @('rust-search', 'debloat', 'purge') -Module 'restore_all'
        }
        if ($wantRemove.Count -gt 0) {
            Invoke-CxWinRustRemove -Plugins @('rtaskmgr-win32', 'rust-settings', 'rust-shortcuts', 'rust-explorer', 'topbar' | Where-Object { $wantRemove -contains $_ }) -Module 'restore_all'
        }
    } catch { $errors += ("winrust: " + $_.Exception.Message) }
    $finished = [DateTime]::UtcNow.ToString('o')
    if ($errors.Count -gt 0) {
        Save-CxFake
        return @{ ok = $false; errors = @($errors); warnings = @($script:Cx.Warnings); changes = @($script:Cx.Changes) }
    }
    $hist = @{ schema = 'corex/history.v1'; transactions = New-CxList }
    $oldHist = Get-CxHistory
    if ($oldHist -and $oldHist.transactions) { $hist.transactions = $oldHist.transactions }
    [void]$hist.transactions.Add(@{ id = $txId; action = 'restore_all'; startedAtUtc = $started; finishedAtUtc = $finished; status = 'applied'; undone = $false; shellMode = (Get-CxCurrentShellMode); changes = @($script:Cx.Changes); errors = @(); prevModules = $prevModules; prevShellMode = $prevShell; prevRestoredAll = $prevRestored; tag = $HistoryTag })
    Write-CxHistory -History $hist
    $stateObj = @{ schema = 'corex/state.v1'; catalogVersion = $Catalog.CatalogVersion; catalogSha256 = $Catalog.CatalogSha256; activeControlSet = (Get-CxActiveControlSet); shellMode = (Get-CxCurrentShellMode); modules = @{}; appliedPhases = @($script:Cx.Phases); baselineFile = $script:Cx.BaselinePath; lastTransaction = $txId; restoredAll = $true; updatedAtUtc = $finished }
    Write-CxState -State $stateObj
    Save-CxFake
    return @{ ok = $true; errors = @(); warnings = @($script:Cx.Warnings); transactionId = $txId; changes = @($script:Cx.Changes); shellMode = (Get-CxCurrentShellMode); stateChanged = $true }
}

function Invoke-CxUndoLast {
    param([switch]$NoReboot)
    $Catalog = Get-CxCatalog
    Remove-CxSelfHealTask
    $hist = Get-CxHistory
    if ($null -eq $hist -or $null -eq $hist.transactions) { throw 'history.json not found: nothing to undo' }
    $arr = @($hist.transactions)
    $target = $null
    for ($i = $arr.Count - 1; $i -ge 0; $i--) {
        if (-not [bool](Get-CxProp $arr[$i] 'undone' $false) -and [string]$arr[$i].action -ne 'undo' -and [string](Get-CxProp $arr[$i] 'tag' '') -ne 'self-heal') { $target = $arr[$i]; break }
    }
    if ($null -eq $target) { throw 'nothing to undo' }
    $script:Cx.Changes = New-Object System.Collections.ArrayList
    $script:Cx.Warnings = New-Object System.Collections.ArrayList
    $reversedCount = @($target.changes).Count
    Undo-CxChanges -Changes ([array]$target.changes)
    $target.undone = $true
    $txList = New-Object System.Collections.ArrayList
    foreach ($t in $arr) { [void]$txList.Add($t) }
    $hist.transactions = $txList
    $txId = (Get-Date -Format 'yyyyMMddTHHmmssfff') + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
    [void]$hist.transactions.Add(@{ id = $txId; action = 'undo'; undone = $false; targetTransaction = [string]$target.id; createdAtUtc = [DateTime]::UtcNow.ToString('o'); changes = @($target.changes); errors = @() })
    Write-CxHistory -History $hist
    $prevModules = Get-CxProp $target 'prevModules'
    $prevShell = [string](Get-CxProp $target 'prevShellMode' '')
    $prevRestored = [bool](Get-CxProp $target 'prevRestoredAll' $false)
    if ($null -ne $prevModules) {
        $stateObj = @{ schema = 'corex/state.v1'; catalogVersion = $Catalog.CatalogVersion; catalogSha256 = $Catalog.CatalogSha256; activeControlSet = (Get-CxActiveControlSet); shellMode = $prevShell; modules = $prevModules; appliedPhases = @($script:Cx.Phases); baselineFile = $script:Cx.BaselinePath; lastTransaction = $txId; restoredAll = $prevRestored; updatedAtUtc = [DateTime]::UtcNow.ToString('o') }
        Write-CxState -State $stateObj
    }
    Save-CxFake
    return @{ ok = $true; undoneTransaction = [string]$target.id; action = [string]$target.action; undoTransaction = $txId; warnings = @($script:Cx.Warnings); changesReversed = $reversedCount; changes = @($target.changes) }
}

function Invoke-CxVerifySelection {
    param([string]$SelectionPath = '', [string]$Profile = '')
    $Catalog = Get-CxCatalog
    $Selection = Resolve-CxSelection -Catalog $Catalog -SelectionPath $SelectionPath -Profile $Profile
    $script:Cx.Selection = $Selection
    $Baseline = Get-CxBaseline -CreateIfMissing
    $enabled = Get-CxSelectionEnabledSet -Selection $Selection
    $diffs = @()
    $checked = 0
    foreach ($m in $Catalog.Modules) {
        $desired = if ($enabled.ContainsKey([string]$m.id)) { 'enabled' } else { 'disabled' }
        foreach ($c in @($m.verify)) {
            $when = Get-CxProp $c 'when'
            if ($when -and ([string]$when -ne $desired)) { continue }
            $checked++
            try {
                $ok = Test-CxCondition -Condition $c -Catalog $Catalog -Baseline $Baseline
            } catch { $ok = $false }
            if (-not $ok) { $diffs += @{ module = [string]$m.id; desired = $desired; condition = $c } }
        }
    }
    return @{ ok = ($diffs.Count -eq 0); checkedConditions = $checked; diffs = @($diffs); shellMode = $Selection.shellMode; activeControlSet = (Get-CxActiveControlSet) }
}

function Invoke-CxVerifyAll {
    $Catalog = Get-CxCatalog
    $Baseline = Get-CxBaseline
    if ($null -eq $Baseline) { throw 'baseline-online.json not found: nothing to verify against' }
    $diffs = @()
    $checked = 0
    foreach ($r in @($Baseline.registry)) {
        $checked++
        $cur = Get-CxRegEntry -Hive $r.hive -Key $r.key -Name $r.name
        $same = ($cur.existed -eq [bool]$r.existed)
        if ($same -and $r.existed) {
            $same = ($cur.type -eq [string]$r.type) -and (Compare-CxValueEquals -Current $cur -Expected $r.value)
        }
        if (-not $same) { $diffs += @{ kind = 'registry'; hive = $r.hive; key = $r.key; name = $r.name; expected = @{ existed = [bool]$r.existed; type = [string]$r.type; value = $r.value }; actual = $cur } }
    }
    foreach ($s in @($Baseline.services)) {
        if (-not $s.existed) { continue }
        # Per-user service template instances (Name_<hex>) are created/removed by Windows at
        # logon/logoff; they are not stable factory state. Base templates are verified instead.
        if ([string]$s.name -match '_[0-9a-fA-F]{4,12}$') { continue }
        $checked++
        $key = (Get-CxActiveControlSet) + '\Services\' + $s.name
        $cur = Get-CxRegEntryRaw -Hive 'SYSTEM' -Key $key -Name 'Start'
        $same = $false
        if ($null -eq $s.start) { $same = -not $cur.existed }
        else { $same = ($cur.existed -and $cur.type -eq 'dword' -and [int]$cur.value -eq [int]$s.start) }
        if (-not $same) { $diffs += @{ kind = 'service'; name = $s.name; expected = $s.start; actual = $cur } }
    }
    foreach ($t in @($Baseline.tasks)) {
        $checked++
        $cur = Get-CxTaskRaw -Path $t.path
        $same = ($cur.existed -eq [bool]$t.existed)
        if ($same -and $t.existed) { $same = ($cur.enabled -eq [bool]$t.enabled) }
        if (-not $same) { $diffs += @{ kind = 'task'; path = $t.path; expected = @{ existed = [bool]$t.existed; enabled = [bool]$t.enabled }; actual = @{ existed = $cur.existed; enabled = $cur.enabled } } }
    }
    foreach ($f in @($Baseline.files)) {
        $checked++
        $cur = Test-CxPathExists -Path $f.path
        if ($cur -ne [bool]$f.existed) { $diffs += @{ kind = 'file'; path = $f.path; expected = [bool]$f.existed; actual = [bool]$cur } }
    }
    foreach ($h in @($Baseline.hosts)) {
        $checked++
        $orig = if ($h.file -and (Test-Path -LiteralPath $h.file)) { [System.IO.File]::ReadAllText($h.file) } else { '' }
        if ((Read-CxHosts) -ne $orig) { $diffs += @{ kind = 'hosts'; expectedSha = ''; actual = 'differs from baseline hosts' } }
    }
    foreach ($f in @($Baseline.firewalls)) {
        $checked++
        $cur = Get-CxFirewallRuleExists -Rule $f.rule
        if ($cur -ne [bool]$f.existed) { $diffs += @{ kind = 'firewall'; rule = $f.rule; expected = [bool]$f.existed; actual = [bool]$cur } }
    }
    foreach ($f in @($Baseline.features)) {
        if ([string]$f.state -eq 'Unknown') { continue }
        $checked++
        $cur = Get-CxFeatureState -Name $f.name
        if ($cur -ne [string]$f.state) { $diffs += @{ kind = 'feature'; name = $f.name; expected = [string]$f.state; actual = $cur } }
    }
    foreach ($a in @($Baseline.appx)) {
        $checked++
        $cur = Get-CxAppxPresentRaw -Name $a.name
        if ($cur -ne [bool]$a.present) { $diffs += @{ kind = 'appx'; name = $a.name; expected = [bool]$a.present; actual = [bool]$cur } }
    }
    foreach ($w in @($Baseline.winrust)) {
        $checked++
        $cur = Test-CxWinRustPluginInstalled -Plugin $w.plugin
        if ($cur -ne [bool]$w.installed) { $diffs += @{ kind = 'winrust'; plugin = $w.plugin; expected = [bool]$w.installed; actual = [bool]$cur } }
    }
    return @{ ok = ($diffs.Count -eq 0); checked = $checked; diffs = @($diffs); activeControlSet = (Get-CxActiveControlSet); baselineFile = $script:Cx.BaselinePath }
}

function Invoke-CxVerifyDrift {
    $Catalog = Get-CxCatalog
    $State = Get-CxState
    if ($null -eq $State) { throw 'state.json not found: nothing to verify for drift' }
    if ([bool](Get-CxProp $State 'restoredAll' $false)) {
        $r = Invoke-CxVerifyAll
        return @{ ok = [bool]$r.ok; drift = (-not [bool]$r.ok); mode = 'baseline'; checkedConditions = [int]$r.checked; diffs = @($r.diffs); shellMode = (Get-CxCurrentShellMode); activeControlSet = [string]$r.activeControlSet; restoredAll = $true; source = 'state.json' }
    }
    $stateModules = Get-CxProp $State 'modules'
    if ($null -eq $stateModules) { throw 'state.json has no modules map' }
    $selShell = [string](Get-CxProp $State 'shellMode' '')
    $enabled = New-Object System.Collections.ArrayList
    foreach ($m in $Catalog.Modules) {
        if ([bool](Get-CxProp $stateModules ([string]$m.id) $false)) { [void]$enabled.Add([string]$m.id) }
    }
    foreach ($o in $Catalog.ShellModes.options) {
        if ($o.id -eq $selShell -and ($enabled -notcontains $o.module)) { [void]$enabled.Add($o.module) }
    }
    $sel = @{ schema = 'corex/selection.v1'; profile = $null; shellMode = $selShell; enabled = @($enabled) }
    $Baseline = Get-CxBaseline -CreateIfMissing
    $enabledSet = Get-CxSelectionEnabledSet -Selection $sel
    $diffs = @()
    $checked = 0
    foreach ($m in $Catalog.Modules) {
        $desired = if ($enabledSet.ContainsKey([string]$m.id)) { 'enabled' } else { 'disabled' }
        foreach ($c in @($m.verify)) {
            $when = Get-CxProp $c 'when'
            if ($when -and ([string]$when -ne $desired)) { continue }
            $checked++
            try { $ok = Test-CxCondition -Condition $c -Catalog $Catalog -Baseline $Baseline } catch { $ok = $false }
            if (-not $ok) { $diffs += @{ module = [string]$m.id; desired = $desired; condition = $c } }
        }
    }
    return @{ ok = ($diffs.Count -eq 0); drift = ($diffs.Count -gt 0); mode = 'state'; checkedConditions = $checked; diffs = @($diffs); shellMode = $selShell; activeControlSet = (Get-CxActiveControlSet); restoredAll = $false; source = 'state.json' }
}

function Invoke-CxMain {
    param(
        [switch]$ApplyPlan,
        [switch]$RestoreAll,
        [switch]$UndoLast,
        [switch]$VerifyAll,
        [switch]$VerifySelection,
        [switch]$VerifyDrift,
        [string]$Selection = '',
        [string]$Profile = '',
        [string]$Catalog = 'C:\Windows\CoreX\catalog\components.json',
        [string]$StateDir = 'C:\Windows\CoreX',
        [string]$CoreXRoot = 'C:\Windows\CoreX',
        [string]$VaultPath = '',
        [string]$ManifestPath = '',
        [string]$OfflineBaseline = '',
        [string]$FakeSystem = '',
        [string]$Phases = 'all',
        [switch]$DryRun,
        [switch]$NoReboot,
        [switch]$SkipIfNoChange,
        [switch]$UseTi,
        [switch]$NoTi,
        [switch]$VerboseTi,
        [string]$InteractiveUser = '',
        [string]$HistoryTag = ''
    )
    Initialize-CxEngine -StateDir $StateDir -CoreXRoot $CoreXRoot -CatalogPath $Catalog -VaultPath $VaultPath -ManifestPath $ManifestPath -OfflineBaselinePath $OfflineBaseline -FakeSystemPath $FakeSystem -Phases @($Phases) -UseTi:$UseTi
    $script:Cx.TiPath = Join-Path $CoreXRoot 'bin\corex-ti.exe'
    $script:Cx.Tier4Modules = @('defender')
    $script:Cx.TiVerbose = [bool]$VerboseTi
    $script:Cx.TiPath = if (Test-Path -LiteralPath $script:Cx.TiPath) { $script:Cx.TiPath } else { '' }
    if ($NoTi) { $script:Cx.UseTi = $false }
    elseif ($script:Cx.TiPath) { $script:Cx.UseTi = $true }
    $result = $null
    $code = 0
    try {
        if ($ApplyPlan) {
            $result = Invoke-CxApplyPlan -SelectionPath $Selection -Profile $Profile -DryRun:$DryRun -NoReboot:$NoReboot -InteractiveUser $InteractiveUser -SkipIfNoChange:$SkipIfNoChange -HistoryTag $HistoryTag
            if (-not $result.ok) { $code = 1 }
        } elseif ($RestoreAll) {
            $result = Invoke-CxRestoreAll -NoReboot:$NoReboot
            if (-not $result.ok) { $code = 1 }
        } elseif ($UndoLast) {
            $result = Invoke-CxUndoLast -NoReboot:$NoReboot
        } elseif ($VerifyAll) {
            $result = Invoke-CxVerifyAll
            if (-not $result.ok) { $code = 1 }
        } elseif ($VerifySelection) {
            $result = Invoke-CxVerifySelection -SelectionPath $Selection -Profile $Profile
            if (-not $result.ok) { $code = 1 }
        } elseif ($VerifyDrift) {
            $result = Invoke-CxVerifyDrift
            if (-not $result.ok) { $code = 1 }
        } else {
            throw 'one of -ApplyPlan, -RestoreAll, -UndoLast, -VerifyAll, -VerifySelection, -VerifyDrift is required'
        }
    } catch {
        $result = @{ ok = $false; error = $_.Exception.Message }
        $code = 1
        Write-CxLog ("FATAL: " + $_.Exception.Message)
    }
    if ($null -eq $result) { $result = @{ ok = $false; error = 'no result' }; $code = 1 }
    return @{ exitCode = $code; result = $result }
}

Export-ModuleMember -Function Initialize-CxEngine, Invoke-CxMain, Invoke-CxApplyPlan, Invoke-CxRestoreAll, Invoke-CxUndoLast, Invoke-CxVerifyAll, Invoke-CxVerifySelection, Invoke-CxVerifyDrift, Get-CxBaseline, Get-CxCatalog, Resolve-CxSelection, Get-CxActiveControlSet, Test-CxVault, Write-CxTextAtomic, Write-CxJsonAtomic, Get-CxCurrentShellMode, Compare-CxValueEquals, Get-CxRegEntry, Set-CxRegEntryRaw, Get-CxState, Get-CxHistory
