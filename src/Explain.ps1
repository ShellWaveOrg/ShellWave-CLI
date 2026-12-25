# shellwave explain sends an error or log to an agent that has no tools.
# shellwave shell-init prints a script the user may add to a PowerShell profile.
$script:SwRedactionMark = '[removed-by-shellwave]'

function Get-SwRedactionRule {
    # Each rule keeps group 1, the name before a value, so the text still makes sense.
    # Losing a harmless word is better than sending a password.
    $value = '(?!\[removed-by-)(?:\\"[^"\\\r\n]+\\"|"(?:\\.|[^"\\\r\n])+"|''[^''\r\n]+''|\\?["'']?[^\s;&"'']+)'
    # A parser error can say "Unexpected token: StringLiteral", so a bare word is not a token.
    $opaque = '(?:(?=[^\s"'']*\d)[\w.~+/=-]{8,}|[\w.~+/=-]{20,})'
    $keyBlock = 'PRIVATE KEY(?: BLOCK)?-----'
    @(
        "()(?s)-----BEGIN [A-Z0-9 ]*$keyBlock(?:.*?-----END [A-Z0-9 ]*$keyBlock|(?:(?:\\[rn]|\s)*[A-Za-z0-9+/=]{40,})*)"
        '(?i)((?:authorization|cookie)\\?["'']?[ \t]*[:=][ \t]*\\?["'']?)[^\s"''\\][^\r\n"''\\]*'
        '(?i)((?<=[a-z0-9])://)(?!git@)[^\s/?#"''<>]{1,512}(?=@)'
        '(?i)([?&][\w-]{0,20}sig(?:nature)?=)[^\s&"''<>#]+'
        ('()(?:(?<![A-Za-z0-9])|(?<=\\[nrt]))(?:sk-[\w-]{16,}|[rs]k_(?:live|test)_\w{10,}|whsec_\w{16,}|gh[pousr]_\w{16,}|github_pat_\w{16,}|' +
            'glpat-[\w-]{16,}|(?:AKIA|ASIA)[A-Z0-9]{12,}|xox[a-z]-[\w-]{8,}|xapp-[\w-]{8,}|xai-\w{16,}|AIza[\w-]{30,}|npm_\w{30,}|hf_\w{20,}|' +
            'eyJ[\w-]{8,}\.[\w-]{8,}(?:\.[\w-]*)*)')
        "(?i)(\bbearer[ \t]+)$opaque"
        "(?i)((?<![\w-])--?[a-z-]{0,30}(?:password|passwd|passphrase|pwd|secret|token|api-?key)[ \t]+|ConvertTo-SecureString[ \t]+(?:-String[ \t]+)?)(?![-`$(])$value"
        ('(?i)((?:password|passwd|passphrase|(?<=_)pass|pwd|secret|(?:api|access|account|private|signing|encryption|subscription)[ _-]?key)' +
            "(?:[_-]?(?:key|value|text|hash))?\\?[`"']?(?:[ \t]*[:=]{1,2}>?[ \t]*|>))$value")
        "(?i)(token\\?[`"']?(?:[ \t]*[:=]{1,2}>?[ \t]*|>)\\?[`"']?)$opaque"
    )
}

function Get-SwExplainPart {
    param([AllowEmptyString()][string]$Text,[int]$Limit=64KB)
    # Returns {text,redactions,cut}. Colors could split a secret, so remove them first.
    $clean = ConvertTo-SwAnswerText -Text $Text
    foreach ($rule in Get-SwRedactionRule) {
        $clean = [regex]::Replace($clean,$rule,('$1' + $script:SwRedactionMark))
    }
    # Shorten after redacting, so a cut can never hide the start of a secret.
    $cut = $clean.Length -gt $Limit
    if ($cut) {
        $clean = $clean.Substring($clean.Length - $Limit)
        $line = $clean.IndexOf("`n")
        if ($line -ge 0 -and $line -lt 4KB) { $clean = $clean.Substring($line + 1) }
    }
    $count = [regex]::Matches($clean,[regex]::Escape($script:SwRedactionMark)).Count
    return [pscustomobject]@{text=$clean.Trim();redactions=$count;cut=$cut}
}

function Get-SwExplainInstruction {
    param([AllowEmptyString()][string]$Note,[bool]$Cut)
    $lines = @(
        'Explain the error or log below to the person who ran into it. Assume a Windows terminal unless the text shows something else.'
        'Write plain text that reads well in a terminal. Use these three headings and keep each part short:'
        'What happened'
        'Most likely cause'
        'What to try'
        'Say so when the text is not enough to be sure, and name what to check next.'
        'List suggestions with the safest first. After every command that would change files, settings, packages, services or other parts of the system, write (changes the system).'
        'Only suggest commands. Do not run anything.'
        "ShellWave replaced likely secrets with $script:SwRedactionMark. That is not part of the problem. Do not ask for the values."
    )
    if ($Cut) { $lines += 'Only the end of the log is included.' }
    if ($Note) { $lines += "The person adds: $Note" }
    return $lines -join "`n"
}

