BeforeAll {
    . "$PSScriptRoot/../src/Winget.ps1"
    function Write-SwLog { param([Alias('Event')]$LogEvent,$Fields) throw "Unexpected $LogEvent log with $($Fields.Count) fields." }
}
Describe 'WinGet provider' {
    BeforeEach {
        $script:ctx = @{Options=@{Yes=$true; WhatIf=$false}}
        $script:entry = [pscustomobject]@{name='desktop'; wingetId='Test.Desktop'; version='1.2.3'}
        Mock Write-SwLog {}
        Mock Resolve-SwWinget { 'C:\Test Path\winget.exe' }
        Mock Invoke-SwWingetNative { 0 }
    }
    It 'uses exact unattended <op> and records only component metadata' -ForEach @(
        @{op='install'},@{op='upgrade'}
    ) {
        $reply = Invoke-SwWingetProvider $op $entry $ctx
        $reply.changed | Should -BeTrue
        $reply.exitCode | Should -Be 0
        Should -Invoke Invoke-SwWingetNative -Times 1 -Exactly -ParameterFilter {
            ($Arguments -join ' ') -eq "$op --id Test.Desktop --exact --silent --version 1.2.3 --accept-package-agreements --accept-source-agreements --disable-interactivity"
        }
        Should -Invoke Write-SwLog -ParameterFilter { $LogEvent -eq 'provider' -and $Fields.Count -eq 3 -and $Fields.name -eq 'desktop' }
    }
    It 'uses only flags supported by show and uninstall' {
        (Invoke-SwWingetProvider Find $entry $ctx).changed | Should -BeFalse
        (Invoke-SwWingetProvider Uninstall $entry $ctx).changed | Should -BeTrue
        Should -Invoke Invoke-SwWingetNative -ParameterFilter {
            ($Arguments -join ' ') -eq 'show --id Test.Desktop --exact --version 1.2.3 --accept-source-agreements --disable-interactivity'
        }
        Should -Invoke Invoke-SwWingetNative -ParameterFilter {
            ($Arguments -join ' ') -eq 'uninstall --id Test.Desktop --exact --silent --accept-source-agreements --disable-interactivity'
        }
    }
    It 'never runs WinGet in dry runs even without coordinates' {
        $ctx.Options = @{WhatIf=$true;Yes=$false}
        foreach ($op in 'Install','Upgrade','Uninstall','Find','GetInstalled') {
            (Invoke-SwWingetProvider $op ([pscustomobject]@{name='connect'}) $ctx).changed | Should -BeFalse
        }
        Should -Invoke Resolve-SwWinget -Times 0
        Should -Invoke Invoke-SwWingetNative -Times 0
    }
    It 'requires consent for install, upgrade and Connect removal' {
        $ctx.Options.Yes = $false
        $entry.name = 'connect'
        foreach ($op in 'Install','Upgrade','Uninstall') {
            { Invoke-SwWingetProvider $op $entry $ctx } | Should -Throw '2:*'
        }
        Should -Invoke Invoke-SwWingetNative -Times 0
    }
    It 'fails safely on missing prerequisites or malformed coordinates' {
        Mock Resolve-SwWinget { $null }
        { Invoke-SwWingetProvider Find $entry $ctx } | Should -Throw '3:*'
        { Invoke-SwWingetProvider Install ([pscustomobject]@{name='desktop'}) $ctx } | Should -Throw '3:*'
        $entry.wingetId = 'Test.Desktop --force'
        { Invoke-SwWingetProvider Install $entry $ctx } | Should -Throw '2:*'
        Should -Invoke Invoke-SwWingetNative -Times 0
    }
    It 'reads exact IDs from JSON and deletes the export without accepting agreements implicitly' {
        $ctx.Options.Yes = $false
        Mock Invoke-SwWingetNative {
            $script:exportPath = $Arguments[2]
            '{"Sources":[{"Packages":[{"PackageIdentifier":"Test.DesktopExtra"},{"PackageIdentifier":"Test.Desktop","Version":"1.0"}]}]}' |
                Set-Content -LiteralPath $script:exportPath -Encoding UTF8
            0
        }
        $reply = Invoke-SwWingetProvider GetInstalled $entry $ctx
        $reply.installed | Should -BeTrue
        $reply.version | Should -Be '1.0'
        Test-Path -LiteralPath $script:exportPath | Should -BeFalse
        $entry.wingetId = 'Test.Other'
        $reply = Invoke-SwWingetProvider GetInstalled $entry $ctx
        $reply.exitCode | Should -Be 0
        $reply.installed | Should -BeFalse
        Should -Invoke Invoke-SwWingetNative -Exactly -Times 2 -ParameterFilter {
            ($Arguments -join ' ') -like 'export --output * --include-versions --disable-interactivity'
        }
    }
    It 'fails closed on malformed inventory and cleans up' {
        Mock Invoke-SwWingetNative {
            $script:exportPath = $Arguments[2]
            'bad' | Set-Content -LiteralPath $script:exportPath
            0
        }
        (Invoke-SwWingetProvider GetInstalled $entry $ctx).exitCode | Should -Be 1
        Test-Path -LiteralPath $script:exportPath | Should -BeFalse
    }
    It 'maps <native> for <op> to <expected>' -ForEach @(
        @{native=0x8A15002B;op='Upgrade';expected=0;changed=$false}
        @{native=0x8A150014;op='Uninstall';expected=0;changed=$false}
        @{native=0x8A150014;op='Find';expected=1;changed=$false}
        @{native=0x8A150019;op='Install';expected=6;changed=$false}
        @{native=0x8A150109;op='Install';expected=5;changed=$true}
        @{native=0x8A15010A;op='Install';expected=5;changed=$false}
        @{native=740;op='Install';expected=6;changed=$false}
        @{native=0x8A150104;op='Install';expected=3;changed=$false}
        @{native=0x8A150015;op='GetInstalled';expected=3;changed=$false}
        @{native=0x8A15010B;op='Install';expected=5;changed=$true}
        @{native=3010;op='Upgrade';expected=5;changed=$true}
        @{native=0x8A150046;op='GetInstalled';expected=2;changed=$false}
        @{native=0x8A150049;op='Install';expected=1;changed=$false}
    ) {
        Mock Invoke-SwWingetNative { $native }
        $reply = Invoke-SwWingetProvider $op $entry $ctx
        $reply.exitCode | Should -Be $expected
        $reply.changed | Should -Be $changed
    }
}

