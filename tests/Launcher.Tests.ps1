BeforeAll {
    $root = Split-Path $PSScriptRoot
    . "$root/src/Commands.ps1"
    . "$root/src/Arguments.ps1"
    . "$root/src/Cards.ps1"
}
Describe 'Launcher arguments' {
    It 'preserves implicit defaults for integration and Server Core' {
        $parsed = ConvertFrom-SwArguments -Arguments @()
        $parsed.Command | Should -Be ''
        $parsed.Options.Count | Should -Be 0
        (ConvertFrom-SwArguments -Arguments install).Operands | Should -BeNullOrEmpty
    }
    It 'accepts interleaved options' {
        $parsed = ConvertFrom-SwArguments -Arguments @(
            '--json','Install','--no-color','Desktop','--quiet','CONNECT','--manifest','Mixed Case.json',
            '--log-level','DEBUG','--scope','machine','--provider','DIRECT','--yes','--what-if','--ascii')
        $parsed.Command | Should -BeExactly 'install'
        $parsed.Operands | Should -Be @('desktop','connect')
        foreach ($key in 'Json','NoColor','Quiet','Yes','WhatIf','Ascii') {
            $parsed.Options[$key] | Should -BeTrue
        }
        $parsed.Options.LogLevel | Should -BeExactly 'debug'
        $parsed.Options.Provider | Should -BeExactly 'direct'
        $parsed.Options.Scope | Should -BeExactly 'Machine'
        $parsed.Options.Manifest | Should -BeExactly 'Mixed Case.json'
    }
    It 'preserves paths and config values' {
        (ConvertFrom-SwArguments -Arguments @('apply','A B.json')).Operands[0] | Should -BeExactly 'A B.json'
        (ConvertFrom-SwArguments -Arguments @('apply','--manifest','x')).Options.Manifest | Should -Be x
        (ConvertFrom-SwArguments -Arguments @('config','SET','noColor','TRUE')).Operands | Should -BeExactly @('set','noColor','TRUE')
    }
    It 'reads <line> as <words>' -ForEach @(
        @{line='--help';words='help'},@{line='-h';words='help'},@{line='-?';words='help'},@{line='/?';words='help'}
        @{line='ask --help';words='help ask'},@{line='session start -h';words='help session'},@{line='doctor --json --help';words='help doctor'}
        @{line='--version';words='version'}
    ) {
        $parsed = ConvertFrom-SwArguments -Arguments $line.Split(' ')
        (@($parsed.Command) + $parsed.Operands) -join ' ' | Should -Be $words
        [bool]$parsed.Options.Json | Should -Be ($line -match '--json')
    }
    It 'still rejects an unknown command before a request for help' {
        { ConvertFrom-SwArguments -Arguments 'bogus','--help' } | Should -Throw '2:*'
    }
    It 'keeps help words inside a question' {
        { ConvertFrom-SwArguments -Arguments 'ask','why','-h' } | Should -Throw '2:*'
        (ConvertFrom-SwArguments -Arguments 'ask','--','--help').Operands | Should -Be '--help'
    }
    It 'rejects bad arity, options and names' {
        foreach ($line in 'invalid','doctor x','version extra','apply','apply x y','apply x --manifest y',
            'config','config get','config set key','config list extra','config delete key',
            'update desktop DESKTOP','install unknown','uninstall connect desktop connect',
            'stats --bad','--scope','--scope all','--provider --yes','--log-level trace','--provider other') {
            { ConvertFrom-SwArguments -Arguments $line.Split(' ') } | Should -Throw '2:*'
        }
    }
}

Describe 'Launcher help and option names' {
    It 'names an option the way it is typed' {
        { ConvertFrom-SwArguments -Arguments ask,x,--device-auth } | Should -Throw '2: --device-auth is not available*'
        { ConvertFrom-SwArguments -Arguments ask,x,--request-id,a } | Should -Throw '2: --request-id is not available*'
    }
    It 'shows optional parts and the options shared by the agent commands' {
        $help = @(Get-SwCommandHelp)
        $help -join "`n" | Should -Match 'compare TEXT \[--agents AGENT,AGENT\]'
        foreach ($word in '--cwd PATH','--timeout SECONDS','--no-input','ask -- "') { $help -join "`n" | Should -Match ([regex]::Escape($word)) }
    }
}

