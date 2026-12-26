Describe 'Compare command' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        Enter-SwFixture
        function Get-Scratch { @(Get-ChildItem ([IO.Path]::GetTempPath()) -Filter 'shellwave-*' -Directory) }
        function Get-Output { param($Result) (Format-SwCompareSummary $Result @{vt=$false;glyphs='ascii'}) -join "`n" }
    }
    BeforeEach { Remove-Item "$env:SWFAKE_LOG\*" }
    AfterEach {
        foreach ($item in Get-ChildItem Env: | Where-Object Name -match '^SWFAKE_(MODE|TEXT)') { [Environment]::SetEnvironmentVariable($item.Name,$null) }
        Install-SwFakeAgent -Folder "$work\agents"
    }
    AfterAll { Exit-SwFixture }

    It 'compares text-only answers without opening the project' {
        $words = 'compare','question','--agents','claude,codex','--text-only'
        $plan = Invoke-SwTestCommand -Words ($words + '--what-if')
        $plan.data.access | Should -Be text
        $plan.message | Should -Match 'text-only'
        $result = Invoke-SwTestCommand -Words $words
        $result.exitCode | Should -Be 0
        $result.data.access | Should -Be text
        foreach ($name in 'claude','codex') {
            [IO.File]::ReadAllText("$env:SWFAKE_LOG\$name.cwd.txt") | Should -Not -Be $work
        }
        [IO.File]::ReadAllText("$env:SWFAKE_LOG\codex.args.txt") | Should -Match 'shell_tool=false'
        Get-Scratch | Should -BeNullOrEmpty
    }

    It 'asks the named agents and keeps their order' {
        Mock Add-SwRunRecord {}
        $result = Invoke-SwTestCommand -Words 'compare','which','one','--agents','grok,claude'
        $result.exitCode | Should -Be 0
        $result.changed | Should -BeFalse
        $result.message | Should -BeExactly '2 of 2 agents answered.'
        $result.data.directory | Should -Be $work
        $result.data.runs.agent -join '+' | Should -Be 'grok+claude'
        $result.data.runs.text -join '+' | Should -Be 'Answer from grok+Answer from claude'
        $result.data.runs[0].PSObject.Properties.Name -join ' ' | Should -Be 'agent status reason text conversation seconds tokens cost refused'
        foreach ($name in 'grok','claude') { [IO.File]::ReadAllText("$env:SWFAKE_LOG\$name.prompt.txt") | Should -BeExactly 'which one' }
        [IO.File]::Exists("$env:SWFAKE_LOG\codex.prompt.txt") | Should -BeFalse
        Should -Invoke Add-SwRunRecord -Times 2 -Exactly -ParameterFilter { $Command -eq 'compare' -and $Outcome.status -eq 'answered' -and $Directory -eq $work }
        Get-Scratch | Should -BeNullOrEmpty
    }

    It 'uses every installed agent without --agents, with read-only access' {
        $result = Invoke-SwTestCommand -Words 'compare','question'
        $result.exitCode | Should -Be 0
        $result.data.runs.agent -join '+' | Should -Be 'claude+codex+grok+opencode'
        foreach ($name in 'claude','codex','grok','opencode') {
            $seen = [IO.File]::ReadAllText("$env:SWFAKE_LOG\$name.args.txt") + (@([IO.File]::ReadAllLines("$env:SWFAKE_LOG\$name.env.txt")) -match '^OPENCODE_' -join '')
            $seen | Should -Match 'Read,Glob,Grep|read-only|read_file|"read"'
            $seen | Should -Not -Match 'acceptEdits|workspace-write|search_replace|"edit"'
        }
    }

    It 'sends a file and piped input to every agent' {
        [IO.File]::WriteAllText("$work\notes.txt",'file body')
        $null = Invoke-SwTestCommand -Words 'compare','why','--file','notes.txt','--agents','claude,codex' -Piped 'piped body'
        $seen = [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.prompt.txt")
        $seen | Should -Match '(?s)^why.*file body.*piped body'
        [IO.File]::ReadAllText("$env:SWFAKE_LOG\codex.prompt.txt") | Should -BeExactly $seen
    }

    It 'starts nothing when a named agent is missing' {
        Install-SwFakeAgent -Folder "$work\agents" -Name claude,grok
        $result = Invoke-SwTestCommand -Words 'compare','question','--agents','claude,codex'
        $result.exitCode | Should -Be 3
        $result.message | Should -Match '^Codex is not installed'
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'needs two installed agents without --agents, even for a preview' {
        Install-SwFakeAgent -Folder "$work\agents" -Name claude
        foreach ($words in @('compare','question'),@('compare','question','--what-if')) {
            $result = Invoke-SwTestCommand -Words $words
            $result.exitCode | Should -Be 3
            $result.message | Should -Match 'at least two'
        }
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'previews the agents without starting them' {
        $result = Invoke-SwTestCommand -Words 'compare','question','--agents','claude,codex,opencode','--what-if'
        $result.exitCode | Should -Be 0
        $result.message | Should -BeExactly 'Would ask Claude Code, Codex and OpenCode with read-only tools. Nothing was sent.'
        $result.data.runs.agent -join '+' | Should -Be 'claude+codex+opencode'
        $result.data.runs.status | Select-Object -Unique | Should -Be planned
        Get-Output $result | Should -BeExactly $result.message
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'keeps the other answers when one agent <mode>' -TestCases @(
        @{mode='auth';status='failed';reason='shellwave auth login codex'}
        @{mode='slow';status='timeout';reason='--timeout'}
    ) {
        param($mode,$status,$reason)
        Mock Add-SwRunRecord {}
        $env:SWFAKE_MODE_CODEX = $mode
        $result = Invoke-SwTestCommand -Words 'compare','question','--agents','codex,claude','--timeout','5'
        $result.exitCode | Should -Be 4
        $result.message | Should -BeExactly '1 of 2 agents answered.'
        $result.data.runs.status -join '+' | Should -Be "$status+answered"
        $text = Get-Output $result
        $text | Should -Match "(?s)^Codex did not answer\n-+\n[^\n]*$reason.*Answer from claude.*\nCodex +$status "
        ConvertTo-Json $result -Depth 6 | Should -Not -Match 'PRIVATE|example\.com'
        Should -Invoke Add-SwRunRecord -Times 2 -Exactly
        Get-Scratch | Should -BeNullOrEmpty
    }

    It 'turns an agent that cannot start into a failed row' {
        # This passes the file check, but Windows cannot run it.
        $bytes = [IO.File]::ReadAllBytes("$work\agents\codex.exe")
        [IO.File]::WriteAllBytes("$work\agents\codex.exe",$bytes[0..1023])
        $result = Invoke-SwTestCommand -Words 'compare','question','--agents','codex,claude'
        $result.exitCode | Should -Be 4
        $result.data.runs[0].status | Should -Be failed
        $result.data.runs[0].reason | Should -BeExactly 'Codex could not start. Run codex directly to see why.'
        $result.data.runs[1].text | Should -BeExactly 'Answer from claude'
        Get-Scratch | Should -BeNullOrEmpty
    }

    It 'shows a message from ShellWave when an agent cannot start' {
        # Only an OpenCode outside its npm folder is asked for its version.
        $env:SWFAKE_VERSION = '9.0.0'
        try { $result = Invoke-SwTestCommand -Words 'compare','question','--agents','claude,opencode' }
        finally { $env:SWFAKE_VERSION = $null }
        $result.exitCode | Should -Be 4
        $result.data.runs[1].reason | Should -Match '^This OpenCode version is not supported'
    }

    It 'fails with every reason on one line when no agent answers' {
        $env:SWFAKE_MODE_CLAUDE = 'auth'
        $env:SWFAKE_MODE_CODEX = 'limit'
        $result = Invoke-SwTestCommand -Words 'compare','question','--agents','claude,codex'
        $result.exitCode | Should -Be 1
        $result.message | Should -Match '^No agent answered\. Claude Code is not signed in\..*Codex reported a usage limit\.'
        $result.message | Should -Not -Match "\n|PRIVATE|example\.com|--agent\b"
        @($result.data.runs).Count | Should -Be 2
    }

    It 'keeps the answers when a run cannot be recorded' {
        Mock Add-SwRunRecord { throw 'disk full' }
        $result = Invoke-SwTestCommand -Words 'compare','question','--agents','claude,codex'
        $result.exitCode | Should -Be 0
        $result.data.runs.text -join '+' | Should -Be 'Answer from claude+Answer from codex'
    }

    It 'runs the agents at the same time and reports each finish' {
        $env:SWFAKE_MODE = 'slow'
        $env:SWFAKE_MODE_GROK = 'ok'
        $notes = [Collections.Generic.List[string]]::new()
        $context = @{
            Command='compare'; Operands=@('question'); Input=''; StartDirectory=$work
            Options=@{Agents=@('claude','codex','grok');Timeout=5}
            Progress={ param($Message,$Percent) $null = $Percent; $notes.Add($Message) }.GetNewClosure()
        }
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $result = Invoke-SwCompare -Context $context
        # One after another would need ten seconds for the two slow agents.
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 9.5
        $result.data.runs.status -join '+' | Should -Be 'timeout+timeout+answered'
        $notes.Count | Should -Be 4
        $notes[0] | Should -BeExactly 'Asking Claude Code, Codex and Grok Build'
        $notes[1] | Should -Match '^Grok Build answered in'
        $context.Options.Json = $true
        $context.Options.Agents = 'grok','opencode'
        $env:SWFAKE_MODE = 'ok'
        $null = Invoke-SwCompare -Context $context
        $notes.Count | Should -Be 4
    }

    It 'stops every agent when the command is interrupted' {
        $env:SWFAKE_MODE = 'slow'
        function Get-Running { @(Get-Process claude,codex -ErrorAction Ignore | Where-Object { $_.Path -like "$work\*" }) }
        $script:seen = 0
        Mock Receive-SwAgentRun { $script:seen = (Get-Running).Count; throw 'interrupted' }
        (Invoke-SwTestCommand -Words 'compare','question','--agents','claude,codex').exitCode | Should -Be 1
        $script:seen | Should -Be 2
        Start-Sleep -Milliseconds 300
        Get-Running | Should -BeNullOrEmpty
        Get-Scratch | Should -BeNullOrEmpty
    }

    It 'prints a heading, the answer and a table with the costs that were reported' {
        $env:SWFAKE_TEXT = "First line`n    indented"
        $text = Get-Output (Invoke-SwTestCommand -Words 'compare','question','--agents','claude,codex')
        $text | Should -Match '(?m)^Claude Code answered in [\d.]+ s, 125 tokens in, 30 out\n-+\nFirst line\n    indented\n\nCodex answered'
        $text | Should -Match '(?m)^Agent +Status +Seconds +Tokens +Cost reported by agent$'
        $text | Should -Match '(?m)^Claude Code +answered +[\d.]+ +125 in, 30 out +\$0\.0125$'
        $text | Should -Match '(?m)^Codex +answered +[\d.]+ +70 in, 21 out +not reported$'
        $text = Get-Output (Invoke-SwTestCommand -Words 'compare','question','--agents','codex,grok')
        $text | Should -Match '(?m)^Agent +Status +Seconds +Tokens$'
        $text | Should -Not -Match 'Cost|not reported'
    }

    It 'keeps the question and the answers out of the log' {
        $env:SWFAKE_TEXT = 'PRIVATE_ANSWER'
        $null = Invoke-SwTestCommand -Words 'compare','PRIVATE_QUESTION','--agents','claude,codex'
        $log = Get-ChildItem "$env:LOCALAPPDATA\ShellWave\cli\logs" -File | Get-Content -Raw
        $log | Should -Match '"command":"compare"'
        $log | Should -Not -Match 'PRIVATE'
    }

    It 'refuses <words>' -TestCases @(
        @{words=@('compare')},@{words=@('compare','x','--agents','claude')},@{words=@('compare','x','--agents','claude,claude')}
        @{words=@('compare','x','--agents','claude,goose')},@{words=@('compare','x','--agent','claude')},@{words=@('compare','x','--edit')}
        @{words=@('compare','x','--quiet')},@{words=@('compare','x','--file','none.txt')},@{words=@('compare','x','--cwd','none')}
    ) {
        param($words)
        $result = Invoke-SwTestCommand -Words $words
        $result.exitCode | Should -Be 2 -Because $result.message
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'names the right command when the question is missing' {
        (Invoke-SwTestCommand -Words 'compare').message | Should -Match 'shellwave compare "'
    }
}
