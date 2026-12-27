Describe 'Team scheduler and cross-terminal controls' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        Enter-SwFixture
        $project = "$work\project"
        New-SwTestRepository $project
        $script:template = "$work\team.json"
        $script:workflow = '{"tasks":[{"id":"first","agent":"claude","prompt":"Look"},{"id":"second","agent":"codex","prompt":"Check","needs":["first"]}]}'
    }
    BeforeEach {
        [IO.File]::WriteAllText($template,$workflow)
        Remove-Item "$env:SWFAKE_LOG\*"
        $env:SWFAKE_MODE = $env:SWFAKE_TEXT = $env:SWFAKE_MODE_CLAUDE = $env:SHELLWAVE_HISTORY = $null
    }
    AfterAll { Exit-SwFixture }

    It 'renders a bounded task dashboard without questions or answers' {
        $caps = @{vt=$false;glyphs='ascii';colorDepth='none';width=80}
        $items = @(foreach ($i in 1..12) { @{id="task$i";agent='codex';status='running';text='PRIVATE'} })
        $state = @{id='abcdef012345';tasks=$items}
        $frame = @(Format-SwTaskFrame -State $state -Capabilities $caps -Width 80 -Height 24)
        $frame.Count | Should -BeLessThan 24
        ($frame -join ' ') | Should -Match 'task12'
        ($frame -join ' ') | Should -Not -Match 'PRIVATE'
        foreach ($row in $frame) { $row.Length | Should -BeLessThan 80 }
        (Format-SwTaskFrame -State $state -Capabilities $caps -Width 60 -Height 22) | Should -Match 'Resize'
    }
    It 'observes all live leases, late arrivals and interrupted or removed teams without exposing answers' {
        $folder = [IO.Directory]::CreateDirectory((Get-SwDataPath teams))
        $first = "$($folder.FullName)\000000000001.json"
        $second = "$($folder.FullName)\000000000002.json"
        $one = [IO.File]::Open("$first.lock",'CreateNew','Write','None')
        $two = $null
        try {
            $json = '{"id":"000000000001","action":"run","access":"text","status":"running","text":"PRIVATE","tasks":[{"id":"alpha","agent":"codex","status":"running","text":"PRIVATE"}]}'
            [IO.File]::WriteAllText($first,$json)
            $result = Invoke-SwTestCommand -Words 'tasks','watch','all','--what-if'
            $result.exitCode | Should -Be 0
            $result.data.running | Should -Be 1
            $two = [IO.File]::Open("$second.lock",'CreateNew','Write','None')
            [IO.File]::WriteAllText($second,$json.Replace('000000000001','000000000002'))
            $activity = Get-SwTeamActivity $result.data
            $activity.running | Should -Be 2
            (ConvertTo-Json $activity -Depth 8) | Should -Not -Match 'PRIVATE'
            $one.Dispose()
            [IO.File]::Delete("$first.lock")
            [IO.File]::Delete($second)
            $activity = Get-SwTeamActivity $activity
            $activity.running | Should -Be 0
            $activity.teams[0].status | Should -Be interrupted
            $activity.teams[1].status | Should -Be removed
            (Invoke-SwTestCommand -Words 'tasks','watch','all').data.teams.Count | Should -Be 0
            (Invoke-SwTestCommand -Words 'tasks','cancel','all').exitCode | Should -Be 2
        } finally {
            $one.Dispose()
            if ($two) { $two.Dispose() }
            foreach ($path in $first,$second) { [IO.File]::Delete($path); [IO.File]::Delete("$path.lock") }
        }
    }
    It 'prefers an active team even when fifty newer teams have finished' {
        $folder = [IO.Directory]::CreateDirectory((Get-SwDataPath teams)).FullName
        $live = "$folder\000000000003.json"
        $lease = [IO.File]::Open("$live.lock",'CreateNew','Write','None')
        $json = '{"id":"000000000003","action":"run","access":"text","status":"running","tasks":[{"id":"alpha","agent":"codex","status":"running"}]}'
        $ids = @(1..50 | ForEach-Object { 'f{0:d11}' -f $_ })
        try {
            [IO.File]::WriteAllText($live,$json)
            [IO.File]::SetLastWriteTimeUtc($live,[datetime]::UtcNow.AddHours(-1))
            foreach ($id in $ids) {
                [IO.File]::WriteAllText("$folder\$id.json",$json.Replace('000000000003',$id).Replace('running','failed'))
            }
            $recent = Invoke-SwTestCommand -Words tasks,list
            $recent.data.teams.Count | Should -Be 50
            $recent.data.teams.id | Should -Not -Contain '000000000003'
            $watch = Invoke-SwTestCommand -Words 'tasks','watch','--what-if'
            $watch.data.id | Should -Be '000000000003'
            $watch.data.status | Should -Be running
        } finally {
            $lease.Dispose()
            foreach ($id in $ids) { [IO.File]::Delete("$folder\$id.json") }
            [IO.File]::Delete($live)
            [IO.File]::Delete("$live.lock")
        }
    }
    It 'pages active tasks within an 80 by 24 terminal' {
        $caps = @{vt=$false;glyphs='ascii';colorDepth='none';width=80}
        $items = @(foreach ($i in 1..12) { @{id="task$i";agent='opencode';status='waiting'} })
        $teams = @(foreach ($id in 'aaaaaaaaaaaa','bbbbbbbbbbbb') { @{id=$id;tasks=$items;status='running'} })
        $activity = @{teams=$teams;running=2}
        $first = @(Format-SwActivityFrame $activity $caps 80 24 0)
        $last = @(Format-SwActivityFrame $activity $caps 80 24 1)
        ($first -join ' ') | Should -Match 'Page 1/2'
        ($last -join ' ') | Should -Match 'Page 2/2'
        ($last -join ' ') | Should -Match 'bbbbbbbbbbbb +task12 +opencode +waiting'
        $first.Count | Should -BeLessThan 24
        foreach ($row in $first+$last) { $row.Length | Should -BeLessThan 80 }
    }
    It 'previews each edit in a distinct worktree without writing to disk' {
        $r = Invoke-SwTestCommand -Directory $project -Words 'team','run','work','--agents','codex,claude','--edit','--what-if'
        $r.exitCode | Should -Be 0
        $r.data.status | Should -Be planned
        $r.data.tasks[0].worktree | Should -Not -Be $r.data.tasks[1].worktree
        foreach ($t in $r.data.tasks) { Test-Path "$project.worktrees\$($t.worktree)" | Should -BeFalse }
        Test-Path (Get-SwDataPath "teams\$($r.data.id).json") | Should -BeFalse
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'runs real simulated child processes in independent Git worktrees' {
        $env:SWFAKE_MODE = 'edit'
        $r = Invoke-SwTestCommand -Directory $project -Words 'team','run','private brief','--agents','codex,claude','--edit'
        $r.exitCode | Should -Be 0
        $r.data.tasks.Count | Should -Be 2
        $r.data.head | Should -Match '^[0-9a-f]{40,64}$'
        foreach ($t in $r.data.tasks) {
            Test-Path "$project.worktrees\$($t.worktree)\agent-edit.txt" | Should -BeTrue
            $t.status | Should -Be answered
        }
        Test-Path "$project\agent-edit.txt" | Should -BeFalse
        $result = Invoke-SwTestCommand -Words 'tasks','watch',$r.data.id
        $result.data.status | Should -Be completed
        $list = Invoke-SwTestCommand -Words tasks
        $list.data.teams.id | Should -Contain $r.data.id
        (ConvertTo-Json $list -Depth 10) | Should -Not -Match 'private brief|Answer from'
        @(Get-SwRunRecord -Days 1 | Where-Object project -eq $project).Count | Should -BeGreaterOrEqual 2
    }

    It 'passes dependency output as data and keeps it off disk' {
        $r = Invoke-SwTestCommand -Words 'team','workflow',$template,'extra brief','--text-only'
        $r.exitCode | Should -Be 0
        [IO.File]::ReadAllText("$env:SWFAKE_LOG\codex.prompt.txt") | Should -Match '(?s)Check.*extra brief.*<shellwave-result-first>.*Answer from claude'
        [IO.File]::ReadAllText((Get-SwDataPath "teams\$($r.data.id).json")) | Should -Not -Match 'extra brief|Answer from'
    }

    It 'blocks dependent tasks and retries a workflow only when the user supplies the template again' {
        $env:SWFAKE_MODE_CLAUDE = 'fail'
        $r = Invoke-SwTestCommand -Words 'team','workflow',$template,'--text-only'
        $r.exitCode | Should -Be 1
        $r.data.tasks.status -join ',' | Should -Be 'failed,blocked'
        Test-Path "$env:SWFAKE_LOG\codex.prompt.txt" | Should -BeFalse
        (Invoke-SwTestCommand -Words 'tasks','retry',$r.data.id).exitCode | Should -Be 2
        $env:SWFAKE_MODE_CLAUDE = $null
        $retry = Invoke-SwTestCommand -Words 'tasks','retry',$r.data.id,'--file',$template
        $retry.exitCode | Should -Be 0
        $retry.data.retryOf | Should -Be $r.data.id
        $retry.data.id | Should -Not -Be $r.data.id
    }

    It 'prevents a retry from silently changing workflow recipients or forwarding paths' {
        $env:SWFAKE_MODE_CLAUDE = 'fail'
        $r = Invoke-SwTestCommand -Words 'team','workflow',$template,'--text-only'
        $r.exitCode | Should -Be 1
        $env:SWFAKE_MODE_CLAUDE = $null
        foreach ($changed in @(
            $workflow.Replace('codex','grok')
            $workflow.Replace('["first"]','[]')
            $workflow.Replace('second','third')
            $workflow.Replace('},{"id":"second"','},{"id":"extra","agent":"claude","prompt":"extra"},{"id":"second"')
        )) {
            [IO.File]::WriteAllText($template,$changed)
            $retry = Invoke-SwTestCommand -Words 'tasks','retry',$r.data.id,'--file',$template,'--what-if'
            $retry.exitCode | Should -Be 2
            $retry.message | Should -Match 'team workflow'
        }
        [IO.File]::WriteAllText($template,$workflow.Replace('Look','Recheck'))
        (Invoke-SwTestCommand -Words 'tasks','retry',$r.data.id,'--file',$template,'--what-if').exitCode | Should -Be 0
    }

    It 'reuses Desktop tools in order and retries with the original recipients after the profile changes' {
        $file = "$work\my team.json"
        $json = '{"Schema":1,"Tools":["codex-cli","git","claude-code"],"Models":["PRIVATE_MODEL"],"Servers":[],"Skills":[],"Client":"Claude Code"}'
        [IO.File]::WriteAllText($file,$json)
        $env:SWFAKE_MODE_CLAUDE = 'auth'
        $r = Invoke-SwTestCommand -Words 'team','run','question','--workspace','my team.json','--text-only'
        $r.exitCode | Should -Be 4
        ($r.data.tasks.agent -join ',') | Should -Be 'codex,claude'
        [IO.File]::ReadAllText("$env:SWFAKE_LOG\codex.prompt.txt") | Should -Not -Match 'PRIVATE_MODEL|claude-code'
        [IO.File]::WriteAllText($file,'{}')
        $env:SWFAKE_MODE_CLAUDE = $null
        $retry = Invoke-SwTestCommand -Words 'tasks','retry',$r.data.id,'new task'
        $retry.exitCode | Should -Be 0
        ($retry.data.tasks.agent -join ',') | Should -Be 'codex,claude'
    }

    It 'rejects ambiguous or nonstandard workflow and profile documents before dispatch' {
        foreach ($text in @(
            $workflow.Replace('"agent":"claude"','"agent":"claude","agent":"codex"')
            $workflow.Replace('"prompt":"Look"','"prompt":"Look","pr\u006fmpt":"private"')
            $workflow.Replace('"tasks":','"tasks":[], "tasks":')
            $workflow.Replace('"Check"','"Check",')
            ('['+$workflow+']')
        )) {
            [IO.File]::WriteAllText($template,$text)
            $r = Invoke-SwTestCommand -Words 'team','workflow',$template,'--text-only'
            $r.exitCode | Should -Be 2
            $r.message | Should -Not -Match 'private'
        }
        $ambiguous = '{"Schema":1,"Tools":["codex-cli","claude-code"],"T\u006fols":["grok-build","opencode"],"Models":[],"Servers":[],"Skills":[]}'
        [IO.File]::WriteAllText($template,$ambiguous)
        (Invoke-SwTestCommand -Words 'team','run','fixture','--workspace',$template,'--text-only').exitCode | Should -Be 2
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'never falls back to discovery for invalid or conflicting workspace selections' {
        $file = "$work\selection.json"
        foreach ($ids in '','"git"','"codex-cli"','"codex-cli","codex-cli"','"codex-cli","claude-code","hermes"') {
            [IO.File]::WriteAllText($file,('{"Schema":1,"Tools":['+$ids+'],"Models":[],"Servers":[],"Skills":[]}'))
            (Invoke-SwTestCommand -Words 'team','run','test','--text-only','--workspace',$file).exitCode | Should -Be 2
        }
        (Invoke-SwTestCommand -Words 'team','review','--agents','claude,codex','--workspace',$file).exitCode | Should -Be 2
        (Invoke-SwTestCommand -Words 'team','workflow',$template,'--workspace',$file,'--text-only').exitCode | Should -Be 2
        (Invoke-SwTestCommand -Words 'version','--workspace',$file).exitCode | Should -Be 2
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'requires the user to provide the question again for a failed team run' {
        $env:SWFAKE_MODE_CLAUDE = 'auth'
        $r = Invoke-SwTestCommand -Words 'team','run','test','--agents','claude,codex','--text-only'
        $r.exitCode | Should -Be 4
        (Invoke-SwTestCommand -Words 'tasks','retry',$r.data.id).exitCode | Should -Be 2
        $env:SWFAKE_MODE_CLAUDE = $null
        (Invoke-SwTestCommand -Words 'tasks','retry',$r.data.id,'replacement').exitCode | Should -Be 0
    }

    It 'rejects unknown dependencies, cycles, duplicate ids, and implicit edit access before starting any child' {
        foreach ($json in $workflow.Replace('["first"]','["other"]'),$workflow.Replace('["first"]','["second"]'),$workflow.Replace('"second"','"first"'),$workflow.Replace('"Look"','"Look","edit":true')) {
            [IO.File]::WriteAllText($template,$json)
            (Invoke-SwTestCommand -Words 'team','workflow',$template,'--text-only').exitCode | Should -Be 2
        }
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'reviews a filtered diff without project access or disclosure to peer reviewers' {
        [IO.File]::WriteAllText("$project\readme.md","revision 2")
        [IO.File]::WriteAllText("$project\.env","PRIVATE_SECRET")
        $env:SWFAKE_TEXT = "No issues." + [char]10 + 'PASS'
        [IO.File]::WriteAllText("$work\review.json",'{"Schema":1,"Tools":["codex-cli","claude-code"],"Models":[],"Servers":[],"Skills":[]}')
        $plan = Invoke-SwTestCommand -Words 'team','review','--cwd',$project,'--workspace','..\review.json','--what-if'
        $plan.exitCode | Should -Be 0
        ($plan.data.tasks.agent -join ',') | Should -Be 'codex,claude'
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
        $r = Invoke-SwTestCommand -Directory $project -Words 'team','review','--agents','claude,codex'
        $r.exitCode | Should -Be 0
        $r.data.consensus | Should -Be PASS
        $r.data.review.included | Should -Contain readme.md
        foreach ($name in 'claude','codex') {
            $prompt = [IO.File]::ReadAllText("$env:SWFAKE_LOG\$name.prompt.txt")
            $prompt | Should -Match 'revision 2'
            $prompt | Should -Not -Match 'PRIVATE_SECRET|No issues'
            [IO.File]::ReadAllText("$env:SWFAKE_LOG\$name.cwd.txt") | Should -Not -Be $project
        }
    }

    It 'does not invent consensus on missing or contradictory votes' {
        $a = @{status='answered';text='PASS'}
        $b = @{status='answered';text='CHANGES_REQUIRED'}
        Get-SwTeamVote @($a,$b) | Should -Be split
        $b.text = 'Unsure'
        Get-SwTeamVote @($a,$b) | Should -Be incomplete
    }

    It 'cancels live workers from the progress callback, and respects --what-if' {
        $env:SWFAKE_MODE = 'slow'
        $ctx = ConvertFrom-SwArguments -Arguments 'team','run','wait','--agents','claude,codex','--timeout','5','--text-only'
        $ctx.StartDirectory = $work
        $ctx.Progress = {
            param($Message)
            if ($Message -match '^([a-f0-9]{12}) running .*claude=running') {
                $id = $Matches[1]
                $plan = Invoke-SwTestCommand -Words 'tasks','cancel',$id,'--what-if'
                $plan.changed | Should -BeFalse
                $cancel = Invoke-SwTestCommand -Words 'tasks','cancel',$id
                $cancel.changed | Should -BeTrue
            }
        }
        $r = Invoke-SwTeamCommand $ctx
        $r.data.status | Should -Be cancelled
        $r.data.tasks.status -join ',' | Should -Be 'cancelled,cancelled'
    }

    It 'blocks a dependent task when its parent consumes the limit and attributes only completed work' {
        try {
            $null = Invoke-SwTestCommand -Words 'analytics','budget','0.01','--yes'
            $r = Invoke-SwTestCommand -Words 'team','workflow',$template,'--text-only'
            $r.exitCode | Should -Be 4
            $r.data.tasks[1].reason | Should -Match 'budget blocked'
            Test-Path "$env:SWFAKE_LOG\codex.prompt.txt" | Should -BeFalse
            $report = Invoke-SwTestCommand -Words 'analytics','team',$r.data.id
            $report.data.total.runs | Should -Be 1
            $report.data.total.cost | Should -Be 0.0125
            $report.data.budget.spentUsd | Should -Be 0.0125
            $report.data.runs[0].taskId | Should -Be first
            $report.data.runs[0].teamId | Should -Be $r.data.id
            $plain = @{interactive=$false;vt=$false;glyphs='ascii';width=80}
            (Format-SwAnalyticsSummary $report $plain) -join ' ' | Should -Match 'first +claude +answered +USD 0.0125'
            $search = Invoke-SwTestCommand -Words 'analytics','search',$r.data.id
            $search.data.total | Should -Be 1
            (Format-SwAnalyticsSummary $search $plain) -join ' ' | Should -Match 'Task first'
            (Invoke-SwTestCommand -Words 'analytics','team',$r.data.id,'--agent','codex').data.total.runs | Should -Be 0
        } finally { $null = Invoke-SwTestCommand -Words 'analytics','budget','off','--yes' }
    }

    It 'checks spending limits before creating a worktree or starting a task' {
        Mock Assert-SwRunBudget { throw '3: Budget blocked.' }
        Mock New-SwWorktree { throw 'Worktree creation must not be attempted' }
        $r = Invoke-SwTestCommand -Directory $project -Words 'team','run','test','--agents','claude,codex'
        $r.exitCode | Should -Be 3
        Should -Invoke New-SwWorktree -Times 0 -Exactly
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'keeps worktrees on agent failure and prints cleanup guidance' {
        $env:SWFAKE_MODE = 'fail'
        $r = Invoke-SwTestCommand -Directory $project -Words 'team','run','test','--agents','claude,codex'
        $r.exitCode | Should -Be 1
        $r.message | Should -Match 'shellwave worktree remove NAME --yes'
    }

    It 'never renders untrusted answer text inserted into a status snapshot' {
        $r = Invoke-SwTestCommand -Words 'team','run','test','--text-only','--agents','claude,codex'
        $file = Get-SwDataPath "teams\$($r.data.id).json"
        $s = ConvertFrom-Json ([IO.File]::ReadAllText($file))
        $s | Add-Member -NotePropertyName prompt -NotePropertyValue 'PRIVATE'
        $s.tasks[0] | Add-Member -NotePropertyName text -NotePropertyValue "$([char]27)[2JATTACK"
        Save-SwTextFile $file (ConvertTo-Json $s -Depth 8)
        $reply = Invoke-SwTestCommand -Words 'tasks','watch',$r.data.id
        $reply.exitCode | Should -Be 0
        (ConvertTo-Json $reply -Depth 8) | Should -Not -Match 'PRIVATE|ATTACK'
        (Format-SwTasksSummary $reply @{vt=$false;glyphs='ascii'}) -join ' ' | Should -Not -Match 'ATTACK'
        $s.directory = @{prompt='PRIVATE'}
        Save-SwTextFile $file (ConvertTo-Json $s -Depth 8)
        (Invoke-SwTestCommand -Words 'tasks','watch',$r.data.id).exitCode | Should -Be 2
    }

    It 'refuses invalid task identifiers and does not retain completed teams with history off' {
        (Invoke-SwTestCommand -Words 'tasks','cancel','..\foo').exitCode | Should -Be 2
        $env:SHELLWAVE_HISTORY = 'off'
        $r = Invoke-SwTestCommand -Words 'team','run','test','--text-only','--agents','claude,codex'
        $r.exitCode | Should -Be 0
        Test-Path (Get-SwDataPath "teams\$($r.data.id).json") | Should -BeFalse
    }
}
