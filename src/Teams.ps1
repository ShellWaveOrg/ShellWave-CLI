# One foreground coordinator owns every process. Other terminals can read
# snapshots or request cancellation. Prompts and replies never enter snapshots.
function Read-SwTeamTemplate {
    param([string]$Path,[string]$Directory)
    $json = Read-SwTextFile -Path $Path -Base $Directory -Limit 64KB
    try { $spec = ConvertFrom-SwDocumentJson -Text $json -MaxDepth 4 }
    catch { throw '2: Expected a JSON workflow with unique property names. See docs/TEAMS.md.' }
    if ($spec.tasks -isnot [array] -or $spec.tasks.Count -notin (1..12) -or
        @($spec.PSObject.Properties.Name | Where-Object { $_ -ne 'tasks' }).Count) {
        throw '2: Supply a workflow with a tasks array of 1 to 12 entries.'
    }
    $seen = @{}
    foreach ($item in $spec.tasks) {
        if ($item.id -isnot [string] -or $item.id -cnotmatch '\A[a-z][a-z0-9_-]{0,23}\z' -or $seen.ContainsKey($item.id) -or
            $item.agent -isnot [string] -or $item.agent -cnotin $script:SwRunAgents -or $item.prompt -isnot [string] -or !$item.prompt.Trim() -or
            ($null -ne $item.needs -and $item.needs -isnot [array]) -or
            @($item.PSObject.Properties.Name | Where-Object { $_ -notin 'id','agent','prompt','needs' }).Count) {
            throw '2: Each task needs a unique lowercase id, agent, prompt and optional needs array.'
        }
        $deps = @()
        foreach ($dep in $item.needs) {
            if ($dep -isnot [string] -or $dep -cnotin $seen.Keys -or $dep -in $deps) {
                throw '2: Dependencies must each name a different earlier task.'
            }
            $deps += $dep
        }
        $seen[$item.id] = $true
        [pscustomobject]@{id=$item.id;agent=$item.agent;prompt=$item.prompt;needs=$deps}
    }
}

function Get-SwTeamVote {
    param([object[]]$Tasks)
    # Unanimity requires an explicit vote from every independent reviewer.
    $votes = @(foreach ($task in $Tasks) {
        if ($task.status -eq 'answered' -and $task.text -cmatch '(?:\A|\n)(PASS|CHANGES_REQUIRED)\s*\z') { $Matches[1] }
    })
    if ($votes.Count -lt $Tasks.Count -or $votes.Count -lt 2) { return 'incomplete' }
    if (@($votes | Select-Object -Unique).Count -gt 1) { return 'split' }
    return $votes[0]
}

function Write-SwTeamSnapshot {
    param($State,[string]$Path)
    $snapshot = $State.PSObject.Copy()
    $snapshot.tasks = @($State.tasks | Select-Object id,agent,status,needs,worktree,seconds)
    $target = $Path
    Invoke-SwRunFile { Save-SwTextFile -Path $target -Text (ConvertTo-Json $snapshot -Depth 6 -Compress) }
}

