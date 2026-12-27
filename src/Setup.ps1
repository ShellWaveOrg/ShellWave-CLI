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
    $next = @('Install a supported agent CLI, reopen your terminal and run shellwave setup.')
    if ($Name) {
        if ($Name -in $available) {
            $next = @("shellwave auth status $Name","shellwave session start $Name")
        } else {
            $next = @("Install the $Name CLI, reopen your terminal and run shellwave setup $Name.")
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
    if ($name -and !$data.installed) { $code = 3 }
    if (!$data.available.Count) { $message += ' Supported: ' + (($agents | ForEach-Object agent) -join ', ') + '.' }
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
    $message += ' Next: ' + ($data.next -join ' then ')
    return New-SwResult -Command setup -ExitCode $code -Message $message -Data $data
}

function Format-SwSetupSummary {
    param($Result,$Capabilities)
    if ($Capabilities.interactive -and $Capabilities.width -ge 61) {
        $width = [Math]::Min(100,$Capabilities.width - 1)
        $data = $Result.data
        $rows = @(foreach ($agent in $data.agents) {
            Format-SwAgentCell -Agent $agent -Chosen ($agent.agent -eq $data.selected) -Width $width -Capabilities $Capabilities
        })
        Format-SwCard -Title @('Setup','heading') -Rows $rows -Status @("$($data.available.Count) installed",'dim') -Width $width -Capabilities $Capabilities
        return Format-SwNoticeCard -Title @('Next steps','heading') -Text $Result.message -Width $width -Capabilities $Capabilities
    }
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
}
