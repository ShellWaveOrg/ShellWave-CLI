function New-SwTuiState {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='UI state only. Package commands handle WhatIf through context options.')]
    param($Context)
    @{
        Tabs = @('Dashboard','Install','Update','Doctor','Config','Logs','Sessions','Ask')
        Version = [string]$ExecutionContext.SessionState.Module.Version
        Capabilities = $Context.Capabilities
        Agents = @()
        AgentIndex = 0
        AgentName = ''
        SessionId = ''
        SessionAgent = ''
        ConfirmAgent = ''
        Sessions = @()
        SessionsReady = $false
        SessionError = ''
        Components = @()
        Reports = 0
        Accounts = @{}
        Backend = ''
        Herdr = $false
        Action = 'list'
        Target = ''
        Confirm = ''
        PendingSessionKey = $null
        NextKey = $null
        Notice = ''
        Project = $PWD.Path
        Swim = -1
        Tab = 0
        NextTab = $null
        Index = 0
        Selected = @($false,$false)
        Manifest = [string]$Context.Options.Manifest
        Yes = [bool]$Context.Options.Yes
        Edit = ''
        Setting = ''
        Settings = $Context.Config.Clone()
        Buffer = ''
        Filter = ''
        Help = $false
        Lines = @()
        Request = 'auth'
        Busy = $false
        Message = ''
        Tone = 'dim'
        Percent = 0
        Tick = 0
        Quit = $false
        CloseAfterWork = $false
        # An open palette is a hashtable with Items, Filter, Index and Detail.
        Palette = $null
        Setup = $null
        TeamView = $null
        # Passed to one session start, so an answer can continue there.
        Conversation = ''
        # Questions and answers stay here and are never written anywhere.
        Ask = @{
            Text = ''; Cursor = 0; Typing = $true; Agent = ''; Problem = ''; Notice = ''
            Running = $false; Stop = $false; Seconds = 0
            Question = ''; Answer = ''; Note = ''; Offset = 0
            AnswerAgent = ''; Conversation = ''; Folder = ''; Run = $null
        }
    }
}

function Show-SwTuiMessage {
    param($State,[string]$Text,[string]$Tone='warn')
    $State.Message = $Text
    $State.Tone = $Tone
}

function Get-SwTuiActivity {
    param($State)
    # Plain words for the work in progress. Commands may report finer steps.
    if ($State.Request -eq 'session' -and $State.Action -ne 'list') {
        return @{ start='Starting the agent'; resume='Resuming the session'; stop='Stopping the session' }[$State.Action]
    }
    if ($State.Request -eq 'auth' -and $State.Action -eq 'status') { return "Checking the $(Get-SwAgentLabel $State.Target) account" }
    return @{
        auth='Finding coding agents'; session='Reading sessions'; status='Checking this PC'; stats='Checking this PC'
        ask='Asking the agent'; doctor='Running system checks'; config='Reading settings'; install='Installing'; update='Updating'
    }[$State.Request]
}

function Find-SwTuiSession {
    param($State)
    # Without a remembered session, the first row is the default.
    for ($i = 0; $i -lt $State.Sessions.Count; $i++) {
        $item = $State.Sessions[$i]
        if (!$State.SessionId -or ($item.id -ceq $State.SessionId -and $item.agent -eq $State.SessionAgent)) { return $i }
    }
    return -1
}

function Clear-SwTuiInventory {
    param($State,[string]$Command,[string]$Reason)
    # Never offer actions against an inventory that could not be verified.
    if ($Command -eq 'auth') { $State.Agents = @(); $State.AgentIndex = 0; $State.Setup = $null }
    $State.Sessions = @()
    $State.SessionsReady = $false
    $State.SessionError = $Reason
    $State.PendingSessionKey = $null
}

function Copy-SwTuiContext {
    param($Context,$State)
    $copy = $Context.Clone()
    $copy.Options = $Context.Options.Clone()
    $copy.Config = $Context.Config.Clone()
    $copy.Capabilities = $Context.Capabilities.PSObject.Copy()
    $copy.Command = $State.Request
    $copy.Operands = [string[]]@()
    if ($copy.Command -in 'auth','session') {
        $copy.Operands = [string[]]@($State.Action)
        if ($State.Action -ne 'list') { $copy.Operands += $State.Target }
        $copy.Options.Yes = $State.Action -eq 'stop'
        $copy.Options.Cwd = $State.Project
        $copy.Options.Backend = $State.Backend
        if (!$copy.Options.Backend) { $copy.Options.Backend = 'auto' }
        $copy.Options.Conversation = if ($State.Action -eq 'start') { $State.Conversation } else { '' }
        $copy.Options.DeviceAuth = $false
    }
    if ($copy.Command -eq 'ask') {
        # The dashboard only ever asks with read-only access.
        $copy.Operands = [string[]]@($State.Ask.Text)
        $copy.Input = ''
        $copy.StartDirectory = $State.Project
        $copy.Options.Cwd = $State.Project
        $copy.Options.Agent = $State.Ask.Agent
        $copy.Options.Edit = $false
        $copy.Options.File = $copy.Options.Prompt = ''
        $copy.Options.Timeout = 0
    }
    if ($copy.Command -in 'install','update') {
        $names = @('desktop','connect')
        $copy.Operands = [string[]]@(foreach ($i in 0,1) {
            if ($State.Selected[$i]) { $names[$i] }
        })
        if (!$copy.Operands.Count) { throw 'Select a component first.' }
        $copy.Options.Manifest = $State.Manifest
        $copy.Options.Yes = $State.Yes
    }
    if ($copy.Command -eq 'config') {
        $copy.Config = $State.Settings.Clone()
        $copy.Operands = [string[]]@('list')
        if ($State.Setting) {
            $copy.Operands = [string[]]@('set',$State.Setting,$State.Buffer.Trim())
            $State.Setting = ''
        }
    }
    return $copy
}

function Start-SwTuiWork {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Starts an internal worker. Commands handle WhatIf.')]
    param($Context,$State)
    $queue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'
    $copy = Copy-SwTuiContext -Context $Context -State $State
    $worker = [powershell]::Create()
    try {
        $null = $worker.AddScript({
            param($ctx,$progressQueue,$location)
            $queue = $progressQueue
            $ErrorActionPreference = 'Stop'
            Set-Location -LiteralPath $location
            Import-Module -Name (Join-Path $ctx.Root 'ShellWave.psd1') -Force
            $ctx.Progress = {
                param($message,$percent)
                $queue.Enqueue(@([string]$message,[int]$percent))
            }.GetNewClosure()
            Invoke-SwCommand -Context $ctx
        }).AddArgument($copy).AddArgument($queue).AddArgument($PWD.Path)
        $handle = $worker.BeginInvoke()
        @{ Worker = $worker; Handle = $handle; Queue = $queue; Command = $copy.Command; Stopping = $false; Clock = [Diagnostics.Stopwatch]::StartNew() }
    } catch {
        $worker.Dispose()
        throw
    }
}