function Read-SwTeamSnapshot {
    param([string]$Id)
    if ($Id -cnotmatch '\A[a-f0-9]{12}\z') { throw '2: Expected a 12-character team ID from shellwave tasks list.' }
    $path = Get-SwDataPath "teams\$Id.json"
    try {
        # Check the lease first. Reading an older running snapshot before the
        # owner's final replace and unlock could falsely report an interruption.
        # The owner holds an exclusive lease. A crash releases it, even if
        # Windows reuses the process ID before the next watch command.
        $active = $false
        if ([IO.File]::Exists("$path.lock")) {
            try { [IO.File]::Open("$path.lock",'Open','Read','ReadWrite').Dispose() }
            catch [IO.IOException] { $active = $true }
        }
        # Allow the scheduler to atomically replace or remove a snapshot while
        # this reader holds the old version open.
        $stream = [IO.File]::Open($path,'Open','Read',[IO.FileShare]::Read -bor [IO.FileShare]::Delete)
        try {
            if ($stream.Length -gt 64KB) { throw 'Invalid record' }
            $reader = [IO.StreamReader]::new($stream)
            try { $json = $reader.ReadToEnd() } finally { $reader.Dispose() }
        } finally { $stream.Dispose() }
        $row = ConvertFrom-Json -InputObject $json -ErrorAction Stop
        if ($row -isnot [pscustomobject] -or $row.id -isnot [string] -or $row.id -cne $Id -or $row.tasks -isnot [array] -or !$row.tasks.Count -or $row.tasks.Count -gt 12) { throw 'Invalid record' }
        if ($row.action -isnot [string] -or $row.action -cnotin 'workflow','review','run' -or
            $row.access -isnot [string] -or $row.access -cnotin 'edit','text','read' -or
            $row.status -isnot [string] -or $row.status -cnotin 'completed','running','cancelled','failed') { throw 'Unknown state' }
        foreach ($field in 'directory','head','consensus','retryOf','base') {
            if ($null -ne $row.$field -and $row.$field -isnot [string]) { throw 'Invalid team metadata' }
        }
        if (($null -ne $row.staged -and $row.staged -isnot [bool]) -or
            ($null -ne $row.started -and $row.started -isnot [string] -and $row.started -isnot [datetime])) { throw 'Invalid team metadata' }
        $seen = @{}
        foreach ($item in $row.tasks) {
            if ($item.id -isnot [string] -or $item.id -cnotmatch '\A[a-z][a-z0-9_-]{0,23}\z' -or
                $item.agent -isnot [string] -or $item.agent -cnotin $script:SwRunAgents -or
                $item.status -isnot [string] -or $item.status -cnotin 'answered','timeout','blocked','waiting','running','failed','cancelled' -or
                ($null -ne $item.worktree -and $item.worktree -isnot [string]) -or
                ($item.worktree -and $item.worktree -cne "team-$Id-$($item.id)")) { throw 'Invalid task' }
            if ($seen.ContainsKey($item.id) -or ($null -ne $item.needs -and $item.needs -isnot [array]) -or
                ($null -ne $item.seconds -and $null -eq (Get-SwRunNumber $item.seconds))) { throw 'Invalid task metadata' }
            foreach ($dep in $item.needs) {
                if ($dep -isnot [string] -or $dep -cnotin $seen.Keys) { throw 'Invalid dependency' }
            }
            $seen[$item.id] = $true
        }
        # Don't render arbitrary properties inserted into a local snapshot.
        $row = $row | Select-Object id,status,action,directory,head,access,started,tasks,consensus,retryOf,staged,base
        $row.tasks = @($row.tasks | Select-Object id,agent,status,needs,worktree,seconds)
    } catch { throw '2: Cannot read this team. Run shellwave tasks list to check the ID.' }
    if ($row.status -eq 'running' -and !$active) {
        $row.status = 'interrupted'
        foreach ($task in $row.tasks) { if ($task.status -in 'waiting','running') { $task.status = 'interrupted' } }
    }
    return $row
}

function Format-SwTeamLine {
    param($State)
    $items = @($State.tasks | ForEach-Object { "$($_.id)=$($_.status)" })
    ConvertTo-SwPlainText -Text "$($State.id) $($State.status)  $($items -join '  ')"
}