function Invoke-SwExplain {
    param([hashtable]$Context)
    $options = $Context.Options
    $agent = Select-SwRunAgent -Agent $options.Agent
    if ($options.WhatIf) {
        return New-SwResult explain 0 "Would ask $($agent.label) to explain the text, without tools. Nothing was sent." @{agent=$agent.agent;status='planned';text='';access='text';redactions=0}
    }
    $words = Get-SwExplainPart -Text ($Context.Operands -join ' ')
    $file = ''
    if ($options.File) { $file = Read-SwTextFile -Path $options.File -Base $Context.StartDirectory -Tail }
    $file = Get-SwExplainPart -Text $file
    $piped = Get-SwExplainPart -Text (Read-SwPipedText -Context $Context -Tail)
    $note = ''
    if ($file.text -or $piped.text) { $note = $words.text }
    elseif (!$words.text) { throw '2: Add the error text, use --file, or pipe in a log, as in npm test 2>&1 | shellwave explain' }
    $cut = $words.cut -or $file.cut -or $piped.cut
    $prompt = Get-SwExplainInstruction -Note $note -Cut $cut
    if (!$note) { $prompt = Join-SwPrompt -Instruction $prompt -Material $words.text -Name error }
    $prompt = Join-SwPrompt -Instruction $prompt -Material $file.text -Name file
    $prompt = Join-SwPrompt -Instruction $prompt -Material $piped.text -Name input
    $count = $words.redactions + $file.redactions + $piped.redactions
    Write-SwRunNotice -Context $Context -Message "Asking $($agent.label)"
    $outcome = Invoke-SwAgentRun -Command explain -Agent $agent -Prompt $prompt -Access text -TimeoutSeconds (Get-SwRunTimeout $options)
    $result = New-SwRunResult -Command explain -Outcome $outcome -Extra @{access='text';redactions=$count;truncated=$cut}
    if ($outcome.status -eq 'answered') {
        $result.message += " Likely secrets removed before sending: $count."
        if ($cut) { $result.message += ' Only the last 64 KB was sent.' }
    }
    return $result
}

function Get-SwCompletionTable {
    # Everything the profile script completes. Assistant commands come from their own table.
    $option = Get-SwOptionWord
    $flags = 'Edit','NoInput','Staged','Notify','Yes','Json','Quiet','NoColor','Ascii','WhatIf'
    $common = 'Json','Quiet','NoColor','Ascii','LogLevel','WhatIf'
    $agents = 'claude codex grok opencode hermes goose'
    $runAgents = $script:SwRunAgents -join ' '
    $shared = ($common | ForEach-Object { $option[$_] }) -join ' '
    $options = [ordered]@{''=$shared}
    $older = [ordered]@{
        status='';stats='';doctor='--provider';install='--provider --manifest --yes';update='--provider --manifest --yes'
        uninstall='--provider --manifest --yes';apply='--manifest --provider --yes';export='';config='--scope'
        auth='--device-auth --check --yes';session='--cwd --backend --conversation --request-id --worktree --lines --timeout --notify --yes'
        'self-update'='--scope';version='';help=''
    }
    foreach ($name in $older.Keys) { $options[$name] = "$($older[$name]) $shared".Trim() }
    $values = [ordered]@{
        '--provider'='auto winget direct';'--scope'='User Machine';'--backend'='auto herdr foreground'
        '--manifest'='';'--conversation'='';'--request-id'=''
    }
    foreach ($key in $option.Keys) { if ($key -notin $flags) { $values[$option[$key]] = '' } }
    $values['--agent'] = $values['--agents'] = $runAgents
    $values['--log-level'] = 'debug info warn error'
    $values['--prompt'] = '<prompts>'
    $keys = 'provider logLevel ascii noColor'
    $words = [ordered]@{
        install='desktop connect';'install desktop'='connect';'install connect'='desktop'
        update='desktop connect';'update desktop'='connect';'update connect'='desktop'
        uninstall='desktop connect';'uninstall desktop'='connect';'uninstall connect'='desktop'
        config='list get set';'config get'=$keys;'config set'=$keys
        'config set provider'='auto winget direct';'config set logLevel'='debug info warn error'
        'config set ascii'='true false';'config set noColor'='true false'
        auth='list status login logout';'auth status'=$agents;'auth login'=$agents;'auth logout'=$agents
        session='list start attach resume stop forget rename note find read send wait';'session start'=$agents
        'prompt show'='<prompts>';'prompt remove'='<prompts>'
    }
    $table = Get-SwCommandSpec
    foreach ($name in $table.Keys) {
        $spec = $table[$name]
        $offer = @($spec.options) + @($common | Where-Object { $_ -ne 'Quiet' -or !$spec.answer })
        $options[$name] = ($offer | ForEach-Object { $option[$_] }) -join ' '
        if ($spec.actions) { $words[$name] = ($spec.actions.Keys | Sort-Object) -join ' ' }
    }
    return @{options=$options;values=$values;words=$words}
}

