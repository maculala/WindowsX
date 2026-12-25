# Pester 3.4 tests for CoreXEngine (Windows PowerShell 5.1). No live system changes: fake registry/service state.
$root = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'system\engine\CoreXEngine.psm1') -Force
$catalogPath = Join-Path $root 'catalog\components.json'
$fixturePath = Join-Path $root 'tests\fixtures\fake-system.json'
$selectionsDir = Join-Path $root 'catalog\selections'
$engineScript = Join-Path $root 'system\engine\CoreXEngine.ps1'

function New-CxTestEnv {
    param([string]$Name, [switch]$AppxPresent)
    $dir = Join-Path $env:TEMP ('corex-engine-test-' + $Name + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void](New-Item -ItemType Directory -Path $dir -Force)
    $fakePath = Join-Path $dir 'fake-system.json'
    if ($AppxPresent) {
        $fake = Get-Content -LiteralPath $fixturePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $fake.appx.'Microsoft.WindowsStore' = $true
        $fake | ConvertTo-Json -Depth 14 | Set-Content -LiteralPath $fakePath -Encoding UTF8
    } else {
        [IO.File]::Copy($fixturePath, $fakePath)
    }
    return @{ Dir = $dir; Fake = $fakePath; Vault = (Join-Path $dir 'vault.wim'); Manifest = (Join-Path $dir 'vault.manifest.json') }
}

function Invoke-CxTestEngine {
    param([hashtable]$Env, [hashtable]$Params)
    $base = @{ FakeSystem = $Env.Fake; StateDir = $Env.Dir; CoreXRoot = $root; Catalog = $catalogPath; VaultPath = $Env.Vault; ManifestPath = $Env.Manifest; NoReboot = $true }
    foreach ($k in $Params.Keys) { $base[$k] = $Params[$k] }
    return (Invoke-CxMain @base)
}