function Invoke-SwTeamSchedule {
    param([hashtable]$Context,$State,[hashtable]$Plans,[hashtable]$Agents,[hashtable]$Instructions)
    $path = Get-SwDataPath "teams\$($State.id).json"
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    $lease = [IO.File]::Open("$path.lock",'CreateNew','Write','None')
    $active = @{}
    $prepared = @{}
    $index = @{}
    foreach ($task in $State.tasks) { $index[$task.id] = $task }
    $timeout = Get-SwRunTimeout $Context.Options
    try {
        $State.status = 'running'
        Write-SwTeamSnapshot $State $path
        Write-SwRunNotice $Context "Team $($State.id). Follow with shellwave tasks watch $($State.id)"
        while ($true) {
            $changed = $false
            # Git checkouts may block for minutes. Prepare one wave before
            # launching any children so timeout and cancellation polling continues.
            if ($Plans.Count -and !$active.Count) {
                $prepared.Clear()
                foreach ($task in $State.tasks) {
                    if ($prepared.Count -ge 4 -or [IO.File]::Exists("$path.cancel")) { break }
                    if ($task.status -ne 'waiting') { continue }
                    if ($task.needs | Where-Object { $index[$_].status -ne 'answered' }) { continue }
                    $key = $task.id
                    try {
                        Assert-SwRunBudget
                        $note = New-SwWorktree -Context $Context -Plan $Plans[$key]
                        if ($note) { Write-SwRunNotice $Context $note }
                        $prepared[$key] = $true
                    } catch {
                        $task.status = 'failed'
                        $task.reason = 'Could not prepare the worktree. Run shellwave doctor.'
                        if ($_.Exception.Message -match '^[23]: (.+)$') { $task.reason = $Matches[1] }
                        $changed = $true
                    }
                }
            }
            foreach ($task in $State.tasks) {
                if ([IO.File]::Exists("$path.cancel")) { break }
                $key = $task.id
                if ($task.status -eq 'waiting' -and $active.Count -lt 4) {
                    $parents = @(foreach ($dep in $task.needs) { $index[$dep] })
                    if ($parents | Where-Object status -in 'waiting','running') { continue }
                    if ($Plans.Count -and !$prepared[$key] -and !($parents | Where-Object status -ne 'answered')) { continue }
                    $changed = $true
                    if ($parents | Where-Object status -ne 'answered') {
                        $task.status = 'blocked'
                        $task.reason = 'A prerequisite did not answer.'
                        continue
                    }
                    $prompt = $Instructions[$key]
                    foreach ($parent in $parents) {
                        $prompt = Join-SwPrompt -Instruction $prompt -Material $parent.text -Name "result-$($parent.id)"
                    }
                    if ([Text.Encoding]::UTF8.GetByteCount($prompt) -gt 1MB) {
                        $task.status = 'failed'
                        $task.reason = 'Combined task input exceeds 1 MiB. Reduce the number or length of upstream answers.'
                        continue
                    }
                    $folder = $State.directory
                    try {
                        if ($Plans[$key]) {
                            $folder = $Plans[$key].path
                            if ([IO.File]::Exists("$path.cancel")) { break }
                        }
                        $active[$key] = @{}
                        $null = Start-SwAgentRun -Run $active[$key] -Agent $task.agent -Path $Agents[$task.agent].path -Prompt $prompt -Directory $folder -Access $State.access -TimeoutSeconds $timeout
                        $task.status = 'running'
                    } catch {
                        $active.Remove($key)
                        $task.status = 'failed'
                        $task.reason = 'Could not start this task. Run shellwave doctor.'
                        if ($_.Exception.Message -match '^[23]: (.+)$') { $task.reason = $Matches[1] }
                    }
                }
                if ($task.status -ne 'running') { continue }
                $outcome = Receive-SwAgentRun -Run $active[$key]
                if (!$outcome) { continue }
                $active.Remove($key)
                $changed = $true
                foreach ($field in 'status','seconds','reason','text','tokens','cost') { $task.$field = $outcome.$field }
                Add-SwRunRecord -Command team -Outcome $outcome -Directory $State.directory -TeamId $State.id -TaskId $key
            }
            if ([IO.File]::Exists("$path.cancel")) { break }
            if ($changed) {
                Write-SwTeamSnapshot $State $path
                Write-SwRunNotice $Context (Format-SwTeamLine $State)
            }
            if (!($State.tasks | Where-Object status -in 'waiting','running')) { break }
            if (!$changed) { Start-Sleep -Milliseconds 75 }
        }
    } finally {
        try {
            foreach ($run in $active.Values) { Stop-SwAgentRun -Run $run }
            foreach ($task in $State.tasks) {
                if ($task.status -in 'waiting','running') { $task.status = 'cancelled'; $task.reason = 'Cancelled before completion.' }
            }
            $State.status = 'completed'
            if ($State.tasks | Where-Object status -ne 'answered') { $State.status = 'failed' }
            if ($State.tasks | Where-Object status -eq 'cancelled') { $State.status = 'cancelled' }
            if ($State.action -eq 'review') { $State.consensus = Get-SwTeamVote $State.tasks }
            if ($env:SHELLWAVE_HISTORY -eq 'off') { [IO.File]::Delete($path) }
            else { Write-SwTeamSnapshot $State $path }
        } finally {
            $lease.Dispose()
            [IO.File]::Delete("$path.lock")
            [IO.File]::Delete("$path.cancel")
        }
    }
}


