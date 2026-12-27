function Get-SwPackageField {
    param($Entry, [string]$Key)
    if ($Entry.PSObject.Properties[$Key]) { return $Entry.$Key }
}

function Test-SwPackageServerCore {
    $os = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name InstallationType
    return $os.InstallationType -eq 'Server Core'
}

function Export-SwPackageManifest {
    param($Context)
    $components = foreach ($name in 'desktop','connect') {
        $current = Get-SwComponent -Name $name
        $entry = [ordered]@{ name = $name; state = 'absent' }
        if ($current.installed) {
            $entry.state = 'present'
            $parsed = $null
            if ([version]::TryParse($current.version, [ref]$parsed)) {
                $entry.version = $parsed.ToString()
            }
        }
        [pscustomobject]$entry
    }
    $settings = [ordered]@{}
    foreach ($key in 'provider','logLevel','noColor','ascii') {
        if ($Context.Config.ContainsKey($key)) { $settings[$key] = $Context.Config[$key] }
    }
    $data = [pscustomobject]@{ schemaVersion = 1; components = $components; settings = [pscustomobject]$settings }
    New-SwResult -Command export -ExitCode 0 -Message 'Exported component state and CLI settings.' -Data $data
}

function Get-SwPackagePlan {
    param($Context, $Entry)
    $name = $Entry.name
    $remove = $Context.Command -eq 'uninstall' -or ($Context.Command -eq 'apply' -and $Entry.state -eq 'absent')
    $id = Get-SwPackageField $Entry wingetId
    $url = Get-SwPackageField $Entry url
    $target = Get-SwPackageField $Entry version
    $provider = $Context.Provider
    $requested = $Context.Options['Provider']
    if ((!$requested -or $requested -eq 'auto') -and ($remove -or (!$id -and $url))) {
        $provider = 'direct'
    }
    $result = [pscustomobject][ordered]@{
        name = $name; action = 'skip'; exitCode = 0; message = 'Already in requested state.'; changed = $false
    }
    $plan = @{ Entry = $Entry; Provider = $provider; Result = $result }
    $current = Get-SwComponent -Name $name
    $result | Add-Member -NotePropertyName target -NotePropertyValue $(if ($remove) { $current.productCode } elseif ($provider -eq 'winget') { $id } else { $target })
    $dry = $Context.Options.WhatIf
    # A manifest ID alone cannot establish that the ShellWave family is installed.
    if ($remove -and !$current.installed) { return $plan }
    # WinGet export proves neither MSI family nor product code, even at the same version.
    if ($remove -and $provider -eq 'winget') {
        $result.exitCode = 3
        $result.message = 'Cannot verify MSI identity from a WinGet ID. Use --provider direct for removal.'
        return $plan
    }
    if (!$dry -and $provider -eq 'winget' -and $id) {
        if (!$Context.Options.Yes) { throw '2: Pass --yes to accept WinGet agreements.' }
        $inventory = Invoke-SwWingetProvider -Operation GetInstalled -Component $Entry -Context $Context
        if ($inventory.exitCode) {
            $result.exitCode = $inventory.exitCode
            $result.message = $inventory.message
            return $plan
        }
        if ($inventory.installed -and (!$current.installed -or !$current.version -or $inventory.version -ne $current.version)) {
            $result.exitCode = 3
            $result.message = 'WinGet inventory conflicts with MSI registration. Check the package ID and run doctor.'
            return $plan
        }
    }
    if ($remove) {
        $result.action = 'uninstall'
    } elseif (!$current.installed) {
        if ($Context.Command -eq 'update') {
            $result.message = 'Not installed. Use install first.'
            return $plan
        }
        $result.action = 'install'
    } else {
        if ($target) {
            $version = $null
            if (![version]::TryParse($current.version, [ref]$version)) {
                $result.exitCode = 3
                $result.message = 'Cannot compare installed version. Run doctor.'
                return $plan
            }
            if ($version -ge [version]$target) { return $plan }
        } elseif ($Context.Command -ne 'update') { return $plan }
        $result.action = 'upgrade'
    }
    if ($name -eq 'connect' -and $result.action -eq 'upgrade') {
        $issue = Get-SwConnectUpgradeIssue $current
        if ($issue) {
            $result.exitCode = 3
            $result.message = $issue
            return $plan
        }
    }
    if ($name -eq 'connect' -and !$remove -and !(Test-SwConnectInstallAllowed)) {
        $result.exitCode = 3
        $result.message = 'Machine policy blocks Connect installation or upgrade. Check AllowConnectInstall with your administrator.'
        return $plan
    }
    $result.message = "Would $($result.action) $name using $provider."
    if (!$dry) {
        if ($provider -eq 'winget' -and !$id) {
            $result.exitCode = 3
            $result.message = 'Supply --manifest with wingetId for WinGet or use --provider direct.'
        } elseif (!$remove -and $provider -eq 'direct' -and !$url) {
            $result.exitCode = 3
            $result.message = 'Supply --manifest with version, url and sha256 for direct installation.'
        } elseif ($remove -and $name -eq 'connect' -and !$Context.Options.Yes) {
            throw '2: Removing Connect deletes approvals. Pass --yes to confirm.'
        }
    }
    return $plan
}

