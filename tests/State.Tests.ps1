Describe 'CLI state' {
    BeforeAll {
        . "$PSScriptRoot\..\src\State.ps1"
        function New-SwResult {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Pure test result factory.')]
            param($Command,$ExitCode,$Message,$Data,$Changed=$false)
            [pscustomobject]@{ command=$Command; exitCode=$ExitCode; message=$Message; data=$Data; changed=$Changed }
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
    }
    BeforeEach {
        $saved = @{}
        foreach ($key in 'APPDATA','PROGRAMDATA','LOCALAPPDATA','TEMP','TMP','SHELLWAVE_PROVIDER','SHELLWAVE_LOG_LEVEL',
            'SHELLWAVE_ASCII','SHELLWAVE_NO_COLOR','SHELLWAVE_CLI_URL','SHELLWAVE_CLI_SHA256') {
            $saved[$key] = [Environment]::GetEnvironmentVariable($key)
            [Environment]::SetEnvironmentVariable($key,$null)
        }
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $null = [IO.Directory]::CreateDirectory($root)
        $env:APPDATA = Join-Path $root 'user'
        $env:PROGRAMDATA = Join-Path $root 'machine'
        $env:LOCALAPPDATA = Join-Path $root 'local'
        $env:TEMP = $root
        $env:TMP = $root
        $ctx = @{ Root=$root; Command='config'; Options=@{ Scope='User'; WhatIf=$false } }
        $ctx.Config = Get-SwConfig
    }
    AfterEach {
        foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key,$saved[$key]) }
    }
    It 'merges layers without persisting environment or inherited values' {
        $ctx.Config.provider | Should -Be auto
        Set-SwConfig provider winget Machine | Should -BeTrue
        Set-SwConfig ascii true Machine | Should -BeTrue
        Set-SwConfig provider direct User | Should -BeTrue
        Set-SwConfig provider direct User | Should -BeFalse
        (Get-SwConfig).provider | Should -Be direct
        $env:SHELLWAVE_PROVIDER='auto'
        $env:SHELLWAVE_LOG_LEVEL='DEBUG'
        $env:SHELLWAVE_NO_COLOR='1'
        $env:SHELLWAVE_ASCII='false'
        $config = Get-SwConfig
        $config.provider | Should -Be auto
        $config.noColor | Should -BeTrue
        $config.ascii | Should -BeFalse
        $config.logLevel | Should -BeExactly debug
        (Read-SwConfigFile (Get-SwConfigPath User)).Count | Should -Be 1
    }
    It 'validates requests and refuses malformed stored types' {
        { Set-SwConfig bad true } | Should -Throw '2:*'
        { Set-SwConfig ascii maybe } | Should -Throw '2:*'
        { Set-SwConfig provider xyz } | Should -Throw '2:*'
        Set-SwConfig noColor false User | Should -BeTrue
        [IO.File]::WriteAllText((Get-SwConfigPath User),'{"ascii":"false"}')
        { Get-SwConfig } | Should -Throw '2:*'
    }
    It 'plans writes without creating files and returns effective settings' {
        $ctx.Operands = 'set','ascii','true'
        $ctx.Options.WhatIf = $true
        (Invoke-SwState $ctx).changed | Should -BeFalse
        Test-Path $env:APPDATA | Should -BeFalse
        $ctx.Options.WhatIf = $false
        $ctx.Config = (Invoke-SwState $ctx).data.settings
        $ctx.Operands = 'get','ascii'
        (Invoke-SwState $ctx).data.settings.ascii | Should -BeTrue
        $ctx.Operands = @('list')
        (Invoke-SwState $ctx).data.settings.Count | Should -Be 4
    }
    It 'filters and rotates logs without storing arguments or arbitrary text' {
        Write-SwLog -Event command -Fields @{} -Level debug
        Test-Path $env:LOCALAPPDATA | Should -BeFalse
        Write-SwLog -Event provider -Fields @{name='connect'; arguments='secret'; token='secret'} | Should -BeNullOrEmpty
        Get-SwLogTail 1 | Should -Match connect
        Get-SwLogTail 1 | Should -Not -Match secret
        $path = Get-SwLogPath
        [IO.File]::AppendAllText($path,('x' * 1MB))
        Write-SwLog -Event 'secret' -Fields @{provider='secret'}
        Test-Path "$path.1" | Should -BeTrue
        Get-SwLogTail 1 | Should -Not -Match secret
    }
    It 'uses the explicit threshold for optional events' {
        $prior = Get-Variable -Scope Script -Name SwLogLevel -ErrorAction SilentlyContinue
        $oldLevel = $prior.Value
        try {
            $script:SwLogLevel = 'debug'
            Write-SwLog -Event command -Fields @{command='status'} -Level debug
            Get-SwLogTail 1 | Should -Match status
            $script:SwLogLevel = 'error'
            Write-SwLog -Event command -Fields @{command='stats'} -Level info
            Get-SwLogTail 1 | Should -Match status
        } finally {
            if ($prior) { $script:SwLogLevel = $oldLevel }
            else { Remove-Variable -Scope Script -Name SwLogLevel }
        }
    }
    It 'records required events with redacted arguments even with broken config' {
        $env:SHELLWAVE_PROVIDER='invalid'
        $fields = @{arguments=[string[]]@('apply','--manifest','secret.json','--json','password')}
        foreach ($name in 'start','provider','end') { Write-SwLog -Event $name -Fields $fields }
        $tail = @(Get-SwLogTail 3)
        $tail.Count | Should -Be 3
        $tail[0] | Should -Match 'apply.*--manifest.*redacted.*--json'
        $tail | Should -Not -Match 'secret|password'
    }
    Context 'pinned updater' {
        BeforeEach {
            $ctx.Command = 'self-update'
            $env:SHELLWAVE_CLI_URL = 'https://example.invalid/release.zip'
            [IO.File]::WriteAllText("$root\ShellWave.psd1","@{ModuleVersion='0.1.0'}")
            $fixture = Join-Path $root 'fixture'
            $null = [IO.Directory]::CreateDirectory("$fixture\src")
            foreach ($file in 'shellwave.cmd','src\Entry.ps1','ShellWave.psm1','src\Core.ps1','src\Arguments.ps1','LICENSE','NOTICE') {
                [IO.File]::WriteAllText("$fixture\$file",'')
            }
            [IO.File]::WriteAllText("$fixture\install.ps1",'param($SourcePath,$Scope) [IO.File]::WriteAllText("$env:TEMP\called",$Scope + $SourcePath)')
            Mock Invoke-WebRequest { [IO.File]::Copy("$env:TEMP\fixture.zip",$OutFile) }
        }
        It 'leaves a copy owned by the Windows installer alone, and no other copy' {
            Mock Get-SwCliInstallerFolder { "$root\" }
            $env:SHELLWAVE_CLI_SHA256 = 'a' * 64
            foreach ($preview in $true,$false) {
                $ctx.Options.WhatIf = $preview
                $result = Invoke-SwState $ctx
                $result.exitCode | Should -Be 1
                $result.changed | Should -BeFalse
                $result.message | Should -Match 'Windows installer'
            }
            Should -Invoke Invoke-WebRequest -Times 0 -Exactly
            Mock Get-SwCliInstallerFolder { "$root-other" }
            $ctx.Options.WhatIf = $true
            (Invoke-SwState $ctx).exitCode | Should -Be 0
        }
        It 'requires a pin and makes no download during what-if' {
            { Invoke-SwState $ctx } | Should -Throw '3:*'
            $env:SHELLWAVE_CLI_SHA256 = 'a' * 64
            $ctx.Options.WhatIf = $true
            (Invoke-SwState $ctx).changed | Should -BeFalse
            Should -Invoke Invoke-WebRequest -Times 0 -Exactly
        }
        It 'handles <scenario> and cleans up staging' -ForEach @(
            @{ scenario='upgrade'; v='0.2.0'; code=0 }
            @{ scenario='equal'; v='0.1.0'; code=0 }
            @{ scenario='downgrade'; v='0.0.1'; code=1 }
            @{ scenario='mismatch'; v='0.2.0'; code=1 }
            @{ scenario='traversal'; v='0.2.0'; code=1 }
            @{ scenario='LICENSE'; v='0.2.0'; code=1 }
            @{ scenario='NOTICE'; v='0.2.0'; code=1 }
        ) {
            if ($scenario -in 'LICENSE','NOTICE') { Remove-Item -LiteralPath "$fixture\$scenario" }
            [IO.File]::WriteAllText("$fixture\ShellWave.psd1","@{ModuleVersion='$v'}")
            $zip = "$root\fixture.zip"
            [IO.Compression.ZipFile]::CreateFromDirectory($fixture,$zip)
            if ($scenario -eq 'traversal') {
                $edit = [IO.Compression.ZipFile]::Open($zip,'Update')
                try { $null = $edit.CreateEntry('../escape.ps1') } finally { $edit.Dispose() }
            }
            $env:SHELLWAVE_CLI_SHA256 = (Get-FileHash $zip).Hash
            if ($scenario -eq 'mismatch') { $env:SHELLWAVE_CLI_SHA256 = '0' * 64 }
            $result = Invoke-SwState $ctx
            $result.exitCode | Should -Be $code -Because $result.message
            $result.changed | Should -Be ($scenario -eq 'upgrade')
            Test-Path "$root\called" | Should -Be ($scenario -eq 'upgrade')
            if ($result.changed) {
                $result.data.version | Should -Be $v
                [IO.File]::ReadAllText("$root\called") | Should -Match '^User.+release$'
            }
            @(Get-ChildItem $root -Directory).Count | Should -Be 1
        }
    }
}