function Invoke-SwTeamCommand {
    param([hashtable]$Context)
    $options = $Context.Options
    $words = @($Context.Operands)
    if ($words[0] -notin 'run','review','workflow') { throw '2: Use team run TEXT, team review or team workflow FILE [TEXT].' }
    $action = $words[0].ToLowerInvariant()
    if ($options.Workspace -and ($options.Agents -or $action -eq 'workflow')) {
        throw '2: Use --workspace instead of --agents with team run or team review only.'
    }
    if (($options.Base -or $options.Staged) -and $action -ne 'review') { throw '2: Use --base or --staged only with team review.' }
    $directory = Get-SwSessionDirectory $options.Cwd $Context.StartDirectory
    $access = 'read'
    if ($options.TextOnly) { $access = 'text' }
    if ($options.Edit) { $access = 'edit' }
    $review = $null
    $preview = ''
    if ($action -eq 'workflow') {
        if ($options.Agents -or !$words[1]) { throw '2: Use team workflow FILE [TEXT]. The file names the agents.' }
        $definitions = @(Read-SwTeamTemplate -Path $words[1] -Directory $Context.StartDirectory)
        # Compare the parsed definitions we will execute. Reopening a file after
        # checking it would allow the recipients to change during a retry.
        if ($Context.RetryOf) {
            $original = $Context.RetryTasks
            $mismatch = '2: Workflow tasks, agents or dependencies changed. Inspect the file and use shellwave team workflow FILE --what-if to preview a new run.'
            if ($original.Count -ne $definitions.Count) { throw $mismatch }
            for ($i = 0; $i -lt $definitions.Count; $i++) {
                $prior = $original[$i]
                $next = $definitions[$i]
                if ($prior.id -cne $next.id -or $prior.agent -cne $next.agent -or
                    ($prior.needs -join ',') -cne ($next.needs -join ',')) { throw $mismatch }
            }
        }
        $brief = ($words | Select-Object -Skip 2) -join ' '
    } else {
        $names = $options.Agents
        if ($options.Workspace) {
            $names = @(Get-SwWorkspaceTeam -Path $options.Workspace -Directory $directory)
        }
        $brief = ($words | Select-Object -Skip 1) -join ' '
        if ($action -eq 'review') {
            if ($words.Count -ne 1 -or $options.Edit -or ($options.Staged -and $options.Base)) {
                throw '2: Use team review [--staged | --base REF] without --edit.'
            }
            $directory = Get-SwChangeRoot $directory
            $scope = 'uncommitted'
            if ($options.Staged) { $scope = 'staged' }
            if ($options.Base) { $scope = 'base' }
            $set = Get-SwChangeSet -Root $directory -Scope $scope -Base $options.Base
            $preview = "$(Format-SwChangePreview $directory $set) $(Get-SwChangeNote $set)".Trim()
            $review = @{scope=$scope;included=$set.included;excluded=$set.excluded;omitted=$set.omitted;binary=$set.binary;diffBytes=[Text.Encoding]::UTF8.GetByteCount($set.text)}
            if (!$set.files) {
                return New-SwResult $Context.Command 0 "Nothing to review. $preview" @{status='empty';review=$review}
            }
            $access = 'text'
            $brief = Join-SwPrompt -Instruction 'Independently review the supplied Git changes for defects. Use only this text. Report evidence, severity and fixes. On the last line write exactly PASS or CHANGES_REQUIRED.' -Material (Get-SwChangeMaterial $set) -Name changes
        } elseif (!$brief.Trim()) { throw '2: Supply the task after team run.' }
        $members = @(Select-SwCompareAgent -Name $names)
        $definitions = @(foreach ($member in $members) {
            [pscustomobject]@{id=$member.agent;agent=$member.agent;needs=@();prompt=''}
        })
    }
    $agents = @{}
    $plans = @{}
    $instructions = @{}
    $id = [guid]::NewGuid().ToString('N').Substring(0,12)
    $head = ''
    $tasks = @(foreach ($def in $definitions) {
        if (!$agents.ContainsKey($def.agent)) {
            $agents[$def.agent] = Select-SwRunAgent $def.agent
            Assert-SwAgentPolicy $def.agent $access
        }
        $instructions[$def.id] = ($def.prompt + [Environment]::NewLine + $brief).Trim()
        $tree = ''
        if ($access -ne 'text') {
            $tree = "team-$id-$($def.id)"
            $plan = Get-SwWorktreePlan -Name $tree -Directory $directory -Base $head
            if ($plan.exists -or !$plan.newBranch) { throw '2: Team worktree name collision. Run the command again.' }
            $head = $plan.head
            $plans[$def.id] = $plan
        }
        [pscustomobject]@{
            id=$def.id;agent=$def.agent;needs=$def.needs;status='waiting';worktree=$tree
            seconds=0;text='';reason='';tokens=$null;cost=$null
        }
    })
    $state = [pscustomobject]@{
        id=$id;status='planned';action=$action;directory=$directory;head=$head;access=$access
        started=[DateTime]::UtcNow.ToString('o');tasks=$tasks;consensus='';retryOf=[string]$Context.RetryOf
        staged=[bool]$options.Staged;base=[string]$options.Base
    }
    $mode = 'in separate temporary folders with reduced tools'
    if ($head) { $mode = "in separate retained Git worktrees at $head ($access access, committed files only)" }
    if ($options.WhatIf) {
        $state | Add-Member -NotePropertyName review -NotePropertyValue $review
        return New-SwResult $Context.Command 0 "Would run $($tasks.Count) tasks $mode. Nothing sent. $preview".Trim() $state
    }
    Assert-SwRunBudget
    Write-SwRunNotice $Context "Running $($tasks.Count) tasks $mode."
    Invoke-SwTeamSchedule -Context $Context -State $state -Plans $plans -Agents $agents -Instructions $instructions
    $state | Add-Member -NotePropertyName review -NotePropertyValue $review
    $answered = @($tasks | Where-Object status -eq 'answered').Count
    $code = 0
    if ($answered -lt $tasks.Count) { $code = 4 }
    if (!$answered) { $code = 1 }
    $message = "Team $id $($state.status). $answered of $($tasks.Count) answered."
    if ($state.consensus) { $message += " Consensus $($state.consensus)." }
    if (!$answered) { $message += ' ' + (($tasks.reason | Select-Object -Unique) -join ' ') }
    $created = @($plans.Values | Where-Object { [IO.Directory]::Exists($_.path) })
    if ($created.Count) {
        $message += " Worktrees kept. Inspect with shellwave worktree list. After saving changes, remove each with shellwave worktree remove NAME --yes."
    }
    New-SwResult $Context.Command $code $message $state ([bool]$created.Count)
}

