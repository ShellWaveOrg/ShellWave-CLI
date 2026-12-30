BeforeAll {
    . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive\cards"
    . "$root\src\Tui.ps1"
    $null = [IO.Directory]::CreateDirectory($work)
    # Text that a file, an agent or a folder name could bring along.
    $script:bad = "x$([char]27)]0;t$([char]7)$([char]27)[31m$([char]0x202e)y"
    $script:wide = ([string][char]0x6771 + [char]0x4eac) * 30
    function New-TestCapability {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Returns a value only.')]
        param([int]$Width=101,[string]$Glyphs='unicode',[string]$Depth='none',[bool]$Interactive=$true)
        @{vt=$true;glyphs=$Glyphs;colorDepth=$Depth;theme='dark';width=$Width;height=30;interactive=$Interactive;isRedirected=!$Interactive;isRemoting=$false}
    }
    function Get-TestCard {
        param([string]$Command,[int]$Code=0,[string]$Message='',$Data,[string[]]$Words=@($Command),$Caps=(New-TestCapability),[switch]$Unread,[bool]$Changed)
        $result = New-SwResult -Command $Command -ExitCode $Code -Message $Message -Data $Data -Changed $Changed
        @(Format-SwResultCard -Result $result -Capabilities $Caps -Arguments $Words -Unread:$Unread)
    }
    function Get-TestScene {
        # One card of every kind, each with text that is too long, wide or hostile.
        $run = @{agent='codex';status='answered';text="## Plan`n$bad $wide`n``````ps1`n$('z' * 50)`n``````";seconds=8.2;tokens=@{input=4210;output=312};refused=0;files=3;conversation='id-1';directory='C:\work'}
        @{command='ask';data=$run}
        @{command='review';data=$run}
        @{command='ask';code=5;message="Codex stopped. $bad";data=@{agent='codex';status='failed'}}
        @{command='status';data=@{components=@(@{name='desktop';installed=$true;version="1.5.9$bad";healthy=$true;detail='Installed and healthy'},@{name='connect';installed=$true;version='1.5.9';healthy=$false;detail="Stopped $wide"})}}
        @{command='stats';data=@{installedComponents=2;updateFailureReports=1;usageNote="Note $wide"}}
        @{command='doctor';code=1;data=@{provider='winget';checks=@(@{name='PowerShell';state='ok';detail='7.4.6';fix=''},@{name='connect';state='error';detail="Down $bad";fix="Run $wide"},@{name='other';state='warn';detail=$wide;fix=''})}}
        @{command='config';message="provider=auto; logLevel=info; ascii=false; noColor=false"}
        @{command='auth';data=@{agents=@(@{agent='claude';installed=$true;path="C:\$wide"},@{agent='codex';installed=$false;path=''})}}
        @{command='session';data=@{sessions=@(
            @{id='012345abcdef';agent='codex';backend='herdr';cwd="C:\$wide";state='live';activity='blocked';canResume=$false;name=$bad;note="Note $wide"}
            @{id='abcdef012345';agent='claude';backend='foreground';cwd='C:\docs';state='stopped';activity='unknown';canResume=$true;name='';note=''})}}
        @{command='session';data=@{sessions=@()}}
        @{command='prompt';data=@{prompts=@([pscustomobject]@{name='explain-file';source='personal';description="$bad $wide";hidden=$false})}}
        @{command='worktree';data=@{main='x';root='x';worktrees=@(
            [pscustomobject]@{name='api';main=$true;managed=$false;branch='main';path='C:\api';dirty=$false;missing=$false;incomplete=$false;locked=$false;merged=$null}
            [pscustomobject]@{name='fix';main=$false;managed=$true;branch="shellwave/$wide";path="C:\$wide";dirty=$true;missing=$false;incomplete=$false;locked=$false;merged=$false})}}
        @{command='install';code=5;data=@{operations=@(@{name='desktop';action='install';exitCode=0;message="Installed $wide"},@{name='connect';action='install';exitCode=5;message=$bad})}}
        @{command='status';code=2;message="Unknown command: statsu $bad";words=@('statsu');unread=$true}
        @{command='session';message="Started claude in 012345abcdef. Run shellwave session attach 012345abcdef. $bad";changed=$true}
        @{command='help';data=@{text='x'}}
        @{command='help';data=@{text='x';topic='ask'}}
    }
}
Describe 'Command cards' {
    It 'shows a reconnect action for a stale OpenCode Console credential' {
        $card = (Get-TestCard -Command auth -Data @{savedConnections=5;reconnectRequired=$true}) -join "`n"
        $card | Should -Match 'OpenCode Console needs reconnection'
        $card | Should -Match 'shellwave auth login opencode'
    }

    It 'keeps every row inside the window and every wall straight in <tier> at <width>' -ForEach @(
        foreach ($tier in 'unicode','box','ascii') { foreach ($width in 61,62,80,101,240) { @{tier=$tier;width=$width} } }
    ) {
        $walls = [regex]::Escape((Get-SwGlyph side (New-TestCapability -Glyphs $tier)))
        foreach ($scene in Get-TestScene) {
            $name = "$($scene.command) $($scene.code)"
            $words = @($scene.words | Where-Object { $_ })
            $set = @{Command=$scene.command;Code=[int]$scene.code;Message=[string]$scene.message;Data=$scene.data;Words=$words;Unread=[bool]$scene.unread;Changed=[bool]$scene.changed}
            $rows = Get-TestCard @set -Caps (New-TestCapability -Width $width -Glyphs $tier)
            $rows.Count | Should -BeGreaterThan 0 -Because $name
            foreach ($row in $rows) {
                $row | Should -Not -Match '[\x00-\x1f\x7f\u202e\r\n]' -Because $name
                if ($scene.command -notin 'ask','review') {
                    # A command to copy is never cut. The terminal wraps it when it does not fit.
                    if ($row -notmatch '^ .*  shellwave ') { Get-SwTextWidth $row | Should -BeLessThan $width -Because "$name $row" }
                    if ($row -match "^$walls") { Get-SwTextWidth $row | Should -Be ([Math]::Min(100,$width - 1)) -Because "$name $row" }
                }
                if ($tier -eq 'ascii') { $row -replace "[$([char]0x6771)$([char]0x4eac)]" | Should -Not -Match '[^\x00-\x7f]' -Because $name }
            }
            # Color adds nothing but color.
            $paint = Get-TestCard @set -Caps (New-TestCapability -Width $width -Glyphs $tier -Depth truecolor)
            ($paint -join "`n") -replace '\x1b\[[0-9;]*m' | Should -BeExactly ($rows -join "`n") -Because $name
        }
    }
    It 'leaves the plain form to scripts, narrow windows and single values' {
        foreach ($scene in Get-TestScene) {
            $set = @{Command=$scene.command;Code=[int]$scene.code;Message=[string]$scene.message;Data=$scene.data}
            Get-TestCard @set -Caps (New-TestCapability -Interactive $false) | Should -BeNullOrEmpty
            Get-TestCard @set -Caps (New-TestCapability -Width 60) | Should -BeNullOrEmpty
        }
        Get-TestCard -Command config -Message 'provider = auto' | Should -BeNullOrEmpty
        Get-TestCard -Command version -Message '1' | Should -BeNullOrEmpty
        Get-TestCard -Command help -Data @{text='x';all=$true} | Should -BeNullOrEmpty
        Get-TestCard -Command session -Data @{text='output'} | Should -BeNullOrEmpty
        Get-TestCard -Command prompt -Data @{text='prompt text'} | Should -BeNullOrEmpty
    }
    It 'keeps long code lines whole, so a selection copies as written' {
        $code = 'Get-Item ' + ('x' * 200)
        $rows = Get-TestCard -Command ask -Message 'Claude Code answered in 1 s. Continue with shellwave session start claude --conversation id-1' -Data @{agent='claude';status='answered';text="Run:`n``````ps1`n  $code`n``````";seconds=1;conversation='id-1';directory='C:\work'}
        $rows | Should -Contain "  $code"
        $rows | Should -Contain '```ps1'
        $rows -join "`n" | Should -Match 'Answered in 1'
        $rows -join "`n" | Should -Match 'shellwave session start claude --conversation id-1'
    }
    It 'keeps tabs and trailing spaces in code emitted to the terminal' {
        $recipe = "`techo test  "
        $rows = Get-TestCard -Command ask -Data @{agent='codex';status='answered';text="``````makefile`ntarget:`n$recipe`n``````"}
        $rows | Should -Contain $recipe
    }
    It 'does not announce a successful upgrade when WinGet found no change' {
        $op = @{name='desktop';action='upgrade';exitCode=0;changed=$false;outcome='unchanged';message='WinGet found no applicable change (0x8A15002B).'}
        $text = (Get-TestCard -Command update -Data @{operations=@($op);preview=$false}) -join "`n"
        $text | Should -Match 'No change'
        $text | Should -Not -Match 'Updated'
        $op.outcome = 'planned'
        $text = (Get-TestCard -Command update -Data @{operations=@($op);preview=$true}) -join "`n"
        $text | Should -Match 'Preview'
        $text | Should -Not -Match 'Updated'
    }
    It 'keeps uncertain component states and actionable diagnostics' {
        $detail = 'Files or service found without matching MSI registration'
        $text = (Get-TestCard -Command status -Data @{components=@(@{name='connect';installed=$false;healthy=$false;detail=$detail})}) -join "`n"
        $text | Should -Match $detail
        $text | Should -Not -Match 'Not installed'
        $view = Get-SwCheckView @{name='desktop';state='warn';detail='Registration unavailable'}
        $view.fix | Should -Match 'Windows Installer access'
    }
    It 'distinguishes two unnamed sessions with the same folder name' {
        $items = @(foreach ($drive in 'C','D') {
            @{agent='codex';id="${drive}01234567890";state='live';backend='herdr';cwd="${drive}:\dev\project"}
        })
        $text = (Get-TestCard -Command session -Data @{sessions=$items}) -join "`n"
        foreach ($item in $items) { $text | Should -Match ([regex]::Escape($item.cwd)) }
    }
    It 'keeps the help overview inside a small terminal' {
        $rows = Get-TestCard -Command help -Caps (New-TestCapability -Width 80)
        $rows.Count | Should -BeLessThan 23
        $rows -join "`n" | Should -Match 'help --all'
    }
    It 'starts help with the first commands at every size' {
        foreach ($size in @(61,24),@(80,24),@(110,30),@(110,44)) {
            $caps = New-TestCapability -Width $size[0]
            $caps.height = $size[1]
            $rows = Get-TestCard -Command help -Data @{text='x'} -Caps $caps
            $rows[0] | Should -Match 'Start here'
            $rows[1] | Should -Match 'shellwave +Open the dashboard'
            # Every card that opens also closes, and all commands are named.
            [regex]::Matches(($rows -join ''),[string][char]0x256d).Count | Should -Be ([regex]::Matches(($rows -join ''),[string][char]0x2570).Count)
            foreach ($name in Get-SwHelpTopic | Where-Object { $_ -ne 'help' }) { $rows -join "`n" | Should -Match "\b$name\b" -Because "$name at $($size[0])x$($size[1])" }
        }
    }
    It 'keeps plain help short and the complete syntax in JSON' {
        $result = Invoke-SwTestCommand 'help'
        $caps = New-TestCapability -Interactive $false
        $lines = @(Format-SwSummary $result $caps)
        $lines | Should -Contain 'Start here'
        $lines.Count | Should -BeLessThan 30
        @($lines | Where-Object { $_.Length -gt 79 }) | Should -BeNullOrEmpty
        $all = Invoke-SwTestCommand 'help','--all'
        $result.data.text | Should -Be $all.data.text
        Format-SwSummary $all $caps | Should -Be $all.data.text
    }
    It 'turns <words> into a command that starts or signs in' -ForEach @(
        @{words='claude';step='session start claude'},@{words='start Codex';step='session start codex'}
        @{words='run';step='session start claude'},@{words='login grok';step='auth login grok'}
        @{words='login';step='auth login claude'},@{words='login';step='auth login goose';have='goose'}
        @{words='run';step='session start goose';have='goose'},@{words='claude';step='session start claude';have='goose'}
    ) {
        $only = $have
        Mock Resolve-SwAgent { if ($Agent -eq $only) { "C:\sample\$Agent.exe" } }
        $rows = (Get-TestCard -Command status -Code 2 -Message 'Unknown command.' -Words ($words -split ' ') -Unread) -join "`n"
        $rows | Should -Match "Did you mean +shellwave $step"
    }
    It 'offers the next step after an account check' {
        foreach ($case in @('signed-in','session start codex'),@('signed-out','auth login codex'),@('unknown','session start codex')) {
            $rows = (Get-TestCard -Command auth -Message "codex authentication $($case[0])." -Data @{status=$case[0]}) -join "`n"
            $rows | Should -Match "shellwave $($case[1])"
        }
    }
    It 'names the columns of the plain agent list' {
        $data = @{herdr=$false;agents=@(@{agent='claude';installed=$false},@{agent='codex';installed=$true})}
        $lines = @(Format-SwSummary (New-SwResult -Command auth -Message 'Installed agents codex.' -Data $data) (New-TestCapability -Interactive $false))
        $lines | Should -Contain 'Agent      Status     Sign in or install'
        $lines | Should -Contain 'claude     missing    https://code.claude.com/docs/en/setup'
        $lines | Should -Contain 'codex      available  shellwave auth login codex'
    }
    It 'suggests the closest command and never repeats other words' {
        $rows = (Get-TestCard -Command status -Code 2 -Message 'Unknown command.' -Words 'statsu','PRIVATE_WORDS' -Unread) -join "`n"
        $rows | Should -Match 'status'
        $rows | Should -Not -Match 'PRIVATE_WORDS'
        $names = 'status','stats','session','ask','install'
        Get-SwClosestCommand -Word 'statsu' -Name $names | Should -Be status
        Get-SwClosestCommand -Word 'insatll' -Name $names | Should -Be install
        Get-SwClosestCommand -Word 'ses' -Name $names | Should -Be session
        foreach ($word in '','frobnicate','x',('a' * 5000)) { Get-SwClosestCommand -Word $word -Name $names | Should -BeNullOrEmpty }
    }
    It 'suggests a command that runs after <words>' -ForEach @(
        @{words='sesion list PRIVATE';step='help session'},@{words='auht status';step='help auth'},@{words='confg get';step='help config'}
        @{words='aks PRIVATE';step='help ask'},@{words='setpu';step='setup'}
    ) {
        $rows = (Get-TestCard -Command status -Code 2 -Message 'Unknown command.' -Words ($words -split ' ') -Unread) -join "`n"
        $rows | Should -Match "Closest match +shellwave $step(?!\S)"
        $rows | Should -Not -Match 'PRIVATE'
        (Invoke-SwTestCommand ($step -split ' ')).exitCode | Should -Be 0
    }
    It 'names the help of <name> after an invalid action' -ForEach @(@{name='session'},@{name='auth'}) {
        foreach ($rest in @(),@('lst','PRIVATE'),@('status')) {
            $message = ''
            try { $null = ConvertFrom-SwArguments -Arguments (@($name) + $rest) } catch { $message = $_.Exception.Message }
            $message | Should -BeExactly "2: Invalid action or arguments. Run shellwave help $name."
        }
        $rows = (Get-TestCard -Command $name -Code 2 -Message $message.Substring(3) -Words $name,'lst' -Unread) -join "`n"
        $rows | Should -Match "How to use it +shellwave help $name(?!\S)"
    }
    It 'puts failed checks first with the command that repairs them' {
        $rows = Get-TestCard -Command doctor -Code 1 -Data @{provider='winget';checks=@(
            @{name='PowerShell';state='ok';detail='7.4.6';fix=''}
            @{name='connect';state='error';detail='Service not running';fix='Run shellwave install connect.'})}
        $text = $rows -join "`n"
        $text | Should -Match '1 failed'
        $text.IndexOf('Connect') | Should -BeLessThan $text.IndexOf('PowerShell')
        $text | Should -Match 'Start-Service ShellWaveConnect'
    }
}
Describe 'Help for one command' {
    It 'explains how to select a team from a workspace in both help formats' {
        $result = Invoke-SwTestCommand 'help','team'
        $result.data.text | Should -Match '--workspace PATH +Select team members'
        (Get-TestCard -Command help -Data $result.data) -join ' ' | Should -Match '--workspace PATH'
    }
    It 'answers for every command, in cards and in plain text' {
        foreach ($name in Get-SwHelpTopic) {
            $result = Invoke-SwTestCommand 'help',$name
            $result.exitCode | Should -Be 0 -Because $name
            $result.data.topic | Should -Be $name
            $result.data.text | Should -Match "shellwave $name" -Because $name
            (Get-TestCard -Command help -Data $result.data) -join "`n" | Should -Match "shellwave $name" -Because $name
        }
    }
    It 'accepts <words>' -ForEach @(@{words='help ASK';topic='ask';all=$null},@{words='help --all';topic=$null;all=$true},@{words='help';topic=$null;all=$null}) {
        $result = Invoke-SwTestCommand ($words -split ' ')
        $result.exitCode | Should -Be 0
        $result.data.topic | Should -Be $topic
        $result.data.all | Should -Be $all
    }
    It 'rejects <words>' -ForEach @(@{words='help nothing'},@{words='help ask review'},@{words='help ask --all'},@{words='status --all'}) {
        (Invoke-SwTestCommand ($words -split ' ')).exitCode | Should -Be 2
    }
}
Describe 'Copying an answer in the dashboard' {
    BeforeEach {
        $ctx = @{Root=$work;Config=@{provider='auto'};Options=@{};Capabilities=[pscustomobject](New-TestCapability -Width 80)}
        $state = New-SwTuiState -Context $ctx
        $state.Tab = 7
        $state.Request = ''
        Set-SwTuiAnswer -State $state -Result ([pscustomobject]@{exitCode=0;message='x';data=[pscustomobject]@{status='answered';agent='codex';text="one`n``````";conversation='';directory='C:\'}})
    }
    It 'copies the answer as the agent wrote it' {
        Mock Copy-SwAnswer {}
        Update-SwTuiKey -State $state -Key ([pscustomobject]@{Key='Y';KeyChar=[char]'y';Modifiers=0})
        Should -Invoke Copy-SwAnswer -Times 1 -Exactly -ParameterFilter { $Text -ceq "one`n``````" }
        Format-SwTuiFrame $state $ctx 80 24 | Should -Match 'Copied the answer\.'
    }
    It 'says so when the clipboard is busy' {
        Mock Copy-SwAnswer { throw 'private detail' }
        Update-SwTuiKey -State $state -Key ([pscustomobject]@{Key='Y';KeyChar=[char]'y';Modifiers=0})
        $frame = Format-SwTuiFrame $state $ctx 80 24
        $frame | Should -Match 'clipboard is not available'
        $frame | Should -Not -Match 'private'
    }
}
