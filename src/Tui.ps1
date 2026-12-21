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
        Backend = ''
        Herdr = $false
        Action = 'list'
        Target = ''
        Confirm = ''
        PendingSessionKey = $null
        Notice = ''
        Project = $PWD.Path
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
        Request = 'status'
        Busy = $false
        Message = ''
        Percent = 0
        Tick = 0
        Quit = $false
        CloseAfterWork = $false
    }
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
        $State.Message = $result.message
        if ($result.exitCode -ne 0) {
            $State.Message = "Exit $($result.exitCode) - $($result.message)"
        }
        $data = $result.data
        if ($null -eq $data) { return }
        switch ($Job.Command) {
            auth {
                if ($result.exitCode) { return }
                if ($State.Action -eq 'status') {
                    if ($null -eq $data.savedConnections -and !$data.providerCheck) {
                        $State.Message = "$($State.Target)   $($data.status)"
                    }
                    return
                }
                $State.Agents = @($data.agents)
                $State.AgentIndex = 0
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
                if ($result.exitCode) { return }
                if ($State.Action -ne 'list') {
                    Set-SwTuiSessionResult -State $State -Result $result
                    return
                }
                $seen = @{}
                $State.Sessions = @(foreach ($entry in $data.sessions) {
                    if ($entry.id -cnotmatch '\A[0-9a-f]{12}\z') { continue }
                    if ($seen.ContainsKey($entry.id)) { throw 'Duplicate session ID.' }
                    $seen[$entry.id] = $true
                    $entry
                })
                $State.Index = -1
                $State.Message = $State.Notice
                for ($i = 0; $i -lt $State.Sessions.Count; $i++) {
                    $item = $State.Sessions[$i]
                    if (!$State.SessionId -or ($item.id -ceq $State.SessionId -and $item.agent -eq $State.SessionAgent)) {
                        $State.Index = $i
                        $State.SessionId = $item.id
                        $State.SessionAgent = $item.agent
                        break
                    }
                }
                if ($State.Index -lt 0 -and $State.Sessions.Count) {
                    $State.Message = 'Previous session unavailable. Select a session with j/k.'
                }
                if ($State.PendingSessionKey -and !$State.CloseAfterWork -and !$State.Help) {
                    Invoke-SwTuiSessionKey -State $State -Key $State.PendingSessionKey
                }
            }
            status {
                foreach ($item in $data.components) {
                    $name = if ($item.name -eq 'desktop') { 'Desktop' } else { 'Connect' }
                    $version = if ($item.installed) { $item.version } else { '-' }
                    $mark = if ($item.healthy) { 'ok' } elseif ($item.installed) { 'error' } else { 'info' }
                    $symbol = Get-SwGlyph $mark $State.Capabilities
                    $State.Lines += '{0,-14}{1,-16}{2} {3}' -f $name,$version,$symbol,$item.detail
                }
                $State.Request = 'stats'
            }
            stats {
                $reports = $data.updateFailureReports
                if ($null -eq $reports) { $reports = 'unavailable' }
                $State.Lines += @("Installed components          $($data.installedComponents)",
                    "Saved update failure reports  $reports","Usage                         Unavailable in the CLI")
                if (!$result.exitCode) { $State.Message = '' }
            }
            doctor {
                $State.Lines += "Provider   $($data.provider)"
                foreach ($check in $data.checks) {
                    $State.Lines += '{0,-9}{1,-18}{2}' -f "[$($check.state)]",$check.name,$check.detail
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
        $State.Message = 'Command failed. See Logs or run the command directly.'
    } finally {
        $Job.Worker.Dispose()
        $State.Busy = $false
        if ($null -ne $State.NextTab -and !$State.CloseAfterWork) {
            Open-SwTuiPage $State $State.NextTab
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
        $State.Sessions = @()
        $State.Agents = @()
        $State.Index = 0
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
            $State.AgentIndex = ($State.AgentIndex + 1) % $State.Agents.Count
            $State.AgentName = $State.Agents[$State.AgentIndex].agent
            return
        }
        $agent = $State.Agents[$State.AgentIndex]
        if (!$agent.installed) { $State.Message = 'Choose an installed agent with a.'; return }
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
                $State.Message = 'Select a live Herdr session.'
            } elseif ($char -eq 'x') { $State.Confirm = 'stop' }
            else { $State.Confirm = 'attach' }
        } elseif ($char -eq 'r') {
            if ($item.state -eq 'stopped' -and $item.canResume) { $State.Confirm = 'resume' }
            else { $State.Message = 'Select a stopped session with a saved conversation.' }
        }
    }
}

