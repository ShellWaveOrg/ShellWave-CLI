# A separate opt-in monthly counter survives history rotation and clearing.
# Count reported USD only. It cannot predict charges for work still in flight.
function Get-SwRunBudget {
    $path = Get-SwDataPath budget.json
    $month = [datetime]::UtcNow.ToString('yyyy-MM',[cultureinfo]::InvariantCulture)
    $state = [ordered]@{month=$month;limitUsd=$null;warningPercent=80;spentUsd=[decimal]0;unpricedRuns=0}
    try {
        if (![IO.File]::Exists($path)) {
            if ([IO.Directory]::Exists($path)) { throw 'Invalid budget path.' }
            return $state
        }
        if ([IO.FileInfo]::new($path).Length -gt 4KB) { throw 'Invalid budget size.' }
        # Allow an atomic writer to replace the snapshot while a preflight reads it.
        $file = [IO.File]::Open($path,'Open','Read','Read,Delete')
        try { $text = [IO.StreamReader]::new($file).ReadToEnd() } finally { $file.Dispose() }
        $raw = ConvertFrom-Json -InputObject $text -ErrorAction Stop
        if ($raw -isnot [pscustomobject] -or $raw.month -isnot [string] -or $raw.month -notmatch '\A[0-9]{4}-(0[1-9]|1[0-2])\z' -or
            $raw.month -gt $month -or !(Get-SwRunNumber $raw.limitUsd) -or $raw.limitUsd -gt 99999999.99 -or
            $raw.warningPercent -isnot [int] -and $raw.warningPercent -isnot [long] -or
            $raw.warningPercent -lt 1 -or $raw.warningPercent -gt 100 -or
            $null -eq (Get-SwRunNumber $raw.spentUsd) -or $raw.unpricedRuns -isnot [int] -and $raw.unpricedRuns -isnot [long] -or
            $raw.unpricedRuns -lt 0) { throw 'Invalid budget data.' }
        $state.limitUsd = [decimal]$raw.limitUsd
        $state.warningPercent = [int]$raw.warningPercent
        if ($raw.month -eq $month) {
            $state.spentUsd = [decimal]$raw.spentUsd
            $state.unpricedRuns = [long]$raw.unpricedRuns
        }
        return $state
    } catch { throw '3: Cannot verify the monthly budget. Check budget.json, or run shellwave analytics budget off --yes to remove it.' }
}

function Get-SwBudgetStatus {
    param($State)
    $level = 'off'
    if ($null -ne $State.limitUsd) {
        $level = 'ok'
        if ($State.spentUsd -ge $State.limitUsd) { $level = 'blocked' }
        elseif ($State.spentUsd -ge $State.limitUsd * $State.warningPercent / 100) { $level = 'warning' }
    }
    [pscustomobject][ordered]@{
        month=$State.month; limitUsd=$State.limitUsd; warningPercent=$State.warningPercent
        spentUsd=$State.spentUsd; unpricedRuns=$State.unpricedRuns; status=$level
    }
}

function Format-SwBudgetStatus {
    param($Budget)
    if ($Budget.status -eq 'off') { return 'Monthly budget off. Use shellwave analytics budget 20 --yes to start tracking reported USD.' }
    $spent = $Budget.spentUsd.ToString('0.00####',[cultureinfo]::InvariantCulture)
    $limit = $Budget.limitUsd.ToString('0.00',[cultureinfo]::InvariantCulture)
    $message = "$($Budget.month) UTC budget $($Budget.status). USD $spent of $limit reported. Warning at $($Budget.warningPercent)%."
    if ($Budget.unpricedRuns) { $message += " Missing costs for $(Format-SwRunCount $Budget.unpricedRuns)." }
    return $message
}

function Assert-SwRunBudget {
    $budget = Get-SwBudgetStatus (Get-SwRunBudget)
    if ($budget.status -eq 'blocked') {
        throw "3: $(Format-SwBudgetStatus $budget) Wait for next month or change the limit with shellwave analytics budget."
    }
    if ($budget.status -eq 'warning' -or $budget.unpricedRuns) {
        $message = Format-SwBudgetStatus $budget
        if ($script:SwLastBudgetWarning -ne $message) {
            [Console]::Error.WriteLine($message)
            $script:SwLastBudgetWarning = $message
        }
    }
}

