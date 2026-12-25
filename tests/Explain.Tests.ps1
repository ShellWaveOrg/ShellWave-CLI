Describe 'Explain command' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        Enter-SwFixture
        function Get-Seen { param([string]$Agent='claude') [IO.File]::ReadAllText("$env:SWFAKE_LOG\$Agent.prompt.txt") }
    }
    AfterAll { Exit-SwFixture }
    BeforeEach { Remove-Item "$env:SWFAKE_LOG\*" }
    AfterEach { $env:SWFAKE_MODE = $env:SWFAKE_TEXT = $null }

    It 'sends the text as material, without tools or a project' {
        $result = Invoke-SwTestCommand -Words 'explain','error','MSB1003','--agent','claude'
        $result.exitCode | Should -Be 0
        $result.command | Should -Be explain
        $result.changed | Should -BeFalse
        $result.data.text | Should -BeExactly 'Answer from claude'
        $result.data.access | Should -Be text
        $result.data.redactions | Should -Be 0
        $result.message | Should -Match 'removed before sending: 0\.'
        $seen = Get-Seen
        $seen | Should -Match 'What happened\nMost likely cause\nWhat to try'
        $seen | Should -Match 'changes the system'
        $seen | Should -Match '(?s)<shellwave-error>\nerror MSB1003\n</shellwave-error>'
        [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.args.txt") | Should -Match '--tools\n\n'
        [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.cwd.txt") | Should -Not -Be $work
    }

    It 'treats words as a note when a file or a pipe supplies the log' {
        [IO.File]::WriteAllText("$work\build.log","$([char]27)[31mfile body$([char]27)[0m")
        $null = Invoke-SwTestCommand -Words 'explain','started','today','--file','build.log' -Piped 'piped body'
        $seen = Get-Seen
        $seen | Should -Match 'The person adds: started today'
        $seen | Should -Match '(?s)<shellwave-file>\nfile body\n</shellwave-file>.*<shellwave-input>\npiped body\n</shellwave-input>'
        $seen | Should -Not -Match 'shellwave-error'
    }

    It 'removes secrets everywhere before sending and counts them' {
        [IO.File]::WriteAllText("$work\secret.log","start`npassword=FILESECRET1`nend")
        $result = Invoke-SwTestCommand -Words 'explain','why','secret=WORDSECRET1','--file','secret.log' -Piped 'Authorization: Bearer PIPESECRET1'
        $result.data.redactions | Should -Be 3
        $result.message | Should -Match 'removed before sending: 3\.'
        Get-Seen | Should -Not -Match 'SECRET1'
        Get-Seen | Should -Match 'start\npassword=\[removed-by-shellwave\]\nend'
    }

    It 'removes <name>' -TestCases @(
        @{name='an OpenAI style key';text='key sk-proj-abcDEF0123456789abcd used';keep='key * used'}
        @{name='a GitHub token';text='ghp_abcdefghijklmnopqrstuvwxyz0123456789';keep='*'}
        @{name='a fine-grained GitHub token';text='x github_pat_11ABCDEFG0abcdefghij_xyz y';keep='x * y'}
        @{name='an AWS key';text='id AKIAIOSFODNN7EXAMPLE';keep='id *'}
        @{name='a Slack token';text='xoxb-123456789012-abcdef';keep='*'}
        @{name='a JWT';text='got eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abc-DEF_123 end';keep='got * end'}
        @{name='a bearer value';text='sent bearer abc123def456 ok';keep='sent bearer * ok'}
        @{name='an authorization header';text="Authorization: Basic dXNlcjpwYXNz`nnext";keep="Authorization: *`nnext"}
        @{name='a header inside a command';text='curl -H "Authorization: token abc" https://example.com';keep='curl -H "Authorization: *" https://example.com'}
        @{name='a JSON header';text='{"Authorization":"Bearer abc","a":1}';keep='{"Authorization":"*","a":1}'}
        @{name='a cookie';text="Set-Cookie: sid=abc; Path=/`nnext";keep="Set-Cookie: *`nnext"}
        @{name='quoted values in a cookie';text="Cookie: sid=""a b""; other=c`nnext";keep="Cookie: *`nnext"}
        @{name='a Digest header';text="GET ""/x"" 401 Proxy-Authorization: Digest username=""bob"", response=""abc""`nnext";keep="GET ""/x"" 401 Proxy-Authorization: *`nnext"}
        @{name='quotes inside a quoted header';text='curl -H ''Cookie: sid="a"; b=c'' https://example.com';keep='curl -H ''Cookie: *'' https://example.com'}
        @{name='escaped quotes in a header';text='curl -H "Cookie: sid=\"a\"; b=c" -v';keep='curl -H "Cookie: *" -v'}
        @{name='escaped quotes in JSON';text='{"Cookie":"sid=\"a\"; b=c","x":1}';keep='{"Cookie":"*","x":1}'}
        @{name='a header in escaped JSON';text='{\"Cookie\":\"sid=\\\"a\\\"; b\",\"x\":1}';keep='{\"Cookie\":\"*\",\"x\":1}'}
        @{name='a header inside a JSON message';text='{"msg":"sent Cookie: sid=a; b=c","status":500}';keep='{"msg":"sent Cookie: *","status":500}'}
        @{name='a header set by name';text='$headers["Authorization"] = "Basic aW52"';keep='$headers["Authorization"] = "*"'}
        @{name='a header set by name in single quotes';text="h['Cookie']='sid=a; b=c' # x";keep="h['Cookie']='*' # x"}
        @{name='a header added as two values';text='$h.Add("Authorization", "Basic aW52ZW50ZWQ=")';keep='$h.Add("Authorization", "*")'}
        @{name='a password set by name';text='$c["Password"] = "two words"; $x';keep='$c["Password"] = *; $x'}
        @{name='a key set by name';text='os.environ["API_KEY"] = "abc"';keep='os.environ["API_KEY"] = *'}
        @{name='a password added as two values';text="d.Add('password', 'abc')";keep="d.Add('password', *)"}
        @{name='a token set by name';text='$env["GITHUB_TOKEN"] = "abc12345"';keep='$env["GITHUB_TOKEN"] = "*"'}
        @{name='an added value';text='$c["Password" ] += "x"; $h.Add("Password" , "y")';keep='$c["Password" ] += *; $h.Add("Password" , *)'}
        @{name='a Go header';text='r.headers["Cookie"] := "sid=a; b=c"';keep='r.headers["Cookie"] := "*"'}
        @{name='a value with a string prefix';text='os.environ["DB_PASSWORD"] = f"a b"';keep='os.environ["DB_PASSWORD"] = f*'}
        @{name='a header with a string prefix';text="h['Cookie'] = f'sid=a' # x";keep="h['Cookie'] = f'*' # x"}
        @{name='a header after another';text='["Cookie", "sid=a"], 1';keep='["Cookie", "*"], 1'}
        @{name='a connection string';text='Server=db;User Id=sa;Pwd=p@ss,1;Timeout=5';keep='Server=db;User Id=sa;Pwd=*;Timeout=5'}
        @{name='an environment line';text='DB_PASSWORD=hunter2';keep='DB_PASSWORD=*'}
        @{name='a JSON value';text='{"password": "a \"b\" c", "x": 1}';keep='{"password": *, "x": 1}'}
        @{name='escaped JSON';text='{\"client_secret\":\"abc\",\"x\":1}';keep='{\"client_secret\":*,\"x\":1}'}
        @{name='an unclosed quote';text='password="abc def';keep='password=* def'}
        @{name='an API key';text="api key: abc`nX-Api-Key: def";keep="api key: *`nX-Api-Key: *"}
        @{name='an AWS secret';text='aws_secret_access_key = abc/def+1';keep='aws_secret_access_key = *'}
        @{name='an XML value';text='<password>abc</password> x';keep='<password>* x'}
        @{name='a PowerShell parameter';text='Connect-Thing -Password hunter2 -Name x';keep='Connect-Thing -Password * -Name x'}
        @{name='a secure string';text="ConvertTo-SecureString 'a b' -AsPlainText";keep='ConvertTo-SecureString * -AsPlainText'}
        @{name='a token setting';text='GITHUB_TOKEN=abc12345';keep='GITHUB_TOKEN=*'}
        @{name='credentials in a URL';text='clone https://me:p%40ss@example.com/x.git';keep='clone https://*@example.com/x.git'}
        @{name='a signed URL';text='https://a.example/x?sv=1&sig=ab%2Fc&se=2';keep='https://a.example/x?sv=1&sig=*&se=2'}
        @{name='a private key';text="a`n-----BEGIN RSA PRIVATE KEY-----`nMIIabc`n-----END RSA PRIVATE KEY-----`nb";keep="a`n*`nb"}
        @{name='an unfinished private key';text="-----BEGIN PRIVATE KEY-----`n$('A' * 64)`n$('B' * 64)`nnext line";keep="*`nnext line"}
    ) {
        param($text,$keep)
        $part = Get-SwExplainPart -Text $text
        $part.text | Should -BeExactly $keep.Replace('*',$script:SwRedactionMark)
        $part.redactions | Should -Be ([regex]::Matches($keep,'\*').Count)
        (Get-SwExplainPart -Text $part.text).text | Should -BeExactly $part.text
    }

    It 'keeps useful text: <text>' -TestCases @(
        @{text='SyntaxError: Unexpected token: StringLiteral'}
        @{text="Unexpected token '}' in expression or statement."}
        @{text='Error: secret "db" not found'}
        @{text='SecretNotFoundException: the vault is empty'}
        @{text='WWW-Authenticate: Bearer realm="x"'}
        @{text='git clone ssh://git@github.com/a/b'}
        @{text='GET http://localhost:3000/@vite/client 404'}
        @{text='Login failed for user ''sa''. password=""'}
        @{text='Tests pass: 12, fail: 1'}
        @{text='error: invalid header ''Cookie'', at line 5 column 3 in C:\app\x.js'}
        @{text='Missing header "Authorization", check your proxy settings'}
        @{text='Expected ] after "cookie"], got ;'}
        @{text='Connect-Thing -Password $password'}
    ) {
        param($text)
        $part = Get-SwExplainPart -Text $text
        $part.text | Should -BeExactly $text
        $part.redactions | Should -Be 0
    }

    It 'finds a secret split by terminal colors' {
        (Get-SwExplainPart -Text "pass$([char]27)[31mword=hunter2").text | Should -BeExactly 'password=[removed-by-shellwave]'
    }

    It 'handles many unfinished private keys quickly' {
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $part = Get-SwExplainPart -Text ("-----BEGIN PRIVATE KEY-----`nabc`n" * 20000)
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 20
        $part.text | Should -Not -Match 'BEGIN'
    }

    It 'keeps the end of a large <kind> file that is still being written' -TestCases @(
        @{kind='UTF-8';encoding='utf-8'},@{kind='UTF-16';encoding='utf-16'}
    ) {
        param($encoding)
        $path = "$work\large.log"
        $line = "caf$([char]0xE9) $([char]0x2603) step`n"
        $writer = [IO.StreamWriter]::new($path,$false,[Text.Encoding]::GetEncoding($encoding))
        try {
            $writer.Write("FIRST`n" + ($line * 160000) + 'x password=hunter2 LAST')
            $writer.Flush()
            $result = Invoke-SwTestCommand -Words 'explain','--file','large.log'
        } finally { $writer.Dispose() }
        $result.exitCode | Should -Be 0 -Because $result.message
        $result.data.truncated | Should -BeTrue
        $result.message | Should -Match 'Only the last 64 KB'
        $seen = Get-Seen
        $seen.Length | Should -BeLessThan 68000
        $seen | Should -Match "<shellwave-file>\n$line"
        $seen | Should -Match 'LAST\n</shellwave-file>'
        $seen | Should -Match 'Only the end of the log'
        $seen | Should -Not -MatchExactly 'FIRST|hunter2'
    }

    It 'caps multibyte logs at 64 KiB of UTF-8 and preserves whole characters' {
        $glyph = [char]::ConvertFromUtf32(0x1F30A)
        $part = Get-SwExplainPart -Text (($glyph * 20000) + 'end')
        $part.cut | Should -BeTrue
        [Text.Encoding]::UTF8.GetByteCount($part.text) | Should -Be 65535
        $part.text.StartsWith($glyph) | Should -BeTrue
        $part.text.EndsWith('end') | Should -BeTrue
    }

    It 'starts on a whole character at every cut' {
        $path = "$work\cut.log"
        foreach ($name in 'utf-8','utf-16','utf-16BE') {
            $encoding = [Text.Encoding]::GetEncoding($name)
            [IO.File]::WriteAllText($path,("$([char]0x2603)$([char]0xE9)" * 20),$encoding)
            foreach ($limit in 20..32) {
                Read-SwTextFile -Path $path -Base $work -Tail -Limit $limit | Should -Match "\A[$([char]0x2603)$([char]0xE9)]+\z"
            }
        }
        { Read-SwTextFile -Path $path -Base $work -Limit 20 } | Should -Throw '2: *larger*'
        [IO.File]::WriteAllText($path,'')
        Read-SwTextFile -Path $path -Base $work -Tail | Should -BeNullOrEmpty
    }

    It 'plans without reading or sending anything' {
        $result = Invoke-SwTestCommand -Words 'explain','boom','--what-if'
        $result.exitCode | Should -Be 0
        $result.data.status | Should -Be planned
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'refuses <words>' -TestCases @(
        @{words=@('explain')},@{words=@('explain','x','--quiet')},@{words=@('explain','x','--cwd','.')},@{words=@('explain','x','--edit')}
        @{words=@('explain','--file','none.log')},@{words=@('explain','--file','binary.log')},@{words=@('shell-init','x')},@{words=@('shell-init','--quiet')}
    ) {
        param($words)
        [IO.File]::WriteAllBytes("$work\binary.log",[byte[]](65,0,1))
        $result = Invoke-SwTestCommand -Words $words
        $result.exitCode | Should -Be 2 -Because $result.message
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'reports a failed agent without native text' {
        $env:SWFAKE_MODE = 'auth'
        $result = Invoke-SwTestCommand -Words 'explain','password=hunter2'
        $result.exitCode | Should -Be 1
        $result.data.redactions | Should -Be 1
        ConvertTo-Json $result -Depth 5 | Should -Not -Match 'example\.com|hunter2'
    }

    It 'keeps the error and the answer out of the log' {
        $env:SWFAKE_TEXT = 'PRIVATE_ANSWER'
        $null = Invoke-SwTestCommand -Words 'explain','PRIVATE_ERROR'
        Get-ChildItem "$env:LOCALAPPDATA\ShellWave\cli\logs" -File | Get-Content -Raw | Should -Not -Match 'PRIVATE'
    }
}

Describe 'Profile script' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        Enter-SwFixture
        $text = (Invoke-SwTestCommand -Words 'shell-init').data.text
        $path = "$work\shell-init.ps1"
        [IO.File]::WriteAllText($path,$text)
        # A stand-in for the installed CLI. It records its words and input, so no test reaches a real one.
        $null = [IO.Directory]::CreateDirectory("$work\my cli\src")
        [IO.File]::WriteAllText("$work\my cli\shellwave.cmd","@echo wrong way`r`n@exit /b 9`r`n")
        [IO.File]::WriteAllText("$work\my cli\src\Entry.ps1",'
            $utf8 = [Text.UTF8Encoding]::new($false)
            [Console]::OutputEncoding = $utf8
            [IO.File]::WriteAllText("$env:SWFAKE_LOG\shellwave.args.txt",($args -join "`n"),$utf8)
            $bytes = [IO.MemoryStream]::new()
            # Other tests give no input, and on a build server that input may never close.
            if ($args[0] -in "compare","explain") { [Console]::OpenStandardInput().CopyTo($bytes) }
            [IO.File]::WriteAllBytes("$env:SWFAKE_LOG\shellwave.prompt.txt",$bytes.ToArray())
            "caf$([char]0xE9)"
            if ($args -contains "bad") { exit 3 }')
        $env:PATH = "$work\my cli;$env:PATH"
        $env:SHELLWAVE_PS = "$PSHOME\powershell.exe"
        if ($PSVersionTable.PSVersion.Major -ge 7) { $env:SHELLWAVE_PS = "$PSHOME\pwsh.exe" }
        function Get-Sent { param([string]$Kind='args') [IO.File]::ReadAllText("$env:SWFAKE_LOG\shellwave.$Kind.txt") }
        # Tests must see only what a user's strict profile would see.
        $runner = [powershell]::Create()
        # Typed commands enter the history, so errors know which one they came from.
        $typing = [Management.Automation.PSInvocationSettings]::new()
        $typing.AddToHistory = $true
        function Invoke-InShell {
            param([string]$Script)
            $runner.Commands.Clear()
            $runner.Streams.ClearStreams()
            $result = $runner.AddScript($Script).Invoke($null,$typing)
            if ($runner.Streams.Error.Count) { throw "$($runner.Streams.Error[0])" }
            return $result
        }
        function Get-Completion {
            param([string]$Line,[int]$At=$Line.Length)
            @(Invoke-InShell "(TabExpansion2 -inputScript '$($Line.Replace("'","''"))' -cursorColumn $At).CompletionMatches | ForEach-Object CompletionText")
        }
        $null = Invoke-InShell "Set-StrictMode -Version Latest; . '$path'; . '$path'; [IO.File]::ReadAllText('$path') | Invoke-Expression"
        $null = [IO.Directory]::CreateDirectory("$env:LOCALAPPDATA\ShellWave\cli\prompts")
        foreach ($name in 'fix-tests.md','plan.md','bad;name.md','other.txt') { [IO.File]::WriteAllText("$env:LOCALAPPDATA\ShellWave\cli\prompts\$name",'x') }
    }
    AfterAll {
        $runner.Dispose()
        Exit-SwFixture
    }

    It 'parses, stays ASCII and holds no user path' {
        $problems = $null
        $null = [Management.Automation.Language.Parser]::ParseInput($text,[ref]$null,[ref]$problems)
        $problems | Should -BeNullOrEmpty
        $text | Should -Not -Match '[^\x0a\x20-\x7e]'
        $text | Should -Not -Match '[A-Za-z]:\\|<(options|values|words)>'
        $text.Contains($env:USERNAME) | Should -BeFalse
    }

    It 'completes <line>' -TestCases @(
        @{line='shellwave ex';expected='explain','export'}
        @{line='cd x; shellwave.cmd shell';expected=@('shell-init')}
        @{line='shellwave --json us';expected=@('usage')}
        @{line='shellwave --log-level debug us';expected=@('usage')}
        @{line='shellwave session st';expected='start','stop'}
        @{line='shellwave session start g';expected='goose','grok'}
        @{line='shellwave auth login ';expected='claude','codex','goose','grok','hermes','opencode'}
        @{line='shellwave prompt ';expected='list','remove','save','show'}
        @{line='shellwave prompt show ';expected='fix-tests','plan'}
        @{line='shellwave ask "why not" --prompt p';expected=@('plan')}
        @{line='shellwave ask hi --agent c';expected='claude','codex'}
        @{line='shellwave compare hi --agents claude,co';expected=@('codex')}
        @{line='shellwave install desktop c';expected=@('connect')}
        @{line='shellwave config set provider w';expected=@('winget')}
        @{line='shellwave ask --a';expected='--agent','--ascii'}
        @{line='shellwave ask --agent codex --a';expected=@('--ascii')}
        @{line='shellwave review --st';expected=@('--staged')}
        @{line='shellwave --j';expected=@('--json')}
    ) {
        param($line,$expected)
        (Get-Completion $line | Sort-Object) -join ' ' | Should -BeExactly (($expected | Sort-Object) -join ' ')
    }

    It 'offers options after a space and completes in the middle of a line' {
        Get-Completion 'shellwave review ' | Should -Contain '--base'
        Get-Completion 'shellwave review ' | Should -Not -Contain '--quiet'
        Get-Completion 'shellwave rev --json' -At 13 | Should -Be 'review'
    }

    It 'leaves paths to PowerShell' {
        [IO.File]::WriteAllText("$work\trace.log",'x')
        $found = Invoke-InShell "Set-Location -LiteralPath '$work'; (TabExpansion2 'shellwave explain --file tr' 27).CompletionMatches | ForEach-Object CompletionText"
        "$found" | Should -Match 'trace\.log'
        Get-Completion 'shellwave ask -- --js' | Should -Not -Contain '--json'
    }

    It 'offers only words the parser accepts' {
        $table = Get-SwCompletionTable
        foreach ($name in (Get-SwCommandSpec).Keys) { $table.options.Contains($name) | Should -BeTrue }
        $known = @($table.values.Keys)
        foreach ($command in $table.options.Keys) {
            foreach ($word in $table.options[$command] -split ' ') {
                $problem = ''
                # Only an option that takes a value complains about a missing one.
                try { $null = ConvertFrom-SwArguments -Arguments 'version',$word } catch { $problem = $_.Exception.Message }
                $problem | Should -Not -Match 'Unknown option'
                ($problem -match 'Missing value') | Should -Be ($word -in $known) -Because $word
            }
        }
        foreach ($line in 'config set logLevel debug','config set ascii true','auth logout hermes --yes','session start goose','install desktop connect') {
            { ConvertFrom-SwArguments -Arguments ($line -split ' ') } | Should -Not -Throw
        }
    }

    It 'passes text on unchanged without Command Prompt' {
        $texts = 'why does "a & echo INJECTED" | b > c fail at 100% %OS%?',"first ""line""`nsecond",'"both sides"','ends "here"','C:\some folder\','a\"b \\"c','caret ^ and !bang!'
        foreach ($text in $texts) {
            $out = Invoke-InShell "`$LASTEXITCODE = 7; shellwave ask '$text' --agent codex; `$?; `$LASTEXITCODE"
            # Windows PowerShell needs one leading space for some quoted text.
            $seen = (Get-Sent) -replace '\Aask\n ',"ask`n"
            $seen | Should -BeExactly "ask`n$text`n--agent`ncodex"
            $out | Should -Be "caf$([char]0xE9)",$true,0
        }
    }

    It 'keeps --, lists, piped text and failures' {
        $null = Invoke-InShell '1 | Out-Null; $o = "--json","x"; shellwave ask -- "- why" --edit; shellwave ask @o "y"'
        Get-Sent | Should -BeExactly "ask`n--json`nx`ny"
        $null = Invoke-InShell '$text = "a"; $text | shellwave ask -- "- why" --edit'
        Get-Sent | Should -BeExactly "ask`n--`n- why`n--edit"
        $null = Invoke-InShell '"caf$([char]0xE9)","two" | shellwave compare "x" --agents claude,codex'
        Get-Sent | Should -BeExactly "compare`nx`n--agents`nclaude`ncodex"
        Get-Sent prompt | Should -BeExactly "caf$([char]0xE9)`r`ntwo`r`n"
        $out = Invoke-InShell '$Error.Clear(); $null = shellwave ask bad; $?; $LASTEXITCODE; $Error.Count'
        $out | Should -Be $false,3,0
        $null = Invoke-InShell 'shellwave'
        Get-Sent | Should -BeNullOrEmpty
    }

    It 'keeps -- wherever it is in the statement' {
        foreach ($case in @(
            @('shellwave ask --agent codex `<n>  -- why --edit',"ask`n--agent`ncodex`n--`nwhy`n--edit"),
            @('if ($true) { foreach ($i in 1) { $null = 5; shellwave ask `<n> `<n> -- "$(1 + 1)" -v } }',"ask`n--`n2`n-v"),
            @('$l = "a","b"; $null = "x" |<n> shellwave ask @l -- c',"ask`na`nb`n--`nc"),
            @('$l = "a","b"; shellwave ask -- @l',"ask`n--`na`nb"),
            @('$null = shellwave ask x -- "a -- b"; $null = 1 # -- y',"ask`nx`n--`na -- b")
        )) {
            foreach ($break in "`n","`r`n") {
                $null = Invoke-InShell $case[0].Replace('<n>',$break)
                Get-Sent | Should -BeExactly $case[1]
            }
        }
        Remove-Item "$env:SWFAKE_LOG\*"
        { Invoke-InShell '$l = "a","b"; shellwave ask @l -- @l' } | Should -Throw '*cannot tell which words follow --*'
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'refuses a word PowerShell takes for itself: <line>' -TestCases @(
        @{line='shellwave -v';word='-v'}
        @{line='shellwave ask why does git commit -v fail';word='-v'}
        @{line='shellwave ask a -i b';word='-i'}
        @{line='shellwave ask why -v -- --edit -v';word='-v'}
        @{line='shellwave ask why does ''-v'' differ from -v';word='-v'}
        @{line='shellwave ask docker run -Debug x';word='-Debug'}
        @{line='function Send-On { shellwave @args }; Send-On ask why -v';word='-Verbose'}
        @{line='$null = $Error.Add((New-Object Management.Automation.RuntimeException x)); explain-last -v';word='-Verbose'}
        @{line='shellwave ask a -ErrorAction Continue';word='-ErrorAction'}
    ) {
        param($line,$word)
        Remove-Item "$env:SWFAKE_LOG\*"
        $typed = $line
        { Invoke-InShell $typed } | Should -Throw "PowerShell takes $word as its own option*"
        Invoke-InShell '$LASTEXITCODE' | Should -Be 2
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'leaves other words with one dash to ShellWave' {
        $null = Invoke-InShell '$PSDefaultParameterValues = @{"*:ErrorAction"="Continue"}; try { shellwave ask -x -name:value "-v" } finally { $PSDefaultParameterValues = @{} }'
        Get-Sent | Should -BeExactly "ask`n-x`n-name`nvalue`n-v"
        $null = Invoke-InShell '$PSDefaultParameterValues = @{"*:ErrorAction"="Continue"}; $l = "a","b"; try { shellwave ask @l } finally { $PSDefaultParameterValues = @{} }'
        Get-Sent | Should -BeExactly "ask`na`nb"
        $null = Invoke-InShell "shellwave ask why $([char]0x2013)bar $([char]0x2014)baz"
        Get-Sent | Should -BeExactly "ask`nwhy`n$([char]0x2013)bar`n$([char]0x2014)baz"
    }

    It 'finds a Scoop install, and works through shellwave.cmd or fails clearly when the files are gone' {
        $path = $env:PATH
        try {
            $null = [IO.Directory]::CreateDirectory("$work\scoop\shims")
            [IO.File]::WriteAllText("$work\scoop\shims\shellwave.cmd","@echo wrong way`r`n@exit /b 9`r`n")
            $env:PATH = "$work\scoop\shims;$env:SystemRoot\System32"
            Invoke-InShell 'shellwave version; $LASTEXITCODE' | Should -Be 'wrong way',9
            Copy-Item -LiteralPath "$work\my cli" -Destination "$work\scoop\apps\shellwave-cli\current" -Recurse
            $null = Invoke-InShell 'shellwave version'
            Get-Sent | Should -BeExactly version
            $env:PATH = "$env:SystemRoot\System32"
            { Invoke-InShell 'shellwave version' } | Should -Throw '*shellwave.cmd*'
        } finally { $env:PATH = $path }
    }

    It 'sends the last error as UTF-8 and keeps the encoding setting' {
        $snow = [string][char]0x2603
        $null = Invoke-InShell "`$global:OutputEncoding = [Text.Encoding]::ASCII; `$Error.Clear(); function Test-Broken { Write-Error 'broken $snow thing' -Category InvalidData -ErrorAction SilentlyContinue }"
        $runner.Commands.Clear()
        $null = $runner.AddScript("Test-Broken # $snow").Invoke($null,$typing)
        $out = Invoke-InShell '$null = explain-last --agent codex; $OutputEncoding.WebName'
        $out | Should -Be 'us-ascii'
        $seen = Get-Sent prompt
        $seen | Should -Match "Error: broken $snow thing"
        $seen | Should -Match 'Category: InvalidData'
        $seen | Should -Match 'Position: At line:'
        $seen | Should -Match 'Script stack trace:\r?\nat Test-Broken'
        $seen | Should -Match "Command line: Test-Broken # $snow\s*\z"
        $runner.Streams.Warning | Should -BeNullOrEmpty
        Get-Sent | Should -BeExactly "explain`n--agent`ncodex"
        # A program that fails later leaves no error, so its command line must not be sent with the old one.
        $null = Invoke-InShell 'cmd /c "exit 3"'
        $null = Invoke-InShell 'explain-last'
        Get-Sent prompt | Should -Match "Command line: Test-Broken # $snow\s*\z"
        "$($runner.Streams.Warning)" | Should -Match 'not from your latest command'
    }

    It 'names the command of an error Windows PowerShell does not number' {
        $null = Invoke-InShell '$Error.Clear()'
        $runner.Commands.Clear()
        try { $null = $runner.AddScript('[int]::Parse("zz")').Invoke($null,$typing) } catch { $null = $_ }
        $null = Invoke-InShell 'explain-last'
        Get-Sent prompt | Should -Match 'Command line: \[int\]::Parse\("zz"\)\s*\z'
        $runner.Streams.Warning | Should -BeNullOrEmpty
        $null = Invoke-InShell 'cmd /c "exit 3"'
        $null = Invoke-InShell 'explain-last'
        "$($runner.Streams.Warning)" | Should -Match 'not from your latest command'
        # Text that only mentions the failed command is another command.
        $null = Invoke-InShell 'cmd /c "echo [int]::Parse("zz") & exit 3"'
        $null = Invoke-InShell 'explain-last'
        Get-Sent prompt | Should -Not -Match 'exit 3'
        "$($runner.Streams.Warning)" | Should -Match 'not from your latest command'
    }

    It 'explains errors stored as exceptions and says when there is none' {
        $null = Invoke-InShell '$Error.Clear(); try { Invoke-Expression "if (" } catch { $null = $_ }; $null = $Error.Add((New-Object Management.Automation.RuntimeException "stored one")); $Error.RemoveAt(0); $null = explain-last'
        Get-Sent prompt | Should -Match 'Error: stored one'
        Get-Sent prompt | Should -Not -Match 'Command line:'
        Remove-Item "$env:SWFAKE_LOG\*"
        $null = Invoke-InShell '$Error.Clear(); explain-last'
        "$($runner.Streams.Warning)" | Should -Match 'no PowerShell error'
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }
}
