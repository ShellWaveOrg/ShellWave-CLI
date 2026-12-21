function New-SwTuiState {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='UI state only. Package commands handle WhatIf through context options.')]
    param($Context)
    @{
        Tabs = @('Dashboard','Install','Update','Doctor','Config','Logs','Sessions')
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
        doctor='Running system checks'; config='Reading settings'; install='Installing'; update='Updating'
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
    if ($Command -eq 'auth') { $State.Agents = @(); $State.AgentIndex = 0 }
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
        $copy.Options.Conversation = ''
        $copy.Options.DeviceAuth = $false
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
        @{ Worker = $worker; Handle = $handle; Queue = $queue; Command = $copy.Command }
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

function Receive-SwTuiWork {
    param($Job,$State)
    $eventData = $null
    while ($Job.Queue.TryDequeue([ref]$eventData)) {
        $State.Message = $eventData[0]
        $State.Percent = $eventData[1]
    }
    if (!$Job.Handle.IsCompleted) { return }
    try {
        $result = $Job.Worker.EndInvoke($Job.Handle)[0]
        if (!$result) { throw 'No result returned.' }
        Show-SwTuiMessage -State $State -Text $result.message -Tone dim
        if ($result.exitCode -ne 0) { Show-SwTuiMessage -State $State -Text "Exit $($result.exitCode) - $($result.message)" }
        $data = $result.data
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
                $State.Herdr = [bool]$data.herdr
                if (!$State.Herdr) { $State.Backend = 'foreground' }
                elseif (!$State.Backend) { $State.Backend = 'herdr' }
                $State.Request = 'session'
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
                $State.Lines = @()
                # The page title already summarizes the results.
                Show-SwTuiMessage -State $State -Text "Package provider: $($data.provider)" -Tone dim
                foreach ($check in $data.checks) {
                    $State.Lines += '{0,-9}{1,-18} {2}' -f "[$($check.state)]",$check.name,$check.detail
                    if ($check.state -ne 'ok' -and $check.fix) { $State.Lines += "  Fix    $($check.fix)" }
                }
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
        Show-SwTuiMessage -State $State -Text $reason
    } finally {
        $Job.Worker.Dispose()
        $State.Busy = $false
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
    foreach ($line in $State.Lines) {
        if (([string]$line).IndexOf($State.Filter,[StringComparison]::OrdinalIgnoreCase) -ge 0) { $line }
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
        else { $State.Confirm = 'start' }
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
            Show-SwTuiMessage -State $State -Text "$(Get-SwAgentLabel $item.agent) is not installed. Install its CLI, then press f."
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
    $State.Request = @('auth','','','doctor','config','logs','auth')[$Tab]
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

function Update-SwTuiKey {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='UI state only. Package commands handle WhatIf through context options.')]
    param($State,$Key)
    $char = [string]$Key.KeyChar
    $code = [string]$Key.Key
    if ($Key.KeyChar -eq [char]3) {
        if ($State.Busy) { $State.CloseAfterWork = $true } else { $State.Quit = $true }
        return
    }
    $navigate = $char -match '^[1-7]$' -or $code -in 'Tab','RightArrow','LeftArrow'
    if ($navigate -and !$State.Edit -and !$State.Confirm -and !$State.Help) {
        $tab = $State.Tab
        if ($null -ne $State.NextTab) { $tab = $State.NextTab }
        $delta = 1
        if ($code -eq 'LeftArrow' -or ($code -eq 'Tab' -and ($Key.Modifiers -band [ConsoleModifiers]::Shift))) { $delta = -1 }
        if ($char -match '^[1-7]$') { $tab = [int]$char - 1 }
        else { $tab = ($tab + $delta + $State.Tabs.Count) % $State.Tabs.Count }
        if (!$State.Busy) { Open-SwTuiPage $State $tab }
        elseif ($State.Tab -in 0,3 -or ($State.Tab -eq 6 -and $State.Action -eq 'list')) {
            # Retain only the destination while inspecting this machine.
            # Never buffer actions or carry a confirmation to another page.
            $State.NextTab = $tab
            $State.NextKey = $null
            $State.PendingSessionKey = $null
        }
        return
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

function Start-SwTui {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='UI state only. Package commands handle WhatIf through context options.')]
    param($Context)
    $caps = $Context.Capabilities
    if (!(Test-SwTuiConsole -Capabilities $caps)) {
        throw '3: Interactive console required. Use shellwave status or shellwave help.'
    }
    $state = New-SwTuiState $Context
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
            # A chained query owns the next frame. The current result is not ready for input.
            if ($state.Request) { continue }
            if ($dirty) {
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
                $key = [Console]::ReadKey($true)
                $state.Swim = -1
                if ([Console]::WindowWidth -lt 80 -or [Console]::WindowHeight -lt 24) {
                    if ($key.KeyChar -eq [char]3 -or $key.Key -in 'Escape','Q') {
                        if ($state.Busy) { $state.CloseAfterWork = $true } else { break }
                    }
                } else {
                    Update-SwTuiKey $state $key
                    $dirty = $true
                }
            } else { Start-Sleep -Milliseconds 25 }
        }
        return 0
    } finally {
        try {
            if ($job) { $job.Worker.Dispose() }
        } finally { Write-SwTuiMode -Capabilities $caps -Active $false -Previous $previous }
    }
}
