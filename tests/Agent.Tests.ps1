BeforeAll {
    . "$PSScriptRoot\..\src\Agent.ps1"
    . "$PSScriptRoot\..\src\Enterprise.ps1"
    . "$PSScriptRoot\..\src\Analytics.ps1"
    . "$PSScriptRoot\..\src\Commands.ps1"
    . "$PSScriptRoot\..\src\Core.ps1"
    function Invoke-SwConsoleChild {
        param($Path,$Arguments,$Directory)
        $null = $Path,$Arguments,$Directory
        throw 'Unexpected child'
    }
    function Invoke-SwAgentProbe {
        param($Path,$Arguments,$Metadata)
        $null = $Path,$Arguments,$Metadata
        throw 'Unexpected probe'
    }
}

Describe 'Native agent discovery' {
    BeforeEach {
        $script:previousOverride = $env:SHELLWAVE_AGENT_CODEX
        $env:SHELLWAVE_AGENT_CODEX = $null
        Mock Get-SwAgentCandidate { }
    }
    AfterEach { $env:SHELLWAVE_AGENT_CODEX = $script:previousOverride }

    It 'accepts an explicit absolute console executable with spaces' {
        $env:SHELLWAVE_AGENT_CODEX = Join-Path $TestDrive 'portable fixture.exe'
        Copy-Item -LiteralPath "$env:SystemRoot\System32\cmd.exe" -Destination $env:SHELLWAVE_AGENT_CODEX
        Resolve-SwAgent -Agent codex | Should -Be $env:SHELLWAVE_AGENT_CODEX
        Should -Invoke Get-SwAgentCandidate -Times 0
    }

    It 'rejects shims, relative overrides, UNC paths, placeholders and missing files without falling back' {
        $fake = Join-Path $TestDrive 'placeholder.exe'
        Set-Content -LiteralPath $fake -Value 'echo placeholder'
        foreach ($invalid in 'codex.exe','C:codex.exe','\\server\share\codex.exe',$fake,"$fake.cmd","$fake.missing.exe") {
            $env:SHELLWAVE_AGENT_CODEX = $invalid
            Resolve-SwAgent -Agent codex | Should -BeNullOrEmpty
        }
        Should -Invoke Get-SwAgentCandidate -Times 0
    }

    It 'rejects a PE truncated after its console subsystem header' {
        $file = Join-Path $TestDrive 'truncated.exe'
        $bytes = [IO.File]::ReadAllBytes("$env:SystemRoot\System32\cmd.exe")
        $length = [BitConverter]::ToInt32($bytes,60) + 94
        [IO.File]::WriteAllBytes($file,$bytes[0..($length - 1)])
        Test-SwAgentFile -Path $file | Should -BeFalse
        { Open-SwAgentImage -Path $file } | Should -Throw '3:*'
        $stream = [IO.File]::OpenWrite($file)
        $stream.Dispose()
    }

    It 'selects a valid fallback and prevents writes while the image is held' {
        $script:fixture = Join-Path $TestDrive 'agent.exe'
        Copy-Item -LiteralPath "$env:SystemRoot\System32\cmd.exe" -Destination $script:fixture
        Mock Get-SwAgentCandidate { "$script:fixture.cmd"; $script:fixture }
        Resolve-SwAgent -Agent codex | Should -Be $script:fixture
        $image = Open-SwAgentImage -Path $script:fixture
        try { { [IO.File]::OpenWrite($script:fixture) } | Should -Throw }
        finally { $image.Dispose() }
        $stream = [IO.File]::OpenWrite($script:fixture)
        $stream.Dispose()
    }

    It 'only recognizes junction targets inside the expected release directory' {
        $link = Join-Path $TestDrive 'current'
        $releases = Join-Path $TestDrive 'releases'
        $script:target = "$releases\0.8.2-x86_64-pc-windows-msvc"
        Mock Get-Item { [pscustomobject]@{ LinkType='Junction'; Target=$script:target } } -ParameterFilter { $LiteralPath -like '*\current' }
        Get-SwAgentRelease -Link $link -Releases $releases | Should -Be $script:target
        $script:target = "$releases\..\other\0.8.2-x86_64-pc-windows-msvc"
        Get-SwAgentRelease -Link $link -Releases $releases | Should -BeNullOrEmpty
    }
}

