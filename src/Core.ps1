function New-SwResult {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Pure constructor for the result envelope.')]
    param([string]$Command, [int]$ExitCode, [string]$Message, $Data = @{}, [bool]$Changed = $false)
    [pscustomobject][ordered]@{
        schemaVersion = 1
        command = $Command
        exitCode = $ExitCode
        message = $Message
        changed = $Changed
        data = $Data
    }
}

function ConvertTo-SwFailure {
    param([string]$Command, [string]$Message)
    if ($Message -match '^([236]): (.+)$') {
        return New-SwResult -Command $Command -ExitCode ([int]$Matches[1]) -Message $Matches[2]
    }
    # Arbitrary native errors can contain URLs and local paths.
    New-SwResult -Command $Command -ExitCode 1 -Message 'ShellWave could not complete the command. Run shellwave doctor.'
}

function Resolve-SwProvider {
    param([string]$Preference)
    if ($Preference -ne 'auto') { return $Preference }
    if (!(Test-SwPackageServerCore)) {
        $path = Resolve-SwWinget
        if ($path -and (Get-SwInspectWingetVersion -Path $path)) { return 'winget' }
    }
    return 'direct'
}

function Invoke-SwCommand {
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $command = $Context.Command
    $script:SwLogLevel = $Context.Options.LogLevel
    $logged = $Context.Operands
    if ($Context.Arguments) { $logged = $Context.Arguments }
    $spec = Get-SwCommandSpec -Name $command
    if ($spec -or $command -in 'auth','session') { $logged = @($command) }
    Write-SwLog -Event start -Fields @{ command=$command; arguments=$logged }
    if ($script:SwLogLevel -eq 'debug') {
        Write-SwLog -Event dispatch -Level debug -Fields @{command=$command;provider=$Context.Provider}
    }
    try {
        $result = switch ($command) {
            'version' {
                $version = $ExecutionContext.SessionState.Module.Version.ToString()
                New-SwResult -Command version -ExitCode 0 -Message "ShellWave CLI $version" -Data @{version=$version}
            }
            'help' {
                $usage = @'
ShellWave CLI
  shellwave                            Open dashboard in an interactive terminal
  shellwave status | stats | doctor    Inspect components, local reports or prerequisites
  shellwave install | update | uninstall [desktop] [connect] [--manifest PATH]
  shellwave apply PATH                 Reconcile a trusted manifest
  shellwave export                     Write a manifest to stdout
  shellwave config list | get KEY | set KEY VALUE
  shellwave auth list | status AGENT | login AGENT [--device-auth] | logout AGENT --yes
  shellwave auth status goose --check   Test the provider (sends a model request)
  shellwave session start AGENT [--cwd PATH] [--backend auto|herdr|foreground]
      [--worktree NAME] [--request-id KEY]
  shellwave session list | attach ID | resume ID [--conversation PROVIDER_ID]
  shellwave session stop ID --yes | forget ID --yes
  shellwave session rename ID NAME | note ID TEXT | find TEXT
  shellwave session read ID [--lines N] | send ID TEXT | wait ID [--timeout S] [--notify]
  Agents: claude codex grok opencode hermes goose
  shellwave self-update | version | help [COMMAND] [--all]

Options
  --provider auto|winget|direct         Choose how to install packages
  --manifest PATH                       Supply trusted installer coordinates
  --scope User|Machine                  Select configuration or CLI installation scope
  --what-if                             Preview changes
  --yes                                 Accept agreements or Connect removal
  --log-level debug|info|warn|error
  --json  --quiet  --no-color  --ascii
'@
                $assist = "Ask your agents`n" + ((Get-SwCommandHelp) -join "`n")
                $usage = $usage.Replace("`r`n","`n").Replace("`nOptions`n","`n$assist`n`nOptions`n")
                $help = @{text=$usage}
                if ($Context.Options.All) { $help.all = $true }
                if ($Context.Operands) {
                    $help.topic = $Context.Operands[0]
                    $help.text = (Get-SwHelpText -Name $help.topic) -join "`n"
                }
                New-SwResult -Command help -ExitCode 0 -Message 'ShellWave CLI' -Data $help
            }
            { $_ -in 'status','doctor','stats' } { Invoke-SwInspect -Context $Context }
            { $_ -in 'install','update','uninstall','apply','export' } { Invoke-SwPackages -Context $Context }
            { $_ -in 'config','self-update' } { Invoke-SwState -Context $Context }
            'session' { Invoke-SwSession -Context $Context }
            'auth' { Invoke-SwAuth -Context $Context }
            { $spec } { & $spec.run -Context $Context }
            default { throw '2: Unknown command. Run shellwave help.' }
        }
    } catch {
        $result = ConvertTo-SwFailure $command $_.Exception.Message
    }
    Write-SwLog -Event end -Fields @{command=$command; exitCode=$result.exitCode; changed=$result.changed}
    return $result
}