function Invoke-SwTeamRetry {
    param([hashtable]$Context,$State)
    if ($State.status -notin 'failed','cancelled','interrupted') { throw '2: Retry a failed, cancelled or interrupted team.' }
    $options = $Context.Options.Clone()
    if ($State.access -eq 'edit' -and !$options.Edit) { throw '2: Review the previous worktrees first. Add --edit to retry in new copies.' }
    if ($options.Edit -and $State.access -ne 'edit') { throw '2: Retry cannot add edit access.' }
    if ($State.directory -ne (Get-SwSessionDirectory '' $Context.StartDirectory)) { throw '2: Retry from the original project directory.' }
    $words = @($State.action)
    $options.TextOnly = $State.access -eq 'text'
    if ($State.action -eq 'workflow') {
        if (!$options.File) { throw '2: Supply --file PATH to replay the workflow from the beginning.' }
        $words += $options.File
    } else {
        if ($options.File) { throw '2: Only a workflow retry uses --file.' }
        $options.Agents = ConvertTo-SwOptionValue Agents ($State.tasks.agent -join ',')
        if ($State.action -eq 'review') {
            $options.Staged = [bool]$State.staged
            if ($State.base) { $options.Base = ConvertTo-SwOptionValue Base $State.base }
        }
    }
    $retry = $Context.Clone()
    $retry.Options = $options
    $retry.Operands = $words + @($Context.Operands | Select-Object -Skip 2)
    $retry.RetryOf = $State.id
    $retry.RetryTasks = $State.tasks
    return Invoke-SwTeamCommand $retry
}