Describe 'Claude Code from npm' {
    It 'finds the program after an install <name>' -ForEach @(
        @{name='with package scripts';scripts=$true},@{name='without package scripts';scripts=$false}
    ) {
        # The real candidates, moved from this profile to a copy of the package layout.
        $folder = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'npm\node_modules\@anthropic-ai\claude-code'
        $paths = @(Get-SwAgentCandidate -Agent claude)
        $paths[0] | Should -BeLike '*\.local\bin\claude.exe'
        $paths[1..2] | Should -Be @("$folder\bin\claude.exe","$folder\node_modules\@anthropic-ai\claude-code-win32-x64\claude.exe")
        $script:moved = @($paths[1..2] | ForEach-Object { $_.Replace($folder,"$TestDrive\$scripts") })
        foreach ($path in $moved) { $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path)) }
        Copy-Item -LiteralPath "$env:SystemRoot\System32\cmd.exe" -Destination $moved[1]
        if ($scripts) { $null = New-Item -ItemType HardLink -Path $moved[0] -Value $moved[1] }
        else { Set-Content -LiteralPath $moved[0] -Value 'echo "Error: claude native binary not installed." >&2' }
        $saved = $env:SHELLWAVE_AGENT_CLAUDE
        try {
            $env:SHELLWAVE_AGENT_CLAUDE = $null
            Mock Get-SwAgentCandidate { $script:moved }
            Resolve-SwAgent -Agent claude | Should -Be $moved[[int]!$scripts]
        } finally { $env:SHELLWAVE_AGENT_CLAUDE = $saved }
    }
}

Describe 'Agent arguments' {
    It 'uses explicit conversation IDs and fixed verbs' {
        foreach ($name in 'claude','grok','hermes','codex','opencode') {
            @(Get-SwAgentArgument -Agent $name).Count | Should -Be 0
            $flag = '--resume'
            if ($name -eq 'codex') { $flag = 'resume' }
            if ($name -eq 'opencode') { $flag = '--session' }
            (Get-SwAgentArgument -Agent $name -Conversation 'ses_1-A') -join ' ' | Should -Be "$flag ses_1-A"
        }
        Get-SwAgentArgument -Agent goose | Should -Be 'session'
        (Get-SwAgentArgument -Agent goose -Conversation 'abc') -join ' ' | Should -Be 'session --resume --session-id abc'
    }

    It 'rejects options, paths and shell syntax' {
        foreach ($id in '--last','..\file','A B','a;b','a&b',"a'b","a`n") {
            { Get-SwAgentArgument -Agent codex -Conversation $id } | Should -Throw '2:*'
        }
    }
}

