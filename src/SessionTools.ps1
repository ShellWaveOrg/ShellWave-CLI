# Labels, search and scripted control for the records in Sessions.ps1.
function ConvertTo-SwSessionLine {
    param([AllowEmptyString()][string]$Text,[int]$Limit)
    # One line. In a terminal, a line break could submit the text too early.
    $clean = (ConvertTo-SwPlainText -Text ($Text -replace '[\r\n\t]+',' ')).Trim()
    if (!$clean) { throw '2: Add some text.' }
    if ($clean.Length -gt $Limit) { throw "2: Use at most $Limit characters." }
    return $clean
}

function Find-SwSessionRecord {
    param($Database,[string]$Target)
    # An ID always wins. A name works while only one session has it.
    $found = @($Database.sessions | Where-Object { $_.id -eq $Target })
    if (!$found.Count) { $found = @($Database.sessions | Where-Object { $_.name -and $_.name -eq $Target }) }
    if (!$found.Count) { throw '2: Unknown session. Run shellwave session list.' }
    if ($found.Count -gt 1) { throw '2: More than one session has that name. Use the ID from shellwave session list.' }
    return $found[0]
}

function Get-SwSessionTerminal {
    param($Record,$Database)
    # Returns {pane,activity} for a running session, or nothing once its terminal closed.
    $snapshot = Get-SwSessionSnapshot $Database
    $row = Get-SwSessionRow -Record $Record -Database $Database -Snapshot $snapshot
    if ($row.state -eq 'unknown') { throw '3: Session host unavailable. Check Herdr before retrying.' }
    if ($row.state -ne 'live') { return }
    $pane = $snapshot.panes[$Record.terminal]
    if ($pane.agent -and $pane.agent -cne $Record.agent) {
        throw "3: A different agent runs in this terminal now. Run shellwave session attach $($Record.id) to look."
    }
    return [pscustomobject]@{pane=$pane;activity=$row.activity}
}

function Read-SwSessionScreen {
    param($Server,$Pane,[string[]]$Options)
    Assert-SwHerdrPane -Server $Server -Pane $Pane
    # Herdr may scroll an idle full-screen agent to collect older lines, so allow more time.
    $reply = Invoke-SwHerdr $Server (@('pane','read',$Pane.pane_id) + $Options) -Raw -TimeoutSeconds 25
    if ($reply.exitCode -ne 0 -or $reply.overflow) { throw '3: Herdr could not read this terminal. Check shellwave session list.' }
    return (ConvertTo-SwAnswerText -Text $reply.stdout).TrimEnd()
}

function Test-SwSessionQuestion {
    param([AllowEmptyString()][string]$Text)
    # Herdr reports an approval screen it does not recognize as idle. Look for a
    # menu or a yes/no question near the bottom, so send never answers one.
    $lines = @($Text -split "`n" | Where-Object { $_.Trim() } | Select-Object -Last 20)
    if (($lines -join "`n") -match '(?i)[(\[]y(es)?/no?[)\]]|\ballow once\b|\benter to (confirm|select|approve)\b|\bpermission required\b') { return $true }
    # An earlier message can look like one selected option. A menu also shows the option
    # before or after it, often below a line of description.
    $options = @(foreach ($line in $lines) {
        if ($line -match '^\W*(\d{1,4})[.)](\s|$)') {
            @{number=[int]$Matches[1];selected=$line -match '^[\s|\u2502\u2503]*[>\u276f\u203a\u25b8\u25b6\u2192]\s*\d'}
        }
    })
    for ($i = 0; $i -lt $options.Count; $i++) {
        if (!$options[$i].selected) { continue }
        if ($i -and $options[$i - 1].number -eq $options[$i].number - 1) { return $true }
        if ($i + 1 -lt $options.Count -and $options[$i + 1].number -eq $options[$i].number + 1) { return $true }
    }
    return $false
}

