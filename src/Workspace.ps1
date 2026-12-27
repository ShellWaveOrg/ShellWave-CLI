# IDs from Desktop's ToolCatalog. Import only the agent projection, never execute
# commands, paths or extensions supplied by a portable profile.
function Get-SwWorkspaceMap {
    [ordered]@{claude='claude-code';codex='codex-cli';grok='grok-build';opencode='opencode';hermes='hermes';goose='goose'}
}

function Get-SwWorkspaceClient {
    # Desktop WorkspaceCatalog.Clients is a subset of the supported CLI agents.
    @{codex='Codex CLI';claude='Claude Code';opencode='OpenCode'}
}

function Read-SwWorkspaceSelection {
    param([string]$Path,[string]$Directory)
    $json = Read-SwTextFile -Path $Path -Base $Directory -Limit 64KB
    try {
        $document = ConvertFrom-SwDocumentJson -Text $json -AllowNull
        if ($document.Schema -isnot [int] -and $document.Schema -isnot [long]) { throw 'Schema' }
        if ($document.Schema -ne 1) { throw 'Version' }
        foreach ($field in $document.PSObject.Properties.Name) {
            if ($field -cnotin 'Schema','Tools','Models','Servers','Skills','Client') { throw 'Field' }
        }
        $count = 0
        foreach ($field in 'Tools','Models','Servers','Skills') {
            if ($document.$field -isnot [array]) { throw 'Array' }
            $count += $document.$field.Count
        }
        if ($count -gt 100 -or $document.Skills.Count -gt 50) { throw 'Size' }
        # Match Desktop's structural checks without needing its catalog or
        # loading any resources named in the profile.
        foreach ($field in 'Models','Servers') {
            $ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            foreach ($id in $document.$field) {
                if ($id -isnot [string] -or !$id.Length -or $id.Length -gt 200 -or $id -match '\p{Cc}' -or !$ids.Add($id)) { throw 'Reference' }
            }
        }
        $slugs = @{}
        foreach ($skill in $document.Skills) {
            Assert-SwManifestObject $skill @('Repo','Slug','Commit')
            if ($skill.Repo -isnot [string] -or $skill.Repo.Contains('..') -or
                $skill.Repo -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_][A-Za-z0-9_.-]{0,99}\z' -or
                $skill.Slug -isnot [string] -or $skill.Slug.Length -gt 64 -or $skill.Slug -cnotmatch '\A[a-z0-9]+(-[a-z0-9]+)*\z' -or
                $skill.Slug -cmatch '\A(con|prn|aux|nul|com[0-9]|lpt[0-9])\z' -or $slugs[$skill.Slug] -or
                $skill.Commit -isnot [string] -or $skill.Commit -cnotmatch '\A[a-f0-9]{40}\z') { throw 'Skill' }
            $slugs[$skill.Slug] = $true
        }
        $seen = @{}
        foreach ($tool in $document.Tools) {
            if ($tool -isnot [string] -or $tool -cnotmatch '\A[a-z0-9][a-z0-9._-]{0,199}\z' -or $seen[$tool]) { throw 'Tool' }
            $seen[$tool] = $true
        }
        $preferred = ''
        if ($null -ne $document.Client) {
            $clients = Get-SwWorkspaceClient
            if ($document.Client -isnot [string] -or $document.Client -cnotin $clients.Values) { throw 'Client' }
            foreach ($name in $clients.Keys) {
                if ($clients[$name] -ceq $document.Client) { $preferred = $name }
            }
        }
        return @{tools=$document.Tools;preferred=$preferred}
    } catch { throw '2: Expected a ShellWave Desktop schema 1 workspace profile with unique property names. See shellwave help workspace.' }
}