function Format-SwSummary {
    param($Result, $Capabilities)
    $data = $Result.data
    if ($Result.command -eq 'help' -and $data.text) {
        if ($data.topic -or $data.all) { return $data.text }
        return Get-SwHelpOverview
    }
    if ($Result.command -eq 'export' -and !$Result.exitCode) {
        return ConvertTo-Json -InputObject $data -Depth 12
    }
    if ($Result.command -eq 'version' -and $Capabilities.interactive) {
        Get-SwBanner -Capabilities $Capabilities
    }
    # Terminal text stands alone on stdout, so it can go to a file or another command.
    if ($Result.command -eq 'session' -and $data.text) { return $data.text }
    $spec = Get-SwCommandSpec -Name $Result.command
    if ($spec) {
        if ($Result.exitCode -in 0,4) { return & $spec.format $Result $Capabilities }
        return Format-SwText -Text $Result.message -Token error -Capabilities $Capabilities
    }
    $token = 'heading'
    if ($Result.exitCode) { $token = 'error' }
    $title = $Result.message
    if ($Result.command -eq 'stats' -and $data.usageNote) { $title = 'ShellWave statistics' }
    if ($Result.command -eq 'status' -and $data.components) { $title = 'ShellWave components' }
    Format-SwText -Text $title -Token $token -Capabilities $Capabilities
    if ($data.agents) {
        if ($data.herdr) { 'Herdr is installed. Sessions can keep running in the background.' }
        else { 'Herdr (optional) is not installed. Sessions run in this terminal until you exit them.' }
        '{0,-10} {1,-10} {2}' -f 'Agent','Status','Sign in or install'
    }
    foreach ($agent in $data.agents) {
        $label,$step = 'missing',(Get-SwAgentGuide $agent.agent)
        if ($agent.installed) { $label,$step = 'available',"shellwave auth login $($agent.agent)" }
        Format-SwText ("{0,-10} {1,-10} {2}" -f $agent.agent,$label,$step) heading $Capabilities
    }
    foreach ($row in $data.sessions) {
        Format-SwText "$($row.id)  $($row.agent)  $($row.backend)  $($row.state)  $($row.activity)  $($row.cwd)" heading $Capabilities
        if ($row.name) { Format-SwText "    Name  $($row.name)" dim $Capabilities }
        if ($row.note) { Format-SwText "    Note  $($row.note)" dim $Capabilities }
    }
    foreach ($item in $data.components) {
        $state = 'warn'
        $word = 'absent'
        if ($item.installed) {
            $word = 'unhealthy'
            $state = 'error'
            if ($item.healthy) { $word = 'installed'; $state = 'ok' }
        }
        $symbol = Get-SwGlyph -Name $state -Capabilities $Capabilities
        Format-SwText "$symbol $($item.name)  $word  $($item.version)  $($item.detail)" $state $Capabilities
    }
    if ($Result.command -eq 'stats' -and $data.usageNote) {
        $count = $data.updateFailureReports
        if ($null -eq $count) { $count = 'unavailable' }
        "Installed components       $($data.installedComponents)"
        "Retained failure reports   $count"
        $data.usageNote
    }
    if ($data.provider) { "Provider   $($data.provider)" }
    foreach ($check in $data.checks) {
        $symbol = Get-SwGlyph -Name $check.state -Capabilities $Capabilities
        Format-SwText "$symbol $($check.state)  $($check.name)  $($check.detail)" $check.state $Capabilities
        if ($check.state -ne 'ok') { Format-SwText "    $($check.fix)" dim $Capabilities }
    }
    foreach ($op in $data.operations) {
        $state = 'ok'
        if ($op.exitCode) { $state = 'error' }
        $symbol = Get-SwGlyph -Name $state -Capabilities $Capabilities
        Format-SwText "$symbol $state  $($op.name)  $($op.action)  $($op.message)" $state $Capabilities
    }
}