function Open-SwTuiPage {
    param($State,[int]$Tab)
    $State.Tab = $Tab
    $State.NextTab = $null
    $State.PendingSessionKey = $null
    if ($Tab -eq 6) {
        $State.Sessions = @()
        $State.Agents = @()
    }
    $State.Index = 0
    $State.Filter = ''
    $State.Lines = @()
    $State.Message = ''
    $State.Action = 'list'
    $State.Request = @('status','','','doctor','config','logs','auth')[$Tab]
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
            $State.PendingSessionKey = $null
        }
        return
    }
    if ($State.Busy) {
        if ($char -eq '?') { $State.Help = !$State.Help; $State.PendingSessionKey = $null }
        elseif ($char -eq 'q') { $State.CloseAfterWork = $true }
        elseif ($code -eq 'Escape') { $State.Help = $false; $State.PendingSessionKey = $null; $State.NextTab = $null }
        # Only defer a request to open a confirmation against the fresh inventory.
        # Never replay confirmation itself or a repeated mutation.
        elseif ($State.Tab -eq 6 -and $State.Action -eq 'list' -and !$State.Help -and $null -eq $State.NextTab -and
            !$State.PendingSessionKey -and (($code -eq 'Enter' -and $State.SessionId) -or $char -in 'l','n')) {
            $State.PendingSessionKey = $Key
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
                $State.Message = 'Selection changed. Select the target again.'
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
    elseif ($code -eq 'Enter' -and !$packages -and $State.Tab -ne 6) {
        Open-SwTuiPage $State $State.Tab
    } elseif ($char -eq 'k' -or $code -eq 'UpArrow') {
        $State.Index = [Math]::Max(0,$State.Index - 1)
    } elseif ($char -eq 'j' -or $code -eq 'DownArrow') {
        $max = if ($packages) { 1 } else { [Math]::Max(0,@(Get-SwTuiRow $State).Count - 1) }
        if ($State.Tab -eq 6) { $max = [Math]::Max(0,$State.Sessions.Count - 1) }
        $State.Index = [Math]::Min($max,$State.Index + 1)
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
            } else { $State.Message = 'Select at least one component with Space.' }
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

function Format-SwTuiHint {
    param([string]$Text,$Capabilities)
    # Each action is separated by two or more spaces. Keep the original
    # spacing when color is disabled so the shortcuts are still legible.
    $parts = foreach ($part in ($Text -split '(  +)')) {
        if ($part -match '^(\S+)(.*)$') {
            (Format-SwText $Matches[1] accent $Capabilities) + (Format-SwText $Matches[2] -Capabilities $Capabilities)
        } else { $part }
    }
    return $parts -join ''
}

function Format-SwTuiFrame {
    param($State,$Context,[int]$Width,[int]$Height)
    $caps = $Context.Capabilities
    $screen = [string[]]::new([Math]::Max(1,$Height))
    if ($Width -lt 80 -or $Height -lt 24) {
        $screen[0] = Format-SwText 'Resize to at least 80x24. Press q to quit.' warn $caps -Limit ([Math]::Max(0,$Width - 1))
        return $screen -join [Environment]::NewLine
    }
    # Leave a gutter on both sides, even at 80 columns. Avoid long lines
    # on ultrawide displays and leave the last cell free of line wraps.
    $limit = [Math]::Min(108,$Width - 4)
    $margin = ' ' * [Math]::Floor(($Width - $limit) / 2)
    $rule = $margin + (Format-SwText ((Get-SwGlyph line $caps) * $limit) dim $caps)
    $pointer = Get-SwGlyph pointer $caps
    if (!$Context.Options.Quiet) {
        $logo = (Get-SwBanner $caps) -split '\r?\n'
        $span = Get-SwLineWidth $logo[0]
        $indent = ' ' * [Math]::Floor(($Width - $span) / 2)
        for ($i = 0; $i -lt $logo.Count; $i++) { $screen[1 + $i] = $indent + $logo[$i] }
    }
    $tabs = for ($i = 0; $i -lt $State.Tabs.Count; $i++) {
        $label = "$($i + 1) $($State.Tabs[$i])"
        if ($State.Tab -eq $i) { Format-SwText "[$label]" heading $caps -Highlight }
        else { Format-SwText " $label " -Capabilities $caps }
    }
    $gap = if ($Width -ge 100) { '   ' } else { '' }
    $nav = $tabs -join $gap
    $screen[6] = (' ' * [Math]::Floor(($Width - (Get-SwLineWidth $nav)) / 2)) + $nav
    $screen[7] = $rule
    $screen[$Height - 3] = $rule

    $title = @('This PC','Install components','Update components','System checks','Settings','Recent activity','Agent sessions')[$State.Tab]
    $caption = 'ShellWave CLI'
    if ($State.Version) { $caption += "  v$($State.Version)" }
    $body = [Collections.Generic.List[string]]::new()
    $row = {
        param([string]$Text,[string]$Token)
        $params = @{ Text=$Text; Capabilities=$caps; Limit=$limit }
        if ($Token) { $params.Token = $Token }
        $body.Add($margin + (Format-SwText @params))
    }
    $capacity = $Height - 15
    $footer = 'Tab switch   j/k move   / filter   Enter refresh   ? help   q quit'
    if ($State.Help) {
        $title = 'Keyboard shortcuts'
        & $row '1-7    Open a page directly       Tab / Left / Right    Switch pages'
        & $row 'j/k    Move down or up            /    Filter rows, save blank to reset'
        & $row 'Space  Select a component         m    Edit the manifest path'
        & $row 'y      Accept WinGet agreements   e    Edit the selected setting'
        & $row 'Enter  Run Install or Update immediately, or refresh a list' warn
        & $row ''
        & $row 'Sessions' accent
        & $row 'a agent   b backend   d directory   s status   l login   n new session'
        & $row 'Enter attach   r resume   x stop   f refresh   q quit after work finishes'
        $footer = 'Press any key to return'
    } elseif ($State.Edit) {
        $title = "Edit $($State.Edit)"
        if ($State.Edit -eq 'Config') {
            $choices = switch ($State.Setting) {
                provider { 'auto, winget, direct' }
                logLevel { 'debug, info, warn, error' }
                default { 'true, false' }
            }
            & $row "$($State.Setting) ($($Context.Options.Scope))   $choices" accent
        } elseif ($State.Edit -eq 'Filter') { & $row 'Leave blank to show all rows.' dim }
        else { & $row 'Enter a path.' dim }
        $start = [Math]::Max(0,$State.Buffer.Length - $limit + 3)
        & $row "$pointer $($State.Buffer.Substring($start))_"
        $footer = 'Enter save   Esc cancel   Backspace delete'
    } elseif ($State.Tab -eq 6) {
        if ($State.Agents.Count) {
            $agent = $State.Agents[$State.AgentIndex]
            $availability = if ($agent.installed) { 'installed' } else { 'missing' }
            & $row "Agent     $($agent.agent) ($availability)      Backend   $($State.Backend)" accent
        }
        & $row "Project   $($State.Project)"
        & $row 'a agent   b backend   d directory   s status   l login   n start' dim
        & $row ''
        $count = $capacity - 5
        if ($State.Confirm) { $count -= 2 }
        $first = [Math]::Max(0,$State.Index - $count + 1)
        for ($i = $first; $i -lt [Math]::Min($first + $count,$State.Sessions.Count); $i++) {
            $item = $State.Sessions[$i]
            $line = '{0,-14}{1,-12}{2,-13}{3,-10}{4}' -f $item.id,$item.agent,$item.backend,$item.state,$item.activity
            if ($i -eq $State.Index) { & $row "$pointer $line" heading }
            else { & $row "  $line" }
        }
        if ($State.Sessions.Count -and $State.Index -ge 0) { & $row "  $($State.Sessions[$State.Index].cwd)" dim }
        elseif ($State.Sessions.Count) { & $row 'Use j/k to select a session.' dim }
        elseif (!$State.Busy) { & $row 'No managed sessions. Press n to start one.' dim }
        $footer = 'Tab  j/k move  Enter attach  r resume  x stop  f refresh  ? help  q quit'
        if ($State.Confirm) {
            $via = if ($State.Confirm -in 'start','resume') { " via $($State.Backend)" } else { '' }
            if ($State.Confirm -in 'start','resume') {
                $directory = if ($State.Confirm -eq 'start') { $State.Project } else { $State.Sessions[$State.Index].cwd }
                foreach ($other in $State.Sessions) {
                    if ($other.state -eq 'live' -and $other.cwd -eq $directory) {
                        & $row 'Another live session uses this directory. Edits may conflict.' warn
                        break
                    }
                }
            }
            $who = if ($State.Confirm -in 'attach','stop','resume') { " ($($State.ConfirmAgent))" } else { '' }
            & $row "Confirm $($State.Confirm) $($State.Target)$who${via}?" warn
            $footer = 'y confirm   Any other key cancels'
        }
    } elseif ($State.Tab -in 1,2) {
        foreach ($i in 0,1) {
            $box = if ($State.Selected[$i]) { 'selected' } else { 'empty' }
            $label = "$(Get-SwGlyph $box $caps) $(@('Desktop','Connect (administrator required)')[$i])"
            if ($State.Index -eq $i) { & $row "$pointer $label" heading }
            else { & $row "  $label" }
        }
        & $row ''
        $path = if ($State.Manifest) { $State.Manifest } else { 'Default' }
        & $row "Manifest             $path"
        & $row "WinGet agreements    $($State.Yes)"
        & $row "What-if              $($Context.Options.WhatIf)"
        & $row ''
        foreach ($line in $State.Lines) { & $row $line }
        $footer = "Tab  j/k  Space select  m path  y agreements  Enter $($State.Tabs[$State.Tab])  ? help  q quit"
    } else {
        if ($State.Filter) {
            & $row "Filter   $($State.Filter)" dim
        } elseif ($State.Tab -eq 0) {
            & $row '  Component     Version         Status' dim
        } elseif ($State.Tab -eq 4) {
            & $row 'Saved settings take effect on the next launch.' dim
        }
        if ($State.Tab -eq 4) { $footer = 'Tab switch   j/k move   / filter   e edit   Enter refresh   ? help   q quit' }
        $rows = @(Get-SwTuiRow $State)
        $count = $capacity - $body.Count
        $first = [Math]::Max(0,$State.Index - $count + 1)
        for ($i = $first; $i -lt [Math]::Min($rows.Count,$first + $count); $i++) {
            $line = $rows[$i]
            if ($State.Tab -eq 0 -and !$State.Filter -and $i -eq 2 -and $rows.Count -le 5) { & $row '' }
            if ($i -eq $State.Index) { & $row "$pointer $line" heading }
            elseif ($line -match '^\[(warn|error|ok)\]') { & $row "  $line" $Matches[1] }
            else { & $row "  $line" }
        }
        if (!$rows.Count -and !$State.Busy) {
            if ($State.Filter) { & $row 'No matches. Press / and clear the filter.' dim }
            else { & $row 'No entries.' dim }
        }
        if ($State.Tab -eq 0 -and !$State.Filter -and !$State.Busy -and $body.Count -le $capacity - 1) {
            & $row ''
            & $row '  7 Sessions    Start a coding agent or return to a running session.' accent
        }
    }
    $screen[9] = $margin + (Format-SwText $title heading $caps) +
        (' ' * ($limit - $title.Length - $caption.Length)) + (Format-SwText $caption dim $caps)
    for ($i = 0; $i -lt [Math]::Min($body.Count,$capacity); $i++) { $screen[11 + $i] = $body[$i] }
    if ($State.Busy) {
        $progressCaps = $caps.PSObject.Copy()
        $progressCaps.width = $limit
        $waiting = $State.Tab -notin 1,2 -and $State.Percent -eq 0
        $screen[$Height - 4] = $margin + (Format-SwProgress $progressCaps $State.Message $State.Percent $State.Tick -Indeterminate:$waiting)
        $footer = if ($State.CloseAfterWork) { 'Quitting after this command finishes.' }
            elseif ($null -ne $State.NextTab) { "Next page   $($State.Tabs[$State.NextTab])     Esc cancel   q quit" }
            else { '? toggle help   q or Ctrl+C quit after this command finishes' }
    } elseif ($State.Message -and !$State.Edit -and !$State.Help -and !$State.Confirm) {
        $screen[$Height - 4] = $margin + (Format-SwText $State.Message warn $caps -Limit $limit)
    }
    $screen[$Height - 2] = $margin + (Format-SwTuiHint $footer $caps)
    return $screen -join [Environment]::NewLine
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
            $State.Message = 'Console command failed. Refresh before retrying.'
            return
        }
        $State.Message = $result.message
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
                    if ($state.Request -eq 'session' -and $state.Action -eq 'list') {
                        $state.Sessions = @()
                        $state.Index = 0
                    }
                    $job = Start-SwTuiWork $Context $state
                    $state.Busy = $true
                    $state.Message = "Running $($state.Request)"
                    $state.Percent = 0
                }
                $state.Request = ''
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