Describe 'Launcher managed command grammar' {
    It 'normalizes actions and agents while preserving paths and provider IDs' {
        foreach ($agent in 'Claude','Codex','Grok','OpenCode','Hermes','Goose') {
            $parsed = ConvertFrom-SwArguments -Arguments @('AUTH','status',$agent,'--json')
            $parsed.Operands | Should -BeExactly @('status',$agent.ToLowerInvariant())
        }
        $parsed = ConvertFrom-SwArguments -Arguments @('--backend','HERDR','Session','--json','START',
            '--cwd','C:\Example Project','Codex','--conversation','Run_123-A','--request-id','Build_1')
        $parsed.Command | Should -BeExactly 'session'
        $parsed.Operands | Should -BeExactly @('start','codex')
        $parsed.Options.Backend | Should -BeExactly 'herdr'
        $parsed.Options.Cwd | Should -BeExactly 'C:\Example Project'
        $parsed.Options.Conversation | Should -BeExactly 'Run_123-A'
        $parsed.Options.RequestId | Should -BeExactly 'Build_1'
    }
    It 'accepts supported commands, explicit confirmations and noninteractive previews' {
        foreach ($line in 'session list --json','auth list --quiet','session attach 123456ABCDEF --json',
            'session resume 123456abcdef --conversation Conv-ID --backend foreground',
            'session start grok --what-if --backend foreground --json','session stop 123456abcdef --yes',
            'session forget 123456abcdef --whatif','auth login codex --device-auth',
            '--device-auth auth login grok --what-if --json','auth logout claude --yes',
            'auth logout codex --what-if --quiet','auth login goose --ascii --no-color --log-level debug',
            'auth status goose --check --json','--check auth status goose --what-if') {
            { ConvertFrom-SwArguments -Arguments $line.Split(' ') } | Should -Not -Throw
        }
        (ConvertFrom-SwArguments -Arguments session,attach,123456ABCDEF).Operands[1] | Should -BeExactly '123456abcdef'
    }
    It 'rejects package and configuration options anywhere on either command' {
        foreach ($command in 'session','auth') {
            foreach ($option in '--scope Machine','--manifest data.json','--provider auto') {
                foreach ($line in "$option $command list","$command $option list","$command list $option") {
                    { ConvertFrom-SwArguments -Arguments $line.Split(' ') } | Should -Throw '2:*'
                }
            }
        }
    }
    It 'rejects wrong arity, unknown agents, malformed local IDs and credential inputs' {
        foreach ($line in 'auth','session','auth list codex','auth login','auth status codex extra',
            'session list codex','session start','session start herdr','auth login unknown','auth start codex',
            'session login codex','session resume 123456abcdef extra','session attach 123456abcdeg',
            'session attach 123456abcde','session stop 123456abcdef0 --yes','auth login codex --token value',
            'auth login codex --password=value','auth login codex value','session start codex --api-key value') {
            { ConvertFrom-SwArguments -Arguments $line.Split(' ') } | Should -Throw '2:*'
        }
    }
    It 'rejects action-specific flags outside their intended use and missing consent' {
        foreach ($line in 'auth login claude --device-auth','auth status codex --device-auth',
            'auth list --device-auth','session start codex --device-auth','auth login grok --cwd .',
            'auth login goose --check','auth status codex --check','version --check','session list --check',
            'session attach 123456abcdef --backend auto','session list --conversation abc',
            'session resume 123456abcdef --cwd .','session resume 123456abcdef --request-id x',
            'session start codex --yes','auth list --yes','auth logout codex','session stop 123456abcdef',
            'session forget 123456abcdef','auth login grok --json','auth logout codex --yes --quiet',
            'session start codex --backend foreground --quiet','version --request-id a','status --device-auth') {
            { ConvertFrom-SwArguments -Arguments $line.Split(' ') } | Should -Throw '2:*'
        }
    }
    It 'rejects duplicate, missing and invalid option values' {
        foreach ($line in 'auth list --json --JSON','--what-if session list --whatif',
            'auth login codex --device-auth --device-auth','auth logout grok --yes --yes',
            'session start codex --backend auto --BACKEND herdr','session start codex --cwd a --cwd a',
            'session start codex --conversation a --conversation b','session start grok --request-id a --request-id b',
            'session start codex --backend other','session start codex --cwd --json','session start grok --request-id') {
            { ConvertFrom-SwArguments -Arguments $line.Split(' ') } | Should -Throw '2:*'
        }
        foreach ($path in '', ' ', ('a' + [char]10 + 'b'), 'x|y', '  --yes') {
            { ConvertFrom-SwArguments -Arguments @('session','start','goose','--cwd',$path) } | Should -Throw '2:*'
        }
    }
    It 'bounds provider and request IDs to the safe ASCII grammar' {
        foreach ($key in '--conversation','--request-id') {
            $limit = if ($key -eq '--conversation') { 128 } else { 64 }
            $words = @('session','start','claude',$key)
            { ConvertFrom-SwArguments -Arguments ($words + ('A' * $limit)) } | Should -Not -Throw
            foreach ($bad in ('A' * ($limit + 1)),'_id','-id','a.b','a b','x&y','x/y','a:b',('a' + [char]10),'aé') {
                { ConvertFrom-SwArguments -Arguments ($words + $bad) } | Should -Throw '2:*'
            }
        }
    }
}

