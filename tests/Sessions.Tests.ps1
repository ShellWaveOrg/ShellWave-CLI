Describe 'Managed session lifecycle' {
    BeforeAll {
        foreach ($file in 'Core','Enterprise','Agent','Herdr','Sessions','Commands','Arguments') { . "$PSScriptRoot\..\src\$file.ps1" }
        function Invoke-TestSession {
            param([string[]]$Words)
            $ctx = ConvertFrom-SwArguments -Arguments $Words
            $ctx.StartDirectory = $env:LOCALAPPDATA
            $ctx.Capabilities = @{interactive=$true}
            Invoke-SwSession -Context $ctx
        }
    }
    BeforeEach {
        $script:priorLocal = $env:LOCALAPPDATA
        $script:priorProfiles = @{}
        foreach ($key in 'CODEX_HOME','OPENAI_API_KEY','CODEX_API_KEY','CLAUDE_CONFIG_DIR','ANTHROPIC_API_KEY','ANTHROPIC_AUTH_TOKEN','CLAUDE_CODE_OAUTH_TOKEN') {
            $script:priorProfiles[$key] = [Environment]::GetEnvironmentVariable($key)
            [Environment]::SetEnvironmentVariable($key,$null)
        }
        $env:LOCALAPPDATA = (New-Item -Path "$TestDrive\$([guid]::NewGuid())" -ItemType Directory).FullName
        $script:sessionFile = "$env:LOCALAPPDATA\ShellWave\cli\sessions.json"
        Mock Resolve-SwAgent { "C:\fixed\$Agent.exe" }
        Mock Start-SwHerdrServer { [pscustomobject]@{name='sw-1234567890123456';processId=1;started='1'} }
        Mock Test-SwHerdrServer { $true }
        Mock Test-SwAgentErrorRedirected { $false }
        Mock Invoke-SwConsoleChild { 0 }
        Mock Open-SwHerdrPane { @{pane_id='w2:p4';tab_id='w2:t1';terminal_id='term_test1'} }
        Mock Invoke-SwHerdrLaunch {}
        Mock Invoke-SwHerdr {
            if ($Words[1] -eq 'get') {
                @{type='pane_info';pane=@{pane_id='w2:p4';tab_id='w2:t1';terminal_id='term_test1'}}
            }
            if ($Words[1] -eq 'close') { @{type='ok'} }
            if ($Words[1] -eq 'list') {
                @{type='pane_list';panes=@(@{pane_id='w2:p4';tab_id='w2:t1';terminal_id='term_test1';agent_status='blocked'})}
            }
        }
    }
    AfterEach {
        $env:LOCALAPPDATA = $script:priorLocal
        foreach ($key in $script:priorProfiles.Keys) { [Environment]::SetEnvironmentVariable($key,$script:priorProfiles[$key]) }
    }

    It 'protects the persistent server from caller credentials and refuses switching profile' {
        $env:CODEX_HOME = 'C:\custom'
        $env:OPENAI_API_KEY = 'private-fixture'
        $info = Get-SwProcessInfo -Path 'C:\fake.exe' -Arguments @('login') -Directory $env:LOCALAPPDATA
        $info.EnvironmentVariables['MYAPP_AUTH'] = 'private-fixture'
        $info.EnvironmentVariables['MYAPP_SECRET_VALUE'] = 'private-fixture'
        Protect-SwHerdrEnvironment $info
        $info.EnvironmentVariables.ContainsKey('OPENAI_API_KEY') | Should -BeFalse
        $info.EnvironmentVariables.ContainsKey('CODEX_HOME') | Should -BeFalse
        $info.EnvironmentVariables.ContainsKey('MYAPP_AUTH') | Should -BeFalse
        $info.EnvironmentVariables.ContainsKey('MYAPP_SECRET_VALUE') | Should -BeFalse
        $info.EnvironmentVariables['SystemRoot'] | Should -Be $env:SystemRoot
        { Invoke-TestSession -Words session,start,codex } | Should -Throw '3:*foreground*'
        Should -Invoke Start-SwHerdrServer -Times 0
    }

    It 'declines secrets, shell input, unexpected verbs and inappropriate flags' {
        foreach ($line in 'auth login codex --token secret','auth login claude --device-auth','session run grok',
            'session start hermes --conversation id&cmd','session attach 1','session start unknown',
            'session start claude --backend other','version --cwd x','session resume f30a3001f850 --cwd x') {
            { ConvertFrom-SwArguments -Arguments $line.Split(' ') } | Should -Throw '2:*'
        }
    }

    It 'previews without creating the registry or starting a process' {
        $plan = Invoke-TestSession -Words session,start,goose,--what-if
        $plan.data.agent | Should -Be goose
        Test-Path -LiteralPath $script:sessionFile | Should -BeFalse
        Should -Invoke Start-SwHerdrServer -Times 0
        Should -Invoke Invoke-SwConsoleChild -Times 0
    }

    It 'reconciles request IDs, changes in pane location and blocked agents' {
        $launch = Invoke-TestSession -Words session,start,claude,--request-id,same
        $again = Invoke-TestSession -Words session,start,claude,--request-id,same
        $again.changed | Should -BeFalse
        $again.data.session.id | Should -Be $launch.data.id
        $again.data.session.activity | Should -Be blocked
        $again.data.session.canResume | Should -BeTrue
        { Invoke-TestSession -Words session,start,codex,--request-id,same } | Should -Throw '2:*'
        Should -Invoke Open-SwHerdrPane -Times 1 -Exactly
        $id = $launch.data.id
        (Invoke-TestSession -Words session,attach,$id,--json).data.attach | Should -Be "shellwave session attach $id"
        Should -Invoke Invoke-SwConsoleChild -Times 0
        { Invoke-TestSession -Words session,resume,$id } | Should -Throw '2:*'
        { Invoke-TestSession -Words session,stop,$id } | Should -Throw '2:*'
        { Invoke-TestSession -Words session,forget,$id,--yes } | Should -Throw '2:*'
        (Invoke-TestSession -Words session,stop,$id,--yes).changed | Should -BeTrue
        Should -Invoke Invoke-SwHerdr -Times 1 -ParameterFilter { ($Words -join ' ') -eq 'pane close w2:p4' }
    }

    It 'does not attach or close a reused pane or assume connection loss means stopped' {
        $id = (Invoke-TestSession -Words session,start,codex).data.id
        Mock Invoke-SwHerdr { throw 'disconnected' }
        (Invoke-TestSession -Words session,list).data.sessions[0].state | Should -Be unknown
        { Invoke-TestSession -Words session,stop,$id,--yes } | Should -Throw '3:*'
        Mock Invoke-SwHerdr { @{type='pane_list';panes=@(@{pane_id='w2:p4';tab_id='w2:t1';terminal_id='term_other'})} }
        (Invoke-TestSession -Words session,stop,$id,--yes).changed | Should -BeFalse
        { Invoke-TestSession -Words session,attach,$id } | Should -Throw '2:*'
        { Invoke-TestSession -Words session,resume,$id } | Should -Throw '2:*conversation*'
        (Invoke-TestSession -Words session,forget,$id,--yes).changed | Should -BeTrue
        (Invoke-TestSession -Words session,list).data.sessions.Count | Should -Be 0
        Should -Invoke Invoke-SwConsoleChild -Times 0
    }

    It 'uses an explicit ID and never falls back to the latest conversation' {
        $id = (Invoke-TestSession -Words session,start,codex).data.id
        Mock Test-SwHerdrServer { $false }
        (Invoke-TestSession -Words session,resume,$id,--conversation,abc-123).changed | Should -BeTrue
        Should -Invoke Invoke-SwHerdrLaunch -ParameterFilter { ($Arguments -join ' ') -eq 'resume abc-123' }
    }

    It 'ignores a Herdr path reference and stores only a matching ID' {
        $null = Invoke-TestSession -Words session,start,codex
        Mock Invoke-SwHerdr {
            @{type='pane_list';panes=@(@{pane_id='w2:p4';tab_id='w2:t1';terminal_id='term_test1';agent_session=@{kind='path';agent='codex';value='private-history'}})}
        }
        (Invoke-TestSession -Words session,list).data.sessions[0].canResume | Should -BeFalse
        [IO.File]::ReadAllText($script:sessionFile) | Should -Not -Match 'private-history'
        Mock Invoke-SwHerdr {
            @{type='pane_list';panes=@(@{pane_id='w2:p4';tab_id='w2:t1';terminal_id='term_test1';agent_session=@{kind='id';agent='codex';value='abc-123'}})}
        }
        (Invoke-TestSession -Words session,list).data.sessions[0].canResume | Should -BeTrue
        [IO.File]::ReadAllText($script:sessionFile) | Should -Match 'abc-123'
    }

    It 'refuses a reassigned pane between discovery and confirmation' {
        $id = (Invoke-TestSession -Words session,start,claude).data.id
        Mock Invoke-SwHerdr {
            @{type='pane_info';pane=@{pane_id='w2:p4';tab_id='w2:t1';terminal_id='term_different'}}
        } -ParameterFilter { $Words[1] -eq 'get' }
        { Invoke-TestSession -Words session,stop,$id,--yes } | Should -Throw '3:*changed*'
        { Invoke-TestSession -Words session,attach,$id } | Should -Throw '3:*changed*'
        Should -Invoke Invoke-SwHerdr -Times 0 -ParameterFilter { $Words[1] -in 'focus','close' }
        Should -Invoke Invoke-SwConsoleChild -Times 0
    }

    It 'treats incomplete or ambiguous snapshots as unknown' {
        $id = (Invoke-TestSession -Words session,start,claude).data.id
        Mock Invoke-SwHerdr { @{type='pane_list'} }
        (Invoke-TestSession -Words session,list).data.sessions[0].state | Should -Be unknown
        Mock Invoke-SwHerdr {
            @{type='pane_list';panes=@(
                @{pane_id='w2:p4';tab_id='w2:t1';terminal_id='term_test1'},
                @{pane_id='w2:p4';tab_id='w2:t1';terminal_id='term_test2'}
            )}
        }
        { Invoke-TestSession -Words session,forget,$id,--yes } | Should -Throw '3:*unavailable*'
        { Invoke-TestSession -Words session,stop,$id,--yes } | Should -Throw '3:*unavailable*'
    }

    It 'does not rewrite corrupt state or send it to Herdr' {
        $null = Invoke-TestSession -Words session,start,claude
        $text = [IO.File]::ReadAllText($script:sessionFile)
        foreach ($bad in @(
            ($text -replace '"version":1','"version":"1"'),
            ($text -replace '"conversation":"[^"]+"','"conversation":["a","b"]'),
            ($text -replace '"terminal":"term_test1"','"terminal":null'),
            ($text -replace '"processId":1','"processId":false'),
            "[$text]"
        )) {
            [IO.File]::WriteAllText($script:sessionFile,$bad)
            { Invoke-TestSession -Words session,list } | Should -Throw '3:*registry*'
            [IO.File]::ReadAllText($script:sessionFile) | Should -BeExactly $bad
        }
        Should -Invoke Invoke-SwHerdr -Times 0
    }

    It 'preserves ownership and deduplicates retries after a lost launch response' {
        Mock Invoke-SwHerdrLaunch { throw 'private native diagnostic' }
        $first = Invoke-TestSession -Words session,start,claude,--request-id,retry
        $first.exitCode | Should -Be 1
        $first.message | Should -Not -Match 'private'
        $again = Invoke-TestSession -Words session,start,claude,--request-id,retry
        $again.data.id | Should -Be $first.data.id
        $again.data.session.state | Should -Be live
        Should -Invoke Invoke-SwHerdrLaunch -Times 1 -Exactly
        Should -Invoke Invoke-SwHerdr -Times 0 -ParameterFilter { $Words[1] -eq 'close' }
    }

    It 'does not dispatch an agent when registration fails' {
        Mock Write-SwRegistryFile { throw 'disk full' } -ParameterFilter { $Database.sessions.Count -gt 0 }
        { Invoke-TestSession -Words session,start,claude } | Should -Throw '3:*not started*'
        Should -Invoke Invoke-SwHerdrLaunch -Times 0
        Should -Invoke Invoke-SwHerdr -Times 1 -Exactly -ParameterFilter { $Words[1] -eq 'close' }
    }

    It 'keeps the registry usable after a foreground child exits' {
        Mock Resolve-SwAgent { if ($Agent -ne 'herdr') { 'C:\fixed\goose.exe' } }
        { Invoke-TestSession -Words session,start,goose,--json } | Should -Throw '2:*'
        { Invoke-TestSession -Words session,start,goose,--backend,herdr } | Should -Throw '3:*'
        (Invoke-TestSession -Words session,start,goose).changed | Should -BeTrue
        (Invoke-TestSession -Words session,list).data.sessions[0].state | Should -Be stopped
        Should -Invoke Invoke-SwConsoleChild -Times 1 -Exactly -ParameterFilter { $Arguments[0] -eq 'session' }
    }
}
