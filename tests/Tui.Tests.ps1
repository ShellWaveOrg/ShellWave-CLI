BeforeAll {
    . "$PSScriptRoot/../src/Tui.ps1"
    . "$PSScriptRoot/../src/Theme.ps1"
    . "$PSScriptRoot/../src/Render.ps1"
    function Invoke-SwCommand { param($Context) throw "Unexpected fixture call $($Context.Command)" }
    function Send-TestKey {
        param($Name,[char]$Character = [char]0)
        Update-SwTuiKey -State $state -Key ([pscustomobject]@{ Key=$Name; KeyChar=$Character; Modifiers=0 })
    }
    @"
@{ RootModule='ShellWave.psm1'; ModuleVersion='1.0' }
"@ | Set-Content (Join-Path $TestDrive ShellWave.psd1) -Encoding UTF8
    @'
function Invoke-SwCommand {
    param($Context)
    & $Context.Progress 'mock work' 55
    if ($Context.ContainsKey("Gate")) {
        $Context.Ready.Set()
        $null = $Context.Gate.Wait(10000)
    }
    $Context.Config.provider = 'mock'
    $Context.Capabilities.width = 123
    $message = "$($Context.Command) $($Context.Operands -join ',') $($Context.Options.Manifest) $($Context.Options.Yes)"
    $Context.Options.Manifest = 'changed'
    $data = @{
        id='123456789abc'
        herdr=(!$Context.NoHerdr)
        agents=@(@{agent='claude';installed=$true},@{agent='codex';installed=$true})
        status='signed-out'
        sessions=@(
            @{id='012345abcdef';agent='codex';backend='herdr';cwd='C:\mock';state='live';activity='idle';canResume=$false}
            @{id='abcdef012345';agent='claude';backend='herdr';cwd='C:\test';state='stopped';activity='done';canResume=$true}
            @{id='INVALID00000'}
        )
        operations=@(@{name='mock';action='test';message='done'})
        components=@(@{name='desktop';installed=$false;detail='missing'})
        installedComponents=0;updateFailureReports=$null;usageNote='Usage unavailable because ShellWave has no supported aggregate usage API.'
        checks=@(@{state='warn';name='test';detail='missing';fix='repair'},@{state='ok';name='ok';detail='ready';fix='unneeded'})
        provider='mock';settings=@{provider='auto'}
    }
    if ($Context.FixtureSessions) { $data.sessions = $Context.FixtureSessions }
    if ($Context.FixtureAgents) { $data.agents = $Context.FixtureAgents }
    [pscustomobject]@{ exitCode=0; message=$message; data=$data }
}
'@ | Set-Content (Join-Path $TestDrive ShellWave.psm1) -Encoding UTF8
    function Invoke-TestWorker {
        $state.Busy = $true
        $work = Start-SwTuiWork -Context $ctx -State $state
        $state.Request = ''
        $work.Handle.AsyncWaitHandle.WaitOne(10000) | Should -BeTrue
        Receive-SwTuiWork -Job $work -State $state
        $state.Busy | Should -BeFalse
        $state.Percent | Should -Be 55
    }
}
Describe 'ShellWave console' {
BeforeEach {
    $ctx = @{
        Root=$TestDrive;Config=@{provider='auto'}
        Options=@{Manifest='';Yes=$false;WhatIf=$true;Quiet=$false}
        Capabilities=[pscustomobject]@{interactive=$true;canReadKey=$true;isRedirected=$false;isRemoting=$false
            vt=$true;colorDepth='none';glyphs='ascii';width=80;height=24}
    }
    $script:state = New-SwTuiState -Context $ctx
}

    It 'rejects redirected input before touching the console' {
        $ctx.Capabilities.isRedirected=$true
        { Start-SwTui -Context $ctx } | Should -Throw '*shellwave status*'
    }
    It 'fits each page at <width> columns with a fixed footer in <tier> mode' -ForEach @(
        foreach ($tier in 'ascii','box','unicode') {
            foreach ($width in 80,100) { @{ tier=$tier; width=$width } }
        }
    ) {
        $ctx.Capabilities.width = $width
        $ctx.Capabilities.glyphs = $tier
        foreach ($number in 1..7) {
            Send-TestKey Text ([string]$number)
            $state.Tab | Should -Be ($number - 1)
            $frame = Format-SwTuiFrame $state $ctx $width 24
            $lines = $frame -split '\r?\n'
            $lines.Count | Should -Be 24
            $lines[6] | Should -Match "\[$number $($state.Tabs[$number - 1])\]"
            $lines[22] | Should -Match 'q quit$'
            @($lines | Where-Object { $_.Length -ge $width }).Count | Should -Be 0
            if ($tier -eq 'ascii') { $frame | Should -Not -Match '[^\x00-\x7f]' }
        }
    }
    It 'redraws only the selection or spinner and emits nothing for identical frames' {
        $ctx.Capabilities.colorDepth = 'truecolor'
        Send-TestKey Text '2'
        $old = (Format-SwTuiFrame $state $ctx 80 24) -split '\r?\n'
        Format-SwScreenUpdate $old $old $ctx.Capabilities | Should -BeExactly ''
        Send-TestKey DownArrow
        $new = (Format-SwTuiFrame $state $ctx 80 24) -split '\r?\n'
        $change = Format-SwScreenUpdate $new $old $ctx.Capabilities
        $change | Should -Match 'Desktop'
        $change | Should -Match 'Connect'
        $change | Should -Not -Match 'Install|Dashboard|\x1b\[2J'
        [regex]::Matches($change,'\x1b\[\d+;1H').Count | Should -Be 2
        $state.Busy = $true
        $old = (Format-SwTuiFrame $state $ctx 80 24) -split '\r?\n'
        $state.Tick++
        $new = (Format-SwTuiFrame $state $ctx 80 24) -split '\r?\n'
        $change = Format-SwScreenUpdate $new $old $ctx.Capabilities
        [regex]::Matches($change,'\x1b\[\d+;1H').Count | Should -Be 1
        $change | Should -Match '^\x1b\[21;1H.*\x1b\[K$'
    }
    It 'remembers a destination during discovery and never replays actions there' {
        $state.Busy = $true
        Send-TestKey Text '6'
        Send-TestKey Tab
        Send-TestKey N n
        Send-TestKey Y y
        $state.NextTab | Should -Be 6
        Invoke-TestWorker
        $state.Request | Should -Be auth
        $state.Action | Should -Be list
        $state.NextTab | Should -BeNullOrEmpty
        $state.Busy = $true
        Send-TestKey L l
        Send-TestKey Text '2'
        Send-TestKey Escape
        Invoke-TestWorker
        $state.Tab | Should -Be 6
        $state.PendingSessionKey | Should -BeNullOrEmpty
        $state.Confirm | Should -Be ''
    }
    It 'uses digits as text while editing and never queues them during an install' {
        Send-TestKey Text '2'
        Send-TestKey M m
        Send-TestKey Text '7'
        $state.Buffer | Should -Be '7'
        Send-TestKey Escape
        $state.Busy = $true
        Send-TestKey Text '7'
        $state.Tab | Should -Be 1
        $state.NextTab | Should -BeNullOrEmpty
    }
    It 'runs only selected components in a fresh fake module with independent options' {
        Send-TestKey Tab
        Send-TestKey Enter
        $state.Request | Should -Be ''
        Send-TestKey Spacebar ' '
        Send-TestKey J j
        Send-TestKey Spacebar ' '
        Send-TestKey M m
        foreach ($c in 'test file.json'.ToCharArray()) { Send-TestKey Text $c }
        Send-TestKey Enter
        Send-TestKey Y y
        Send-TestKey Enter
        Invoke-TestWorker
        $state.Message | Should -Be 'install desktop,connect test file.json True'
        $ctx.Options.Manifest | Should -Be ''
        $ctx.Config.provider | Should -Be auto
        $ctx.Capabilities.width | Should -Be 80
        Send-TestKey RightArrow
        Send-TestKey UpArrow
        Send-TestKey Spacebar ' '
        Send-TestKey Enter
        Invoke-TestWorker
        $state.Message | Should -Be 'update connect test file.json True'
    }
    It 'chains dashboard reads and shows doctor and configuration data' {
        Invoke-TestWorker
        $state.Request | Should -Be stats
        Invoke-TestWorker
        ($state.Lines -join ',') | Should -Match 'desktop.*Usage.*unavailable'
        $state.Message | Should -Be ''
        $state.Lines[-1] | Should -Match '^Usage\s+Unavailable in the CLI$'
        foreach ($i in 1..3) { Send-TestKey Tab }
        Invoke-TestWorker
        ($state.Lines -join ',') | Should -Match repair
        ($state.Lines -join ',') | Should -Not -Match unneeded
        Send-TestKey Tab
        Invoke-TestWorker
        ($state.Lines -join ',') | Should -Match auto
        Send-TestKey E e
        foreach ($c in 'direct'.ToCharArray()) { Send-TestKey Text $c }
        Send-TestKey Enter
        Invoke-TestWorker
        $state.Message | Should -Match 'config set,provider,direct'
        $ctx.Config.provider | Should -Be auto
    }
    It 'shows compact log records without raw arguments or control sequences' {
        $line = '{"time":"2026-12-20T20:00:00Z","level":"info","event":"end","command":"install","arguments":["secret"],"name":"\u001b[2J","exitCode":0,"changed":true}'
        Format-SwTuiLog -Line $line | Should -Be '2026-12-20 20:00:00Z  info  end  install  exit 0  changed'
        Format-SwTuiLog -Line 'broken' | Should -Be 'Unreadable log entry'
    }
    It 'keeps the quit hint visible at minimum width and defers busy exits' {
        Send-TestKey Tab
        Format-SwTuiFrame -State $state -Context $ctx -Width 80 -Height 24 | Should -Match 'q quit'
        $state.Busy = $true
        Send-TestKey Help '?'
        $state.Help | Should -BeTrue
        Format-SwTuiFrame -State $state -Context $ctx -Width 80 -Height 24 | Should -Match 'q or Ctrl\+C'
        Send-TestKey Q q
        $state.CloseAfterWork | Should -BeTrue
        $state.Quit | Should -BeFalse
    }
    It 'filters logs literally and cancels edits and help before quitting' {
        Send-TestKey LeftArrow
        Send-TestKey LeftArrow
        $state.Request | Should -Be logs
        $state.Lines = @('a[b','abc')
        Send-TestKey Slash '/'
        Send-TestKey Text '['
        Send-TestKey Enter
        @(Get-SwTuiRow -State $state) | Should -Be 'a[b'
        Send-TestKey Slash '/'
        Send-TestKey Escape
        Send-TestKey Help '?'
        Send-TestKey Escape
        $state.Quit | Should -BeFalse
        Send-TestKey Q q
        $state.Quit | Should -BeTrue
    }
    It 'loads only inventories on entry and requires explicit status and native login' {
        Send-TestKey LeftArrow
        $state.Tab | Should -Be 6
        $state.Request | Should -Be auth
        $state.Action | Should -Be list
        Invoke-TestWorker
        $state.Request | Should -Be session
        $state.Action | Should -Be list
        Invoke-TestWorker
        $state.Request | Should -Be ''
        $state.Sessions.Count | Should -Be 2
        $state.Backend | Should -Be herdr
        Send-TestKey A a
        Send-TestKey S s
        $state.Action | Should -Be status
        Test-SwTuiHandoff -State $state | Should -BeFalse
        Invoke-TestWorker
        $state.Message | Should -Match 'codex.*signed-out'
        Send-TestKey L l
        $state.Request | Should -Be ''
        Send-TestKey Escape
        $state.Request | Should -Be ''
        Send-TestKey L l
        Send-TestKey Y y
        Test-SwTuiHandoff -State $state | Should -BeTrue
        $copy = Copy-SwTuiContext -Context $ctx -State $state
        $copy.Command | Should -Be auth
        $copy.Operands -join ' ' | Should -Be 'login codex'
        $copy.Options.Yes | Should -BeFalse
    }
    It 'retains early login through both inventories without accepting an early y' {
        Send-TestKey LeftArrow
        $state.Busy = $true
        Send-TestKey L l
        Send-TestKey Y y
        Invoke-TestWorker
        $state.Request | Should -Be session
        $state.Confirm | Should -Be ''
        Invoke-TestWorker
        $state.Confirm | Should -Be login
        $state.Target | Should -Be claude
        $state.Request | Should -Be ''
        $state.PendingSessionKey | Should -BeNullOrEmpty
    }
    It 'defers attach until the post-start inventory arrives and permits cancellation' {
        Send-TestKey LeftArrow
        Invoke-TestWorker
        Invoke-TestWorker
        Send-TestKey N n
        Send-TestKey Y y
        Invoke-TestWorker
        $state.Request | Should -Be session
        $state.Busy = $true
        $ctx.FixtureSessions = @($state.Sessions[0],@{id='123456789abc';agent='claude';backend='herdr';state='live'})
        $state.Sessions = @()
        Send-TestKey Enter
        Invoke-TestWorker
        $state.Confirm | Should -Be attach
        $state.Target | Should -Be '123456789abc'
        $state.Request | Should -Be ''
        Send-TestKey Escape
        Send-TestKey F f
        $state.Busy = $true
        Send-TestKey X x
        Send-TestKey Escape
        Invoke-TestWorker
        Invoke-TestWorker
        $state.Confirm | Should -Be ''
    }
    It 'requires confirmation for the exact live session and refreshes after stop' {
        Send-TestKey LeftArrow
        Invoke-TestWorker
        Invoke-TestWorker
        Send-TestKey X x
        $state.Request | Should -Be ''
        $frame = Format-SwTuiFrame -State $state -Context $ctx -Width 80 -Height 24
        $frame | Should -Match 'Confirm stop 012345abcdef'
        $frame | Should -Match 'y confirm'
        Send-TestKey Enter
        $state.Request | Should -Be ''
        Send-TestKey X x
        Send-TestKey Y y
        $copy = Copy-SwTuiContext -Context $ctx -State $state
        $copy.Operands -join ' ' | Should -Be 'stop 012345abcdef'
        $copy.Options.Yes | Should -BeTrue
        $ctx.Options.Yes | Should -BeFalse
        Invoke-TestWorker
        $state.Action | Should -Be list
        Invoke-TestWorker
        Send-TestKey Enter
        Send-TestKey Y y
        Test-SwTuiHandoff -State $state | Should -BeTrue
        $state.Action | Should -Be attach
    }
    It 'defaults to foreground without Herdr and warns on a shared project' {
        $ctx.NoHerdr = $true
        Send-TestKey LeftArrow
        Invoke-TestWorker
        Invoke-TestWorker
        $state.Backend | Should -Be foreground
        $state.Project = 'C:\mock'
        Send-TestKey N n
        $frame = Format-SwTuiFrame -State $state -Context $ctx -Width 80 -Height 24
        $frame | Should -Match 'Edits may conflict'
        $frame | Should -Match 'Confirm start claude via foreground'
        ($frame -split "`n").Count | Should -BeLessOrEqual 24
        Send-TestKey Y y
        Test-SwTuiHandoff -State $state | Should -BeTrue
    }
    It 'runs detached starts off thread and routes explicit foreground resume to the console' {
        Send-TestKey LeftArrow
        Invoke-TestWorker
        Invoke-TestWorker
        Send-TestKey N n
        Send-TestKey Y y
        Test-SwTuiHandoff -State $state | Should -BeFalse
        Invoke-TestWorker
        $state.Notice | Should -Match 'session start,claude'
        Invoke-TestWorker
        $state.Index | Should -Be -1
        Send-TestKey Enter
        $state.Confirm | Should -Be ''
        Send-TestKey J j
        Send-TestKey R r
        $state.Confirm | Should -Be ''
        Send-TestKey J j
        Send-TestKey X x
        $state.Confirm | Should -Be ''
        Send-TestKey B b
        Send-TestKey R r
        Send-TestKey Y y
        Test-SwTuiHandoff -State $state | Should -BeTrue
        $copy = Copy-SwTuiContext -Context $ctx -State $state
        $copy.Options.Backend | Should -Be foreground
        $copy.Operands -join ' ' | Should -Be 'resume abcdef012345'
    }
    It 'keeps agent and session identities through reordering and never queues stop' {
        Send-TestKey LeftArrow
        Invoke-TestWorker
        Invoke-TestWorker
        Send-TestKey A a
        $ctx.FixtureAgents = @($state.Agents[1],$state.Agents[0])
        $ctx.FixtureSessions = @($state.Sessions[1],$state.Sessions[0])
        Send-TestKey F f
        $state.Busy = $true
        Send-TestKey X x
        $state.PendingSessionKey | Should -BeNullOrEmpty
        Invoke-TestWorker
        Invoke-TestWorker
        $state.Confirm | Should -Be ''
        $state.Agents[$state.AgentIndex].agent | Should -Be codex
        $state.Index | Should -Be 1
        Send-TestKey D d
        Send-TestKey Enter
        $state.Index | Should -Be 1
        Send-TestKey X x
        $state.Target | Should -Be '012345abcdef'
        $state.Sessions[1].agent = 'claude'
        Send-TestKey Y y
        $state.Request | Should -Be ''
        $state.Message | Should -Match 'Selection changed'
    }
    It 'rejects a delayed attach if the selected ID belongs to another agent' {
        Send-TestKey LeftArrow
        Invoke-TestWorker
        Invoke-TestWorker
        $ctx.FixtureSessions = @(@{id='012345abcdef';agent='claude';backend='herdr';state='live'})
        Send-TestKey F f
        $state.Busy = $true
        Send-TestKey Enter
        Invoke-TestWorker
        Invoke-TestWorker
        $state.Index | Should -Be -1
        $state.Confirm | Should -Be ''
        Send-TestKey X x
        $state.Confirm | Should -Be ''
    }
    It 'restores console input and resized capabilities after a thrown native command' {
        Mock Write-SwTuiMode {}
        Mock Invoke-SwCommand { throw 'private fixture detail' }
        Mock Get-SwCapabilities {
            [pscustomobject]@{interactive=$true;canReadKey=$true;isRedirected=$false;isRemoting=$false;width=72;height=20}
        }
        $state.Request = 'auth'
        $state.Action = 'login'
        $state.Target = 'codex'
        Invoke-SwTuiHandoff -Context $ctx -State $state -Previous $false
        $state.Request | Should -Be ''
        $state.Message | Should -Match 'Console command failed'
        $state.Message | Should -Not -Match 'private'
        $ctx.Capabilities.width | Should -Be 72
        Should -Invoke Write-SwTuiMode -Times 1 -Exactly -ParameterFilter { !$Active -and !$Previous }
        Should -Invoke Write-SwTuiMode -Times 1 -Exactly -ParameterFilter { $Active -and $Capabilities.height -eq 20 }
    }
    It 'fails safely if keyboard input becomes unavailable after handoff' {
        Mock Write-SwTuiMode {}
        Mock Invoke-SwCommand { [pscustomobject]@{exitCode=1;message='fixture failure'} }
        Mock Get-SwCapabilities { [pscustomobject]@{interactive=$false;canReadKey=$false} }
        $state.Request = 'session'
        $state.Action = 'attach'
        $state.Target = '012345abcdef'
        { Invoke-SwTuiHandoff -Context $ctx -State $state -Previous $true } | Should -Throw '*Console unavailable*'
        Should -Invoke Write-SwTuiMode -Times 0 -Exactly -ParameterFilter { $Active }
    }
    It 'honors Ctrl+C before a delayed login can be presented' {
        Send-TestKey LeftArrow
        $state.Busy = $true
        Send-TestKey L l
        Send-TestKey C ([char]3)
        $state.CloseAfterWork | Should -BeTrue
        Invoke-TestWorker
        Invoke-TestWorker
        $state.Confirm | Should -Be ''
        $state.PendingSessionKey | Should -BeNullOrEmpty
    }
    It 'displays progress before completion and ignores repeated actions' {
        $ctx.Gate = [Threading.ManualResetEventSlim]::new()
        $ctx.Ready = [Threading.ManualResetEventSlim]::new()
        Send-TestKey Tab
        Send-TestKey Spacebar ' '
        Send-TestKey Enter
        $work = Start-SwTuiWork -Context $ctx -State $state
        $state.Request = ''
        $state.Busy = $true
        try {
            $ctx.Ready.Wait(10000) | Should -BeTrue
            Receive-SwTuiWork -Job $work -State $state
            $state.Busy | Should -BeTrue
            Format-SwTuiFrame -State $state -Context $ctx -Width 80 -Height 24 | Should -Match '55% mock work'
            Send-TestKey Enter
            $state.Request | Should -Be ''
        } finally {
            $ctx.Gate.Set()
            $null = $work.Handle.AsyncWaitHandle.WaitOne(10000)
            $work.Worker.Dispose()
            $ctx.Gate.Dispose()
            $ctx.Ready.Dispose()
        }
    }
    It 'clips long rows, sanitizes controls and fits 80x24' {
        $state.Lines = @("line$([char]7)" + ('a' * 100)) * 30
        $frame = Format-SwTuiFrame -State $state -Context $ctx -Width 80 -Height 24
        $frame | Should -Not -Match ([string][char]7)
        ($frame -split "`n").Count | Should -BeLessOrEqual 24
        $frame | Should -Match 'Enter refresh'
        Format-SwTuiFrame -State $state -Context $ctx -Width 79 -Height 24 | Should -Match '80x24'
    }
}
