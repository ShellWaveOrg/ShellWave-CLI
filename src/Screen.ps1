# Screen layout for the terminal dashboard. These functions only read state.
# Render.ps1 owns escapes and measuring, Theme.ps1 owns color and artwork.

function Get-SwAgentLabel {
    param([string]$Agent)
    $names = @{
        claude = 'Claude Code'; codex = 'Codex'; grok = 'Grok Build'
        opencode = 'OpenCode'; hermes = 'Hermes'; goose = 'Goose'
    }
    if ($names.ContainsKey($Agent)) { return $names[$Agent] }
    return $Agent
}

function Get-SwProjectLabel {
    param([string]$Path)
    $name = $Path.TrimEnd('\') -replace '^.*\\',''
    if ($name) { return $name }
    return $Path
}

function Get-SwSessionLook {
    param($Session)
    # Only describe what the registry and Herdr actually reported.
    if ($Session.state -eq 'live') {
        switch ($Session.activity) {
            working { return @{ label='Working'; token='tide'; glyph='active' } }
            blocked { return @{ label='Blocked'; token='warn'; glyph='active' } }
            done    { return @{ label='Done'; token='ok'; glyph='active' } }
            idle    { return @{ label='Idle'; token='ok'; glyph='active' } }
            default { return @{ label='Running'; token='ok'; glyph='active' } }
        }
    }
    if ($Session.state -eq 'unknown') { return @{ label='Unverified'; token='warn'; glyph='warn' } }
    if ($Session.canResume) { return @{ label='Can resume'; token='accent'; glyph='inactive' } }
    return @{ label='Ended'; token='dim'; glyph='inactive' }
}

function Get-SwTuiItem {
    param($State)
    # The selectable dashboard rows, agents first and then sessions.
    foreach ($agent in $State.Agents) {
        $status = if ($agent.installed) { 'Installed' } else { 'Not installed' }
        $text = "$(Get-SwAgentLabel $agent.agent) $($agent.agent) $status"
        if ($text.IndexOf($State.Filter,[StringComparison]::OrdinalIgnoreCase) -ge 0) { @{ kind='agent'; value=$agent } }
    }
    foreach ($entry in $State.Sessions) {
        $text = "$(Get-SwAgentLabel $entry.agent) $($entry.cwd) $((Get-SwSessionLook $entry).label)"
        if ($text.IndexOf($State.Filter,[StringComparison]::OrdinalIgnoreCase) -ge 0) { @{ kind='session'; value=$entry } }
    }
}

function Get-SwTuiNotice {
    param($State)
    # The one thing on the dashboard that most needs attention.
    if ($State.SessionError) { return $State.SessionError }
    $blocked = @($State.Sessions | Where-Object { $_.state -eq 'live' -and $_.activity -eq 'blocked' })
    if ($blocked.Count -eq 1) {
        return "$(Get-SwAgentLabel $blocked[0].agent) is blocked in $(Get-SwProjectLabel $blocked[0].cwd)."
    }
    if ($blocked.Count) { return "$($blocked.Count) sessions are blocked." }
    foreach ($item in $State.Components) {
        if ($item.installed -and !$item.healthy) {
            $name = if ($item.name -eq 'desktop') { 'Desktop' } else { 'Connect' }
            return "$name needs attention. $(([string]$item.detail).TrimEnd('.'))."
        }
    }
    if ($State.Agents.Count -and !@($State.Agents | Where-Object { $_.installed }).Count) {
        return 'No supported agent found. Install one, then press f to refresh.'
    }
    if ($State.Reports -eq 1) { return '1 saved update failure report. Press 4 to run Doctor.' }
    if ($State.Reports -gt 1) { return "$($State.Reports) saved update failure reports. Press 4 to run Doctor." }
    return ''
}

function Format-SwTuiTab {
    param($State, $Capabilities, [int]$Width)
    # Two rows. The heavy part of the rule marks the page even without color.
    $gap = if ($Width -ge 96) { 4 } else { 2 }
    $names = @($State.Tabs)
    # Eight full names need 79 cells. The first page has a shorter name for 80 columns.
    if (($names -join '').Length + 2 * $names.Count + $gap * ($names.Count - 1) -gt $Width) { $names[0] = 'Home' }
    $line = Get-SwGlyph -Name line -Capabilities $Capabilities
    $strong = Get-SwGlyph -Name strong -Capabilities $Capabilities
    $tabs = @()
    $start = 0
    $size = 0
    $used = 0
    for ($i = 0; $i -lt $names.Count; $i++) {
        $name = $names[$i]
        if ($State.Tab -eq $i) {
            $start = $used
            $size = $name.Length + 2
            $tabs += (Format-SwText -Text "$($i + 1)" -Token tide -Capabilities $Capabilities) + ' ' +
                (Format-SwText -Text $name -Token heading -Capabilities $Capabilities)
        } else {
            $tabs += (Format-SwText -Text "$($i + 1)" -Token dim -Capabilities $Capabilities) + " $name"
        }
        $used += $name.Length + 2 + $gap
    }
    $tabs -join (' ' * $gap)
    (Format-SwText -Text ($line * $start) -Token line -Capabilities $Capabilities) +
        (Format-SwText -Text ($strong * $size) -Token heading -Capabilities $Capabilities) +
        (Format-SwText -Text ($line * ($Width - $start - $size)) -Token line -Capabilities $Capabilities)
}

function Format-SwTuiTitle {
    param([string]$Title, [string]$Note, [string]$Token = 'dim', $Capabilities, [int]$Width)
    $text = Format-SwText -Text $Title -Token heading -Capabilities $Capabilities
    if (!$Note) { return $text }
    $room = [Math]::Max(0,$Width - $Title.Length - 2)
    $clean = Limit-SwText -Text (ConvertTo-SwPlainText -Text $Note) -Limit $room -Mark (Get-SwGlyph -Name more -Capabilities $Capabilities)
    return $text + (' ' * ($Width - $Title.Length - (Get-SwTextWidth -Text $clean))) +
        (Format-SwText -Text $clean -Token $Token -Capabilities $Capabilities)
}

function Format-SwTuiFooter {
    param([string[]]$Hints, [string]$Version, $Capabilities, [int]$Width, [switch]$Exact)
    # Hints are key and label pairs in priority order. Help and quit always stay.
    # Lower priority hints drop out whole instead of being cut in half.
    $brand = Get-SwBrand -Capabilities $Capabilities
    $size = 9
    if ($Version) {
        $brand += Format-SwText -Text " $Version" -Token dim -Capabilities $Capabilities
        $size += $Version.Length + 1
    }
    $gap = if ($Width -ge 96) { 3 } else { 2 }
    $all = @()
    $budget = $Width - $size - $gap
    if (!$Exact) { $budget -= 12 + $gap }
    for ($i = 0; $i -lt $Hints.Count; $i += 2) {
        $length = $Hints[$i].Length + 1 + $Hints[$i + 1].Length + $gap
        if ($length -gt $budget) { continue }
        $all += $Hints[$i],$Hints[$i + 1]
        $budget -= $length
    }
    if (!$Exact) { $all += '?','Help','q','Quit' }
    $used = -$gap
    $parts = for ($i = 0; $i -lt $all.Count; $i += 2) {
        $used += $all[$i].Length + 1 + $all[$i + 1].Length + $gap
        (Format-SwText -Text $all[$i] -Token accent -Capabilities $Capabilities) + ' ' +
            (Format-SwText -Text $all[$i + 1] -Token dim -Capabilities $Capabilities)
    }
    return ($parts -join (' ' * $gap)) + (' ' * [Math]::Max(1,$Width - $used - $size)) + $brand
}

function Format-SwTuiPath {
    param([string]$Path, [int]$Width, $Capabilities)
    # Keep the end of a long path because it names the project.
    return Limit-SwText -Text (ConvertTo-SwPlainText -Text $Path) -Limit $Width -Mark (Get-SwGlyph -Name more -Capabilities $Capabilities) -Tail
}

function Format-SwComponentLine {
    param($State, $Capabilities, [int]$Width)
    $cells = @(,@('This PC',12,'dim'))
    if (!$State.Components.Count) {
        $text = if ($State.Busy) { "Checking$(Get-SwGlyph more $Capabilities)" } else { 'Unavailable' }
        $cells += ,@($text,0,'dim')
    }
    foreach ($item in $State.Components) {
        $name = if ($item.name -eq 'desktop') { 'Desktop' } else { 'Connect' }
        $text = "$name $($item.version)"
        $glyph = 'active'
        $token = 'ok'
        $tone = ''
        if (!$item.installed) { $glyph = 'inactive'; $token = 'dim'; $tone = 'dim'; $text = "$name not installed" }
        elseif (!$item.healthy) { $glyph = 'warn'; $token = 'warn' }
        $cells += @((Get-SwGlyph $glyph $Capabilities),2,$token),@($text,($text.Length + 4),$tone)
    }
    return Format-SwRow -Cells $cells -Width $Width -Capabilities $Capabilities
}

function Format-SwAgentCell {
    param($Agent, [bool]$Chosen, [int]$Width, $Capabilities)
    $mark = ' '
    $tone = ''
    if (!$Agent.installed) { $tone = 'dim' }
    if ($Chosen) { $mark = Get-SwGlyph pointer $Capabilities; $tone = 'text' }
    $glyph,$dot,$status = 'inactive','dim','Not installed'
    if ($Agent.installed) { $glyph,$dot,$status = 'active','ok','Installed' }
    return Format-SwRow -Width $Width -Capabilities $Capabilities -Selected:$Chosen -Fill -Cells @(
        @($mark,2,'heading'),@((Get-SwGlyph $glyph $Capabilities),2,$dot),
        @((Get-SwAgentLabel $Agent.agent),13,$tone),@($status,0,'dim'))
}

function Format-SwSessionCell {
    param($Session, [bool]$Chosen, [int]$Width, $Capabilities, [switch]$Backend)
    $mark = ' '
    $tone = ''
    $quiet = 'dim'
    if ($Chosen) { $mark = Get-SwGlyph pointer $Capabilities; $tone = 'text'; $quiet = 'text' }
    $look = Get-SwSessionLook $Session
    $where = 'Foreground'
    if ($Session.backend -eq 'herdr') { $where = 'Herdr' }
    $label = 14
    $rest = 29
    if ($Backend) { $rest = 42 }
    $cells = @(@($mark,2,'heading'),@((Get-SwGlyph $look.glyph $Capabilities),2,$look.token),
        @((Get-SwAgentLabel $Session.agent),$label,$tone),@((Get-SwProjectLabel $Session.cwd),($Width - $rest),$quiet))
    if ($Backend) { $cells += @($look.label,13,$look.token),@($where,0,'dim') }
    else { $cells += ,@($look.label,0,$look.token) }
    return Format-SwRow -Width $Width -Capabilities $Capabilities -Selected:$Chosen -Cells $cells
}

function Format-SwHomeView {
    param($State, $Capabilities, [int]$Width, [int]$Room, [switch]$Quiet)
    $row = @{ Capabilities=$Capabilities; Width=$Width }
    $body = [Collections.Generic.List[string]]::new()
    if (!$Quiet) {
        $art = $Capabilities.PSObject.Copy()
        $art.width = $Width
        foreach ($line in ((Get-SwBanner -Capabilities $art -Elapsed $State.Swim) -split '\r?\n')) { $body.Add($line) }
        $body.Add('')
    }
    $path = Format-SwTuiPath -Path $State.Project -Width ($Width - 12) -Capabilities $Capabilities
    $body.Add((Format-SwRow @row -Cells @(@('Workspace',12,'dim'),@($path,0,''))))
    $body.Add((Format-SwComponentLine -State $State @row))
    $body.Add('')

    $gap = if ($Width -ge 96) { 4 } else { 3 }
    $left = [Math]::Max(30,[int][Math]::Floor($Width * 0.4))
    $right = $Width - $left - $gap
    $space = ' ' * $gap
    $items = @(Get-SwTuiItem -State $State)
    $installed = @($State.Agents | Where-Object { $_.installed }).Count
    $active = @($State.Sessions | Where-Object { $_.state -eq 'live' }).Count
    $unverified = @($State.Sessions | Where-Object { $_.state -notin 'live','stopped' }).Count
    $checking = "Checking$(Get-SwGlyph more $Capabilities)"
    $agentNote = ''
    $sessionNote = ''
    if ($State.Agents.Count) { $agentNote = "$installed installed" }
    if ($State.SessionsReady) {
        $sessionNote = "$active active"
        if ($unverified) { $sessionNote += ", $unverified unverified" }
    }
    if ($State.Filter) { $agentNote = 'filtered'; $sessionNote = "filter $($State.Filter)" }
    $body.Add((Format-SwRow -Width $left -Capabilities $Capabilities -Fill -Cells @(@('Coding agents',15,'heading'),@($agentNote,0,'dim'))) +
        $space + (Format-SwRow -Width $right -Capabilities $Capabilities -Cells @(@('Sessions',10,'heading'),@($sessionNote,0,'dim'))))
    if ($Room -ge 20) { $body.Add('') }

    $agentRows = @()
    $sessionRows = @()
    $selectedRow = 0
    for ($i = 0; $i -lt $items.Count; $i++) {
        $chosen = $i -eq $State.Index
        if ($items[$i].kind -eq 'agent') {
            $agentRows += Format-SwAgentCell -Agent $items[$i].value -Chosen $chosen -Width $left -Capabilities $Capabilities
        } else {
            if ($chosen) { $selectedRow = $sessionRows.Count }
            $sessionRows += Format-SwSessionCell -Session $items[$i].value -Chosen $chosen -Width $right -Capabilities $Capabilities
        }
    }
    if (!$agentRows.Count) {
        $text = 'Agent list unavailable.'
        if ($State.Filter) { $text = 'No matching agents.' } elseif ($State.Busy) { $text = $checking }
        $agentRows = @(Format-SwRow -Width $left -Capabilities $Capabilities -Fill -Cells @(@('',2,''),@($text,0,'dim')))
    }
    if (!$sessionRows.Count) {
        $notes = @('No active sessions.','Choose an agent and press Enter.')
        if ($State.Filter) { $notes = @('No matching sessions.') }
        elseif (!$State.SessionsReady) {
            $notes = @('Session list unavailable.')
            if ($State.Busy -and !$State.SessionError) { $notes = @($checking) }
        }
        $sessionRows = @(foreach ($note in $notes) {
            Format-SwRow -Width $right -Capabilities $Capabilities -Cells @(@('',2,''),@($note,0,'dim'))
        })
    }
    $count = [Math]::Max(1,$Room - $body.Count)
    $first = 0
    $visible = $sessionRows.Count
    if ($visible -gt $count) {
        # The last row reports what is hidden. Keep the selection in view.
        $visible = $count - 1
        $first = [Math]::Max(0,$selectedRow - $visible + 1)
    }
    for ($i = 0; $i -lt [Math]::Min($count,[Math]::Max($agentRows.Count,$sessionRows.Count)); $i++) {
        $line = ' ' * $left
        if ($i -lt $agentRows.Count) { $line = $agentRows[$i] }
        $line += $space
        if ($i -lt $visible) { $line += $sessionRows[$first + $i] }
        elseif ($i -eq $visible -and $visible -lt $sessionRows.Count) {
            $line += Format-SwRow -Width $right -Capabilities $Capabilities -Cells @(@('',4,''),@("$($sessionRows.Count - $visible) more in Sessions",0,'dim'))
        }
        $body.Add($line)
    }

    $hints = @()
    if ($State.Index -lt $items.Count) {
        $item = $items[$State.Index].value
        if ($items[$State.Index].kind -eq 'agent') { if ($item.installed) { $hints += 'Enter','Start' } }
        elseif ($item.state -eq 'live' -and $item.backend -eq 'herdr') { $hints += 'Enter','Attach' }
        else { $hints += 'Enter','Open' }
    }
    return @{ Body=$body; Hints=($hints + @(':','Commands','f','Refresh','/','Filter','Tab','Pages')) }
}

function Format-SwSettingRow {
    param([string]$Name, [string]$Value, [string]$Token, [string[]]$Keys, $Capabilities, [int]$Width)
    # A label, its value and the keys that change it, always in the same columns.
    $cells = @(@($Name,12,'dim'),@($Value,($Width - 32),$Token))
    for ($i = 0; $i -lt $Keys.Count; $i += 2) {
        $cells += @($Keys[$i],2,'accent'),@($Keys[$i + 1],($Keys[$i + 1].Length + 3),'dim')
    }
    return Format-SwRow -Cells $cells -Width $Width -Capabilities $Capabilities
}

function Format-SwSessionView {
    param($State, $Capabilities, [int]$Width, [int]$Room)
    $row = @{ Capabilities=$Capabilities; Width=$Width }
    $checking = "Checking$(Get-SwGlyph more $Capabilities)"
    $body = [Collections.Generic.List[string]]::new()
    $note = ''
    if ($State.Agents.Count) { $note = if ($State.Herdr) { 'Herdr installed' } else { 'Herdr not installed' } }
    $body.Add((Format-SwTuiTitle -Title Sessions -Note $note @row))
    if ($Room -ge 20) { $body.Add('') }

    $label = $checking
    $tone = 'dim'
    $account = 'Not checked'
    if ($State.Agents.Count) {
        $agent = $State.Agents[$State.AgentIndex]
        $label = Get-SwAgentLabel $agent.agent
        $tone = 'text'
        if (!$agent.installed) { $label += ' is not installed'; $tone = 'warn' }
        if ($State.Accounts[$agent.agent]) { $account = $State.Accounts[$agent.agent] }
    } elseif (!$State.Busy) { $label = 'Unavailable' }
    $body.Add((Format-SwSettingRow -Name Agent -Value $label -Token $tone -Keys a,change @row))
    $path = Format-SwTuiPath -Path $State.Project -Width ($Width - 33) -Capabilities $Capabilities
    $body.Add((Format-SwSettingRow -Name Project -Value $path -Keys d,change @row))
    $backend = $checking
    $keys = @()
    if ($State.Backend -eq 'herdr') { $backend = 'Herdr, keeps running after you detach' }
    elseif ($State.Backend) { $backend = 'This console, until you exit the agent' }
    if ($State.Herdr) { $keys = @('b','change') }
    $body.Add((Format-SwSettingRow -Name 'Run in' -Value $backend -Keys $keys @row))
    $tone = switch ($account) { 'Signed in' { 'ok' } 'Signed out' { 'warn' } default { 'dim' } }
    $body.Add((Format-SwSettingRow -Name Account -Value $account -Token $tone -Keys s,check,l,'sign in' @row))
    $body.Add('')

    # Build the grouped list first, then show the window around the selection.
    $lines = @()
    $selectedLine = 0
    $active = @($State.Sessions | Where-Object { $_.state -eq 'live' }).Count
    $recent = @($State.Sessions | Where-Object { $_.state -eq 'stopped' }).Count
    $unverified = $State.Sessions.Count - $active - $recent
    $shown = ''
    if ($State.SessionsReady) { $shown = "$active" }
    $lines += Format-SwRow @row -Cells @(@('Active',8,'heading'),@($shown,0,'dim'))
    if (!$active) {
        $text = 'No active sessions. Press n to start one.'
        if (!$State.SessionsReady) {
            $text = 'Session list unavailable. Press f to try again.'
            if ($State.Busy) { $text = $checking }
        }
        $lines += Format-SwRow @row -Cells @(@('',2,''),@($text,0,'dim'))
    }
    for ($i = 0; $i -lt $State.Sessions.Count; $i++) {
        # Sessions arrive in this order, so each heading appears once.
        if ($unverified -and $i -eq $active) {
            $lines += ''
            $lines += Format-SwRow @row -Cells @(@('Unverified',12,'heading'),@("$unverified",0,'dim'))
        }
        if ($recent -and $i -eq $active + $unverified) {
            $lines += ''
            $lines += Format-SwRow @row -Cells @(@('Recent',8,'heading'),@("$recent",0,'dim'))
        }
        if ($i -eq $State.Index) { $selectedLine = $lines.Count }
        $lines += Format-SwSessionCell -Session $State.Sessions[$i] -Chosen ($i -eq $State.Index) -Backend @row
    }
    $count = [Math]::Max(1,$Room - $body.Count)
    $first = [Math]::Max(0,$selectedLine - $count + 1)
    for ($i = $first; $i -lt [Math]::Min($lines.Count,$first + $count); $i++) { $body.Add($lines[$i]) }

    $view = @{ Body=$body; Hints=@('n','New') }
    if ($State.Index -ge 0 -and $State.Index -lt $State.Sessions.Count) {
        $item = $State.Sessions[$State.Index]
        $path = Format-SwTuiPath -Path $item.cwd -Width ($Width - 20) -Capabilities $Capabilities
        $view.Detail = Format-SwRow @row -Cells @(@('',2,''),@($path,($Width - 17),'dim'),@("id $($item.id)",0,'dim'))
        if ($item.state -eq 'live' -and $item.backend -eq 'herdr') { $view.Hints += 'Enter','Attach','x','Stop' }
        elseif ($item.state -eq 'stopped' -and $item.canResume) { $view.Hints += 'r','Resume' }
    }
    $view.Hints += 'f','Refresh',':','Commands','Tab','Pages'
    return $view
}

function Get-SwConfirmText {
    param($State)
    # The question names the exact target. The note says what happens next.
    $via = 'in this console'
    $note = 'The agent uses this console until you exit it.'
    if ($State.Backend -eq 'herdr') {
        $via = 'with Herdr'
        $note = 'It keeps running after you detach with Ctrl+B, then q.'
    }
    $tone = 'dim'
    $folder = ''
    if ($State.Confirm -in 'login','start') {
        $name = Get-SwAgentLabel $State.Target
        $folder = $State.Project
    } else {
        $name = Get-SwAgentLabel $State.ConfirmAgent
        $folder = $State.Sessions[$State.Index].cwd
    }
    $where = Get-SwProjectLabel $folder
    switch ($State.Confirm) {
        login { $verb = 'Sign in'; $question = "Sign in to $name"; $note = "The agent's own sign-in opens in this console." }
        start { $verb = 'Start'; $question = "Start $name in $where $via"
            if ($State.Conversation) { $verb = 'Continue'; $question = "Continue with $name in $where $via" }
        }
        resume { $verb = 'Resume'; $question = "Resume $name in $where $via" }
        attach { $verb = 'Attach'; $question = "Attach to $name in $where"; $note = 'Detach with Ctrl+B, then q. The agent keeps running.' }
        stop {
            $verb = 'Stop'
            $question = "Stop $name in $where"
            $note = 'This closes its terminal. Unsaved work can be lost.'
            $tone = 'warn'
        }
    }
    if ($State.Confirm -in 'start','resume') {
        foreach ($other in $State.Sessions) {
            if ($other.state -eq 'live' -and $other.cwd -eq $folder) {
                $note = 'Another live session uses this project. Edits may conflict.'
                $tone = 'warn'
                break
            }
        }
    }
    return @{ Question="$question`?"; Note=$note; Tone=$tone; Verb=$verb }
}

function Format-SwPackageView {
    param($State, $Context, [int]$Width)
    $caps = $Context.Capabilities
    $row = @{ Capabilities=$caps; Width=$Width }
    $verb = $State.Tabs[$State.Tab]
    $body = [Collections.Generic.List[string]]::new()
    $picked = @($State.Selected | Where-Object { $_ }).Count
    $body.Add((Format-SwTuiTitle -Title "$verb components" -Note "$picked selected" @row))
    $body.Add('')
    $about = @('The ShellWave app for this account','Background service, needs administrator')
    foreach ($i in 0,1) {
        $chosen = $State.Index -eq $i
        $mark,$tone,$quiet = ' ','','dim'
        if ($chosen) { $mark,$tone,$quiet = (Get-SwGlyph pointer $caps),'text','text' }
        $box,$check = 'empty','dim'
        if ($State.Selected[$i]) { $box,$check = 'selected','ok' }
        $status = ''
        foreach ($item in $State.Components) {
            if ($item.name -ne @('desktop','connect')[$i]) { continue }
            $status = if ($item.installed) { "Installed $($item.version)" } else { 'Not installed' }
        }
        $body.Add((Format-SwRow -Selected:$chosen @row -Cells @(
            @($mark,2,'heading'),@((Get-SwGlyph $box $caps),4,$check),@(@('Desktop','Connect')[$i],10,$tone),
            @($about[$i],($Width - 35),$quiet),@($status,0,'dim'))))
    }
    $body.Add('')
    $path = 'Default'
    if ($State.Manifest) { $path = Format-SwTuiPath -Path $State.Manifest -Width ($Width - 33) -Capabilities $caps }
    $agreed = if ($State.Yes) { 'WinGet terms accepted' } else { 'WinGet terms not accepted yet' }
    $body.Add((Format-SwSettingRow -Name Manifest -Value $path -Keys m,change @row))
    $body.Add((Format-SwSettingRow -Name Agreements -Value $agreed -Keys y,change @row))
    if ($Context.Options.WhatIf) { $body.Add((Format-SwSettingRow -Name Preview -Value 'On, nothing will be changed' -Token accent @row)) }
    if ($State.Lines.Count) {
        $body.Add('')
        $body.Add((Format-SwText -Text Results -Token heading -Capabilities $caps))
        foreach ($line in $State.Lines) { $body.Add((Format-SwRow @row -Cells @(@('',2,''),@($line,0,'')))) }
    }
    return @{ Body=$body; Hints=@('Space','Select','Enter',$verb,':','Commands','Tab','Pages') }
}

function Format-SwListView {
    param($State, $Context, [int]$Width, [int]$Room)
    $caps = $Context.Capabilities
    $row = @{ Capabilities=$caps; Width=$Width }
    $rows = @(Get-SwTuiRow $State)
    $title = @('','','','System checks','Settings','Recent activity')[$State.Tab]
    $note = ''
    $tone = 'dim'
    if ($State.Filter) { $note = "filter $($State.Filter)" }
    elseif ($State.Tab -eq 4) { $note = 'Applies on the next launch' }
    elseif ($State.Tab -eq 3 -and $rows.Count) {
        $errors = @($rows | Where-Object { $_ -match '^\[error\]' }).Count
        $warnings = @($rows | Where-Object { $_ -match '^\[warn\]' }).Count
        $note = 'All checks passed'
        $tone = 'ok'
        if ($warnings) { $note = "$warnings to review"; $tone = 'warn' }
        if ($errors) { $note = "$errors failed, $warnings to review"; $tone = 'error' }
    } elseif ($rows.Count) { $note = 'Newest first' }
    $body = [Collections.Generic.List[string]]::new()
    $body.Add((Format-SwTuiTitle -Title $title -Note $note -Token $tone @row))
    $body.Add('')
    $count = [Math]::Max(1,$Room - $body.Count)
    $first = [Math]::Max(0,$State.Index - $count + 1)
    for ($i = $first; $i -lt [Math]::Min($rows.Count,$first + $count); $i++) {
        $chosen = $i -eq $State.Index
        $mark,$main,$quiet = ' ','','dim'
        if ($chosen) { $mark,$main,$quiet = (Get-SwGlyph pointer $caps),'text','text' }
        $line = [string]$rows[$i]
        $cells = @(,@($mark,2,'heading'))
        if ($line -match '^\[(ok|warn|error)\]\s+(\S+)\s+(.*)$') {
            $cells += @((Get-SwGlyph $Matches[1] $caps),2,$Matches[1]),@($Matches[2],20,$main),@($Matches[3],0,$quiet)
        } elseif ($line -match '^  Fix\s+(.+)$') {
            $cells += @('',2,''),@('Suggested fix',20,'dim'),@($Matches[1],0,'accent')
        } elseif ($State.Tab -eq 4 -and $line -match '^(\S+)\s+(.*)$') {
            $cells += @($Matches[1],22,$main),@($Matches[2],0,'accent')
        } elseif ($line -match '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\dZ)  (.*)$') {
            $cells += @($Matches[1],22,'dim'),@($Matches[2],0,$main)
        } else { $cells += ,@($line,0,$main) }
        $body.Add((Format-SwRow -Cells $cells -Selected:$chosen @row))
    }
    if (!$rows.Count -and !$State.Busy) {
        $text = 'Nothing here yet.'
        if ($State.Filter) { $text = 'No matches. Press / and clear the filter.' }
        $body.Add((Format-SwRow @row -Cells @(@('',2,''),@($text,0,'dim'))))
    }
    $hints = @(':','Commands','f','Refresh','/','Filter','Tab','Pages')
    if ($State.Tab -eq 4) { $hints = @('e','Edit') + $hints }
    return @{ Body=$body; Hints=$hints }
}

function Get-SwTuiWidth {
    param([int]$Width)
    # Leave a gutter on both sides, even at 80 columns. Avoid long lines on
    # ultrawide displays.
    return [Math]::Min(108,$Width - 4)
}

function Get-SwAskChoice {
    param($State)
    # The agents that can answer one question without their own interface.
    foreach ($agent in $State.Agents) { if ($agent.agent -in $script:SwRunAgents) { $agent } }
}

function Get-SwAskAgent {
    param($State)
    # The chosen agent, then the user's default, then the first installed one.
    $ready = @(Get-SwAskChoice -State $State | Where-Object { $_.installed } | ForEach-Object { $_.agent })
    foreach ($name in $State.Ask.Agent,$env:SHELLWAVE_DEFAULT_AGENT) { if ($name -and $name -in $ready) { return $name.ToLowerInvariant() } }
    if ($ready.Count) { return $ready[0] }
    return ''
}

function Split-SwTextLine {
    param([AllowEmptyString()][string]$Text,[int]$Width)
    # Break at spaces, and inside a word only when it fills the whole row.
    while ($true) {
        $head = $Text.Substring(0,[Math]::Min($Text.Length,$Width))
        # Only wide or combining characters need the slower measuring.
        # Measure a short piece, because a whole answer can be one line.
        if ((Get-SwTextWidth -Text $head) -ne $head.Length) {
            $head = Limit-SwText -Text $Text.Substring(0,[Math]::Min($Text.Length,4 * $Width)) -Limit $Width
        }
        if (!$head -or $head.Length -ge $Text.Length) { return $Text }
        $cut = $head.Length
        if ($Text[$cut] -ne ' ') {
            $space = $head.LastIndexOf(' ')
            if ($space -gt 0) { $cut = $space }
        }
        $Text.Substring(0,$cut).TrimEnd()
        $Text = $Text.Substring($cut).TrimStart()
    }
}

function Get-SwAnswerLine {
    param([AllowEmptyString()][string]$Text,[int]$Width)
    # Wrap an answer into rows of @(indent, text, token). The last result is
    # kept, because scrolling asks for the same rows on every key.
    if ($script:SwAnswerRows -and $script:SwAnswerRows.width -eq $Width -and $script:SwAnswerRows.text -ceq $Text) {
        return $script:SwAnswerRows.rows
    }
    $rows = [Collections.Generic.List[object]]::new()
    # The pattern that ends the open code block, or nothing outside one.
    $code = ''
    foreach ($line in $Text.Split("`n")) {
        $line = (ConvertTo-SwPlainText -Text $line.Replace("`t",'    ')).TrimEnd()
        if ($code) { if ($line -match $code) { $code = ''; continue } }
        elseif ($line -match '^( *)(`{3,})[^`]*$' -or $line -match '^( {0,3})(~{3,}) *[\w+#.-]*$') {
            # Quoted code can hold shorter fences and rows of ~~~ that mark an
            # error. Only the same character, as long and no deeper, ends a block.
            $code = '^ {0,' + ($Matches[1].Length + 3) + '}' + $Matches[2][0] + '{' + $Matches[2].Length + ',}$'
            continue
        }
        $indent = 0
        $token = ''
        $mark = ''
        if ($code) { $indent = 2; $token = 'accent' }
        else {
            # Bold marks add noise in a terminal. Leave the ones that touch a word alone.
            $line = $line -replace '(?<!\w)\*\*(?=\S)(.+?)(?<=\S)\*\*(?!\w)','$1'
            if ($line -match '^#{1,6}\s+(.+)$') { $line = $Matches[1]; $token = 'heading' }
            elseif ($line -match '^(\s*)([-*+]|\d{1,3}[.)])\s+(.+)$') {
                $mark = if ($Matches[2] -in '*','+') { '-' } else { $Matches[2] }
                $indent = [Math]::Min(12,$Matches[1].Length) + $mark.Length + 1
                $line = $Matches[3]
            }
        }
        foreach ($part in @(Split-SwTextLine -Text $line -Width ($Width - $indent))) {
            $space = ' ' * $indent
            if ($mark) { $space = "$mark ".PadLeft($indent); $mark = '' }
            $rows.Add(@($space,$part,$token))
        }
    }
    $script:SwAnswerRows = @{ text=$Text; width=$Width; rows=$rows.ToArray() }
    return $script:SwAnswerRows.rows
}

function Get-SwAnswerRoom {
    param([int]$Height)
    # Rows left for the answer below the page title and the question.
    return [Math]::Max(1,$Height - 11)
}

function Format-SwInputLine {
    param([AllowEmptyString()][string]$Text,[int]$Cursor,[AllowEmptyString()][string]$Hint,$Capabilities,[int]$Width)
    # One line that scrolls sideways. The cursor is a character, so it also
    # shows without color.
    $caps = $Capabilities
    $more = Get-SwGlyph more $caps
    $before = ConvertTo-SwPlainText -Text $Text.Substring(0,$Cursor)
    $after = ConvertTo-SwPlainText -Text $Text.Substring($Cursor)
    $room = $Width - 4
    if ((Get-SwTextWidth -Text $before) + (Get-SwTextWidth -Text $after) -gt $room) {
        $ahead = [Math]::Min((Get-SwTextWidth -Text $after),[int][Math]::Floor($room / 3))
        $before = Limit-SwText -Text $before -Limit ($room - $ahead) -Mark $more -Tail
        $after = Limit-SwText -Text $after -Limit ($room - (Get-SwTextWidth -Text $before)) -Mark $more
    }
    $caret = '_'
    if ($after) { $caret = '|' }
    $rest = @($after,0,'text')
    if (!$Text) { $rest = @(" $Hint",0,'dim') }
    $line = Format-SwText -Text "$(Get-SwGlyph pointer $caps) " -Token heading -Capabilities $caps -Highlight
    if ($before) { $line += Format-SwText -Text $before -Token text -Capabilities $caps -Highlight }
    $line += Format-SwText -Text $caret -Token accent -Capabilities $caps -Highlight
    return $line + (Format-SwRow -Cells @(,$rest) -Width ($Width - 3 - (Get-SwTextWidth -Text $before)) -Capabilities $caps -Selected)
}

function Format-SwAskView {
    param($State, $Capabilities, [int]$Width, [int]$Room)
    $row = @{ Capabilities=$Capabilities; Width=$Width }
    $ask = $State.Ask
    $body = [Collections.Generic.List[string]]::new()
    if ($ask.Answer -and !$ask.Typing) {
        $body.Add((Format-SwTuiTitle -Title Ask -Note $ask.Note @row))
        $lines = @(Get-SwAnswerLine -Text $ask.Answer -Width $Width)
        $count = Get-SwAnswerRoom -Height ($Room + 8)
        $first = [Math]::Max(0,[Math]::Min($ask.Offset,$lines.Count - $count))
        $last = [Math]::Min($lines.Count,$first + $count)
        $place = ''
        if ($lines.Count -gt $count) { $place = "Lines $($first + 1)-$last of $($lines.Count)" }
        $body.Add((Format-SwRow @row -Cells @(@($ask.Question,($Width - $place.Length - 1),'text'),@(" $place",0,'dim'))))
        $body.Add('')
        for ($i = $first; $i -lt $last; $i++) {
            $body.Add((Format-SwRow @row -Cells @(,@(($lines[$i][0] + $lines[$i][1]),0,$lines[$i][2]))))
        }
        $hints = @('n','Ask again')
        if ($ask.Conversation) { $hints += 'c','Continue' }
        if ($place) { $hints += 'Up/Down','Scroll' }
        $hints += 'e','Edit'
        return @{ Body=$body; Hints=($hints + @(':','Commands','Tab','Pages')) }
    }

    $body.Add((Format-SwTuiTitle -Title Ask -Note 'Reads this project, cannot change it' @row))
    $body.Add('')
    $hint = 'Type a question about this project'
    if ($ask.Typing -and !$ask.Running) { $body.Add((Format-SwInputLine -Text $ask.Text -Cursor $ask.Cursor -Hint $hint @row)) }
    else {
        $shown = @($ask.Text,0,'text')
        if (!$ask.Text) { $shown = @($hint,0,'dim') }
        $body.Add((Format-SwRow @row -Cells @(@('',2,''),$shown)))
    }
    $body.Add((Format-SwRow @row -Cells @(@('',2,''),@($ask.Notice,0,'warn'))))
    $path = Format-SwTuiPath -Path $State.Project -Width ($Width - 12) -Capabilities $Capabilities
    $body.Add((Format-SwRow @row -Cells @(@('Project',12,'dim'),@($path,0,''))))
    $body.Add('')
    $body.Add((Format-SwText -Text Agent -Token heading -Capabilities $Capabilities))
    $chosen = Get-SwAskAgent -State $State
    $choices = @(Get-SwAskChoice -State $State)
    foreach ($agent in $choices) {
        $body.Add((Format-SwAgentCell -Agent $agent -Chosen ($agent.agent -eq $chosen) @row))
    }
    $note = ''
    if (!$choices.Count) {
        $note = 'Agent list unavailable. Press Enter to try again.'
        if ($State.Busy) { $note = "Checking$(Get-SwGlyph more $Capabilities)" }
    } elseif (!$chosen) { $note = 'None of these is installed. Install one, then press Enter to check again.' }
    if ($note) { $body.Add((Format-SwRow @row -Cells @(@('',2,''),@($note,0,'dim')))) }
    if ($ask.Problem) {
        $body.Add('')
        foreach ($line in @(Split-SwTextLine -Text (ConvertTo-SwPlainText -Text $ask.Problem) -Width $Width)) {
            $body.Add((Format-SwText -Text $line -Token warn -Capabilities $Capabilities))
        }
    }
    if ($ask.Running) { return @{ Body=$body; Hints=@('Esc','to stop','?','Help','q','Stop and quit') } }
    if ($ask.Typing) {
        return @{ Body=$body; Hints=@('Enter','Send','Up/Down','Agent','Tab','Pages','Esc','Stop typing','Ctrl+P','Commands') }
    }
    return @{ Body=$body; Hints=@('Enter','Type',':','Commands','f','Refresh','Tab','Pages') }
}

function Get-SwPaletteItem {
    param($State)
    # Pages, then shortcuts that work on this page now, then assistant commands.
    for ($i = 0; $i -lt $State.Tabs.Count; $i++) {
        @{ kind='page'; label=$State.Tabs[$i]; note="Page $($i + 1)"; tab=$i }
    }
    $keys = @()
    if (!$State.Busy) {
        $keys = @(switch ($State.Tab) {
            0 {
                $items = @(Get-SwTuiItem -State $State)
                if ($State.Index -lt $items.Count) {
                    $item = $items[$State.Index].value
                    $verb = 'Open'
                    if ($items[$State.Index].kind -eq 'agent') { $verb = 'Start' }
                    elseif ($item.state -eq 'live' -and $item.backend -eq 'herdr') { $verb = 'Attach to' }
                    if ($verb -ne 'Start' -or $item.installed) { ,@("$verb $(Get-SwAgentLabel $item.agent)",'Enter') }
                }
            }
            { $_ -in 1,2 } { @('Select or clear component',' '),@('Change the manifest','m'),@('Change WinGet agreement','y') }
            4 { if (@(Get-SwTuiRow -State $State).Count) { ,@('Edit this setting','e') } }
            6 {
                if ($State.Agents.Count) { @('Change the agent','a'),@('Start a session','n'),@('Check the account','s'),@('Sign in','l') }
                ,@('Change the project','d')
                if ($State.Herdr) { ,@('Change where it runs','b') }
                if ($State.Index -ge 0 -and $State.Index -lt $State.Sessions.Count) {
                    $item = $State.Sessions[$State.Index]
                    if ($item.state -eq 'live' -and $item.backend -eq 'herdr') { @('Attach to this session','Enter'),@('Stop this session','x') }
                    elseif ($item.state -eq 'stopped' -and $item.canResume) { ,@('Resume this session','r') }
                }
            }
            7 {
                ,@('Ask a new question','n')
                if ($State.Ask.Answer -and !$State.Ask.Typing) { ,@('Edit the last question','e') }
                if ($State.Ask.Conversation) { ,@('Continue in Sessions','c') }
            }
        })
        if ($State.Tab -notin 1,2) { $keys += ,@('Refresh','f') }
        if ($State.Tab -in 0,3,4,5) { $keys += ,@('Filter this list','/') }
    }
    foreach ($pair in ($keys + @(@('Keyboard shortcuts','?'),@('Quit','q')))) {
        $name = @{ ' '='Space' }[$pair[1]]
        if (!$name) { $name = $pair[1] }
        $char = [char]0
        if ($pair[1].Length -eq 1) { $char = [char]$pair[1] }
        @{ kind='key'; label=$pair[0]; note="Shortcut $name"; key=$pair[1]; char=$char }
    }
    $table = Get-SwCommandSpec
    foreach ($name in $table.Keys) {
        $item = @{ kind='command'; label="shellwave $name"; note=$table[$name].usage[0][1]; usage=$table[$name].usage }
        # This one has its own page. The others need a terminal.
        if ($name -eq 'ask') { $item.kind = 'page'; $item.tab = 7 }
        $item
    }
}

function Select-SwPaletteItem {
    param($Palette)
    # Best matches first. Letters in order also match, so 'cmsg' finds commit-message.
    $filter = $Palette.Filter.Trim()
    if (!$filter) { return $Palette.Items }
    $groups = @(@(),@(),@())
    $loose = ($filter.ToCharArray() | ForEach-Object { [regex]::Escape([string]$_) }) -join '.*'
    foreach ($item in $Palette.Items) {
        $name = $item.label -replace '^shellwave ',''
        if ($name.StartsWith($filter,[StringComparison]::OrdinalIgnoreCase)) { $groups[0] += $item }
        elseif ("$($item.label) $($item.note)".IndexOf($filter,[StringComparison]::OrdinalIgnoreCase) -ge 0) { $groups[1] += $item }
        elseif ($name -match $loose) { $groups[2] += $item }
    }
    return @($groups[0]) + @($groups[1]) + @($groups[2])
}

function Format-SwPaletteView {
    param($State, $Capabilities, [int]$Width, [int]$Room)
    $row = @{ Capabilities=$Capabilities; Width=$Width }
    $palette = $State.Palette
    $body = [Collections.Generic.List[string]]::new()
    if ($palette.Detail) {
        $body.Add((Format-SwTuiTitle -Title $palette.Detail.label -Note 'Runs in a terminal' @row))
        $body.Add('')
        foreach ($line in $palette.Detail.usage) {
            foreach ($part in @(Split-SwTextLine -Text $line[1] -Width $Width)) { $body.Add((Format-SwText -Text $part -Token text -Capabilities $Capabilities)) }
            $body.Add('')
            foreach ($part in @(Split-SwTextLine -Text "shellwave $($line[0])" -Width ($Width - 2))) {
                $body.Add('  ' + (Format-SwText -Text $part -Token accent -Capabilities $Capabilities))
            }
            $body.Add('')
        }
        $body.Add((Format-SwText -Text 'Nothing was started. Select the text to copy it, then use it in a terminal.' -Token dim -Capabilities $Capabilities -Limit $Width))
        return @{ Body=$body; Hints=@('Esc','Back') }
    }
    $found = @(Select-SwPaletteItem -Palette $palette)
    $note = 'No matches'
    if ($found.Count) { $note = "$($palette.Index + 1) of $($found.Count)" }
    $body.Add((Format-SwTuiTitle -Title Commands -Note $note @row))
    $body.Add('')
    $body.Add((Format-SwInputLine -Text $palette.Filter -Cursor $palette.Filter.Length -Hint 'Type to filter' @row))
    $body.Add('')
    $count = [Math]::Max(1,$Room - $body.Count)
    $first = [Math]::Max(0,$palette.Index - $count + 1)
    for ($i = $first; $i -lt [Math]::Min($found.Count,$first + $count); $i++) {
        $chosen = $i -eq $palette.Index
        $mark,$main,$quiet = ' ','','dim'
        if ($chosen) { $mark,$main,$quiet = (Get-SwGlyph pointer $Capabilities),'text','text' }
        $body.Add((Format-SwRow @row -Selected:$chosen -Cells @(@($mark,2,'heading'),@($found[$i].label,27,$main),@($found[$i].note,0,$quiet))))
    }
    $hints = @('Up/Down','Select','Esc','Close')
    if ($found.Count) {
        $verb = @{ page='Open'; key='Run'; command='Show' }[$found[$palette.Index].kind]
        $hints = @('Enter',$verb) + $hints
    }
    return @{ Body=$body; Hints=$hints }
}

function Format-SwHelpView {
    param($Capabilities, [int]$Width, [int]$Room)
    $body = [Collections.Generic.List[string]]::new()
    $body.Add((Format-SwText -Text 'Keyboard shortcuts' -Token heading -Capabilities $Capabilities))
    if ($Room -ge 17) { $body.Add('') }
    $left = @('Everywhere','', '1-8','Open a page', 'Tab, arrows','Next or previous page', ': or Ctrl+P','Find pages and commands',
        'j k, arrows','Move the selection', 'Enter','Open or run', '/','Filter a list', 'f','Refresh', 'q, Esc','Quit',
        'Install and Update','', 'Space','Select a component', 'Enter','Install or update now', 'm','Manifest path', 'y','Accept WinGet terms')
    $right = @('Ask','', 'Enter','Send the question', 'Up, Down','Change agent or scroll', 'Esc','Stop answer or typing', 'n, e, c','New, edit, continue',
        'Sessions','', 'a, d, b','Agent, project, place', 's, l','Check account, sign in', 'n','Start a session', 'Enter','Attach', 'r, x','Resume, stop', '','',
        'Config','', 'e','Edit the setting')
    $half = [int][Math]::Floor($Width / 2)
    for ($i = 0; $i -lt $left.Count; $i += 2) {
        $line = ''
        foreach ($side in $left,$right) {
            if ($i -ge $side.Count) { continue }
            $cells = @(,@($side[$i],0,'tide'))
            if ($side[$i + 1]) { $cells = @(@($side[$i],13,'accent'),@($side[$i + 1],0,'')) }
            $line += Format-SwRow -Cells $cells -Width $half -Capabilities $Capabilities -Fill
        }
        $body.Add($line)
    }
    return @{ Body=$body; Hints=@('Any key','Close') }
}

function Format-SwEditView {
    param($State, $Context, [int]$Width)
    $caps = $Context.Capabilities
    $title = 'Filter this list'
    $note = 'Leave blank to show everything.'
    if ($State.Edit -eq 'Project') { $title = 'Choose a project'; $note = 'Enter the full path of an existing local folder.' }
    elseif ($State.Edit -eq 'Manifest') { $title = 'Choose a manifest'; $note = 'Enter a path. Leave blank to use the default.' }
    elseif ($State.Edit -eq 'Config') {
        $title = "Set $($State.Setting)"
        $choices = switch ($State.Setting) {
            provider { 'auto, winget, direct' }
            logLevel { 'debug, info, warn, error' }
            default { 'true, false' }
        }
        $note = "$($Context.Options.Scope) setting. Choose $choices."
    }
    $text = Format-SwTuiPath -Path $State.Buffer -Width ($Width - 4) -Capabilities $caps
    $body = [Collections.Generic.List[string]]::new()
    $body.Add((Format-SwText -Text $title -Token heading -Capabilities $caps))
    $body.Add('')
    $body.Add((Format-SwRow -Width $Width -Capabilities $caps -Selected -Cells @(
        @((Get-SwGlyph pointer $caps),2,'heading'),@("${text}_",0,'text'))))
    $body.Add('')
    $body.Add((Format-SwText -Text $note -Token dim -Capabilities $caps -Limit $Width))
    return @{ Body=$body; Hints=@('Enter','Save','Esc','Cancel') }
}

function Format-SwTuiFrame {
    param($State,$Context,[int]$Width,[int]$Height)
    $caps = $Context.Capabilities
    $screen = [string[]]::new([Math]::Max(1,$Height))
    if ($Width -lt 80 -or $Height -lt 24) {
        $screen[0] = Format-SwText 'Resize to at least 80x24. Press q to quit.' warn $caps -Limit ([Math]::Max(0,$Width - 1))
        return $screen -join [Environment]::NewLine
    }
    $limit = Get-SwTuiWidth -Width $Width
    $margin = ' ' * [Math]::Floor(($Width - $limit) / 2)
    $room = $Height - 8
    $exact = $State.Help -or $State.Edit -or $State.Palette
    if ($State.Help) { $view = Format-SwHelpView -Capabilities $caps -Width $limit -Room $room }
    elseif ($State.Palette) { $view = Format-SwPaletteView -State $State -Capabilities $caps -Width $limit -Room $room }
    elseif ($State.Edit) { $view = Format-SwEditView -State $State -Context $Context -Width $limit }
    elseif ($State.Tab -eq 0) {
        $view = Format-SwHomeView -State $State -Capabilities $caps -Width $limit -Room ($room - 1) -Quiet:([bool]$Context.Options.Quiet)
    } elseif ($State.Tab -eq 6) { $view = Format-SwSessionView -State $State -Capabilities $caps -Width $limit -Room ($room - 2) }
    elseif ($State.Tab -eq 7) { $view = Format-SwAskView -State $State -Capabilities $caps -Width $limit -Room $room }
    elseif ($State.Tab -in 1,2) { $view = Format-SwPackageView -State $State -Context $Context -Width $limit }
    else { $view = Format-SwListView -State $State -Context $Context -Width $limit -Room $room }

    $nav = @(Format-SwTuiTab -State $State -Capabilities $caps -Width $limit)
    $screen[1] = $margin + $nav[0]
    $screen[2] = $margin + $nav[1]
    for ($i = 0; $i -lt [Math]::Min($view.Body.Count,$room); $i++) { $screen[4 + $i] = $margin + $view.Body[$i] }

    # The two rows above the footer hold detail, progress, results and questions.
    $hints = $view.Hints
    # Letters are text while a question is typed, so ? and q are not offered.
    $typing = !$exact -and (Test-SwTuiTyping -State $State)
    if ($view.Detail) { $screen[$Height - 5] = $margin + $view.Detail }
    if ($State.Busy) {
        $message = $State.Message
        if ($State.Ask.Running) {
            $name = Get-SwAgentLabel $State.Ask.Agent
            $message = "Asking $name, $($State.Ask.Seconds) s"
            if ($State.Ask.Stop -or $State.CloseAfterWork) { $message = "Stopping $name" }
        }
        $progressCaps = $caps.PSObject.Copy()
        $progressCaps.width = $limit
        $waiting = $State.Tab -notin 1,2 -and $State.Percent -eq 0
        $screen[$Height - 4] = $margin + (Format-SwProgress $progressCaps $message $State.Percent $State.Tick -Indeterminate:$waiting)
        # Keys that still work during a quick read keep their own hints.
        if (!$exact -and !$typing -and !$State.Ask.Running) { $hints = @('?','Help','q','Quit when finished') }
        elseif ($State.Help) {
            $quit = if ($State.Ask.Running) { 'Stop and quit' } else { 'Quit when finished' }
            $hints = @('?','Close','q',$quit)
        }
        if ($State.CloseAfterWork) { $hints = @('Quitting','when this command finishes') }
        elseif ($null -ne $State.NextTab) {
            $hints = @('Next',$State.Tabs[$State.NextTab],'Esc','Stay here')
            if (!$typing) { $hints += 'q','Quit when finished' }
            elseif ($State.Tab -ne 7) {
                # The question can be typed before its page opens. Show it here meanwhile.
                $screen[$Height - 5] = $margin + (Format-SwInputLine -Text $State.Ask.Text -Cursor $State.Ask.Cursor -Hint 'Type a question about this project' -Capabilities $caps -Width $limit)
            }
        }
        $exact = $true
    } elseif ($State.Confirm -and !$exact) {
        $ask = Get-SwConfirmText -State $State
        $screen[$Height - 5] = $margin + (Format-SwText $ask.Question heading $caps -Limit $limit)
        $screen[$Height - 4] = $margin + (Format-SwText $ask.Note $ask.Tone $caps -Limit $limit)
        $hints = @('y',$ask.Verb,'Any other key','Cancel')
        $exact = $true
    } elseif (!$exact) {
        $message = $State.Message
        $tone = $State.Tone
        if (!$message -and $State.Tab -eq 0) { $message = Get-SwTuiNotice -State $State; $tone = 'warn' }
        if ($message) {
            $mark = if ($tone -eq 'warn') { 'warn' } else { 'info' }
            $screen[$Height - 4] = $margin + (Format-SwRow -Width $limit -Capabilities $caps -Cells @(
                @((Get-SwGlyph $mark $caps),2,$tone),@($message,0,$tone)))
        }
    }
    $screen[$Height - 3] = $margin + (Format-SwText ((Get-SwGlyph line $caps) * $limit) line $caps)
    $screen[$Height - 2] = $margin + (Format-SwTuiFooter -Hints $hints -Version $State.Version -Capabilities $caps -Width $limit -Exact:($exact -or $typing))
    return $screen -join [Environment]::NewLine
}