function Get-SwShellScript {
    # Plain ASCII, because Windows PowerShell may save or read it in another encoding.
    $table = Get-SwCompletionTable
    $script = @'
# ShellWave CLI: optional PowerShell helpers, for Windows PowerShell 5.1 and PowerShell 7.
# Add this line to your profile yourself. ShellWave never edits it:
#   shellwave shell-init | Out-String | Invoke-Expression
# If you keep this script in a file, save it again after you update ShellWave CLI.
# Loading it twice is safe.

# ShellWave: Tab completes commands, actions, options, agents and saved prompt names.
# It starts no program. The words below were written by shellwave shell-init.
Register-ArgumentCompleter -Native -CommandName 'shellwave','shellwave.cmd' -ScriptBlock {
    param($wordToComplete, $commandAst, $cursorPosition)
    $options = @{
<options>
    }
    # An empty value leaves the next word to you, or to file completion.
    $values = @{
<values>
    }
    $words = @{
<words>
    }
    $command = ''
    $pending = ''
    $used = @()
    foreach ($element in ($commandAst.CommandElements | Select-Object -Skip 1)) {
        if ($element.Extent.EndOffset -ge $cursorPosition) { break }
        $word = $element.Extent.Text
        if ($pending) { $pending = '' }
        elseif ($word -eq '--') { return }
        elseif ($word.StartsWith('-')) {
            $used += $word
            if ($values.ContainsKey($word)) { $pending = $word }
        }
        else { $command = "$command $word".Trim() }
    }
    $typed = "$wordToComplete"
    if ($pending) { $found = $values[$pending] }
    elseif ($typed.StartsWith('-')) { $found = '' }
    elseif (!$command) { $found = $options.Keys | Sort-Object }
    else { $found = $words[$command] }
    if ($found -eq '<prompts>') {
        $folder = "$env:LOCALAPPDATA\ShellWave\cli\prompts"
        $found = ''
        if ([IO.Directory]::Exists($folder)) {
            $found = [IO.Directory]::GetFiles($folder, '*.md') | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_) } |
                Where-Object { $_ -cmatch '\A[a-z0-9][a-z0-9._-]*\z' } | Sort-Object
        }
    }
    elseif (!$found -and !$pending -and (!$typed -or $typed.StartsWith('-'))) {
        $found = "$($options[($command -split ' ')[0]])" -split ' ' | Where-Object { $used -notcontains $_ }
    }
    $found -split ' ' | Where-Object { $_ -and $_.StartsWith($typed, [StringComparison]::OrdinalIgnoreCase) }
}

# ShellWave: explain-last sends the last error in this window to shellwave explain.
# It runs only when you call it. Options pass through, such as explain-last --agent codex
function Invoke-ShellWaveExplain {
    if (!$global:Error.Count) {
        Write-Warning 'There is no PowerShell error in this window yet.'
        return
    }
    $last = $global:Error[0]
    # Some errors are stored as exceptions that hold the full record.
    if ($last -is [Management.Automation.IContainsErrorRecord]) { $last = $last.ErrorRecord }
    $report = @("PowerShell $($PSVersionTable.PSVersion)", "Error: $last")
    if ($last -is [Management.Automation.ErrorRecord]) {
        $report += "Category: $($last.CategoryInfo)", "Error ID: $($last.FullyQualifiedErrorId)"
        if ($last.InvocationInfo) { $report += "Position: $($last.InvocationInfo.PositionMessage)" }
        if ($last.ScriptStackTrace) { $report += "Script stack trace:`n$($last.ScriptStackTrace)" }
    }
    $line = Get-History | Where-Object { $_.CommandLine -notmatch '^\s*(explain-last|Invoke-ShellWaveExplain)\b' } | Select-Object -Last 1
    if ($line) { $report += "Last command line: $($line.CommandLine)" }
    # This function only. Your own setting is not changed and applies again afterwards.
    $OutputEncoding = [Text.UTF8Encoding]::new($false)
    $report -join "`n" | shellwave explain @args
}
Set-Alias -Name explain-last -Value Invoke-ShellWaveExplain
'@
    foreach ($part in 'options','values','words') {
        $rows = foreach ($key in $table[$part].Keys) { "        '$key' = '$($table[$part][$key])'" }
        $script = $script.Replace("<$part>",($rows -join "`n"))
    }
    return $script.Replace("`r`n","`n")
}

function Invoke-SwShellInit {
    param([hashtable]$Context)
    $null = $Context
    New-SwResult shell-init 0 'Optional PowerShell script. Add it to your profile yourself.' @{text=(Get-SwShellScript)}
}