function Get-SwWorkspaceTeam {
    param([string]$Path,[string]$Directory)
    $selection = Read-SwWorkspaceSelection -Path $Path -Directory $Directory
    $map = Get-SwWorkspaceMap
    $agents = @{}
    foreach ($name in $map.Keys) { $agents[$map[$name]] = $name }
    $names = @(foreach ($tool in $selection.tools) {
        if (!$agents.ContainsKey($tool)) { continue }
        $name = $agents[$tool]
        if ($name -notin $script:SwRunAgents) {
            throw "2: $name supports sessions only. Choose a team with --agents or remove it from the profile."
        }
        $name
    })
    # An empty selection would otherwise dispatch to every installed agent.
    if ($names.Count -lt 2) { throw '2: Choose a workspace with at least two of Claude Code, Codex, Grok and OpenCode.' }
    return $names
}

function Invoke-SwWorkspaceCommand {
    param($Context)
    $words = $Context.Operands
    $action = if ($words.Count) { $words[0] } else { 'show' }
    $options = $Context.Options
    if ($action -notin 'show','start','export','active' -or ($action -eq 'start' -and $words.Count -ne 2) -or
        ($action -ne 'start' -and $words.Count -gt 1) -or ($action -in 'export','active' -and $options.File)) {
        throw '2: Use workspace show [--file PATH], workspace start AGENT or workspace export.'
    }
    if ($options.Agents -and $action -ne 'export') {
        throw '2: Use --agents only with workspace export.'
    }
    if ($options.Agent -and $action -notin 'export','active') {
        throw '2: Use --agent only with workspace export or workspace active.'
    }
    $directory = Get-SwSessionDirectory $options.Cwd $Context.StartDirectory
    $map = Get-SwWorkspaceMap
    $available = @{}
    foreach ($name in $map.Keys) { $available[$name] = [bool](Resolve-SwAgent -Agent $name) }
    if ($action -in 'export','active') {
        if ($action -eq 'active') {
            $local = Invoke-SwConnectCommand -Context @{Operands=@('sessions');Options=@{};Capabilities=$Context.Capabilities}
            $live = @($local.data.sessions | Where-Object state -eq 'live' | ForEach-Object agent)
            $ids = @(foreach ($name in $map.Keys) { if ($name -in $live) { $map[$name] } })
        } elseif ($options.Agents) {
            # Preserve the requested order and never silently narrow an explicit team.
            $ids = @(foreach ($name in $options.Agents) {
                if (!$available[$name]) { throw "3: Cannot export a team without $name. Run shellwave setup $name." }
                $map[$name]
            })
        } else {
            $ids = @(foreach ($name in $map.Keys) { if ($available[$name]) { $map[$name] } })
        }
        if (!$ids.Count) { throw '3: No matching agents to export. Run shellwave setup or shellwave session list.' }
        $selection = [ordered]@{Schema=1; Tools=$ids; Models=@(); Servers=@(); Skills=@()}
        if ($options.Agent) {
            $client = (Get-SwWorkspaceClient)[$options.Agent]
            if (!$client -or $map[$options.Agent] -notin $ids) {
                throw '2: Select a client present in this export with --agent codex, claude or opencode.'
            }
            $selection.Client = $client
        }
        return New-SwResult workspace 0 'Desktop workspace profile.' $selection
    }
    $file = $options.File
    if (!$file) {
        $folder = [IO.Path]::Combine($directory,'.shellwave')
        if ([IO.Directory]::Exists($folder)) {
            if (!(Test-SwAgentFile -Path $folder -Directory)) { throw '2: Use --file to choose a profile explicitly in a linked project.' }
            $candidate = [IO.Path]::Combine($folder,'workspace.json')
            if ([IO.File]::Exists($candidate)) {
                if ([IO.File]::GetAttributes($candidate) -band 0x441440) { throw '2: Linked profiles require an explicit --file.' }
                $file = $candidate
            }
        }
    }
    $ids = @()
    $preferred = ''
    if ($file) {
        $selection = Read-SwWorkspaceSelection -Path $file -Directory $directory
        $ids = $selection.tools
        $preferred = $selection.preferred
    }
    $rows = @(foreach ($name in $map.Keys) {
        if (!$file -or $map[$name] -cin $ids) {
            [pscustomobject]@{agent=$name; tool=$map[$name]; available=$available[$name]}
        }
    })
    if ($action -eq 'start') {
        $agent = $words[1].ToLowerInvariant()
        if ($agent -eq 'preferred') {
            if (!$options.File -or !$preferred) {
                throw '2: Use workspace start preferred --file PATH with an explicit Desktop client selection.'
            }
            $agent = $preferred
        }
        if (!$file -or $agent -notin $rows.agent) { throw '2: Choose an agent listed in the project workspace profile.' }
        $request = $Context.Clone()
        $request.Command = 'session'
        $request.Operands = @('start',$agent)
        $request.Options = $options.Clone()
        $request.Options.Cwd = $directory
        $result = Invoke-SwSession -Context $request
        $result.command = 'workspace'
        return $result
    }
    $ignored = @($ids | Where-Object { $_ -cnotin $map.Values })
    New-SwResult workspace 0 'Workspace agents. Other Desktop resources remain in Desktop.' @{
        agents=$rows; profile=[bool]$file; otherTools=$ignored; preferredAgent=$preferred
    }
}