function Set-SwTuiSessionResult {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Updates in-memory selection only.')]
    param($State,$Result)
    if ($State.Action -eq 'start') {
        $State.SessionId = [string]$Result.data.id
        $State.SessionAgent = $State.Target
        # A missing launch ID cannot safely select an unrelated existing row.
        if ($State.SessionId -cnotmatch '\A[0-9a-f]{12}\z') { $State.SessionId = 'missing' }
    }
    $State.Notice = $Result.message
    $State.Action = 'list'
    $State.Request = 'session'
}

function Set-SwTuiAnswer {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Updates in-memory text only.')]
    param($State,$Result)
    $ask = $State.Ask
    $State.Message = ''
    $data = $Result.data
    if ($Result.exitCode -or $data.status -ne 'answered') {
        # Keep the question, so the user can send it again. Name the keys of the
        # dashboard where the message names options and commands.
        $ask.Problem = $Result.message -replace 'Raise the limit with --timeout\.','Ask a shorter question, or use shellwave ask in a terminal.' `
            -replace '^Select an existing local project directory with --cwd\.$','This project folder cannot be used. Choose another on the Sessions page with d.' `
            -replace 'Run shellwave auth login \w+\.','On the Sessions page, choose it with a and sign in with l.'
        return
    }
    $ask.Question = $ask.Text
    $ask.Answer = [string]$data.text
    if ($ask.Answer.Length -gt 100000) {
        $ask.Answer = $ask.Answer.Substring(0,100000) + "`n`nThe rest is not shown here. Use shellwave ask in a terminal for long answers."
    }
    # The dashboard has its own key for this part of the message.
    $ask.Note = $Result.message -replace ' Continue with shellwave .*$',''
    # The time and tokens go on the edge below the answer.
    $ask.Run = $data
    $ask.AnswerAgent = [string]$data.agent
    $ask.Conversation = [string]$data.conversation
    $ask.Folder = [string]$data.directory
    $ask.Offset = 0
    $ask.Typing = $false
}

function Receive-SwTuiWork {
    param($Job,$State)
    $eventData = $null
    while ($Job.Queue.TryDequeue([ref]$eventData)) {
        $State.Message = $eventData[0]
        $State.Percent = [Math]::Max(0,$eventData[1])
    }
    if ($State.Ask.Running) {
        $State.Ask.Seconds = [int][Math]::Floor($Job.Clock.Elapsed.TotalSeconds)
        if (($State.Ask.Stop -or $State.CloseAfterWork) -and !$Job.Stopping) {
            # Stopping the worker runs its cleanup, which ends the agent and
            # everything the agent started.
            $Job.Stopping = $true
            $null = $Job.Worker.BeginStop($null,$null)
        }
    }
    if (!$Job.Handle.IsCompleted) { return }
    try {
        $result = $Job.Worker.EndInvoke($Job.Handle)[0]
        if (!$result) { throw 'No result returned.' }
        Show-SwTuiMessage -State $State -Text $result.message -Tone dim
        if ($result.exitCode -ne 0) { Show-SwTuiMessage -State $State -Text "Exit $($result.exitCode) - $($result.message)" }
        $data = $result.data
        if ($Job.Command -eq 'ask') { Set-SwTuiAnswer -State $State -Result $result; return }
        if ($Job.Command -in 'auth','session' -and $State.Action -eq 'list') {
            # The dashboard keeps reading, so one failure never hides the rest.
            if ($State.Tab -eq 0) { $State.Request = @{ auth='session'; session='status' }[$Job.Command] }
            if ($result.exitCode -or $null -eq $data) {
                Clear-SwTuiInventory -State $State -Command $Job.Command -Reason $result.message
                return
            }
        }
        if ($null -eq $data) { return }
        switch ($Job.Command) {
            auth {
                if ($State.Action -eq 'status') {
                    if ($result.exitCode) { $State.Accounts.Remove($State.Target); return }
                    $State.Accounts[$State.Target] = switch ($data.status) {
                        signed-in { 'Signed in' }
                        signed-out { 'Signed out' }
                        default { 'Could not tell' }
                    }
                    if ($null -ne $data.savedConnections) { $State.Accounts[$State.Target] = "$($data.savedConnections) saved connections" }
                    if ($null -eq $data.savedConnections -and !$data.providerCheck) { $State.Message = '' }
                    return
                }
                if ($State.Setup) {
                    # Keep the chosen agent across refresh even if discovery reorders the rows.
                    $chosen = $State.Agents[$State.Setup.Index].agent
                    $index = [array]::IndexOf(@($data.agents | ForEach-Object agent),$chosen)
                    if ($index -lt 0) { $State.Setup = $null }
                    else { $State.Setup.Index = $index }
                }
                $first = !$State.Agents.Count
                $State.Agents = @($data.agents)
                $State.AgentIndex = 0
                for ($i = 0; $i -lt $State.Agents.Count; $i++) {
                    if ($State.Agents[$i].installed) { $State.AgentIndex = $i; break }
                }
                if ($State.AgentName) {
                    $State.AgentIndex = [array]::IndexOf(@($State.Agents | ForEach-Object { $_.agent }),$State.AgentName)
                    if ($State.AgentIndex -lt 0) {
                        $State.AgentIndex = 0
                        $State.PendingSessionKey = $null
                    }
                }
                if ($State.Agents.Count) { $State.AgentName = $State.Agents[$State.AgentIndex].agent }
                # Dashboard opens on an agent that can start, not on a missing one.
                if ($first -and !$State.Tab -and !$State.Filter) { $State.Index = $State.AgentIndex }
                $State.Herdr = [bool]$data.herdr
                if (!$State.Herdr) { $State.Backend = 'foreground' }
                elseif (!$State.Backend) { $State.Backend = 'herdr' }
                # The Ask page needs the agents only.
                if ($State.Tab -eq 7) { $State.Message = '' } else { $State.Request = 'session' }
            }
            session {
                if ($State.Action -ne 'list') {
                    if (!$result.exitCode) { Set-SwTuiSessionResult -State $State -Result $result }
                    return
                }
                $seen = @{}
                $rows = @(foreach ($entry in $data.sessions) {
                    if ($entry.id -cnotmatch '\A[0-9a-f]{12}\z') { continue }
                    if ($seen.ContainsKey($entry.id)) { throw 'Duplicate session ID.' }
                    $seen[$entry.id] = $true
                    $entry
                })
                # Running sessions first, then unverified ones. Each group
                # keeps the registry order.
                $State.Sessions = @(@($rows | Where-Object { $_.state -eq 'live' }) +
                    @($rows | Where-Object { $_.state -notin 'live','stopped' }) + @($rows | Where-Object { $_.state -eq 'stopped' }))
                $State.SessionsReady = $true
                $State.SessionError = ''
                Show-SwTuiMessage -State $State -Text $State.Notice -Tone dim
                if ($State.Tab -eq 0) {
                    $State.Index = [Math]::Max(0,[Math]::Min($State.Index,@(Get-SwTuiItem -State $State).Count - 1))
                    return
                }
                $State.Index = Find-SwTuiSession -State $State
                if ($State.Index -ge 0) {
                    $State.SessionId = $State.Sessions[$State.Index].id
                    $State.SessionAgent = $State.Sessions[$State.Index].agent
                } elseif ($State.Sessions.Count) {
                    Show-SwTuiMessage -State $State -Text 'Previous session unavailable. Select a session with j/k.'
                }
                $key = $State.PendingSessionKey
                if ($key -and ($State.Index -ge 0 -or $key.Key -ne 'Enter') -and !$State.CloseAfterWork -and !$State.Help) {
                    Invoke-SwTuiSessionKey -State $State -Key $key
                }
            }
            status {
                $State.Components = @($data.components)
                $State.Request = 'stats'
            }
            stats {
                $State.Reports = [int]$data.updateFailureReports
                if (!$result.exitCode) { $State.Message = '' }
            }
            doctor {
                # The page title already summarizes the results.
                $State.Lines = @(Get-SwCheckGroup -Checks @($data.checks))
                $source = if ($data.provider -eq 'winget') { 'come from WinGet' } else { 'are downloaded directly' }
                Show-SwTuiMessage -State $State -Text "Packages $source" -Tone dim
            }
            config {
                if ($result.exitCode) { return }
                $settings = $data.settings
                $State.Lines = @()
                if ($settings -is [System.Collections.IDictionary]) {
                    $State.Settings = $settings.Clone()
                } else {
                    $State.Settings = @{}
                    foreach ($prop in $settings.PSObject.Properties) { $State.Settings[$prop.Name] = $prop.Value }
                }
                foreach ($key in ($State.Settings.Keys | Sort-Object)) {
                    $State.Lines += '{0,-22}{1}' -f $key,$State.Settings[$key]
                }
            }
            default {
                foreach ($op in $data.operations) {
                    $State.Lines += "$($op.name)   $($op.action)   $($op.message)"
                }
            }
        }
    } catch {
        $reason = 'Command failed. See Logs or run the command directly.'
        if ($Job.Command -in 'auth','session' -and $State.Action -eq 'list') {
            Clear-SwTuiInventory -State $State -Command $Job.Command -Reason $reason
        }
        if ($Job.Stopping) { Show-SwTuiMessage -State $State -Text 'Stopped. The question is still here.' -Tone dim }
        else { Show-SwTuiMessage -State $State -Text $reason }
    } finally {
        $Job.Worker.Dispose()
        $State.Busy = $false
        $State.Ask.Running = $State.Ask.Stop = $false
        if ($null -ne $State.NextTab -and !$State.CloseAfterWork) {
            $key = $State.NextKey
            Open-SwTuiPage $State $State.NextTab
            $State.PendingSessionKey = $key
        }
        if (!$State.Request) {
            $State.PendingSessionKey = $null
            $State.Notice = ''
        }
    }
}