function Update-SwRunBudget {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Budget changes are explicitly confirmed by the CLI and support Preview. Accounting runs only for real agent outcomes.')]
    param($Outcome,[decimal]$LimitUsd,[int]$WarningPercent,[switch]$Disable,[switch]$Preview)
    $path = Get-SwDataPath budget.json
    # A replacing writer owns the persistent lock file. Only skip accounting
    # when neither a counter nor its coordination file exists.
    if ($Outcome -and ![IO.File]::Exists($path) -and ![IO.File]::Exists("$path.lock")) { return }
    $lock = $queue = $null
    $entered = $false
    try {
        if (!$Preview) {
            $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
            # Queue local writers in the kernel. Polling the file alone lets a
            # burst of short writes starve a peer for its entire retry window.
            # Keep the file lock for other Windows sessions and older clients.
            $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
            try { $sid = $identity.User.Value } finally { $identity.Dispose() }
            $queue = [Threading.Mutex]::new($false,"Local\ShellWave.CLI.Budget.$sid")
            try { $entered = $queue.WaitOne(15000) }
            catch [Threading.AbandonedMutexException] { $entered = $true }
            if (!$entered) { throw 'Budget writer busy.' }
            $lock = Enter-SwSessionLock -Registry $path
        }
        if ($Disable) {
            $changed = [IO.File]::Exists($path)
            if ($changed -and !$Preview) { [IO.File]::Delete($path) }
            return New-SwResult analytics 0 $(if ($Preview) { 'Would disable the monthly budget and delete its counter.' } else { 'Monthly budget off.' }) @{action='budget'} ($changed -and !$Preview)
        }
        $state = Get-SwRunBudget
        if ($Outcome) {
            if ($null -eq $state.limitUsd) { return }
            $before = Get-SwBudgetStatus $state
            $cost = Get-SwRunNumber $Outcome.cost
            if ($null -eq $cost) { $state.unpricedRuns++ }
            else { $state.spentUsd += [decimal]$cost }
        } else {
            if (!$WarningPercent) { $WarningPercent = $state.warningPercent }
            $changed = $state.limitUsd -ne $LimitUsd -or $state.warningPercent -ne $WarningPercent
            $state.limitUsd = $LimitUsd
            $state.warningPercent = $WarningPercent
            $budget = Get-SwBudgetStatus $state
            $message = Format-SwBudgetStatus $budget
            if ($Preview) { $message = "Preview only. $message" }
            $result = New-SwResult analytics 0 $message @{action='budget';budget=$budget} ($changed -and !$Preview)
            if (!$changed -or $Preview) { return $result }
        }
        Save-SwTextFile -Path $path -Text (ConvertTo-Json -InputObject $state -Compress)
        if (!$Outcome) { return $result }
    } catch {
        if ($Outcome) {
            [Console]::Error.WriteLine('Warning: failed to update budget.json. The reported spend may be incomplete.')
            return
        }
        if ($_.Exception.Message -like '3: Cannot verify*') { throw }
        throw '3: Cannot update budget.json. Check local write permissions, then retry.'
    } finally {
        if ($lock) { $lock.Dispose() }
        if ($entered) { $queue.ReleaseMutex() }
        if ($queue) { $queue.Dispose() }
    }
    # Only a successfully persisted charge reaches here. Notify after unlocking
    # so a slow stderr consumer cannot block another coordinator's accounting.
    $after = Get-SwBudgetStatus $state
    if ($before.status -ne $after.status -or (!$before.unpricedRuns -and $after.unpricedRuns)) {
        $message = Format-SwBudgetStatus $after
        try {
            [Console]::Error.WriteLine($message)
            $script:SwLastBudgetWarning = $message
        } catch { Write-Verbose 'Budget updated but the warning stream was unavailable.' }
    }
}

function Invoke-SwBudgetCommand {
    param([hashtable]$Context)
    $options = $Context.Options
    $words = $Context.Operands
    if ($options.Cwd -or $options.Agent -or $options.Days) { throw '2: The budget applies to all projects and agents for the UTC month. Leave out filters.' }
    if ($words.Count -eq 1) {
        $budget = Get-SwBudgetStatus (Get-SwRunBudget)
        return New-SwResult analytics 0 (Format-SwBudgetStatus $budget) @{action='budget';budget=$budget}
    }
    if (!$options.WhatIf -and !$options.Yes) { throw '2: Changing a budget requires --yes. Preview it with --what-if.' }
    if ($words.Count -eq 2 -and $words[1] -eq 'off') { return Update-SwRunBudget -Disable -Preview:([bool]$options.WhatIf) }
    if ($words.Count -gt 3 -or $words[1] -cnotmatch '\A[0-9]{1,8}(\.[0-9]{1,2})?\z' -or [decimal]$words[1] -le 0) {
        throw '2: Use analytics budget USD [WARNING_PERCENT] --yes with a positive amount and up to two decimal places.'
    }
    $percent = 0
    if ($words.Count -eq 3) {
        if ($words[2] -notmatch '\A([1-9][0-9]?|100)\z') { throw '2: Choose a warning percentage from 1 through 100.' }
        $percent = [int]$words[2]
    }
    Update-SwRunBudget -LimitUsd ([decimal]$words[1]) -WarningPercent $percent -Preview:([bool]$options.WhatIf)
}

