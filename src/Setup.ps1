# Read-only onboarding. Discovery never runs an agent or inspects its credentials.
function Test-SwSetupLoopback {
    param([ValidateRange(1,65535)][int]$Port=8000)
    $client = [Net.Sockets.TcpClient]::new()
    $handle = $null
    try {
        # A single explicit local endpoint. Do not follow redirects or use a proxy.
        $connection = $client.BeginConnect([Net.IPAddress]::Loopback,$Port,$null,$null)
        $handle = $connection.AsyncWaitHandle
        if (!$handle.WaitOne(1000)) { return $false }
        $client.EndConnect($connection)
        return $true
    } catch { return $false }
    finally {
        if ($handle) { $handle.Dispose() }
        $client.Close()
    }
}

$script:SwHerdrGuide = 'https://herdr.dev/tui/docs/install/'

function Get-SwAgentGuide {
    param([string]$Agent)
    # The publisher's own installation page for each agent.
    @{
        claude='https://code.claude.com/docs/en/setup'; codex='https://developers.openai.com/codex/cli'
        grok='https://docs.grok.com/build/overview'; opencode='https://opencode.ai/docs'
        hermes='https://hermesagent.com/docs/getting-started/installation'; goose='https://goose-docs.ai/docs/getting-started/installation/'
    }[$Agent]
}

function Get-SwSetupPlan {
    param([array]$Agents,[string]$Name)
    $available = @($Agents | Where-Object installed | ForEach-Object agent)
    if (!$Name) {
        $Name = $env:SHELLWAVE_DEFAULT_AGENT
        if (!$Name -or $Name -notin $available) {
            $Name = ''
            if ($available.Count) { $Name = $available[0] }
        }
    }
    if ($Name -and $Name -notin @($Agents | ForEach-Object agent)) {
        throw '2: Unknown agent. Run shellwave setup to list supported agents.'
    }
    $Name = $Name.ToLowerInvariant()
    $next = @('Install a supported agent CLI, then run shellwave setup.')
    if ($Name) {
        if ($Name -in $available) {
            $next = @("shellwave auth status $Name","shellwave session start $Name")
        } else {
            $next = @("Get it from $(Get-SwAgentGuide $Name) and run shellwave setup $Name again. If you already have it, set SHELLWAVE_AGENT_$($Name.ToUpperInvariant()) to the full path of its .exe file.")
        }
    }
    return @{ available=$available; selected=$Name; installed=($Name -in $available); next=$next }
}

function Invoke-SwSetupCommand {
    param([hashtable]$Context)
    $argsList = $Context.Operands
    if ($argsList.Count -gt 3 -or ($argsList.Count -ge 2 -and
            ($argsList[0] -ne 'opencode' -or $argsList[1] -ne 'loopback'))) {
        throw '2: Use shellwave setup [agent] or shellwave setup opencode loopback [PORT].'
    }
    $port = 8000
    $retry = 'shellwave setup opencode loopback'
    if ($argsList.Count -eq 3) {
        if ($argsList[2] -cnotmatch '\A[1-9][0-9]{0,4}\z' -or [int]$argsList[2] -gt 65535) {
            throw '2: Specify one local TCP port from 1 to 65535.'
        }
        $port = [int]$argsList[2]
        $retry += " $port"
    }
    $inventory = Invoke-SwAuth -Context @{ Operands=@('list'); Options=@{ DeviceAuth=$false } }
    $agents = $inventory.data.agents
    $name = ''
    if ($argsList.Count) { $name = $argsList[0] }
    $data = Get-SwSetupPlan -Agents $agents -Name $name
    $data.agents = $agents
    $data.herdr = $inventory.data.herdr
    $data.loopback = 'not-checked'
    $code = 0
    $message = $inventory.message
    $lead = ' Next: '
    if ($name -and !$data.installed) {
        $code = 3
        $message = "$(Get-SwAgentLabel $data.selected) is not installed."
        $lead = ' '
    } elseif (!$data.available.Count) { $message += ' Supported: ' + (($agents | ForEach-Object agent) -join ', ') + '.' }
    if ($argsList.Count -ge 2) {
        $data.loopbackPort = $port
        if ($Context.Options.WhatIf) { $message += " Would check TCP on 127.0.0.1:$port." }
        elseif (Test-SwSetupLoopback -Port $port) {
            $data.loopback = 'reachable'
            $message += " TCP 127.0.0.1:$port accepted a connection. Model access remains unverified."
        } else {
            $code = 3
            $data.loopback = 'unreachable'
            $message += " TCP 127.0.0.1:$port unavailable. Check the local tunnel or model server."
            if ($data.installed) { $data.next = @($retry) }
        }
    }
    $message += $lead + ($data.next -join ' then ')
    return New-SwResult -Command setup -ExitCode $code -Message $message -Data $data
}

function Get-SwSetupStep {
    param($Data)
    # What to do next, as labels and lines to copy.
    if (!$Data.available.Count) {
        foreach ($agent in $Data.agents) { @{ label=(Get-SwAgentLabel $agent.agent); command=(Get-SwAgentGuide $agent.agent) } }
        @{ label='Then check again'; command='shellwave setup' }
        return
    }
    if ($Data.next.Count -eq 2) {
        @{ label='Check sign-in'; command=$Data.next[0] }
        @{ label="Start $(Get-SwAgentLabel $Data.selected) here"; command=$Data.next[1] }
        # Herdr does not report the state of Goose.
        if (!$Data.herdr -and $Data.selected -ne 'goose') { @{ label='See when it needs you'; command="Optional Herdr, $script:SwHerdrGuide" } }
    } elseif ($Data.installed) { @{ label='Check again'; command=$Data.next[0] } }
    $other = @($Data.available | Where-Object { $_ -ne $Data.selected })
    if ($other.Count) { @{ label='Use another agent'; command="shellwave setup $($other[0])" } }
    @{ label='Open the dashboard'; command='shellwave' }
}

function Format-SwSetupSummary {
    param($Result,$Capabilities)
    $data = $Result.data
    $steps = @(Get-SwSetupStep -Data $data)
    $text = ($Result.message -split ' Next: ')[0]
    if ($Capabilities.interactive -and $Capabilities.width -ge 61) {
        $page = @{ Width=[Math]::Min(100,$Capabilities.width - 1); Capabilities=$Capabilities }
        $rows = @(foreach ($agent in $data.agents) { Format-SwAgentCell -Agent $agent -Chosen ($agent.agent -eq $data.selected) @page })
        Format-SwCard -Title @('Setup','heading') -Rows $rows -Status @("$($data.available.Count) installed",'dim') @page
        if (!$data.available.Count) { Format-SwParagraph -Text 'ShellWave runs coding agents that are installed on this PC. Install one of these first.' @page }
        elseif ($data.loopbackPort -or !$data.installed) { Format-SwParagraph -Text $text @page }
        return Format-SwStep -Step $steps -Capabilities $Capabilities
    }
    Format-SwText -Text $text -Token heading -Capabilities $Capabilities
    ''
    if ($data.available.Count) { 'Next steps' } else { 'Install one of these first' }
    foreach ($step in $steps) { '  {0,-24} {1}' -f $step.label,$step.command }
}
