function Get-SwSessionId {
    param([string]$RequestId)
    if (!$RequestId) { return [guid]::NewGuid().ToString('N').Substring(0,12) }
    $hash = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($RequestId))
        return [BitConverter]::ToString($bytes,0,6).Replace('-','').ToLowerInvariant()
    } finally { $hash.Dispose() }
}

function Test-SwSessionOwner {
    param($Owner,[switch]$Server)
    if ($Owner -isnot [pscustomobject] -or
        ($Owner.processId -isnot [int] -and $Owner.processId -isnot [long]) -or
        $Owner.processId -le 0 -or $Owner.processId -gt [int]::MaxValue -or
        $Owner.started -isnot [string] -or $Owner.started -cnotmatch '^[1-9][0-9]{0,18}\z') { return $false }
    if ($Server -and ($Owner.name -isnot [string] -or $Owner.name -cnotmatch '^sw-[a-f0-9]{16}\z')) { return $false }
    return $true
}

function Enter-SwSessionLock {
    param([string]$Registry)
    # Hold this lock for reconciliation and commit only, never across input.
    $watch = [Diagnostics.Stopwatch]::StartNew()
    do {
        try { return [IO.File]::Open("$Registry.lock",'OpenOrCreate','Write','None') }
        catch [IO.IOException] {
            if (($_.Exception.HResult -band 65535) -notin 32,33) { break }
            Start-Sleep -Milliseconds 50
        } catch { break }
    } while ($watch.ElapsedMilliseconds -lt 4000)
    throw '3: Session registry busy or unavailable. Retry shortly.'
}

function Read-SwRegistryFile {
    param([string]$Path)
    if (![IO.File]::Exists($Path)) {
        return [pscustomobject]@{version=1; server=$null; sessions=@()}
    }
    try {
        if ([IO.FileInfo]::new($Path).Length -gt 4MB) { throw 'size' }
        $text = [IO.File]::ReadAllText($Path,[Text.UTF8Encoding]::new($false,$true))
        if (!$text.TrimStart().StartsWith('{')) { throw 'root' }
        $db = ConvertFrom-Json -InputObject $text -ErrorAction Stop
        if (($db.version -isnot [int] -and $db.version -isnot [long]) -or
            $db.version -ne 1 -or $db.sessions -isnot [array] -or
            ($null -ne $db.server -and !(Test-SwSessionOwner -Owner $db.server -Server))) { throw 'schema' }
        $seen = @{}
        $terminals = @{}
        foreach ($item in $db.sessions) {
            foreach ($key in 'id','agent','cwd','backend','server','terminal','conversation','requested') {
                if ($item.$key -isnot [string]) { throw 'field type' }
            }
            if ($item.id -cnotmatch '^[0-9a-f]{12}\z' -or $seen[$item.id] -or
                $item.agent -cnotin 'claude','codex','grok','opencode','hermes','goose' -or
                $item.backend -cnotin 'foreground','herdr' -or $item.cwd -notmatch '^[A-Za-z]:\\[^\x00-\x1f]*\z' -or
                ($item.requested -and $item.requested -cnotmatch '^[a-zA-Z0-9][a-zA-Z0-9_-]{0,127}\z') -or
                ($item.conversation -and $item.conversation -cnotmatch '^[a-zA-Z0-9][a-zA-Z0-9_-]{0,127}\z')) { throw 'record' }
            if ($item.backend -eq 'herdr') {
                if (!$db.server -or $item.server -cnotmatch '^sw-[a-f0-9]{16}\z' -or
                    $item.terminal -cnotmatch '^term_[a-zA-Z0-9_-]{1,128}\z' -or $null -ne $item.owner) { throw 'terminal' }
                $terminals.Add("$($item.server)/$($item.terminal)",$true)
            } elseif ($null -ne $item.owner -and !(Test-SwSessionOwner -Owner $item.owner)) { throw 'owner' }
            # Optional labels. Older versions ignore them and write them back unchanged.
            foreach ($pair in @('name',60),@('note',500)) {
                $label = $item.($pair[0])
                if ($null -ne $label -and ($label -isnot [string] -or $label.Length -gt $pair[1] -or $label -match '\p{Cc}')) { throw 'label' }
            }
            $seen[$item.id] = $true
        }
        return $db
    } catch { throw '3: Cannot read the local session registry. Check sessions.json.' }
}

