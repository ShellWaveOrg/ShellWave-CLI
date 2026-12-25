Describe 'Worktree command' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        Enter-SwFixture
        function Invoke-TestGit {
            param([string]$Directory,[string[]]$Words)
            $result = Invoke-SwGit -Arguments $Words -Directory $Directory
            if ($result.exitCode) { throw "Git failed: $($Words -join ' ') $($result.stderr)" }
            $result.stdout.Trim()
        }
        function Get-TestRow { param([string]$Name) (Invoke-SwTestCommand -Words 'worktree','list' -Directory $repo).data.worktrees | Where-Object name -eq $Name }
        function Add-TestCommit {
            param([string]$Path,[string]$File='work.txt')
            [IO.File]::WriteAllText("$Path\$File",'work')
            Invoke-TestGit $Path 'add','.'
            Invoke-TestGit $Path 'commit','--quiet','-m',$File
        }
    }
    AfterAll { Exit-SwFixture }
    BeforeEach {
        # Spaces and characters outside the console code page.
        $repo = "$work\$([guid]::NewGuid().ToString('N').Substring(0,6)) caf$([char]0xE9) $([char]0x65E5) & co"
        New-SwTestRepository $repo
    }

    It 'creates, lists and removes a worktree and keeps its branch' {
        $made = Invoke-SwTestCommand -Words 'worktree','add','fix-1' -Directory $repo
        $made.exitCode | Should -Be 0 -Because $made.message
        $made.changed | Should -BeTrue
        $made.data.path | Should -Be "$repo.worktrees\fix-1"
        [IO.File]::ReadAllText("$($made.data.path)\readme.md") | Should -BeExactly "hello`n"
        $row = Get-TestRow 'fix-1'
        $row.branch | Should -BeExactly 'shellwave/fix-1'
        $row.managed | Should -BeTrue
        $row.dirty | Should -BeFalse
        $row.merged | Should -BeTrue
        $row.main | Should -BeFalse
        $row.head | Should -Be (Invoke-TestGit $repo 'rev-parse','HEAD')
        Add-TestCommit $row.path
        (Get-TestRow 'fix-1').merged | Should -BeFalse
        [IO.File]::WriteAllText("$($row.path)\readme.md",'changed')
        (Get-TestRow 'fix-1').dirty | Should -BeTrue
        Invoke-TestGit $row.path 'checkout','--','.'
        $gone = Invoke-SwTestCommand -Words 'worktree','remove','fix-1','--yes' -Directory $repo
        $gone.exitCode | Should -Be 0 -Because $gone.message
        $gone.changed | Should -BeTrue
        $gone.data.unmerged | Should -Be 1
        $gone.message | Should -Match 'git branch -D shellwave/fix-1'
        [IO.Directory]::Exists("$repo.worktrees") | Should -BeFalse
        Invoke-TestGit $repo 'rev-parse','--verify','refs/heads/shellwave/fix-1' | Should -Not -BeNullOrEmpty
        # The branch is used again with its commit.
        $again = Invoke-SwTestCommand -Words 'worktree','add','fix-1' -Directory $repo
        $again.data.newBranch | Should -BeFalse
        [IO.File]::Exists("$($again.data.path)\work.txt") | Should -BeTrue
    }

    It 'keeps a JSON array for a project with only its main folder' {
        $list = Invoke-SwTestCommand -Words 'worktree' -Directory $repo
        $json = ConvertTo-Json $list -Depth 12 -Compress
        $json | Should -Match '"worktrees":\[\{'
        $list.data.worktrees[0].main | Should -BeTrue
        $list.data.worktrees[0].managed | Should -BeFalse
        $list.message | Should -Match 'No ShellWave worktrees yet'
        (Format-SwWorktreeSummary $list @{vt=$false}) -join "`n" | Should -Match 'Not managed by ShellWave\n.*main folder, clean'
    }

    It 'places a worktree beside the main folder when called from a linked one' {
        $first = Invoke-SwTestCommand -Words 'worktree','add','one' -Directory $repo
        Add-TestCommit $first.data.path
        $second = Invoke-SwTestCommand -Words 'worktree','add','two' -Directory $first.data.path
        $second.data.path | Should -Be "$repo.worktrees\two"
        # It starts at the commit of the folder it was called from.
        [IO.File]::Exists("$repo.worktrees\two\work.txt") | Should -BeTrue
    }

    It 'starts from --base and refuses a base Git cannot find' {
        Add-TestCommit $repo 'second.txt'
        $made = Invoke-SwTestCommand -Words 'worktree','add','old','--base','HEAD~1' -Directory $repo
        $made.exitCode | Should -Be 0 -Because $made.message
        [IO.File]::Exists("$($made.data.path)\second.txt") | Should -BeFalse
        $bad = Invoke-SwTestCommand -Words 'worktree','add','other','--base','missing' -Directory $repo
        $bad.exitCode | Should -Be 2
        $bad.message | Should -Match 'cannot find missing'
        [IO.Directory]::Exists("$repo.worktrees\other") | Should -BeFalse
    }

    It 'reuses an existing branch only when it is free and no base is given' {
        Invoke-TestGit $repo 'branch','shellwave/held'
        (Invoke-SwTestCommand -Words 'worktree','add','held','--base','main' -Directory $repo).message | Should -Match 'Leave out --base'
        Invoke-TestGit $repo 'switch','--quiet','shellwave/held'
        $busy = Invoke-SwTestCommand -Words 'worktree','add','held' -Directory $repo
        $busy.exitCode | Should -Be 2
        $busy.message | Should -Match 'is in use in'
    }

    It 'previews without changes' {
        $plan = Invoke-SwTestCommand -Words 'worktree','add','later','--what-if' -Directory $repo
        $plan.data.status | Should -Be planned
        $plan.changed | Should -BeFalse
        @(Format-SwWorktreeSummary $plan @{vt=$false})[1] | Should -Be "  $repo.worktrees\later"
        [IO.Directory]::Exists("$repo.worktrees") | Should -BeFalse
        Invoke-TestGit $repo 'branch','--list','shellwave/*' | Should -BeNullOrEmpty
        $null = Invoke-SwTestCommand -Words 'worktree','add','later' -Directory $repo
        $plan = Invoke-SwTestCommand -Words 'worktree','remove','later','--what-if' -Directory $repo
        $plan.data.status | Should -Be planned
        [IO.Directory]::Exists("$repo.worktrees\later") | Should -BeTrue
    }

    It 'never runs repository hooks, from the hooks folder or from settings' {
        $mark = "$work\hook-$([guid]::NewGuid().ToString('N'))".Replace('\','/')
        foreach ($hook in 'post-checkout','reference-transaction','post-index-change') {
            [IO.File]::WriteAllText("$repo\.git\hooks\$hook","#!/bin/sh`necho file >> '$mark'`n")
        }
        foreach ($name in 'plain','a.b=c "d"') {
            Invoke-TestGit $repo 'config',"hook.$name.command","echo setting >> '$mark'"
            Invoke-TestGit $repo 'config',"hook.$name.event",'post-checkout'
        }
        # Prove the hooks work, so their silence below means something.
        Invoke-TestGit $repo 'worktree','add','--quiet','-b','probe',"$repo-probe"
        $text = [IO.File]::ReadAllText($mark)
        $text | Should -Match 'file'
        if ([version]((Invoke-TestGit $repo 'version') -replace '^\D*(\d+\.\d+).*','$1') -ge '2.56') { $text | Should -Match 'setting' }
        [IO.File]::Delete($mark)
        (Invoke-SwTestCommand -Words 'worktree','add','quiet' -Directory $repo).exitCode | Should -Be 0
        (Invoke-SwTestCommand -Words 'worktree','remove','quiet','--yes' -Directory $repo).exitCode | Should -Be 0
        [IO.File]::Exists($mark) | Should -BeFalse
        Get-ChildItem $env:TEMP -Filter 'shellwave-*' | Should -BeNullOrEmpty
    }

    It 'refuses to lose <kind> files' -TestCases @(@{kind='uncommitted'},@{kind='untracked'},@{kind='ignored'},@{kind='hidden'}) {
        param($kind)
        [IO.File]::WriteAllText("$repo\.gitignore","secret/`n")
        Invoke-TestGit $repo 'add','.'
        Invoke-TestGit $repo 'commit','--quiet','-m','ignore'
        # These settings hide files from a plain git status.
        Invoke-TestGit $repo 'config','status.showUntrackedFiles','no'
        $path = (Invoke-SwTestCommand -Words 'worktree','add','busy' -Directory $repo).data.path
        switch ($kind) {
            'uncommitted' { [IO.File]::WriteAllText("$path\readme.md",'mine') }
            'untracked' { [IO.File]::WriteAllText("$path\new.txt",'mine') }
            'ignored' { $null = [IO.Directory]::CreateDirectory("$path\secret"); [IO.File]::WriteAllText("$path\secret\a",'mine'); [IO.File]::WriteAllText("$path\secret\b",'mine') }
            'hidden' { Invoke-TestGit $path 'update-index','--skip-worktree','readme.md'; [IO.File]::WriteAllText("$path\readme.md",'mine') }
        }
        $result = Invoke-SwTestCommand -Words 'worktree','remove','busy','--yes' -Directory $repo
        $result.exitCode | Should -Be 2
        $result.changed | Should -BeFalse
        $result.message | Should -Match "lost: 1 $kind"
        $result.data[$kind] | Should -Be 1
        [IO.Directory]::Exists($path) | Should -BeTrue
    }

    It 'refuses to lose work that Git set aside for a <kind>' -TestCases @(@{kind='rebase'},@{kind='merge'}) {
        param($kind)
        $path = (Invoke-SwTestCommand -Words 'worktree','add','paused' -Directory $repo).data.path
        Add-TestCommit $repo 'main.txt'
        Add-TestCommit $path
        [IO.File]::WriteAllText("$path\readme.md",'mine')
        $words = if ($kind -eq 'rebase') { 'rebase','--autostash','--exec','exit 1','HEAD~1' } else { 'merge','--autostash','--no-commit','--no-ff','--strategy=ours','main' }
        $null = Invoke-SwGit -Arguments $words -Directory $path
        # Git itself sees nothing to lose here.
        Invoke-TestGit $path 'status','--porcelain' | Should -BeNullOrEmpty
        $result = Invoke-SwTestCommand -Words 'worktree','remove','paused','--yes' -Directory $repo
        $result.exitCode | Should -Be 2
        $result.message | Should -Match 'unfinished rebase or merge'
        Invoke-TestGit $path $kind,'--abort'
        [IO.File]::ReadAllText("$path\readme.md") | Should -BeExactly 'mine'
    }

    It 'refuses a worktree with a submodule in use and never starts its programs' {
        $mark = Add-SwTestSubmodule -Path $repo -Source "$work\inner"
        (Get-TestRow (Split-Path $repo -Leaf)).dirty | Should -BeFalse
        $path = (Invoke-SwTestCommand -Words 'worktree','add','nested' -Directory $repo).data.path
        # An unused submodule is an empty folder.
        (Invoke-SwTestCommand -Words 'worktree','remove','nested','--yes' -Directory $repo).exitCode | Should -Be 0
        $null = Invoke-SwTestCommand -Words 'worktree','add','nested' -Directory $repo
        $made = Invoke-SwGit -AllowFetch -Arguments '-c','protocol.file.allow=always','submodule','update','--init','--quiet' -Directory $path
        $made.exitCode | Should -Be 0 -Because $made.stderr
        [IO.File]::WriteAllText("$path\sub\readme.md",'mine')
        $result = Invoke-SwTestCommand -Words 'worktree','remove','nested','--yes' -Directory $repo
        $result.exitCode | Should -Be 2
        $result.message | Should -Match 'contains a submodule.*git worktree remove --force'
        [IO.File]::ReadAllText("$path\sub\readme.md") | Should -BeExactly 'mine'
        [IO.File]::Exists($mark) | Should -BeFalse
    }

    It 'does not start a filter named in the project settings to list or remove' {
        $mark = "$repo.ran"
        [IO.File]::WriteAllText("$repo.attributes","* filter=evil`n")
        $path = (Invoke-SwTestCommand -Words 'worktree','add','plain' -Directory $repo).data.path
        [IO.File]::WriteAllText("$work\clean.cmd","@echo ran>`"%SWTEST_MARK%`"`r`n@exit /b 1`r`n")
        Invoke-TestGit $repo 'config','filter.evil.clean',"$work\clean.cmd".Replace('\','/')
        Invoke-TestGit $repo 'config','core.attributesFile',"$repo.attributes".Replace('\','/')
        $env:SWTEST_MARK = $mark
        try {
            # A new time stamp makes Git compare the content.
            $touch = { [IO.File]::SetLastWriteTimeUtc("$path\readme.md",[datetime]::UtcNow.AddMinutes(5)) }
            & $touch
            $null = Invoke-SwGit -Arguments 'status' -Directory $path
            [IO.File]::Exists($mark) | Should -BeTrue
            [IO.File]::Delete($mark)
            & $touch
            (Get-TestRow 'plain').dirty | Should -BeFalse
            $gone = Invoke-SwTestCommand -Words 'worktree','remove','plain','--yes' -Directory $repo
            $gone.exitCode | Should -Be 0 -Because $gone.message
            [IO.File]::Exists($mark) | Should -BeFalse
            # One name Git cannot turn off must not hide the list.
            Invoke-TestGit $repo 'config','filter.a=b.clean','x'
            (Get-TestRow (Split-Path $repo -Leaf)).dirty | Should -BeNullOrEmpty
        } finally { $env:SWTEST_MARK = $null }
    }

    It 'explains unchanged files that look modified because a project filter is off' {
        [IO.File]::WriteAllText("$repo\.gitattributes","*.nb filter=strip`n")
        Invoke-TestGit $repo 'config','filter.strip.clean','sed s/DIRT//'
        [IO.File]::WriteAllText("$repo\a.nb","one DIRT`n")
        Invoke-TestGit $repo 'add','.'
        Invoke-TestGit $repo 'commit','-q','-m','notebook'
        $path = (Invoke-SwTestCommand -Words 'worktree','add','strip' -Directory $repo).data.path
        [IO.File]::WriteAllText("$path\a.nb","two DIRT`n")
        Invoke-TestGit $path 'commit','-q','-am','change'
        [IO.File]::SetLastWriteTimeUtc("$path\a.nb",[datetime]::UtcNow.AddMinutes(-5))
        (Get-TestRow 'strip').dirty | Should -BeNullOrEmpty
        # Git can compare a file without that filter.
        $text = [IO.File]::ReadAllText("$path\readme.md")
        [IO.File]::WriteAllText("$path\readme.md",'mine')
        (Get-TestRow 'strip').dirty | Should -BeTrue
        [IO.File]::WriteAllText("$path\readme.md",$text)
        $kept = Invoke-SwTestCommand -Words 'worktree','remove','strip','--yes' -Directory $repo
        $kept.exitCode | Should -Be 2
        $kept.message | Should -Match 'has its own Git filter'
        # The command from the message.
        $null = & (Resolve-SwGit) -C $path status --ignored
        [IO.File]::WriteAllText("$path\new.txt",'x')
        (Get-TestRow 'strip').dirty | Should -BeTrue
        [IO.File]::Delete("$path\new.txt")
        (Get-TestRow 'strip').dirty | Should -BeFalse
        $gone = Invoke-SwTestCommand -Words 'worktree','remove','strip','--yes' -Directory $repo
        $gone.exitCode | Should -Be 0 -Because $gone.message
    }

    It 'refuses to lose commits that are on no branch' {
        $path = (Invoke-SwTestCommand -Words 'worktree','add','loose' -Directory $repo).data.path
        Invoke-TestGit $path 'checkout','--quiet','--detach'
        Add-TestCommit $path
        $result = Invoke-SwTestCommand -Words 'worktree','remove','loose','--yes' -Directory $repo
        $result.exitCode | Should -Be 2
        $result.message | Should -Match 'git branch NEW-NAME [0-9a-f]{12}$'
        Invoke-TestGit $path 'branch','kept'
        (Invoke-SwTestCommand -Words 'worktree','remove','loose','--yes' -Directory $repo).exitCode | Should -Be 0
    }

    It 'refuses a locked, current, unfinished or unmanaged worktree' {
        $path = (Invoke-SwTestCommand -Words 'worktree','add','kept' -Directory $repo).data.path
        $remove = 'worktree','remove','kept','--yes'
        $null = [IO.Directory]::CreateDirectory("$path\sub")
        (Invoke-SwTestCommand -Words $remove -Directory "$path\sub").message | Should -Match 'You are inside'
        Invoke-TestGit $repo 'worktree','lock',$path,'--reason',"two`nlines"
        (Invoke-SwTestCommand -Words $remove -Directory $repo).message | Should -Match 'is locked'
        (Get-TestRow 'kept').locked | Should -BeTrue
        Invoke-TestGit $repo 'worktree','unlock',$path
        Invoke-TestGit $repo 'worktree','lock',$path,'--reason','initializing'
        (Invoke-SwTestCommand -Words $remove -Directory $repo).message | Should -Match 'still being created'
        (Invoke-SwTestCommand -Words 'worktree','add','kept' -Directory $repo).message | Should -Match 'still being created'
        Invoke-TestGit $repo 'worktree','add','--quiet','-b','other',"$repo.worktrees\other"
        (Get-TestRow 'other').managed | Should -BeFalse
        (Invoke-SwTestCommand -Words 'worktree','remove','other','--yes' -Directory $repo).message | Should -Match 'no ShellWave worktree'
        (Invoke-SwTestCommand -Words 'worktree','add','other' -Directory $repo).message | Should -Match 'did not create'
    }

    It 'refuses while a session uses the folder and leaves the registry alone' {
        $path = (Invoke-SwTestCommand -Words 'worktree','add','live' -Directory $repo).data.path
        $registry = "$env:LOCALAPPDATA\ShellWave\cli\sessions.json"
        $self = Get-Process -Id $PID
        $record = @{id='0123456789ab';agent='claude';cwd=$path.ToUpperInvariant();backend='foreground';server='';terminal='';conversation='';requested=''
            owner=@{processId=$PID;started=$self.StartTime.ToUniversalTime().Ticks.ToString()}}
        $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($registry))
        [IO.File]::WriteAllText($registry,(ConvertTo-Json @{version=1;server=$null;sessions=@($record)} -Depth 6))
        try {
            $before = [IO.File]::ReadAllText($registry)
            $result = Invoke-SwTestCommand -Words 'worktree','remove','live','--yes' -Directory $repo
            $result.exitCode | Should -Be 2
            $result.message | Should -Match 'Session 0123456789ab uses'
            [IO.File]::ReadAllText($registry) | Should -BeExactly $before
            [IO.File]::WriteAllText($registry,'broken')
            (Invoke-SwTestCommand -Words 'worktree','remove','live','--yes' -Directory $repo).exitCode | Should -Be 3
            [IO.Directory]::Exists($path) | Should -BeTrue
        } finally { [IO.File]::Delete($registry) }
        (Invoke-SwTestCommand -Words 'worktree','remove','live','--yes' -Directory $repo).exitCode | Should -Be 0
    }

    It 'clears a worktree whose folder was deleted by hand' {
        $path = (Invoke-SwTestCommand -Words 'worktree','add','lost' -Directory $repo).data.path
        [IO.Directory]::Delete($path,$true)
        (Get-TestRow 'lost').missing | Should -BeTrue
        (Invoke-SwTestCommand -Words 'worktree','add','lost' -Directory $repo).message | Should -Match 'worktree remove lost --yes'
        (Invoke-SwTestCommand -Words 'worktree','remove','lost','--yes' -Directory $repo).exitCode | Should -Be 0
        (Invoke-SwTestCommand -Words 'worktree','add','lost' -Directory $repo).exitCode | Should -Be 0
    }

    It 'says what remains when a file is in use' {
        $path = (Invoke-SwTestCommand -Words 'worktree','add','open' -Directory $repo).data.path
        $file = [IO.File]::Open("$path\readme.md",'Open','Read','Read')
        try { $result = Invoke-SwTestCommand -Words 'worktree','remove','open','--yes' -Directory $repo }
        finally { $file.Dispose() }
        $result.exitCode | Should -Be 1
        $result.changed | Should -BeTrue
        $result.message | Should -Match 'were in use'
        (Invoke-SwTestCommand -Words 'worktree','add','open' -Directory $repo).message | Should -Match 'Files are in the way'
    }

    It 'handles files longer than 260 characters and explains the setting' {
        $deep = (1..4 | ForEach-Object { "$_" * 45 }) -join '/'
        $blob = Invoke-TestGit $repo 'rev-parse','HEAD:readme.md'
        Invoke-TestGit $repo 'update-index','--add','--cacheinfo',"100644,$blob,$deep/file.txt"
        Invoke-TestGit $repo 'commit','--quiet','-m','deep'
        $made = Invoke-SwTestCommand -Words 'worktree','add','deep' -Directory $repo
        $made.exitCode | Should -Be 0 -Because $made.message
        $made.message | Should -Match 'git config core.longpaths true'
        (Get-TestRow 'deep').dirty | Should -BeFalse
        # Changes in a file Git was told to skip count at this length too.
        Invoke-TestGit $made.data.path '-c','core.longpaths=true','update-index','--skip-worktree',"$deep/file.txt"
        (Invoke-SwTestCommand -Words 'worktree','remove','deep','--yes' -Directory $repo).data.hidden | Should -Be 1
        Invoke-TestGit $made.data.path '-c','core.longpaths=true','update-index','--no-skip-worktree',"$deep/file.txt"
        $gone = Invoke-SwTestCommand -Words 'worktree','remove','deep','--yes' -Directory $repo
        $gone.exitCode | Should -Be 0 -Because $gone.message
        Invoke-TestGit $repo 'config','core.longpaths','true'
        (Invoke-SwTestCommand -Words 'worktree','add','deep' -Directory $repo).message | Should -Not -Match 'longpaths'
        (Invoke-SwTestCommand -Words 'worktree','remove','deep','--yes' -Directory $repo).exitCode | Should -Be 0
    }

    It 'explains places where a worktree cannot be made' {
        $plain = [IO.Directory]::CreateDirectory("$repo-plain").FullName
        (Invoke-SwTestCommand -Words 'worktree','list' -Directory $plain).message | Should -Match 'Choose a project with --cwd'
        Invoke-TestGit $plain 'init','--quiet'
        (Invoke-SwTestCommand -Words 'worktree','add','x' -Directory $plain).message | Should -Match 'no commits yet'
        $bare = [IO.Directory]::CreateDirectory("$repo-bare").FullName
        Invoke-TestGit $bare 'init','--quiet','--bare'
        (Invoke-SwTestCommand -Words 'worktree','list' -Directory $bare).message | Should -Match 'need a project folder'
        Invoke-TestGit $repo 'branch','shellwave'
        (Invoke-SwTestCommand -Words 'worktree','add','x' -Directory $repo).message | Should -Match 'Rename the branch'
        $env:GIT_DIR = "$repo\.git"
        try { (Invoke-SwTestCommand -Words 'worktree','list' -Directory $repo).message | Should -Match 'Clear GIT_DIR' }
        finally { $env:GIT_DIR = $null }
    }

    It 'refuses <words>' -TestCases @(
        @{words=@('worktree','add')},@{words=@('worktree','add','Up/x')},@{words=@('worktree','add','..')},@{words=@('worktree','add','con')}
        @{words=@('worktree','remove','x')},@{words=@('worktree','list','--base','main')},@{words=@('worktree','add','x','--yes')}
        @{words=@('worktree','add','x','--base','--force')},@{words=@('worktree','remove','x','--yes')}
        @{words=@('session','list','--worktree','x')},@{words=@('session','resume','0123456789ab','--worktree','x')}
        @{words=@('session','start','claude','--worktree','x','--base','main')},@{words=@('status','--worktree','x')}
    ) {
        param($words)
        $result = Invoke-SwTestCommand -Words $words -Directory $repo
        $result.exitCode | Should -Be 2 -Because $result.message
        [IO.Directory]::Exists("$repo.worktrees") | Should -BeFalse
    }
}