function Get-SwConnectState {
    $service = Get-Service -Name ShellWaveConnect -ErrorAction SilentlyContinue
    if (!$service) { return 'Unavailable' }
    return [string]$service.Status
}

function Get-SwSessionEndpoint {
    # The remote end runs only a machine-installed module under the caller's
    # Windows identity. Kerberos and HTTPS are both mandatory, no delegation.
    return {
        param($Verb,$Target)
        $ErrorActionPreference = 'Stop'
        $manifest = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'ShellWaveCLI\ShellWave.psd1'
        Import-Module -Name $manifest -ErrorAction Stop
        $inputContext = @{Command='session';Operands=@('list');Options=@{Json=$true;WhatIf=$true};Capabilities=@{isRemoting=$true}}
        if ($Verb -eq 'stop') {
            $inputContext.Operands = @('stop',$Target)
            $inputContext.Options = @{Json=$true;Yes=$true}
        }
        $reply = ShellWave\Invoke-SwCommand -Context $inputContext
        if ($reply.exitCode -ne 0) { throw 'Session operation failed.' }
        [pscustomobject]@{changed=$reply.changed; total=$reply.data.sessions.Count; sessions=@($reply.data.sessions | Where-Object { $_ } |
            Select-Object -First 200 -Property id,agent,state,activity,backend)}
    }
}

function Invoke-SwRemoteSession {
    param([string]$Computer,[string]$Action,[string]$Id)
    $remote = Get-SwSessionEndpoint
    $settings = New-PSSessionOption -OpenTimeout 10000 -OperationTimeout 30000
    Invoke-Command -ComputerName $Computer -UseSSL -Authentication Kerberos -SessionOption $settings -ScriptBlock $remote -ArgumentList $Action,$Id -ErrorAction Stop
}

