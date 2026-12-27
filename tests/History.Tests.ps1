Describe 'Run history' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        Enter-SwFixture
        $script:file = Get-SwDataPath runs.jsonl
        $script:old = Get-SwDataPath runs.1.jsonl
        $script:plain = [pscustomobject]@{vt=$false;glyphs='ascii';colorDepth='none';width=80;interactive=$false}

        function Add-TestRun {
            param([string]$Command='ask',[string]$Agent='claude',[string]$Status='answered',$Seconds=1.5,$In=100,$Out=20,$Cost=0.01,[string]$Project=$work,[string]$Conversation='talk-1')
            $tokens = $null
            if ($null -ne $In -or $null -ne $Out) { $tokens = [pscustomobject]@{input=$In;output=$Out} }
            Add-SwRunRecord -Command $Command -Directory $Project -Outcome ([pscustomobject]@{
                agent=$Agent;status=$Status;reason='PRIVATE_REASON';text='PRIVATE_ANSWER';conversation=$Conversation;seconds=$Seconds;tokens=$tokens;cost=$Cost;refused=0
            })
        }
        function Get-TestLine {
            # One stored line with a chosen age.
            param([double]$DaysAgo=0,[string]$Id=[guid]::NewGuid().ToString('N').Substring(0,12),[string]$Extra='')
            $time = [datetime]::UtcNow.AddDays(-$DaysAgo).ToString('yyyy-MM-ddTHH:mm:ss.fffZ',[cultureinfo]::InvariantCulture)
            '{"time":"' + $time + '","id":"' + $Id + '","command":"ask","agent":"codex","status":"answered","seconds":2,"tokens":null,"cost":null,"project":"C:\\none","conversation":""' + $Extra + '}'
        }
        function Set-TestFile {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Test helper inside a temporary folder.')]
            param([string]$Path,[string[]]$Line)
            $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
            [IO.File]::WriteAllText($Path,($Line -join "`n") + "`n")
        }
        function Get-Human { param($Result) (Format-SwSummary $Result $plain) -join "`n" }
    }
    AfterAll { Exit-SwFixture }
    BeforeEach {
        $env:SHELLWAVE_HISTORY = $null
        foreach ($path in $file,$old,(Get-SwDataPath budget.json)) { if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) } }
    }

    It 'records only numbers, names and the folder of a real command' {
        $env:SWFAKE_TEXT = 'PRIVATE_ANSWER'
        [IO.File]::WriteAllText("$work\PRIVATE_FILE.txt",'PRIVATE_BODY')
        try { $asked = Invoke-SwTestCommand -Words 'ask','PRIVATE_QUESTION','--file','PRIVATE_FILE.txt' } finally { $env:SWFAKE_TEXT = $null }
        $asked.exitCode | Should -Be 0
        $text = [IO.File]::ReadAllText($file)
        $text | Should -Not -Match 'PRIVATE'
        $text.EndsWith("`n") | Should -BeTrue
        $entry = ConvertFrom-Json $text
        $entry.PSObject.Properties.Name -join ',' | Should -BeExactly 'time,id,command,agent,status,seconds,tokens,cost,project,conversation'
        $entry.project | Should -Be $work
        $entry.tokens.input | Should -Be 125
        $entry.cost | Should -Be 0.0125
        # A missing number is null in both editions.
        $null = Invoke-SwTestCommand -Words 'ask','hi','--agent','grok'
        [IO.File]::ReadAllLines($file)[1] | Should -Match '"cost":null'
        ConvertTo-Json (Invoke-SwTestCommand -Words 'history') -Depth 12 -Compress | Should -Match '"cost":null'
        $text | Should -Match '"time":"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z"'
    }

    It 'records nothing when turned off, for unknown commands and for plans' {
        $env:SHELLWAVE_HISTORY = 'OFF'
        Add-TestRun
        $result = Invoke-SwTestCommand -Words 'history'
        $result.data.recording | Should -BeFalse
        Get-Human $result | Should -Match 'Recording is off'
        $env:SHELLWAVE_HISTORY = $null
        Add-TestRun -Command 'secret words'
        Add-TestRun -Command ''
        Add-SwRunRecord -Command ask -Outcome $null -Directory $work
        $null = Invoke-SwTestCommand -Words 'ask','hi','--what-if'
        [IO.File]::Exists($file) | Should -BeFalse
    }

    It 'never throws when the record cannot be written' {
        # The file stays locked here, so waiting between the attempts changes nothing.
        Mock Start-Sleep {}
        $saved = $env:LOCALAPPDATA
        [IO.File]::WriteAllText("$work\blocked",'')
        try {
            $env:LOCALAPPDATA = "$work\blocked"
            { Add-TestRun } | Should -Not -Throw
            $env:LOCALAPPDATA = $null
            { Add-TestRun } | Should -Not -Throw
        } finally { $env:LOCALAPPDATA = $saved }
        Add-TestRun
        $hold = [IO.File]::Open($file,'Open','ReadWrite','None')
        try {
            { Add-TestRun } | Should -Not -Throw
            $result = Invoke-SwTestCommand -Words 'history'
            $result.exitCode | Should -Be 3
            $result.message | Should -Match 'Cannot read the run history'
        } finally { $hold.Dispose() }
        (Invoke-SwTestCommand -Words 'history').data.total | Should -Be 1
    }

    It 'keeps every record and charge from several processes writing at once' {
        (Invoke-SwTestCommand -Words 'analytics','budget','10','--yes').exitCode | Should -Be 0
        $shell = (Get-Process -Id $PID).Path
        $body = "foreach (`$p in 'Commands','Assist','History','Sessions','Analytics') { . '$root\src\`$p.ps1'.Replace('`$p',`$p) }; " +
            "1..25 | ForEach-Object { Add-SwRunRecord -Command ask -Directory 'C:\x' -Outcome ([pscustomobject]@{agent='codex';status='answered';seconds=1;tokens=`$null;cost=0.0125;conversation=''}) }"
        $code = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($body))
        $all = @(1..4 | ForEach-Object { Start-Process -FilePath $shell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',$code -WindowStyle Hidden -PassThru })
        foreach ($process in $all) {
            $process.WaitForExit(60000) | Should -BeTrue
            $process.ExitCode | Should -Be 0
            $process.Dispose()
        }
        (Get-SwRunBudget).spentUsd | Should -Be 1.25
        [IO.File]::ReadAllLines($file).Count | Should -Be 100
        (Invoke-SwTestCommand -Words 'history').data.total | Should -Be 100
    }

    It 'rotates at 1 MB and reads both files' {
        $filler = Get-TestLine -Extra (',"pad":"' + ('x' * 1048400) + '"')
        Set-TestFile $file $filler
        Set-TestFile $old (Get-TestLine)
        Add-TestRun
        ([IO.FileInfo]$file).Length | Should -BeLessThan 1KB
        ([IO.FileInfo]$old).Length | Should -BeGreaterThan 1000000
        (Invoke-SwTestCommand -Words 'history').data.total | Should -Be 2
    }

    It 'skips damaged lines and does not extend a torn one' {
        $good = Get-TestLine
        Set-TestFile $file @($good,'{"time":"2026','not json','[]','5','',$good.Replace('"codex"','"evil"'),$good.Replace('"ask"','"rm -rf"'),($good -replace '"time":"[^"]+"','"time":"soon"'),($good -replace '"id":"\w+"','"id":"x"'))
        [IO.File]::AppendAllText($file,'{"time":"torn')
        Add-TestRun
        $result = Invoke-SwTestCommand -Words 'history'
        $result.data.total | Should -Be 2
        $result.data.runs[0].agent | Should -Be claude
    }

    It 'counts a record once when it is in both files' {
        $line = Get-TestLine
        Set-TestFile $file $line
        Set-TestFile $old $line
        (Invoke-SwTestCommand -Words 'usage').data.total.runs | Should -Be 1
    }

    It 'lists newest first within the chosen days' {
        Set-TestFile $file @((Get-TestLine 5 'aaaaaaaaaaa1'),(Get-TestLine 0.5 'aaaaaaaaaaa2'),(Get-TestLine 40 'aaaaaaaaaaa3'),(Get-TestLine 2 'aaaaaaaaaaa4'))
        (Invoke-SwTestCommand -Words 'history','list').data.runs.id -join ' ' | Should -Be 'aaaaaaaaaaa2 aaaaaaaaaaa4 aaaaaaaaaaa1'
        (Invoke-SwTestCommand -Words 'history','--days','60').data.total | Should -Be 4
        $one = Invoke-SwTestCommand -Words 'history','--days','1'
        $one.message | Should -Be '1 run in the last day.'
        # One row must still be a JSON array.
        ConvertTo-Json $one -Depth 12 -Compress | Should -Match '"runs":\[\{"time":"\d{4}-[^"]+Z"'
    }

    It 'stops at 200 rows and says how many exist' {
        Set-TestFile $file @(1..205 | ForEach-Object { Get-TestLine })
        $result = Invoke-SwTestCommand -Words 'history'
        $result.data.runs.Count | Should -Be 200
        $result.data.total | Should -Be 205
        $result.data.truncated | Should -BeTrue
        Get-Human $result | Should -Match 'newest 200 of 205 runs'
    }

    It 'shows local time, a result, a duration and how to continue' {
        $folder = "$work\my project"
        $null = [IO.Directory]::CreateDirectory($folder)
        Add-TestRun -Project $folder -Conversation 'older' -Agent grok
        Start-Sleep -Milliseconds 5
        Add-TestRun -Project $folder -Conversation 'wanted'
        Start-Sleep -Milliseconds 5
        Add-TestRun -Command review -Seconds 125 -Conversation 'not-this'
        Add-TestRun -Status timeout -Conversation 'nor-this'
        Add-TestRun -Project 'C:\gone\for ever' -Conversation 'nor-that'
        $result = Invoke-SwTestCommand -Words 'history'
        $result.data.continue | Should -BeExactly "shellwave session start claude --conversation wanted --cwd ""$folder"""
        @($result.data.runs.conversation) | Should -Contain 'nor-this'
        $text = Get-Human $result
        $text | Should -Match ([datetime]::Now.ToString('yyyy-MM-dd',[cultureinfo]::InvariantCulture))
        $text | Should -Match 'review +claude +answered +2 min 05 s'
        $text | Should -Match 'ask +claude +timeout +1\.5 s'
        $text | Should -Match 'Continue the newest conversation:'
    }

    It 'offers no command for a folder a shell would read differently' {
        foreach ($name in 'a$b','a%TEMP%b','a`b') {
            $null = [IO.Directory]::CreateDirectory("$work\$name")
            Get-SwRunContinuation -Rows @([pscustomobject]@{command='ask';status='answered';agent='claude';conversation='x';project="$work\$name"}) | Should -BeExactly ''
        }
    }

    It 'fits a console and removes control sequences from stored text' {
        Add-TestRun -Project ('C:\' + ('long\' * 40) + "$([char]27)[31mend")
        $result = Invoke-SwTestCommand -Words 'history'
        $rows = Format-SwHistorySummary $result ([pscustomobject]@{vt=$false;glyphs='ascii';colorDepth='none';width=80;interactive=$true})
        ($rows | Measure-Object -Property Length -Maximum).Maximum | Should -BeLessThan 80
        ($rows -join "`n") | Should -Match '\.\..*\\end'
        $color = [pscustomobject]@{vt=$true;glyphs='ascii';colorDepth='16';theme='dark';width=80;interactive=$true}
        $painted = (Format-SwHistorySummary $result $color)[3]
        $painted | Should -Match '\x1b\[[0-9;]+manswered'
        $painted -replace '\x1b\[[0-9;]+m','' | Should -BeExactly $rows[3]
        Get-Human $result | Should -Not -Match '\x1b'
        Get-Human $result | Should -Match 'C:\\long'
    }

    It 'clears both files and nothing else' {
        Set-TestFile $file (Get-TestLine)
        Set-TestFile $old (Get-TestLine)
        $other = Get-SwDataPath runs.2.jsonl
        Set-TestFile $other 'keep'
        (Invoke-SwTestCommand -Words 'history','clear').exitCode | Should -Be 2
        (Invoke-SwTestCommand -Words 'history','clear','--yes','--days','5').exitCode | Should -Be 2
        (Invoke-SwTestCommand -Words 'history','clear','--what-if').changed | Should -BeFalse
        [IO.File]::Exists($file) | Should -BeTrue
        $result = Invoke-SwTestCommand -Words 'history','clear','--yes'
        $result.exitCode | Should -Be 0
        $result.changed | Should -BeTrue
        [IO.File]::Exists($file) -or [IO.File]::Exists($old) | Should -BeFalse
        [IO.File]::Exists($other) | Should -BeTrue
        $again = Invoke-SwTestCommand -Words 'history','clear','--yes'
        $again.exitCode | Should -Be 0
        $again.changed | Should -BeFalse
    }

    It 'says when clearing did not finish' {
        Mock Start-Sleep {}
        Set-TestFile $file (Get-TestLine)
        Set-TestFile $old (Get-TestLine)
        $hold = [IO.File]::Open($old,'Open','Read','None')
        try { $result = Invoke-SwTestCommand -Words 'history','clear','--yes' } finally { $hold.Dispose() }
        $result.exitCode | Should -Be 1
        $result.changed | Should -BeTrue
    }

    It 'shows a calm empty state' {
        foreach ($name in 'history','usage') {
            $result = Invoke-SwTestCommand -Words $name
            $result.exitCode | Should -Be 0
            Get-Human $result | Should -Match '^No runs in the last 30 days\.\nA run appears here'
        }
        ConvertTo-Json (Invoke-SwTestCommand -Words 'history') -Depth 12 -Compress | Should -Match '"runs":\[\]'
        ConvertTo-Json (Invoke-SwTestCommand -Words 'usage') -Depth 12 -Compress | Should -Match '"agents":\[\]'
    }

    It 'adds up what each agent reported and never shows missing numbers as zero' {
        Add-TestRun -Seconds 2 -In 1000 -Out 10 -Cost 0.1
        Add-TestRun -Seconds 4 -In 500 -Out 5 -Cost 0.2
        Add-TestRun -Seconds 300 -Status timeout -In $null -Out $null -Cost $null
        Add-TestRun -Agent codex -Seconds 3 -In 70 -Out 21 -Cost $null
        Add-TestRun -Agent grok -Seconds 1 -Status failed -In $null -Out $null -Cost $null
        $result = Invoke-SwTestCommand -Words 'usage'
        $claude,$codex,$grok = $result.data.agents
        "$($claude.runs) $($claude.answered) $($claude.failed) $($claude.medianSeconds)" | Should -Be '3 2 1 3'
        "$($claude.tokens.input) $($claude.tokens.output) $($claude.cost)" | Should -Be '1500 15 0.3'
        "$($claude.runsWithoutTokens) $($claude.runsWithoutCost)" | Should -Be '1 1'
        $codex.cost | Should -BeNullOrEmpty
        $grok.tokens.input | Should -BeNullOrEmpty
        $grok.medianSeconds | Should -BeNullOrEmpty
        "$($result.data.total.runs) $($result.data.total.runsWithoutTokens) $($result.data.total.runsWithoutCost)" | Should -Be '5 2 3'
        $text = Get-Human $result
        $text | Should -Match 'Cost     \$0\.30 \(1 run did not report this\)'
        $text | Should -Match '(?s)Codex\n.*?70 in, 21 out\n  Cost     not reported'
        $text | Should -Match '(?s)Grok[^\n]*\n  Runs     0 answered, 1 failed\n  Tokens   not reported\n  Cost     not reported'
        $text | Should -Match 'All agents'
        [regex]::Matches($text,'started with ShellWave').Count | Should -Be 1
    }

    It 'keeps a reported zero apart from a missing number' {
        Add-TestRun -In 0 -Out 0 -Cost 0
        $text = Get-Human (Invoke-SwTestCommand -Words 'usage')
        $text | Should -Match '0 in, 0 out'
        $text | Should -Match 'Cost     \$0\.00'
        $text | Should -Not -Match 'not reported|All agents'
    }

    It 'refuses <words>' -TestCases @(@{words=@('history','--days','0')},@{words=@('history','show')},@{words=@('usage','x')},@{words=@('usage','--yes')}) {
        param($words)
        (Invoke-SwTestCommand -Words $words).exitCode | Should -Be 2
    }
}