function Invoke-SwCli {
    [CmdletBinding()]
    [OutputType([int])]
    param([AllowEmptyCollection()][string[]]$Arguments = @(), [string]$Root)
    $ErrorActionPreference = 'Stop'
    $flags = $Arguments
    $end = [Array]::IndexOf($Arguments,'--')
    if ($end -ge 0) { $flags = @($Arguments | Select-Object -First $end) }
    $json = $flags -contains '--json'
    $quiet = $flags -contains '--quiet'
    $caps = $null
    $unread = $true
    $name = ''
    try {
        try {
            $ctx = ConvertFrom-SwArguments -Arguments $Arguments
            $unread = $false
            $name = $ctx.Command
            $options = @{
                Json=$false; Quiet=$false; Yes=$false; NoColor=$false; Ascii=$false
                WhatIf=$false; LogLevel='info'; Manifest=''; Provider='auto'; Scope='User'
            }
            if ($name -eq 'self-update') { $options.Scope = $null }
            $ctx.Root = $Root
            $ctx.StartDirectory = (Get-Location).ProviderPath
            $ctx.Arguments = $Arguments
            $ctx.Config = Get-SwConfig
            foreach ($key in 'provider','logLevel','ascii','noColor') {
                if ($ctx.Options.ContainsKey($key)) { $ctx.Config[$key] = $ctx.Options[$key] }
            }
            foreach ($source in $ctx.Config, $ctx.Options) {
                foreach ($key in $source.Keys) { $options[$key] = $source[$key] }
            }
            $ctx.Options = $options
            $caps = Get-SwCapabilities -Options $options
            $ctx.Capabilities = $caps
            $ctx.Provider = $options.Provider
            if ($name -in 'install','update','uninstall','apply','doctor','') {
                $ctx.Provider = Resolve-SwProvider $options.Provider
            }
            if (!$Arguments.Count -and ($caps.interactive -or $caps.isRemoting -or $Host.Name -match 'ISE')) {
                $name = 'tui'
                Write-SwLog -Event start -Fields @{command=$name;arguments=@()}
                $rc = Start-SwTui -Context $ctx
                Write-SwLog -Event end -Fields @{command=$name;exitCode=[int]$rc}
                return [int]$rc
            }
            if (!$name) { $name = 'help'; $ctx.Command = $name }
            $ctx.Progress = {
                param($Message, [int]$Percent)
                if (!$quiet -and $Percent -lt 0) {
                    # No percentage is known while an agent works.
                    [Console]::Error.WriteLine((Format-SwText -Text $Message -Token dim -Capabilities $caps))
                } elseif (!$quiet) {
                    $line = Format-SwProgress -Capabilities $caps -Message $Message -Percent $Percent -Tick $Percent
                    [Console]::Error.WriteLine($line)
                }
            }
            $result = Invoke-SwCommand -Context $ctx
        } catch {
            $result = ConvertTo-SwFailure $name $_.Exception.Message
            # Words of a question or session text must not reach the log, even known ones.
            $logged = $Arguments
            if ($Arguments | Where-Object { $_ -and ($_ -eq 'session' -or (Get-SwCommandSpec -Name $_)) }) { $logged = @() }
            Write-SwLog -Event end -Fields @{command=$name;arguments=$logged;exitCode=$result.exitCode} -Level error
        }
        if ($json) {
            [Console]::Out.WriteLine((ConvertTo-Json -InputObject $result -Depth 12 -Compress))
        } elseif (!$quiet) {
            if ($null -eq $caps) {
                # The command could not be read, so look for the two flags that matter here.
                $found = Get-SwCapabilities -Options @{ NoColor=$flags -contains '--no-color'; Ascii=$flags -contains '--ascii' }
                if ($found.interactive) { $caps = $found } else { $caps = @{vt=$false;glyphs='ascii'} }
            }
            # A redirected error stream gets plain text, and then the answer does too.
            $lines = @()
            if ($caps.interactive -and !(Test-SwAgentErrorRedirected)) { $lines = @(Format-SwResultCard -Result $result -Capabilities $caps -Arguments $flags -Unread:$unread) }
            $card = $lines.Count -gt 0
            if (!$card) {
                $lines = @(Format-SwSummary $result $caps)
                if ($result.message -match '^Unknown command') {
                    $lines += foreach ($step in (Get-SwCommandHint -Arguments $flags -Capabilities $caps).steps) { "$($step.label): $($step.command)" }
                }
            }
            $text = $lines -join [Environment]::NewLine
            if ($result.exitCode -in 1,2,3,6) { [Console]::Error.WriteLine($text) }
            else { [Console]::Out.WriteLine($text) }
            # Keep the answer alone on stdout, so it can go to a file or another command.
            $spec = Get-SwCommandSpec -Name $result.command
            if (!$card -and $spec.note -and !$result.exitCode -and $result.data.status -ne 'planned') {
                [Console]::Error.WriteLine((Format-SwText -Text $result.message -Token dim -Capabilities $caps))
            }
        }
        return [int]$result.exitCode
    } finally {
        if ($caps) { Restore-SwTerminal -Capabilities $caps }
    }
}