function Send-SwSessionText {
    param($Record,$Database,[string]$Text,[bool]$Preview)
    # Returns the activity seen before sending, or a finished result.
    $id = $Record.id
    $label = Get-SwAgentLabel $Record.agent
    $live = Get-SwSessionTerminal -Record $Record -Database $Database
    if (!$live) { throw "2: This session has stopped. Run shellwave session resume $id." }
    $blocked = "2: $label is waiting for your answer. Run shellwave session attach $id to reply."
    if ($live.activity -eq 'blocked') { throw $blocked }
    if ($live.activity -eq 'working') { throw "2: $label is still working. Run shellwave session wait $id, then send again." }
    if ($live.activity -cnotin 'idle','done' -or $live.pane.agent -cne $Record.agent) {
        throw "2: Herdr cannot tell whether $label is ready. Run shellwave session attach $id to reply."
    }
    if (Test-SwSessionQuestion -Text (Read-SwSessionScreen -Server $Database.server -Pane $live.pane -Options '--source','visible')) {
        throw "2: $label may be waiting for your answer. Run shellwave session read $id to check, or shellwave session attach $id to reply."
    }
    if ($Preview) { return New-SwResult session 0 "Would send $($Text.Length) characters to $label in $id. Nothing was sent." @{id=$id;activity=$live.activity} }
    # Herdr reads --session, --remote and similar words anywhere on its command line.
    if ($Text.StartsWith('-')) { $Text = " $Text" }
    Assert-SwHerdrPane -Server $Database.server -Pane $live.pane
    $reply = Invoke-SwHerdr $Database.server @('agent','prompt',$live.pane.pane_id,$Text) -Raw -TimeoutSeconds 10
    $answer = $null
    foreach ($json in $reply.stdout,$reply.stderr) {
        if (!([string]$json).TrimStart().StartsWith('{')) { continue }
        try { $answer = ConvertFrom-Json -InputObject $json -ErrorAction Stop; break } catch { Write-Verbose 'Unexpected Herdr reply.' }
    }
    if ($reply.exitCode -eq 0 -and $answer.result.type -ceq 'agent_prompted' -and $answer.result.agent.terminal_id -ceq $Record.terminal) { return $live.activity }
    # Herdr checks these before it types anything.
    if ($answer.error.code -ceq 'agent_blocked') { throw $blocked }
    if ($answer.error.code -cin 'agent_not_ready','agent_not_found','server_not_running') { throw "3: $label is not ready for text. Nothing was sent." }
    New-SwResult session 1 "Could not confirm that the text was sent. Run shellwave session read $id before sending again." @{id=$id} $true
}

function Wait-SwSessionActivity {
    param($Record,$Database,[string[]]$Until,[int]$TimeoutSeconds)
    # Holds no lock. The record and server are fixed, and a closed terminal ends the wait.
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $missed = 0
    while ($true) {
        $activity = 'unknown'
        try {
            $live = Get-SwSessionTerminal -Record $Record -Database $Database
            $missed = 0
            $activity = if ($live) { $live.activity } else { 'stopped' }
        } catch {
            # One lost reply says nothing about the agent.
            $missed++
            if ($missed -ge 5) { throw }
        }
        $found = $activity -cin ($Until + 'stopped')
        $seconds = [int]$clock.Elapsed.TotalSeconds
        if ($found -or $seconds -ge $TimeoutSeconds) { return [pscustomobject]@{activity=$activity;found=$found;seconds=$seconds} }
        Start-Sleep -Milliseconds 1000
    }
}