function Format-SwTuiLog {
    param([string]$Line)
    try {
        $record = ConvertFrom-Json -InputObject $Line -ErrorAction Stop
        $time = ([datetime]$record.time).ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ssZ')
        $parts = @($time)
        foreach ($field in 'level','event','command','provider','operation','name') {
            $value = $record.PSObject.Properties[$field]
            if ($value -and $value.Value -match '^[a-zA-Z-]{1,16}$') { $parts += $value.Value }
        }
        if ($record.PSObject.Properties['exitCode'] -and $record.exitCode -match '^[0-6]$') {
            $parts += "exit $($record.exitCode)"
        }
        if ($record.PSObject.Properties['changed'] -and $record.changed -eq $true) { $parts += 'changed' }
        $parts -join '  '
    } catch { 'Unreadable log entry' }
}

function Get-SwTuiRow {
    param($State)
    # Search the words on the screen, not only the raw line behind them.
    foreach ($line in $State.Lines) {
        $text = [string]$line
        if ($line -is [hashtable]) { $text = $line.text }
        elseif ($State.Tab -eq 5 -and $State.Filter) { $text += "  $((Get-SwLogView -Line $text).words)" }
        if ($text.IndexOf($State.Filter,[StringComparison]::OrdinalIgnoreCase) -ge 0) { $line }
    }
}

function Invoke-SwTuiSessionKey {
    param($State,$Key)
    $char = [string]$Key.KeyChar
    $State.Message = ''
    if ($char -eq 'f') {
        $State.Action = 'list'
        $State.Request = 'auth'
        return
    }
    if ($char -eq 'b' -and $State.Herdr) {
        $State.Backend = if ($State.Backend -eq 'herdr') { 'foreground' } else { 'herdr' }
    } elseif ($char -eq 'd') {
        $State.Edit = 'Project'
        $State.Buffer = $State.Project
    } elseif ($char -in 'a','l','s','n' -and $State.Agents.Count) {
        if ($char -eq 'a') {
            # Skip missing agents unless nothing is installed.
            $any = @($State.Agents | Where-Object { $_.installed }).Count
            do { $State.AgentIndex = ($State.AgentIndex + 1) % $State.Agents.Count }
            while ($any -and !$State.Agents[$State.AgentIndex].installed)
            $State.AgentName = $State.Agents[$State.AgentIndex].agent
            return
        }
        $agent = $State.Agents[$State.AgentIndex]
        if (!$agent.installed) { Show-SwTuiMessage -State $State -Text 'Choose an installed agent with a.'; return }
        $State.Target = $agent.agent
        if ($char -eq 's') { $State.Action = 'status'; $State.Request = 'auth' }
        elseif ($char -eq 'l') { $State.Confirm = 'login' }
        else {
            $State.Confirm = 'start'
            # Only the Ask page adds a conversation to this key.
            $State.Conversation = [string]$Key.Conversation
        }
    } elseif ($State.Index -ge 0 -and $State.Index -lt $State.Sessions.Count) {
        $item = $State.Sessions[$State.Index]
        $State.Target = $item.id
        $State.ConfirmAgent = $item.agent
        if ($Key.Key -eq 'Enter' -or $char -eq 'x') {
            if ($item.state -ne 'live' -or $item.backend -ne 'herdr') {
                Show-SwTuiMessage -State $State -Text 'Select a live Herdr session.'
            } elseif ($char -eq 'x') { $State.Confirm = 'stop' }
            else { $State.Confirm = 'attach' }
        } elseif ($char -eq 'r') {
            if ($item.state -eq 'stopped' -and $item.canResume) { $State.Confirm = 'resume' }
            else { Show-SwTuiMessage -State $State -Text 'Select a stopped session with a saved conversation.' }
        }
    }
}