function Get-FakeJson {
    param([string]$Path)
    return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Get-FakeRegValue {
    param([string]$Path, [string]$Hive, [string]$Key, [string]$Name)
    $f = Get-FakeJson $Path
    $kp = $f.registry.PSObject.Properties["$Hive\$Key"]
    if ($null -eq $kp) { return $null }
    $vp = $kp.Value.PSObject.Properties[$Name]
    if ($null -eq $vp) { return $null }
    return $vp.Value.value
}

function Get-FakeMapValue {
    param([string]$Path, [string]$Section, [string]$Key)
    $f = Get-FakeJson $Path
    $kp = $f.$Section.PSObject.Properties[$Key]
    if ($null -eq $kp) { return $null }
    return $kp.Value
}

function New-CxSelectionFile {
    param([string]$Dir, [string]$Name, [string]$Shell, [string[]]$Enabled)
    $path = Join-Path $Dir $Name
    [ordered]@{ schema = 'corex/selection.v1'; profile = $null; shellMode = $Shell; enabled = @($Enabled) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $path -Encoding UTF8
    return $path
}

function Get-FileSha {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

Describe 'CoreXEngine state and catalog' {
    It 'writes JSON atomically without leaving a .tmp file' {
        $dir = Join-Path $env:TEMP ('corex-atomic-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void](New-Item -ItemType Directory -Path $dir -Force)
        $p = Join-Path $dir 'state.json'
        Write-CxJsonAtomic -Path $p -Object @{ schema = 'corex/state.v1'; n = 1 }
        (Test-Path -LiteralPath $p) | Should Be $true
        (Test-Path -LiteralPath ($p + '.tmp')) | Should Be $false
        $read = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
        $read.n | Should Be 1
        Write-CxJsonAtomic -Path $p -Object @{ schema = 'corex/state.v1'; n = 2 }
        (Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json).n | Should Be 2
        (Test-Path -LiteralPath ($p + '.tmp')) | Should Be $false
    }

    It 'resolves catalog selections, requires closure and shell validation' {
        $env = New-CxTestEnv 'resolve'
        Initialize-CxEngine -StateDir $env.Dir -CoreXRoot $root -CatalogPath $catalogPath -FakeSystemPath $env.Fake -Phases @('all')
        $cat = Get-CxCatalog
        $gaming = Resolve-CxSelection -Catalog $cat -SelectionPath (Join-Path $selectionsDir 'gaming.json')
        ($gaming.enabled -contains 'xbox') | Should Be $true
        ($gaming.enabled -contains 'store') | Should Be $true
        ($gaming.enabled -contains 'shell_winrust_only') | Should Be $true
        ($gaming.enabled -contains 'app_user_services') | Should Be $false
        $selConflict = New-CxSelectionFile -Dir $env.Dir -Name 'conflict.json' -Shell 'stock_explorer' -Enabled @('shell_stock_explorer', 'store', 'app_user_services')
        { Resolve-CxSelection -Catalog $cat -SelectionPath $selConflict } | Should Throw
        $selTwoShells = New-CxSelectionFile -Dir $env.Dir -Name 'two-shells.json' -Shell 'stock_explorer' -Enabled @('shell_stock_explorer', 'shell_light_explorer')
        { Resolve-CxSelection -Catalog $cat -SelectionPath $selTwoShells } | Should Throw
        $selMismatch = New-CxSelectionFile -Dir $env.Dir -Name 'mismatch.json' -Shell 'stock_explorer' -Enabled @('shell_winrust_only')
        { Resolve-CxSelection -Catalog $cat -SelectionPath $selMismatch } | Should Throw
    }

    It 'keeps Defender and WinRust catalog invariants' {
        $cat = Get-Content -LiteralPath $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $def = $cat.modules | Where-Object { $_.id -eq 'defender' }
        foreach ($op in @($def.remove) + @($def.restore)) {
            @('registry_set', 'registry_delete', 'registry_restore_baseline', 'service_start_set', 'service_restore_baseline') -contains $op.op | Should Be $true
        }
        $shellOp = ($cat.modules | Where-Object { $_.id -eq 'shell_winrust_only' }).restore | Where-Object { $_.op -eq 'winrust_install' }
        ($shellOp.exclude -contains 'rust-search') | Should Be $true
        ($shellOp.exclude -contains 'debloat') | Should Be $true
        ($shellOp.exclude -contains 'purge') | Should Be $true
        ($shellOp.plugins -contains 'rust-search') | Should Be $false
        ($shellOp.plugins -contains 'debloat') | Should Be $false
        ($shellOp.plugins -contains 'purge') | Should Be $false
        ($shellOp.PSObject.Properties.Name -contains 'preseed_autorestart') | Should Be $false
        $bg = $cat.modules | Where-Object { $_.id -eq 'background_services' }
        (@($bg.restore | Where-Object { $_.op -eq 'service_start_set' -and $_.name -eq 'InventorySvc' }).Count) | Should Be 1
        @($bg.remove | Where-Object { $_.op -eq 'service_restore_baseline' -and $_.name -eq 'InventorySvc' }).Count | Should Be 1
    }
}

Describe 'CoreXEngine apply, undo, restore, verify' {
    It 'DryRun lists operations and changes nothing' {
        $env = New-CxTestEnv 'dryrun'
        $fakeBefore = Get-FileSha $env.Fake
        $r = Invoke-CxTestEngine $env @{ ApplyPlan = $true; Selection = (Join-Path $selectionsDir 'remove_all_stock.json'); DryRun = $true }
        $r.exitCode | Should Be 0
        $r.result.dryRun | Should Be $true
        ($r.result.ops.Count -gt 80) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $env.Dir 'state.json')) | Should Be $false
        (Get-FileSha $env.Fake) | Should Be $fakeBefore
    }

    It 'remove_all_stock applies, verifies, and UndoLast returns exactly to baseline' {
        $env = New-CxTestEnv 'undo'
        $sel = Join-Path $selectionsDir 'remove_all_stock.json'
        $fakeBefore = Get-FileSha $env.Fake
        $r = Invoke-CxTestEngine $env @{ ApplyPlan = $true; Selection = $sel }
        $r.exitCode | Should Be 0
        $r.result.ok | Should Be $true
        (Get-FakeRegValue -Path $env.Fake -Hive 'SYSTEM' -Key 'ControlSet001\Services\Audiosrv' -Name 'Start') | Should Be 4
        (Get-FakeRegValue -Path $env.Fake -Hive 'SYSTEM' -Key 'ControlSet001\Services\WinDefend' -Name 'Start') | Should Be 4
        (Get-FakeRegValue -Path $env.Fake -Hive 'SOFTWARE' -Key 'Policies\Microsoft\Windows Defender' -Name 'DisableAntiSpyware') | Should Be 1
        (Get-FakeMapValue -Path $env.Fake -Section 'features' -Key 'Microsoft-Hyper-V-All') | Should Be 'Disabled'
        ((Get-FakeJson $env.Fake).hosts -match 'CoreX-WU-Block') | Should Be $true
        ((Get-FakeJson $env.Fake).files.'C:\Program Files (x86)\Microsoft\Edge\Application') | Should Be $false
        (Test-Path -LiteralPath (Join-Path $env.Dir 'state.json')) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $env.Dir 'history.json')) | Should Be $true

        $v = Invoke-CxTestEngine $env @{ VerifySelection = $true; Selection = $sel }
        $v.exitCode | Should Be 0
        $v.result.ok | Should Be $true

        $u = Invoke-CxTestEngine $env @{ UndoLast = $true }
        $u.exitCode | Should Be 0
        $u.result.ok | Should Be $true
        (Get-FakeRegValue -Path $env.Fake -Hive 'SYSTEM' -Key 'ControlSet001\Services\Audiosrv' -Name 'Start') | Should Be 3
        (Get-FakeRegValue -Path $env.Fake -Hive 'SYSTEM' -Key 'ControlSet001\Services\WinDefend' -Name 'Start') | Should Be 2
        (Get-FakeRegValue -Path $env.Fake -Hive 'SOFTWARE' -Key 'Policies\Microsoft\Windows Defender' -Name 'DisableAntiSpyware') | Should Be $null
        (Get-FakeMapValue -Path $env.Fake -Section 'features' -Key 'Microsoft-Hyper-V-All') | Should Be 'Enabled'
        ((Get-FakeJson $env.Fake).hosts -match 'CoreX-WU-Block') | Should Be $false
        ((Get-FakeJson $env.Fake).files.'C:\Program Files (x86)\Microsoft\Edge\Application') | Should Be $true
        $vv = Invoke-CxTestEngine $env @{ VerifyAll = $true }
        $vv.exitCode | Should Be 0
        $vv.result.ok | Should Be $true
        $state = Get-Content -LiteralPath (Join-Path $env.Dir 'state.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        (@($state.modules.PSObject.Properties).Count) | Should Be 0
    }

    It 'ultra_light expands per-user templates and RestoreAll gives baseline diff 0' {
        $env = New-CxTestEnv 'ultra'
        $fakeBefore = Get-FileSha $env.Fake
        $r = Invoke-CxTestEngine $env @{ ApplyPlan = $true; Profile = 'ultra_light' }
        $r.exitCode | Should Be 0
        $r.result.ok | Should Be $true
        (Get-FakeRegValue -Path $env.Fake -Hive 'SYSTEM' -Key 'ControlSet001\Control' -Name 'SvcHostSplitThresholdInKB') | Should Be 67108864
        foreach ($svc in 'WpnUserService', 'WpnUserService_4e87f', 'CDPUserSvc_4e87f', 'cbdhsvc_4e87f', 'UdkUserSvc_4e87f') {
            (Get-FakeRegValue -Path $env.Fake -Hive 'SYSTEM' -Key "ControlSet001\Services\$svc" -Name 'Start') | Should Be 4
        }
        foreach ($svc in 'UnistoreSvc_4e87f', 'UserDataSvc_4e87f', 'OneSyncSvc_4e87f', 'PimIndexMaintenanceSvc_4e87f', 'BcastDVRUserService_4e87f') {
            (Get-FakeRegValue -Path $env.Fake -Hive 'SYSTEM' -Key "ControlSet001\Services\$svc" -Name 'Start') | Should Be 4
        }
        (Get-FakeRegValue -Path $env.Fake -Hive 'SYSTEM' -Key 'ControlSet001\Services\BluetoothUserService_4e87f' -Name 'Start') | Should Be 4
        (Get-FakeRegValue -Path $env.Fake -Hive 'SYSTEM' -Key 'ControlSet001\Services\PrintWorkflowUserSvc_4e87f' -Name 'Start') | Should Be 4
        (Get-FakeRegValue -Path $env.Fake -Hive 'HKCU' -Key 'Software\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name 'Shell') | Should Match 'rs-shell'
        $installed = @((Get-FakeJson $env.Fake).winrust.installedPlugins)
        ($installed -contains 'topbar') | Should Be $true
        ($installed -contains 'rust-explorer') | Should Be $true
        ($installed -contains 'rust-search') | Should Be $false
        ($installed -contains 'debloat') | Should Be $false
        ($installed -contains 'purge') | Should Be $false
        (Get-FakeRegValue -Path $env.Fake -Hive 'SYSTEM' -Key 'ControlSet001\Services\wpnsuserservice_4e87f' -Name 'Start') | Should Be $null

        $v = Invoke-CxTestEngine $env @{ VerifySelection = $true; Profile = 'ultra_light' }
        @($v.result.diffs | Where-Object { $_.module -eq 'windows_update' }).Count | Should Be 0

        $res = Invoke-CxTestEngine $env @{ RestoreAll = $true }
        $res.exitCode | Should Be 0
        $res.result.ok | Should Be $true
        $vv = Invoke-CxTestEngine $env @{ VerifyAll = $true }
        $vv.exitCode | Should Be 0
        $vv.result.ok | Should Be $true
        (Get-FakeRegValue -Path $env.Fake -Hive 'SYSTEM' -Key 'ControlSet001\Services\WpnUserService_4e87f' -Name 'Start') | Should Be 3
        (Get-FakeRegValue -Path $env.Fake -Hive 'SYSTEM' -Key 'ControlSet001\Services\WinDefend' -Name 'Start') | Should Be 2
        (Get-FakeRegValue -Path $env.Fake -Hive 'HKCU' -Key 'Software\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name 'Shell') | Should Be $null
        (Get-FakeRegValue -Path $env.Fake -Hive 'SYSTEM' -Key 'ControlSet001\Control' -Name 'SvcHostSplitThresholdInKB') | Should Be 3670016
        ((Get-FakeJson $env.Fake).winrust.installedPlugins.Count) | Should Be 0
        $state = Get-Content -LiteralPath (Join-Path $env.Dir 'state.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $state.restoredAll | Should Be $true
    }

    It 'detects drift and repairs it with RestoreAll' {
        $env = New-CxTestEnv 'drift'
        $sel = Join-Path $selectionsDir 'remove_all_stock.json'
        $r = Invoke-CxTestEngine $env @{ ApplyPlan = $true; Selection = $sel }
        $r.exitCode | Should Be 0
        $res0 = Invoke-CxTestEngine $env @{ RestoreAll = $true }
        $res0.exitCode | Should Be 0
        $ok0 = Invoke-CxTestEngine $env @{ VerifyAll = $true }
        $ok0.exitCode | Should Be 0
        $f = Get-Content -LiteralPath $env.Fake -Raw -Encoding UTF8 | ConvertFrom-Json
        $f.registry.'SYSTEM\ControlSet001\Services\Audiosrv'.Start.value = 2
        $f | ConvertTo-Json -Depth 14 | Set-Content -LiteralPath $env.Fake -Encoding UTF8
        $v = Invoke-CxTestEngine $env @{ VerifyAll = $true }
        $v.exitCode | Should Be 1
        @($v.result.diffs | Where-Object { $_.kind -eq 'service' -and $_.name -eq 'Audiosrv' }).Count | Should Be 1
        $res = Invoke-CxTestEngine $env @{ RestoreAll = $true }
        $res.exitCode | Should Be 0
        $vv = Invoke-CxTestEngine $env @{ VerifyAll = $true }
        $vv.exitCode | Should Be 0
    }

    It 'VerifyDrift checks state.json, detects manual drift, and uses baseline mode after RestoreAll' {
        $env = New-CxTestEnv 'verify-drift'
        $sel = Join-Path $selectionsDir 'remove_all_stock.json'
        $r = Invoke-CxTestEngine $env @{ ApplyPlan = $true; Selection = $sel }
        $r.exitCode | Should Be 0
        $d0 = Invoke-CxTestEngine $env @{ VerifyDrift = $true }
        $d0.exitCode | Should Be 0
        $d0.result.ok | Should Be $true
        $d0.result.mode | Should Be 'state'
        @($d0.result.diffs).Count | Should Be 0
        $f = Get-Content -LiteralPath $env.Fake -Raw -Encoding UTF8 | ConvertFrom-Json
        $f.registry.'SYSTEM\ControlSet001\Services\Audiosrv'.Start.value = 2
        $f | ConvertTo-Json -Depth 14 | Set-Content -LiteralPath $env.Fake -Encoding UTF8
        $d1 = Invoke-CxTestEngine $env @{ VerifyDrift = $true }
        $d1.exitCode | Should Be 1
        $d1.result.ok | Should Be $false
        $d1.result.drift | Should Be $true
        (@($d1.result.diffs | Where-Object { $_.module -eq 'audio' }).Count -ge 1) | Should Be $true
        $res = Invoke-CxTestEngine $env @{ RestoreAll = $true }
        $res.exitCode | Should Be 0
        $d2 = Invoke-CxTestEngine $env @{ VerifyDrift = $true }
        $d2.exitCode | Should Be 0
        $d2.result.ok | Should Be $true
        $d2.result.mode | Should Be 'baseline'
    }

    It 'missing vault fails ApplyPlan and RestoreAll without corrupting state.json' {
        $env = New-CxTestEnv 'vault-apply' -AppxPresent
        $sel = Join-Path $selectionsDir 'remove_all_stock.json'
        $r = Invoke-CxTestEngine $env @{ ApplyPlan = $true; Selection = $sel }
        $r.exitCode | Should Be 0
        $statePath = Join-Path $env.Dir 'state.json'
        $histPath = Join-Path $env.Dir 'history.json'
        $stateBefore = Get-FileSha $statePath
        $histBefore = Get-FileSha $histPath
        $fakeBefore = Get-FileSha $env.Fake
        $storeSel = New-CxSelectionFile -Dir $env.Dir -Name 'store-on.json' -Shell 'stock_explorer' -Enabled @('shell_stock_explorer', 'store')
        $bad = Invoke-CxTestEngine $env @{ ApplyPlan = $true; Selection = $storeSel }
        $bad.exitCode | Should Be 1
        $bad.result.ok | Should Be $false
        ($bad.result.error -match 'vault') | Should Be $true
        (Get-FileSha $statePath) | Should Be $stateBefore
        (Get-FileSha $histPath) | Should Be $histBefore
        (Get-FileSha $env.Fake) | Should Be $fakeBefore

        $res = Invoke-CxTestEngine $env @{ RestoreAll = $true }
        $res.exitCode | Should Be 1
        ($res.result.error -match 'vault') | Should Be $true
        (Get-FileSha $statePath) | Should Be $stateBefore
        (Get-FileSha $env.Fake) | Should Be $fakeBefore
    }

    It 'SkipIfNoChange (self-heal) does not add an empty transaction, so UndoLast targets the real apply' {
        $env = New-CxTestEnv 'skip-nochange'
        $sel = Join-Path $selectionsDir 'remove_all_stock.json'
        $r = Invoke-CxTestEngine $env @{ ApplyPlan = $true; Selection = $sel }
        $r.exitCode | Should Be 0
        $histPath = Join-Path $env.Dir 'history.json'
        $histBefore = Get-Content -LiteralPath $histPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $countBefore = @($histBefore.transactions).Count
        $statePath = Join-Path $env.Dir 'state.json'
        $stateBefore = Get-FileSha $statePath
        $s = Invoke-CxTestEngine $env @{ ApplyPlan = $true; Selection = $sel; SkipIfNoChange = $true }
        $s.exitCode | Should Be 0
        $s.result.skipped | Should Be $true
        (@((Get-Content -LiteralPath $histPath -Raw -Encoding UTF8 | ConvertFrom-Json).transactions).Count) | Should Be $countBefore
        (Get-FileSha $statePath) | Should Be $stateBefore
        $u = Invoke-CxTestEngine $env @{ UndoLast = $true }
        $u.exitCode | Should Be 0
        $u.result.changesReversed | Should Be ($r.result.changes.Count)
        $vv = Invoke-CxTestEngine $env @{ VerifyAll = $true }
        $vv.exitCode | Should Be 0
    }

    It 'UndoLast skips self-heal tagged transactions and restores restoredAll across undo' {
        $env = New-CxTestEnv 'selfheal-tag'
        $sel = Join-Path $selectionsDir 'remove_all_stock.json'
        $r1 = Invoke-CxTestEngine $env @{ ApplyPlan = $true; Selection = $sel }
        $r1.exitCode | Should Be 0
        $rest = Invoke-CxTestEngine $env @{ RestoreAll = $true }
        $rest.exitCode | Should Be 0
        $r2 = Invoke-CxTestEngine $env @{ ApplyPlan = $true; Selection = $sel }
        $r2.exitCode | Should Be 0
        $sh = Invoke-CxTestEngine $env @{ ApplyPlan = $true; Selection = $sel; HistoryTag = 'self-heal' }
        $sh.exitCode | Should Be 0
        $u = Invoke-CxTestEngine $env @{ UndoLast = $true }
        $u.exitCode | Should Be 0
        $u.result.undoneTransaction | Should Be $r2.result.transactionId
        $state = Get-Content -LiteralPath (Join-Path $env.Dir 'state.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $state.restoredAll | Should Be $true
        $vv = Invoke-CxTestEngine $env @{ VerifyAll = $true }
        $vv.exitCode | Should Be 0
    }

    It 'CLI entry point returns proper exit codes' {
        $env = New-CxTestEnv 'cli'
        $sel = Join-Path $selectionsDir 'remove_all_stock.json'
        $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $engineScript, '-ApplyPlan', '-Selection', $sel, '-FakeSystem', $env.Fake, '-StateDir', $env.Dir, '-CoreXRoot', $root, '-Catalog', $catalogPath, '-VaultPath', $env.Vault, '-ManifestPath', $env.Manifest, '-NoReboot')
        $out = & powershell.exe @args
        $LASTEXITCODE | Should Be 0
        (Test-Path -LiteralPath (Join-Path $env.Dir 'state.json')) | Should Be $true
        $storeSel = New-CxSelectionFile -Dir $env.Dir -Name 'store-on.json' -Shell 'stock_explorer' -Enabled @('shell_stock_explorer', 'store')
        $args2 = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $engineScript, '-ApplyPlan', '-Selection', $storeSel, '-FakeSystem', $env.Fake, '-StateDir', $env.Dir, '-CoreXRoot', $root, '-Catalog', $catalogPath, '-VaultPath', $env.Vault, '-ManifestPath', $env.Manifest, '-NoReboot')
        $out2 = & powershell.exe @args2
        $LASTEXITCODE | Should Be 1
    }
}
