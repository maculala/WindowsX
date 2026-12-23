# Offline-only Windows module servicing. User packages have a separate catalog.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:ManifestRoot = Join-Path $PSScriptRoot 'manifests'
$script:ValidCategories = @(
    'Core Components', 'System Services', 'Desktop Components', 'Gaming Components',
    'Multimedia Components', 'Networking Components', 'Development Components',
    'Security Components', 'Optional Applications', 'Compatibility'
)

function Get-CxPropList {
    param($Object, [string]$Name)
    if (-not $Object) { return @() }
    $prop = $Object.PSObject.Properties[$Name]
    if (-not $prop -or $null -eq $prop.Value) { return @() }
    @($prop.Value)
}

function Get-CxModule {
    [CmdletBinding()]
    param(
        [string]$Id,
        [string]$ManifestRoot = $script:ManifestRoot
    )

    if ($Id -and $Id -cnotmatch '^[a-z0-9][a-z0-9-]{0,62}$') { throw 'Invalid module id' }
    $files = if ($Id) {
        $path = Join-Path $ManifestRoot "$Id.json"
        if (-not (Test-Path -LiteralPath $path)) { throw "Module not found: $Id" }
        Get-Item -LiteralPath $path
    } else {
        Get-ChildItem -LiteralPath $ManifestRoot -Filter '*.json'
    }

    foreach ($file in $files) {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked manifest: $file" }
        $manifest = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json
        if ($Id -and $manifest.id -cne $Id) { throw "Wrong manifest for $Id" }
        $manifest | Add-Member -NotePropertyName '_path' -NotePropertyValue $file.FullName -Force
        $manifest
    }
}

function Test-CxManifests {
    [CmdletBinding()]
    param([string]$ManifestRoot = $script:ManifestRoot)

    $issues = New-Object System.Collections.Generic.List[string]
    $modules = @{}
    foreach ($m in Get-CxModule -ManifestRoot $ManifestRoot) {
        if (!$m.PSObject.Properties['id'] -or $m.id -cnotmatch '^[a-z0-9][a-z0-9-]{0,62}$') { $issues.Add("$($m._path): missing id") ; continue }
        if ($modules.ContainsKey($m.id)) { $issues.Add("duplicate id: $($m.id)") }
        $modules[$m.id] = $m
    }

    foreach ($m in $modules.Values) {
        $missing = @('name','version','category','description','restore','protected','removable','services','permissions','requirements','dependsOn','sizeMB','removal' | Where-Object { !$m.PSObject.Properties[$_] })
        if ($missing.Count) { $issues.Add("$($m.id): missing $missing"); continue }
        if ($m.protected -isnot [bool] -or $m.removable -isnot [bool] -or $m.protected -eq $m.removable) {
            $issues.Add("$($m.id): ambiguous protection")
        }
        foreach ($field in 'dependsOn','services','permissions') {
            if ($m.$field -isnot [array]) { $issues.Add("$($m.id): expected array '$field'") }
        }
        foreach ($dep in $m.dependsOn) {
            if (!$dep -or !$modules.ContainsKey($dep)) { $issues.Add("$($m.id): invalid dependency '$dep'") }
        }
        foreach ($field in 'name', 'version', 'category', 'description', 'restore') {
            if (-not $m.$field) { $issues.Add("$($m.id): empty field '$field'") }
        }
        if ($script:ValidCategories -notcontains $m.category) {
            $issues.Add("$($m.id): unknown category '$($m.category)'")
        }
        if ($m.id -ne [IO.Path]::GetFileNameWithoutExtension($m._path)) {
            $issues.Add("$($m.id): id does not match file name")
        }
        $protected = [bool]$m.protected
        $removalCount = @(Get-CxPropList $m.removal 'appx').Count +
                        @(Get-CxPropList $m.removal 'capabilities').Count +
                        @(Get-CxPropList $m.removal 'features').Count
        if ($protected -and $removalCount -gt 0) {
            $issues.Add("$($m.id): protected module must not declare removal targets")
        }
        if (-not $protected -and $removalCount -eq 0) {
            $issues.Add("$($m.id): removable module declares no removal targets")
        }
    }

    # Resolve leaves first. Cycles cannot be removed by this process.
    if (!$issues.Count) {
        $resolved = @{}
        do {
            $previous = $resolved.Count
            foreach ($m in $modules.Values) {
                if (!@($m.dependsOn | Where-Object { !$resolved.ContainsKey($_) }).Count) {
                    $resolved[$m.id] = $true
                }
            }
        } while ($resolved.Count -gt $previous)
        foreach ($id in $modules.Keys) {
            if (!$resolved.ContainsKey($id)) { $issues.Add("$id depends on a cycle") }
        }
    }
    [pscustomobject]@{
        ModuleCount = $modules.Count
        Issues = $issues.ToArray()
        Ok = ($issues.Count -eq 0)
    }
}

function Get-CxModuleDependents {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Id)

    Get-CxModule | Where-Object { @(Get-CxPropList $_ 'dependsOn') -contains $Id } | ForEach-Object { $_.id }
}