function Invoke-SwTuiHomeEntry {
    param($State,$Key)
    # Open Sessions with the selected row. Starting or attaching still waits for
    # a fresh inventory and an explicit confirmation on that page.
    $items = @(Get-SwTuiItem -State $State)
    if ($State.Index -ge $items.Count) { return }
    $item = $items[$State.Index].value
    $next = $null
    if ($items[$State.Index].kind -eq 'agent') {
        if (!$item.installed) {
            # A filtered dashboard index may differ from the full agent list.
            $index = [array]::IndexOf(@($State.Agents | ForEach-Object agent),$item.agent)
            if ($index -ge 0) { $State.Setup = @{Step=2;Index=$index} }
            return
        }
        $State.AgentName = $item.agent
        $next = [pscustomobject]@{ Key='N'; KeyChar=[char]'n'; Modifiers=0 }
    } else {
        $State.SessionId = $item.id
        $State.SessionAgent = $item.agent
        if ($item.state -eq 'live' -and $item.backend -eq 'herdr') { $next = $Key }
    }
    if ($State.Busy) {
        $State.NextTab = 6
        $State.NextKey = $next
        return
    }
    Open-SwTuiPage -State $State -Tab 6
    $State.PendingSessionKey = $next
}

function Open-SwTuiPage {
    param($State,[int]$Tab)
    # Keep the last inventory on screen while a new one loads. Actions wait for
    # the fresh one, and a failed read clears it.
    if ($State.Tab -ne $Tab) {
        $State.Index = 0
        $State.Filter = ''
        $State.Lines = @()
    }
    $State.Tab = $Tab
    $State.NextTab = $null
    $State.NextKey = $null
    $State.PendingSessionKey = $null
    if ($Tab -eq 6) { $State.Index = Find-SwTuiSession -State $State }
    $State.Message = ''
    $State.Action = 'list'
    $State.Request = @('auth','','','doctor','config','logs','auth','')[$Tab]
    if ($Tab -eq 7) {
        # Finding agents only looks for their files. Nothing is started here.
        if (!$State.Agents.Count) { $State.Request = 'auth' }
        if (!$State.Ask.Answer) { $State.Ask.Typing = $true }
    }
}

function Test-SwTuiTyping {
    param($State)
    # Keys are text of the question on the Ask page, and as soon as the user
    # chose that page while a read still runs.
    return $State.Ask.Typing -and !$State.Ask.Running -and ($State.Tab -eq 7 -or ($State.Busy -and $State.NextTab -eq 7))
}

function Test-SwTuiReading {
    param($State)
    # Work that only reads this machine. The user may pick the next page meanwhile.
    return $State.Tab -in 0,3 -or ($State.Tab -in 6,7 -and $State.Action -eq 'list' -and !$State.Ask.Running)
}

function Move-SwTuiPage {
    param($State,[int]$Tab)
    if (!$State.Busy) { Open-SwTuiPage -State $State -Tab $Tab }
    elseif (Test-SwTuiReading -State $State) {
        # Retain only the destination while inspecting this machine.
        # Never buffer actions or carry a confirmation to another page.
        $State.NextTab = $Tab
        $State.NextKey = $null
        $State.PendingSessionKey = $null
        if ($Tab -eq 7 -and !$State.Ask.Answer) { $State.Ask.Typing = $true }
    }
}

function Open-SwTuiPalette {
    param($State)
    # Take the list once, so it never moves under the selection.
    if ($State.Ask.Running -or ($State.Busy -and !(Test-SwTuiReading -State $State))) { return }
    $State.PendingSessionKey = $null
    $State.Palette = @{ Items=@(Get-SwPaletteItem -State $State); Filter=''; Index=0; Detail=$null }
}

function Update-SwTuiPaletteKey {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='UI state only.')]
    param($State,$Key)
    $palette = $State.Palette
    $code = [string]$Key.Key
    if ($palette.Detail) {
        if ($code -in 'Escape','Enter','Backspace') { $palette.Detail = $null }
        return
    }
    if ($code -eq 'Escape' -or $Key.KeyChar -eq [char]16) { $State.Palette = $null; return }
    $found = @(Select-SwPaletteItem -Palette $palette)
    if ($code -eq 'UpArrow') { $palette.Index = [Math]::Max(0,$palette.Index - 1) }
    elseif ($code -eq 'DownArrow') { $palette.Index = [Math]::Max(0,[Math]::Min($found.Count - 1,$palette.Index + 1)) }
    elseif ($code -eq 'Backspace') {
        if ($palette.Filter) { $palette.Filter = $palette.Filter.Substring(0,$palette.Filter.Length - 1) }
        $palette.Index = 0
    } elseif ($code -eq 'Enter') {
        if (!$found.Count) { return }
        $item = $found[$palette.Index]
        if ($item.kind -eq 'command') { $palette.Detail = $item; return }
        $State.Palette = $null
        if ($item.kind -eq 'page') {
            if ($item.tab -ne $State.Tab -or $null -ne $State.NextTab) { Move-SwTuiPage -State $State -Tab $item.tab }
            if ($item.tab -eq 7) { $State.Ask.Typing = $true }
            return
        }
        # Replay the page's own shortcut, so its checks and questions still apply.
        $typing = $State.Ask.Typing
        $State.Ask.Typing = $false
        Update-SwTuiKey -State $State -Key ([pscustomobject]@{ Key=$item.key; KeyChar=$item.char; Modifiers=0 })
        # The user goes on with the same question afterwards.
        if ($typing) { $State.Ask.Typing = $true }
    } elseif (![char]::IsControl($Key.KeyChar) -and $palette.Filter.Length -lt 40) {
        $palette.Filter += [string]$Key.KeyChar
        $palette.Index = 0
    }
}

function Add-SwTuiAskText {
    param($State,[string]$Text)
    $ask = $State.Ask
    if ($ask.Text.Length + $Text.Length -gt 4000) {
        $ask.Notice = 'Cut off at 4,000 characters. Use shellwave ask --file.'
        return
    }
    $ask.Text = $ask.Text.Insert($ask.Cursor,$Text)
    $ask.Cursor += $Text.Length
}

