# One row per assistant command. The parser, dispatcher, help, tab completion and
# dashboard palette all read this table, so a command is described only once.
#   words    'text' joins free text, a number is the most operands allowed
#   actions  action name = operands including the action. default is used without one
#   options  accepted besides --json --quiet --no-color --ascii --log-level --what-if
#   confirm  actions that need --yes
#   answer   the output is the point, so --quiet is refused
#   note     print the result message to stderr after the answer
function Get-SwCommandSpec {
    param([string]$Name)
    if (!$script:SwCommandTable) {
        $script:SwCommandTable = [ordered]@{
            'ask' = @{
                words='text'; options='Agent','Cwd','File','Prompt','Edit','TextOnly','Timeout','NoInput'; answer=$true; note=$true
                run='Invoke-SwAsk'; format='Format-SwAskSummary'
                usage=,@('ask TEXT [--agent AGENT] [--file PATH] [--prompt NAME] [--edit]','Ask an agent about this folder and print the answer')
            }
            'explain' = @{
                words='text'; options='Agent','File','Timeout','NoInput'; answer=$true; note=$true
                run='Invoke-SwExplain'; format='Format-SwAskSummary'
                usage=,@('explain [TEXT] [--agent AGENT] [--file PATH]','Explain an error or log. Suggested commands never run')
            }
            'compare' = @{
                words='text'; options='Agents','Cwd','File','Prompt','TextOnly','Timeout','NoInput'; answer=$true; note=$true
                run='Invoke-SwCompare'; format='Format-SwCompareSummary'
                usage=,@('compare TEXT [--agents AGENT,AGENT] [--file PATH] [--prompt NAME]','Ask several agents at once and compare the answers')
            }
            'review' = @{
                words=0; options='Agent','Base','Staged','Cwd','TextOnly','Timeout'; answer=$true; note=$true
                run='Invoke-SwReview'; format='Format-SwAskSummary'
                usage=,@('review [--staged | --base REF] [--agent AGENT]','Review your Git changes without editing them')
            }
            'commit-message' = @{
                words=0; options='Agent','Cwd','Timeout'; answer=$true; note=$true
                run='Invoke-SwCommitMessage'; format='Format-SwAskSummary'
                usage=,@('commit-message [--agent AGENT]','Draft a message for staged changes. Never commits')
            }
            'prompt' = @{
                actions=@{list=1;show=2;save=2;remove=2}; default='list'; confirm=@('remove'); options='File','NoInput','Yes'; answer=$true
                run='Invoke-SwPrompt'; format='Format-SwPromptSummary'
                usage=,@('prompt list | show NAME | save NAME [--file PATH] | remove NAME --yes','Keep prompts to reuse with --prompt')
            }
            'worktree' = @{
                actions=@{list=1;add=2;remove=2}; default='list'; confirm=@('remove'); options='Base','Cwd','Yes'
                run='Invoke-SwWorktree'; format='Format-SwWorktreeSummary'
                usage=,@('worktree list | add NAME [--base REF] | remove NAME --yes','Give an agent its own copy of the project')
            }
            'context' = @{
                words=0; options='Agent','Cwd'
                run='Invoke-SwContext'; format='Format-SwContextSummary'
                usage=,@('context [--agent AGENT] [--cwd PATH]','Show the instructions, tools and skills each agent loads')
            }
            'history' = @{
                actions=@{list=1;clear=1}; default='list'; confirm=@('clear'); options='Days','Yes'
                run='Invoke-SwHistory'; format='Format-SwHistorySummary'
                usage=,@('history list [--days N] | clear --yes','Show past runs. Questions and answers are not saved')
            }
            'usage' = @{
                words=0; options=@('Days')
                run='Invoke-SwUsage'; format='Format-SwUsageSummary'
                usage=,@('usage [--days N]','Add up time and tokens reported by each agent')
            }
            'setup' = @{
                words=3; options=@()
                run='Invoke-SwSetupCommand'; format='Format-SwSetupSummary'
                usage=,@('setup [AGENT [loopback [PORT]]]','Discover installed agents and check the next setup step')
            }
            'team' = @{
                words='text'; answer=$true; options='Agents','Workspace','Cwd','Timeout','Edit','Staged','Base','TextOnly'
                run='Invoke-SwTeamCommand'; format='Format-SwTeamSummary'
                usage=,@('team run TEXT | review | workflow FILE [TEXT]','Choose --agents LIST or --workspace PATH for run and review')
            }
            'tasks' = @{
                words='text'; answer=$true; options='Timeout','File','Edit'
                run='Invoke-SwTasksCommand'; format='Format-SwTasksSummary'
                usage=,@('tasks [list | watch [ID | all] | cancel ID | retry ID [TEXT]]','Watch team progress, cancel or retry work')
            }
            'analytics' = @{
                words='text'; options='Agent','Cwd','Days','Yes'
                run='Invoke-SwAnalyticsCommand'; format='Format-SwAnalyticsSummary'
                usage=,@('analytics [report | team ID | search TEXT | export | budget [USD [PERCENT] | off] --yes]','Compare usage, search history or set a monthly USD limit')
            }
            'workspace' = @{
                words=2; options='Cwd','File','Agent','Agents'
                run='Invoke-SwWorkspaceCommand'; format='Format-SwWorkspaceSummary'
                usage=,@('workspace [show | export | active | start AGENT] [--file PATH] [--agent AGENT]','Read Desktop profiles or export a team with --agents LIST')
            }
            'connect' = @{
                words=3; options=@('Yes')
                run='Invoke-SwConnectCommand'; format='Format-SwWorkspaceSummary'
                usage=,@('connect [status | sessions [HOST] | stop HOST ID --yes]','Check Connect or manage CLI sessions over approved WinRM HTTPS')
            }
            'policy' = @{
                words=0; options=@()
                run='Invoke-SwPolicyCommand'; format='Format-SwWorkspaceSummary'
                usage=,@('policy','Show machine restrictions and update requirements')
            }
            'shell-init' = @{
                words=0; options=@(); answer=$true
                run='Invoke-SwShellInit'; format='Format-SwAskSummary'
                usage=,@('shell-init','Print an optional PowerShell profile script')
            }
        }
    }
    if (!$Name) { return $script:SwCommandTable }
    if ($script:SwCommandTable.Contains($Name)) { return $script:SwCommandTable[$Name] }
}