function Write-SwRegistryFile {
    param([string]$Path,$Database)
    $tmp = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        $text = ConvertTo-Json -InputObject $Database -Compress -Depth 6
        if ([Text.Encoding]::UTF8.GetByteCount($text) -gt 4MB) { throw '3: Session registry full. Forget stopped sessions.' }
        [IO.File]::WriteAllText($tmp,$text)
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($tmp,$Path,[NullString]::Value) }
        else { [IO.File]::Move($tmp,$Path) }
    } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
}

function Get-SwSessionSnapshot {
    param($Database)
    $snapshot = @{live=$false; panes=@{}; unknown=$false}
    if ($Database.server) {
        try {
            if (Test-SwHerdrServer $Database.server) {
                $snapshot.live = $true
                $reply = Invoke-SwHerdr $Database.server @('pane','list')
                if ($reply.type -ne 'pane_list' -or $reply.panes -isnot [array]) { throw 'unavailable' }
                $locations = @{}
                foreach ($pane in $reply.panes) {
                    if ($pane.terminal_id -isnot [string] -or $pane.terminal_id -cnotmatch '^term_[a-zA-Z0-9_-]{1,128}\z' -or
                        $pane.pane_id -isnot [string] -or $pane.pane_id -cnotmatch '^w[0-9]+:p[0-9]+\z' -or
                        $pane.tab_id -isnot [string] -or $pane.tab_id -cnotmatch '^w[0-9]+:t[0-9]+\z' -or
                        $snapshot.panes.ContainsKey($pane.terminal_id)) { throw 'ambiguous' }
                    $locations.Add($pane.pane_id,$true)
                    $snapshot.panes[$pane.terminal_id] = $pane
                }
            }
        } catch { $snapshot.unknown = $true }
    }
    return $snapshot
}

function Get-SwSessionRow {
    param($Record,$Database,$Snapshot)
    $state = 'stopped'
    $activity = 'unknown'
    if ($Record.backend -eq 'foreground') {
        if ($Record.owner -and (Test-SwHerdrServer $Record.owner)) { $state = 'live' }
    } elseif ($Record.terminal -and $Record.server -eq $Database.server.name) {
        if ($Snapshot.unknown) { $state = 'unknown' }
        elseif ($Snapshot.live -and $Snapshot.panes.ContainsKey($Record.terminal)) {
            $pane = $Snapshot.panes[$Record.terminal]
            $state = 'live'
            if ($pane.agent_status -cin 'idle','working','blocked','done') { $activity = $pane.agent_status }
            $ref = $pane.agent_session
            if ($ref.kind -is [string] -and $ref.kind -ceq 'id' -and $ref.agent -is [string] -and
                $ref.agent -ceq $Record.agent -and $ref.value -is [string] -and
                $ref.value -cmatch '^[a-zA-Z0-9][a-zA-Z0-9_-]{0,127}\z' -and !$Record.conversation) {
                $Record.conversation = $ref.value
            }
        }
    }
    [pscustomobject]@{
        id=$Record.id; agent=$Record.agent; cwd=$Record.cwd; backend=$Record.backend
        state=$state; activity=$activity; canResume=[bool]$Record.conversation
        name=[string]$Record.name; note=[string]$Record.note
    }
}

