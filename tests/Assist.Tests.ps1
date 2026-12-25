Describe 'Agent runner' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        Enter-SwFixture
        function Invoke-TestRun {
            param([string]$Agent,[string]$Prompt='question',[string]$Access='read',[int]$Timeout=20)
            Invoke-SwAgentRun -Command ask -Agent (Select-SwRunAgent -Agent $Agent) -Prompt $Prompt -Directory $work -Access $Access -TimeoutSeconds $Timeout
        }
        function Get-Seen { param([string]$Name) [IO.File]::ReadAllText("$env:SWFAKE_LOG\$Name.txt") }
    }
    AfterAll { Exit-SwFixture }
    AfterEach { $env:SWFAKE_MODE = $env:SWFAKE_TEXT = $null }

    It 'returns the final answer and reported numbers from <agent>' -TestCases @(
        @{agent='claude';conversation='claude-session-1';in=125;out=30;cost=0.0125}
        @{agent='codex';conversation='codex-session-1';in=70;out=21;cost=$null}
        @{agent='grok';conversation='grok-session-1';in=40;out=12;cost=$null}
        @{agent='opencode';conversation='ses_1';in=31;out=5;cost=0.03}
    ) {
        param($agent,$conversation,$in,$out,$cost)
        $env:SWFAKE_TEXT = "Line one`nZ$([char]0xFC)rich $([char]0x2603) ""quoted"""
        $prompt = "caf$([char]0xE9) & | % ^ ! ""x"" \ `n second line"
        $run = Invoke-TestRun -Agent $agent -Prompt $prompt
        $run.status | Should -Be answered
        $run.text | Should -BeExactly $env:SWFAKE_TEXT
        $run.conversation | Should -BeExactly $conversation
        $run.tokens.input | Should -Be $in
        $run.tokens.output | Should -Be $out
        $run.cost | Should -Be $cost
        Get-Seen "$agent.prompt" | Should -BeExactly $prompt
        Get-Seen "$agent.args" | Should -Not -Match 'second line'
    }

    It 'never grants write tools without edit access for <agent>' -TestCases @(@{agent='claude'},@{agent='codex'},@{agent='grok'},@{agent='opencode'}) {
        param($agent)
        $null = Invoke-TestRun -Agent $agent
        function Get-Grant { (Get-Seen "$agent.args") + ((Get-Seen "$agent.env") -split "`n" -match '^OPENCODE_' -join "`n") }
        Get-Grant | Should -Not -Match 'acceptEdits|workspace-write|search_replace|bypass|yolo|"edit"|Read,Glob,Grep,Edit'
        $null = Invoke-TestRun -Agent $agent -Access edit
        Get-Grant | Should -Match 'acceptEdits|workspace-write|"edit"'
    }

    It 'classifies failures from <agent> without repeating native text' -TestCases @(@{agent='claude'},@{agent='codex'},@{agent='grok'},@{agent='opencode'}) {
        param($agent)
        foreach ($case in @('auth',"shellwave auth login $agent"),@('limit','usage limit'),@('fail','did not finish'),@('silent','did not finish')) {
            $env:SWFAKE_MODE = $case[0]
            $run = Invoke-TestRun -Agent $agent
            $run.status | Should -Be failed
            $run.reason | Should -Match $case[1]
            $run.text | Should -BeNullOrEmpty
            ConvertTo-Json $run | Should -Not -Match 'PRIVATE|example\.com'
        }
    }

    It 'ends the whole process tree on timeout and removes its files' {
        $env:SWFAKE_MODE = 'tree'
        $before = @(Get-ChildItem ([IO.Path]::GetTempPath()) -Filter 'shellwave-*' -Directory).Name
        $run = Invoke-TestRun -Agent claude -Timeout 2
        $run.status | Should -Be timeout
        $childId = [int](Get-Seen 'claude.child')
        Start-Sleep -Milliseconds 200
        Get-Process -Id $childId -ErrorAction Ignore | Where-Object ProcessName -eq claude | Should -BeNullOrEmpty
        @(Get-ChildItem ([IO.Path]::GetTempPath()) -Filter 'shellwave-*' -Directory).Name | Where-Object { $_ -notin $before } | Should -BeNullOrEmpty
    }

    It 'stops an agent that floods its output' {
        $env:SWFAKE_MODE = 'flood'
        $run = Invoke-TestRun -Agent codex
        $run.status | Should -Be failed
        $run.reason | Should -Match 'more output'
    }

    It 'removes terminal control sequences from an answer' {
        $esc = [string][char]27
        ConvertTo-SwAnswerText "a$esc[31mb$esc]0;title$([char]7)c$([char]8)$([char]0x202E)`r`n`td" | Should -BeExactly "abc`n`td"
    }

    It 'runs text-only work away from the project' {
        $null = Invoke-TestRun -Agent codex -Access text
        Get-Seen 'codex.cwd' | Should -Not -Be $work
        Get-Seen 'codex.args' | Should -Match '--skip-git-repo-check'
    }

    It 'chooses the default agent, then the first installed' {
        (Select-SwRunAgent).agent | Should -Be claude
        $env:SHELLWAVE_DEFAULT_AGENT = 'codex'
        try { (Select-SwRunAgent).agent | Should -Be codex } finally { $env:SHELLWAVE_DEFAULT_AGENT = $null }
        { Select-SwRunAgent -Agent hermes } | Should -Throw '2: *'
    }

    It 'reads UTF-8, UTF-16 and older encodings, and refuses binary data' {
        $text = "Z$([char]0xFC)rich"
        ConvertFrom-SwTextByte ([Text.Encoding]::UTF8.GetPreamble() + [Text.Encoding]::UTF8.GetBytes($text)) | Should -BeExactly $text
        ConvertFrom-SwTextByte ([Text.Encoding]::Unicode.GetPreamble() + [Text.Encoding]::Unicode.GetBytes($text)) | Should -BeExactly $text
        ConvertFrom-SwTextByte ([Text.Encoding]::GetEncoding(28591).GetBytes($text)) | Should -BeExactly $text
        { ConvertFrom-SwTextByte ([byte[]](65,0,1)) } | Should -Throw '2: *'
    }
}

