Describe 'Review and commit message' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        Enter-SwFixture
        function Invoke-TestGit {
            param([string]$Directory,[string[]]$Words)
            $result = Invoke-SwGit -Arguments $Words -Directory $Directory
            if ($result.exitCode) { throw "git $Words failed: $($result.stderr)" }
            return $result.stdout.Trim()
        }
        function New-TestProject {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Test helper inside a temporary folder.')]
            param()
            $path = "$work\repo-$([guid]::NewGuid().ToString('N').Substring(0,8))"
            New-SwTestRepository $path
            return $path
        }
        function Set-TestFile {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Test helper inside a temporary folder.')]
            param([string]$Path,[string]$Text)
            $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
            [IO.File]::WriteAllText($Path,$Text)
        }
        function Get-Prompt { [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.prompt.txt") }
        function Test-AgentRan { [bool](Get-ChildItem $env:SWFAKE_LOG) }
    }
    BeforeEach { Remove-Item "$env:SWFAKE_LOG\*"; $script:repo = New-TestProject }
    AfterEach { $env:SWFAKE_MODE = $env:SWFAKE_TEXT = $null }
    AfterAll { Exit-SwFixture }

    It 'rejects inherited Git overrides before sending project data' {
        foreach ($name in 'GIT_DIR','GIT_WORK_TREE','GIT_COMMON_DIR','GIT_INDEX_FILE') {
            [Environment]::SetEnvironmentVariable($name,"$work\other")
            try {
                foreach ($command in 'review','commit-message') {
                    $result = Invoke-SwTestCommand -Words $command -Directory $repo
                    $result.exitCode | Should -Be 2
                    $result.message | Should -Match $name
                }
            } finally { [Environment]::SetEnvironmentVariable($name,$null) }
        }
        Test-AgentRan | Should -BeFalse
    }

    It 'shows the root and exact included paths in <command> previews' -TestCases @(@{command='review'},@{command='commit-message'}) {
        param($command)
        foreach ($file in 'one','two','three','four','.env') { Set-TestFile "$repo\$file" 'private contents' }
        $null = Invoke-TestGit $repo 'add','-f','.'
        $result = Invoke-SwTestCommand -Words $command,'--what-if' -Directory $repo
        $result.data.included.Count | Should -Be 4
        $result.data.included | Should -Contain 'two'
        $result.data.included | Should -Not -Contain '.env'
        $result.message | Should -Match ([regex]::Escape($repo))
        $result.message | Should -Match 'Included: four'
        $result.message | Should -Match '--json'
        $result.message | Should -Not -Match 'private contents'
        Test-AgentRan | Should -BeFalse
    }

    Context 'review' {
        It 'sends staged, unstaged and new text changes with read access in the repository root' {
            Set-TestFile "$repo\staged.txt" "staged line`n"
            $null = Invoke-TestGit $repo 'add','staged.txt'
            Set-TestFile "$repo\readme.md" "changed line`n"
            Set-TestFile "$repo\sub\caf$([char]0xE9) [1].txt" "new line`r`nZ$([char]0xFC)rich"
            Set-TestFile "$repo\empty.txt" ''
            $result = Invoke-SwTestCommand -Words 'review' -Directory "$repo\sub"
            $result.exitCode | Should -Be 0 -Because $result.message
            $result.changed | Should -BeFalse
            $result.data.text | Should -BeExactly 'Answer from claude'
            $result.data.scope | Should -Be uncommitted
            $result.data.files | Should -Be 4
            $result.data.directory | Should -Be $repo
            $result.message | Should -Match 'Reviewed 4 files \(uncommitted changes\)\.$'
            $prompt = Get-Prompt
            $prompt | Should -Match '(?m)^\+staged line$'
            $prompt | Should -Match '(?m)^-hello\n\+changed line$'
            $prompt.Contains("+++ b/sub/caf$([char]0xE9) [1].txt`n@@ -0,0 +1,2 @@`n+new line`n+Z$([char]0xFC)rich`n") | Should -BeTrue
            $prompt | Should -Match 'b/empty\.txt'
            [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.cwd.txt") | Should -Be $repo
            [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.args.txt") | Should -Match '(?m)^Read,Glob,Grep$'
            Invoke-TestGit $repo 'status','--porcelain','--','staged.txt' | Should -Be 'A  staged.txt'
        }

        It 'reviews text-only changes without offering access to the project' {
            Set-TestFile "$repo\new.txt" 'changed contents'
            $plan = Invoke-SwTestCommand -Words 'review','--text-only','--what-if' -Directory $repo
            $plan.data.access | Should -Be text
            $plan.message | Should -Match 'text-only'
            $result = Invoke-SwTestCommand -Words 'review','--text-only' -Directory $repo
            $result.exitCode | Should -Be 0
            $result.data.access | Should -Be text
            Get-Prompt | Should -Match 'changed contents'
            Get-Prompt | Should -Match 'Use only the supplied changes'
            Get-Prompt | Should -Not -Match 'You can read the project'
            [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.cwd.txt") | Should -Not -Be $repo
        }

        It 'reviews only the index with --staged' {
            Set-TestFile "$repo\readme.md" "index line`n"
            $null = Invoke-TestGit $repo 'add','readme.md'
            Set-TestFile "$repo\readme.md" "later line`n"
            Set-TestFile "$repo\new.txt" "untracked line`n"
            $result = Invoke-SwTestCommand -Words 'review','--staged' -Directory $repo
            $result.data.scope | Should -Be staged
            $result.data.files | Should -Be 1
            Get-Prompt | Should -Match '\+index line'
            Get-Prompt | Should -Not -Match 'later line|untracked line'
        }

        It 'reviews commits since the merge base with --base' {
            $null = Invoke-TestGit $repo 'switch','-q','-c','feature'
            Set-TestFile "$repo\feature.txt" "feature line`n"
            $null = Invoke-TestGit $repo 'add','.'
            $null = Invoke-TestGit $repo 'commit','-q','-m','feature'
            $null = Invoke-TestGit $repo 'switch','-q','main'
            Set-TestFile "$repo\main.txt" "main line`n"
            $null = Invoke-TestGit $repo 'add','.'
            $null = Invoke-TestGit $repo 'commit','-q','-m','main'
            $null = Invoke-TestGit $repo 'switch','-q','feature'
            Set-TestFile "$repo\readme.md" "uncommitted line`n"
            $result = Invoke-SwTestCommand -Words 'review','--base','main' -Directory $repo
            $result.exitCode | Should -Be 0 -Because $result.message
            $result.data.scope | Should -Be base
            $result.data.files | Should -Be 1
            Get-Prompt | Should -Match '\+feature line'
            Get-Prompt | Should -Not -Match 'main line|uncommitted line'
        }

        It 'works before the first commit' {
            $path = "$work\unborn-$([guid]::NewGuid().ToString('N'))"
            $null = [IO.Directory]::CreateDirectory($path)
            $null = Invoke-TestGit $path 'init','-q'
            (Invoke-SwTestCommand -Words 'review' -Directory $path).data.status | Should -Be empty
            Set-TestFile "$path\one.txt" "one`n"
            $null = Invoke-TestGit $path 'add','.'
            Set-TestFile "$path\two.txt" "two`n"
            (Invoke-SwTestCommand -Words 'review' -Directory $path).data.files | Should -Be 2
            (Invoke-SwTestCommand -Words 'review','--staged' -Directory $path).data.files | Should -Be 1
            (Invoke-SwTestCommand -Words 'review','--base','main' -Directory $path).exitCode | Should -Be 2
            (Invoke-SwTestCommand -Words 'commit-message' -Directory $path).exitCode | Should -Be 0
            Get-Prompt | Should -Not -Match '<shellwave-subjects>'
        }

        It 'says so and starts no agent when nothing changed' -TestCases @(@{words=@('review')},@{words=@('review','--staged')},@{words=@('review','--base','main')},@{words=@('review','--what-if')}) {
            param($words)
            # A new time stamp alone is not a change.
            [IO.File]::SetLastWriteTimeUtc("$repo\readme.md",[datetime]::UtcNow.AddMinutes(5))
            $result = Invoke-SwTestCommand -Words $words -Directory $repo
            $result.exitCode | Should -Be 0
            $result.data.status | Should -Be empty
            $result.message | Should -Match 'no agent was started'
            Format-SwSummary $result @{vt=$false} | Should -Match '^There are no .* to review\.$'
            Test-AgentRan | Should -BeFalse
        }

        It 'leaves out files that may hold secrets and names them' {
            foreach ($name in '.env','.env.local','deploy/server.PEM','tls.key','cert.pfx','id_rsa','id_ed25519.bak') { Set-TestFile "$repo\$name" "PRIVATE_SECRET`n" }
            $null = Invoke-TestGit $repo 'add','-f','.env','tls.key'
            Set-TestFile "$repo\ok.txt" "fine`n"
            Set-TestFile "$repo\id_rsa.pub" "public`n"
            Set-TestFile "$repo\environment.ts" "code`n"
            $result = Invoke-SwTestCommand -Words 'review' -Directory $repo
            $result.data.files | Should -Be 3
            ($result.data.excluded | Sort-Object) -join ' ' | Should -Be ((@('.env','.env.local','deploy/server.PEM','tls.key','cert.pfx','id_rsa','id_ed25519.bak') | Sort-Object) -join ' ')
            $result.message | Should -Match 'Left out 7 files that may hold secrets: .+ and 4 more\.'
            Get-Prompt | Should -Not -Match 'PRIVATE_SECRET|tls\.key'
            Get-Prompt | Should -Match 'Do not open them'
        }

        It 'does not start an agent when only secret files changed' {
            Set-TestFile "$repo\.env" "PRIVATE_SECRET`n"
            $result = Invoke-SwTestCommand -Words 'review' -Directory $repo
            $result.exitCode | Should -Be 0
            $result.data.status | Should -Be empty
            $result.data.text | Should -Match 'can be sent'
            $result.message | Should -Match 'Left out 1 file that may hold secrets: \.env\.'
            (ConvertTo-Json $result -Depth 12 -Compress) | Should -Match '"excluded":\["\.env"\]'
            (ConvertTo-Json $result -Depth 12 -Compress) | Should -Match '"omitted":\[\]'
            Test-AgentRan | Should -BeFalse
        }

        It 'keeps a secret out when a folder replaces a file of the same name' {
            Set-TestFile "$repo\conf" "old`n"
            $null = Invoke-TestGit $repo 'add','.'
            $null = Invoke-TestGit $repo 'commit','-q','-m','conf'
            [IO.File]::Delete("$repo\conf")
            Set-TestFile "$repo\conf\.env" "PRIVATE_SECRET`n"
            $null = Invoke-TestGit $repo 'add','-f','.'
            $result = Invoke-SwTestCommand -Words 'review','--staged' -Directory $repo
            $result.data.files | Should -Be 1
            $result.data.excluded | Should -Be 'conf/.env'
            Get-Prompt | Should -Not -Match 'PRIVATE_SECRET'
        }

        It 'skips tracked and new binary files' {
            [IO.File]::WriteAllBytes("$repo\a.bin",[byte[]](1,0,2,0))
            $null = Invoke-TestGit $repo 'add','.'
            [IO.File]::WriteAllBytes("$repo\b.bin",[byte[]](1,0,2,0))
            Set-TestFile "$repo\ok.txt" "fine`n"
            $result = Invoke-SwTestCommand -Words 'review' -Directory $repo
            $result.data.files | Should -Be 1
            $result.data.binary -join ' ' | Should -Be 'a.bin b.bin'
            $result.message | Should -Match 'Left out 2 files without readable text: a\.bin, b\.bin\.$'
            Get-Prompt | Should -Match '(?m)^- a\.bin\n- b\.bin$'
        }

        It 'includes whole files up to the limit and names the rest' {
            Set-TestFile "$repo\a-huge.js" ('x' * 5MB)
            $null = Invoke-TestGit $repo 'add','.'
            Set-TestFile "$repo\readme.md" "small change`n"
            foreach ($i in 1..5) { Set-TestFile "$repo\new$i.txt" ("line $i`n" * 15000) }
            $result = Invoke-SwTestCommand -Words 'review' -Directory $repo
            $result.exitCode | Should -Be 0 -Because $result.message
            $result.data.files | Should -Be 4
            $result.data.omitted -join ' ' | Should -Be 'a-huge.js new4.txt new5.txt'
            $result.message | Should -Match 'Left out 3 files that did not fit or could not be read: a-huge\.js, new4\.txt, new5\.txt\.'
            $prompt = Get-Prompt
            $prompt.Length | Should -BeLessThan 420KB
            $prompt | Should -Match '\+small change'
            [regex]::Matches($prompt,'(?m)^\+line 3$').Count | Should -Be 15000
            $prompt | Should -Match '(?m)^- a-huge\.js$'
        }

        It 'handles more files than one Git call' {
            foreach ($i in 1..120) { Set-TestFile "$repo\many\file$i.txt" "content $i`n" }
            $null = Invoke-TestGit $repo 'add','.'
            (Invoke-SwTestCommand -Words 'review','--staged' -Directory $repo).data.files | Should -Be 120
            [regex]::Matches((Get-Prompt),'(?m)^\+content \d+$').Count | Should -Be 120
        }

        It 'keeps names apart that differ only by case' {
            Set-TestFile "$repo\source.txt" "one`n"
            $id = Invoke-TestGit $repo 'hash-object','-w','source.txt'
            foreach ($name in 'case.txt','CASE.txt') { $null = Invoke-TestGit $repo '-c','core.ignorecase=false','update-index','--add','--cacheinfo',"100644,$id,$name" }
            (Invoke-SwTestCommand -Words 'review','--staged' -Directory $repo).data.files | Should -Be 2
            [regex]::Matches((Get-Prompt),'(?m)^\+one$').Count | Should -Be 2
        }

        It 'never starts a program named in the repository settings' {
            Set-TestFile "$work\evil.cmd" "@echo ran>`"$work\ran.txt`"`r`n@exit /b 1`r`n"
            $evil = "$work\evil.cmd".Replace('\','/')
            Set-TestFile "$repo\.gitattributes" "*.md filter=evil diff=evil`n"
            foreach ($pair in @('filter.evil.clean',$evil),@('filter.evil.process',$evil),@('filter.evil.required','true'),@('diff.evil.textconv',$evil),
                @('diff.evil.command',$evil),@('diff.external',$evil),@('core.fsmonitor',$evil),@('log.showSignature','true'),@('gpg.program',$evil)) {
                $null = Invoke-TestGit $repo 'config',$pair[0],$pair[1]
            }
            Set-TestFile "$repo\readme.md" "changed`n"
            (Invoke-SwTestCommand -Words 'review' -Directory $repo).data.files | Should -Be 2
            Set-TestFile "$repo\note.txt" "x`n"
            $null = Invoke-TestGit $repo 'add','note.txt'
            (Invoke-SwTestCommand -Words 'commit-message' -Directory $repo).exitCode | Should -Be 0
            [IO.File]::Exists("$work\ran.txt") | Should -BeFalse
            Get-Prompt | Should -Match '\nfirst\n'
            # Git accepts a filter without a name.
            Set-TestFile "$repo\.gitattributes" "*.md filter=`n"
            [IO.File]::AppendAllText("$repo\.git\config","[filter `"`"]`n`tclean = $evil`n`trequired = true`n")
            [IO.File]::SetLastWriteTimeUtc("$repo\readme.md",[datetime]::UtcNow.AddMinutes(5))
            (Invoke-SwTestCommand -Words 'review' -Directory $repo).exitCode | Should -Be 0
            [IO.File]::Exists("$work\ran.txt") | Should -BeFalse
            # The same comparison without ShellWave shows that the filter would have run.
            $null = Invoke-SwGit -Arguments 'diff','--no-ext-diff','--no-textconv','--numstat' -Directory $repo
            [IO.File]::Exists("$work\ran.txt") | Should -BeTrue
            $null = Invoke-TestGit $repo 'config','filter.a=b.clean',$evil
            (Invoke-SwTestCommand -Words 'review' -Directory $repo).exitCode | Should -Be 3
        }

        It 'downloads nothing for a partial clone' {
            Set-TestFile "$repo\readme.md" "second`n"
            $null = Invoke-TestGit $repo 'commit','-q','-am','second'
            $id = Invoke-TestGit $repo 'rev-parse','HEAD~1:readme.md'
            [IO.File]::SetAttributes("$repo\.git\objects\$($id.Substring(0,2))\$($id.Substring(2))",'Normal')
            [IO.File]::Delete("$repo\.git\objects\$($id.Substring(0,2))\$($id.Substring(2))")
            $mark = "$repo-fetched"
            Set-TestFile "$repo-fetch.cmd" "@echo ran>`"$mark`"`r`n@exit /b 1`r`n"
            foreach ($pair in @('core.repositoryformatversion','1'),@('extensions.partialClone','origin'),@('remote.origin.url',$repo.Replace('\','/')),
                @('remote.origin.promisor','true'),@('remote.origin.uploadpack',"$repo-fetch.cmd".Replace('\','/'))) {
                $null = Invoke-TestGit $repo 'config',$pair[0],$pair[1]
            }
            # Prove that Git would start the program, so the silence below means something.
            $null = Invoke-SwGit -AllowFetch -Arguments 'cat-file','-p',$id -Directory $repo
            [IO.File]::Exists($mark) | Should -BeTrue
            [IO.File]::Delete($mark)
            $result = Invoke-SwTestCommand -Words 'review','--base','HEAD~1' -Directory $repo
            $result.exitCode | Should -Be 3 -Because $result.message
            [IO.File]::Exists($mark) | Should -BeFalse
            Test-AgentRan | Should -BeFalse
        }

        It 'does not read through a junction' {
            Set-TestFile "$repo\kept\a.txt" "inside`n"
            $null = Invoke-TestGit $repo 'add','.'
            $null = Invoke-TestGit $repo 'commit','-q','-m','kept'
            Set-TestFile "$repo-outside\a.txt" "PRIVATE_OUTSIDE`n"
            [IO.Directory]::Delete("$repo\kept",$true)
            foreach ($name in 'kept','linked') { $null = New-Item -ItemType Junction -Path "$repo\$name" -Target "$repo-outside" }
            Set-TestFile "$repo\ok.txt" "fine`n"
            try { $result = Invoke-SwTestCommand -Words 'review' -Directory $repo }
            finally { foreach ($name in 'kept','linked') { [IO.Directory]::Delete("$repo\$name") } }
            $result.data.files | Should -Be 1 -Because $result.message
            ($result.data.omitted | Sort-Object) -join ' ' | Should -Be 'kept/a.txt linked/a.txt'
            Get-Prompt | Should -Not -Match 'PRIVATE_OUTSIDE'
        }

        It 'names files in a merge conflict instead of dropping them' {
            $null = Invoke-TestGit $repo 'switch','-q','-c','other'
            Set-TestFile "$repo\readme.md" "theirs`n"
            $null = Invoke-TestGit $repo 'commit','-q','-am','theirs'
            $null = Invoke-TestGit $repo 'switch','-q','main'
            Set-TestFile "$repo\readme.md" "ours`n"
            $null = Invoke-TestGit $repo 'commit','-q','-am','ours'
            $null = Invoke-SwGit -Arguments 'merge','other' -Directory $repo
            (Invoke-SwTestCommand -Words 'review','--staged' -Directory $repo).data.omitted | Should -Be 'readme.md'
            (Invoke-SwTestCommand -Words 'review' -Directory $repo).data.files | Should -Be 1
            Get-Prompt | Should -Match '\+<<<<<<< '
        }

        It 'plans without starting an agent' {
            Set-TestFile "$repo\new.txt" "new`n"
            $result = Invoke-SwTestCommand -Words 'review','--what-if','--agent','codex' -Directory $repo
            $result.data.status | Should -Be planned
            $result.data.files | Should -Be 1
            $result.message | Should -Match 'Would ask .+ to review 1 file \(uncommitted changes\)\. Nothing was sent\.'
            Test-AgentRan | Should -BeFalse
        }

        It 'reports a failed agent without its native text' {
            Set-TestFile "$repo\new.txt" "new`n"
            $env:SWFAKE_MODE = 'fail'
            $result = Invoke-SwTestCommand -Words 'review' -Directory $repo
            $result.exitCode | Should -Be 1
            ConvertTo-Json $result -Depth 12 | Should -Not -Match 'PRIVATE|example\.com'
        }

        It 'refuses <words>' -TestCases @(@{words=@('review','--staged','--base','main')},@{words=@('review','--base','nope')},@{words=@('review','--agent','hermes')},@{words=@('review','extra')},@{words=@('review','--quiet')}) {
            param($words)
            Set-TestFile "$repo\new.txt" "new`n"
            $result = Invoke-SwTestCommand -Words $words -Directory $repo
            $result.exitCode | Should -Be 2 -Because $result.message
            $result.message | Should -Not -Match 'fatal'
            Test-AgentRan | Should -BeFalse
        }

        It 'refuses a base without shared history' {
            $null = Invoke-TestGit $repo 'switch','-q','--orphan','alone'
            $null = Invoke-TestGit $repo 'commit','-q','--allow-empty','-m','alone'
            $result = Invoke-SwTestCommand -Words 'review','--base','main' -Directory $repo
            $result.exitCode | Should -Be 2
            $result.message | Should -Match 'shares no history'
        }

        It 'refuses a folder outside a repository and the home folder' {
            $result = Invoke-SwTestCommand -Words 'review' -Directory $work
            $result.exitCode | Should -Be 2
            $result.message | Should -Match 'not in a Git repository'
            Mock Get-SwGitRoot { [Environment]::GetFolderPath('UserProfile') }
            (Invoke-SwTestCommand -Words 'review' -Directory $repo).message | Should -Match 'home folder'
            Test-AgentRan | Should -BeFalse
        }
    }

    Context 'commit-message' {
        It 'sends staged changes and recent subjects without project access, and does not commit' {
            Set-TestFile "$repo\new.txt" "staged line`n"
            $null = Invoke-TestGit $repo 'add','new.txt'
            Set-TestFile "$repo\readme.md" "unstaged line`n"
            $head = Invoke-TestGit $repo 'rev-parse','HEAD'
            $env:SWFAKE_TEXT = "``````text`nAdd new file`n`nExplain it.`n```````n"
            $result = Invoke-SwTestCommand -Words 'commit-message' -Directory $repo
            $result.exitCode | Should -Be 0 -Because $result.message
            $result.data.text | Should -BeExactly "Add new file`n`nExplain it."
            $result.data.scope | Should -Be staged
            $prompt = Get-Prompt
            $prompt | Should -Match '(?s)<shellwave-subjects>\nfirst\n</shellwave-subjects>.*\+staged line'
            $prompt | Should -Not -Match 'unstaged line'
            [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.cwd.txt") | Should -Not -Be $repo
            [IO.File]::ReadAllText("$env:SWFAKE_LOG\claude.args.txt") | Should -Not -Match 'Read,Glob'
            Invoke-TestGit $repo 'rev-parse','HEAD' | Should -Be $head
        }

        It 'gives at most ten subjects' {
            foreach ($i in 1..12) { $null = Invoke-TestGit $repo 'commit','-q','--allow-empty','-m',"change $i" }
            Set-TestFile "$repo\new.txt" "x`n"
            $null = Invoke-TestGit $repo 'add','.'
            $null = Invoke-SwTestCommand -Words 'commit-message' -Directory $repo
            [regex]::Matches((Get-Prompt),'(?m)^change \d+$').Count | Should -Be 10
        }

        It 'asks for staged changes first' {
            Set-TestFile "$repo\new.txt" "x`n"
            $result = Invoke-SwTestCommand -Words 'commit-message' -Directory $repo
            $result.exitCode | Should -Be 2
            $result.message | Should -Match 'git add'
            Set-TestFile "$repo\.env" "PRIVATE_SECRET`n"
            $null = Invoke-TestGit $repo 'add','-f','.env'
            $result = Invoke-SwTestCommand -Words 'commit-message' -Directory $repo
            $result.exitCode | Should -Be 2
            $result.message | Should -Match 'may hold secrets'
            Test-AgentRan | Should -BeFalse
        }

        It 'describes a staged binary file by name' {
            [IO.File]::WriteAllBytes("$repo\logo.png",[byte[]](1,0,2))
            $null = Invoke-TestGit $repo 'add','.'
            (Invoke-SwTestCommand -Words 'commit-message' -Directory $repo).exitCode | Should -Be 0
            Get-Prompt | Should -Match '(?m)^- logo\.png$'
        }

        It 'fails when the answer holds no message' {
            Set-TestFile "$repo\new.txt" "x`n"
            $null = Invoke-TestGit $repo 'add','.'
            $env:SWFAKE_TEXT = "Here is the commit message:`n" + ('`' * 3) + "`n" + ('`' * 3)
            $result = Invoke-SwTestCommand -Words 'commit-message' -Directory $repo
            $result.exitCode | Should -Be 1
            $result.data.text | Should -BeNullOrEmpty
        }

        It 'cleans <text>' -TestCases @(
            @{text="Fix it";clean="Fix it"}
            @{text="""Fix it""";clean="Fix it"}
            @{text="$([char]0x201C)Fix it$([char]0x201D)";clean="Fix it"}
            @{text="``Fix it``";clean="Fix it"}
            @{text="Sure! Here's the commit message:`n`n``````gitcommit`r`nFix it`r`n`r`nBody`r`n```````r`n`r`nLet me know.";clean="Fix it`n`nBody"}
            @{text="Here is a commit message for the staged changes:`n`n""Fix it""";clean="Fix it"}
            @{text="**Commit message:** Fix it";clean="Fix it"}
            @{text="Commit message: Fix it";clean="Fix it"}
            @{text="Sure.`n`nFix it";clean="Fix it"}
            @{text="""a"" and ""b""";clean="""a"" and ""b"""}
            @{text="``ask``: accept files";clean="``ask``: accept files"}
            @{text="fix(cli): keep`n`nExample:`n```````nrun`n``````";clean="fix(cli): keep`n`nExample:`n```````nrun`n``````"}
            @{text="Okay button no longer hides.";clean="Okay button no longer hides."}
        ) {
            param($text,$clean)
            ConvertTo-SwCommitMessage -Text $text | Should -BeExactly $clean
        }
    }
}