function Write-CxJournal {
    param(
        [Parameter(Mandatory)][string]$JournalPath,
        [Parameter(Mandatory)][hashtable]$Entry
    )
    $dir = Split-Path -Parent $JournalPath
    if ($dir) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $Entry['timestamp'] = (Get-Date).ToString('o')
    $Entry['host'] = $env:COMPUTERNAME
    $Entry | ConvertTo-Json -Compress -Depth 6 |
        Add-Content -LiteralPath $JournalPath -Encoding utf8
}

function Remove-CxModule {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$ImagePath,
        [string]$JournalPath,
        [switch]$DryRun
    )
    $validation = Test-CxManifests
    if (!$validation.Ok) { throw ($validation.Issues -join ', ') }
    $module = Get-CxModule -Id $Id
    if ($module.protected -or !$module.removable -or $module.permissions -notcontains 'offline-servicing') {
        throw "Module '$Id' is protected"
    }
    $dependents = @(Get-CxModuleDependents -Id $Id)
    if ($dependents.Count) { throw "Module '$Id' is required by $dependents" }
    $ImagePath = (Resolve-Path -LiteralPath $ImagePath).ProviderPath
    $mounts = @(Get-WindowsImage -Mounted | Where-Object {
        $_.Path.TrimEnd('\') -eq $ImagePath.TrimEnd('\') -and $_.MountStatus -eq 'Ok' -and $_.MountMode -eq 'ReadWrite'
    })
    if ($mounts.Count -ne 1) { throw "Expected a mounted writable offline Windows image: $ImagePath" }
    if (!$JournalPath) { $JournalPath = Join-Path (Split-Path -Parent $ImagePath) 'module-journal.jsonl' }
    $planned = New-Object System.Collections.Generic.List[object]
    foreach ($pattern in (Get-CxPropList $module.removal 'appx')) {
        foreach ($app in Get-AppxProvisionedPackage -Path $ImagePath) {
            if ($app.DisplayName -eq $pattern) {
                $planned.Add([pscustomobject]@{Kind='appx';Target=$app.PackageName})
            }
        }
    }
    foreach ($pattern in (Get-CxPropList $module.removal 'capabilities')) {
        foreach ($cap in Get-WindowsCapability -Path $ImagePath) {
            if ($cap.State -eq 'Installed' -and ($cap.Name.Split('~')[0] -eq $pattern -or $cap.Name -eq $pattern)) {
                $planned.Add([pscustomobject]@{Kind='capability';Target=$cap.Name})
            }
        }
    }
    foreach ($pattern in (Get-CxPropList $module.removal 'features')) {
        foreach ($feature in Get-WindowsOptionalFeature -Path $ImagePath) {
            if ($feature.State -eq 'Enabled' -and $feature.FeatureName -eq $pattern) {
                $planned.Add([pscustomobject]@{Kind='feature';Target=$feature.FeatureName})
            }
        }
    }
    $removed = 0
    foreach ($item in $planned) {
        if ($DryRun -or !$PSCmdlet.ShouldProcess($ImagePath,"Remove $($item.Target)")) { continue }
        $entry = @{
            transaction=[guid]::NewGuid().ToString()
            action='remove'; module=$Id; kind=$item.Kind; target=$item.Target
            scope=$ImagePath; undo=$module.restore; phase='prepare'
        }
        Write-CxJournal $JournalPath $entry
        try {
            switch ($item.Kind) {
                'appx' { Remove-AppxProvisionedPackage -Path $ImagePath -PackageName $item.Target | Out-Null }
                'capability' { Remove-WindowsCapability -Path $ImagePath -Name $item.Target | Out-Null }
                'feature' { Disable-WindowsOptionalFeature -Path $ImagePath -FeatureName $item.Target | Out-Null }
            }
        } catch {
            $entry.phase='failed'
            $entry.error=$_.Exception.Message
            Write-CxJournal $JournalPath $entry
            throw
        }
        $entry.phase='applied'
        Write-CxJournal $JournalPath $entry
        $removed++
    }
    [pscustomobject]@{Id=$Id; Removed=$removed; Planned=$planned.Count; DryRun=[bool]$DryRun; Targets=$planned.ToArray()}
}

function New-CxRestorePoint {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param([string]$Description = 'Core X module change')
    if (!$PSCmdlet.ShouldProcess($Description, 'Create system restore point')) { return }
    $previous = @(Get-ComputerRestorePoint | ForEach-Object { $_.SequenceNumber })
    Checkpoint-Computer -Description $Description -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
    $created = @(Get-ComputerRestorePoint | Where-Object {
        $_.SequenceNumber -notin $previous -and $_.Description -eq $Description
    })
    if (!$created.Count) { throw 'Windows did not confirm a new restore point' }
    $created
}

Export-ModuleMember -Function Get-CxModule, Test-CxManifests, Get-CxModuleDependents,
    Remove-CxModule, New-CxRestorePoint, Write-CxJournal
