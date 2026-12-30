BeforeAll {
    . "$PSScriptRoot/../src/Tui.ps1"
    . "$PSScriptRoot/../src/Setup.ps1"
    . "$PSScriptRoot/../src/Teams.ps1"
    . "$PSScriptRoot/../src/Cards.ps1"
    . "$PSScriptRoot/../src/Screen.ps1"
    . "$PSScriptRoot/../src/Theme.ps1"
    . "$PSScriptRoot/../src/Render.ps1"
    . "$PSScriptRoot/../src/Commands.ps1"
    . "$PSScriptRoot/../src/Assist.ps1"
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
    if ($Context.FixtureComponents) { $data.components = $Context.FixtureComponents }
    if ($Context.FailCommand -eq $Context.Command) {
        return [pscustomobject]@{ exitCode=5; message='Fixture read failed.'; data=$null }
    }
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
    function Set-TestScene {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Test state only.')]
        param($Name)
        # Fixed content for the recorded screens.
        $state.Version = '1.2.3'
        $state.Project = 'C:\work\shop'
        $state.Request = ''
        $state.Tab = 7
        $state.Agents = @(@{agent='claude';installed=$true},@{agent='codex';installed=$true},@{agent='grok';installed=$false},@{agent='opencode';installed=$true})
        $state.Ask.Agent = 'codex'
        foreach ($c in 'Where is the total rounded, and why are 3 cents missing?'.ToCharArray()) { Send-TestKey Text $c }
        if ($Name -eq 'ask') {
            foreach ($i in 1..8) { Send-TestKey LeftArrow }
            return
        }
        $answer = "## Short answer`n`nThe total is rounded **per line** in ``cart.js``, before the lines are added up. Each line can lose up to half a cent.`n`n" +
            "- Add the exact amounts first, then round the sum once at the end of the calculation`n- Keep amounts in cents`n`n``````js`nconst total = Math.round(sum);`n```````n`n" +
            "### Next step`n`nCheck the tests that expect the old total."
        Set-SwTuiAnswer -State $state -Result ([pscustomobject]@{exitCode=0;message='Codex answered in 8.4 s, 12,345 tokens in, 210 out. Continue with shellwave session start codex --conversation id-1'
            data=[pscustomobject]@{status='answered';agent='codex';text=$answer;conversation='id-1';directory='C:\work\shop'}})
        if ($Name -eq 'palette') {
            Send-TestKey P ([char]16)
            Send-TestKey Text 'e'
            foreach ($i in 1..3) { Send-TestKey DownArrow }
        }
    }
    function Invoke-FixtureStep {
        # Like Invoke-TestWorker, without assertions about success or progress.
        $state.Busy = $true
        $work = Start-SwTuiWork -Context $ctx -State $state
        $state.Request = ''
        $null = $work.Handle.AsyncWaitHandle.WaitOne(10000)
        Receive-SwTuiWork -Job $work -State $state
    }
}
Describe 'ShellWave console' {
BeforeAll { $script:defaultAgent = $env:SHELLWAVE_DEFAULT_AGENT }
AfterAll { $env:SHELLWAVE_DEFAULT_AGENT = $script:defaultAgent }
BeforeEach {
    $env:SHELLWAVE_DEFAULT_AGENT = ''
    $ctx = @{
        Root=$TestDrive;Config=@{provider='auto'}
        Options=@{Manifest='';Yes=$false;WhatIf=$true;Quiet=$false}
        Capabilities=[pscustomobject]@{interactive=$true;canReadKey=$true;isRedirected=$false;isRemoting=$false
            vt=$true;colorDepth='none';glyphs='ascii';width=80;height=24}
    }
    $script:state = New-SwTuiState -Context $ctx
}

    It 'opens Teams from home, handles an idle coordinator and pages without changing tabs' {
        $state.Request = ''
        Send-TestKey T t
        (Format-SwTuiFrame $state $ctx 80 24) | Should -Match 'Reading team activity'
        $state.TeamView.Activity = @{running=0;teams=@()}
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match 'No active teams'
        $frame | Should -Match 'Q or Esc'
        $tasks = @(foreach ($n in 1..17) { @{id="step$n";agent='codex';status='running';text='secret'} })
        $state.TeamView.Activity = @{running=1;teams=@(@{id='aaaaaaaaaaaa';status='running';tasks=$tasks})}
        Send-TestKey RightArrow
        Send-TestKey PageDown
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match 'Page 2/2'
        $frame | Should -Match 'step17'
        $frame | Should -Not -Match 'secret'
        Send-TestKey LeftArrow
        $state.TeamView.Page | Should -Be 0
        Send-TestKey Escape
        $state.TeamView | Should -BeNullOrEmpty
        $state.Tab | Should -Be 0
        Send-TestKey T t
        Send-TestKey Q q
        $state.Quit | Should -BeFalse
        $state.TeamView | Should -BeNullOrEmpty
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
        foreach ($number in 1..8) {
            Send-TestKey Text ([string]$number)
            $state.Tab | Should -Be ($number - 1)
            $frame = Format-SwTuiFrame $state $ctx $width 24
            $lines = $frame -split '\r?\n'
            $lines.Count | Should -Be 24
            # The heavy rule marks the page even when color is disabled.
            $strong = Get-SwGlyph strong $ctx.Capabilities
            $name = "$number $($state.Tabs[$number - 1])"
            # Eight full names do not fit at 80 columns.
            if ($number -eq 1 -and $width -eq 80) { $name = '1 Home' }
            $lines[1].IndexOf($strong) | Should -Be $lines[0].IndexOf($name)
            @($lines[1].ToCharArray() | Where-Object { $_ -eq $strong }).Count | Should -Be $name.Length
            # Letters are text while a question is typed, so that page names other keys.
            $keys = if ($number -eq 8) { 'Enter Send +Up/Down Agent +Tab Pages +Esc Stop typing' } else { '\? Help +q Quit' }
            $lines[23] | Should -Match "$keys.* +ShellWave"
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
        $change | Should -Not -Match 'components|Dashboard|\x1b\[2J'
        [regex]::Matches($change,'\x1b\[\d+;1H').Count | Should -Be 2
        $state.Busy = $true
        $old = (Format-SwTuiFrame $state $ctx 80 24) -split '\r?\n'
        $state.Tick++
        $new = (Format-SwTuiFrame $state $ctx 80 24) -split '\r?\n'
        $change = Format-SwScreenUpdate $new $old $ctx.Capabilities
        [regex]::Matches($change,'\x1b\[\d+;1H').Count | Should -Be 1
        $change | Should -Match '^\x1b\[22;1H.*\x1b\[K$'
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
        foreach ($next in 'session','status','stats','') {
            Invoke-TestWorker
            $state.Request | Should -Be $next
        }
        $state.Message | Should -Be ''
        $state.Reports | Should -Be 0
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match 'Desktop +o Not installed'
        $frame | Should -Match 'Coding agents -+ 2 installed'
        $frame | Should -Match 'Sessions -+ 1 active'
        foreach ($i in 1..3) { Send-TestKey Tab }
        Invoke-TestWorker
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match repair
        $frame | Should -Not -Match unneeded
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
        Format-SwTuiFrame -State $state -Context $ctx -Width 80 -Height 24 | Should -Match 'q Quit'
        $state.Busy = $true
        Send-TestKey Help '?'
        $state.Help | Should -BeTrue
        Format-SwTuiFrame -State $state -Context $ctx -Width 80 -Height 24 | Should -Match 'q Quit when finished'
        Send-TestKey Q q
        $state.CloseAfterWork | Should -BeTrue
        $state.Quit | Should -BeFalse
    }
    It 'filters logs literally and cancels edits and help before quitting' {
        Send-TestKey Text '6'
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
        Send-TestKey Text '7'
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
        $state.Accounts.codex | Should -Be 'Signed out'
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'Account +! Signed out'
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
        Send-TestKey Text '7'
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
        Send-TestKey Text '7'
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
        Send-TestKey Text '7'
        Invoke-TestWorker
        Invoke-TestWorker
        Send-TestKey X x
        $state.Request | Should -Be ''
        $frame = Format-SwTuiFrame -State $state -Context $ctx -Width 80 -Height 24
        $frame | Should -Match 'Stop Codex in mock\?'
        $frame | Should -Match 'y Stop +Any other key Cancel'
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
        Send-TestKey Text '7'
        Invoke-TestWorker
        Invoke-TestWorker
        $state.Backend | Should -Be foreground
        $state.Project = 'C:\mock'
        Send-TestKey N n
        $frame = Format-SwTuiFrame -State $state -Context $ctx -Width 80 -Height 24
        $frame | Should -Match 'Edits may conflict'
        $frame | Should -Match 'Start Claude Code in mock in this console\?'
        ($frame -split "`n").Count | Should -BeLessOrEqual 24
        Send-TestKey Y y
        Test-SwTuiHandoff -State $state | Should -BeTrue
    }
    It 'runs detached starts off thread and routes explicit foreground resume to the console' {
        Send-TestKey Text '7'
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
        Send-TestKey Text '7'
        Invoke-TestWorker
        Invoke-TestWorker
        Send-TestKey A a
        $ctx.FixtureAgents = @($state.Agents[1],$state.Agents[0])
        $ctx.FixtureSessions = @($state.Sessions[1],
            @{id='aaaaaaaaaaaa';agent='codex';backend='herdr';cwd='C:\new';state='live'},$state.Sessions[0])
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
        Send-TestKey Text '7'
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
        Send-TestKey Text '7'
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
        Send-TestKey Text '6'
        $state.Lines = @("line$([char]7)" + ('a' * 100)) * 30
        $state.Index = 29
        $frame = Format-SwTuiFrame -State $state -Context $ctx -Width 80 -Height 24
        $frame | Should -Not -Match ([string][char]7)
        ($frame -split "`n").Count | Should -BeLessOrEqual 24
        $frame | Should -Match 'f Refresh'
        Format-SwTuiFrame -State $state -Context $ctx -Width 79 -Height 24 | Should -Match '80x24'
    }

    It 'opens a start confirmation from the dashboard only after a fresh inventory' {
        foreach ($i in 1..4) { Invoke-TestWorker }
        Send-TestKey Enter
        $state.Tab | Should -Be 6
        $state.Request | Should -Be auth
        $state.Action | Should -Be list
        $state.Confirm | Should -Be ''
        $state.Busy = $true
        Send-TestKey Y y
        Invoke-TestWorker
        Invoke-TestWorker
        $state.Confirm | Should -Be start
        $state.Target | Should -Be claude
        $state.Request | Should -Be ''
        Send-TestKey Escape
        $state.Confirm | Should -Be ''
        $state.Request | Should -Be ''
    }
    It 'attaches to the selected dashboard session through the same confirmation' {
        foreach ($i in 1..2) { Invoke-TestWorker }
        # The lists are ready while the component check is still running.
        $state.Busy = $true
        Send-TestKey J j
        Send-TestKey J j
        Send-TestKey Enter
        $state.NextTab | Should -Be 6
        Invoke-TestWorker
        $state.Tab | Should -Be 6
        Invoke-TestWorker
        Invoke-TestWorker
        $state.Confirm | Should -Be attach
        $state.Target | Should -Be '012345abcdef'
    }
    It 'forgets a deferred dashboard action when the user cancels' {
        foreach ($i in 1..2) { Invoke-TestWorker }
        $state.Busy = $true
        Send-TestKey Enter
        Send-TestKey Escape
        Invoke-TestWorker
        $state.Tab | Should -Be 0
        $state.PendingSessionKey | Should -BeNullOrEmpty
    }
    It 'opens setup for a filtered missing agent and follows it through discovery by name' {
        $ctx.FixtureAgents = @(@{agent='claude';installed=$false},@{agent='goose';installed=$false})
        foreach ($i in 1..4) { Invoke-TestWorker }
        $state.Version = '1.2.3'
        $dashboardFrame = Format-SwTuiFrame $state $ctx 80 24
        $dashboardFrame | Should -Match 'No coding agent found\. Press Enter'
        $dashboardFrame | Should -Match 'Enter Setup +w Agents +t Teams +f Refresh +\? Help +q Quit'
        $state.Filter = 'goose'
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'Enter Setup'
        Send-TestKey Enter
        $state.Tab | Should -Be 0
        $state.Request | Should -Be ''
        $state.Setup.Index | Should -Be 1
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'SHELLWAVE_AGENT_GOOSE'
        $ctx.FixtureAgents = @(@{agent='goose';installed=$true},@{agent='claude';installed=$false})
        Send-TestKey F f
        foreach ($i in 1..4) { Invoke-TestWorker }
        $state.Setup.Index | Should -Be 0
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'shellwave session start goose'
        $state.Confirm | Should -BeNullOrEmpty
        Send-TestKey Enter
        $state.AgentName | Should -Be goose
        $state.Tab | Should -Be 6
        $state.PendingSessionKey.KeyChar | Should -Be 'n'
        # Yes counts only after the question is on screen.
        $state.Busy = $true
        Send-TestKey Y y
        foreach ($i in 1..2) { Invoke-TestWorker }
        $state.Confirm | Should -Be start
        $state.Target | Should -Be goose
        $state.Request | Should -Be ''
    }
    It 'opens the dashboard on an agent that can start' {
        $ctx.FixtureAgents = @(@{agent='claude';installed=$false},@{agent='codex';installed=$true})
        foreach ($i in 1..4) { Invoke-TestWorker }
        $state.Index | Should -Be 1
        $state.Sessions = @()
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'Enter +Start Codex here'
        # A refresh keeps the row the user chose.
        Send-TestKey K k
        Send-TestKey F f
        foreach ($i in 1..4) { Invoke-TestWorker }
        $state.Index | Should -Be 0
    }
    It 'dismisses setup and discards stale actions after a failed discovery' {
        foreach ($i in 1..4) { Invoke-TestWorker }
        Send-TestKey W w
        Send-TestKey Enter
        Send-TestKey F f
        $ctx.FailCommand = 'auth'
        Invoke-TestWorker
        $state.Setup | Should -BeNullOrEmpty
        $state.Agents | Should -BeNullOrEmpty
        $state.SessionError | Should -Match 'Fixture read failed'
    }
    It 'keeps loading the dashboard and clears stale rows when <command> fails' -ForEach @(
        @{ command='auth'; next='session' }, @{ command='session'; next='status' }
    ) {
        foreach ($i in 1..4) { Invoke-TestWorker }
        $ctx.FailCommand = $command
        Send-TestKey F f
        while ($state.Request -ne $command) { Invoke-FixtureStep }
        Invoke-FixtureStep
        $state.Request | Should -Be $next
        $state.Sessions.Count | Should -Be 0
        $state.SessionsReady | Should -BeFalse
        if ($command -eq 'auth') { $state.Agents.Count | Should -Be 0 }
        while ($state.Request) { Invoke-FixtureStep }
        $state.Components.Count | Should -Be 1
        if ($command -eq 'session') {
            $frame = Format-SwTuiFrame $state $ctx 80 24
            $frame | Should -Match 'Session list unavailable'
            $frame | Should -Match 'Fixture read failed'
        }
    }
    It 'groups active sessions first and never claims an unchecked account state' {
        $ctx.FixtureSessions = @(
            @{id='aaaaaaaaaaaa';agent='claude';backend='herdr';cwd='C:\old';state='stopped';canResume=$true}
            @{id='bbbbbbbbbbbb';agent='codex';backend='foreground';cwd='C:\gone';state='unknown'}
            @{id='cccccccccccc';agent='codex';backend='herdr';cwd='C:\api';state='live';activity='blocked'}
        )
        Send-TestKey Text '7'
        Invoke-TestWorker
        Invoke-TestWorker
        ($state.Sessions | ForEach-Object { $_.id[0] }) -join '' | Should -Be 'cba'
        $frame = Format-SwTuiFrame $state $ctx 100 30
        $frame | Should -Match 'Account +Not checked'
        $frame | Should -Match '(?s)Active +\|.*api +Blocked +Herdr.*Unverified +\|.*gone +Unverified +Foreground.*Recent +\|.*old +Can resume'
        # An unverified session is never counted as active or offered for
        # attach or stop.
        $state.Tab = 0
        Format-SwTuiFrame $state $ctx 100 30 | Should -Match 'Sessions -+ ! 1 blocked, 1 active, 1 unverified'
        $state.Tab = 6
        $state.Index = 1
        $frame = Format-SwTuiFrame $state $ctx 100 30
        $frame | Should -Not -Match 'Enter Attach|x Stop'
    }
    It 'uses session names in the list and searches notes on Home' {
        $state.Sessions = @(@{agent='codex';id='0123456789ab';cwd='C:\dev';state='live';backend='herdr';name='Billing';note='Invoices'})
        $state.SessionsReady = $true
        $state.Filter = 'invoices'
        @(Get-SwTuiItem $state).Count | Should -Be 1
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'Billing'
    }
    It 'keeps the selected session, its path and the columns intact in a long list' {
        $wide = [string][char]0x6771 + [char]0x4eac
        Send-TestKey Text '7'
        $state.Request = ''
        $state.Agents = @(@{agent='claude';installed=$true})
        $state.Backend = 'foreground'
        $state.SessionsReady = $true
        $state.Sessions = @(foreach ($i in 1..60) {
            @{id=('{0:x12}' -f $i);agent='claude';backend='herdr';state='live';activity='idle'
                cwd="C:\$('deep\' * 30)$wide-project-$i"}
        })
        $state.Index = 44
        foreach ($size in @(80,24),@(100,30),@(120,35),@(160,45),@(320,60)) {
            $lines = (Format-SwTuiFrame $state $ctx $size[0] $size[1]) -split '\r?\n'
            $lines.Count | Should -Be $size[1]
            foreach ($line in $lines) { Get-SwTextWidth $line | Should -BeLessThan $size[0] }
            $selected = @($lines | Where-Object { $_ -match "^ +\|> .*$wide-project-45 " })
            $selected.Count | Should -Be 1
            @($lines | Where-Object { $_ -match "^ +'- \.\..*$wide-project-45 -+ id 00000000002d -'$" }).Count | Should -Be 1
            foreach ($tab in 0..7) {
                $state.Tab = $tab
                foreach ($line in ((Format-SwTuiFrame $state $ctx $size[0] $size[1]) -split '\r?\n')) {
                    Get-SwTextWidth $line | Should -BeLessThan $size[0]
                }
            }
            $state.Tab = 6
        }
    }
    It 'drops whole footer hints and always keeps help and quit' {
        $hints = @('Enter','Attach','x','Stop','f','Refresh everything','Tab','Pages')
        $line = Format-SwTuiFooter -Hints $hints -Version 0.4.0 -Capabilities $ctx.Capabilities -Width 60
        $line | Should -Be 'Enter Attach  x Stop  ? Help  q Quit         ShellWave 0.4.0'
        $line.Length | Should -Be 60
    }
    It 'names the most urgent dashboard problem' {
        $state.Components = @(@{name='connect';installed=$true;healthy=$false;detail='Service stopped'})
        Get-SwTuiNotice $state | Should -Be 'Connect needs attention. Service stopped. Press 4 to run Doctor.'
        # The Sessions card names a blocked session itself, so the notice stays on the component.
        $state.Sessions = @(@{agent='codex';cwd='C:\api';state='live';activity='blocked'})
        Get-SwTuiNotice $state | Should -Match '^Connect'
        $state.SessionsReady = $true
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'Sessions -+ ! 1 blocked'
        $state.SessionError = 'Registry unreadable.'
        Get-SwTuiNotice $state | Should -Be 'Registry unreadable.'
    }
    It 'shows every shortcut in help at the minimum size' {
        $state.Help = $true
        $frame = Format-SwTuiFrame $state $ctx 80 24
        foreach ($text in 'Open a page','Dashboard w +Guided setup','Dashboard t +Watch teams','WinGet terms','Start a session','Edit the setting','Find a command','Send the question','Copy the answer','Esc +Stop','Any key Close') {
            $frame | Should -Match $text
        }
    }

    It 'types every shortcut as text on the Ask page and edits at the cursor' {
        Send-TestKey Text '8'
        $state.Request | Should -Be auth
        Invoke-TestWorker
        # The page needs the agents only, and opening it never asks one.
        $state.Request | Should -Be ''
        $state.Ask.Running | Should -BeFalse
        foreach ($c in 'q?/:8jnf 1'.ToCharArray()) { Send-TestKey Text $c }
        $state.Ask.Text | Should -BeExactly 'q?/:8jnf 1'
        $state.Tab | Should -Be 7
        $state.Quit | Should -BeFalse
        $state.Help | Should -BeFalse
        $state.Palette | Should -BeNullOrEmpty
        Send-TestKey Home
        Send-TestKey LeftArrow
        Send-TestKey Delete
        Send-TestKey RightArrow
        Send-TestKey Text 'X'
        Send-TestKey Backspace
        Send-TestKey Backspace
        $state.Ask.Text | Should -BeExactly '/:8jnf 1'
        Send-TestKey End
        Send-TestKey Delete
        Send-TestKey Backspace
        Send-TestKey Text ([char]7)
        $state.Ask.Text | Should -BeExactly '/:8jnf '
        # One emoji is two characters. Neither half may be left behind.
        foreach ($c in [char]::ConvertFromUtf32(0x1F41A).ToCharArray()) { Send-TestKey Text $c }
        Send-TestKey LeftArrow
        $state.Ask.Cursor | Should -Be 7
        Send-TestKey RightArrow
        Send-TestKey Backspace
        $state.Ask.Text | Should -BeExactly '/:8jnf '
    }
    It 'keeps typing available while agents load and leaves the page only on Tab' {
        Send-TestKey Text '8'
        $state.Busy = $true
        foreach ($c in 'hi 7'.ToCharArray()) { Send-TestKey Text $c }
        Send-TestKey Enter
        $state.Ask.Running | Should -BeFalse
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'Enter Send'
        Send-TestKey Tab
        $state.NextTab | Should -Be 0
        Send-TestKey Escape
        $state.NextTab | Should -BeNullOrEmpty
        $state.Ask.Typing | Should -BeTrue
        Invoke-TestWorker
        $state.Ask.Text | Should -BeExactly 'hi 7'
        Send-TestKey LeftArrow
        $state.Tab | Should -Be 7
        Send-TestKey Tab
        $state.Tab | Should -Be 0
        # An empty question leaves the arrows free, as on every other page.
        Send-TestKey LeftArrow
        $state.Tab | Should -Be 7
        $state.Ask.Text = ''
        $state.Ask.Cursor = 0
        Send-TestKey LeftArrow
        $state.Tab | Should -Be 6
    }
    It 'offers only installed agents that can answer and remembers the choice' {
        $env:SHELLWAVE_DEFAULT_AGENT = ''
        $state.Tab = 7
        $state.Request = ''
        $state.Agents = @(@{agent='claude';installed=$false},@{agent='codex';installed=$true},@{agent='grok';installed=$false},
            @{agent='opencode';installed=$true},@{agent='hermes';installed=$true},@{agent='goose';installed=$true})
        Get-SwAskAgent $state | Should -Be codex
        Send-TestKey DownArrow
        Get-SwAskAgent $state | Should -Be opencode
        Send-TestKey DownArrow
        Get-SwAskAgent $state | Should -Be opencode
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match '> \* OpenCode +Installed'
        $frame | Should -Match '  o Claude Code +Not installed'
        $frame | Should -Not -Match 'Hermes|Goose'
        Send-TestKey UpArrow
        Send-TestKey UpArrow
        Get-SwAskAgent $state | Should -Be codex
    }
    It 'prefers the default agent when it is installed' {
        $state.Agents = @(@{agent='claude';installed=$true},@{agent='codex';installed=$true})
        $env:SHELLWAVE_DEFAULT_AGENT = 'CODEX'
        Get-SwAskAgent $state | Should -BeExactly codex
        $env:SHELLWAVE_DEFAULT_AGENT = 'grok'
        Get-SwAskAgent $state | Should -Be claude
    }
    It 'sends only a typed question, with read-only access' {
        $state.Tab = 7
        $state.Request = ''
        # Without an installed agent, Enter looks again and sends nothing, as the page says.
        foreach ($agents in @(),@(@{agent='codex';installed=$false})) {
            $state.Agents = $agents
            foreach ($text in '','why?') {
                $state.Ask.Text = $text
                $state.Ask.Cursor = $text.Length
                Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'press Enter to (try|check) again'
                Send-TestKey Enter
                $state.Request | Should -Be auth
                $state.Ask.Running | Should -BeFalse
                $state.Request = ''
            }
        }
        $state.Agents = @(@{agent='codex';installed=$true})
        $state.Ask.Text = ''
        $state.Ask.Cursor = 0
        Send-TestKey Enter
        $state.Request | Should -Be ''
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'Type a question first\.'
        foreach ($c in 'why?'.ToCharArray()) { Send-TestKey Text $c }
        Format-SwTuiFrame $state $ctx 80 24 | Should -Not -Match 'Type a question first'
        $state.Project = 'C:\work\shop'
        $ctx.Options.Edit = $true
        $ctx.Options.File = 'secret.txt'
        Send-TestKey Enter
        $state.Request | Should -Be ask
        $copy = Copy-SwTuiContext -Context $ctx -State $state
        $copy.Command | Should -Be ask
        $copy.Operands | Should -Be 'why?'
        $copy.Input | Should -BeExactly ''
        $copy.ContainsKey('Input') | Should -BeTrue
        $copy.StartDirectory | Should -Be 'C:\work\shop'
        $copy.Options.Agent | Should -Be codex
        $copy.Options.Cwd | Should -Be 'C:\work\shop'
        $copy.Options.Edit | Should -BeFalse
        $copy.Options.File | Should -Be ''
        # Nothing else is accepted while the agent works.
        Send-TestKey Text 'x'
        Send-TestKey Text '2'
        Send-TestKey Tab
        Send-TestKey P ([char]16)
        $state.Tab | Should -Be 7
        $state.Ask.Text | Should -Be 'why?'
        $state.Palette | Should -BeNullOrEmpty
    }
    It 'turns pasted line breaks and tabs into spaces instead of sending' {
        $state.Tab = 7
        $state.Request = ''
        $state.Agents = @(@{agent='codex';installed=$true})
        foreach ($item in @('A','a'),@('Enter',"`r"),@('Tab',"`t"),@('B','b'),@('Enter',"`r")) {
            Update-SwTuiKey -State $state -Key ([pscustomobject]@{Key=$item[0];KeyChar=[char]$item[1];Modifiers=0}) -Pasted $true
        }
        $state.Ask.Text | Should -BeExactly 'a  b '
        $state.Request | Should -Be ''
        $state.Tab | Should -Be 7
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'Review the pasted text, then press Enter to send it\.'
        # A paste can be longer than the question allows, also while agents load.
        $state.Ask.Text = 'a' * 4000
        $state.Ask.Cursor = 4000
        $state.Busy = $true
        Send-TestKey Text 'b'
        $state.Ask.Text.Length | Should -Be 4000
        $notice = 'Cut off at 4,000 characters\. Use shellwave ask --file\.'
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match $notice
        $state.Request = 'auth'
        Invoke-TestWorker
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match $notice
        Send-TestKey Backspace
        Format-SwTuiFrame $state $ctx 80 24 | Should -Not -Match 'Cut off'
    }
    It 'shows a message from the bottom line while a question is typed' {
        $state.Tab = 7
        Show-SwTuiMessage -State $state -Text 'Stopped. The question is still here.' -Tone dim
        $rows = (Format-SwTuiFrame $state $ctx 80 24) -split '\r?\n'
        $rows[21] | Should -Match 'Stopped\. The question is still here\.'
        # Letters are text here, so the footer does not offer them as keys.
        $rows[23] | Should -Match 'Enter Send'
        $rows[23] | Should -Not -Match 'q Quit'
    }
    It 'takes the question from the moment Ask is chosen, even during a read' {
        $state.Busy = $true
        Send-TestKey Text '8'
        $state.NextTab | Should -Be 7
        $rows = (Format-SwTuiFrame $state $ctx 80 24) -split '\r?\n'
        $rows[20] | Should -Match '> _ Type a question about this project'
        foreach ($c in 'quick 7?:'.ToCharArray()) { Send-TestKey Text $c }
        Send-TestKey Enter
        $state.Tab | Should -Be 0
        $state.NextTab | Should -Be 7
        $state.CloseAfterWork | Should -BeFalse
        $state.Help | Should -BeFalse
        $state.Palette | Should -BeNullOrEmpty
        $rows = (Format-SwTuiFrame $state $ctx 80 24) -split '\r?\n'
        $rows[20] | Should -Match '> quick 7\?:_'
        $rows[23] | Should -Match 'Next Ask +Esc Stay here'
        $rows[23] | Should -Not -Match 'Quit'
        $state.Request = 'auth'
        Invoke-TestWorker
        $state.Tab | Should -Be 7
        $state.Ask.Running | Should -BeFalse
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match '> quick 7\?:_'
        $frame | Should -Match 'Not sent yet'
        # Escape takes the page back, and letters are shortcuts again.
        Send-TestKey Tab
        $state.Busy = $true
        Send-TestKey Text '8'
        Send-TestKey Escape
        $state.NextTab | Should -BeNullOrEmpty
        Send-TestKey Q q
        $state.CloseAfterWork | Should -BeTrue
        $state.Ask.Text | Should -Be 'quick 7?:'
    }
    It 'returns to the same question after <name> from the palette' -ForEach @(
        @{ name='help'; filter='keyboard' }
        @{ name='refresh'; filter='refresh' }
    ) {
        $state.Tab = 7
        $state.Request = ''
        foreach ($c in 'my question'.ToCharArray()) { Send-TestKey Text $c }
        Send-TestKey P ([char]16)
        foreach ($c in $filter.ToCharArray()) { Send-TestKey Text $c }
        Send-TestKey Enter
        if ($name -eq 'help') {
            Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'Everywhere'
            Send-TestKey Spacebar ' '
        } else { $state.Request | Should -Be auth }
        foreach ($c in ' now'.ToCharArray()) { Send-TestKey Text $c }
        $state.Quit | Should -BeFalse
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match '> my question now_'
    }
    It 'names dashboard keys instead of options when <name>' -ForEach @(
        @{ name='time runs out'; message='Codex did not answer in time. Raise the limit with --timeout.'; text='Codex did not answer in time. Ask a shorter question, or use shellwave ask in a terminal.' }
        @{ name='the folder is gone'; message='Select an existing local project directory with --cwd.'; text='This project folder cannot be used. Choose another on the Sessions page with d.' }
        @{ name='signed out'; message='Codex is not signed in. Run shellwave auth login codex.'; text='Codex is not signed in. On the Sessions page, choose it with a and sign in with l.' }
    ) {
        $state.Tab = 7
        $state.Request = ''
        Set-SwTuiAnswer -State $state -Result ([pscustomobject]@{exitCode=1;message=$message;data=$null})
        $frame = (Format-SwTuiFrame $state $ctx 80 24) -replace '[\s|]+',' '
        $frame.Contains($text) | Should -BeTrue
        $frame | Should -Not -Match '--timeout|--cwd|auth login'
    }
    It 'keeps the cursor visible in a long question of <name>' -ForEach @(
        @{ name='plain text'; text='abcdefghij' * 30 }
        @{ name='wide text'; text=([string][char]0x6771 + [char]0x4eac) * 80 }
    ) {
        $state.Tab = 7
        $state.Ask.Text = $text
        foreach ($cursor in 0,1,40,90,($text.Length - 1),$text.Length) {
            $state.Ask.Cursor = $cursor
            $lines = (Format-SwTuiFrame $state $ctx 80 24) -split '\r?\n'
            $caret = if ($cursor -eq $text.Length) { '_' } else { '\|' }
            $lines[4].Substring(5).TrimEnd('|') | Should -Match $caret
            Get-SwTextWidth $lines[4] | Should -Be 78
        }
    }
    It 'wraps an answer with light formatting and scrolls inside its limits' {
        $lines = Get-SwAnswerLine -Width 40 -Text ("## Plan`n**Bold** and 2**3**4 with a long tail that wraps`n`n* one bullet that needs a second row here`n  2. nested`n" +
            '```' + "ps1`n# kept`n`tGet-Item`n" + '```' + "`n" + ('x' * 90) + "$([char]27)[31mred$([char]0x202e)")
        $text = $lines | ForEach-Object { "$($_[2])|$($_[0])$($_[1])" }
        $text[0] | Should -Be 'heading|Plan'
        $text[1] | Should -Be '|Bold and 2**3**4 with a long tail that'
        $text[2] | Should -Be '|wraps'
        $text[4] | Should -Be '|- one bullet that needs a second row'
        $text[5] | Should -Be '|  here'
        $text[6] | Should -Be '|  2. nested'
        # Code starts in the first column and keeps its fences, so it copies as written.
        $text[7] | Should -Be 'line|```ps1'
        $text[8] | Should -Be 'accent|# kept'
        $text[9] | Should -Be 'accent|    Get-Item'
        $text[10] | Should -Be 'line|```'
        $text[11] | Should -Be ('|' + 'x' * 40)
        ($text -join '') | Should -Not -Match "$([char]27)|$([char]0x202e)"
        # Error markers and shorter fences are part of quoted code. One-line code is text.
        $fence = '```'
        $quoted = "$fence`na = b / c`n    ~~^~~`n    ~~~~~~~`n~~~`n    $fence`n# comment`n$fence`n**After**`n${fence}npm install$fence`n" +
            "1. Step`n   ${fence}sh`n   # nested`n   $fence`n````$fence`n$fence`n# four`n````$fence`n~~~ python`n# tilde`n$fence`n~~~`n    ~~~~~`nend"
        $text = @(Get-SwAnswerLine -Width 40 -Text $quoted | ForEach-Object { "$($_[2])|$($_[0])$($_[1])" })
        $text -join "`n" | Should -BeExactly (@("line|$fence",'accent|a = b / c','accent|    ~~^~~','accent|    ~~~~~~~','accent|~~~',"accent|    $fence",'accent|# comment',"line|$fence",
            '|After',"|${fence}npm install$fence",'|1. Step',"line|   ${fence}sh",'accent|   # nested',"line|   $fence",'line|`````',"accent|$fence",'accent|# four','line|`````',
            'line|~~~ python','accent|# tilde',"accent|$fence",'line|~~~','|    ~~~~~','|end') -join "`n")
        $answer = [pscustomobject]@{exitCode=0;message='Codex answered in 1 s. Continue with shellwave session start codex --conversation id-1'
            data=[pscustomobject]@{status='answered';agent='codex';text=((1..40 | ForEach-Object { "row $_ end" }) -join "`n");conversation='id-1';directory='C:\work\shop'}}
        $state.Tab = 7
        $state.Request = ''
        Set-SwTuiAnswer -State $state -Result $answer
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match '\+ Answered -'
        $frame | Should -Not -Match 'Continue with shellwave'
        $frame | Should -Match 'Codex -+ Lines 1-12 of 40'
        Send-TestKey UpArrow
        $state.Ask.Offset | Should -Be 0
        Send-TestKey DownArrow
        Send-TestKey PageDown
        $state.Ask.Offset | Should -Be 12
        Send-TestKey PageDown
        Send-TestKey PageDown
        Send-TestKey PageDown
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match 'Lines 29-40 of 40'
        $frame | Should -Match 'row 40 end'
        Send-TestKey PageUp
        $state.Ask.Offset | Should -Be 17
        Send-TestKey Home
        $state.Ask.Offset | Should -Be 0
        # Escape may arrive just after the answer. It must not close the dashboard.
        Send-TestKey Escape
        $state.Quit | Should -BeFalse
        # A repeated Enter must not send the same question again.
        $state.Ask.Text = $state.Ask.Question = 'why?'
        Send-TestKey Enter
        Send-TestKey Enter
        $state.Request | Should -Be ''
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'row 1 end'
        Send-TestKey N n
        Send-TestKey Escape
        Send-TestKey E e
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match '> why\?_'
        Send-TestKey Escape
        Send-TestKey N n
        $state.Ask.Typing | Should -BeTrue
        $state.Ask.Text | Should -Be ''
        Send-TestKey Escape
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'row 1 end'
        Send-TestKey Q q
        $state.Quit | Should -BeTrue
    }
    It 'wraps one very long line of wide text quickly and completely' {
        $wide = [string][char]0x6771
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $lines = Get-SwAnswerLine -Width 76 -Text ($wide * 20000)
        # This took more than four seconds when every row measured the whole line.
        $clock.ElapsedMilliseconds | Should -BeLessThan 3000
        ($lines | ForEach-Object { $_[1] }) -join '' | Should -BeExactly ($wide * 20000)
        @($lines | Where-Object { $_[1].Length -ne 38 }).Count | Should -Be 1
        # Combining marks take no cell, so a short piece may not fill the row.
        $marks = ('e' + [string][char]0x0301 * 9) * 100
        $lines = Get-SwAnswerLine -Width 20 -Text $marks
        ($lines | ForEach-Object { $_[1] }) -join '' | Should -BeExactly $marks
    }
    It 'counts common emoji as two cells' {
        foreach ($code in 0x231a,0x23f3,0x26a1,0x2705,0x274c,0x2753,0x2b50) { Get-SwTextWidth ([string][char]$code) | Should -Be 2 }
        # Our own symbols stay one cell wide.
        $ctx.Capabilities.glyphs = 'unicode'
        foreach ($name in 'ok','warn','error','info','pointer','active','inactive','more') {
            Get-SwTextWidth (Get-SwGlyph $name $ctx.Capabilities) | Should -Be 1
        }
        $check = [string][char]0x2705
        Limit-SwText -Text "a$check$check" -Limit 4 | Should -BeExactly "a$check"
        $shell = [char]::ConvertFromUtf32(0x1F41A)
        Limit-SwText -Text "$shell$shell" -Limit 3 | Should -BeExactly $shell
    }
    It 'continues an answer in Sessions only after the usual confirmation' {
        $state.Tab = 7
        $state.Request = ''
        Set-SwTuiAnswer -State $state -Result ([pscustomobject]@{exitCode=0;message='done'
            data=[pscustomobject]@{status='answered';agent='codex';text='yes';conversation='id-1';directory='C:\work\shop'}})
        Send-TestKey C c
        $state.Tab | Should -Be 6
        $state.Request | Should -Be auth
        $state.Confirm | Should -Be ''
        Invoke-TestWorker
        Invoke-TestWorker
        $state.Confirm | Should -Be start
        $state.Target | Should -Be codex
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'Continue with Codex in shop with Herdr\?'
        Send-TestKey Y y
        $copy = Copy-SwTuiContext -Context $ctx -State $state
        $copy.Operands -join ' ' | Should -Be 'start codex'
        $copy.Options.Conversation | Should -Be 'id-1'
        $copy.Options.Cwd | Should -Be 'C:\work\shop'
        Invoke-TestWorker
        Invoke-TestWorker
        # A later start is a new conversation.
        Send-TestKey N n
        Send-TestKey Y y
        (Copy-SwTuiContext -Context $ctx -State $state).Options.Conversation | Should -Be ''
    }
    It 'opens the palette, filters it and opens a page' {
        $state.Request = ''
        Send-TestKey Oem1 ':'
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match 'Dashboard +Page 1'
        $frame | Should -Match 'Enter Open +Up/Down Select +Esc Close'
        foreach ($c in 'doc'.ToCharArray()) { Send-TestKey Text $c }
        @(Select-SwPaletteItem $state.Palette)[0].label | Should -Be Doctor
        Send-TestKey Enter
        $state.Palette | Should -BeNullOrEmpty
        $state.Tab | Should -Be 3
        $state.Request | Should -Be doctor
        # A busy page only remembers the destination.
        $state.Busy = $true
        Send-TestKey P ([char]16)
        @($state.Palette.Items | Where-Object { $_.note -eq 'Shortcut f' }).Count | Should -Be 0
        foreach ($c in 'sess'.ToCharArray()) { Send-TestKey Text $c }
        Send-TestKey Enter
        $state.Tab | Should -Be 3
        $state.NextTab | Should -Be 6
        $state.Tab = 1
        Send-TestKey P ([char]16)
        $state.Palette | Should -BeNullOrEmpty
    }
    It 'matches letters in order, reports no match and cancels without a change' {
        $state.Request = ''
        Send-TestKey P ([char]16)
        foreach ($c in 'cmsg'.ToCharArray()) { Send-TestKey Text $c }
        @(Select-SwPaletteItem $state.Palette).label | Should -Be 'shellwave commit-message'
        foreach ($c in 'zz['.ToCharArray()) { Send-TestKey Text $c }
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'No matches'
        Send-TestKey Enter
        Send-TestKey DownArrow
        $state.Palette | Should -Not -BeNullOrEmpty
        foreach ($i in 1..9) { Send-TestKey Backspace }
        $state.Palette.Filter | Should -Be ''
        Send-TestKey UpArrow
        foreach ($i in 1..60) { Send-TestKey DownArrow }
        $state.Palette.Index | Should -Be (@($state.Palette.Items).Count - 1)
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match '> shellwave shell-init'
        Send-TestKey Escape
        $state.Palette | Should -BeNullOrEmpty
        $state.Tab | Should -Be 0
        $state.Request | Should -Be ''
    }
    It 'shows a terminal command to copy and opens Ask for ask' {
        $state.Request = ''
        Send-TestKey Oem1 ':'
        foreach ($c in 'worktree'.ToCharArray()) { Send-TestKey Text $c }
        Send-TestKey Enter
        $state.Request | Should -Be ''
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match 'shellwave worktree list \| add NAME'
        $frame | Should -Match 'Nothing was started'
        Send-TestKey Escape
        $state.Palette.Filter | Should -Be worktree
        foreach ($i in 1..8) { Send-TestKey Backspace }
        foreach ($c in 'shellwave ask'.ToCharArray()) { Send-TestKey Text $c }
        Send-TestKey Enter
        $state.Tab | Should -Be 7
        $state.Ask.Typing | Should -BeTrue
        $state.Request | Should -Be auth
    }
    It 'never runs a change directly from the palette' {
        foreach ($tab in 1,2) {
            $state.Tab = $tab
            $state.Selected = @($true,$true)
            @(Get-SwPaletteItem $state | Where-Object { $_.kind -eq 'key' -and $_.key -eq 'Enter' }).Count | Should -Be 0
        }
        Send-TestKey Text '7'
        Invoke-TestWorker
        Invoke-TestWorker
        Send-TestKey Oem1 ':'
        foreach ($c in 'stop this'.ToCharArray()) { Send-TestKey Text $c }
        Send-TestKey Enter
        $state.Confirm | Should -Be stop
        $state.Request | Should -Be ''
    }
    It 'keeps the palette open when a read finishes behind it' {
        Send-TestKey Text '7'
        $state.Busy = $true
        Send-TestKey N n
        Send-TestKey Oem1 ':'
        Invoke-TestWorker
        Invoke-TestWorker
        $state.Palette | Should -Not -BeNullOrEmpty
        $state.Confirm | Should -Be ''
    }
    It 'draws <scene> as recorded in <tier> at <width>x<height>' -ForEach @(
        foreach ($scene in 'ask','answer','palette') {
            foreach ($tier in 'unicode','ascii') {
                @{ scene=$scene; tier=$tier; width=80; height=24 }
                @{ scene=$scene; tier=$tier; width=120; height=30 }
            }
        }
    ) {
        $ctx.Capabilities.glyphs = $tier
        $ctx.Capabilities.width = $width
        $ctx.Capabilities.height = $height
        Set-TestScene -Name $scene
        $rows = @((Format-SwTuiFrame $state $ctx $width $height) -split '\r?\n' | ForEach-Object { $_.TrimEnd() })
        $golden = [IO.File]::ReadAllLines("$PSScriptRoot/golden/tui-$scene-$tier-${width}x$height.txt")
        $rows -join "`n" | Should -BeExactly ($golden -join "`n")
    }
}

Describe 'Ask page worker' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive\ask"
        $null = [IO.Directory]::CreateDirectory($work)
        Enter-SwFixture
        function Wait-TestAsk {
            param($Job)
            $clock = [Diagnostics.Stopwatch]::StartNew()
            while ($state.Busy -and $clock.ElapsedMilliseconds -lt 30000) {
                Receive-SwTuiWork -Job $Job -State $state
                Start-Sleep -Milliseconds 20
            }
            $state.Busy | Should -BeFalse
        }
        function Wait-TestFile {
            param($Path)
            $clock = [Diagnostics.Stopwatch]::StartNew()
            while (![IO.File]::Exists($Path) -and $clock.ElapsedMilliseconds -lt 30000) { Start-Sleep -Milliseconds 20 }
            [IO.File]::Exists($Path) | Should -BeTrue
        }
        function Get-TestLeftover {
            @(Get-Process | Where-Object { $_.Path -like "$work\agents\*" })
            @([IO.Directory]::GetDirectories("$work\temp",'shellwave-*'))
        }
    }
    AfterAll { Exit-SwFixture }
    BeforeEach {
        $env:SWFAKE_MODE = 'ok'
        $env:SWFAKE_TEXT = ''
        Get-ChildItem $env:SWFAKE_LOG | Remove-Item
        $ctx = @{
            Root=$root;Config=@{provider='direct'};Provider='direct'
            Options=@{Manifest='';Yes=$false;WhatIf=$false;Quiet=$false;Json=$false;LogLevel='info';Scope='User'}
            Capabilities=[pscustomobject]@{interactive=$true;canReadKey=$true;isRedirected=$false;isRemoting=$false
                vt=$true;colorDepth='none';glyphs='ascii';width=80;height=24}
        }
        $script:state = New-SwTuiState -Context $ctx
        $state.Project = $work
        Send-TestKey Text '8'
        # Opening the page looks for installed agents and starts none of them.
        $job = Start-SwTuiWork -Context $ctx -State $state
        $state.Request = ''
        $state.Busy = $true
        Wait-TestAsk -Job $job
        @([IO.Directory]::GetFiles($env:SWFAKE_LOG)).Count | Should -Be 0
        foreach ($c in 'PRIVATE_QUESTION?'.ToCharArray()) { Send-TestKey Text $c }
    }
    It 'shows the answer of <agent> with its time and conversation' -ForEach @(
        @{agent='claude'},@{agent='codex'},@{agent='grok'},@{agent='opencode'}
    ) {
        $state.Ask.Agent = $agent
        $env:SWFAKE_TEXT = "# Title`nPRIVATE_ANSWER"
        Send-TestKey Enter
        $job = Start-SwTuiWork -Context $ctx -State $state
        $state.Request = ''
        $state.Busy = $true
        Wait-TestAsk -Job $job
        $state.Ask.Problem | Should -Be ''
        $state.Ask.Answer | Should -Be "# Title`nPRIVATE_ANSWER"
        $state.Ask.Conversation | Should -Not -BeNullOrEmpty
        $state.Ask.Folder | Should -Be $work
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match "$(Get-SwAgentLabel $agent) -+ Read only"
        $frame | Should -Match 'Answered in .* s -'
        $frame | Should -Match 'c Continue'
        [IO.File]::ReadAllText("$env:SWFAKE_LOG\$agent.prompt.txt") | Should -Be 'PRIVATE_QUESTION?'
        # The question and answer stay in memory.
        $files = @([IO.Directory]::GetFiles($work,'*','AllDirectories') | Where-Object { $_ -match '\.(json|log|txt)$' -and $_ -notlike "$env:SWFAKE_LOG*" })
        $files.Count | Should -BeGreaterThan 0
        foreach ($file in $files) { [IO.File]::ReadAllText($file) | Should -Not -Match 'PRIVATE_' }
        @(Get-TestLeftover).Count | Should -Be 0
    }
    It 'keeps the question and explains a <mode> failure without native text' -ForEach @(
        @{mode='auth';text='not signed in'},@{mode='limit';text='usage limit'},@{mode='fail';text='did not finish'}
    ) {
        $env:SWFAKE_MODE = $mode
        Send-TestKey Enter
        $job = Start-SwTuiWork -Context $ctx -State $state
        $state.Request = ''
        $state.Busy = $true
        Wait-TestAsk -Job $job
        $state.Ask.Text | Should -Be 'PRIVATE_QUESTION?'
        $state.Ask.Answer | Should -Be ''
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match $text
        $frame | Should -Not -Match 'PRIVATE_NATIVE|example\.com'
        $frame | Should -Match 'Enter Send'
    }
    It 'shows the running agent and ends its whole process tree on <key>' -ForEach @(
        @{key='Escape';char=[char]0;closing=$false},@{key='Q';char='q';closing=$true}
    ) {
        $env:SWFAKE_MODE = 'tree'
        $state.Ask.Agent = 'claude'
        Send-TestKey Enter
        $job = Start-SwTuiWork -Context $ctx -State $state
        $state.Request = ''
        $state.Busy = $true
        Wait-TestFile "$env:SWFAKE_LOG\claude.child.txt"
        Receive-SwTuiWork -Job $job -State $state
        $state.Busy | Should -BeTrue
        $state.Ask.Seconds = 12
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match 'Asking Claude Code, 12 s'
        $frame | Should -Match 'Esc to stop'
        @(Get-TestLeftover).Count | Should -BeGreaterThan 2
        Send-TestKey $key $char
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'Stopping Claude Code'
        Wait-TestAsk -Job $job
        $state.CloseAfterWork | Should -Be $closing
        $state.Ask.Running | Should -BeFalse
        $state.Message | Should -Match '^Stopped'
        $state.Ask.Text | Should -Be 'PRIVATE_QUESTION?'
        @(Get-TestLeftover).Count | Should -Be 0
    }
    It 'leaves nothing behind when stopped <delay> ms after sending' -ForEach @(
        foreach ($delay in 0,200,280,350,420,500,600) { @{ delay=$delay } }
    ) {
        # The stop can arrive while the agent process is being created.
        $env:SWFAKE_MODE = 'slow'
        $state.Ask.Agent = 'opencode'
        Send-TestKey Enter
        $job = Start-SwTuiWork -Context $ctx -State $state
        $state.Request = ''
        $state.Busy = $true
        Start-Sleep -Milliseconds $delay
        Send-TestKey Escape
        Wait-TestAsk -Job $job
        $state.Message | Should -Match '^Stopped'
        @(Get-TestLeftover).Count | Should -Be 0
    }
}