function Get-SwSessionDirectory {
    param([string]$Directory,[string]$Base)
    if (!$Base) { $Base = (Get-Location).ProviderPath }
    if (!$Directory) { $Directory = $Base }
    if (![IO.Path]::IsPathRooted($Directory)) { $Directory = [IO.Path]::Combine($Base,$Directory) }
    if ($Directory -notmatch '^[a-z]:[\\/]' -or ![IO.Directory]::Exists($Directory)) {
        throw '2: Select an existing local project directory with --cwd.'
    }
    $full = [IO.Path]::GetFullPath($Directory)
    if ($full.Length -gt 3) { $full = $full.TrimEnd('\') }
    return $full
}

function Assert-SwSessionLaunch {
    param([string]$Agent,[string]$Path,[string]$Backend,[string]$Herdr,[bool]$Interactive)
    Assert-SwAgentPolicy $Agent session
    if (!$Path) { throw "3: $Agent is not installed. Run shellwave setup $Agent." }
    if ($Backend -eq 'herdr' -and !$Herdr) { throw '3: Install Herdr or select --backend foreground.' }
    if ($Backend -eq 'foreground' -and !$Interactive) { throw '2: Foreground launch requires an interactive console without --json or --quiet.' }
    if ($Backend -ne 'herdr') { return }
    # Never silently switch an explicitly configured account or profile
    # to the persistent server's default one.
    $overrides = @{
        codex=@('CODEX_HOME','OPENAI_API_KEY','CODEX_API_KEY')
        claude=@('CLAUDE_CONFIG_DIR','ANTHROPIC_API_KEY','ANTHROPIC_AUTH_TOKEN','CLAUDE_CODE_OAUTH_TOKEN')
        opencode=@('OPENCODE_CONFIG','OPENCODE_CONFIG_DIR','OPENCODE_AUTH_CONTENT','OPENCODE_API_KEY')
        grok=@('GROK_HOME','XAI_API_KEY','GROK_API_KEY')
        hermes=@('HERMES_HOME','HERMES_PROFILE')
        goose=@('GOOSE_PROVIDER','GOOSE_MODEL','GOOSE_PATH_ROOT')
    }
    foreach ($key in $overrides[$agent]) {
        if ([Environment]::GetEnvironmentVariable($key)) {
            throw "3: $key selects a shell-specific profile or credential. Use --backend foreground."
        }
    }
}

function Invoke-SwSession {
    param([hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    if ($Context.Operands[0] -in 'rename','note','find','read','send','wait') { return Invoke-SwSessionTool -Context $Context }
    $options = $Context.Options
    $action = $Context.Operands[0]
    $target = $Context.Operands[1]
    if ($action -notin 'start','list','attach','stop','resume','forget' -or
        ($action -eq 'list' -and $Context.Operands.Count -ne 1) -or
        ($action -ne 'list' -and $Context.Operands.Count -ne 2) -or
        ($action -eq 'start' -and $target -cnotin 'claude','codex','grok','opencode','hermes','goose') -or
        ($action -notin 'list','start' -and $target -cnotmatch '^[0-9a-f]{12}\z')) {
        throw '2: Invalid session request.'
    }
    if ($action -in 'stop','forget' -and !$options.WhatIf -and ($options.Yes -isnot [bool] -or !$options.Yes)) {
        throw '2: This action requires --yes.'
    }
    $root = Join-Path $env:LOCALAPPDATA 'ShellWave\cli'
    $registry = Join-Path $root 'sessions.json'
    $preview = $options.WhatIf
    $interactive = $Context.Capabilities.interactive -and !$Context.Capabilities.isRedirected -and
        !$Context.Capabilities.isRemoting -and !$options.Json -and !$options.Quiet -and !(Test-SwAgentErrorRedirected)
    $backend = $options.Backend
    $herdr = Resolve-SwAgent -Agent herdr
    if (!$backend -or $backend -eq 'auto') {
        $backend = if ($herdr) { 'herdr' } else { 'foreground' }
    }
    if ($backend -notin 'herdr','foreground') { throw '2: Unknown session backend.' }
    $tree = $null
    if ($action -eq 'start' -and $options.Worktree) {
        # Check out before taking the lock, so a large project does not block other sessions.
        $tree = Resolve-SwSessionWorktree -Context $Context -Registry $registry
        if (!$tree.exists -and !$preview) {
            Assert-SwSessionLaunch -Agent $target -Path (Resolve-SwAgent -Agent $target) -Backend $backend -Herdr $herdr -Interactive $interactive
            $tree.note = New-SwWorktree -Context $Context -Plan $tree
        }
    }
    $lock = $null
    $handoff = $null
    try {
        if (!$preview) {
            $null = [IO.Directory]::CreateDirectory($root)
            $lock = Enter-SwSessionLock $registry
        }
        $db = Read-SwRegistryFile $registry
        $snapshot = Get-SwSessionSnapshot $db
        $changed = $false
        $rows = @(foreach ($item in $db.sessions) {
            $prior = $item.conversation
            Get-SwSessionRow -Record $item -Database $db -Snapshot $snapshot
            if ($prior -ne $item.conversation) { $changed = $true }
        })
        if ($changed -and !$preview) { Write-SwRegistryFile $registry $db }
        if ($action -eq 'list') {
            return New-SwResult session 0 "$($rows.Count) local session(s)." @{sessions=$rows}
        }
        if ($action -eq 'start') {
            $agent = $target
            $cwd = if ($tree) { $tree.path } else { Get-SwSessionDirectory $options.Cwd $Context.StartDirectory }
            $id = Get-SwSessionId $options.RequestId
            $existing = $db.sessions | Where-Object id -eq $id
            if ($existing) {
                if (!$options.RequestId -or $existing.agent -ne $agent -or $existing.cwd -ne $cwd -or
                    $existing.backend -ne $backend -or $existing.requested -cne [string]$options.Conversation) {
                    throw '2: Request ID already used with different launch settings.'
                }
                return New-SwResult session 0 "Existing session $id." @{id=$id;session=($rows | Where-Object id -eq $id)}
            }
            $record = [pscustomobject]@{
                id=$id; agent=$agent; cwd=$cwd; backend=$backend; server=''; terminal=''
                conversation=[string]$options.Conversation; requested=[string]$options.Conversation; owner=$null
            }
        } else {
            $record = $db.sessions | Where-Object id -eq $target
            if (!$record) { throw '2: Unknown session. Run shellwave session list.' }
            $row = $rows | Where-Object id -eq $target
            $id = $record.id
            $agent = $record.agent
            if ($row.state -eq 'unknown') { throw '3: Session host unavailable. Check Herdr before retrying.' }
            if ($action -eq 'forget') {
                if ($row.state -ne 'stopped') { throw '2: Close the session before forgetting it.' }
                if ($preview) { return New-SwResult session 0 "Would forget $id." }
                $db.sessions = @($db.sessions | Where-Object id -ne $id)
                Write-SwRegistryFile $registry $db
                return New-SwResult session 0 "Forgot $id. Agent history unchanged." @{} $true
            }
            if ($action -eq 'attach') { Assert-SwAgentPolicy $record.agent session }
            if ($action -in 'attach','stop') {
                if ($action -eq 'stop' -and $row.state -eq 'stopped') { return New-SwResult session 0 "Session $id already stopped." }
                if ($row.state -ne 'live' -or $record.backend -ne 'herdr') { throw '2: Select a live managed session.' }
                $pane = $snapshot.panes[$record.terminal]
                if ($pane.pane_id -cnotmatch '^w\d+:p\d+\z' -or $pane.tab_id -cnotmatch '^w\d+:t\d+\z') { throw '3: Cannot identify terminal.' }
                if ($preview) { return New-SwResult session 0 "Would $action $id." }
                if ($action -eq 'stop') {
                    Assert-SwHerdrPane -Server $db.server -Pane $pane
                    $closed = Invoke-SwHerdr $db.server @('pane','close',$pane.pane_id)
                    if ($closed.type -cne 'ok') { throw '3: Herdr did not confirm closure. Refresh the session list.' }
                    return New-SwResult session 0 "Closed terminal $id." @{} $true
                }
                if (!$interactive) {
                    return New-SwResult session 0 "Run shellwave session attach $id in an interactive console." @{session=$row;attach="shellwave session attach $id"}
                }
                if (@($snapshot.panes.Values | Where-Object tab_id -eq $pane.tab_id).Count -ne 1) {
                    throw '3: This Herdr tab now has multiple panes. Select the terminal directly in Herdr.'
                }
                Assert-SwHerdrPane -Server $db.server -Pane $pane
                $focused = (Invoke-SwHerdr $db.server @('tab','focus',$pane.tab_id)).tab
                if ($focused.tab_id -cne $pane.tab_id -or !$focused.focused -or $focused.pane_count -ne 1) {
                    throw '3: Could not focus the selected terminal. Refresh the session list.'
                }
                $handoff = @{Path=$herdr;Arguments=@('session','attach',$db.server.name);Directory=$env:USERPROFILE;HerdrConfig=(Get-SwHerdrConfig)}
            } elseif ($action -eq 'resume') {
                if ($row.state -ne 'stopped') { throw '2: Session is live. Attach instead.' }
                if ($options.Conversation) { $record.conversation = $options.Conversation }
                if (!$record.conversation) { throw '2: Specify --conversation with the exact provider ID.' }
                $cwd = Get-SwSessionDirectory $record.cwd
            } else { throw '2: Invalid session action.' }
        }
        if (!$handoff) {
            $path = Resolve-SwAgent -Agent $agent
            $argv = @(Get-SwAgentArgument -Agent $agent -Conversation $record.conversation)
            $plan = @{agent=$agent;cwd=$cwd;backend=$backend;installed=[bool]$path;herdr=[bool]$herdr}
            $created = ''
            if ($tree) {
                $plan.worktree = @{name=$tree.name;path=$tree.path;branch=$tree.branch;created=!$tree.exists}
                if (!$tree.exists) { $created = "Created worktree $($tree.name) on branch $($tree.branch).$($tree.note) " }
            }
            if ($preview) {
                if ($created) { $created = "Would create worktree $($tree.name) on branch $($tree.branch). " }
                return New-SwResult session 0 "${created}Would $action $agent in $cwd via $backend." $plan
            }
            Assert-SwSessionLaunch -Agent $agent -Path $path -Backend $backend -Herdr $herdr -Interactive $interactive
            if ($action -eq 'start' -and !$record.conversation -and $agent -in 'claude','grok') {
                $record.conversation = [guid]::NewGuid().ToString()
                $argv = @('--session-id',$record.conversation)
            }
            $record.backend = $backend
            $record.owner = $null
            if ($action -eq 'start') { $db.sessions += $record }
            if ($backend -eq 'herdr') {
                if ($snapshot.unknown) { throw '3: Cannot verify the existing Herdr server.' }
                if (!$snapshot.live) {
                    $db.server = Start-SwHerdrServer $herdr
                    $existingDb = Read-SwRegistryFile $registry
                    $existingDb.server = $db.server
                    Write-SwRegistryFile $registry $existingDb
                }
                $record.server = $db.server.name
                $pane = Open-SwHerdrPane -Server $db.server -Record $record -Path $path
                $record.terminal = $pane.terminal_id
                # Persist ownership before dispatch. A retry after an interrupted
                # response must find this terminal rather than launch a second one.
                try { Write-SwRegistryFile $registry $db }
                catch {
                    try {
                        Assert-SwHerdrPane -Server $db.server -Pane $pane
                        $null = Invoke-SwHerdr $db.server @('pane','close',$pane.pane_id)
                    } catch { Write-Verbose 'Unable to verify the unused terminal for cleanup.' }
                    throw '3: Could not save the session. The agent was not started.'
                }
                $plan.id = $id
                $plan.attach = "shellwave session attach $id"
                try { Invoke-SwHerdrLaunch -Server $db.server -Pane $pane -Path $path -Arguments $argv }
                catch {
                    return New-SwResult session 1 "${created}Could not confirm agent launch in $id. Check shellwave session list before retrying." $plan $true
                }
                return New-SwResult session 0 "${created}Started $agent in $id. Run $($plan.attach)." $plan $true
            }
            $owner = [Diagnostics.Process]::GetCurrentProcess()
            try { $record.owner = @{processId=$PID;started=$owner.StartTime.ToUniversalTime().Ticks.ToString()} }
            finally { $owner.Dispose() }
            Write-SwRegistryFile $registry $db
            $handoff = @{Path=$path;Arguments=$argv;Directory=$cwd}
        }
    } finally { if ($lock) { $lock.Dispose() } }

    try { $code = Invoke-SwConsoleChild @handoff }
    finally {
        if ($action -ne 'attach') {
            $lock = $null
            try {
                $lock = Enter-SwSessionLock $registry
                $db = Read-SwRegistryFile $registry
                $closed = $db.sessions | Where-Object id -eq $id
                if ($closed.owner.processId -eq $PID) {
                    $closed.owner = $null
                    Write-SwRegistryFile $registry $db
                }
            } finally { if ($lock) { $lock.Dispose() } }
        }
    }
    if ($code -ne 0) { return New-SwResult session 1 "Console exited with code $code. Check shellwave auth list." @{id=$id} }
    New-SwResult session 0 "Returned from $id." @{id=$id} ($action -ne 'attach')
}
