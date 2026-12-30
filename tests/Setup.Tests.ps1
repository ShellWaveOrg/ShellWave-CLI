BeforeAll {
    foreach ($part in 'Core','Agent','Setup','Render','Theme','Cards','Screen','Tui') {
        . "$PSScriptRoot/../src/$part.ps1"
    }
    function Send-SetupKey {
        param([string]$Code,[char]$Letter=[char]0)
        Update-SwTuiKey $state ([pscustomobject]@{ Key=$Code; KeyChar=$Letter; Modifiers=0 })
    }
}

Describe 'Guided setup' {
    BeforeEach {
        Mock Resolve-SwAgent { if ($Agent -eq 'codex') { 'C:\sample\codex.exe' } }
        $ctx = @{ Config=@{}; Options=@{}; Operands=@()
            Capabilities=[pscustomobject]@{ width=80; height=24; interactive=$true; vt=$false; colorDepth='none'; glyphs='ascii' }
        }
        $state = New-SwTuiState $ctx
        $state.Request = ''
        $state.SessionsReady = $true
        $state.Agents = (Invoke-SwSetupCommand $ctx).data.agents
    }

    It 'opens once per local profile and keeps manual setup available' {
        $old = $env:LOCALAPPDATA
        try {
            $env:LOCALAPPDATA = $TestDrive
            Open-SwSetupWizard $state -FirstRun
            $state.Setup.Index | Should -Be 1
            (Get-Item "$TestDrive\ShellWave\cli\welcome.seen").Length | Should -Be 0
            Send-SetupKey Escape
            Open-SwSetupWizard $state -FirstRun
            $state.Setup | Should -BeNullOrEmpty
            Send-SetupKey W w
            $state.Setup.Step | Should -Be 1
        } finally { $env:LOCALAPPDATA = $old }
    }
    It 'leaves setup optional when local state is unavailable' {
        $old = $env:LOCALAPPDATA
        try {
            $env:LOCALAPPDATA = $null
            Open-SwSetupWizard $state -FirstRun
            $state.Setup | Should -BeNullOrEmpty
            Send-SetupKey W w
            $state.Setup.Step | Should -Be 1
        } finally { $env:LOCALAPPDATA = $old }
    }
    It 'suggests an installed agent without running anything' {
        Mock Test-SwSetupLoopback { throw 'unexpected network' }
        $result = Invoke-SwSetupCommand $ctx
        $result.data.available | Should -Be @('codex')
        $result.data.selected | Should -Be 'codex'
        $result.data.next[0] | Should -Be 'shellwave auth status codex'
        $result.changed | Should -BeFalse
        $result.exitCode | Should -Be 0
        $result.data.loopback | Should -Be 'not-checked'
        (Format-SwSetupSummary $result $ctx.Capabilities) -join ' ' | Should -Match 'shellwave auth status codex'
    }
    It 'prints one step per line for scripts' {
        $ctx.Capabilities.interactive = $false
        $lines = @(Format-SwSetupSummary (Invoke-SwSetupCommand $ctx) $ctx.Capabilities)
        $lines | Should -Be @('Installed agents codex.','','Next steps',
            '  Check sign-in            shellwave auth status codex',
            '  Start Codex here         shellwave session start codex',
            '  See when it needs you    Optional Herdr, https://herdr.dev/tui/docs/install/',
            '  Open the dashboard       shellwave')
        Mock Resolve-SwAgent { if ($Agent -in 'codex','goose') { "C:\sample\$Agent.exe" } }
        @(Format-SwSetupSummary (Invoke-SwSetupCommand $ctx) $ctx.Capabilities) | Should -Contain '  Use another agent        shellwave setup goose'
    }
    It 'mentions Herdr on one line only when it is missing and can help' {
        $link = 'https://herdr.dev/tui/docs/install/'
        foreach ($case in @(@('codex'),1),@(@('codex','herdr'),0),@(@('goose'),0)) {
            $have = $case[0]
            Mock Resolve-SwAgent { if ($Agent -in $have) { "C:\sample\$Agent.exe" } }
            $result = Invoke-SwSetupCommand $ctx
            foreach ($interactive in $true,$false) {
                $ctx.Capabilities.interactive = $interactive
                $lines = @(Format-SwSetupSummary $result $ctx.Capabilities)
                @($lines | Where-Object { $_ -match "See when it needs you +Optional Herdr, $link$" }).Count | Should -Be $case[1]
                @($lines | Where-Object { $_.Length -ge 80 }).Count | Should -Be 0
            }
            $result.message | Should -Not -Match $link
            $ctx.Capabilities.interactive = $true
            $state.Agents = $result.data.agents
            $state.Herdr = $result.data.herdr
            Open-SwSetupWizard $state
            Send-SetupKey Enter
            $lines = @((Format-SwTuiFrame $state $ctx 80 24) -split '\r?\n')
            @($lines | Where-Object { $_ -match "With Herdr, see when it needs you: $link" }).Count | Should -Be $case[1]
            "$lines" | Should -Match 'Enter +Start'
            Send-SetupKey Escape
        }
    }
    It 'gives only steps that work when <name>' -ForEach @(
        @{name='the named agent is missing';words=@('claude');steps=@('  Use another agent        shellwave setup codex')}
        @{name='the local model does not answer';words=@('opencode','loopback')
            steps=@('  Check again              shellwave setup opencode loopback','  Use another agent        shellwave setup codex')}
    ) {
        Mock Resolve-SwAgent { if ($Agent -in 'codex','opencode') { "C:\sample\$Agent.exe" } }
        Mock Test-SwSetupLoopback { $false }
        $ctx.Operands = $words
        $result = Invoke-SwSetupCommand $ctx
        $ctx.Capabilities.interactive = $false
        $lines = @(Format-SwSetupSummary $result $ctx.Capabilities)
        $lines[3..($lines.Count - 1)] | Should -Be ($steps + '  Open the dashboard       shellwave')
        $ctx.Capabilities.interactive = $true
        $lines = @(Format-SwSetupSummary $result $ctx.Capabilities)
        $lines -join ' ' | Should -Match 'not installed|unavailable'
        @($lines | Where-Object { $_.Length -ge 80 }).Count | Should -Be 0
    }
    It 'says where to get every agent when none is installed' {
        Mock Resolve-SwAgent { return $null }
        $result = Invoke-SwSetupCommand $ctx
        foreach ($interactive in $true,$false) {
            $ctx.Capabilities.interactive = $interactive
            $text = @(Format-SwSetupSummary $result $ctx.Capabilities) -join "`n"
            $text | Should -Match 'Install one of\s+these first'
            foreach ($agent in $result.data.agents) {
                Get-SwAgentGuide $agent.agent | Should -Match '^https://'
                $text | Should -Match ([regex]::Escape((Get-SwAgentGuide $agent.agent)))
            }
        }
    }
    It 'reports missing agents without pretending setup installed one' {
        Mock Resolve-SwAgent { return $null }
        $result = Invoke-SwSetupCommand $ctx
        $result.data.selected | Should -BeNullOrEmpty
        $result.message | Should -Match 'Install a supported agent'
        $ctx.Operands = @('claude')
        $result = Invoke-SwSetupCommand $ctx
        $result.exitCode | Should -Be 3
        $result.message | Should -Match '^Claude Code is not installed\. Get it from https://'
    }
    It 'rejects an unknown agent or target' {
        $ctx.Operands = @('unknown')
        { Invoke-SwSetupCommand $ctx } | Should -Throw '2:*'
        $ctx.Operands = @('opencode','https://example.com')
        { Invoke-SwSetupCommand $ctx } | Should -Throw '2:*'
    }
    It 'checks loopback only when requested and avoids claiming model access' {
        Mock Resolve-SwAgent { 'C:\sample\opencode.exe' }
        Mock Test-SwSetupLoopback { $true }
        $ctx.Operands = @('opencode','loopback')
        $ctx.Options.WhatIf = $true
        (Invoke-SwSetupCommand $ctx).data.loopback | Should -Be 'not-checked'
        Should -Invoke Test-SwSetupLoopback -Times 0
        $ctx.Options.WhatIf = $false
        $result = Invoke-SwSetupCommand $ctx
        $result.data.loopback | Should -Be 'reachable'
        $result.message | Should -Match 'unverified'
        Mock Test-SwSetupLoopback { $false }
        $failed = Invoke-SwSetupCommand $ctx
        $failed.exitCode | Should -Be 3
        $failed.data.loopback | Should -Be 'unreachable'
        $failed.message | Should -Match 'Check the local tunnel'
    }
    It 'rejects malformed ports before opening a connection' {
        Mock Test-SwSetupLoopback { throw 'unexpected connection' }
        foreach ($value in '0','65536','1.5','+443','1e3','host:80','80/','01','9999999999999') {
            $ctx.Operands = @('opencode','loopback',$value)
            { Invoke-SwSetupCommand $ctx } | Should -Throw '2:*'
        }
        Should -Invoke Test-SwSetupLoopback -Times 0
    }
    It 'probes exactly the requested local port without sending application bytes' {
        Mock Resolve-SwAgent { 'C:\sample\opencode.exe' }
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
        try {
            $listener.Start()
            $port = $listener.LocalEndpoint.Port
            $ctx.Operands = @('opencode','loopback',[string]$port)
            $ctx.Options.WhatIf = $true
            (Invoke-SwSetupCommand $ctx).data.loopbackPort | Should -Be $port
            $listener.Pending() | Should -BeFalse
            $ctx.Options.WhatIf = $false
            $result = Invoke-SwSetupCommand $ctx
            $result.data.loopback | Should -Be reachable
            $result.data.loopbackPort | Should -Be $port
            $listener.Pending() | Should -BeTrue
            $peer = $listener.AcceptTcpClient()
            try {
                $peer.ReceiveTimeout = 2000
                $peer.GetStream().ReadByte() | Should -Be -1
            } finally { $peer.Close() }
        } finally { $listener.Stop() }
        Mock Test-SwSetupLoopback { $false }
        $failed = Invoke-SwSetupCommand $ctx
        $failed.data.next[0] | Should -Be "shellwave setup opencode loopback $port"
    }
    It 'guides the first session without logging in or starting an agent' {
        (Format-SwTuiFrame $state $ctx 80 24) | Should -Match 'w +Guided setup'
        Send-SetupKey W w
        $state.Setup.Index | Should -Be 1
        (Format-SwTuiFrame $state $ctx 80 24) | Should -Match '1 of 2'
        Send-SetupKey Enter
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match '2 of 2'
        $frame | Should -Match 'shellwave session start codex'
        @($frame -split '\r?\n' | Where-Object { $_.Length -ge 80 }).Count | Should -Be 0
        Send-SetupKey Enter
        $state.AgentName | Should -Be codex
        $state.Setup | Should -BeNullOrEmpty
        $state.Tab | Should -Be 6
        $state.Request | Should -Be auth
        $state.Action | Should -Be list
        $state.PendingSessionKey.KeyChar | Should -Be 'n'
        $state.Confirm | Should -BeNullOrEmpty
    }
    It 'carries <key> to Sessions and nowhere else' -ForEach @(@{key='l'},@{key='s'},@{key='d'}) {
        Send-SetupKey W w
        Send-SetupKey Enter
        Send-SetupKey $key.ToUpper() $key
        $state.Tab | Should -Be 6
        $state.PendingSessionKey.KeyChar | Should -Be $key
        $state.Confirm | Should -BeNullOrEmpty
        Open-SwTuiPage -State $state -Tab 0
        $state.PendingSessionKey | Should -BeNullOrEmpty
        # A missing agent has nothing to sign in to.
        $state.Index = 0
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'Enter +How to get Claude Code'
        Send-SetupKey W w
        Send-SetupKey UpArrow
        Send-SetupKey Enter
        Send-SetupKey $key.ToUpper() $key
        $state.Tab | Should -Be 0
        $state.PendingSessionKey | Should -BeNullOrEmpty
    }
    It 'explains account check limits for <name> without starting a request' -ForEach @(
        @{name='opencode';hint='count saved connections'}
        @{name='hermes';hint='Account status is unavailable'}
        @{name='goose';hint='can use quota'}
    ) {
        $state.Agents = @(@{agent=$name;installed=$true})
        Send-SetupKey W w
        Send-SetupKey Enter
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match $hint
        $frame | Should -Match "shellwave session start $name"
        $state.Request | Should -BeNullOrEmpty
        $state.Confirm | Should -BeNullOrEmpty
    }
    It 'shows recovery steps for missing tools and keeps navigation reversible' {
        Send-SetupKey W w
        Send-SetupKey UpArrow
        Send-SetupKey Enter
        (Format-SwTuiFrame $state $ctx 80 24) | Should -Match 'SHELLWAVE_AGENT_CLAUDE'
        Send-SetupKey Enter
        $state.Tab | Should -Be 0
        Send-SetupKey Backspace
        $state.Setup.Step | Should -Be 1
        Send-SetupKey Escape
        $state.Setup | Should -BeNullOrEmpty
        $state.Quit | Should -BeFalse
        Send-SetupKey W w
        Send-SetupKey Enter
        Send-SetupKey F f
        $state.Request | Should -Be auth
        $state.Setup.Step | Should -Be 2
        $state.Request = ''
        $state.Busy = $true
        Send-SetupKey Enter
        Send-SetupKey F f
        $state.Request | Should -Be ''
        $state.Tab | Should -Be 0
        Send-SetupKey Escape
        $state.Setup | Should -BeNullOrEmpty
    }
}