function Send-SwTuiQuestion {
    param($State)
    # The only place in the dashboard that sends a question to an agent.
    if ($State.Busy) {
        if ($State.Ask.Text.Trim()) { $State.Ask.Notice = 'Not sent yet. ShellWave is still reading. Press Enter again in a moment.' }
        return
    }
    $agent = Get-SwAskAgent -State $State
    if (!$agent) {
        # The first read may have failed, or an agent may have been installed since.
        $State.Action = 'list'
        $State.Request = 'auth'
        return
    }
    if (!$State.Ask.Text.Trim()) { $State.Ask.Notice = 'Type a question first.'; return }
    $State.Ask.Agent = $agent
    $State.Ask.Problem = ''
    $State.Ask.Seconds = 0
    $State.Ask.Running = $true
    $State.Request = 'ask'
}

function Update-SwTuiAskKey {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='UI state only.')]
    param($State,$Key,[bool]$Pasted)
    # Returns true when the Ask page used the key.
    $ask = $State.Ask
    $char = [string]$Key.KeyChar
    $code = [string]$Key.Key
    if ($ask.Running) {
        if ($char -eq '?') { return $false }
        if ($code -eq 'Escape') { $ask.Stop = $true }
        elseif ($char -eq 'q') { $State.CloseAfterWork = $true }
        return $true
    }
    if ($ask.Typing) {
        # Escape first takes back a page chosen during a read.
        if ($code -eq 'Escape' -and $null -ne $State.NextTab) { return $false }
        $ask.Notice = ''
        # A pasted line break or tab is part of the text. It never sends or leaves.
        if ($Pasted -and $code -in 'Enter','Tab') {
            Add-SwTuiAskText -State $State -Text ' '
            if (!$ask.Notice) { $ask.Notice = 'Review the pasted text, then press Enter to send it.' }
            return $true
        }
        # Empty input leaves the arrows free to change page, as everywhere else.
        if ($code -eq 'Tab' -or (!$ask.Text -and $code -in 'LeftArrow','RightArrow')) { return $false }
        if (!$State.Busy) { $State.Message = '' }
        # Never stop between the two halves of one character.
        $before = $after = 0
        if ($ask.Cursor) {
            $before = 1
            if ($ask.Cursor -gt 1 -and [char]::IsLowSurrogate($ask.Text[$ask.Cursor - 1])) { $before = 2 }
        }
        if ($ask.Cursor -lt $ask.Text.Length) {
            $after = 1
            if ($ask.Cursor + 1 -lt $ask.Text.Length -and [char]::IsHighSurrogate($ask.Text[$ask.Cursor])) { $after = 2 }
        }
        switch ($code) {
            'Enter' { Send-SwTuiQuestion -State $State }
            'Escape' { $ask.Typing = $false }
            'LeftArrow' { $ask.Cursor -= $before }
            'RightArrow' { $ask.Cursor += $after }
            'Home' { $ask.Cursor = 0 }
            'End' { $ask.Cursor = $ask.Text.Length }
            'Backspace' { $ask.Cursor -= $before; $ask.Text = $ask.Text.Remove($ask.Cursor,$before) }
            'Delete' { $ask.Text = $ask.Text.Remove($ask.Cursor,$after) }
            { $_ -in 'UpArrow','DownArrow' } {
                $names = @(Get-SwAskChoice -State $State | Where-Object { $_.installed } | ForEach-Object { $_.agent })
                if ($names.Count) {
                    $step = if ($code -eq 'UpArrow') { -1 } else { 1 }
                    $next = [array]::IndexOf($names,(Get-SwAskAgent -State $State)) + $step
                    $ask.Agent = $names[[Math]::Max(0,[Math]::Min($names.Count - 1,$next))]
                }
            }
            default { if (![char]::IsControl($Key.KeyChar)) { Add-SwTuiAskText -State $State -Text $char } }
        }
        return $true
    }
    # Enter does nothing on an answer. A second Enter would send the same question again.
    if (($code -eq 'Enter' -and !$ask.Answer) -or $char -eq 'n' -or ($char -eq 'e' -and $ask.Answer)) {
        if ($char -eq 'n') { $ask.Text = ''; $ask.Cursor = 0; $ask.Problem = '' }
        elseif (!$ask.Text) { $ask.Text = $ask.Question; $ask.Cursor = $ask.Text.Length }
        $ask.Typing = $true
        $State.Message = ''
        return $true
    }
    if ($State.Busy) { return $false }
    if ($char -eq 'f') { $State.Action = 'list'; $State.Request = 'auth'; return $true }
    if ($ask.Answer) {
        if ($char -eq 'y') {
            try {
                Copy-SwAnswer -Text $ask.Answer
                Show-SwTuiMessage -State $State -Text 'Copied the answer.' -Tone ok
            } catch { Show-SwTuiMessage -State $State -Text 'The clipboard is not available. Try again.' }
            return $true
        }
        if ($char -eq 'c' -and $ask.Conversation) {
            # The session starts in the folder the answer is about, after the
            # usual fresh inventory and confirmation.
            $State.AgentName = $ask.AnswerAgent
            $State.Project = $ask.Folder
            Open-SwTuiPage -State $State -Tab 6
            $State.PendingSessionKey = [pscustomobject]@{ Key='N'; KeyChar=[char]'n'; Modifiers=0; Conversation=$ask.Conversation }
            return $true
        }
        $page = Get-SwAnswerRoom -Height $State.Capabilities.height
        $last = [Math]::Max(0,@(Get-SwAnswerLine -Text $ask.Answer -Width (Get-SwTuiWidth -Width $State.Capabilities.width)).Count - $page)
        $move = 0
        if ($code -eq 'UpArrow' -or $char -eq 'k') { $move = -1 }
        elseif ($code -eq 'DownArrow' -or $char -eq 'j') { $move = 1 }
        elseif ($code -eq 'PageUp') { $move = 1 - $page }
        elseif ($code -eq 'PageDown' -or $char -eq ' ') { $move = $page - 1 }
        elseif ($code -eq 'Home') { $move = -$last }
        elseif ($code -eq 'End') { $move = $last }
        $ask.Offset = [Math]::Max(0,[Math]::Min($last,[Math]::Min($last,$ask.Offset) + $move))
        if ($move) { return $true }
    }
    # Escape does nothing here. It may arrive just as an answer replaces the
    # running view, and closing the dashboard would lose that answer.
    return $char -notin '?','q' -and $char -notmatch '^[1-8]$' -and $code -notin 'Tab','LeftArrow','RightArrow'
}

function Move-SwTuiSelection {
    param($State,$Key)
    $char = [string]$Key.KeyChar
    if ($char -eq 'k' -or $Key.Key -eq 'UpArrow') { $State.Index = [Math]::Max(0,$State.Index - 1) }
    elseif ($char -eq 'j' -or $Key.Key -eq 'DownArrow') {
        $count = switch ($State.Tab) {
            0 { @(Get-SwTuiItem -State $State).Count }
            { $_ -in 1,2 } { 2 }
            6 { $State.Sessions.Count }
            default { @(Get-SwTuiRow -State $State).Count }
        }
        $State.Index = [Math]::Min([Math]::Max(0,$count - 1),$State.Index + 1)
    } else { return }
    if ($State.Tab -eq 0 -and !$State.Busy) { $State.Message = '' }
}

