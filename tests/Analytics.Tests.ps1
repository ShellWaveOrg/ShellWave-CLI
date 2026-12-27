Describe 'Local analytics and reported spend' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        Enter-SwFixture
        $script:budgetPath = Get-SwDataPath budget.json
        $script:plain = @{interactive=$false;vt=$false;glyphs='ascii';colorDepth='none';width=80}
        function Add-TestCharge {
            param($Cost,[string]$Agent='claude',[string]$Project=$work,[string]$Status='answered',[int]$Seconds=2)
            Add-SwRunRecord -Command ask -Directory $Project -Outcome ([pscustomobject]@{
                agent=$Agent;status=$Status;text='private-answer';conversation='private-provider-id';seconds=$Seconds
                tokens=@{input=50;output=7};cost=$Cost
            })
        }
    }
    AfterAll { Exit-SwFixture }
    BeforeEach {
        $env:SHELLWAVE_HISTORY = $null
        foreach ($name in 'budget.json','runs.jsonl','runs.1.jsonl') {
            $path = Get-SwDataPath $name
            if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
        }
    }

    It 'shows empty data without activating tracking' {
        $r = Invoke-SwTestCommand -Words 'analytics'
        $r.exitCode | Should -Be 0
        $r.data.total.runs | Should -Be 0
        $r.data.budget.status | Should -Be off
        $r.data.projects.Count | Should -Be 0
        [IO.File]::Exists($budgetPath) | Should -BeFalse
        (Format-SwAnalyticsSummary $r $plain) -join ' ' | Should -Match 'No matching runs'
    }

    It 'groups by agent and project while excluding failed latencies and noting missing charges' {
        Add-TestCharge 0.4
        Add-TestCharge 0.2 -Seconds 4
        Add-TestCharge $null -Status failed -Seconds 500
        Add-TestCharge 0.1 -Agent codex -Project 'C:\other-project'
        $r = Invoke-SwTestCommand -Words 'analytics','report','--days','7'
        $r.data.days | Should -Be 7
        $r.data.total.cost | Should -Be 0.7
        $r.data.total.runsWithoutCost | Should -Be 1
        $r.data.total.tokens.output | Should -Be 28
        $r.data.projects.Count | Should -Be 2
        $r.data.projects[0].project | Should -Be $work
        $r.data.agents[0].medianSeconds | Should -Be 3
        $r.data.agents[1].medianSeconds | Should -Be 2
        (Format-SwAnalyticsSummary $r $plain) -join ' ' | Should -Match 'other-project'
        $filtered = Invoke-SwTestCommand -Words 'analytics','--cwd','.','--agent','claude'
        $filtered.data.total.runs | Should -Be 3
        $filtered.data.total.failed | Should -Be 1
    }

    It 'searches metadata literally and preserves the most recent results first' {
        Add-TestCharge 1 -Project 'C:\alpha[1]'
        Add-TestCharge 1 -Agent codex -Status timeout
        $r = Invoke-SwTestCommand -Words 'analytics','search','ALPHA[1]'
        $r.data.total | Should -Be 1
        $r.data.runs[0].agent | Should -Be claude
        (Format-SwAnalyticsSummary $r $plain) -join ' ' | Should -Match 'alpha'
        (Invoke-SwTestCommand -Words 'analytics','search','timeout').data.runs[0].agent | Should -Be codex
        (Invoke-SwTestCommand -Words 'analytics','search','private').data.total | Should -Be 0
    }

    It 'exports JSON including unpriced runs without conversations or answers' {
        Add-TestCharge $null
        $r = Invoke-SwTestCommand -Words 'analytics','export'
        $json = Format-SwAnalyticsSummary $r $plain
        $json | Should -Not -Match 'private|conversation'
        ($json | ConvertFrom-Json).runs.Count | Should -Be 1
        $r.data.total.cost | Should -BeNullOrEmpty
        $r.data.total.runsWithoutCost | Should -Be 1
    }

    It 'requires explicit changes and supports dry runs and idempotent limits' {
        (Invoke-SwTestCommand -Words 'analytics','budget','5').exitCode | Should -Be 2
        (Invoke-SwTestCommand -Words 'analytics','budget','5','--what-if').changed | Should -BeFalse
        [IO.File]::Exists($budgetPath) | Should -BeFalse
        (Invoke-SwTestCommand -Words 'analytics','budget','5','--yes').changed | Should -BeTrue
        (Invoke-SwTestCommand -Words 'analytics','budget','5','--yes').changed | Should -BeFalse
        (Invoke-SwTestCommand -Words 'analytics','budget','off','--what-if').changed | Should -BeFalse
        [IO.File]::Exists($budgetPath) | Should -BeTrue
        (Invoke-SwTestCommand -Words 'analytics','budget','off','--yes').changed | Should -BeTrue
        [IO.File]::Exists($budgetPath) | Should -BeFalse
    }

    It 'rejects invalid amounts, thresholds, filters and incomplete inputs' {
        foreach ($word in '0','-1','1.001','1,50','nan','100000000') {
            (Invoke-SwTestCommand -Words 'analytics','budget',$word,'--yes').exitCode | Should -Be 2
        }
        (Invoke-SwTestCommand -Words 'analytics','budget','10','101','--yes').exitCode | Should -Be 2
        (Invoke-SwTestCommand -Words 'analytics','budget','--days','3').exitCode | Should -Be 2
        (Invoke-SwTestCommand -Words 'analytics','search').exitCode | Should -Be 2
        (Invoke-SwTestCommand -Words 'analytics','export','file').exitCode | Should -Be 2
        [IO.File]::Exists($budgetPath) | Should -BeFalse
    }

    It 'persists a monthly total across history deletion, opt-out and budget changes' {
        $null = Invoke-SwTestCommand -Words 'analytics','budget','1','50','--yes'
        Add-TestCharge 0.5
        Add-TestCharge $null
        $b = (Invoke-SwTestCommand -Words 'analytics','budget').data.budget
        $b.status | Should -Be warning
        $b.unpricedRuns | Should -Be 1
        $null = Invoke-SwTestCommand -Words 'history','clear','--yes'
        $env:SHELLWAVE_HISTORY = 'off'
        Add-TestCharge 0.5
        (Invoke-SwTestCommand -Words 'analytics','report').data.total.runs | Should -Be 0
        { Assert-SwRunBudget } | Should -Throw '*budget blocked*'
        $b = (Invoke-SwTestCommand -Words 'analytics','budget','3','--yes').data.budget
        $b.spentUsd | Should -Be 1
        $b.warningPercent | Should -Be 50
        [IO.File]::ReadAllText($budgetPath) | Should -Not -Match 'private|project|agent'
    }

    It 'stops before launch when another run reaches the limit during OpenCode discovery' {
        $null = Invoke-SwTestCommand -Words 'analytics','budget','1','--yes'
        Mock Get-SwOpenCodeMajor {
            Update-SwRunBudget -Outcome @{cost=1}
            return 2
        }
        Mock Start-SwCapture { throw 'Unexpected agent launch.' }
        $r = Invoke-SwTestCommand -Words 'ask','sample','--agent','opencode','--text-only'
        $r.exitCode | Should -Be 3
        $r.message | Should -Match 'budget blocked'
        Should -Invoke Start-SwCapture -Times 0 -Exactly
    }

    It 'counts verified Goose model checks as unpriced without logging authentication history' {
        $null = Invoke-SwTestCommand -Words 'analytics','budget','1','--yes'
        Mock Resolve-SwAgent { $env:SHELLWAVE_AGENT_CLAUDE }
        Mock Invoke-SwAgentProbe { 0 }
        (Invoke-SwTestCommand -Words 'auth','status','goose').exitCode | Should -Be 0
        (Invoke-SwTestCommand -Words 'auth','status','goose','--check','--what-if').exitCode | Should -Be 0
        (Get-SwRunBudget).unpricedRuns | Should -Be 0
        (Invoke-SwTestCommand -Words 'auth','status','goose','--check','--json').exitCode | Should -Be 0
        (Get-SwRunBudget).unpricedRuns | Should -Be 1
        (Get-SwRunBudget).spentUsd | Should -Be 0
        (Invoke-SwTestCommand -Words history).data.total | Should -Be 0
        Should -Invoke Invoke-SwAgentProbe -Times 1 -Exactly
    }

    It 'checks the budget before starting even the fixture agent' {
        $null = Invoke-SwTestCommand -Words 'analytics','budget','0.01','--yes'
        (Invoke-SwTestCommand -Words 'ask','allowed','--agent','claude').exitCode | Should -Be 0
        $r = Invoke-SwTestCommand -Words 'ask','blocked','--agent','claude'
        $r.exitCode | Should -Be 3
        $r.message | Should -Match 'budget blocked'
        (Invoke-SwTestCommand -Words 'history').data.total | Should -Be 1
        (Invoke-SwTestCommand -Words 'ask','plan','--what-if').exitCode | Should -Be 0
    }

    It 'rechecks the counter after a concurrent replacement and releases the writer on failure' {
        $null = Invoke-SwTestCommand -Words 'analytics','budget','10','--yes'
        [IO.File]::Move($budgetPath,"$budgetPath.pending")
        Mock Enter-SwSessionLock {
            if ([IO.File]::Exists("$Registry.pending")) { [IO.File]::Move("$Registry.pending",$Registry) }
            [IO.File]::Open("$Registry.lock",'OpenOrCreate','Write','None')
        }
        Add-TestCharge 0.25
        (Get-SwRunBudget).spentUsd | Should -Be 0.25
        $original = [IO.File]::ReadAllText($budgetPath)
        [IO.File]::WriteAllText($budgetPath,'invalid')
        { Update-SwRunBudget -LimitUsd 11 } | Should -Throw '*Cannot verify*'
        [IO.File]::WriteAllText($budgetPath,$original)
        Add-TestCharge 0.5
        (Get-SwRunBudget).spentUsd | Should -Be 0.75
    }

    It 'warns immediately on the first unpriced run and on each threshold crossing only' {
        $null = Invoke-SwTestCommand -Words 'analytics','budget','1','50','--yes'
        $errors = [Console]::Error
        $writer = [IO.StringWriter]::new()
        try {
            [Console]::SetError($writer)
            Add-TestCharge $null
            Add-TestCharge $null
            Add-TestCharge 0.5
            Assert-SwRunBudget
            Add-TestCharge 0.1
            Add-TestCharge 0.4
            Add-TestCharge 0.1
        } finally { [Console]::SetError($errors) }
        $lines = @($writer.ToString().Trim() -split '\r?\n')
        $lines.Count | Should -Be 3
        $lines[0] | Should -Match 'Missing costs for 1 run'
        $lines[1] | Should -Match 'budget warning'
        $lines[2] | Should -Match 'budget blocked'
        (Get-SwRunBudget).spentUsd | Should -Be 1.1
    }

    It 'isolates team usage, exports labels and ignores malformed identifiers in older records' {
        $charge = @{agent='claude';status='answered';seconds=1;cost=0.1;conversation='private'}
        foreach ($id in '123456789abc','123456789def') {
            Add-SwRunRecord -Command team -Directory $work -Outcome $charge -TeamId $id -TaskId 'lint'
        }
        Add-SwRunRecord -Command team -Directory $work -Outcome $charge
        $file = Get-SwDataPath runs.jsonl
        [IO.File]::WriteAllText($file,[IO.File]::ReadAllText($file).Replace('123456789def','bad identifier'))
        (Invoke-SwTestCommand -Words 'analytics','team','123456789abc').data.total.runs | Should -Be 1
        (Invoke-SwTestCommand -Words 'analytics','search','lint').data.total | Should -Be 1
        (Invoke-SwTestCommand -Words 'analytics','team','bad').exitCode | Should -Be 2
        $export = Invoke-SwTestCommand -Words 'analytics','export'
        $export.data.total.runs | Should -Be 3
        $json = Format-SwAnalyticsSummary $export $plain
        $json | Should -Match '123456789abc'
        $json | Should -Not -Match 'private|bad identifier'
    }

    It 'resets on UTC month change and refuses damaged settings until explicitly cleared' {
        $null = Invoke-SwTestCommand -Words 'analytics','budget','2','--yes'
        Add-TestCharge 2
        $state = Get-SwRunBudget
        $state.month = '2020-01'
        Save-SwTextFile -Path $budgetPath -Text (ConvertTo-Json $state)
        (Get-SwRunBudget).spentUsd | Should -Be 0
        (Get-SwRunBudget).limitUsd | Should -Be 2
        Save-SwTextFile -Path $budgetPath -Text '{"spentUsd":1}'
        { Assert-SwRunBudget } | Should -Throw '*Cannot verify*'
        (Invoke-SwTestCommand -Words 'analytics','budget','off','--yes').exitCode | Should -Be 0
        { Assert-SwRunBudget } | Should -Not -Throw
    }
}