function Format-SwTaskFrame {
    param($State,$Capabilities,[int]$Width,[int]$Height)
    if ($Width -lt 80 -or $Height -lt 24) {
        $notice = 'Resize to 80x24. Q exits.'
        return $notice.Substring(0,[Math]::Min($notice.Length,[Math]::Max(0,$Width-1)))
    }
    $page = @{Width=[Math]::Min(100,$Width-1);Capabilities=$Capabilities}
    $rows = @(foreach ($item in $State.tasks) {
        $token = 'dim'
        if ($item.status -eq 'answered') { $token = 'ok' }
        elseif ($item.status -eq 'running') { $token = 'accent' }
        elseif ($item.status -ne 'waiting') { $token = 'warn' }
        Format-SwCardRow -Cells @(@('',2,''),@($item.id,26,'heading'),@($item.agent,14,'dim'),@($item.status,0,$token)) @page
    })
    $done = @($State.tasks | Where-Object status -notin 'waiting','running').Count
    Format-SwCard -Title @("Team $($State.id)",'heading') -Rows $rows -Status @("$done of $($State.tasks.Count) finished",'dim') @page
    Format-SwText -Text '  Q or Esc closes this view. The team keeps running.' -Token dim -Capabilities $Capabilities
}

function Get-SwTeamActivity {
    param($Previous)
    # Enumerate coordinator leases, never the full history. Recheck each previously
    # running team once after its lease disappears to capture the final result.
    $dir = Get-SwDataPath teams
    $ids = @{}
    if ([IO.Directory]::Exists($dir)) {
        foreach ($path in [IO.Directory]::EnumerateFiles($dir,'*.json.lock')) {
            if ([IO.Path]::GetFileName($path) -cmatch '\A([0-9a-f]{12})\.json\.lock\z') { $ids[$Matches[1]] = $true }
        }
    }
    $rows = @{}
    foreach ($team in $Previous.teams) {
        $rows[$team.id] = $team
        if ($team.status -eq 'running') { $ids[$team.id] = $true }
    }
    foreach ($id in $ids.Keys) {
        try { $team = Read-SwTeamSnapshot $id }
        catch {
            if ($rows.ContainsKey($id)) {
                $status = 'unavailable'
                if (![IO.File]::Exists((Get-SwDataPath "teams\$id.json"))) { $status = 'removed' }
                $rows[$id] = @{id=$id;status=$status;tasks=@()}
            }
            continue
        }
        if ($team.status -ne 'running' -and !$rows.ContainsKey($id)) { continue }
        $rows[$id] = [pscustomobject]@{
            id=$id;status=$team.status;action=$team.action
            tasks=@($team.tasks | Select-Object id,agent,status)
        }
    }
    $teams = @($rows.Values | Sort-Object id)
    $running = @($teams | Where-Object status -eq 'running').Count
    return @{teams=$teams;running=$running}
}

function Get-SwLastActivityPage {
    param($Activity,[int]$Height)
    $count = 0
    foreach ($team in $Activity.teams) { if ($team.status -eq 'running') { $count += $team.tasks.Count } }
    return [int][Math]::Floor([Math]::Max(0,$count-1) / [Math]::Max(1,$Height-8))
}

function Format-SwActivityFrame {
    param($Activity,$Capabilities,[int]$Width,[int]$Height,[int]$PageIndex)
    if ($Width -lt 80 -or $Height -lt 24) {
        return Format-SwTaskFrame -Capabilities $Capabilities -Width $Width -Height $Height
    }
    $page = @{Width=[Math]::Min(100,$Width-1);Capabilities=$Capabilities}
    $size = $Height - 8
    $tasks = @(foreach ($team in $Activity.teams) {
        if ($team.status -eq 'running') {
            foreach ($item in $team.tasks) { @{team=$team.id;task=$item} }
        }
    })
    $pages = [Math]::Max(1,[int][Math]::Ceiling($tasks.Count / $size))
    $number = [Math]::Min($PageIndex,$pages-1)
    $rows = @(for ($i=$number*$size; $i -lt [Math]::Min($tasks.Count,($number+1)*$size); $i++) {
        $item = $tasks[$i].task
        $token = 'warn'
        if ($item.status -eq 'answered') { $token = 'ok' }
        elseif ($item.status -eq 'running') { $token = 'accent' }
        elseif ($item.status -eq 'waiting') { $token = 'dim' }
        Format-SwCardRow -Cells @(@('',2,''),@($tasks[$i].team,15,'dim'),@($item.id,26,'heading'),@($item.agent,12,'text'),@($item.status,0,$token)) @page
    })
    if ($tasks.Count) {
        $heading = Format-SwCardRow -Cells @(@('',2,''),@('Team',15,'dim'),@('Task',26,'dim'),@('Agent',12,'dim'),@('Status',0,'dim')) @page
        $rows = @($heading) + $rows
    } else {
        $note = 'No active teams. Start a team in another terminal to see it here.'
        if (!$Activity) { $note = 'Reading team activity...' }
        elseif ($Activity.failed) { $note = 'Could not read team activity. Retrying...' }
        $rows = @(Format-SwCardRow -Cells @(@('',2,''),@($note,0,'dim')) @page)
    }
    $label = "$($Activity.running) active teams"
    if (!$Activity -or $Activity.failed) { $label = '' }
    if ($Activity.running -eq 1) { $label = '1 active team' }
    Format-SwCard -Title @('Agent activity','heading') -Rows $rows -Status @($label,'accent') @page
    Format-SwText -Text "  Page $($number+1)/$pages  Left/Right pages  Q or Esc closes this view." -Token dim -Capabilities $Capabilities
}