function Open-SwSetupWizard {
    param($State,[switch]$FirstRun)
    if (!$State.Agents.Count) { return }
    if ($FirstRun) {
        # Atomic, empty local marker. Two simultaneous launches must not both claim it.
        if ($env:LOCALAPPDATA -notmatch '^[a-z]:\\') { return }
        try {
            $directory = [IO.Path]::Combine($env:LOCALAPPDATA,'ShellWave\cli')
            $marker = [IO.Path]::Combine($directory,'welcome.seen')
            if ([IO.File]::Exists($marker)) { return }
            $null = [IO.Directory]::CreateDirectory($directory)
            [IO.File]::Open($marker,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None).Dispose()
        } catch { return } # Read-only profiles retain manual setup.
    }
    $plan = Get-SwSetupPlan -Agents $State.Agents
    $index = [array]::IndexOf(@($State.Agents | ForEach-Object agent),$plan.selected)
    $State.Setup = @{ Step=1; Index=[math]::Max(0,$index) }
}

function Update-SwSetupKey {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Navigation only. Never starts an agent.')]
    param($State,$Key)
    $wizard = $State.Setup
    $char = [string]$Key.KeyChar
    $code = [string]$Key.Key
    if ($code -eq 'Escape') { $State.Setup = $null; return }
    if ($char -eq 'q') {
        if ($State.Busy) { $State.CloseAfterWork = $true } else { $State.Quit = $true }
        return
    }
    if ($State.Busy -or $State.Request) { return }
    if ($code -eq 'Backspace') { $wizard.Step = 1; return }
    if ($wizard.Step -eq 1) {
        $count = $State.Agents.Count
        if ($char -eq 'j' -or $code -eq 'DownArrow') { $wizard.Index = ($wizard.Index + 1) % $count }
        elseif ($char -eq 'k' -or $code -eq 'UpArrow') { $wizard.Index = ($wizard.Index + $count - 1) % $count }
        elseif ($code -eq 'Enter') { $wizard.Step = 2 }
        return
    }
    $agent = $State.Agents[$wizard.Index]
    if ($char -eq 'f') {
        Open-SwTuiPage -State $State -Tab 0
    } elseif ($agent.installed -and ($code -eq 'Enter' -or $char -in 'l','s','d')) {
        $State.AgentName = $agent.agent
        $State.AgentIndex = $wizard.Index
        $State.Setup = $null
        Open-SwTuiPage -State $State -Tab 6
        # Like Enter on Dashboard, the key waits for a fresh inventory. Starting and signing in still ask first.
        if ($code -eq 'Enter') { $Key = [pscustomobject]@{ Key='N'; KeyChar=[char]'n'; Modifiers=0 } }
        $State.PendingSessionKey = $Key
    }
}