function Invoke-SwAnalyticsCommand {
    param([hashtable]$Context)
    $options = $Context.Options
    $action = if ($Context.Operands.Count) { $Context.Operands[0].ToLowerInvariant() } else { 'report' }
    if ($action -eq 'budget') { return Invoke-SwBudgetCommand $Context }
    $teamId = ''
    if ($action -eq 'team') {
        if ($Context.Operands.Count -ne 2 -or $Context.Operands[1] -cnotmatch '\A[a-f0-9]{12}\z') {
            throw '2: Use analytics team ID with the 12-character ID from shellwave tasks list.'
        }
        $teamId = $Context.Operands[1]
    }
    if ($action -notin 'report','search','export','team' -or ($action -notin 'search','team' -and $Context.Operands.Count -gt 1)) {
        throw '2: Use analytics report, team ID, search TEXT, export or budget.'
    }
    $term = (@($Context.Operands | Select-Object -Skip 1) -join ' ').Trim()
    if ($action -eq 'search' -and !$term) { throw '2: Give analytics search a project, agent, command, status or run ID.' }
    if ($options.Agent -and $options.Agent -notin $script:SwRunAgents) { throw '2: Choose claude, codex, grok or opencode for a recorded run.' }
    $days = if ($options.Days) { $options.Days } else { 30 }
    $folder = if ($options.Cwd) { Get-SwSessionDirectory $options.Cwd $Context.StartDirectory }
    $rows = @(foreach ($row in Get-SwRunRecord -Days $days) {
        if ($options.Agent -and $row.agent -ne $options.Agent) { continue }
        if ($folder -and $row.project -ne $folder) { continue }
        if ($teamId -and $row.teamId -cne $teamId) { continue }
        if ($action -eq 'search') {
            $match = $false
            foreach ($field in $row.project,$row.command,$row.status,$row.agent,$row.id,([string]$row.teamId),([string]$row.taskId)) {
                if ($field.IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -ge 0) { $match = $true; break }
            }
            if (!$match) { continue }
        }
        $row
    })
    $message = "$(Format-SwRunCount $rows.Count) in $(Get-SwRunPeriod $days)."
    $data = [ordered]@{action=$action;days=$days;recording=($env:SHELLWAVE_HISTORY -ne 'off')}
    if ($action -eq 'search') {
        $data.total = $rows.Count
        $data.truncated = $rows.Count -gt 200
        if ($data.truncated) { $message += ' Showing the newest 200.'; $rows = $rows[0..199] }
        $data.runs = $rows
        return New-SwResult analytics 0 $message ([pscustomobject]$data)
    }
    $data.total = Measure-SwRunRecord -Agent all -Rows $rows
    $data.agents = @(foreach ($name in $script:SwRunAgents) {
        $own = @($rows | Where-Object agent -eq $name)
        if ($own.Count) { Measure-SwRunRecord -Agent $name -Rows $own }
    })
    $data.projects = @(foreach ($group in ($rows | Group-Object -Property project | Sort-Object -Property Count -Descending)) {
        [pscustomobject]@{project=$group.Name;total=(Measure-SwRunRecord -Agent all -Rows $group.Group)}
    })
    $data.budget = Get-SwBudgetStatus (Get-SwRunBudget)
    $data.note = 'Costs are reported USD estimates. Median times include answered runs only. Interactive sessions are excluded.'
    if ($teamId) {
        $data.teamId = $teamId
        $message = "Team $teamId. $message"
    }
    if ($action -in 'export','team') {
        # Leave provider conversation handles out of a portable report.
        $data.runs = @($rows | Select-Object time,id,project,agent,command,status,seconds,tokens,cost,teamId,taskId)
    }
    New-SwResult analytics 0 $message ([pscustomobject]$data)
}

function Format-SwAnalyticsSummary {
    param($Result,$Capabilities)
    $data = $Result.data
    if ($data.action -eq 'export') { return ConvertTo-Json -InputObject $data -Depth 12 }
    if ($data.action -eq 'search') {
        if (!$data.total) { return 'No matching runs. Try a shorter search or increase --days.' }
        return Format-SwHistorySummary $Result $Capabilities
    }
    if ($data.action -eq 'budget') { return Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities }
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
    if ($data.budget.status -ne 'off') {
        $token = if ($data.budget.status -eq 'ok') { 'dim' } else { 'warn' }
        Format-SwText -Text (Format-SwBudgetStatus $data.budget) -Token $token -Capabilities $Capabilities
    }
    if (!$data.total.runs) { return 'No matching runs. Check filters or run shellwave history.' }
    if ($data.action -eq 'team') {
        foreach ($row in $data.runs) {
            $price = 'cost unreported'
            if ($null -ne $row.cost) { $price = 'USD ' + $row.cost.ToString('0.00####',[cultureinfo]::InvariantCulture) }
            Format-SwText -Text "  $($row.taskId)  $($row.agent)  $($row.status)  $price" -Token text -Capabilities $Capabilities
        }
    }
    foreach ($item in $data.agents) { Format-SwUsageBlock -Title (Get-SwAgentLabel $item.agent) -Item $item -Capabilities $Capabilities }
    foreach ($project in $data.projects) {
        $name = if ($project.project) { $project.project } else { 'No project' }
        Format-SwUsageBlock -Title $name -Item $project.total -Capabilities $Capabilities
    }
    Format-SwUsageBlock -Title 'All matching runs' -Item $data.total -Capabilities $Capabilities
    Format-SwText -Text $data.note -Token dim -Capabilities $Capabilities
}
