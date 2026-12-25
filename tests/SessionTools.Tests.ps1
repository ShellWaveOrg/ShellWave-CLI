Describe 'Session tools' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        Enter-SwFixture
        $script:one = 'aaaaaaaaaaa1'
        $script:two = 'aaaaaaaaaaa2'
        $script:local = 'aaaaaaaaaaa3'
        $script:file = "$env:LOCALAPPDATA\ShellWave\cli\sessions.json"
        function Write-TestRegistry {
            param([hashtable]$Extra=@{})
            $server = [ordered]@{name='sw-1234567890123456';processId=1;started='1'}
            $rows = foreach ($item in @($one,'claude','term_one'),@($two,'codex','term_two'),@($local,'goose','')) {
                $row = [ordered]@{
                    id=$item[0]; agent=$item[1]; cwd="C:\work\$($item[1])"; backend='herdr'; server=$server.name; terminal=$item[2]
                    owner=$null; conversation=''; requested=''
                }
                if (!$item[2]) { $row.backend = 'foreground'; $row.server = '' }
                if ($Extra[$item[0]]) { foreach ($key in $Extra[$item[0]].Keys) { $row[$key] = $Extra[$item[0]][$key] } }
                $row
            }
            $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
            [IO.File]::WriteAllText($file,(ConvertTo-Json @{version=1;server=$server;sessions=@($rows)} -Depth 8))
        }
        function Invoke-Tool { param([string[]]$Words) Invoke-SwTestCommand -Words (@('session') + $Words) }
        function Get-TestReply { param($Out='',$Err='',[int]$Code=0) [pscustomobject]@{exitCode=$Code;timedOut=$false;overflow=$false;stdout=$Out;stderr=$Err} }
        function Test-LockFree {
            # A second lock attempt fails while the command under test still holds one.
            # Enter-SwSessionLock would keep trying for four seconds.
            try { [IO.File]::Open("$file.lock",'OpenOrCreate','Write','None').Dispose(); $true } catch { $false }
        }
        Mock Start-Sleep {}
        Mock Test-SwHerdrServer { $true }
        Mock Invoke-SwHerdr {
            $script:order += $Words[1]
            switch ($Words[1]) {
                'list' {
                    # Each poll takes the next state. The last one stays.
                    $now, $rest = $script:status
                    if ($rest) { $script:status = @($rest) }
                    if ($now -eq 'offline') { throw 'offline' }
                    $panes = @(@{pane_id='w1:p2';tab_id='w1:t1';terminal_id='term_two';agent='codex';agent_status='working'})
                    if ($now -ne 'gone') { $panes += @{pane_id='w1:p1';tab_id='w1:t1';terminal_id='term_one';agent=$script:label;agent_status=$now} }
                    @{type='pane_list';panes=$panes}
                }
                'get' { @{type='pane_info';pane=@{pane_id=$Words[2];tab_id='w1:t1';terminal_id=$script:terminal}} }
                'read' { $script:reads += ,$Words; Get-TestReply -Out $script:screen }
                'prompt' { $script:sent += ,$Words; $script:status = @($script:after); $script:lockFree = Test-LockFree; $script:prompt }
            }
        }
    }
    AfterAll { Exit-SwFixture }
    BeforeEach {
        Write-TestRegistry
        $script:status = @('idle')
        $script:label = 'claude'
        $script:screen = "ready`n> "
        $script:prompt = Get-TestReply -Out '{"id":"cli","result":{"type":"agent_prompted","agent":{"terminal_id":"term_one"}}}'
        $script:sent = @()
        $script:reads = @()
        $script:order = @()
        $script:terminal = 'term_one'
        $script:after = 'working'
        $script:lockFree = $null
    }

    Context 'Arguments' {
        It 'explains the expected form: <Line>' -ForEach @(
            @{Line='rename aaaaaaaaaaa1';Text='2: Expected session rename ID NAME.'}
            @{Line='note aaaaaaaaaaa1';Text='2: Expected session note ID TEXT.'}
            @{Line='find';Text='2: Expected session find TEXT.'}
            @{Line='send aaaaaaaaaaa1';Text='2: Expected session send ID TEXT.'}
            @{Line='read';Text='2: Expected session read*'}
            @{Line='read a b';Text='2: Expected session read*'}
            @{Line='wait a b';Text='2: Expected session wait*'}
            @{Line='read a --quiet';Text='2: --quiet would hide*'}
            @{Line='find a --quiet';Text='2: --quiet would hide*'}
            @{Line='list --lines 5';Text='2: --lines is not available*'}
            @{Line='wait a --lines 5';Text='2: --lines is not available*'}
            @{Line='read a --notify';Text='2: --notify is not available*'}
            @{Line='send a b --timeout 9';Text='2: --timeout is not available*'}
            @{Line='rename a b --yes';Text='2:*'}
            @{Line='stop a b c --yes';Text='2:*'}
        ) { { ConvertFrom-SwArguments -Arguments (@('session') + $Line.Split(' ')) } | Should -Throw $Text }

        It 'accepts --quiet next to --json, where nothing is hidden' {
            foreach ($line in 'read a --quiet --json','find a --json --quiet') {
                (ConvertFrom-SwArguments -Arguments (@('session') + $line.Split(' '))).Options.Quiet | Should -BeTrue
            }
        }

        It 'keeps text after -- and still accepts an option before it' {
            $ctx = ConvertFrom-SwArguments -Arguments session,SEND,$one,'--json','--','--session',evil,'--json'
            $ctx.Operands | Should -Be 'send',$one,'--session','evil','--json'
            $ctx.Options.Json | Should -BeTrue
        }
    }

    Context 'Names and notes' {
        It 'saves a clean name and note, and list shows them' {
            $result = Invoke-Tool rename,$one,"Auth`tfix$([char]27)[31m",'part','2'
            $result.exitCode | Should -Be 0
            $result.changed | Should -BeTrue
            $result.data.name | Should -Be 'Auth fix part 2'
            (Invoke-Tool note,'auth FIX part 2',"first`r`nsecond").data.note | Should -Be 'first second'
            $row = (Invoke-Tool list).data.sessions[0]
            $row.name | Should -Be 'Auth fix part 2'
            $row.note | Should -Be 'first second'
            $text = (Format-SwSummary (Invoke-Tool list) @{vt=$false;glyphs='ascii'}) -join "`n"
            $text | Should -Match 'Name  Auth fix part 2'
            $text | Should -Match 'Note  first second'
            Test-LockFree | Should -BeTrue
        }
        It 'reports no change for the same name' {
            $null = Invoke-Tool rename,$one,same
            (Invoke-Tool rename,$one,same).changed | Should -BeFalse
            (Invoke-Tool rename,$one,Same).changed | Should -BeTrue
        }
        It 'reads old records without the fields as empty text' {
            $row = (Invoke-Tool list).data.sessions[0]
            $row.name | Should -BeExactly ''
            $row.note | Should -BeExactly ''
        }
        It 'keeps text that looks like a date readable: <_>' -ForEach '2026-01-02T03:04:05','2026-01-02T03:04:05Z and more','/Date(1700000000000)/' {
            (Invoke-Tool rename,$one,$_).exitCode | Should -Be 0
            (Invoke-Tool note,$one,$_).exitCode | Should -Be 0
            $list = Invoke-Tool list
            $list.exitCode | Should -Be 0
            $list.data.sessions[0].name | Should -Not -BeNullOrEmpty
        }
        It 'refuses text that is empty, too long or shaped like an ID' {
            (Invoke-Tool rename,$one,('x' * 61)).message | Should -Be 'Use at most 60 characters.'
            (Invoke-Tool note,$one,('x' * 501)).message | Should -Be 'Use at most 500 characters.'
            (Invoke-Tool note,$one,('x' * 500)).exitCode | Should -Be 0
            (Invoke-Tool rename,$one,"$([char]7)").message | Should -Be 'Add some text.'
            (Invoke-Tool rename,$one,'bbbbbbbbbbbb').exitCode | Should -Be 2
        }
        It 'requires a name that only one session has' {
            Write-TestRegistry @{$one=@{name='same'};$two=@{name='SAME'}}
            (Invoke-Tool note,same,text).message | Should -Match 'More than one session'
            (Invoke-Tool note,other,text).message | Should -Match 'Unknown session'
            (Invoke-Tool stop,same,--yes).exitCode | Should -Be 2
        }
        It 'refuses a damaged label without changing the file' {
            Write-TestRegistry @{$one=@{name=('x' * 61)}}
            $before = [IO.File]::ReadAllText($file)
            (Invoke-Tool rename,$one,fine).exitCode | Should -Be 3
            [IO.File]::ReadAllText($file) | Should -Be $before
        }
        It 'previews without writing' {
            $before = [IO.File]::ReadAllText($file)
            foreach ($action in 'rename','note') {
                $plan = Invoke-Tool $action,$one,text,--what-if
                $plan.exitCode | Should -Be 0
                $plan.changed | Should -BeFalse
            }
            [IO.File]::ReadAllText($file) | Should -Be $before
        }
    }

    Context 'Find' {
        BeforeEach { Write-TestRegistry @{$one=@{name='Login work';note='ask Kim'};$two=@{name='Docs'}} }
        It 'matches <Text>' -ForEach @(
            @{Text='AAAAAAAAAAA1';Id='aaaaaaaaaaa1'}, @{Text='login WORK';Id='aaaaaaaaaaa1'}, @{Text='kim';Id='aaaaaaaaaaa1'}
            @{Text='CODEX';Id='aaaaaaaaaaa2'}, @{Text='work\goose';Id='aaaaaaaaaaa3'}
        ) {
            $result = Invoke-Tool find,$Text
            $result.data.sessions.Count | Should -Be 1
            $result.data.sessions[0].id | Should -Be $Id
            (ConvertTo-Json $result -Depth 8 -Compress) | Should -Match '"sessions":\[\{'
        }
        It 'treats the text literally and does not contact Herdr when nothing matches' {
            $result = Invoke-Tool find,'.*'
            $result.exitCode | Should -Be 0
            (ConvertTo-Json $result -Depth 8 -Compress) | Should -Match '"sessions":\[\]'
            Should -Invoke Invoke-SwHerdr -Times 0
        }
    }

    Context 'Read' {
        It 'returns the last lines without control sequences' {
            $script:screen = ((1..80 | ForEach-Object { "$([char]27)[32mline $_$([char]27)[0m" }) -join "`r`n") + "`r`n`r`n"
            $result = Invoke-Tool read,$one,--lines,3
            $result.data.text | Should -Be "line 78`nline 79`nline 80"
            $result.data.lines | Should -Be 3
            $reads[0] | Should -Be 'pane','read','w1:p1','--source','recent-unwrapped','--lines','3'
            Format-SwSummary $result @{vt=$false;glyphs='ascii'} | Should -Be $result.data.text
            (Invoke-Tool read,$one).data.lines | Should -Be 60
        }
        It 'reads while the agent works, without holding the lock' {
            $script:status = @('working')
            Mock Read-SwSessionScreen { $script:lockFree = Test-LockFree; 'busy' }
            (Invoke-Tool read,$one).data.text | Should -Be busy
            $script:lockFree | Should -BeTrue
        }
        It 'handles an empty terminal' {
            $script:screen = "`r`n"
            $result = Invoke-Tool read,$one
            $result.data.lines | Should -Be 0
            $result.message | Should -Match 'is empty'
        }
        It 'verifies identity before reading' {
            $script:terminal = 'term_other'
            (Invoke-Tool read,$one).exitCode | Should -Be 3
            $script:terminal = 'term_one'
            $script:label = 'grok'
            (Invoke-Tool read,$one).message | Should -Match 'different agent'
            $reads.Count | Should -Be 0
        }
        It 'hides native error text' {
            Mock Invoke-SwHerdr { Get-TestReply -Err 'private@example.invalid' -Code 1 } -ParameterFilter { $Words[1] -eq 'read' }
            $result = Invoke-Tool read,$one
            $result.exitCode | Should -Be 3
            $result.message | Should -Not -Match 'private'
        }
        It 'previews without touching the terminal' {
            (Invoke-Tool read,$one,--what-if).exitCode | Should -Be 0
            $reads.Count | Should -Be 0
        }
    }

    Context 'Send' {
        It 'sends one line once while holding the lock, after checking identity' {
            $result = Invoke-Tool send,$one,"fix the`nbug",now
            $result.exitCode | Should -Be 0
            $result.changed | Should -BeTrue
            $result.data.activity | Should -Be working
            $sent.Count | Should -Be 1
            $sent[0] | Should -Be 'agent','prompt','w1:p1','fix the bug now'
            $lockFree | Should -BeFalse
            ($order -join ' ') | Should -Match 'get prompt'
            (ConvertTo-Json $result -Depth 8) | Should -Not -Match 'fix the bug'
        }
        It 'keeps text that starts with - away from the Herdr options' {
            (Invoke-Tool send,$one,'--','--session',other).exitCode | Should -Be 0
            $sent[0][3] | Should -BeExactly ' --session other'
        }
        It 'refuses a session that is <State>' -ForEach @(
            @{State='blocked';Text='waiting for your answer'}, @{State='working';Text='still working'}
            @{State='unknown';Text='cannot tell'}, @{State='gone';Text='has stopped'}, @{State='offline';Text='host unavailable'}
        ) {
            $script:status = @($State)
            $result = Invoke-Tool send,$one,hello
            $result.exitCode | Should -BeIn 2,3
            $result.message | Should -Match $Text
            $sent.Count | Should -Be 0
            Test-LockFree | Should -BeTrue
        }
        It 'refuses when Herdr does not name the agent' {
            $script:label = $null
            (Invoke-Tool send,$one,hello).message | Should -Match 'cannot tell'
            $sent.Count | Should -Be 0
        }
        It 'never answers a question that Herdr reported as idle: <_>' -ForEach 'Continue? (y/n)','Overwrite [Y/n]',"Do you trust this folder?`n $([char]0x276f) 1. Yes, proceed`n   2. No","Permission required`n Allow once  Reject",'Press Enter to confirm',"  1. Yes`n     Run it now`n$([char]0x2502) > 2. No" {
            $script:screen = "$_`n"
            (Invoke-Tool send,$one,yes).message | Should -Match 'may be waiting for your answer.*session read'
            $sent.Count | Should -Be 0
        }
        It 'sends when an earlier numbered message is still on the screen' {
            $script:screen = "$([char]0x276f) 1. Fix the tests 2. push`n  I fixed them:`n  1. First`n  2. Second`n> "
            (Invoke-Tool send,$one,thanks).exitCode | Should -Be 0
            $sent.Count | Should -Be 1
        }
        It 'says when the agent has already finished, but not after an earlier done' {
            $script:after = 'done'
            (Invoke-Tool send,$one,hello).message | Should -Match 'It has finished\. Run shellwave session read'
            Mock Wait-SwSessionActivity { [pscustomobject]@{activity='done';found=$false;seconds=5} }
            $script:status = @('done')
            (Invoke-Tool send,$one,hello).message | Should -Match 'No activity seen yet'
        }
        It 'does not mistake an old answer or a plain prompt for a question' {
            Test-SwSessionQuestion "Done.`n1. First`n2. Second`n> " | Should -BeFalse
            Test-SwSessionQuestion ("Continue? (y/n)`n" + ("line`n" * 25)) | Should -BeFalse
            Test-SwSessionQuestion '' | Should -BeFalse
        }
        It 'refuses when the terminal changed just before sending' {
            $script:terminal = 'term_other'
            (Invoke-Tool send,$one,hello).exitCode | Should -Be 3
            $sent.Count | Should -Be 0
        }
        It 'explains a refusal by Herdr: <Code>' -ForEach @(@{Code='agent_blocked';Exit=2},@{Code='agent_not_ready';Exit=3}) {
            $script:prompt = Get-TestReply -Err "{`"error`":{`"code`":`"$Code`",`"message`":`"private`"}}" -Code 1
            $result = Invoke-Tool send,$one,hello
            $result.exitCode | Should -Be $Exit
            $result.message | Should -Not -Match 'private'
            $sent.Count | Should -Be 1
        }
        It 'does not retry an unclear result' -ForEach @(
            @{Out='';Err='{"error":{"code":"timeout"}}';Code=1}, @{Out='';Err='';Code=-1}, @{Out='{broken';Err='';Code=0}
            @{Out='{"result":{"type":"agent_prompted","agent":{"terminal_id":"term_other"}}}';Err='';Code=0}
        ) {
            $script:prompt = Get-TestReply -Out $Out -Err $Err -Code $Code
            $result = Invoke-Tool send,$one,hello
            $result.exitCode | Should -Be 1
            $result.changed | Should -BeTrue
            $result.message | Should -Match 'before sending again'
            $sent.Count | Should -Be 1
        }
        It 'previews after the same checks' {
            $plan = Invoke-Tool send,$one,hello,--what-if
            $plan.message | Should -Match 'Nothing was sent'
            $plan.changed | Should -BeFalse
            $script:status = @('blocked')
            (Invoke-Tool send,$one,hello,--what-if).exitCode | Should -Be 2
            $sent.Count | Should -Be 0
        }
        It 'keeps session text out of the log' {
            $null = Invoke-Tool send,$one,install,connect
            $errors = [Console]::Error; $output = [Console]::Out
            try {
                [Console]::SetError([IO.StringWriter]::new()); [Console]::SetOut([IO.StringWriter]::new())
                Invoke-SwCli -Arguments session,send,nothing,install,connect -Root $root | Should -Be 2
                Invoke-SwCli -Arguments session,note,install,--lines,5 -Root $root | Should -Be 2
            } finally { [Console]::SetError($errors); [Console]::SetOut($output) }
            [IO.File]::ReadAllText((Get-SwLogPath)) | Should -Not -Match 'install|connect'
        }
    }

    Context 'Wait' {
        It 'polls until the agent is <State>, without the lock' -ForEach @(
            @{State='idle'}, @{State='done'}, @{State='blocked'}, @{State='gone'}
        ) {
            $script:status = @('working','offline','working',$State)
            Mock Start-Sleep { $script:lockFree = Test-LockFree }
            $result = Invoke-Tool wait,$one
            $result.exitCode | Should -Be 0
            $result.data.state | Should -Be $(if ($State -eq 'gone') { 'stopped' } else { $State })
            $result.data.timedOut | Should -BeFalse
            $lockFree | Should -BeTrue
            Should -Invoke Start-Sleep -Times 3 -Exactly -ParameterFilter { $Milliseconds -eq 1000 }
        }
        It 'gives up on a host that stays silent' {
            $script:status = @('offline')
            (Invoke-Tool wait,$one).exitCode | Should -Be 3
            Should -Invoke Start-Sleep -Times 4 -Exactly -ParameterFilter { $Milliseconds -eq 1000 }
        }
        It 'returns exit 1 after the timeout and still rings the bell' {
            Mock Wait-SwSessionActivity { [pscustomobject]@{activity='working';found=$false;seconds=$TimeoutSeconds} }
            $errors = [Console]::Error
            $writer = [IO.StringWriter]::new()
            try {
                [Console]::SetError($writer)
                $result = Invoke-Tool wait,$one,--timeout,5,--notify
                (Invoke-Tool wait,$one).data.seconds | Should -Be 1800
            } finally { [Console]::SetError($errors) }
            $result.exitCode | Should -Be 1
            $result.data.timedOut | Should -BeTrue
            $result.data.state | Should -Be working
            $result.data.seconds | Should -Be 5
            ($writer.ToString().ToCharArray() -eq [char]7).Count | Should -Be 1
        }
        It 'stops polling when the time is up' {
            $script:status = @('working')
            $db = Read-SwRegistryFile $file
            $wait = Wait-SwSessionActivity -Record $db.sessions[0] -Database $db -Until idle -TimeoutSeconds 0
            $wait.found | Should -BeFalse
            $wait.activity | Should -Be working
        }
        It 'refuses Goose at once, because Herdr does not report its state' {
            Write-TestRegistry @{$one=@{agent='goose'}}
            $result = Invoke-Tool wait,$one
            $result.exitCode | Should -Be 2
            $result.message | Should -Match "cannot tell when Goose is finished\. Run shellwave session read $one"
            Should -Invoke Invoke-SwHerdr -Times 0
        }
        It 'previews without waiting' {
            $script:status = @('working')
            (Invoke-Tool wait,$one,--what-if).exitCode | Should -Be 0
            Should -Invoke Start-Sleep -Times 0
        }
    }

    It 'refuses <_> for a foreground session' -ForEach 'read','send','wait' {
        $words = @($_,$local) + @(if ($_ -eq 'send') { 'hello' })
        $result = Invoke-Tool $words
        $result.exitCode | Should -Be 2
        $result.message | Should -Match 'need a Herdr session'
        Should -Invoke Invoke-SwHerdr -Times 0
    }
}

Describe 'Raw Herdr replies' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        Enter-SwFixture
    }
    AfterAll { Exit-SwFixture }
    It 'captures text with the server name first and a protected environment' {
        $server = [pscustomobject]@{name='sw-1234567890123456';processId=1;started='1'}
        Mock Resolve-SwAgent { 'C:\fixed\herdr.exe' }
        Mock Open-SwAgentImage { [IO.MemoryStream]::new() }
        Mock Invoke-SwBackgroundProcess { throw 'unexpected' }
        Mock Protect-SwHerdrEnvironment {}
        Mock Invoke-SwCapture { [pscustomobject]@{exitCode=1;stderr=$Info.Arguments;stdout="$TimeoutSeconds"} }
        $reply = Invoke-SwHerdr $server @('agent','prompt','w1:p1','say "hi" \ now') -Raw -TimeoutSeconds 10
        $reply.stderr | Should -Match '^"?--session"? "?sw-1234567890123456"? '
        $reply.stderr | Should -Match 'say \\"hi\\"'
        $reply.stdout | Should -Be 10
        Should -Invoke Protect-SwHerdrEnvironment -Times 1
    }
}