function Update-SwTuiKey {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='UI state only. Package commands handle WhatIf through context options.')]
    param($State,$Key,[bool]$Pasted)
    $char = [string]$Key.KeyChar
    $code = [string]$Key.Key
    if ($Key.KeyChar -eq [char]3) {
        if ($State.Busy) { $State.CloseAfterWork = $true } else { $State.Quit = $true }
        return
    }
    if ($State.TeamView) {
        $view = $State.TeamView
        if ($code -eq 'Escape' -or $char -in 'q','t') {
            if ($view.Worker) { $view.Worker.Dispose() }
            $State.TeamView = $null
        } elseif ($code -in 'RightArrow','PageDown') {
            $view.Page = [Math]::Min($view.Page+1,(Get-SwLastActivityPage $view.Activity $State.Capabilities.height))
        } elseif ($code -in 'LeftArrow','PageUp') { $view.Page = [Math]::Max(0,$view.Page-1) }
        return
    }
    if ($State.Setup) { Update-SwSetupKey -State $State -Key $Key; return }
    if ($State.Palette) { Update-SwTuiPaletteKey -State $State -Key $Key; return }
    if (!$State.Edit -and !$State.Confirm -and !$State.Help) {
        $typing = Test-SwTuiTyping -State $State
        if ($Key.KeyChar -eq [char]16 -or ($char -eq ':' -and !$typing)) { Open-SwTuiPalette -State $State; return }
        if (($typing -or $State.Tab -eq 7) -and (Update-SwTuiAskKey -State $State -Key $Key -Pasted $Pasted)) { return }
        if ($char -match '^[1-8]$') { Move-SwTuiPage -State $State -Tab ([int]$char - 1); return }
        if ($code -in 'Tab','RightArrow','LeftArrow') {
            $tab = $State.Tab
            if ($null -ne $State.NextTab) { $tab = $State.NextTab }
            $delta = 1
            if ($code -eq 'LeftArrow' -or ($code -eq 'Tab' -and ($Key.Modifiers -band [ConsoleModifiers]::Shift))) { $delta = -1 }
            Move-SwTuiPage -State $State -Tab (($tab + $delta + $State.Tabs.Count) % $State.Tabs.Count)
            return
        }
    }
    if ($State.Busy) {
        if ($char -eq '?') { $State.Help = !$State.Help; $State.PendingSessionKey = $null }
        elseif ($char -eq 'q') { $State.CloseAfterWork = $true }
        elseif ($code -eq 'Escape') { $State.Help = $false; $State.PendingSessionKey = $null; $State.NextTab = $null; $State.NextKey = $null }
        # Only defer a request to open a confirmation against the fresh inventory.
        # Never replay confirmation itself or a repeated mutation.
        elseif ($State.Tab -eq 6 -and $State.Action -eq 'list' -and !$State.Help -and $null -eq $State.NextTab -and
            !$State.PendingSessionKey -and (($code -eq 'Enter' -and $State.SessionId) -or $char -in 'l','n')) {
            $State.PendingSessionKey = $Key
        }
        # The dashboard fills in step by step. Its finished lists are usable.
        elseif ($State.Tab -eq 0 -and $State.SessionsReady -and !$State.Help -and $null -eq $State.NextTab) {
            if ($code -eq 'Enter') { Invoke-SwTuiHomeEntry -State $State -Key $Key }
            else { Move-SwTuiSelection -State $State -Key $Key }
        }
        return
    }
    if ($State.Edit) {
        if ($code -eq 'Enter') {
            if ($State.Edit -eq 'Config') {
                $State.Request = 'config'
                $State.Filter = ''
            } else { $State[$State.Edit] = $State.Buffer.Trim().Trim('"') }
            if ($State.Edit -ne 'Project') { $State.Index = 0 }
            $State.Edit = ''
        } elseif ($code -eq 'Escape') {
            $State.Setting = ''
            $State.Edit = ''
        } elseif ($code -eq 'Backspace' -and $State.Buffer.Length) {
            $State.Buffer = $State.Buffer.Substring(0,$State.Buffer.Length - 1)
        } elseif (![char]::IsControl($Key.KeyChar)) {
            $State.Buffer += $char
        }
        return
    }
    if ($State.Help) { $State.Help = $false; return }
    if ($State.Confirm) {
        if ($char -eq 'y') {
            $valid = if ($State.Confirm -in 'login','start') {
                $agent = $State.Agents[$State.AgentIndex]
                $agent.installed -and $agent.agent -eq $State.Target
            } else {
                $item = $State.Sessions[$State.Index]
                $eligible = if ($State.Confirm -eq 'resume') { $item.state -eq 'stopped' -and $item.canResume }
                    else { $item.state -eq 'live' -and $item.backend -eq 'herdr' }
                $State.Index -ge 0 -and $eligible -and $item.id -ceq $State.Target -and $item.agent -eq $State.ConfirmAgent
            }
            if (!$valid) {
                $State.Confirm = ''
                Show-SwTuiMessage -State $State -Text 'Selection changed. Select the target again.'
                return
            }
            $State.Action = $State.Confirm
            $State.Request = if ($State.Action -eq 'login') { 'auth' } else { 'session' }
        }
        $State.Confirm = ''
        return
    }
    if ($State.Tab -eq 0 -and $char -eq 't') {
        $State.TeamView = @{Page=0;Clock=[Diagnostics.Stopwatch]::new()}
        return
    }
    if ($State.Tab -eq 0 -and $char -eq 'w') {
        if (!$State.Agents.Count) { Open-SwTuiPage -State $State -Tab 0; return }
        Open-SwSetupWizard -State $State
        return
    }
    $packages = $State.Tab -in 1,2
    if ($char -eq '?') { $State.Help = $true }
    elseif ($char -eq 'q' -or $code -eq 'Escape') { $State.Quit = $true }
    elseif ($code -eq 'Enter' -and $State.Tab -eq 0) { Invoke-SwTuiHomeEntry -State $State -Key $Key }
    elseif (($code -eq 'Enter' -or $char -eq 'f') -and !$packages -and $State.Tab -ne 6) {
        Open-SwTuiPage $State $State.Tab
    } elseif ($char -in 'j','k' -or $code -in 'UpArrow','DownArrow') {
        Move-SwTuiSelection -State $State -Key $Key
    } elseif ($State.Tab -eq 6) {
        Invoke-SwTuiSessionKey -State $State -Key $Key
    } elseif ($packages) {
        if ($char -eq ' ') { $State.Selected[$State.Index] = !$State.Selected[$State.Index] }
        elseif ($char -eq 'm' -or $char -eq '/') { $State.Edit = 'Manifest'; $State.Buffer = $State.Manifest }
        elseif ($char -eq 'y') { $State.Yes = !$State.Yes }
        elseif ($code -eq 'Enter') {
            if ($State.Selected -contains $true) {
                $State.Request = $State.Tabs[$State.Tab].ToLowerInvariant()
                $State.Lines = @()
            } else { Show-SwTuiMessage -State $State -Text 'Select at least one component with Space.' }
        }
    } elseif ($State.Tab -eq 4 -and $char -eq 'e') {
        $rows = @(Get-SwTuiRow -State $State)
        if ($State.Index -lt $rows.Count) {
            $State.Setting = ($rows[$State.Index] -split '\s+')[0]
            $State.Edit = 'Config'
            $State.Buffer = ''
        }
    } elseif ($char -eq '/') { $State.Edit = 'Filter'; $State.Buffer = $State.Filter }
    if ($State.Tab -eq 6 -and $State.Index -ge 0 -and $State.Index -lt $State.Sessions.Count) {
        $State.SessionId = $State.Sessions[$State.Index].id
        $State.SessionAgent = $State.Sessions[$State.Index].agent
    }
}

function Test-SwTuiHandoff {
    param($State)
    return ($State.Request -in 'auth','session' -and (
        $State.Action -in 'attach','login' -or
        ($State.Action -in 'start','resume' -and $State.Backend -eq 'foreground')))
}

function Test-SwTuiConsole {
    param($Capabilities)
    return ($Capabilities.interactive -and $Capabilities.canReadKey -and
        !$Capabilities.isRedirected -and !$Capabilities.isRemoting)
}

function Write-SwTuiMode {
    param($Capabilities,[bool]$Active,[bool]$Previous)
    if ($Active) {
        [Console]::TreatControlCAsInput = $true
        [Console]::Out.Write((Get-SwControl -Name enter -Capabilities $Capabilities))
    } else {
        try { [Console]::Out.Write((Get-SwControl -Name leave -Capabilities $Capabilities)) }
        finally {
            try { [Console]::TreatControlCAsInput = $Previous }
            finally { Restore-SwTerminal -Capabilities $Capabilities }
        }
    }
}

function Invoke-SwTuiHandoff {
    param($Context,$State,[bool]$Previous)
    $copy = Copy-SwTuiContext -Context $Context -State $State
    $State.Request = ''
    try {
        Write-SwTuiMode -Capabilities $Context.Capabilities -Active $false -Previous $Previous
        try { $result = Invoke-SwCommand -Context $copy }
        catch {
            Show-SwTuiMessage -State $State -Text 'Console command failed. Refresh before retrying.'
            return
        }
        $tone = if ($result.exitCode) { 'warn' } else { 'dim' }
        Show-SwTuiMessage -State $State -Text $result.message -Tone $tone
        # An earlier account check is stale once the agent's own sign-in ran.
        if ($copy.Command -eq 'auth') { $State.Accounts.Remove($State.Target) }
        if (!$result.exitCode -and $copy.Command -eq 'session') {
            Set-SwTuiSessionResult -State $State -Result $result
        }
    } finally {
        $Context.Capabilities = Get-SwCapabilities -Options $Context.Options
        $State.Capabilities = $Context.Capabilities
        if (!(Test-SwTuiConsole -Capabilities $Context.Capabilities)) {
            throw '3: Console unavailable after handoff. Use shellwave session list.'
        }
        Write-SwTuiMode -Capabilities $Context.Capabilities -Active $true -Previous $Previous
    }
}