Describe 'WinGet discovery' {
    It 'returns the full application path' {
        Mock Get-Command { [pscustomobject]@{Path='C:\Tools\winget.exe'} } -ParameterFilter { $Name -eq 'winget.exe' }
        Resolve-SwWinget | Should -Be 'C:\Tools\winget.exe'
    }
    It 'uses the newest provisioned x64 version without user registration' {
        Mock Get-Command { $null } -ParameterFilter { $Name -in 'winget.exe','Get-AppxPackage' }
        Mock Get-ChildItem {
            foreach ($v in '1.9.0.0','1.10.0.0') {
                [pscustomobject]@{Name="Microsoft.DesktopAppInstaller_${v}_x64__8wekyb3d8bbwe"; FullName="C:\Apps\$v"}
            }
        } -ParameterFilter { $LiteralPath -like '*\WindowsApps' }
        Mock Test-Path { $true } -ParameterFilter { $LiteralPath -like 'C:\Apps\*' }
        Resolve-SwWinget | Should -Be 'C:\Apps\1.10.0.0\winget.exe'
    }
    It 'returns null without an application or package' {
        Mock Get-Command { $null } -ParameterFilter { $Name -in 'winget.exe','Get-AppxPackage' }
        Mock Get-ChildItem {} -ParameterFilter { $LiteralPath -like '*\WindowsApps' }
        Resolve-SwWinget | Should -BeNullOrEmpty
    }
}
Describe 'WinGet native process handling' {
    It 'preserves exit 740 with stderr under Stop and emits no diagnostics' {
        $ErrorActionPreference = 'Stop'
        $PSNativeCommandUseErrorActionPreference = $true
        $output = @(Invoke-SwWingetNative -Path $env:ComSpec -Arguments @('/d','/c','echo diagnostic 1>&2 & exit /b 740') *>&1)
        $output.Count | Should -Be 1
        $output[0] | Should -Be 740
        $ErrorActionPreference | Should -Be 'Stop'
        $PSNativeCommandUseErrorActionPreference | Should -BeTrue
    }
    It 'bounds the wait without terminating the installer' {
        $self = [Diagnostics.Process]::GetCurrentProcess()
        try { { Wait-SwPackageProcess $self 1 } | Should -Throw '*still running*' }
        finally { $self.Dispose() }
    }
    It 'still throws if the executable cannot be launched' {
        { Invoke-SwWingetNative -Path (Join-Path $TestDrive 'missing.exe') -Arguments @('--help') } | Should -Throw
    }
}