Describe 'Agent authentication' {
    BeforeEach {
        Mock Assert-SwRunBudget {}
        Mock Update-SwRunBudget {}
        $script:authContext = @{ Operands = @('list'); Options = @{}; Capabilities = @{ interactive = $true; isRedirected = $false } }
        Mock Resolve-SwAgent { "C:\fixtures\$Agent.exe" }
        Mock Open-SwAgentImage { [IO.MemoryStream]::new() }
        Mock Test-SwAgentFile { $true } -ParameterFilter { $Directory }
        Mock Invoke-SwConsoleChild { 0 }
        Mock Test-SwAgentErrorRedirected { $false }
        Mock Invoke-SwAgentProbe { 0 }
    }

    It 'lists inventory without probing accounts' {
        $data = (Invoke-SwAuth -Context $script:authContext).data
        $data.agents.Count | Should -Be 6
        $data.herdr | Should -BeTrue
        ($data.agents | Where-Object agent -eq hermes).login | Should -Be model
        $data.agents.installed | Should -Not -Contain $false
        Should -Invoke Invoke-SwAgentProbe -Times 0
        Should -Invoke Invoke-SwConsoleChild -Times 0
    }

    It 'only interprets supported status exit codes' {
        $script:authContext.Operands = 'status','codex'
        (Invoke-SwAuth -Context $script:authContext).data.status | Should -Be 'signed-in'
        Should -Invoke Invoke-SwAgentProbe -ParameterFilter { ($Arguments -join ' ') -eq 'login status' }
        Mock Invoke-SwAgentProbe { 1 }
        (Invoke-SwAuth -Context $script:authContext).data.status | Should -Be unknown
        $script:authContext.Operands = 'status','claude'
        (Invoke-SwAuth -Context $script:authContext).data.status | Should -Be 'signed-out'
        Should -Invoke Invoke-SwAgentProbe -ParameterFilter { ($Arguments -join ' ') -eq 'auth status' }
        Mock Invoke-SwAgentProbe { -1 }
        (Invoke-SwAuth -Context $script:authContext).data.status | Should -Be unknown
        Mock Invoke-SwAgentProbe { throw 'sensitive native error' }
        (Invoke-SwAuth -Context $script:authContext).data.status | Should -Be unknown
    }

    It 'does not infer account state from malformed probe output' {
        $script:authContext.Operands = 'status','claude'
        Mock Invoke-SwAgentProbe { '0' }
        (Invoke-SwAuth -Context $script:authContext).data.status | Should -Be unknown
        Mock Invoke-SwAgentProbe { 'private text'; 1 }
        $result = Invoke-SwAuth -Context $script:authContext
        $result.data.status | Should -Be unknown
        ($result | ConvertTo-Json) | Should -Not -Match 'private text'
    }

    It 'refuses an unsafe profile for probes and interactive launches' {
        Mock Test-SwAgentFile { $false } -ParameterFilter { $Directory }
        foreach ($action in 'status','login') {
            $script:authContext.Operands = $action,'codex'
            { Invoke-SwAuth -Context $script:authContext } | Should -Throw '3:*profile*'
        }
        Should -Invoke Invoke-SwAgentProbe -Times 0
        Should -Invoke Invoke-SwConsoleChild -Times 0
    }

    It 'requires boolean consent and a local interactive host' {
        $script:authContext.Operands = 'logout','codex'
        $script:authContext.Options.Yes = 'false'
        { Invoke-SwAuth -Context $script:authContext } | Should -Throw '2:*--yes*'
        $script:authContext.Options.Yes = $true
        $script:authContext.Capabilities.isRemoting = $true
        { Invoke-SwAuth -Context $script:authContext } | Should -Throw '2:*interactive*'
        $script:authContext.Capabilities = @{ interactive = $false }
        { Invoke-SwAuth -Context $script:authContext } | Should -Throw '2:*interactive*'
        Should -Invoke Invoke-SwConsoleChild -Times 0
    }

    It 'redacts native exceptions and rejects unexpected child output' {
        $script:authContext.Operands = 'login','codex'
        Mock Invoke-SwConsoleChild { throw 'private text' }
        $result = Invoke-SwAuth -Context $script:authContext
        $result.exitCode | Should -Be 1
        $result.message | Should -Not -Match 'private text'
        Mock Invoke-SwConsoleChild { 'private text'; 0 }
        $result = Invoke-SwAuth -Context $script:authContext
        $result.exitCode | Should -Be 1
        $result.changed | Should -BeFalse
    }

    It 'never starts a provider test or login for passive checks' {
        foreach ($name in 'goose','hermes') {
            $script:authContext.Operands = 'status',$name
            (Invoke-SwAuth -Context $script:authContext).data.status | Should -Be unknown
        }
        Should -Invoke Invoke-SwAgentProbe -Times 0
        Should -Invoke Invoke-SwConsoleChild -Times 0
    }

    It 'recognizes only the explicit Grok first line, never the public model list' {
        $script:authContext.Operands = 'status','grok'
        Mock Invoke-SwAgentProbe { @{status='signed-out'} }
        (Invoke-SwAuth $script:authContext).data.status | Should -Be 'signed-out'
        Should -Invoke Invoke-SwAgentProbe -ParameterFilter { $Metadata -eq 'grok' -and ($Arguments -join ' ') -eq 'models' }
        (ConvertFrom-SwAuthResponse grok "You are not authenticated.`r`nAvailable models").status | Should -Be 'signed-out'
        foreach ($line in 'Available models','Failure: You are not authenticated.','You are authenticated. Extra',
            'You are logged in with grok.com. Extra',"Available models`nYou are logged in with grok.com.") {
            ConvertFrom-SwAuthResponse grok $line | Should -BeNullOrEmpty
        }
    }

    It 'recognizes the Grok Build 1.0.104 grok.com login notice without returning native output' {
        $script:authContext.Operands = 'status','grok'
        Mock Invoke-SwAgentProbe {
            ConvertFrom-SwAuthResponse grok "You are logged in with grok.com.`r`n`r`nDefault model: PRIVATE_MODEL"
        }
        $result = Invoke-SwAuth $script:authContext
        $result.data.status | Should -Be 'signed-in'
        ($result | ConvertTo-Json) | Should -Not -Match 'grok\.com|PRIVATE_MODEL'
    }

    It 'reports a stale Console connection without assuming every provider is signed out' {
        $script:authContext.Operands = 'status','opencode'
        Mock Invoke-SwAgentProbe { @{savedConnections=5; reconnectRequired=$true; label='PRIVATE'} }
        $result = Invoke-SwAuth $script:authContext
        $result.data.status | Should -Be unknown
        $result.data.reconnectRequired | Should -BeTrue
        $result.message | Should -Match 'shellwave auth login opencode'
        ($result | ConvertTo-Json) | Should -Not -Match 'PRIVATE'
    }

    It 'exposes only a count of stored OpenCode connections' {
        $script:authContext.Operands = 'status','opencode'
        Mock Invoke-SwAgentProbe { @{savedConnections=2; label='private'} }
        $result = Invoke-SwAuth $script:authContext
        $result.data.status | Should -Be unknown
        $result.data.savedConnections | Should -Be 2
        ($result | ConvertTo-Json) | Should -Not -Match 'private'
        Should -Invoke Invoke-SwAgentProbe -ParameterFilter { $Metadata -eq 'opencode' -and ($Arguments -join ' ') -eq 'auth list --format json' }
        $json = '[{"connections":[{"type":"credential","label":"private"},{"type":"env"}]}]'
        (ConvertFrom-SwAuthResponse opencode $json).savedConnections | Should -Be 1
        (ConvertFrom-SwAuthResponse opencode '[]').savedConnections | Should -Be 0
        foreach ($bad in '[', '{}', '[{}]', '[{"connections":{}}]', '[{"connections":[{"type":1}]}]') {
            ConvertFrom-SwAuthResponse opencode $bad | Should -BeNullOrEmpty
        }
    }

    It 'keeps interactive Goose checks explicit and never hands off JSON or preview' {
        $script:authContext.Operands = 'status','goose'
        $script:authContext.Options = @{Check=$true;WhatIf=$true}
        (Invoke-SwAuth $script:authContext).changed | Should -BeFalse
        Should -Invoke Invoke-SwConsoleChild -Times 0
        Should -Invoke Invoke-SwAgentProbe -Times 0
        $script:authContext.Options.WhatIf = $false
        (Invoke-SwAuth $script:authContext).data.providerCheck | Should -Be verified
        $script:authContext.Options.Json = $true
        Mock Invoke-SwAgentProbe { -1 }
        $result = Invoke-SwAuth $script:authContext
        $result.exitCode | Should -Be 1
        $result.data.providerCheck | Should -Be unverified
        Should -Invoke Invoke-SwConsoleChild -Times 1 -Exactly
        Should -Invoke Update-SwRunBudget -Times 1 -Exactly
        Should -Invoke Invoke-SwAgentProbe -ParameterFilter { ($Arguments -join ' ') -eq 'info --check' }
    }

    It 'returns failure and no change on a cancelled device login' {
        $script:authContext.Operands = 'login','codex'
        $script:authContext.Options.DeviceAuth = $true
        Mock Invoke-SwConsoleChild { -2 }
        $result = Invoke-SwAuth $script:authContext
        $result.exitCode | Should -Be 1
        $result.changed | Should -BeFalse
        $result.message | Should -Match 'cancelled'
    }

    It 'passes fixed native login arguments for <name>' -ForEach @(
        @{ name='codex'; expected='login --device-auth'; device=$true }
        @{ name='grok'; expected='login --device-auth'; device=$true }
        @{ name='claude'; expected='auth login'; device=$false }
        @{ name='opencode'; expected='auth login'; device=$false }
        @{ name='goose'; expected='configure'; device=$false }
        @{ name='hermes'; expected='model'; device=$false }
    ) {
        $script:authContext.Operands = 'login',$name
        $script:authContext.Options.DeviceAuth = $device
        (Invoke-SwAuth -Context $script:authContext).changed | Should -BeTrue
        Should -Invoke Invoke-SwConsoleChild -Times 1 -Exactly -ParameterFilter {
            $Path -eq "C:\fixtures\$name.exe" -and ($Arguments -join ' ') -eq $expected -and $Directory -eq [Environment]::GetFolderPath('UserProfile')
        }
    }

    It 'requires confirmation for logout and normalizes native failure' {
        $script:authContext.Operands = 'logout','claude'
        { Invoke-SwAuth -Context $script:authContext } | Should -Throw '2:*'
        Should -Invoke Invoke-SwConsoleChild -Times 0
        $script:authContext.Options.Yes = $true
        Mock Invoke-SwConsoleChild { 19 }
        (Invoke-SwAuth -Context $script:authContext).exitCode | Should -Be 1
        Should -Invoke Invoke-SwConsoleChild -ParameterFilter {
            ($Arguments -join ' ') -eq 'auth logout' -and $Directory -eq [Environment]::GetFolderPath('UserProfile')
        }
    }

    It 'directs unsupported logout requests to the native controls' {
        $script:authContext.Options.Yes = $true
        $script:authContext.Operands = 'logout','hermes'
        { Invoke-SwAuth -Context $script:authContext } | Should -Throw '*hermes auth*'
        $script:authContext.Operands = 'logout','goose'
        { Invoke-SwAuth -Context $script:authContext } | Should -Throw '*goose configure*'
        Should -Invoke Invoke-SwConsoleChild -Times 0
    }

    It 'rejects redirected standard error for both interactive actions' {
        Mock Test-SwAgentErrorRedirected { $true }
        $script:authContext.Options.Yes = $true
        foreach ($action in 'login','logout') {
            $script:authContext.Operands = $action,'codex'
            { Invoke-SwAuth -Context $script:authContext } | Should -Throw '2:*redirection*'
        }
        Should -Invoke Invoke-SwConsoleChild -Times 0
    }

    It 'refuses incompatible device login and noninteractive handoff' {
        $script:authContext.Operands = 'login','claude'
        foreach ($key in 'Json','Quiet','DeviceAuth') {
            $script:authContext.Options = @{ $key = $true }
            { Invoke-SwAuth -Context $script:authContext } | Should -Throw '2:*'
        }
        $script:authContext.Options = @{}
        $script:authContext.Capabilities.isRedirected = $true
        { Invoke-SwAuth -Context $script:authContext } | Should -Throw '2:*'
        Should -Invoke Invoke-SwConsoleChild -Times 0
    }

    It 'plans without invoking or probing absent agents' {
        Mock Resolve-SwAgent { $null }
        $script:authContext.Operands = 'login','codex'
        (Invoke-SwAuth -Context $script:authContext).exitCode | Should -Be 3
        $script:authContext.Options.WhatIf = $true
        foreach ($action in 'login','logout','status') {
            $script:authContext.Operands = $action,'codex'
            $result = Invoke-SwAuth -Context $script:authContext
            $result.changed | Should -BeFalse
            $result.exitCode | Should -Be 0
        }
        Should -Invoke Invoke-SwConsoleChild -Times 0
        Should -Invoke Invoke-SwAgentProbe -Times 0
    }
}