function Update-SwTeamView {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Read-only team observer.')]
    param($View,[string]$Root,[int]$Height)
    # Keep one private runspace while the view is open. Read only active
    # leases, without accumulating completed teams during long sessions.
    if (!$View.Worker) {
        $View.Worker = [powershell]::Create()
        $null = $View.Worker.AddScript({
            param($manifest)
            $ErrorActionPreference = 'Stop'
            if (!$observerModule) { $observerModule = Import-Module -Name $manifest -PassThru }
            & $observerModule { Get-SwTeamActivity }
        }).AddArgument((Join-Path $Root 'ShellWave.psd1'))
    }
    if ($View.Handle) {
        if (!$View.Handle.IsCompleted) { return $false }
        try {
            $result = $View.Worker.EndInvoke($View.Handle)
            $View.Activity = $result[0]
        } catch {
            $View.Activity = @{failed=$true;teams=@()}
            $View.Worker.Streams.Error.Clear()
        }
        $View.Handle = $null
        $View.Clock.Restart()
        $View.Page = [Math]::Min($View.Page,(Get-SwLastActivityPage $View.Activity $Height))
        return $true
    }
    if (!$View.Clock.IsRunning -or $View.Clock.ElapsedMilliseconds -ge 1000) {
        $View.Handle = $View.Worker.BeginInvoke()
    }
    return $false
}

function Start-SwTui {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='UI state only. Package commands handle WhatIf through context options.')]
    param($Context)
    $caps = $Context.Capabilities
    if (!(Test-SwTuiConsole -Capabilities $caps)) {
        throw '3: Interactive console required. Use shellwave status or shellwave help.'
    }
    $state = New-SwTuiState $Context
    $welcome = !$Context.Options.WhatIf
    $previous = [Console]::TreatControlCAsInput
    $job = $null
    $dirty = $true
    $previousRows = $null
    $animation = [Diagnostics.Stopwatch]::StartNew()
    $motion = !$Context.Options.Quiet -and (Test-SwMotion -Capabilities $caps)
    $swim = [Diagnostics.Stopwatch]::new()
    if ($motion) { $state.Swim = 0; $swim.Start() }
    try {
        Write-SwTuiMode -Capabilities $caps -Active $true -Previous $previous
        while (!$state.Quit) {
            if (Test-SwTuiHandoff -State $state) {
                try { Invoke-SwTuiHandoff -Context $Context -State $state -Previous $previous }
                finally { $caps = $Context.Capabilities }
                $previousRows = $null
                $dirty = $true
            }
            $width = [Console]::WindowWidth
            $height = [Console]::WindowHeight
            if ($width -ne $caps.width -or $height -ne $caps.height) {
                $state.Swim = -1
                if ($state.TeamView) { $state.TeamView.Page = 0 }
                $caps.width = $width
                $caps.height = $height
                $previousRows = $null
                $dirty = $true
            }
            if ($width -lt 80 -or $height -lt 24) {
                $state.Confirm = ''
                $state.PendingSessionKey = $null
            }
            if ($state.Request) {
                $dirty = $true
                if ($state.Request -eq 'logs') {
                    $state.Lines = @(foreach ($line in (Get-SwLogTail -Count 100)) {
                        Format-SwTuiLog -Line $line
                    })
                    [array]::Reverse($state.Lines)
                } else {
                    $job = Start-SwTuiWork $Context $state
                    $state.Busy = $true
                    Show-SwTuiMessage -State $state -Text (Get-SwTuiActivity -State $state) -Tone dim
                    $state.Percent = 0
                }
                $state.Request = ''
            }
            if ($state.Swim -ge 0 -and $swim.ElapsedMilliseconds -ge 35) {
                # The logo plays once, then the screen goes quiet again. A slow
                # frame pauses the swim instead of skipping part of it.
                $state.Swim += [int][Math]::Min(60,$swim.ElapsedMilliseconds)
                $swim.Restart()
                if ($state.Tab -or $state.Swim -ge $script:SwSwim.end) { $state.Swim = -1 }
                $dirty = $true
            }
            if ($state.Busy) {
                Receive-SwTuiWork $job $state
                if ($animation.ElapsedMilliseconds -ge 140) {
                    $state.Tick++
                    $animation.Restart()
                    $dirty = $true
                }
                if (!$state.Busy) {
                    $dirty = $true
                    $job = $null
                    if ($state.CloseAfterWork) { break }
                }
            }
            if ($state.TeamView -and (Update-SwTeamView -View $state.TeamView -Root $Context.Root -Height $height)) { $dirty = $true }
            # A chained query owns the next frame. The current result is not ready for input.
            if ($state.Request) { continue }
            if ($dirty) {
                if ($welcome -and !$state.Busy -and $width -ge 80 -and $height -ge 24) {
                    $welcome = $false
                    if (!$state.Tab -and $state.SessionsReady -and !$state.SessionError -and ![Console]::KeyAvailable) {
                        Open-SwSetupWizard -State $state -FirstRun
                    }
                }
                $frame = Format-SwTuiFrame -State $state -Context $Context -Width $width -Height $height
                # Input already waiting before the prompt was drawn cannot confirm it.
                if ($state.Confirm -and [Console]::KeyAvailable) {
                    $early = [Console]::ReadKey($true)
                    if ($early.KeyChar -eq [char]3) { break }
                    if ($early.KeyChar -ne 'y') { $state.Confirm = '' }
                    continue
                }
                $rows = $frame -split '\r?\n'
                Write-SwScreen -Rows $rows -Previous $previousRows -Capabilities $caps
                $previousRows = $rows
                $dirty = $false
            }
            if ([Console]::KeyAvailable) {
                $welcome = $false
                $key = [Console]::ReadKey($true)
                $state.Swim = -1
                if ([Console]::WindowWidth -lt 80 -or [Console]::WindowHeight -lt 24) {
                    if ($key.KeyChar -eq [char]3 -or $key.Key -in 'Escape','Q') {
                        if ($state.Busy) { $state.CloseAfterWork = $true } else { break }
                    }
                } else {
                    # Read a paste in one go, and tell its line breaks from a
                    # real Enter by the keys that arrive around it.
                    $waiting = [Console]::KeyAvailable
                    Update-SwTuiKey -State $state -Key $key -Pasted $waiting
                    while ($waiting -and (Test-SwTuiTyping -State $state) -and !$state.Request -and
                        !$state.Quit -and !$state.Palette) {
                        $key = [Console]::ReadKey($true)
                        Update-SwTuiKey -State $state -Key $key -Pasted $true
                        $waiting = [Console]::KeyAvailable
                    }
                    $dirty = $true
                }
            } else { Start-Sleep -Milliseconds 25 }
        }
        return 0
    } finally {
        try {
            if ($state.TeamView.Worker) { $state.TeamView.Worker.Dispose() }
            if ($job) { $job.Worker.Dispose() }
        } finally { Write-SwTuiMode -Capabilities $caps -Active $false -Previous $previous }
    }
}