function Invoke-SwPackages {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Frozen package dispatcher signature.')]
    [CmdletBinding()]
    param([hashtable]$Context)
    $command = $Context.Command
    if ($command -eq 'export') { return Export-SwPackageManifest $Context }
    $options = $Context.Options
    $path = $options.Manifest
    $names = $Context.Operands
    $settings = @()
    if ($command -eq 'apply') {
        if ($names.Count) {
            if ($path) { throw '2: Specify the manifest path only once.' }
            $path = $names[0]
            $names = @()
        }
        if (!$path) { throw '2: Supply a manifest path for apply.' }
    }
    $selected = @{}
    foreach ($name in $names) {
        if ($name -notin 'desktop','connect') { throw '2: Expected desktop or connect.' }
        if ($selected.ContainsKey($name)) { throw '2: Duplicate component selection.' }
        $selected[$name] = $true
    }
    if ($path) {
        $manifest = Read-SwManifest -Path $path
        $entries = $manifest.components
        # Resolve the entire selection before inventory or provider calls.
        if ($selected.Count) {
            $entries = @($entries | Where-Object { $selected.ContainsKey($_.name) })
            if ($entries.Count -ne $selected.Count) { throw '2: A selected component is missing from the manifest.' }
        }
        if ($command -eq 'apply') {
            $config = Get-SwPackageField $manifest settings
            if ($null -ne $config) { $settings = @($config.PSObject.Properties) }
        }
    } else {
        if (!$names.Count) {
            if (Test-SwPackageServerCore) { throw '2: Specify a component or manifest on Server Core.' }
            $names = @('desktop')
        }
        $entries = foreach ($name in $names) {
            [pscustomobject]@{ name = $name; state = $(if ($command -eq 'uninstall') { 'absent' } else { 'present' }) }
        }
    }

    # Finish validation and inventory for the whole request before any writes.
    $plans = @(
        foreach ($entry in $entries) { Get-SwPackagePlan -Context $Context -Entry $entry }
        foreach ($setting in $settings) {
            $argsConfig = @{ Key = $setting.Name; Value = $setting.Value; Scope = $options.Scope }
            $pending = Set-SwConfig @argsConfig -DryRun $true
            $result = [pscustomobject][ordered]@{
                name = $setting.Name; action = 'skip'; exitCode = 0; message = 'Setting already matches.'; changed = $false
            }
            if ($pending) { $result.action = 'set'; $result.message = 'Would configure setting.' }
            @{ Config = $argsConfig; Result = $result }
        }
    )
    $blocked = @($plans | Where-Object { $_.Result.exitCode }).Count -gt 0
    $done = 0
    $operations = @(
        foreach ($plan in $plans) {
            $op = $plan.Result
            if ($Context['Progress']) { $null = & $Context['Progress'] "$($op.action) $($op.name)" ([int](100 * $done / $plans.Count)) }
            if ($op.action -ne 'skip' -and !$op.exitCode) {
                if ($blocked) {
                    $plan.Blocked = $true
                    $op.action = 'skip'
                    $op.message = 'Skipped because another operation blocked execution.'
                } elseif (!$options.WhatIf) {
                    try {
                        if ($plan.ContainsKey('Config')) {
                            $argsConfig = $plan.Config
                            $op.changed = Set-SwConfig @argsConfig -DryRun $false
                            $op.message = 'Setting applied.'
                        } else {
                            if ($op.name -eq 'connect' -and $op.action -in 'install','upgrade') {
                                # Recheck after earlier operations and before either provider can mutate.
                                $blocked = $true
                                if (!(Test-SwConnectInstallAllowed)) { throw '3: Machine policy no longer permits Connect installation or upgrade.' }
                                $issue = Get-SwConnectUpgradeIssue (Get-SwComponent -Name connect)
                                if ($issue) { throw "3: $issue" }
                                $blocked = $false
                            }
                            $request = @{ Operation = [cultureinfo]::InvariantCulture.TextInfo.ToTitleCase($op.action); Component = $plan.Entry; Context = $Context }
                            if ($plan.Provider -eq 'direct') { $reply = Invoke-SwDirectProvider @request }
                            else { $reply = Invoke-SwWingetProvider @request }
                            $op.exitCode = $reply.exitCode
                            $op.message = $reply.message
                            $op.changed = $reply.changed
                            if ($reply.unknown) {
                                $plan.Unknown = $true
                                $blocked = $true
                                if ($reply.pendingInstaller) { $op | Add-Member -NotePropertyName pendingInstaller -NotePropertyValue $reply.pendingInstaller }
                            }
                        }
                    } catch {
                        $op.exitCode = 1
                        $op.message = 'Operation failed. Run doctor.'
                        if ($_.Exception.Message -match '^([236]): (.+)$') {
                            $op.exitCode = [int]$Matches[1]
                            $op.message = $Matches[2]
                        }
                    }
                }
            }
            $outcome = if ($op.exitCode -eq 5) { 'rebootRequired' }
            elseif ($op.exitCode) { 'failed' }
            elseif ($op.changed) { 'changed' }
            elseif ($op.action -ne 'skip' -and $options.WhatIf) { 'planned' }
            else { 'unchanged' }
            if ($plan.ContainsKey('Blocked')) { $outcome = 'blocked' }
            if ($plan.ContainsKey('Unknown')) { $outcome = 'unknown' }
            $op | Add-Member -NotePropertyName outcome -NotePropertyValue $outcome
            $op | Add-Member -NotePropertyName provider -NotePropertyValue $plan.Provider
            $done++
            $op
        }
    )
    if ($Context['Progress']) { $null = & $Context['Progress'] 'Finished' 100 }
    $changed = @($operations | Where-Object { $_.changed }).Count -gt 0
    $failed = @($operations | Where-Object { $_.exitCode -notin 0,5 })
    $code = 0
    $message = "Processed $done operations."
    if ($options.WhatIf) { $message = "Planned $done operations." }
    if ($failed.Count) {
        $code = $failed[0].exitCode
        if ($changed) { $code = 4 }
        $message = $failed[0].message
    } elseif (@($operations | Where-Object { $_.exitCode -eq 5 }).Count) {
        $code = 5
        $message = 'Restart required.'
    }
    New-SwResult -Command $command -ExitCode $code -Message $message -Changed $changed -Data @{ operations = $operations; preview = [bool]$options.WhatIf }
}