Describe 'Ask command' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        Enter-SwFixture
    }
    AfterAll { Exit-SwFixture }
    AfterEach { $env:SWFAKE_MODE = $env:SWFAKE_TEXT = $null }

    It 'combines the question, a file and piped input' {
        [IO.File]::WriteAllText("$work\notes.txt",'file body')
        $result = Invoke-SwTestCommand -Words 'ask','what','is','this','--file','notes.txt' -Piped 'piped body'
        $result.exitCode | Should -Be 0
        $result.data.text | Should -BeExactly 'Answer from claude'
        $result.changed | Should -BeFalse
        $seen = [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.prompt.txt")
        $seen | Should -Match '^what is this'
        $seen | Should -Match '(?s)<shellwave-file>\nfile body\n</shellwave-file>.*<shellwave-input>\npiped body\n</shellwave-input>'
    }

    It 'uses piped input alone as the question' {
        (Invoke-SwTestCommand -Words 'ask','--agent','codex' -Piped 'only this').exitCode | Should -Be 0
        [IO.File]::ReadAllText("$env:SWFAKE_LOG\codex.prompt.txt") | Should -BeExactly 'only this'
    }

    It 'plans without starting an agent' {
        Remove-Item "$env:SWFAKE_LOG\*"
        $result = Invoke-SwTestCommand -Words 'ask','hello','--what-if'
        $result.data.status | Should -Be planned
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'refuses <words>' -TestCases @(
        @{words=@('ask')},@{words=@('ask','x','--quiet')},@{words=@('ask','x','--agent','hermes')},@{words=@('ask','x','--timeout','1')}
        @{words=@('ask','x','--provider','direct')},@{words=@('ask','x','--staged')},@{words=@('ask','x','--edit')},@{words=@('ask','x','--file','none.txt')}
    ) {
        param($words)
        $result = Invoke-SwTestCommand -Words $words
        $result.exitCode | Should -Be 2 -Because $result.message
    }

    It 'reports files an edit changed' {
        New-SwTestRepository "$work\repo"
        $env:SWFAKE_MODE = 'edit'
        $result = Invoke-SwTestCommand -Words 'ask','change','it','--edit' -Directory "$work\repo"
        $result.exitCode | Should -Be 0
        $result.changed | Should -BeTrue
        $result.data.files | Should -Be 'agent-edit.txt'
        $again = Invoke-SwTestCommand -Words 'ask','change','it','--edit' -Directory "$work\repo"
        $again.data.files | Should -Be 'agent-edit.txt'
    }

    It 'keeps questions and answers out of the log' {
        $env:SWFAKE_TEXT = 'PRIVATE_ANSWER'
        $null = Invoke-SwTestCommand -Words 'ask','install','PRIVATE_QUESTION'
        $log = Get-ChildItem "$env:LOCALAPPDATA\ShellWave\cli\logs" -File | Get-Content -Raw
        $log | Should -Match '"command":"ask"'
        $log | Should -Not -Match 'PRIVATE|install'
    }

    It 'treats words after -- as text' {
        $null = Invoke-SwTestCommand -Words 'ask','--','why','--json','-Force'
        [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.prompt.txt") | Should -BeExactly 'why --json -Force'
    }
}

Describe 'Command table' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
    }

    It 'names only functions, options and log entries that exist' {
        $log = [IO.File]::ReadAllText("$root\src\State.ps1")
        foreach ($name in (Get-SwCommandSpec).Keys) {
            $spec = Get-SwCommandSpec -Name $name
            Get-Command $spec.run,$spec.format -CommandType Function | Should -HaveCount 2
            foreach ($option in $spec.options) { (Get-SwOptionWord).Contains($option) | Should -BeTrue }
            $log.Contains("'$name'") | Should -BeTrue
        }
    }

    It 'accepts agents separated by commas or split by PowerShell' {
        foreach ($words in @('compare','x','--agents','claude,codex'),@('compare','x','--agents','claude','codex')) {
            (ConvertFrom-SwArguments $words).Options.Agents -join '+' | Should -Be 'claude+codex'
        }
        { ConvertFrom-SwArguments 'compare','x','--agents','claude' } | Should -Throw '2: *'
    }
}
