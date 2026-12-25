Describe 'Saved prompts' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive" -KeepGitPath
        Enter-SwFixture
        $personal = Get-SwDataPath prompts
        $project = "$work\repo"
        New-SwTestRepository $project
        $null = [IO.Directory]::CreateDirectory("$project\src\deep")
        function Write-Prompt {
            param([string]$Name,[string]$Text,[string]$Folder=$personal)
            $null = [IO.Directory]::CreateDirectory($Folder)
            [IO.File]::WriteAllText("$Folder\$Name.md",$Text)
        }
        function Get-Sent { param([string]$Agent='claude') [IO.File]::ReadAllText("$env:SWFAKE_LOG\$Agent.prompt.txt") }
        function Get-Human { param($Result) (Format-SwPromptSummary $Result @{vt=$false;glyphs='ascii';colorDepth='none';width=80}) -join "`n" }
    }
    AfterAll { Exit-SwFixture }
    BeforeEach {
        foreach ($folder in $personal,"$project\.shellwave","$project\src\deep\.shellwave","$work\.shellwave") {
            if ([IO.Directory]::Exists($folder)) { [IO.Directory]::Delete($folder,$true) }
        }
        Remove-Item "$env:SWFAKE_LOG\*"
    }

    Context 'save, show and remove' {
        It 'saves piped text and shows it unchanged' {
            $text = "---`ndescription: Explain`n---`nExplain Z$([char]0xFC)rich `$ARGUMENTS"
            $result = Invoke-SwTestCommand -Words 'prompt','save','explain' -Piped "$text`r`n"
            $result.exitCode | Should -Be 0 -Because $result.message
            $result.changed | Should -BeTrue
            $shown = Invoke-SwTestCommand -Words 'prompt','show','explain'
            $shown.data.text | Should -BeExactly $text
            $shown.data.source | Should -Be personal
            Get-Human $shown | Should -BeExactly $text
        }

        It 'saves a file relative to the start directory and ignores the pipe' {
            [IO.File]::WriteAllText("$work\draft.md",'from file',[Text.Encoding]::Unicode)
            (Invoke-SwTestCommand -Words 'prompt','save','draft','--file','draft.md' -Piped 'from pipe').exitCode | Should -Be 0
            [IO.File]::ReadAllBytes("$personal\draft.md") | Should -Be ([Text.Encoding]::ASCII.GetBytes('from file'))
        }

        It 'refuses <case>' -TestCases @(
            @{case='empty text';text=" `r`n ";want='no text'}
            @{case='a description without a prompt';text="---`ndescription: x`n---`n";want='empty'}
            @{case='text over 64 KB';text=('x' * 65537);want='64 KB'}
            @{case='text that grows past 64 KB as UTF-8';text=([string][char]0xFC * 40000);want='64 KB'}
        ) {
            param($text,$want)
            $result = Invoke-SwTestCommand -Words 'prompt','save','bad' -Piped $text
            $result.exitCode | Should -Be 2
            $result.message | Should -Match $want
            [IO.File]::Exists("$personal\bad.md") | Should -BeFalse
        }

        It 'refuses a large or missing file' {
            [IO.File]::WriteAllText("$work\large.md",('x' * 65537))
            foreach ($file in 'large.md','none.md') {
                (Invoke-SwTestCommand -Words 'prompt','save','bad','--file',$file).exitCode | Should -Be 2
            }
            [IO.Directory]::Exists($personal) | Should -BeFalse
        }

        It 'replaces only with --yes' {
            Write-Prompt mine old
            $result = Invoke-SwTestCommand -Words 'prompt','save','mine' -Piped new
            $result.exitCode | Should -Be 2
            $result.message | Should -Match '--yes'
            [IO.File]::ReadAllText("$personal\mine.md") | Should -BeExactly old
            (Invoke-SwTestCommand -Words 'prompt','save','mine','--yes' -Piped new).changed | Should -BeTrue
            [IO.File]::ReadAllText("$personal\mine.md") | Should -BeExactly new
            @([IO.Directory]::GetFiles($personal)).Count | Should -Be 1
        }

        It 'reports a file it cannot replace or remove' {
            Write-Prompt mine old
            $lock = [IO.File]::Open("$personal\mine.md",'Open','Read','Read')
            try {
                foreach ($words in @('prompt','save','mine','--yes'),@('prompt','remove','mine','--yes')) {
                    $result = Invoke-SwTestCommand -Words $words -Piped new
                    $result.exitCode | Should -Be 1
                    $result.changed | Should -BeFalse
                    $result.message | Should -Match 'not open or read-only'
                }
            } finally { $lock.Dispose() }
            [IO.File]::ReadAllText("$personal\mine.md") | Should -BeExactly old
        }

        It 'changes nothing with --what-if' {
            Write-Prompt mine old
            foreach ($words in @('prompt','save','mine'),@('prompt','save','other'),@('prompt','remove','mine')) {
                $result = Invoke-SwTestCommand -Words ($words + '--what-if') -Piped new
                $result.exitCode | Should -Be 0
                $result.changed | Should -BeFalse
                $result.message | Should -Match '^Would'
            }
            [IO.File]::ReadAllText("$personal\mine.md") | Should -BeExactly old
            [IO.File]::Exists("$personal\other.md") | Should -BeFalse
        }

        It 'removes personal prompts only' {
            Write-Prompt mine text
            Write-Prompt shared text -Folder "$project\.shellwave\prompts"
            (Invoke-SwTestCommand -Words 'prompt','remove','mine').exitCode | Should -Be 2
            (Invoke-SwTestCommand -Words 'prompt','remove','mine','--yes').changed | Should -BeTrue
            [IO.File]::Exists("$personal\mine.md") | Should -BeFalse
            $result = Invoke-SwTestCommand -Words 'prompt','remove','shared','--yes' -Directory $project
            $result.exitCode | Should -Be 2
            $result.message | Should -Match 'belongs to this project'
            [IO.File]::Exists("$project\.shellwave\prompts\shared.md") | Should -BeTrue
            (Invoke-SwTestCommand -Words 'prompt','remove','none','--yes').exitCode | Should -Be 2
        }

        It 'refuses the words <words>' -TestCases @(
            @{words=@('prompt','show')},@{words=@('prompt','show','none')},@{words=@('prompt','show','..\secret')},@{words=@('prompt','save','CON')}
            @{words=@('prompt','save','nul.x')},@{words=@('prompt','list','--file','x.md')},@{words=@('prompt','list','--quiet')}
        ) {
            param($words)
            (Invoke-SwTestCommand -Words $words -Piped text).exitCode | Should -Be 2
        }

        It 'refuses --quiet only when it would hide the text' {
            foreach ($line in 'prompt --quiet','prompt show mine --quiet') {
                { ConvertFrom-SwArguments -Arguments $line.Split(' ') } | Should -Throw '2: --quiet would hide*'
            }
            foreach ($line in 'prompt save mine --quiet','prompt remove mine --yes --quiet','prompt list --quiet --json','prompt --quiet --json','ask x --quiet --json') {
                { ConvertFrom-SwArguments -Arguments $line.Split(' ') } | Should -Not -Throw
            }
        }

        It 'keeps names and text out of the log' {
            $null = Invoke-SwTestCommand -Words 'prompt','save','private-name' -Piped 'PRIVATE_TEXT'
            Get-ChildItem "$env:LOCALAPPDATA\ShellWave\cli\logs" -File | Get-Content -Raw | Should -Not -Match 'private-name|PRIVATE_TEXT'
        }
    }

    Context 'list' {
        It 'explains how to save the first prompt' {
            $result = Invoke-SwTestCommand -Words @('prompt')
            $result.exitCode | Should -Be 0
            ConvertTo-Json $result -Depth 12 -Compress | Should -Match '"prompts":\[\]'
            Get-Human $result | Should -Match 'shellwave prompt save explain-file'
        }

        It 'keeps one prompt as an array' {
            Write-Prompt only text
            ConvertTo-Json (Invoke-SwTestCommand -Words 'prompt','list') -Depth 12 -Compress | Should -Match '"prompts":\[\{'
        }

        It 'labels project prompts and marks the ones yours hide' {
            Write-Prompt review "`n  My first line`nsecond"
            Write-Prompt Review 'theirs' -Folder "$project\.shellwave\prompts"
            Write-Prompt deploy "---`ndescription: 'Ship it'`n---`nbody" -Folder "$project\.shellwave\prompts"
            Write-Prompt 'not a name' 'text' -Folder "$project\.shellwave\prompts"
            [IO.File]::WriteAllText("$project\.shellwave\prompts\other.txt",'text')
            $result = Invoke-SwTestCommand -Words 'prompt','list' -Directory "$project\src\deep"
            $result.data.prompts | ForEach-Object { "$($_.name)|$($_.source)|$($_.hidden)|$($_.description)" } |
                Should -Be 'deploy|project|False|Ship it','review|personal|False|My first line','review|project|True|theirs'
            $human = Get-Human $result
            $human | Should -Match 'project, hidden'
            $human | Should -Match 'written by the authors of this project'
        }

        It 'uses the start directory outside a repository' {
            Write-Prompt local text -Folder "$work\.shellwave\prompts"
            (Invoke-SwTestCommand -Words 'prompt').data.prompts.source | Should -Be project
        }

        It 'works without Git' {
            Mock Resolve-SwGit { }
            Write-Prompt local text -Folder "$project\.shellwave\prompts"
            (Invoke-SwTestCommand -Words 'prompt' -Directory $project).data.prompts.name | Should -Be local
        }

        It 'does not treat a repository at the home folder as a project' {
            $place = $null
            Mock Get-SwGitRoot { [Environment]::GetFolderPath('UserProfile') }
            $place = Get-SwPromptPlace -Source project -Directory "$project\src"
            $place.base | Should -Be "$project\src"
        }

        It 'shows unusable files without hiding the others' {
            Write-Prompt good text
            Write-Prompt large ('x' * 65537)
            Write-Prompt blank ' '
            [IO.File]::WriteAllBytes("$personal\binary.md",[byte[]](65,0,1))
            $rows = (Invoke-SwTestCommand -Words 'prompt').data.prompts
            $rows.Count | Should -Be 4
            @($rows | Where-Object description -like 'Cannot be used. *').name | Should -Be 'binary','blank','large'
        }

        It 'removes control characters and shortens long lines' {
            $esc = [string][char]27
            Write-Prompt long "$esc]0;title$([char]7)$esc[31m$([char]0x202E)$('word ' * 60)"
            $row = (Invoke-SwTestCommand -Words 'prompt').data.prompts[0]
            $row.description | Should -Match '^word .*\.\.\.\z'
            $row.description.Length | Should -BeLessOrEqual 100
            (Invoke-SwTestCommand -Words 'prompt','show','long').data.text | Should -Match '\Aword '
        }
    }

    Context 'front matter' {
        It 'reads <case>' -TestCases @(
            @{case='a quoted description';text="---`r`nname: x`r`ndescription: ""Say: hi""`r`ntags:`r`n  - a`r`n---`r`n`r`nBody";description='Say: hi';body='Body'}
            @{case='a block without a description';text="---`nname: x`n---`nBody";description='Body';body='Body'}
            @{case='a folded description';text="---`ndescription: >`n  folded`n---`nBody";description='Body';body='Body'}
            @{case='only the first block';text="---`ndescription: a`n---`nBody`n---`ndescription: b`n---";description='a';body="Body`n---`ndescription: b`n---"}
            @{case='an open block as text';text="---`ndescription: a`nBody";description='---';body="---`ndescription: a`nBody"}
            @{case='prose between rules as text';text="---`nKeep this line`n---`nBody";description='---';body="---`nKeep this line`n---`nBody"}
        ) {
            param($text,$description,$body)
            $prompt = ConvertFrom-SwPromptText $text
            $prompt.description | Should -BeExactly $description
            $prompt.body | Should -BeExactly $body
        }

        It 'stays fast on a long block that never closes' {
            $clock = [Diagnostics.Stopwatch]::StartNew()
            $null = ConvertFrom-SwPromptText ("---`n" + ("-a: b`nc.d-e: f`n" * 4000))
            $clock.Elapsed.TotalSeconds | Should -BeLessThan 5
        }
    }

    Context 'links' {
        It 'does not follow a linked <case>' -TestCases @(@{case='prompts'},@{case='.shellwave'}) {
            param($case)
            $target = "$work\outside"
            foreach ($folder in $target,"$target\prompts") { Write-Prompt secret 'SECRET' -Folder $folder }
            $link = "$project\.shellwave"
            if ($case -eq 'prompts') { $null = [IO.Directory]::CreateDirectory($link); $link += '\prompts' }
            $null = New-Item -ItemType Junction -Path $link -Value $target
            try {
                $list = Invoke-SwTestCommand -Words 'prompt' -Directory $project
                $list.exitCode | Should -Be 0
                $list.data.prompts | Should -BeNullOrEmpty
                $list.message | Should -Match 'project prompts folder was skipped'
                foreach ($words in @('prompt','show','secret'),@('ask','--prompt','secret')) {
                    $result = Invoke-SwTestCommand -Words $words -Directory $project
                    $result.exitCode | Should -Be 2
                    $result.message | Should -Match 'is a link'
                }
            } finally { [IO.Directory]::Delete($link) }
        }

        It 'does not save through a linked folder' {
            $null = [IO.Directory]::CreateDirectory("$work\elsewhere")
            $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($personal))
            $null = New-Item -ItemType Junction -Path $personal -Value "$work\elsewhere"
            try { (Invoke-SwTestCommand -Words 'prompt','save','x' -Piped text).exitCode | Should -Be 2 }
            finally { [IO.Directory]::Delete($personal) }
            [IO.Directory]::GetFiles("$work\elsewhere") | Should -BeNullOrEmpty
        }
    }

    Context 'ask and compare' {
        It 'fills in the text literally' {
            Write-Prompt fix "---`ndescription: Fix`n---`nFix `$ARGUMENTS, then test `$ARGUMENTS"
            $text = '$& $1 $(Get-Date) `$env:TEMP` %PATH% $ARGUMENTS \d'
            (Invoke-SwTestCommand -Words 'ask',$text,'--prompt','fix').exitCode | Should -Be 0
            Get-Sent | Should -BeExactly "Fix $text, then test $text"
        }

        It 'adds the text after a prompt without $ARGUMENTS' {
            Write-Prompt plain "Be brief.`n"
            $null = Invoke-SwTestCommand -Words 'ask','why','this','--prompt','plain'
            Get-Sent | Should -BeExactly "Be brief.`n`nwhy this"
            $null = Invoke-SwTestCommand -Words 'ask','--prompt','plain' -Piped 'log line'
            Get-Sent | Should -Match '(?s)\ABe brief\.\n.*<shellwave-input>\nlog line\n</shellwave-input>\z'
        }

        It 'asks for missing text without starting an agent' {
            Write-Prompt fix 'Fix $ARGUMENTS'
            $result = Invoke-SwTestCommand -Words 'ask','--prompt','fix' -Piped 'log line'
            $result.exitCode | Should -Be 2
            $result.message | Should -Match 'needs your text.*--prompt fix'
            (Invoke-SwTestCommand -Words 'ask','x','--prompt','none').exitCode | Should -Be 2
            [IO.File]::Exists("$env:SWFAKE_LOG\claude.prompt.txt") | Should -BeFalse
        }

        It 'finds project prompts through --cwd and prefers personal ones' {
            Write-Prompt review 'theirs' -Folder "$project\.shellwave\prompts"
            (Invoke-SwTestCommand -Words 'ask','--prompt','review').exitCode | Should -Be 2
            $null = Invoke-SwTestCommand -Words 'ask','--prompt','review','--cwd','repo\src'
            Get-Sent | Should -BeExactly theirs
            Write-Prompt review 'mine'
            $null = Invoke-SwTestCommand -Words 'ask','--prompt','review','--cwd','repo\src'
            Get-Sent | Should -BeExactly mine
        }

        It 'does not fall back to a project prompt when yours cannot be read' {
            Write-Prompt review 'theirs' -Folder "$project\.shellwave\prompts"
            Write-Prompt review ('x' * 65537)
            (Invoke-SwTestCommand -Words 'ask','--prompt','review' -Directory $project).exitCode | Should -Be 2
        }

        It 'builds the same prompt for compare' {
            Write-Prompt fix 'Fix $ARGUMENTS' -Folder "$project\.shellwave\prompts"
            $context = ConvertFrom-SwArguments 'compare','the','bug','--agents','claude,codex','--prompt','fix','--cwd','repo'
            $context.StartDirectory = $work
            $context.Input = ''
            Get-SwAskPrompt -Context $context | Should -BeExactly 'Fix the bug'
        }

        It 'says when a prompt comes from the project' {
            Write-Prompt fix 'Fix $ARGUMENTS' -Folder "$project\.shellwave\prompts"
            $context = ConvertFrom-SwArguments 'ask','the','bug','--prompt','fix','--cwd','repo'
            $context.StartDirectory = $work
            $context.Input = ''
            $told = [Collections.Generic.List[string]]::new()
            $context.Progress = { param($Text) $told.Add($Text) }.GetNewClosure()
            $null = Get-SwAskPrompt -Context $context
            $told -join '|' | Should -BeExactly 'Using the prompt fix from this project'
            Write-Prompt fix 'Mine $ARGUMENTS'
            $null = Get-SwAskPrompt -Context $context
            $told.Count | Should -Be 1
        }

        It 'uses only personal prompts without a directory' {
            Push-Location $project
            try {
                Write-Prompt review 'theirs' -Folder "$project\.shellwave\prompts"
                { Resolve-SwPromptText -Name review -Argument '' } | Should -Throw '2: No saved prompt*'
            } finally { Pop-Location }
        }
    }
}