function Invoke-SwConnectCommand {
    param($Context)
    $words = $Context.Operands
    $action = if ($words.Count) { $words[0] } else { 'status' }
    $computer = [string]$words[1]
    $id = [string]$words[2]
    $preview = $Context.Options.WhatIf
    if ($action -notin 'status','sessions','stop' -or ($action -eq 'status' -and $computer) -or
        ($action -ne 'stop' -and ($id -or $Context.Options.Yes)) -or
        ($action -eq 'stop' -and ($id -cnotmatch '\A[a-f0-9]{12}\z' -or (!$preview -and !$Context.Options.Yes)))) {
        throw '2: Use connect status, connect sessions [HOST] or connect stop HOST ID --yes.'
    }
    if ($computer) {
        Assert-SwRemoteHost $computer
        if ($computer -notin (Get-SwMachinePolicy).RemoteHosts) { throw '3: Host is not allowed. Check shellwave policy.' }
        if ($preview) { return New-SwResult connect 0 "Would request $action on $computer over WinRM HTTPS." }
        try {
            $reply = Invoke-SwRemoteSession -Computer $computer -Action $action -Id $id
            if (!$reply -or $reply -is [array] -or $reply.changed -isnot [bool]) { throw 'Invalid response.' }
            if ($action -eq 'stop') { return New-SwResult connect 0 "Stop request completed for $id." @{} $reply.changed }
            # PS remoting deserializes arrays as ArrayList. An absent collection
            # or an incomplete page must never look like an idle host.
            if ($reply.changed -or $reply.total -isnot [int] -or $reply.total -lt 0 -or
                $reply.sessions -isnot [Collections.IList] -or
                $reply.sessions.Count -ne [Math]::Min(200,$reply.total)) { throw 'Incomplete response.' }
        } catch { throw '3: Remote operation unconfirmed. Check Kerberos, WinRM HTTPS, the machine CLI and session ownership before retrying.' }
    } else {
        $request = $Context.Clone()
        $request.Command = 'session'
        $request.Operands = @('list')
        $request.Options = @{Json=$true;WhatIf=$true}
        $local = Invoke-SwSession -Context $request
        if ($local.exitCode) { throw '3: Local sessions unavailable. Run shellwave session list.' }
        $reply = $local.data
    }
    $seen = @{}
    $rows = @(foreach ($row in $reply.sessions) {
        foreach ($field in 'id','agent','state','activity','backend') {
            if ($row.$field -isnot [string]) { throw '3: Invalid session field.' }
        }
        if ($row.id -cnotmatch '\A[a-f0-9]{12}\z' -or $seen[$row.id] -or $row.agent -cnotin (Get-SwWorkspaceMap).Keys -or
            $row.state -cnotin 'live','stopped','unknown' -or $row.activity -cnotin 'unknown','idle','working','blocked','done' -or
            $row.backend -cnotin 'foreground','herdr') { throw '3: Unrecognized session response.' }
        $seen[$row.id] = $true
        [pscustomobject]@{id=$row.id;agent=$row.agent;state=$row.state;activity=$row.activity;backend=$row.backend}
    })
    $total = $rows.Count
    if ($computer) { $total = $reply.total }
    $data = @{sessions=$rows;total=$total;truncated=($total -gt $rows.Count)}
    if ($action -eq 'status') {
        $data.service = Get-SwConnectState
        $data.installedVersion = $null
        try {
            $current = Get-SwComponent -Name connect
            $data.installedVersion = $current.version
            $data.upgradeIssue = Get-SwConnectUpgradeIssue $current
        } catch {
            $data.upgradeIssue = 'Cannot verify Connect registration. Run shellwave doctor.'
        }
        $data.desktopProcesses = @(Get-Process -Name ShellWave -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -eq "$env:LOCALAPPDATA\Programs\ShellWave\ShellWave.exe" } |
            Where-Object { $_.SessionId -eq [Diagnostics.Process]::GetCurrentProcess().SessionId } |
            Select-Object -Property Id,ProcessName)
    }
    New-SwResult connect 0 "Showing $($rows.Count) of $total CLI session(s)." $data
}

function Format-SwWorkspaceSummary {
    param($Result,$Capabilities)
    $data = $Result.data
    if ($data.Schema) { return ConvertTo-Json $data -Depth 5 }
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
    if ($Result.command -eq 'policy') {
        foreach ($key in $data.Keys) { "$key = $($data[$key] -join ', ')" }
    }
    if ($data.service) { "Connect service $($data.service). Desktop processes in this Windows session $($data.desktopProcesses.Count)." }
    if ($data.installedVersion) { "Connect MSI  $($data.installedVersion)" }
    if ($data.upgradeIssue) { Format-SwText -Text $data.upgradeIssue -Token warn -Capabilities $Capabilities }
    if ($data.preferredAgent) { "Desktop client  $($data.preferredAgent)" }
    foreach ($row in $data.agents) {
        if ($row.available) { "Ready  $($row.agent)" } else { "Missing  $($row.agent)  Run shellwave setup $($row.agent)" }
    }
    foreach ($row in $data.sessions) { "$($row.id)  $($row.agent)  $($row.state)  $($row.activity)" }
}
