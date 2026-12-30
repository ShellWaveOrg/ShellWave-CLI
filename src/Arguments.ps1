function ConvertFrom-SwArguments {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification='Frozen module contract')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([AllowEmptyCollection()][string[]]$Arguments = @())

    $flags = @{
        '--json' = 'Json'
        '--quiet' = 'Quiet'
        '--yes' = 'Yes'
        '--no-color' = 'NoColor'
        '--ascii' = 'Ascii'
        '--what-if' = 'WhatIf'
        '--whatif' = 'WhatIf'
        '--device-auth' = 'DeviceAuth'
        '--check' = 'Check'
        '--managed' = 'Managed'
        '--edit' = 'Edit'
        '--text-only' = 'TextOnly'
        '--staged' = 'Staged'
        '--notify' = 'Notify'
        '--no-input' = 'NoInput'
        '--all' = 'All'
    }
    $values = @{
        '--log-level' = 'LogLevel'
        '--manifest' = 'Manifest'
        '--provider' = 'Provider'
        '--scope' = 'Scope'
        '--backend' = 'Backend'
        '--cwd' = 'Cwd'
        '--conversation' = 'Conversation'
        '--request-id' = 'RequestId'
        '--agent' = 'Agent'
        '--agents' = 'Agents'
        '--file' = 'File'
        '--workspace' = 'Workspace'
        '--prompt' = 'Prompt'
        '--timeout' = 'Timeout'
        '--base' = 'Base'
        '--worktree' = 'Worktree'
        '--days' = 'Days'
        '--lines' = 'Lines'
    }
    $options = @{}
    $duplicateFlag = $false
    $command = ''
    $spec = $null
    [string[]]$operands = @()
    for ($i = 0; $i -lt $Arguments.Count; $i++) {
        $word = $Arguments[$i]
        if ([string]::IsNullOrWhiteSpace($word)) { throw '2: Empty argument.' }
        $freeText = $spec.words -eq 'text' -or ($command -eq 'session' -and $operands[0] -in 'rename','note','find','send')
        if ($word -eq '--' -and $freeText) {
            # Everything after -- is text, even words that look like options.
            if ($i + 1 -lt $Arguments.Count) { $operands += $Arguments[($i + 1)..($Arguments.Count - 1)] }
            break
        }
        # Most tools answer --help and --version. Later words of a question stay text.
        $only = if ($command -in 'session','team','tasks','analytics') { 1 } else { 0 }
        $asked = ''
        if (($word -in '--help','-h','-?' -and $command -in (@('') + (Get-SwHelpTopic)) -and (!$freeText -or $operands.Count -le $only)) -or ($word -eq '/?' -and !$command)) { $asked = 'help' }
        elseif ($word -eq '--version' -and !$command) { $asked = 'version' }
        if ($asked) {
            $words = @($asked)
            if ($command) { $words += $command }
            $words += @($Arguments | Where-Object { $_ -in '--json','--quiet','--no-color','--ascii' } | Select-Object -Unique)
            return ConvertFrom-SwArguments -Arguments $words
        }
        if ($flags.ContainsKey($word)) {
            if ($options.ContainsKey($flags[$word])) { $duplicateFlag = $true }
            $options[$flags[$word]] = $true
        } elseif ($values.ContainsKey($word)) {
            $key = $values[$word]
            $i++
            if ($i -ge $Arguments.Count -or [string]::IsNullOrWhiteSpace($Arguments[$i]) -or $Arguments[$i].StartsWith('-')) {
                throw "2: Missing value for $word."
            }
            if ($options.ContainsKey($key)) { throw "2: Duplicate option $word." }
            $value = $Arguments[$i]
            switch ($key) {
                'Cwd' {
                    if ($value -match '[\x00-\x1f"<>|?*]' -or $value -match '^\s*-') {
                        throw '2: Expected a project directory for --cwd.'
                    }
                }
                'Backend' {
                    if ($value -cnotmatch '\A[A-Za-z]+\z') { throw '2: Invalid backend.' }
                    if ($value -notin 'auto','foreground','herdr') { throw '2: Choose auto, foreground or herdr.' }
                    $value = $value.ToLowerInvariant()
                }
                'Conversation' {
                    if ($value -cnotmatch '^[a-zA-Z0-9][a-zA-Z0-9_-]{0,127}\z') { throw '2: Expected a provider conversation ID.' }
                }
                'RequestId' {
                    if ($value -cnotmatch '^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}\z') { throw '2: Invalid request ID.' }
                }
                'LogLevel' {
                    if ($value -notin 'info','debug','warn','error') { throw '2: Invalid log level.' }
                    $value = $value.ToLowerInvariant()
                }
                'Provider' {
                    if ($value -notin 'auto','winget','direct') { throw '2: Invalid provider.' }
                    $value = $value.ToLowerInvariant()
                }
                'Scope' {
                    if ($value -eq 'machine') { $value = 'Machine' }
                    elseif ($value -eq 'user') { $value = 'User' }
                    else { throw '2: Invalid scope.' }
                }
                'Agents' {
                    $list = ''
                    # PowerShell turns claude,codex into two words before we see it.
                    while (!$value.Contains(',') -and $i + 1 -lt $Arguments.Count -and $Arguments[$i + 1] -in 'claude','codex','grok','opencode') {
                        $list += ",$value"
                        $i++
                        $value = $Arguments[$i]
                    }
                    $value = ConvertTo-SwOptionValue -Key Agents -Value "$list,$value"
                }
                { $_ -in 'Agent','File','Workspace','Prompt','Timeout','Base','Worktree','Days','Lines' } { $value = ConvertTo-SwOptionValue -Key $key -Value $value }
            }
            $options[$key] = $value
        } elseif ($word.StartsWith('-')) {
            throw '2: Unknown option or empty argument. Run shellwave help.'
        } elseif (!$command) {
            $command = $word.ToLowerInvariant()
            $spec = Get-SwCommandSpec -Name $command
        } else {
            if ($operands.Count -ge 3 -and !$freeText) {
                if ($command -eq 'setup') { throw "2: Expected $($spec.usage[0][0])." }
                throw '2: Too many arguments.'
            }
            $operands += $word
        }
    }

    if ($options.Managed -and $command -ne 'self-update') { throw '2: Use --managed only with self-update.' }
    if ($spec) {
        if ($duplicateFlag) { throw '2: Duplicate flag.' }
        $operands = @(Assert-SwCommandInput -Command $command -Operands $operands -Options $options)
        return @{ Command = $command; Operands = $operands; Options = $options }
    }
    if ($options.All -and ($command -ne 'help' -or $operands.Count)) { throw '2: Use --all with shellwave help only.' }
    foreach ($key in 'Agent','Agents','File','Workspace','Prompt','Timeout','Base','Days','Lines','Edit','TextOnly','Staged','Notify','NoInput','Worktree') {
        if (!$options.ContainsKey($key)) { continue }
        if ($command -eq 'session' -and $key -eq 'Worktree') {
            if ($operands[0] -eq 'start') { continue }
            throw '2: Use --worktree only with session start. Other session commands already know their folder.'
        }
        if ($command -eq 'session' -and $key -eq 'Base' -and $options.Worktree) {
            throw '2: To choose a starting point, run shellwave worktree add NAME --base REF first.'
        }
        if ($command -eq 'session' -and (($key -eq 'Lines' -and $operands[0] -eq 'read') -or ($key -in 'Timeout','Notify' -and $operands[0] -eq 'wait'))) { continue }
        throw "2: $((Get-SwOptionWord)[$key]) is not available for this command. Run shellwave help."
    }

    $sessionOptions = $options.Backend -or $options.Conversation -or $options.Cwd -or $options.RequestId
    if ($sessionOptions -and $command -ne 'session') { throw '2: Session options require a session command.' }
    if ($options.DeviceAuth -and $command -ne 'auth') { throw '2: Use --device-auth with auth login codex or grok.' }
    if ($options.Check -and ($command -ne 'auth' -or $operands[0] -ne 'status' -or $operands[1] -ne 'goose')) {
        throw '2: Use --check only with auth status goose.'
    }

    if ($command -in 'session','auth') {
        if ($duplicateFlag) { throw '2: Duplicate flag.' }
        if ($options.Scope -or $options.Manifest -or $options.Provider) {
            throw '2: --scope, --manifest and --provider are unavailable for auth and session.'
        }
        $actions = if ($command -eq 'session') { 'start','resume','stop','attach','forget' } else { 'login','logout','status' }
        $action = [string]$operands[0]
        $tool = $null
        if ($command -eq 'session') {
            $tool = @{
                rename='rename ID NAME'; note='note ID TEXT'; find='find TEXT'; send='send ID TEXT'
                read='read ID [--lines N]'; wait='wait ID [--timeout S] [--notify]'
            }[$action]
        }
        if ($tool) {
            $least = if ($action -in 'rename','note','send') { 3 } else { 2 }
            if ($operands.Count -lt $least -or ($action -in 'read','wait' -and $operands.Count -ne 2)) { throw "2: Expected session $tool." }
            if ($options.Quiet -and !$options.Json -and $action -in 'find','read') { throw "2: --quiet would hide the output of session $($action.ToLowerInvariant()). Use --json instead." }
        } elseif ($command -cnotmatch '\A[a-z]+\z' -or $action -cnotmatch '\A[A-Za-z]+\z' -or
            !(($action -eq 'list' -and $operands.Count -eq 1) -or ($action -in $actions -and $operands.Count -eq 2))) {
            throw "2: Invalid action or arguments. Run shellwave help $command."
        }
        $operands[0] = $action.ToLowerInvariant()
        if ($action -ne 'list' -and !$tool) {
            $target = $operands[1]
            if ($command -eq 'auth' -or $action -eq 'start') {
                if ($target -cnotmatch '\A[A-Za-z]+\z' -or $target -notin 'claude','codex','grok','opencode','hermes','goose') {
                    throw '2: Unknown agent. Run shellwave auth list.'
                }
            } elseif ($target -cnotmatch '\A[a-fA-F0-9]{12}\z') { throw '2: Expected a ShellWave session ID.' }
            $operands[1] = $target.ToLowerInvariant()
        }

        if ($options.DeviceAuth -and ($action -ne 'login' -or $operands[1] -notin 'codex','grok')) {
            throw '2: Use --device-auth with auth login codex or grok.'
        }
        if ($sessionOptions -and ($action -notin 'start','resume' -or
            ($action -eq 'resume' -and ($options.Cwd -or $options.RequestId)))) {
            throw '2: Only start accepts --cwd and --request-id. Only start and resume accept --backend and --conversation.'
        }
        $requiresConsent = $action -in 'logout','stop','forget'
        if ($options.Yes -and !$requiresConsent) { throw '2: Use --yes only for logout, stop or forget.' }
        if (!$options.WhatIf) {
            if ($requiresConsent -and !$options.Yes) { throw '2: This action requires --yes.' }
            if (($options.Json -or $options.Quiet) -and ($action -in 'login','logout' -or $options.Backend -eq 'foreground')) {
                throw '2: Console handoff is unavailable with --json or --quiet.'
            }
        }
    } elseif ($command -in 'install','update','uninstall') {
        # Packages applies the desktop default after checking for Server Core.
        for ($i = 0; $i -lt $operands.Count; $i++) {
            $name = $operands[$i].ToLowerInvariant()
            if ($name -notin 'desktop','connect' -or ($i -gt 0 -and $name -eq $operands[0]) -or $i -gt 1) {
                throw '2: Expected desktop or connect, each at most once.'
            }
            $operands[$i] = $name
        }
    } elseif ($command -eq 'apply') {
        if (($operands.Count + [int]$options.ContainsKey('Manifest')) -ne 1) {
            throw '2: Supply one manifest path, positionally or with --manifest.'
        }
    } elseif ($command -eq 'config') {
        $arity = @{ list = 1; get = 2; set = 3 }
        if (!$operands.Count -or $arity[$operands[0]] -ne $operands.Count) {
            throw '2: Expected config list, config get KEY or config set KEY VALUE.'
        }
        $operands[0] = $operands[0].ToLowerInvariant()
    } elseif ($command -eq 'help' -and $operands.Count) {
        $operands[0] = $operands[0].ToLowerInvariant()
        if ($operands.Count -gt 1 -or $operands[0] -notin (Get-SwHelpTopic)) { throw '2: Name one command after help. Run shellwave help.' }
    } elseif ($command -notin '','status','stats','doctor','version','help','export','self-update' -or $operands.Count) {
        throw '2: Unknown command or unexpected arguments. Run shellwave help.'
    }

    return @{ Command = $command; Operands = $operands; Options = $options }
}