Describe 'Session start in a worktree' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        Enter-SwFixture
        foreach ($name in 'CLAUDE_CONFIG_DIR','ANTHROPIC_API_KEY','ANTHROPIC_AUTH_TOKEN','CLAUDE_CODE_OAUTH_TOKEN','CODEX_HOME','OPENAI_API_KEY','CODEX_API_KEY') { [Environment]::SetEnvironmentVariable($name,$null) }
        function Invoke-TestStart { param([string[]]$Words) Invoke-SwTestCommand -Words (@('session','start') + $Words) -Directory $repo }
    }
    AfterAll { Exit-SwFixture }
    BeforeEach {
        $repo = "$work\$([guid]::NewGuid().ToString('N').Substring(0,6)) app"
        New-SwTestRepository $repo
        $registry = "$env:LOCALAPPDATA\ShellWave\cli\sessions.json"
        if ([IO.File]::Exists($registry)) { [IO.File]::Delete($registry) }
        Mock Resolve-SwAgent { "C:\fixed\$Agent.exe" }
        Mock Start-SwHerdrServer { [pscustomobject]@{name='sw-1234567890123456';processId=1;started='1'} }
        Mock Test-SwHerdrServer { $true }
        Mock Open-SwHerdrPane { @{pane_id='w2:p4';tab_id='w2:t1';terminal_id='term_test1'} }
        Mock Invoke-SwHerdrLaunch {}
        Mock Invoke-SwHerdr { @{type='pane_list';panes=@(@{pane_id='w2:p4';tab_id='w2:t1';terminal_id='term_test1'})} }
    }

    It 'creates the worktree before the lock, starts there and replays the request' {
        Mock New-SwWorktree {
            # Another session must be able to take the lock during the checkout.
            (Enter-SwSessionLock $registry).Dispose()
            $null = [IO.Directory]::CreateDirectory($Plan.path)
            ''
        } -ParameterFilter { $Plan.name -eq 'probe' }
        $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($registry))
        (Invoke-TestStart 'claude','--worktree','probe').exitCode | Should -Be 0
        [IO.File]::Delete($registry)

        $first = Invoke-TestStart 'claude','--worktree','fix','--request-id','one'
        $first.exitCode | Should -Be 0 -Because $first.message
        $first.message | Should -Match '^Created worktree fix on branch shellwave/fix\. Started claude'
        $first.data.cwd | Should -Be "$repo.worktrees\fix"
        $first.data.worktree.created | Should -BeTrue
        Should -Invoke Open-SwHerdrPane -Times 1 -ParameterFilter { $Record.cwd -eq "$repo.worktrees\fix" }
        (Invoke-SwTestCommand -Words 'worktree','remove','fix','--yes' -Directory $repo).message | Should -Match 'uses worktree fix'

        # The same request returns the session even when the worktree is gone.
        $null = Invoke-SwGit -Arguments 'worktree','remove',"$repo.worktrees\fix" -Directory $repo
        $again = Invoke-TestStart 'claude','--worktree','fix','--request-id','one'
        $again.exitCode | Should -Be 0 -Because $again.message
        $again.data.session.id | Should -Be $first.data.id
        [IO.Directory]::Exists("$repo.worktrees\fix") | Should -BeFalse
        (Invoke-TestStart 'claude','--worktree','other','--request-id','one').exitCode | Should -Be 2
        [IO.Directory]::Exists("$repo.worktrees\other") | Should -BeFalse
    }

    It 'reuses a managed worktree and accepts --cwd for the project' {
        $null = Invoke-SwTestCommand -Words 'worktree','add','fix' -Directory $repo
        $result = Invoke-SwTestCommand -Words 'session','start','codex','--worktree','fix','--cwd',$repo,'--conversation','abc-1' -Directory $work
        $result.exitCode | Should -Be 0 -Because $result.message
        $result.data.cwd | Should -Be "$repo.worktrees\fix"
        $result.data.worktree.created | Should -BeFalse
        $result.message | Should -Match '^Started codex'
    }

    It 'previews without creating anything' {
        $plan = Invoke-TestStart 'claude','--worktree','fix','--what-if'
        $plan.message | Should -Match '^Would create worktree fix .*Would start claude in .*\\fix via herdr'
        $plan.data.worktree.path | Should -Be "$repo.worktrees\fix"
        [IO.Directory]::Exists("$repo.worktrees") | Should -BeFalse
        [IO.File]::Exists($registry) | Should -BeFalse
    }

    It 'creates nothing when the agent cannot start' {
        (Invoke-TestStart 'claude','--worktree','fix','--backend','foreground').exitCode | Should -Be 2
        (Invoke-TestStart 'claude','--worktree','fix','--conversation','abc-1').message | Should -Match 'conversation belongs'
        $env:ANTHROPIC_API_KEY = 'fixture'
        try { (Invoke-TestStart 'claude','--worktree','fix').exitCode | Should -Be 3 } finally { $env:ANTHROPIC_API_KEY = $null }
        Mock Resolve-SwAgent { if ($Agent -eq 'herdr') { 'C:\fixed\herdr.exe' } }
        (Invoke-TestStart 'claude','--worktree','fix').exitCode | Should -Be 3
        [IO.Directory]::Exists("$repo.worktrees") | Should -BeFalse
    }
}
