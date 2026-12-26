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

    It 'explains OpenCode connection refusal without exposing the endpoint' {
        $reason = Get-SwRunFailure -Agent opencode -Text 'Network error ECONNREFUSED http://private.example:8500'
        $reason | Should -Match 'server or tunnel'
        $reason | Should -Not -Match 'private|8500|auth login'
    }

    It 'reports the OpenCode Console warning only for unsuccessful runs' {
        $env:SWFAKE_MODE = 'reconnect'
        (Invoke-TestRun opencode).status | Should -Be answered
        Get-Seen 'opencode.args' | Should -Match '(?s)--print-logs.*--log-level.*warn'
        foreach ($case in 'error','timeout') {
            $env:SWFAKE_MODE = "reconnect-$case"
            $run = Invoke-TestRun -Agent opencode -Timeout 3
            $run.status | Should -Be $(if ($case -eq 'timeout') { 'timeout' } else { 'failed' })
            $run.reason | Should -Match 'shellwave auth login opencode'
            ($run | ConvertTo-Json) | Should -Not -Match 'PRIVATE|example.com'
        }
    }

    It 'rejects incomplete or malformed JSON event streams even on exit zero' {
        $progress = '{"type":"item.completed","item":{"type":"agent_message","text":"Thinking"}}'
        $finish = '{"type":"turn.completed"}'
        foreach ($text in $progress,"$progress`n{","$progress`n{`n$finish") {
            (ConvertFrom-SwRunOutput -Agent codex -Stdout $text -ExitCode 0).ok | Should -BeFalse
        }
        $partial = '{"type":"text","part":{"messageID":"a","text":"Working"}}'
        (ConvertFrom-SwRunOutput -Agent opencode -Stdout $partial -ExitCode 0).ok | Should -BeFalse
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

    It 'gives text-only work no tools that read files' {
        $null = Invoke-TestRun -Agent codex -Access text
        foreach ($setting in 'features.shell_tool=false','features.view_image=false','features.apps=false','web_search=disabled') {
            (Get-Seen 'codex.args') -split "`n" | Should -Contain $setting
        }
        $null = Invoke-TestRun -Agent grok -Access text
        $words = (Get-Seen 'grok.args') -split "`n"
        $words[[Array]::IndexOf($words,'--disallowed-tools') + 1] | Should -BeExactly $words[[Array]::IndexOf($words,'--tools') + 1]
        'Read','Grep','MCPTool' | ForEach-Object { $words | Should -Contain $_ }
        # Reading the project still works for other questions.
        foreach ($agent in 'codex','grok') {
            $null = Invoke-TestRun -Agent $agent
            Get-Seen "$agent.args" | Should -Not -Match 'shell_tool|--disallowed-tools'
        }
    }

    It 'keeps project settings out of OpenCode but passes on its instructions' {
        $project = "$work\guided"
        New-SwTestRepository $project
        $null = [IO.Directory]::CreateDirectory("$project\src")
        foreach ($path in "$project\AGENTS.md","$project\src\AGENTS.md","$work\AGENTS.md") { [IO.File]::WriteAllText($path,'guide') }
        function Get-Setting {
            $lines = (Get-Seen 'opencode.env') -split "`n"
            $lines | Should -Contain 'OPENCODE_DISABLE_PROJECT_CONFIG=1'
            ConvertFrom-Json (@($lines -match '^OPENCODE_CONFIG_CONTENT=')[0] -replace '^[^=]+=','')
        }
        $agent = Select-SwRunAgent -Agent opencode
        try {
            foreach ($access in 'read','edit') {
                $null = Invoke-SwAgentRun -Command ask -Agent $agent -Prompt x -Directory "$project\src" -Access $access -TimeoutSeconds 20
                (Get-Setting).instructions -join '|' | Should -Be "$project\src\AGENTS.md|$project\AGENTS.md"
            }
            # One file must stay a list.
            [IO.File]::Delete("$project\src\AGENTS.md")
            $null = Invoke-SwAgentRun -Command ask -Agent $agent -Prompt x -Directory $project -Access read -TimeoutSeconds 20
            Get-Seen 'opencode.env' | Should -Match '"instructions":\['
            $null = Invoke-TestRun -Agent opencode -Access text
            (Get-Setting).PSObject.Properties.Name | Should -Not -Contain 'instructions'
        } finally { [IO.File]::Delete("$work\AGENTS.md") }
    }

    It 'does not pass on instructions from behind a link' {
        $project = [IO.Directory]::CreateDirectory("$work\tied").FullName
        $null = [IO.Directory]::CreateDirectory("$work\elsewhere")
        foreach ($path in "$project\AGENTS.md","$work\elsewhere\AGENTS.md") { [IO.File]::WriteAllText($path,'guide') }
        $null = New-Item -ItemType Junction -Path "$project\linked" -Target "$work\elsewhere"
        Mock Get-SwGitRoot { $project }
        try { Get-SwProjectGuide -Directory "$project\linked" | Should -Be "$project\AGENTS.md" }
        finally { [IO.Directory]::Delete("$project\linked") }
    }

    It 'returns an answer that looks like a date unchanged from <agent>' -TestCases @(@{agent='claude'},@{agent='codex'},@{agent='grok'},@{agent='opencode'}) {
        param($agent)
        foreach ($text in '2026-01-02T03:04:05+09:00','2026-01-02T03:04:05Z','/Date(0)/','say "2026-01-02T03:04:05Z"') {
            # OpenCode sends its text in two halves, so repeat it to put a whole date in each.
            $env:SWFAKE_TEXT = if ($agent -eq 'opencode') { $text + $text } else { $text }
            (Invoke-TestRun -Agent $agent).text | Should -BeExactly $env:SWFAKE_TEXT
        }
    }

    It 'sends no byte order mark when the console uses UTF-8' {
        try { $saved = [Console]::InputEncoding; [Console]::InputEncoding = [Text.UTF8Encoding]::new($true) }
        catch { Set-ItResult -Skipped -Because 'there is no console'; return }
        try {
            $null = Invoke-TestRun -Agent claude -Prompt 'plain'
            # Reading the file as text would hide the mark.
            [IO.File]::ReadAllBytes("$env:SWFAKE_LOG\claude.prompt.txt") | Should -Be ([Text.Encoding]::ASCII.GetBytes('plain'))
        } finally { [Console]::InputEncoding = $saved }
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

    It 'asks with text-only access in a temporary folder, without offering a resume command' {
        $plan = Invoke-SwTestCommand -Words 'ask','hello','--text-only','--what-if'
        $plan.data.access | Should -Be text
        $plan.message | Should -Match 'temporary folder'
        $result = Invoke-SwTestCommand -Words 'ask','hello','--text-only' -Piped 'body'
        $result.exitCode | Should -Be 0
        $result.data.access | Should -Be text
        $result.data.conversation | Should -BeNullOrEmpty
        $result.message | Should -Not -Match 'Continue with'
        [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.cwd.txt") | Should -Not -Be $work
        [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.prompt.txt") | Should -Match 'body'
        [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.args.txt") | Should -Not -Match 'Read,Glob'
    }

    It 'rejects text-only access with edit or unrelated commands' {
        { ConvertFrom-SwArguments 'ask','hello','--edit','--text-only' } | Should -Throw '2: *--text-only*--edit*'
        { ConvertFrom-SwArguments 'status','--text-only' } | Should -Throw '2: *--text-only*'
    }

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
        $result.message | Should -Match 'Files changed: 1 \(agent-edit\.txt\)\. Check them with git status and git diff\.$'
        $again.message | Should -Match '1 of them already had work that is not in Git, so Git cannot undo only the agent''s part\.$'
        # Git holds a staged version, so nothing of it is lost.
        $null = Invoke-SwGit -Arguments 'add','agent-edit.txt' -Directory "$work\repo"
        (Invoke-SwTestCommand -Words 'ask','change','it','--edit' -Directory "$work\repo").message | Should -Not -Match 'already had work'
    }

    It 'notices an ignored file and says when it found no change' {
        New-SwTestRepository "$work\quiet"
        [IO.File]::WriteAllText("$work\quiet\.gitignore","agent-edit.txt`n")
        $none = Invoke-SwTestCommand -Words 'ask','look','--edit' -Directory "$work\quiet"
        $none.changed | Should -BeFalse
        $none.message | Should -Match 'No changed files found\. ShellWave does not check inside ignored folders\.$'
        $env:SWFAKE_MODE = 'edit'
        foreach ($i in 1..2) { (Invoke-SwTestCommand -Words 'ask','change','it','--edit' -Directory "$work\quiet").data.files | Should -Be 'agent-edit.txt' }
    }

    It 'keeps the answer when the files cannot be checked afterwards' {
        New-SwTestRepository "$work\broken"
        $script:calls = 0
        Mock Get-SwChangeMark { if ($script:calls++) { throw '3: Cannot read' }; @{} }
        $result = Invoke-SwTestCommand -Words 'ask','change','it','--edit' -Directory "$work\broken"
        $result.exitCode | Should -Be 0
        $result.data.text | Should -BeExactly 'Answer from claude'
        $result.changed | Should -BeTrue
        $result.message | Should -Match 'could not check which files changed\. Run git status'
    }

    It 'compares files with awkward names and long paths' {
        Compare-SwChangeMark -Before @{keys='a';old='1'} -After @{keys='b';old='1';new='1'} | Should -Be 'keys','new'
        Compare-SwChangeMark -Before @{} -After @{keys='b';new='1'} | Should -Be 'keys','new'
        Get-SwEditNote -File 'a','b','c','d',"e$([char]27)[31m" -Before @{} | Should -Match '^Files changed: 5 \(a, b, c and 2 more\)\.'
        $repo = "$work\deep"
        New-SwTestRepository $repo
        $folder = "\\?\$repo\" + ((1..5 | ForEach-Object { "$_" * 50 }) -join '\')
        $null = [IO.Directory]::CreateDirectory($folder)
        [IO.File]::WriteAllText("$folder\a.txt",'one')
        $before = Get-SwChangeMark -Directory $repo
        [IO.File]::WriteAllText("$folder\a.txt",'longer')
        try { Compare-SwChangeMark -Before $before -After (Get-SwChangeMark -Directory $repo) | Should -Match 'a\.txt$' }
        finally { [IO.Directory]::Delete("\\?\$repo\$('1' * 50)",$true) }
    }

    It 'does not start a program named in the settings of a submodule' {
        New-SwTestRepository "$work\outer"
        $mark = Add-SwTestSubmodule -Path "$work\outer" -Source "$work\inner"
        (Invoke-SwTestCommand -Words 'ask','change','it','--edit' -Directory "$work\outer").exitCode | Should -Be 0
        [IO.File]::Exists($mark) | Should -BeFalse
    }

    It 'names the folder when the conversation belongs to another one' {
        $folder = [IO.Directory]::CreateDirectory("$work\my app").FullName
        (Invoke-SwTestCommand -Words 'ask','hi' -Directory $folder).message | Should -Match '--conversation claude-session-1$'
        (Invoke-SwTestCommand -Words 'ask','hi','--cwd','.' -Directory $folder).message | Should -Match '--conversation claude-session-1$'
        $message = (Invoke-SwTestCommand -Words 'ask','hi','--cwd','my app').message
        $message.EndsWith("Continue with shellwave session start claude --conversation claude-session-1 --cwd `"$folder`"") | Should -BeTrue -Because $message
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