function Invoke-SwTaskDashboard {
    param($State,$Context,[int]$TimeoutSeconds,[switch]$All)
    $caps = $Context.Capabilities
    $interactive = $caps.interactive -and $caps.vt -and !$Context.Options.Json -and !$Context.Options.Quiet -and
        (Test-SwTuiConsole -Capabilities $caps)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $last = $null
    $id = $State.id
    $page = 0
    $seen = @{}
    $code = 0
    $message = ''
    if ($interactive) { $previous = [Console]::TreatControlCAsInput }
    try {
        if ($interactive) { Write-SwTuiMode -Capabilities $caps -Active $true -Previous $previous }
        while (($All -and $State.running) -or (!$All -and $State.status -eq 'running')) {
            if ($interactive) {
                $w = [Console]::WindowWidth
                $h = [Console]::WindowHeight
                if ($w -ne $caps.width -or $h -ne $caps.height) {
                    if ($last -and $h -gt 0) {
                        Write-SwScreen -Rows ([string[]]@('') * [Math]::Min($h,$last.Count)) -Previous $null -Capabilities $caps
                    }
                    $last = $null
                    $caps.width = $w
                    $caps.height = $h
                    $page = 0
                }
                if ($All) {
                    $page = [Math]::Min($page,(Get-SwLastActivityPage $State $h))
                    $frame = @(Format-SwActivityFrame -Activity $State -Capabilities $caps -Width $w -Height $h -PageIndex $page)
                } else { $frame = @(Format-SwTaskFrame -State $State -Capabilities $caps -Width $w -Height $h) }
                if ($last.Count -gt $frame.Count) { $frame += @('') * ($last.Count-$frame.Count) }
                Write-SwScreen -Rows $frame -Previous $last -Capabilities $caps
                $last = $frame
                if ([Console]::KeyAvailable) {
                    $key = [Console]::ReadKey($true)
                    if ($key.Key -in 'Q','Escape' -or $key.KeyChar -eq [char]3) {
                        $message = 'Stopped watching. Work continues.'
                        break
                    }
                    if ($key.Key -in 'RightArrow','PageDown') { $page++ }
                    if ($key.Key -in 'LeftArrow','PageUp') { $page = [Math]::Max(0,$page-1) }
                }
            } elseif (!$Context.Options.Json -and !$Context.Options.Quiet) {
                $teams = @($State)
                if ($All) { $teams = $State.teams }
                foreach ($team in $teams) {
                    $line = Format-SwTeamLine $team
                    if ($line -ne $seen[$team.id]) { Write-SwRunNotice $Context $line; $seen[$team.id] = $line }
                }
            }
            if ($clock.Elapsed.TotalSeconds -ge $TimeoutSeconds) {
                $message = "Stopped watching after $TimeoutSeconds seconds. Work continues."
                $code = 1
                break
            }
            Start-Sleep -Milliseconds 250
            if ($All) { $State = Get-SwTeamActivity $State }
            elseif (![IO.File]::Exists((Get-SwDataPath "teams\$id.json"))) {
                return New-SwResult tasks 0 "Team $id stopped reporting. Its snapshot was removed." @{status='removed';id=$id}
            } else { $State = Read-SwTeamSnapshot $id }
        }
    } finally {
        if ($interactive) { Write-SwTuiMode -Capabilities $caps -Active $false -Previous $previous }
    }
    if (!$message) {
        if ($All) { $message = "Finished watching $($State.teams.Count) teams." }
        else { $message = Format-SwTeamLine $State }
    }
    New-SwResult tasks $code $message $State
}