Describe 'Launcher bootstrap and shim' {
    BeforeAll {
        $release = Join-Path $TestDrive 'CLI release'
        $null = New-Item -ItemType Directory -Path "$release/src" -Force
        Set-Content "$release/src/Core.ps1" '# fixture'
        Copy-Item "$root/src/Arguments.ps1","$root/src/Entry.ps1","$root/src/State.ps1","$root/src/Render.ps1","$root/src/Theme.ps1" "$release/src"
        Copy-Item "$root/src/Release.ps1" "$release/src"
        Copy-Item "$root/shellwave.cmd","$root/install.ps1","$root/LICENSE","$root/NOTICE" $release
        Set-Content "$release/ShellWave.psd1" @('@{',"ModuleVersion='1.23.4'","RootModule='ShellWave.psm1'",'}')
        Set-Content "$release/ShellWave.psm1" 'function Invoke-SwCli { param([string[]]$Arguments,$Root) [Console]::WriteLine(($Arguments -join "|")); return 4 }'
        Add-Content "$release/ShellWave.psm1" 'function Invoke-SwCommand { return 0 }'
        $script:hostPath = "$PSHOME\powershell.exe"
        if ($PSVersionTable.PSVersion.Major -ge 7) { $script:hostPath = "$PSHOME\pwsh.exe" }
        $installer = Join-Path $TestDrive 'test-install.ps1'
        $body = [IO.File]::ReadAllText("$root/install.ps1")
        $body = $body.Replace('[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey(''Environment'')', '$fakeKey')
        $body = $body.Replace('$client.DownloadFile($Uri, $zip)', '[IO.File]::Copy($fixture, $zip)')
        $body = $body.Replace("[Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\ShellWave\CLI', 'InstallFolder', `$null)", '$fakeKey.Folder')
        if ($body.Contains('HKEY_') -or $body.Contains('CurrentUser') -or $body.Contains('DownloadFile')) { throw 'Test substitution failed.' }
        [IO.File]::WriteAllText($installer,$body,[Text.UTF8Encoding]::new($true))
    }
    BeforeEach {
        $saved = @{}
        foreach ($key in 'PATH','PSModulePath','LOCALAPPDATA','APPDATA','PROGRAMDATA','CI','TERM','NO_COLOR','SHELLWAVE_NO_COLOR','SHELLWAVE_ASCII','SHELLWAVE_LOG_LEVEL','SHELLWAVE_PROVIDER','SHELLWAVE_PS','SHELLWAVE_LINE','SHELLWAVE_CLI_URL','SHELLWAVE_CLI_SHA256','NoDefaultCurrentDirectoryInExePath','PSExecutionPolicyPreference') {
            $saved[$key] = [Environment]::GetEnvironmentVariable($key)
        }
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $env:APPDATA = $env:PROGRAMDATA = $env:LOCALAPPDATA
        $env:SHELLWAVE_PROVIDER = $env:SHELLWAVE_LOG_LEVEL = $null
        $env:SHELLWAVE_ASCII = $env:SHELLWAVE_NO_COLOR = $env:NO_COLOR = $null
        $script:target = Join-Path $env:LOCALAPPDATA 'Programs\ShellWaveCLI'
        $env:SHELLWAVE_CLI_URL = 'https://example.invalid/cli.zip'
        $env:SHELLWAVE_CLI_SHA256 = 'a' * 64
        $fakeKey = [pscustomobject]@{ Path = '%SystemRoot%\System32'; Fail = $false; Folder = $null }
        $fakeKey | Add-Member ScriptMethod GetValue { $this.Path }
        $fakeKey | Add-Member ScriptMethod GetValueKind { 'ExpandString' }
        $fakeKey | Add-Member ScriptMethod SetValue { if ($this.Fail) { throw 'PATH failure' }; $this.Path = $args[1] }
        $fakeKey | Add-Member ScriptMethod Dispose {}
    }
    AfterEach {
        foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key,$saved[$key]) }
    }
    It 'resolves the extensionless command to the shim in the repository and installation' {
        $env:PATH = "$root;$env:PATH"
        (Get-Command shellwave).Path | Should -Be (Join-Path $root 'shellwave.cmd')
        $env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
        & $installer -SourcePath $release
        $env:SHELLWAVE_PS = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        (Get-Command shellwave).Path | Should -Be (Join-Path $target 'shellwave.cmd')
        $line = shellwave version
        $LASTEXITCODE | Should -Be 0
        $line | Should -BeExactly 'ShellWave CLI 1.23.4'
    }
    It 'does not replace a copy owned by the Windows installer' {
        $fakeKey.Folder = $target
        { & $installer -SourcePath $release } | Should -Throw '*installed with the Windows installer*'
        { & $installer -SourcePath $release -WhatIf } | Should -Throw '*installed with the Windows installer*'
        Test-Path $target | Should -BeFalse
        $fakeKey.Path | Should -BeExactly '%SystemRoot%\System32'
        $fakeKey.Folder = "$target-other"
        & $installer -SourcePath $release
        Test-Path "$target\shellwave.cmd" | Should -BeTrue
    }
    It 'leaves a newer installed copy untouched' {
        & $installer -SourcePath $release
        Set-Content "$target/ShellWave.psd1" "@{ModuleVersion='2.0.0'}"
        { & $installer -SourcePath $release } | Should -Throw '*downgrade*'
        (Import-PowerShellDataFile "$target/ShellWave.psd1").ModuleVersion | Should -Be '2.0.0'
    }
    It 'preserves the old installation when a staged module fails to load' {
        & $installer -SourcePath $release
        $broken = Join-Path $TestDrive 'broken'
        Copy-Item -LiteralPath $release -Destination $broken -Recurse
        Add-Content "$broken/ShellWave.psm1" '. "$PSScriptRoot\src\Missing.ps1"'
        { & $installer -SourcePath $broken } | Should -Throw '*module failed to load*'
        (Get-FileHash "$target/ShellWave.psm1").Hash | Should -Be (Get-FileHash "$release/ShellWave.psm1").Hash
    }
    It 'rejects a pinned ZIP missing the entry point' {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $fixture = Join-Path $TestDrive 'incomplete.zip'
        $incomplete = Join-Path $TestDrive 'incomplete'
        Copy-Item -LiteralPath $release -Destination $incomplete -Recurse
        Remove-Item -LiteralPath "$incomplete/src/Entry.ps1"
        [IO.Compression.ZipFile]::CreateFromDirectory($incomplete,$fixture)
        $env:SHELLWAVE_CLI_SHA256 = (Get-FileHash $fixture).Hash
        { & $installer } | Should -Throw '*Incomplete CLI release*'
        Test-Path $target | Should -BeFalse
    }
    It 'prints the manifest version only for a plain redirected request' {
        $env:SHELLWAVE_PS = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $line = & "$release/shellwave.cmd" version
        $LASTEXITCODE | Should -Be 0
        $line | Should -BeExactly 'ShellWave CLI 1.23.4'
        $line = & "$release/shellwave.cmd" version --json
        $LASTEXITCODE | Should -Be 4
        $line | Should -BeExactly 'version|--json'
    }
    It 'renders a configured interactive version, suppresses the banner in CI and logs both' {
        $interactive = Join-Path $TestDrive 'console'
        Copy-Item -LiteralPath $release -Destination $interactive -Recurse
        # Keep the shared rendering code and substitute only the physical console probe.
        Add-Content -LiteralPath "$interactive/src/Render.ps1" -Encoding UTF8 -Value '
function Get-SwConsoleInfo {
    @{ redirected=$false; remote=$false; ise=$false; readable=$true; supportsVT=$true; width=100; height=30 }
}'
        $env:CI = $null
        $env:TERM = 'xterm-256color'
        $env:SHELLWAVE_PS = "$PSHOME\powershell.exe"
        if ($PSVersionTable.PSVersion.Major -ge 7) { $env:SHELLWAVE_PS = "$PSHOME\pwsh.exe" }
        $configDir = Join-Path $env:APPDATA 'ShellWave\cli'
        $null = New-Item -ItemType Directory -Path $configDir -Force
        Set-Content "$configDir/config.json" '{"ascii":true,"noColor":true}' -Encoding UTF8
        $lines = & "$interactive/shellwave.cmd" version
        $LASTEXITCODE | Should -Be 0
        $lines.Count | Should -BeGreaterThan 1
        ($lines -join '') | Should -Not -Match '[^\x20-\x7e]'
        $lines[0] | Should -BeExactly 'ShellWave CLI 1.23.4'
        @($lines -eq 'ShellWave CLI 1.23.4').Count | Should -Be 1
        $env:CI = 'true'
        $line = & "$interactive/shellwave.cmd" version
        $LASTEXITCODE | Should -Be 0
        $line | Should -BeExactly 'ShellWave CLI 1.23.4'
        $events = Get-Content "$configDir/logs/cli.log" | ConvertFrom-Json
        $events.event | Should -Be @('start','end','start','end')
    }
    It 'passes quoted paths and exit status through 5.1' {
        $env:SHELLWAVE_PS = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $line = & "$release/shellwave.cmd" apply 'with space.json' --json
        $LASTEXITCODE | Should -Be 4
        $line | Should -BeExactly 'apply|with space.json|--json'
    }
    It 'refuses <name> before anything runs' -TestCases @(
        @{name='text that a line break would cut';words=@('ask',"one`ntwo",'--agent','codex','--json');says='must be on one line'}
        @{name='a line break before the options of any command';words=@('uninstall',"desktop`nconnect",'--what-if','--json');says='must be on one line'}
        @{name='a command after an inner quote';words=@('ask','why does "a & echo INJECTED" fail','--json');says='would run part'}
        @{name='a second command after ||';words=@('--json','--agent','codex','explain','say "a || echo INJECTED" now');says='would run part'}
        @{name='an unquoted symbol';words=@('session','note','abc','R&echo','--json');says='would run part'}
        @{name='a quote hidden by a caret';words=@('session','send','abc','x^"b & echo INJECTED','--json');says='would run part'}
        @{name='a symbol between exclamation marks';words=@('compare','a "b! & echo INJECTED! c" d','--json');says='would run part'}
    ) {
        param($words,$says)
        $env:SHELLWAVE_PS = $hostPath
        $lines = @(& "$release/shellwave.cmd" @words)
        $LASTEXITCODE | Should -Be 2
        $lines.Count | Should -Be 1 -Because "$lines"
        $result = $lines[0] | ConvertFrom-Json
        $result.exitCode | Should -Be 2
        $result.message | Should -Match $says
        $result.message | Should -Not -Match 'INJECTED'
    }
    It 'explains a refusal as text and does not send a cut question to a file' {
        $env:SHELLWAVE_PS = $hostPath
        Push-Location $TestDrive
        try { $lines = @(& "$release/shellwave.cmd" ask 'is "a > b.txt" safe' 2>&1) } finally { Pop-Location }
        $LASTEXITCODE | Should -Be 2
        "$lines" | Should -Match 'pipe it or use --file'
    }
    It 'leaves other text and other commands alone' {
        $env:SHELLWAVE_PS = $hostPath
        # A value left by another program has no meaning.
        $env:SHELLWAVE_LINE = 'symbol'
        & "$release/shellwave.cmd" ask 'R & D, a^b! 100% of <this> | that!' '--file' 'C:\A & B\x.log' | Should -BeExactly 'ask|R & D, a^b! 100% of <this> | that!|--file|C:\A & B\x.log'
        $LASTEXITCODE | Should -Be 4
        & "$release/shellwave.cmd" ask "one line`r`n" | Should -BeExactly 'ask|one line'
        & "$release/shellwave.cmd" ask "one line`r`n`r`n `t`n" | Should -BeExactly 'ask|one line'
        & "$release/shellwave.cmd" ask "a & b`r`n" | Should -BeExactly 'ask|a & b'
        & "$release/shellwave.cmd" --cwd 'C:\A & B' ask "a & b`r`n" | Should -BeExactly '--cwd|C:\A & B|ask|a & b'
        & "$release/shellwave.cmd" explain 'say "hi" there' | Should -BeExactly 'explain|say hi there'
        & "$release/shellwave.cmd" session rename abc 'R&echo' AFTER --json | ConvertFrom-Json |
            Select-Object -ExpandProperty exitCode | Should -Be 2
        $LASTEXITCODE | Should -Be 2
    }
    It 'survives long text with <name>' -TestCases @(
        @{name='many quotes';text='{"a":"b"},' * 640 + '"x & y"'}
        @{name='empty quotes';text='""' * 1500 + '"x & y"'}
        @{name='few quotes';text='ab ' * 2150 + '"x & y"'}
    ) {
        param($text)
        # Windows starts cmd.exe for a .cmd file the way it does for PowerShell, with the text as it is.
        $info = [Diagnostics.ProcessStartInfo]::new("$release\shellwave.cmd","ask $text")
        $info.UseShellExecute = $false
        $info.RedirectStandardOutput = $true
        $info.EnvironmentVariables['SHELLWAVE_PS'] = $hostPath
        $process = [Diagnostics.Process]::Start($info)
        try {
            $out = $process.StandardOutput.ReadToEnd()
            $process.WaitForExit()
            $process.ExitCode | Should -Be 4
            $out | Should -Match '^ask\|'
            $out | Should -Match 'x & y\s*\z'
        } finally { $process.Dispose() }
    }
    It 'finds an active symbol wherever it is: <text>' -TestCases @(
        @{text='&echo INJECTED'}
        @{text='"a" "" &echo INJECTED'}
        @{text='"a"";b" ;&echo INJECTED'}
        @{text='"a" ;x "b"&echo INJECTED'}
        @{text='"a"""&echo INJECTED'}
        @{text="`"why does `"npm && echo INJECTED`" fail`r`n`""}
        @{text="`"why does `"npm && echo INJECTED`" fail`r`n`r`n `t`""}
        @{text="`"a`" `"`r`" & echo INJECTED"}
        @{text='"x" & echo INJECTED';before='--cwd "C:\A B" ask'}
        @{text='abc "x" & echo INJECTED';before='session --json send'}
    ) {
        param($text,$before='ask')
        $env:SHELLWAVE_PS = $hostPath
        $out = "$release\shellwave.cmd" | ForEach-Object {
            $info = [Diagnostics.ProcessStartInfo]::new($_,"$before $text")
            $info.UseShellExecute = $false
            $info.RedirectStandardOutput = $info.RedirectStandardError = $true
            $process = [Diagnostics.Process]::Start($info)
            $process.StandardOutput.ReadToEnd() + $process.StandardError.ReadToEnd()
            $process.WaitForExit()
            $process.ExitCode | Should -Be 2
            $process.Dispose()
        }
        $out | Should -Match 'would run part of this text'
        $out | Should -Not -Match 'INJECTED'
    }
    It 'explains a blocked <name> on the error stream and keeps the exit code' -TestCases @(
        @{name='command';words=@('status','--json')}
        @{name='refusal';words=@('ask','why does "a & echo INJECTED" fail','--json')}
    ) {
        param($words)
        # The child reads this as its Process policy. The policy of this PC stays as it is.
        $env:PSExecutionPolicyPreference = 'Restricted'
        foreach ($shell in $hostPath,"$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe") {
            $env:SHELLWAVE_PS = $shell
            & "$release/shellwave.cmd" @words 2>"$TestDrive\blocked.txt" | Should -BeNullOrEmpty
            $LASTEXITCODE | Should -Be 1
            $text = [IO.File]::ReadAllText("$TestDrive\blocked.txt")
            $text | Should -Match '(?m)^ShellWave did not start\.'
            $text | Should -Match '(?m)^    Set-ExecutionPolicy -Scope CurrentUser RemoteSigned\r?$'
            $text | Should -Match 'Ask your administrator'
        }
    }
    It 'adds no policy advice when a command ends with <code>' -TestCases @(@{code=1},@{code=3}) {
        param($code)
        $place = Join-Path $TestDrive "ends $code"
        Copy-Item -LiteralPath $release -Destination $place -Recurse
        Set-Content "$place/ShellWave.psm1" "function Invoke-SwCli { param([string[]]`$Arguments,`$Root) [Console]::WriteLine(`$Arguments[0]); return $code }"
        $env:SHELLWAVE_PS = $hostPath
        $lines = @(& "$place/shellwave.cmd" doctor 2>&1)
        $LASTEXITCODE | Should -Be $code
        $lines | Should -Be 'doctor'
    }
    It 'suggests the full command in plain text and leaves JSON alone' {
        $env:SHELLWAVE_PS = $hostPath
        $lines = @(& "$root/shellwave.cmd" claude 2>&1 | ForEach-Object { "$_" })
        $LASTEXITCODE | Should -Be 2
        $lines[0] | Should -Match '^Unknown command'
        $lines[1] | Should -BeExactly 'Did you mean: shellwave session start claude'
        $lines = @(& "$root/shellwave.cmd" statsu PRIVATE 2>&1 | ForEach-Object { "$_" })
        $lines[1] | Should -BeExactly 'Closest match: shellwave status'
        "$lines" | Should -Not -Match 'PRIVATE'
        $result = & "$root/shellwave.cmd" claude --json | ConvertFrom-Json
        $result.message | Should -BeExactly 'Unknown command or unexpected arguments. Run shellwave help.'
    }
    It 'starts in a folder with square brackets' {
        $folder = [IO.Directory]::CreateDirectory("$TestDrive\app [slug]").FullName
        $place = Join-Path $TestDrive 'place'
        Copy-Item -LiteralPath $release -Destination $place -Recurse
        Set-Content "$place/ShellWave.psm1" 'function Invoke-SwCli { param([string[]]$Arguments,$Root) [Console]::WriteLine((Get-Location).ProviderPath); return 0 }'
        $env:SHELLWAVE_PS = $hostPath
        Push-Location -LiteralPath $folder
        try { & "$place/shellwave.cmd" status | Should -BeExactly $folder } finally { Pop-Location }
    }
    It 'leaves commands typed in cmd.exe and batch files alone' {
        $env:SHELLWAVE_PS = $hostPath
        $env:PATH = "$release;$env:PATH"
        # cmd.exe would find the copy in the current folder first, such as a checkout.
        $env:NoDefaultCurrentDirectoryInExePath = '1'
        cmd /d /c 'shellwave version && echo ok' | Should -Be 'ShellWave CLI 1.23.4','ok'
        $null = [IO.Directory]::CreateDirectory("$TestDrive\shellwave")
        [IO.File]::WriteAllText("$TestDrive\shellwave\calls.cmd","@echo off`r`ncall shellwave ask ""a & b"" & echo next %errorlevel%`r`necho last %errorlevel%`r`n")
        & "$TestDrive\shellwave\calls.cmd" "x`ny" | Should -Be 'ask|a & b','next 0','last 4'
        # Our own command started by another program.
        foreach ($line in "`"`"$release\shellwave`" ask `"a`nLOST`"`"","shellwave`task `"a`nLOST`"","shellwave ask `"a`nLOST shellwave.cmd x`"") {
            $info = [Diagnostics.ProcessStartInfo]::new("$env:SystemRoot\System32\cmd.exe","/d /s /c $line")
            $info.UseShellExecute = $false
            $info.RedirectStandardOutput = $info.RedirectStandardError = $true
            $process = [Diagnostics.Process]::Start($info)
            $process.StandardOutput.ReadToEnd() + $process.StandardError.ReadToEnd() | Should -Match 'must be on one line'
            $process.WaitForExit()
            $process.ExitCode | Should -Be 2
            $process.Dispose()
        }
        # The folder name contains our name, but the break belongs to the batch file.
        $null = [IO.Directory]::CreateDirectory("$TestDrive\shellwave-jobs")
        Copy-Item "$TestDrive\shellwave\calls.cmd" "$TestDrive\shellwave-jobs"
        Push-Location $TestDrive
        try { cmd /c shellwave-jobs\calls.cmd "l1`nl2" | Should -Contain 'last 4' } finally { Pop-Location }
        # A caller that quotes the path itself, as Task Scheduler and other programs do.
        & "$env:SystemRoot\System32\cmd.exe" /d /c "$TestDrive\shellwave\calls.cmd" | Should -Contain 'last 4'
    }
    It 'gives the module no trace of the command line' {
        $clean = Join-Path $TestDrive 'clean'
        Copy-Item -LiteralPath $release -Destination $clean -Recurse
        Set-Content "$clean/ShellWave.psm1" 'function Invoke-SwCli { param([string[]]$Arguments,$Root)
            [Console]::WriteLine((@(Get-ChildItem Env: | Where-Object Value -match "PRIVATE").Name -join ","))
            [Console]::WriteLine("[$env:SHELLWAVE_LINE]"); return 0 }'
        $env:SHELLWAVE_PS = $hostPath
        & "$clean/shellwave.cmd" ask 'PRIVATE "a" b & c' | Should -Be '','[]'
        # A caller could set the flag and run Entry.ps1. It must be gone before an agent can start.
        $env:SHELLWAVE_LINE = 'break'
        & $hostPath -NoProfile -NonInteractive -Command "& '$release\src\Entry.ps1' version; 'flag=' + `$env:SHELLWAVE_LINE" 2>&1 | Select-Object -Last 1 | Should -BeExactly 'flag='
    }
    It 'uses the built-in 5.1 modules when cmd passes on PowerShell 7 module folders' {
        # Model a PowerShell 7 folder so the check runs the same in either test host.
        $seven = Join-Path $TestDrive 'PowerShell 7'
        $custom = Join-Path $TestDrive 'Custom Modules'
        $exports = @{ Security="CmdletsToExport='Get-ExecutionPolicy'"; Utility="FunctionsToExport=@()" }
        foreach ($name in $exports.Keys) {
            $folder = "$seven\Modules\Microsoft.PowerShell.$name"
            $null = New-Item -ItemType Directory -Path $folder -Force
            Set-Content "$folder\Microsoft.PowerShell.$name.psd1" "@{ModuleVersion='7.0.0.0';PowerShellVersion='7.0';$($exports[$name])}"
        }
        $null = New-Item -ItemType Directory -Path $custom
        Set-Content "$seven\pwsh.dll" 'fixture'
        $mixed = Join-Path $TestDrive 'mixed hosts'
        Copy-Item -LiteralPath $release -Destination $mixed -Recurse
        Set-Content "$mixed/ShellWave.psm1" 'function Invoke-SwCli { param([string[]]$Arguments,$Root)
            $ErrorActionPreference = "Stop"
            $version = (Import-PowerShellDataFile "$Root\ShellWave.psd1").ModuleVersion
            $digest = (Get-FileHash "$Root\ShellWave.psd1").Hash.Length
            [Console]::WriteLine("$(Get-ExecutionPolicy)|$version|$digest|$env:PSModulePath")
            return 0 }'
        $env:SHELLWAVE_PS = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $env:PSModulePath = "$seven\Modules;$custom;$env:SystemRoot\System32\WindowsPowerShell\v1.0\Modules"
        $line = & "$mixed/shellwave.cmd" doctor
        $LASTEXITCODE | Should -Be 0
        $policy, $version, $digest, $folders = $line -split '\|'
        $policy | Should -Not -BeNullOrEmpty
        $version | Should -BeExactly '1.23.4'
        $digest | Should -Be 64
        $folders -split ';' | Should -Not -Contain "$seven\Modules"
        $folders -split ';' | Should -Contain $custom
    }
    It 'rejects constrained language before importing the module' {
        $hostExe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $command = '$ExecutionContext.SessionState.LanguageMode="ConstrainedLanguage"; & ''' +
            $release.Replace("'","''") + '\src\Entry.ps1'' version --json; exit $LASTEXITCODE'
        $line = & $hostExe -NoProfile -NonInteractive -EncodedCommand ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command)))
        $LASTEXITCODE | Should -Be 3
        ($line | ConvertFrom-Json).exitCode | Should -Be 3
    }
    It 'requires a trusted URL and digest before creating directories' {
        $env:SHELLWAVE_CLI_URL = 'http://example.invalid/cli.zip'
        { & $installer } | Should -Throw '3:*HTTPS*'
        Test-Path $target | Should -BeFalse
    }
    It 'skips filesystem and network work on dry runs' {
        $before = $env:Path
        & $installer -WhatIf
        $env:Path | Should -BeExactly $before
        Test-Path $target | Should -BeFalse
    }
    It 'installs twice, adds PATH once and rolls back failures' {
        $before = $env:Path
        & $installer -SourcePath $release
        & $installer -SourcePath $release
        $env:Path | Should -BeExactly ($before.TrimEnd(';') + ';' + $target)
        $fakeKey.Path | Should -Be ("%SystemRoot%\System32;" + $target)
        Test-Path "$target/src/Arguments.ps1" | Should -BeTrue
        foreach ($file in 'LICENSE','NOTICE') {
            (Get-FileHash "$target/$file").Hash | Should -Be (Get-FileHash "$root/$file").Hash
        }
        Set-Content "$target/ShellWave.psm1" 'prior version'
        $fakeKey.Path = 'old'
        $fakeKey.Fail = $true
        $env:Path = $before
        { & $installer -SourcePath $release } | Should -Throw '*PATH failure*'
        $env:Path | Should -BeExactly $before
        Get-Content "$target/ShellWave.psm1" | Should -Be 'prior version'
    }
    It 'bootstraps from script text with a mocked download and registry' {
        function Invoke-TestBootstrap {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingInvokeExpression', '', Justification='Exercise the bootstrap invocation with only the local mocked installer.')]
            [CmdletBinding()]
            param()
            Invoke-Expression -Command ([IO.File]::ReadAllText($installer))
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $fixture = Join-Path $TestDrive 'bootstrap.zip'
        [IO.Compression.ZipFile]::CreateFromDirectory($release,$fixture)
        $env:SHELLWAVE_CLI_SHA256 = (Get-FileHash $fixture).Hash
        Invoke-TestBootstrap
        $fakeKey.Path | Should -Be ("%SystemRoot%\System32;" + $target)
        Test-Path "$target/shellwave.cmd" | Should -BeTrue
        foreach ($file in 'LICENSE','NOTICE') {
            (Get-FileHash "$target/$file").Hash | Should -Be (Get-FileHash "$root/$file").Hash
        }
        Test-Path "$target/src/Entry.ps1" | Should -BeTrue
        Test-Path "$target/release.zip" | Should -BeFalse
    }
    It 'runs piped bootstrap text at a plain prompt without leaking variables or helpers' {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $fixture = Join-Path $TestDrive 'prompt.zip'
        [IO.Compression.ZipFile]::CreateFromDirectory($release,$fixture)
        $env:SHELLWAVE_CLI_SHA256 = (Get-FileHash $fixture).Hash
        $prompt = [PowerShell]::Create()
        try {
            $prompt.Runspace.SessionStateProxy.SetVariable('installerText',[IO.File]::ReadAllText($installer))
            $prompt.Runspace.SessionStateProxy.SetVariable('fixture',$fixture)
            $prompt.Runspace.SessionStateProxy.SetVariable('fakeKey',$fakeKey)
            $null = $prompt.AddScript('
                if ($PSCmdlet) { throw "Expected a plain prompt." }
                $Scope = "original"
                $SourcePath = "untouched"
                $ErrorActionPreference = "Continue"
                $installerText | Invoke-Expression
                $Scope
                $SourcePath
                [string]$ErrorActionPreference
                Test-Path Function:\Add-SwCliPath
                Test-Path Function:\Save-SwCliRelease
            ')
            $output = $prompt.Invoke()
            $prompt.HadErrors | Should -BeFalse
            $output | Should -Be @('original','untouched','Continue',$false,$false)
            $fakeKey.Path | Should -Be ("%SystemRoot%\System32;" + $target)
            Test-Path "$target/src/Entry.ps1" | Should -BeTrue
        } finally { $prompt.Dispose() }
    }
    It 'rejects standalone bootstrap text without both pins before creating directories' {
        $env:SHELLWAVE_CLI_URL = $null
        $env:SHELLWAVE_CLI_SHA256 = $null
        $prompt = [PowerShell]::Create()
        try {
            $prompt.Runspace.SessionStateProxy.SetVariable('installerText',[IO.File]::ReadAllText($installer))
            $null = $prompt.AddScript('try { $installerText | Invoke-Expression } catch { $_.Exception.Message }')
            $prompt.Invoke() | Should -BeLike '3: Set SHELLWAVE_CLI_URL*SHA256*'
            Test-Path $env:LOCALAPPDATA | Should -BeFalse
        } finally { $prompt.Dispose() }
    }
    It 'requires a matching digest and accepts the flat ZIP layout' {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $fixture = Join-Path $TestDrive 'release.zip'
        [IO.Compression.ZipFile]::CreateFromDirectory($release,$fixture)
        { & $installer } | Should -Throw '*SHA256 mismatch*'
        Test-Path $target | Should -BeFalse
        $env:SHELLWAVE_CLI_SHA256 = (Get-FileHash $fixture).Hash
        & $installer
        Test-Path "$target/shellwave.cmd" | Should -BeTrue
        Test-Path "$target/release.zip" | Should -BeFalse
    }
}