function Invoke-SwSessionTool {
    param([hashtable]$Context)
    $options = $Context.Options
    $action = $Context.Operands[0]
    $target = [string]$Context.Operands[1]
    $first = if ($action -eq 'find') { 1 } else { 2 }
    $text = (@($Context.Operands | Select-Object -Skip $first) -join ' ').Trim()
    $limit = @{rename=60;note=500;send=4000}[$action]
    if ($limit) { $text = ConvertTo-SwSessionLine -Text $text -Limit $limit }
    $registry = Get-SwDataPath 'sessions.json'
    $preview = [bool]$options.WhatIf
    $lock = $null
    try {
        if (!$preview) {
            $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($registry))
            $lock = Enter-SwSessionLock $registry
        }
        $db = Read-SwRegistryFile $registry
        if ($action -ne 'find') {
            $record = Find-SwSessionRecord -Database $db -Target $target
            $id = $record.id
            $label = Get-SwAgentLabel $record.agent
        }
        if ($action -in 'rename','note') {
            # A label shaped like an ID could later select the wrong session.
            if ($action -eq 'rename' -and $text -match '\A[0-9a-f]{12}\z') { throw '2: Choose a name that does not look like a session ID.' }
            # PowerShell 7 reads JSON text that starts like a timestamp as a date, not as text.
            $text = $text -replace '\A(\d{4}-\d\d-\d\d)T(?=\d)','$1 ' -replace '\A/(?=Date\()',''
            $field = @{rename='name';note='note'}[$action]
            $done = @{rename="Renamed $id to $text.";note="Saved the note for $id."}[$action]
            if ($preview) { return New-SwResult session 0 "Would $action $id. Nothing was changed." @{id=$id} }
            $changed = $record.$field -cne $text
            if ($changed) {
                Add-Member -InputObject $record -NotePropertyName $field -NotePropertyValue $text -Force
                Write-SwRegistryFile $registry $db
            }
            return New-SwResult session 0 $done @{id=$id;$field=$text} $changed
        }
        if ($action -ne 'find' -and $record.backend -ne 'herdr') {
            throw '2: This session runs in its own console. Read, send and wait need a Herdr session.'
        }
        if ($action -eq 'wait' -and $record.agent -eq 'goose') { throw "2: Herdr cannot tell when Goose is finished. Run shellwave session read $id to check." }
        if ($action -eq 'send') {
            Assert-SwAgentPolicy $record.agent session
            # Keep the lock until the text is delivered, so two senders cannot overlap.
            $before = Send-SwSessionText -Record $record -Database $db -Text $text -Preview $preview
            if ($before -isnot [string]) { return $before }
        }
    } finally { if ($lock) { $lock.Dispose() } }

    switch ($action) {
        'find' {
            $found = @(foreach ($item in $db.sessions) {
                $hit = @($item.id,$item.name,$item.note,$item.agent,$item.cwd | Where-Object { $_ -and $_.IndexOf($text,[StringComparison]::OrdinalIgnoreCase) -ge 0 })
                if ($hit.Count) { $item }
            })
            if (!$found.Count) { return New-SwResult session 0 'No matching sessions.' @{sessions=@()} }
            $snapshot = Get-SwSessionSnapshot $db
            $rows = @(foreach ($item in $found) { Get-SwSessionRow -Record $item -Database $db -Snapshot $snapshot })
            return New-SwResult session 0 "$($rows.Count) matching session(s)." @{sessions=$rows}
        }
        'read' {
            $count = if ($options.Lines) { [int]$options.Lines } else { 60 }
            $live = Get-SwSessionTerminal -Record $record -Database $db
            if (!$live) { throw "2: This session has stopped. Run shellwave session resume $id." }
            if ($preview) { return New-SwResult session 0 "Would read the last $count lines of $id." @{id=$id} }
            $screen = Read-SwSessionScreen -Server $db.server -Pane $live.pane -Options '--source','recent-unwrapped','--lines',"$count"
            $lines = @($screen -split "`n" | Select-Object -Last $count)
            $total = if ($screen) { $lines.Count } else { 0 }
            $message = if ($total) { "Read $total line(s) from $id." } else { "The terminal of $id is empty." }
            return New-SwResult session 0 $message @{id=$id;activity=$live.activity;lines=$total;text=($lines -join "`n")}
        }
        'send' {
            # The agent needs a moment to react. Without this, a wait right after
            # send would still see the old idle state and return at once.
            $seen = 'unknown'
            $until = @('working','blocked') + @(if ($before -eq 'idle') { 'done' })
            try { $seen = (Wait-SwSessionActivity -Record $record -Database $db -Until $until -TimeoutSeconds 5).activity }
            catch { Write-Verbose 'The text was sent. Its effect is not known yet.' }
            $next = switch ($seen) {
                'working' { "It is working. Run shellwave session wait $id." }
                'blocked' { "It needs your answer. Run shellwave session attach $id." }
                'stopped' { 'The session has stopped since.' }
                # After an earlier done, this can still be the old state.
                { $_ -eq 'done' -and $before -eq 'idle' } { "It has finished. Run shellwave session read $id." }
                default { "No activity seen yet. Run shellwave session read $id." }
            }
            return New-SwResult session 0 "Sent to $label in $id. $next" @{id=$id;activity=$seen} $true
        }
        'wait' {
            $timeout = if ($options.Timeout) { [int]$options.Timeout } else { 1800 }
            if ($preview) { return New-SwResult session 0 "Would wait up to $timeout s for $label in $id." @{id=$id} }
            Write-SwRunNotice -Context $Context -Message "Waiting for $label in $id. Press Ctrl+C to stop waiting."
            try { $wait = Wait-SwSessionActivity -Record $record -Database $db -Until 'idle','done','blocked' -TimeoutSeconds $timeout }
            finally { if ($options.Notify) { [Console]::Error.Write([char]7) } }
            $data = @{id=$id;state=$wait.activity;seconds=$wait.seconds;timedOut=!$wait.found}
            if (!$wait.found) { return New-SwResult session 1 "$label did not finish within $timeout s. Run shellwave session read $id to check." $data }
            $message = switch ($wait.activity) {
                'blocked' { "$label needs your answer. Run shellwave session attach $id." }
                'stopped' { "Session $id has stopped." }
                default { "$label is ready for you ($($wait.activity)). Run shellwave session read $id." }
            }
            return New-SwResult session 0 $message $data
        }
    }
}