function Invoke-SwTasksCommand {
    param([hashtable]$Context)
    $options = $Context.Options
    $words = @($Context.Operands)
    $action = 'list'
    if ($words.Count) { $action = $words[0].ToLowerInvariant() }
    $id = $words[1]
    if ($action -notin 'list','watch','cancel','retry' -or ($action -eq 'list' -and $id) -or
        ($action -ne 'retry' -and ($words.Count -gt 2 -or $options.Edit -or $options.File)) -or
        ($action -in 'cancel','retry' -and !$id) -or ($options.Timeout -and $action -notin 'watch','retry')) {
        throw '2: Use tasks list, watch [ID | all], cancel ID or retry ID [TEXT].'
    }
    if ($action -eq 'watch' -and $id -eq 'all') {
        $activity = Get-SwTeamActivity
        if (!$activity.running) { return New-SwResult tasks 0 'No teams running. Use shellwave team run TEXT to start one.' $activity }
        if ($options.WhatIf) { return New-SwResult tasks 0 "Would watch $($activity.running) teams." $activity }
        return Invoke-SwTaskDashboard -State $activity -Context $Context -TimeoutSeconds (Get-SwRunTimeout $options) -All
    }
    if (!$id -and $action -eq 'watch') {
        # A slow team can fall outside the fifty most recent snapshots.
        # Check live leases first, then fall back to recent history.
        $live = (Get-SwTeamActivity).teams
        if ($live.Count) {
            $latest = $live | Sort-Object {
                [IO.File]::GetLastWriteTimeUtc((Get-SwDataPath "teams\$($_.id).json"))
            } -Descending | Select-Object -First 1
            $id = $latest.id
        }
    }
    if (!$id) {
        $dir = Get-SwDataPath teams
        $recent = @()
        if ([IO.Directory]::Exists($dir)) {
            $recent = @(foreach ($file in ([IO.DirectoryInfo]::new($dir).GetFiles('*.json') | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 50)) {
                try { Read-SwTeamSnapshot $file.BaseName } catch { Write-Verbose 'Skipped an unreadable team record.' }
            })
        }
        if ($action -eq 'list' -or !$recent.Count) {
            $message = "Recent teams $($recent.Count)."
            if (!$recent.Count) { $message = 'No teams yet. Use shellwave team run TEXT in a Git project.' }
            return New-SwResult tasks 0 $message @{teams=$recent}
        }
        $current = $recent | Where-Object status -eq 'running' | Select-Object -First 1
        $id = $recent[0].id
        if ($current) { $id = $current.id }
    }
    $state = Read-SwTeamSnapshot $id
    if ($action -eq 'retry') { return Invoke-SwTeamRetry $Context $state }
    if ($action -eq 'cancel' -and $state.status -eq 'running') {
        if ($options.WhatIf) { return New-SwResult tasks 0 "Would request cancellation of $id." $state }
        Save-SwTextFile -Path (Get-SwDataPath "teams\$id.json.cancel") -Text 'cancel'
        return New-SwResult tasks 0 "Cancellation requested for $id. Check shellwave tasks watch $id." $state $true
    }
    if ($action -eq 'watch' -and !$options.WhatIf -and $state.status -eq 'running') {
        return Invoke-SwTaskDashboard -State $state -Context $Context -TimeoutSeconds (Get-SwRunTimeout $options)
    }
    New-SwResult tasks 0 (Format-SwTeamLine $state) $state
}

function Format-SwTeamSummary {
    param($Result,$Capabilities)
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
    foreach ($task in $Result.data.tasks) {
        $title = "$($task.id)  $($task.agent)  $($task.status)  $($task.worktree)"
        Format-SwText -Text (ConvertTo-SwPlainText $title.Trim()) -Token heading -Capabilities $Capabilities
        if ($task.text) { ConvertTo-SwAnswerText $task.text }
        if ($task.reason) { Format-SwText -Text $task.reason -Token warn -Capabilities $Capabilities }
    }
}

function Format-SwTasksSummary {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns','',Justification='Paired with the tasks command.')]
    param($Result,$Capabilities)
    if ($Result.data.action) { return Format-SwTeamSummary $Result $Capabilities }
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
    foreach ($row in $Result.data.teams) {
        Format-SwText -Text (Format-SwTeamLine $row) -Token text -Capabilities $Capabilities
    }
}
