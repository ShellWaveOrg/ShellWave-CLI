# shellwave compare asks two to four agents the same question at the same time.
function Select-SwCompareAgent {
    param([AllowEmptyCollection()][string[]]$Name)
    # Check every agent first, so a missing one never costs quota on the others.
    if ($Name) { return @($Name | ForEach-Object { Select-SwRunAgent -Agent $_ }) }
    $found = @($script:SwRunAgents | Where-Object { Resolve-SwAgent -Agent $_ } | ForEach-Object { Select-SwRunAgent -Agent $_ })
    if ($found.Count -lt 2) {
        throw '3: Comparing needs at least two of Claude Code, Codex, Grok and OpenCode installed. Run shellwave auth list.'
    }
    return $found
}

function Get-SwCompareRow {
    param([string]$Agent,[string]$Status,[string]$Reason)
    # The shape of a run outcome, for an agent that never ran.
    [pscustomobject]@{
        agent=$Agent; status=$Status; reason=$Reason; text=''; conversation=''
        seconds=0; tokens=$null; cost=$null; refused=0
    }
}

function Join-SwName {
    param([string[]]$Name)
    if ($Name.Count -lt 2) { return "$Name" }
    return ($Name[0..($Name.Count - 2)] -join ', ') + " and $($Name[-1])"
}

function Invoke-SwCompareRun {
    param([hashtable]$Context,[object[]]$Agents,[string]$Prompt,[string]$Directory,[string]$Access='read')
    # Returns one outcome per agent, in the order the agents were named.
    $runs = @{}
    $done = @{}
    $timeout = Get-SwRunTimeout $Context.Options
    try {
        # OpenCode can need a version check first. Start it before the others, so they do not wait for it.
        foreach ($agent in @($Agents | Where-Object agent -eq opencode) + @($Agents | Where-Object agent -ne opencode)) {
            try {
                # Registered first, so stopping the command always ends an agent that just started.
                $runs[$agent.agent] = @{}
                $null = Start-SwAgentRun -Run $runs[$agent.agent] -Agent $agent.agent -Path $agent.path -Prompt $Prompt -Directory $Directory -Access $Access -TimeoutSeconds $timeout
            } catch {
                # Only ShellWave's own messages are safe to show.
                $reason = "$($agent.label) could not start. Run $($agent.agent) directly to see why."
                if ($_.Exception.Message -match '^[23]: (.+)$') { $reason = $Matches[1] }
                $done[$agent.agent] = Get-SwCompareRow -Agent $agent.agent -Status failed -Reason $reason
                Write-SwRunNotice -Context $Context -Message $reason
            }
        }
        while ($done.Count -lt $Agents.Count) {
            foreach ($name in @($runs.Keys | Where-Object { !$done.ContainsKey($_) })) {
                $outcome = Receive-SwAgentRun -Run $runs[$name]
                if (!$outcome) { continue }
                $done[$name] = $outcome
                Write-SwRunNotice -Context $Context -Message (Format-SwRunNote -Outcome $outcome)
                # A full disk or a locked record must not cost the user an answer.
                try { Add-SwRunRecord -Command compare -Outcome $outcome -Directory $Directory }
                catch { Write-Verbose 'The run was not recorded.' }
            }
            if ($done.Count -lt $Agents.Count) { Start-Sleep -Milliseconds 40 }
        }
    } finally {
        foreach ($run in $runs.Values) { Stop-SwAgentRun -Run $run }
    }
    foreach ($agent in $Agents) { $done[$agent.agent] }
}

function Invoke-SwCompare {
    param([hashtable]$Context)
    $options = $Context.Options
    $agents = @(Select-SwCompareAgent -Name $options.Agents)
    $names = Join-SwName -Name $agents.label
    $directory = Get-SwSessionDirectory $options.Cwd $Context.StartDirectory
    $access = if ($options.TextOnly) { 'text' } else { 'read' }
    if ($options.WhatIf) {
        $mode = if ($options.TextOnly) { 'in text-only mode with reduced tools in temporary folders' } else { 'with read-only tools' }
        $rows = @($agents | ForEach-Object { Get-SwCompareRow -Agent $_.agent -Status planned })
        return New-SwResult compare 0 "Would ask $names $mode. Nothing was sent." ([pscustomobject]@{status='planned';directory=$directory;access=$access;runs=$rows})
    }
    Assert-SwRunBudget
    foreach ($member in $agents) { Assert-SwAgentPolicy $member.agent $access }
    $prompt = Get-SwAskPrompt -Context $Context
    Write-SwRunNotice -Context $Context -Message "Asking $names"
    $rows = @(Invoke-SwCompareRun -Context $Context -Agents $agents -Prompt $prompt -Directory $directory -Access $access)
    $answered = @($rows | Where-Object status -eq answered).Count
    $code = 4
    $message = "$answered of $($rows.Count) agents answered."
    if ($answered -eq $rows.Count) { $code = 0 }
    # With no answer to print, the message is all the user sees.
    elseif (!$answered) { $code = 1; $message = "No agent answered. $($rows.reason -join ' ')" }
    New-SwResult -Command compare -ExitCode $code -Message $message -Data ([pscustomobject]@{directory=$directory;access=$access;runs=$rows})
}

function Format-SwCompareSummary {
    param($Result,$Capabilities)
    if ($Result.data.status -eq 'planned') { return Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities }
    $rows = @($Result.data.runs)
    foreach ($row in $rows) {
        $title = (Format-SwRunNote -Outcome $row).TrimEnd('.')
        $body = $row.text
        if ($row.status -ne 'answered') { $title = "$(Get-SwAgentLabel $row.agent) did not answer"; $body = $row.reason }
        Format-SwText -Text $title -Token heading -Capabilities $Capabilities
        # Answers often have headings of their own. The line shows where each agent starts, also in a file.
        Format-SwText -Text ('-' * $title.Length) -Token dim -Capabilities $Capabilities
        [string]$body
        ''
    }
    $layout = '{0,-12} {1,-9} {2,7}  {3,-24} {4}'
    $priced = @($rows | Where-Object { $null -ne $_.cost }).Count
    $last = if ($priced) { 'Cost reported by agent' } else { '' }
    Format-SwText -Text ($layout -f 'Agent','Status','Seconds','Tokens',$last).TrimEnd() -Token heading -Capabilities $Capabilities
    foreach ($row in $rows) {
        # A number the agent left out is unknown, not zero.
        $tokens = @()
        if ($row.tokens -and $null -ne $row.tokens.input) { $tokens += '{0:N0} in' -f $row.tokens.input }
        if ($row.tokens -and $null -ne $row.tokens.output) { $tokens += '{0:N0} out' -f $row.tokens.output }
        if (!$tokens) { $tokens = @('not reported') }
        $cost = ''
        if ($null -ne $row.cost) { $cost = [string]::Format([cultureinfo]::InvariantCulture,'${0:0.00####}',$row.cost) }
        elseif ($priced) { $cost = 'not reported' }
        $line = $layout -f (Get-SwAgentLabel $row.agent),$row.status,"$($row.seconds)",($tokens -join ', '),$cost
        $token = if ($row.status -eq 'answered') { 'text' } else { 'warn' }
        Format-SwText -Text $line.TrimEnd() -Token $token -Capabilities $Capabilities
    }
}
