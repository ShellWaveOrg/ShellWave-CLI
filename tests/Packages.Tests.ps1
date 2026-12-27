[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Test doubles only.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter','',Justification='Pester binds mock parameters by name.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments','',Justification='BeforeEach fixtures are consumed by It blocks.')]
param()

BeforeAll {
    . "$PSScriptRoot/../src/Inspect.ps1"
    . "$PSScriptRoot/../src/Packages.ps1"
    function New-SwResult {
        param($Command,$ExitCode,$Message,$Data,[bool]$Changed)
        [pscustomobject]$PSBoundParameters
    }
    function Read-SwManifest { param($Path) }
    function Test-SwConnectInstallAllowed { return $true }
    function Get-SwComponent { param($Name) }
    function Invoke-SwWingetProvider { param($Operation,$Component,$Context) }
    function Invoke-SwDirectProvider { param($Operation,$Component,$Context) }
    function Set-SwConfig { param($Key,$Value,$Scope,$DryRun) }
}

Describe 'Package planning and execution' {
    BeforeEach {
        $ctx = @{
            Command = 'apply'; Operands = @('test.json'); Provider = 'winget'
            Options = @{ Manifest = ''; Scope = 'User'; WhatIf = $false; Yes = $true }
            Config = @{ provider = 'auto'; ascii = $false }
        }
        $desktop = [pscustomobject]@{ name = 'desktop'; state = 'present'; wingetId = 'Example.Desktop' }
        $connect = [pscustomobject]@{ name = 'connect'; state = 'absent' }
        $doc = [pscustomobject]@{ components = @($desktop,$connect) }
        $ok = [pscustomobject]@{ changed = $true; exitCode = 0; message = 'Done' }
        Mock Read-SwManifest { $doc }
        Mock Get-SwConnectFileVersion { [version]'2.0.0' }
        Mock Get-SwComponent { [pscustomobject]@{ installed = ($Name -eq 'connect'); version = '2.0' } }
        Mock Invoke-SwWingetProvider {
            if ($Operation -eq 'GetInstalled') { return [pscustomobject]@{ installed = $false; exitCode = 0 } }
            $ok
        }
        Mock Invoke-SwDirectProvider { $ok }
        Mock Set-SwConfig { $true }
        Mock Test-SwPackageServerCore { $false }
    }

    It 'protects approvals on unsupported Connect builds before any package or setting changes' {
        $connect.state = 'present'
        $connect | Add-Member version '0.32.9'
        $connect | Add-Member wingetId 'Example.Connect'
        $doc | Add-Member settings ([pscustomobject]@{ascii=$true})
        Mock Get-SwComponent { [pscustomobject]@{installed=($Name -eq 'connect');version='0.26.99'} }
        foreach ($preview in $true,$false) {
            $ctx.Options.WhatIf = $preview
            $r = Invoke-SwPackages $ctx
            $r.ExitCode | Should -Be 3
            $r.Message | Should -Match 'approvals'
            $r.Data.operations.outcome -join ',' | Should -Be 'blocked,failed,blocked'
        }
        Should -Invoke Invoke-SwWingetProvider -Times 0 -ParameterFilter { $Operation -ne 'GetInstalled' }
        Should -Invoke Set-SwConfig -Times 0 -ParameterFilter { !$DryRun }
    }

    It 'checks both the registered and executable versions at the approval retention boundary' {
        $current = @{installed=$true;version='0.27.0'}
        Mock Get-SwConnectFileVersion { [version]'0.27.0' }
        Get-SwConnectUpgradeIssue $current | Should -BeNullOrEmpty
        Mock Get-SwConnectFileVersion { [version]'0.26.99' }
        Get-SwConnectUpgradeIssue $current | Should -Match 'approvals'
        Mock Get-SwConnectFileVersion { $null }
        Get-SwConnectUpgradeIssue $current | Should -Match 'doctor'
        $current.version = $null
        Get-SwConnectUpgradeIssue $current | Should -Match 'doctor'
        $current.installed = $false
        Get-SwConnectUpgradeIssue $current | Should -BeNullOrEmpty
    }

    It 'blocks a direct upgrade and subsequent writes if the service version changes after planning' {
        $doc.components = @([pscustomobject]@{name='connect';state='present';version='3.0';url='https://example.org/app.msi';sha256=('a'*64)})
        $doc | Add-Member settings ([pscustomobject]@{ascii=$true})
        $script:reads = 0
        Mock Get-SwConnectFileVersion {
            $script:reads++
            if ($script:reads -eq 1) { return [version]'0.27.0' }
            return [version]'0.26.0'
        }
        $r = Invoke-SwPackages $ctx
        $r.ExitCode | Should -Be 3
        $r.Data.operations.outcome -join ',' | Should -Be 'failed,blocked'
        Should -Invoke Invoke-SwDirectProvider -Times 0
        Should -Invoke Set-SwConfig -Times 0 -ParameterFilter { !$DryRun }
    }

    It 'blocks a prohibited Connect installation before applying any component or setting' {
        Mock Test-SwConnectInstallAllowed { $false }
        Mock Get-SwComponent { [pscustomobject]@{installed=$false} }
        $connect.state = 'present'
        $doc | Add-Member -NotePropertyName settings -NotePropertyValue ([pscustomobject]@{ascii=$true})
        foreach ($preview in $true,$false) {
            $ctx.Options.WhatIf = $preview
            $result = Invoke-SwPackages $ctx
            $result.ExitCode | Should -Be 3
            $result.Message | Should -Match 'AllowConnectInstall'
            $result.Data.operations.outcome -join ',' | Should -Be 'blocked,failed,blocked'
        }
        Should -Invoke Invoke-SwWingetProvider -Times 0 -ParameterFilter { $Operation -ne 'GetInstalled' }
        Should -Invoke Invoke-SwDirectProvider -Times 0
        Should -Invoke Set-SwConfig -Times 0 -ParameterFilter { !$DryRun }
    }

    It 'rechecks Connect policy before upgrade and leaves removal available' {
        $ctx.Command = 'update'
        $ctx.Operands = @('connect')
        $ctx.Options.Manifest = 'test.json'
        $connect | Add-Member -NotePropertyName wingetId -NotePropertyValue 'Example.Connect'
        $script:checks = 0
        Mock Test-SwConnectInstallAllowed { $script:checks++; $script:checks -eq 1 }
        (Invoke-SwPackages $ctx).ExitCode | Should -Be 3
        $script:checks | Should -Be 2
        Should -Invoke Invoke-SwWingetProvider -Times 0 -ParameterFilter { $Operation -eq 'Upgrade' }
        $ctx.Command = 'uninstall'
        (Invoke-SwPackages $ctx).ExitCode | Should -Be 0
        Should -Invoke Invoke-SwDirectProvider -Times 1 -ParameterFilter { $Operation -eq 'Uninstall' }
    }

    It 'limits manifest <verb> to the selected component' -ForEach @(
        @{ verb = 'install'; action = 'install'; installed = $false }
        @{ verb = 'update'; action = 'upgrade'; installed = $true }
        @{ verb = 'uninstall'; action = 'uninstall'; installed = $true }
    ) {
        $ctx.Command = $verb
        $ctx.Operands = @('connect')
        $ctx.Options.Manifest = 'test.json'
        $ctx.Provider = 'direct'
        $doc.components[1] = [pscustomobject]@{ name = 'connect'; state = 'absent'; version = '3.0'; url = 'https://example.org/app.msi'; sha256 = ('a' * 64) }
        Mock Get-SwComponent { [pscustomobject]@{ installed = $installed; version = '2.0' } }
        $r = Invoke-SwPackages $ctx
        $r.Data.operations.Count | Should -Be 1
        $r.Data.operations[0].name | Should -Be 'connect'
        $r.Data.operations[0].action | Should -Be $action
        Should -Invoke Get-SwComponent -Times 0 -ParameterFilter { $Name -eq 'desktop' }
        Should -Invoke Invoke-SwDirectProvider -Exactly -Times 1 -ParameterFilter { $Component.name -eq 'connect' }
        Should -Invoke Invoke-SwWingetProvider -Times 0
    }

    It 'rejects a missing selection before processing the first valid component' {
        $ctx.Command = 'install'
        $ctx.Operands = @('desktop','connect')
        $ctx.Options.Manifest = 'test.json'
        $doc.components = @($desktop)
        { Invoke-SwPackages $ctx } | Should -Throw '2:*missing*'
        Should -Invoke Get-SwComponent -Times 0
        Should -Invoke Invoke-SwWingetProvider -Times 0
    }

    It 'rejects duplicate names before inventory with manifest path "<path>"' -ForEach @(
        @{ path = 'test.json' }
        @{ path = '' }
    ) {
        $ctx.Command = 'uninstall'
        $ctx.Operands = @('connect','Connect')
        $ctx.Options.Manifest = $path
        { Invoke-SwPackages $ctx } | Should -Throw '2:*Duplicate*'
        Should -Invoke Get-SwComponent -Times 0
    }

    It 'uses registration for uninstall without WinGet ID and applies settings' {
        $doc | Add-Member settings ([pscustomobject]@{ ascii = $true })
        $r = Invoke-SwPackages $ctx
        $r.Data.operations.Count | Should -Be 3
        $r.Changed | Should -BeTrue
        Should -Invoke Invoke-SwDirectProvider -Exactly -Times 1 -ParameterFilter { $Operation -eq 'Uninstall' -and $Component.name -eq 'connect' }
        Should -Invoke Invoke-SwWingetProvider -Times 1 -ParameterFilter { $Operation -eq 'Install' }
        Should -Invoke Set-SwConfig -Times 1 -ParameterFilter { !$DryRun -and $Key -eq 'ascii' -and $Value }
    }

    It 'requires confirmation for Connect removal before any installation' {
        $ctx.Options.Yes = $false
        $desktop.PSObject.Properties.Remove('wingetId')
        $desktop | Add-Member url 'https://example.org/app.msi'
        $desktop | Add-Member version '1.0'
        $desktop | Add-Member sha256 ('a' * 64)
        { Invoke-SwPackages $ctx } | Should -Throw '2:*'
        Should -Invoke Invoke-SwDirectProvider -Times 0
    }

    It 'plans offline and reports progress' {
        $ctx.Options.WhatIf = $true
        $progressValues = [Collections.Generic.List[int]]::new()
        $ctx.Progress = { param($text,$percent) $progressValues.Add($percent); 'noise' }
        $r = Invoke-SwPackages $ctx
        $r.Changed | Should -BeFalse
        $progressValues[-1] | Should -Be 100
        Should -Invoke Invoke-SwWingetProvider -Times 0
        Should -Invoke Invoke-SwDirectProvider -Times 0
    }

    It 'preflights missing coordinates before writes' {
        $ctx.Provider = 'direct'
        $r = Invoke-SwPackages $ctx
        $r.ExitCode | Should -Be 3
        $r.Message | Should -Match 'manifest'
        Should -Invoke Invoke-SwDirectProvider -Times 0
    }

    It 'skips newer WinGet versions and matching registrations' {
        Mock Get-SwComponent { [pscustomobject]@{ installed=$true; version='2.0' } }
        $desktop | Add-Member version '1.0'
        $connect.state = 'present'
        Mock Invoke-SwWingetProvider { [pscustomobject]@{ installed = $true; version = '2.0'; exitCode = 0 } }
        $r = Invoke-SwPackages $ctx
        $r.Data.operations.action -join ',' | Should -Be 'skip,skip'
        Should -Invoke Invoke-SwWingetProvider -Exactly -Times 1
    }

    It 'updates only installed entries and selects direct for MSI-only upgrades' {
        $ctx.Command = 'update'
        $ctx.Operands = @()
        $ctx.Options.Manifest = 'test.json'
        $doc.components[1] = [pscustomobject]@{ name = 'connect'; state = 'present'; version = '3.0'; url = 'https://example.org/app.msi'; sha256 = ('a' * 64) }
        $r = Invoke-SwPackages $ctx
        $r.Data.operations.action -join ',' | Should -Be 'skip,upgrade'
        Should -Invoke Invoke-SwDirectProvider -Times 1 -ParameterFilter { $Operation -eq 'Upgrade' }
        Should -Invoke Invoke-SwWingetProvider -Times 0 -ParameterFilter { $Operation -eq 'Install' }
    }

    It 'honors explicit WinGet for MSI-only install and registered removal' {
        $ctx.Options.Provider = 'winget'
        $doc.components[0] = [pscustomobject]@{ name = 'desktop'; state = 'present'; version = '1.0'; url = 'https://example.org/app.msi'; sha256 = ('a' * 64) }
        $r = Invoke-SwPackages $ctx
        $r.Data.operations.exitCode -join ',' | Should -Be '3,3'
        $r.Message | Should -Match 'wingetId'
        Should -Invoke Invoke-SwDirectProvider -Times 0
        Should -Invoke Invoke-SwWingetProvider -Times 0
    }

    It 'requires consent before any WinGet query for <state>' -ForEach @('present' | ForEach-Object { @{ state = $_ } }) {
        $ctx.Options.Yes = $false
        $desktop.state = $state
        $doc.components = @($desktop)
        Mock Get-SwComponent { [pscustomobject]@{ installed = ($state -eq 'absent'); version = '2.0' } }
        { Invoke-SwPackages $ctx } | Should -Throw '2:*--yes*'
        Should -Invoke Invoke-SwWingetProvider -Times 0
    }

    It 'never removes an inventory ID when the corresponding MSI family is absent' {
        $desktop.state = 'absent'
        $doc.components = @($desktop)
        Mock Invoke-SwWingetProvider { [pscustomobject]@{ installed = $true; version = '2.0'; exitCode = 0 } }
        (Invoke-SwPackages $ctx).Data.operations[0].action | Should -Be 'skip'
        Should -Invoke Invoke-SwWingetProvider -Times 0
    }

    It 'blocks WinGet removal even when versions match' {
        $ctx.Options.Provider = 'winget'
        $connect | Add-Member wingetId 'Example.Unrelated'
        $doc.components = @($connect)
        Mock Invoke-SwWingetProvider { [pscustomobject]@{ installed=$true; version='2.0'; exitCode=0 } }
        (Invoke-SwPackages $ctx).ExitCode | Should -Be 3
        Should -Invoke Invoke-SwWingetProvider -Times 0
        Should -Invoke Invoke-SwDirectProvider -Times 0
    }

    It 'refuses unrelated inventory when the family is absent' {
        Mock Invoke-SwWingetProvider { [pscustomobject]@{ installed=$true; version='2.0'; exitCode=0 } }
        $result = Invoke-SwPackages $ctx
        $result.ExitCode | Should -Be 3
        $result.Data.operations.outcome -join ',' | Should -Be 'failed,blocked'
        Should -Invoke Invoke-SwDirectProvider -Times 0
    }

    It 'stops after unknown native results' {
        $ok | Add-Member unknown $true
        $ok.changed = $false
        $ok.exitCode = 1
        (Invoke-SwPackages $ctx).Data.operations.outcome -join ',' | Should -Be 'unknown,blocked'
        Should -Invoke Invoke-SwDirectProvider -Times 0
    }

    It 'uses verified MSI removal for automatic selection with an ID' {
        $connect | Add-Member wingetId 'Example.Unrelated'
        $doc.components = @($connect)
        Mock Invoke-SwWingetProvider { [pscustomobject]@{ installed = $true; version = '9.0'; exitCode = 0 } }
        (Invoke-SwPackages $ctx).ExitCode | Should -Be 0
        Should -Invoke Invoke-SwDirectProvider -Times 1 -ParameterFilter { $Operation -eq 'Uninstall' }
        Should -Invoke Invoke-SwWingetProvider -Times 0 -ParameterFilter { $Operation -eq 'Uninstall' }
    }

    It 'reports partial changes' {
        Mock Invoke-SwDirectProvider { throw '6: Administrator required.' }
        $r = Invoke-SwPackages $ctx
        $r.ExitCode | Should -Be 4
        $r.Data.operations[1].exitCode | Should -Be 6
    }

    It 'propagates reboot status for explicit removal' {
        $ctx.Command = 'uninstall'
        $ctx.Operands = @('connect')
        $ok.exitCode = 5
        (Invoke-SwPackages $ctx).ExitCode | Should -Be 5
    }

    It 'rejects implicit desktop on Core' {
        Mock Test-SwPackageServerCore { $true }
        $ctx.Command = 'install'
        $ctx.Operands = @()
        { Invoke-SwPackages $ctx } | Should -Throw '2:*'
    }

    It 'exports both states without inventing sources' {
        $ctx.Command = 'export'
        $data = (Invoke-SwPackages $ctx).Data
        $data.components.state -join ',' | Should -Be 'absent,present'
        $data.components[1].version | Should -Be '2.0'
        $data.components[1].PSObject.Properties.Name | Should -Not -Contain 'wingetId'
        $data.settings.provider | Should -Be 'auto'
    }
}
