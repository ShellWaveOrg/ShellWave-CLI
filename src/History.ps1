# Keeps a small local list of finished agent runs for history and usage.
# A record holds numbers, names and the project folder. It never holds a question,
# an answer or a file name. SHELLWAVE_HISTORY=off stops recording.
function Invoke-SwRunFile {
    param([scriptblock]$Action)
    # Another terminal can hold the file for a moment. Give up after about a second.
    for ($attempt = 1; ; $attempt++) {
        try { return & $Action }
        catch {
            if ($attempt -ge 40) { throw }
            Start-Sleep -Milliseconds (Get-Random -Minimum 5 -Maximum 40)
        }
    }
}

function Add-SwRunRecord {
    param([string]$Command,$Outcome,[string]$Directory,[string]$TeamId,[string]$TaskId)
    # Never throws. A run that cannot be recorded must not cost the user an answer.
    if (!$Outcome -or !$Command) { return }
    try {
        if (!(Get-SwCommandSpec -Name $Command)) { return }
        if ([IO.File]::Exists((Get-SwDataPath budget.json))) { Update-SwRunBudget -Outcome $Outcome }
        if ($env:SHELLWAVE_HISTORY -eq 'off') { return }
        $tokens = $null
        if ($Outcome.tokens) { $tokens = [ordered]@{input=$Outcome.tokens.input;output=$Outcome.tokens.output} }
        $record = [ordered]@{
            time=[datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ',[cultureinfo]::InvariantCulture)
            id=[guid]::NewGuid().ToString('N').Substring(0,12); command=$Command; agent=[string]$Outcome.agent; status=[string]$Outcome.status
            seconds=$Outcome.seconds; tokens=$tokens; cost=$Outcome.cost; project=$Directory; conversation=[string]$Outcome.conversation
        }
        if ($Command -eq 'team' -and $TeamId -cmatch '\A[a-f0-9]{12}\z' -and $TaskId -cmatch '\A[a-z][a-z0-9_-]{0,23}\z') {
            $record.teamId = $TeamId
            $record.taskId = $TaskId
        }
        $line = [Text.UTF8Encoding]::new($false).GetBytes((ConvertTo-Json -InputObject $record -Compress) + "`n")
        $path = Get-SwDataPath runs.jsonl
        $old = Get-SwDataPath runs.1.jsonl
        $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        Invoke-SwRunFile {
            # One writer at a time. Sharing delete lets this writer rename the file it holds.
            $file = [IO.File]::Open($path,'OpenOrCreate','ReadWrite','Delete')
            try {
                if ($file.Length + $line.Length -gt 1MB) {
                    [IO.File]::Delete($old)
                    [IO.File]::Move($path,$old)
                    $file.Dispose()
                    $file = [IO.File]::Open($path,'OpenOrCreate','ReadWrite','Delete')
                }
                if ($file.Length) {
                    # Do not join this record to a line that a crash cut short.
                    $null = $file.Seek(-1,'End')
                    if ($file.ReadByte() -ne 10) { $file.WriteByte(10) }
                }
                $file.Write($line,0,$line.Length)
            } finally { $file.Dispose() }
        }
    } catch { Write-Verbose 'The run was not recorded.' }
}

function ConvertFrom-SwRunRecord {
    param([string]$Line)
    # Returns nothing for a damaged line. Other lines stay readable.
    try {
        $entry = ConvertFrom-Json -InputObject $Line -ErrorAction Stop
        # PowerShell 7 already turns the text into a date.
        $time = $entry.time
        if ($time -isnot [datetime]) { $time = [DateTimeOffset]::Parse($time,[cultureinfo]::InvariantCulture).UtcDateTime }
        if ($entry.id -cnotmatch '\A[a-f0-9]{12}\z' -or $entry.agent -cnotin $script:SwRunAgents) { return }
        if (!$entry.command -or !(Get-SwCommandSpec -Name $entry.command)) { return }
        $in = Get-SwRunNumber $entry.tokens.input
        $out = Get-SwRunNumber $entry.tokens.output
        $tokens = $null
        if ($null -ne $in -or $null -ne $out) {
            if ($null -ne $in) { $in = [long]$in }
            if ($null -ne $out) { $out = [long]$out }
            $tokens = [pscustomobject]@{input=$in;output=$out}
        }
        $conversation = [string]$entry.conversation
        if ($conversation -cnotmatch '\A[a-zA-Z0-9][a-zA-Z0-9_-]{0,127}\z') { $conversation = '' }
        $record = [ordered]@{
            time=$time.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ',[cultureinfo]::InvariantCulture); id=$entry.id
            command=$entry.command; agent=$entry.agent; status=$(if ($entry.status -cin 'answered','timeout') { $entry.status } else { 'failed' })
            seconds=(Get-SwRunNumber $entry.seconds); tokens=$tokens; cost=(Get-SwRunNumber $entry.cost)
            project=[string]$entry.project; conversation=$conversation
        }
        if ($entry.command -eq 'team' -and $entry.teamId -is [string] -and $entry.taskId -is [string] -and
            $entry.teamId -cmatch '\A[a-f0-9]{12}\z' -and $entry.taskId -cmatch '\A[a-z][a-z0-9_-]{0,23}\z') {
            $record.teamId = $entry.teamId
            $record.taskId = $entry.taskId
        }
        return [pscustomobject]$record
    } catch { return }
}

function Get-SwRunRecord {
    param([int]$Days)
    # Newest first. Read the current file before the old one: if a writer rotates in
    # between, records appear twice and are dropped by ID instead of going missing.
    try {
        $texts = foreach ($name in 'runs.jsonl','runs.1.jsonl') {
            $path = Get-SwDataPath $name
            Invoke-SwRunFile {
                if (![IO.File]::Exists($path)) { return }
                $file = [IO.File]::Open($path,'Open','Read','ReadWrite,Delete')
                try { [IO.StreamReader]::new($file).ReadToEnd() } finally { $file.Dispose() }
            }
        }
    } catch { throw '3: Cannot read the run history. Close other programs that use it, then try again.' }
    $since = [datetime]::UtcNow.AddDays(-$Days).ToString('yyyy-MM-ddTHH:mm:ss.fffZ',[cultureinfo]::InvariantCulture)
    $seen = [Collections.Generic.HashSet[string]]::new()
    $rows = foreach ($text in $texts) {
        foreach ($line in $text.Split([char]10)) {
            # Every line starts with its time. Skip old ones before the slower parsing.
            if (!$line.StartsWith('{"time":"',[StringComparison]::Ordinal) -or [string]::CompareOrdinal($line,9,$since,0,24) -lt 0) { continue }
            $row = ConvertFrom-SwRunRecord -Line $line
            if ($row -and $seen.Add($row.id)) { $row }
        }
    }
    $rows | Sort-Object -Property time -Descending
}

function Get-SwRunPeriod {
    param([int]$Days)
    if ($Days -eq 1) { return 'the last day' }
    return "the last $Days days"
}

function Format-SwRunCount {
    param([int]$Count)
    if ($Count -eq 1) { return '1 run' }
    return '{0:N0} runs' -f $Count
}

function Get-SwRunEmptyHint {
    if ($env:SHELLWAVE_HISTORY -eq 'off') { return 'Recording is off because SHELLWAVE_HISTORY is set to off.' }
    return 'A run appears here after you use ask, explain, compare, review, team or commit-message.'
}

function Get-SwRunContinuation {
    param([AllowEmptyCollection()][object[]]$Rows)
    # Only ask holds a conversation worth continuing. Other commands can run in a
    # temporary folder that no longer exists, and agents look conversations up by folder.
    foreach ($row in $Rows) {
        if ($row.command -ne 'ask' -or $row.status -ne 'answered' -or !$row.conversation) { continue }
        # Leave out folders the shell would read differently, even inside quotes.
        if ($row.project -notmatch '\A[A-Za-z]:\\[^\x00-\x1f"%$`]*\z' -or ![IO.Directory]::Exists($row.project)) { continue }
        $folder = $row.project
        if ($folder -notmatch '\A[A-Za-z0-9:\\._-]+\z') { $folder = """$folder""" }
        return "shellwave session start $($row.agent) --conversation $($row.conversation) --cwd $folder"
    }
    return ''
}

function Clear-SwRunRecord {
    $removed = $false
    try {
        foreach ($name in 'runs.jsonl','runs.1.jsonl') {
            $path = Get-SwDataPath $name
            if (![IO.File]::Exists($path)) { continue }
            Invoke-SwRunFile { [IO.File]::Delete($path) }
            $removed = $true
        }
    } catch {
        return New-SwResult history 1 'Could not clear all of the run history. Close other programs that use it, then try again.' @{} $removed
    }
    if (!$removed) { return New-SwResult history 0 'There is no run history to clear.' }
    return New-SwResult history 0 'Cleared the run history. Your agents keep their own conversations.' @{} $true
}

function Invoke-SwHistory {
    param([hashtable]$Context)
    $options = $Context.Options
    if ($Context.Operands[0] -eq 'clear') {
        # Clearing by age is not supported. Do not remove more than the user asked for.
        if ($options.Days) { throw '2: history clear removes every run. Leave out --days.' }
        if ($options.WhatIf) { return New-SwResult history 0 'Would clear the run history. Nothing was removed.' }
        return Clear-SwRunRecord
    }
    $days = if ($options.Days) { $options.Days } else { 30 }
    $rows = @(Get-SwRunRecord -Days $days)
    $total = $rows.Count
    $period = Get-SwRunPeriod $days
    $message = "$(Format-SwRunCount $total) in $period."
    if (!$total) { $message = "No runs in $period." }
    if ($total -gt 200) {
        $rows = $rows[0..199]
        $message = "Showing the newest 200 of $(Format-SwRunCount $total) in $period."
    }
    New-SwResult history 0 $message ([pscustomobject][ordered]@{
        days=$days; total=$total; truncated=($total -gt 200); recording=($env:SHELLWAVE_HISTORY -ne 'off')
        continue=(Get-SwRunContinuation -Rows $rows); runs=$rows
    })
}

function Format-SwHistorySummary {
    param($Result,$Capabilities)
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
    $data = $Result.data
    if ($null -eq $data.runs) { return }
    if (!$data.runs.Count) { return Get-SwRunEmptyHint }
    $table = @(foreach ($row in $data.runs) {
        $length = 'unknown'
        if ($null -ne $row.seconds) {
            $length = "$($row.seconds) s"
            if ($row.seconds -ge 60) { $length = '{0} min {1:00} s' -f [Math]::Floor($row.seconds / 60),[Math]::Floor($row.seconds % 60) }
        }
        $local = [DateTimeOffset]::Parse($row.time,[cultureinfo]::InvariantCulture).LocalDateTime
        ,@($local.ToString('yyyy-MM-dd HH:mm',[cultureinfo]::InvariantCulture),$row.command,$row.agent,$row.status,$length,$row.project,$row.teamId,$row.taskId)
    })
    $header = 'When','Command','Agent','Result','Time','Project'
    $sizes = foreach ($i in 0..4) {
        $longest = $header[$i].Length
        foreach ($line in $table) { $longest = [Math]::Max($longest,$line[$i].Length) }
        $longest + 2
    }
    # Fit a console. Text sent to a file or another command keeps the whole path.
    $width = 32000
    if ($Capabilities.interactive) { $width = $Capabilities.width - 1 }
    $room = [Math]::Max(8,$width - ($sizes | Measure-Object -Sum).Sum)
    $mark = Get-SwGlyph -Name more -Capabilities $Capabilities
    ''
    $token = 'dim'
    foreach ($line in @(,$header) + $table) {
        $cells = @(foreach ($i in 0..4) { ,@($line[$i],$sizes[$i],$token) })
        # The end of a path names the project.
        $cells += ,@((Limit-SwText -Text (ConvertTo-SwPlainText $line[5]) -Limit $room -Mark $mark -Tail),0,$token)
        # Every line after the header shows its result in color.
        if ($token -eq 'text') { $cells[3][2] = @{answered='ok';timeout='warn';failed='error'}[$line[3]] }
        (Format-SwRow -Cells $cells -Width $width -Capabilities $Capabilities).TrimEnd()
        if ($line[6]) { Format-SwText -Text "  Team $($line[6])  Task $($line[7])" -Token dim -Capabilities $Capabilities }
        $token = 'text'
    }
    if ($data.continue) {
        ''
        Format-SwText -Text 'Continue the newest conversation:' -Token dim -Capabilities $Capabilities
        Format-SwText -Text "  $($data.continue)" -Token text -Capabilities $Capabilities
    }
    if (!$data.recording) {
        ''
        Get-SwRunEmptyHint
    }
}

function Measure-SwRunRecord {
    param([string]$Agent,[AllowEmptyCollection()][object[]]$Rows)
    # A number no run reported stays null, so nobody mistakes it for zero.
    $in = $out = $cost = $median = $null
    $noTokens = $noCost = 0
    foreach ($row in $Rows) {
        if ($null -ne $row.tokens.input) { $in += $row.tokens.input }
        if ($null -ne $row.tokens.output) { $out += $row.tokens.output }
        if ($null -eq $row.tokens.input -or $null -eq $row.tokens.output) { $noTokens++ }
        if ($null -ne $row.cost) { $cost += $row.cost } else { $noCost++ }
    }
    if ($null -ne $cost) { $cost = [Math]::Round([double]$cost,6) }
    $answered = @($Rows | Where-Object status -eq answered)
    # Failures and timeouts say little about how fast an agent answers.
    $times = @($answered.seconds | Where-Object { $null -ne $_ } | Sort-Object)
    if ($times.Count) {
        $middle = [int][Math]::Floor($times.Count / 2)
        $median = $times[$middle]
        if ($times.Count % 2 -eq 0) { $median = [Math]::Round(($times[$middle - 1] + $times[$middle]) / 2,1) }
    }
    [pscustomobject][ordered]@{
        agent=$Agent; runs=$Rows.Count; answered=$answered.Count; failed=$Rows.Count - $answered.Count; medianSeconds=$median
        tokens=[pscustomobject][ordered]@{input=$in;output=$out}; cost=$cost; runsWithoutTokens=$noTokens; runsWithoutCost=$noCost
    }
}

function Invoke-SwUsage {
    param([hashtable]$Context)
    $days = if ($Context.Options.Days) { $Context.Options.Days } else { 30 }
    $rows = @(Get-SwRunRecord -Days $days)
    $agents = @(foreach ($name in $script:SwRunAgents) {
        $own = @($rows | Where-Object agent -eq $name)
        if ($own.Count) { Measure-SwRunRecord -Agent $name -Rows $own }
    })
    $period = Get-SwRunPeriod $days
    $message = "$(Format-SwRunCount $rows.Count) in $period."
    if (!$rows.Count) { $message = "No runs in $period." }
    New-SwResult usage 0 $message ([pscustomobject][ordered]@{
        days=$days; recording=($env:SHELLWAVE_HISTORY -ne 'off'); agents=$agents; total=(Measure-SwRunRecord -Agent all -Rows $rows)
        note='Counts only single runs started with ShellWave, not sessions. Costs come from the agents. Claude Code reports an estimate.'
    })
}

function Format-SwUsageBlock {
    param([string]$Title,$Item,$Capabilities)
    ''
    Format-SwText -Text $Title -Token accent -Capabilities $Capabilities
    $lines = @("Runs     $($Item.answered) answered, $($Item.failed) failed")
    if ($null -ne $Item.medianSeconds) { $lines += "Time     $($Item.medianSeconds) s for a typical answer (median)" }
    $tokens = 'not reported'
    if ($null -ne $Item.tokens.input -or $null -ne $Item.tokens.output) {
        $pair = foreach ($number in $Item.tokens.input,$Item.tokens.output) { if ($null -eq $number) { 'not reported' } else { '{0:N0}' -f $number } }
        $tokens = "$($pair[0]) in, $($pair[1]) out"
        if ($Item.runsWithoutTokens) { $tokens += " ($(Format-SwRunCount $Item.runsWithoutTokens) did not report this)" }
    }
    $cost = 'not reported'
    if ($null -ne $Item.cost) {
        $cost = '$' + ([double]$Item.cost).ToString('0.00####',[cultureinfo]::InvariantCulture)
        if ($Item.runsWithoutCost) { $cost += " ($(Format-SwRunCount $Item.runsWithoutCost) did not report this)" }
    }
    foreach ($line in $lines + "Tokens   $tokens" + "Cost     $cost") { Format-SwText -Text "  $line" -Token text -Capabilities $Capabilities }
}

function Format-SwUsageSummary {
    param($Result,$Capabilities)
    $data = $Result.data
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
    if (!$data.agents.Count) { return Get-SwRunEmptyHint }
    foreach ($item in $data.agents) { Format-SwUsageBlock -Title (Get-SwAgentLabel $item.agent) -Item $item -Capabilities $Capabilities }
    if ($data.agents.Count -gt 1) { Format-SwUsageBlock -Title 'All agents' -Item $data.total -Capabilities $Capabilities }
    ''
    Format-SwText -Text $data.note -Token dim -Capabilities $Capabilities
    if (!$data.recording) { Get-SwRunEmptyHint }
}