function Get-SwOptionWord {
    # Option key to command-line word. Values are marked so completion can stop there.
    [ordered]@{
        Agent='--agent'; Agents='--agents'; Workspace='--workspace'; Cwd='--cwd'; File='--file'; Prompt='--prompt'; Edit='--edit'; TextOnly='--text-only'; Timeout='--timeout'
        NoInput='--no-input'; Base='--base'; Staged='--staged'; Worktree='--worktree'; Days='--days'; Lines='--lines'; Notify='--notify'
        Managed='--managed'; Yes='--yes'; Json='--json'; Quiet='--quiet'; NoColor='--no-color'; Ascii='--ascii'; LogLevel='--log-level'; WhatIf='--what-if'
    }
}

function ConvertTo-SwOptionValue {
    param([string]$Key,[string]$Value)
    # Check values the assistant commands share. Returns the normalized value.
    switch ($Key) {
        'Agent' {
            if ($Value -notin 'claude','codex','grok','opencode','hermes','goose') { throw '2: Unknown agent. Run shellwave auth list.' }
            return $Value.ToLowerInvariant()
        }
        'Agents' {
            $names = @($Value.ToLowerInvariant() -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            if ($names | Where-Object { $_ -notin 'claude','codex','grok','opencode' }) { throw '2: Choose from claude, codex, grok and opencode.' }
            if (@($names | Select-Object -Unique).Count -ne $names.Count -or $names.Count -lt 2) { throw '2: Name two to four different agents, for example --agents claude,codex.' }
            return ,[string[]]$names
        }
        { $_ -in 'Prompt','Worktree' } {
            if ($Value -cnotmatch '\A[a-z0-9]([a-z0-9._-]{0,62}[a-z0-9])?\z' -or $Value -match '\.\.|\.lock\z|\A(con|prn|aux|nul|com\d|lpt\d)(\.|\z)') {
                throw '2: Use a short name with lowercase letters, numbers, dots or dashes.'
            }
            return $Value
        }
        { $_ -in 'File','Workspace' } {
            if ($Value -match '[\x00-\x1f"<>|?*]') { throw '2: Choose an existing text file.' }
            return $Value
        }
        'Base' {
            if ($Value -cnotmatch '\A[A-Za-z0-9_][A-Za-z0-9._/@{}~^+-]{0,199}\z' -or $Value.Contains('..')) { throw '2: Name one branch, tag or commit for --base.' }
            return $Value
        }
        default {
            $range = @{Timeout=@(5,3600);Days=@(1,365);Lines=@(1,500)}[$Key]
            $number = 0
            if (![int]::TryParse($Value,[ref]$number) -or $number -lt $range[0] -or $number -gt $range[1]) {
                throw "2: Use a number from $($range[0]) to $($range[1]) for --$($Key.ToLowerInvariant())."
            }
            return $number
        }
    }
}

function Assert-SwCommandInput {
    param([string]$Command,[AllowEmptyCollection()][string[]]$Operands,[hashtable]$Options)
    # Returns the operands with a normalized action. Commands check their own rules after this.
    $spec = Get-SwCommandSpec -Name $Command
    $words = Get-SwOptionWord
    foreach ($key in $Options.Keys) {
        if ($key -notin $spec.options -and $key -notin 'Json','Quiet','NoColor','Ascii','LogLevel','WhatIf') {
            $word = if ($words.Contains($key)) { $words[$key] } else { '--' + ($key -creplace '(?<=.)([A-Z])','-$1').ToLowerInvariant() }
            throw "2: $word is not available for $Command. Run shellwave help."
        }
    }
    if ($Options.TextOnly -and $Options.Edit) { throw '2: Choose --text-only or --edit, not both.' }
    # Saving or removing a prompt only prints a confirmation.
    $hidden = $spec.answer -and !($Command -eq 'prompt' -and $Operands[0] -in 'save','remove')
    if ($Options.Quiet -and $hidden -and !$Options.Json) { throw "2: --quiet would hide the output of $Command. Use --json instead." }
    if ($spec.words -eq 'text') { return $Operands }
    if (!$spec.actions) {
        if ($Operands.Count -gt $spec.words) { throw "2: $Command takes no names. Run shellwave help." }
        return $Operands
    }
    if (!$Operands.Count) { $Operands = @($spec.default) }
    $action = $Operands[0].ToLowerInvariant()
    if ($action -cnotmatch '\A[a-z]+\z' -or $spec.actions[$action] -ne $Operands.Count) {
        throw "2: Expected $($spec.usage[0][0])."
    }
    $Operands[0] = $action
    if ($Operands.Count -gt 1) { $Operands[1] = ConvertTo-SwOptionValue -Key Prompt -Value $Operands[1] }
    if ($action -in $spec.confirm -and !$Options.Yes -and !$Options.WhatIf) { throw '2: This action requires --yes.' }
    return $Operands
}

function Get-SwCommandHelp {
    # Two lines per command keep long syntax readable at 80 columns.
    $table = Get-SwCommandSpec
    foreach ($name in $table.Keys) {
        foreach ($line in $table[$name].usage) {
            "  shellwave $($line[0])"
            "      $($line[1])"
        }
    }
    '  ask, compare and review accept --text-only to run in a temporary folder'
    '  with reduced tools. You cannot combine --text-only with --edit.'
    '  ask, compare, review, commit-message, context, worktree and session start'
    '  accept --cwd PATH. ask, explain, compare, review and commit-message accept'
    '  --timeout SECONDS. ask, explain and compare accept --no-input, for a script'
    '  that leaves its input open. Text that starts with - goes after --, as in'
    '  ask -- "- why?"'
}
