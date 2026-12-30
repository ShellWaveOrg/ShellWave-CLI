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
        if (!$State.Filter) { @{ kind='session'; value=$entry }; continue }
        $text = "$(Get-SwAgentLabel $entry.agent) $($entry.cwd) $($entry.name) $($entry.note) $($entry.id) $((Get-SwSessionLook $entry).label)"
        if ($text.IndexOf($State.Filter,[StringComparison]::OrdinalIgnoreCase) -ge 0) { @{ kind='session'; value=$entry } }
    }
}

function Get-SwTuiNotice {
    param($State)
    # The one thing on the dashboard that most needs attention. The Sessions
    # card names blocked sessions in its own title line.
    if ($State.SessionError) { return $State.SessionError }
    foreach ($item in $State.Components) {
        if ($item.installed -and !$item.healthy) {
            return "$((Get-SwComponentLook $item).name) needs attention. $(([string]$item.detail).TrimEnd('.')). Press 4 to run Doctor."
        }
    }
    if ($State.Agents.Count -and !@($State.Agents | Where-Object { $_.installed }).Count) {
        return 'No coding agent found. Press Enter to see how to install one.'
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

function Format-SwAgentCell {
    param($Agent, [bool]$Chosen, [int]$Width, $Capabilities)
    $mark = ' '
    $tone = ''
    if (!$Agent.installed) { $tone = 'dim' }
    if ($Chosen) { $mark = Get-SwGlyph pointer $Capabilities; $tone = 'text' }
    $glyph,$dot,$status = 'inactive','dim','Not installed'
    if ($Agent.installed) { $glyph,$dot,$status = 'active','ok','Installed' }
    $label = [Math]::Max(12,[Math]::Min(17,$Width - 21))
    return Format-SwCardRow -Width $Width -Capabilities $Capabilities -Selected:$Chosen -Cells @(
        @($mark,2,'heading'),@((Get-SwGlyph $glyph $Capabilities),2,$dot),
        @((Get-SwAgentLabel $Agent.agent),$label,$tone),@($status,0,'dim'))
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
    $project = if ($Session.name) { $Session.name } else { Get-SwProjectLabel $Session.cwd }
    $rest = 31
    if ($Backend) { $rest = 44 }
    $cells = @(@($mark,2,'heading'),@((Get-SwGlyph $look.glyph $Capabilities),2,$look.token),
        @((Get-SwAgentLabel $Session.agent),13,$tone),@($project,($Width - $rest),$quiet))
    if ($Backend) { $cells += @($look.label,13,$look.token),@($where,0,'dim') }
    else { $cells += ,@($look.label,0,$look.token) }
    return Format-SwCardRow -Width $Width -Capabilities $Capabilities -Selected:$Chosen -Cells $cells
}

function Format-SwHomeView {
    param($State, $Capabilities, [int]$Width, [int]$Room, [switch]$Quiet)
    $body = [Collections.Generic.List[string]]::new()
    $wide = $Width -ge 92 -and $Room -ge 19
    $art = $Capabilities.PSObject.Copy()
    $art.width = $Width
    if ($wide) {
        if (!$Quiet) {
            foreach ($line in ((Get-SwBanner -Capabilities $art -Elapsed $State.Swim) -split '\r?\n')) { $body.Add($line) }
            $body.Add('')
        }
        foreach ($line in Format-SwWorkspaceCard -State $State -Width $Width -Capabilities $Capabilities -Strip) { $body.Add($line) }
    } elseif ($Quiet -or $Capabilities.glyphs -eq 'ascii') {
        foreach ($line in Format-SwWorkspaceCard -State $State -Width $Width -Capabilities $Capabilities) { $body.Add($line) }
    } else {
        # No room for the name. The nautilus keeps its size beside the card.
        $size = 22
        $lines = @((Get-SwBanner -Capabilities $art -Elapsed $State.Swim -Alone) -split '\r?\n')
        $card = @(Format-SwWorkspaceCard -State $State -Width ($Width - $size) -Capabilities $Capabilities)
        for ($i = 0; $i -lt $card.Count; $i++) {
            $line = if ($i -lt $lines.Count) { $lines[$i] } else { '' }
            $body.Add($line + (' ' * ($size - (Get-SwLineWidth -Line $line))) + $card[$i])
        }
    }
    $body.Add('')

    $gap = if ($Width -ge 92) { 2 } else { 1 }
    $left = [Math]::Max(33,[int][Math]::Floor($Width * 0.4))
    $right = $Width - $left - $gap
    $items = @(Get-SwTuiItem -State $State)
    $installed = @($State.Agents | Where-Object { $_.installed }).Count
    $checking = "Checking$(Get-SwGlyph more $Capabilities)"
    $agentNote = @()
    $sessionNote = @()
    if ($State.Agents.Count) { $agentNote = @("$installed installed",'dim') }
    if ($State.SessionsReady) { $sessionNote = @(Get-SwSessionStatus -Sessions $State.Sessions -Capabilities $Capabilities) }
    if ($State.Filter) { $agentNote = @('Filtered','dim'); $sessionNote = @("Filter: $($State.Filter)",'dim') }

    $agentRows = @()
    $sessionRows = [Collections.Generic.List[object]]::new()
    $selectedRow = 0
    $footer = @()
    for ($i = 0; $i -lt $items.Count; $i++) {
        $chosen = $i -eq $State.Index
        if ($items[$i].kind -eq 'agent') {
            $agentRows += Format-SwAgentCell -Agent $items[$i].value -Chosen $chosen -Width $left -Capabilities $Capabilities
        } else {
            if ($chosen) {
                $selectedRow = $sessionRows.Count
                $footer = @((Format-SwTuiPath -Path $items[$i].value.cwd -Width ($right - 28) -Capabilities $Capabilities),'dim')
            }
            $sessionRows.Add($items[$i].value)
        }
    }
    if (!$agentRows.Count) {
        $text = 'Agent list unavailable.'
        if ($State.Filter) { $text = 'No matching agents.' } elseif ($State.Busy) { $text = $checking }
        $agentRows = @(Format-SwNoteRow -Text $text -Width $left -Capabilities $Capabilities)
    }
    $hasSessions = $sessionRows.Count -gt 0
    if (!$hasSessions) {
        $notes = @('No active sessions.')
        if ($State.Filter) { $notes = @('No matching sessions.') }
        elseif (!$State.SessionsReady) {
            $notes = @('Session list unavailable.')
            if ($State.Busy -and !$State.SessionError) { $notes = @($checking) }
        }
        $sessionRows = @(foreach ($note in $notes) { Format-SwNoteRow -Text $note -Width $right -Capabilities $Capabilities })
        if ($State.SessionsReady -and !$State.Filter -and $State.Index -lt $items.Count) {
            # An empty list says what the keys do for the selected agent.
            $agent = $items[$State.Index].value
            $name = Get-SwAgentLabel $agent.agent
            $keys = @(,@('Enter',$(if ($agent.installed) { "Start $name here" } else { "How to get $name" })))
            $keys += ,@('w','Guided setup')
            if (Get-SwAskAgent -State $State) { $keys += ,@('8','Ask about this folder') }
            $sessionRows += Format-SwNoteRow -Text '' -Width $right -Capabilities $Capabilities
            $sessionRows += foreach ($key in $keys) { Format-SwCardRow -Width $right -Capabilities $Capabilities -Cells @(@('',2,''),@($key[0],7,'accent'),@($key[1],0,'dim')) }
        }
    }
    $space = [Math]::Max(3,$Room - $body.Count)
    $most = [Math]::Max(6,[Math]::Max($agentRows.Count,$sessionRows.Count))
    $air = $space -ge 10
    $high = [Math]::Min($space,$most + $(if ($air) { 4 } else { 2 }))
    $count = $high - $(if ($air) { 4 } else { 2 })
    # Keep the selection in view and report what is hidden.
    $first = [Math]::Max(0,[Math]::Min($selectedRow - $count + 1,$sessionRows.Count - $count))
    $more = @()
    if ($sessionRows.Count -gt $count) {
        $more = @("$($sessionRows.Count - $count) more in Sessions",'dim')
        $sessionRows = $sessionRows[$first..($first + $count - 1)]
    }
    if ($hasSessions) {
        $sessionRows = @(for ($i = 0; $i -lt $sessionRows.Count; $i++) {
            Format-SwSessionCell -Session $sessionRows[$i] -Chosen ($footer.Count -gt 0 -and ($first + $i) -eq $selectedRow) -Width $right -Capabilities $Capabilities
        })
    }
    if ($agentRows.Count -gt $count) { $agentRows = $agentRows[0..($count - 1)] }
    $card = @{ Capabilities=$Capabilities; Height=$high; Air=$air }
    $a = @(Format-SwCard @card -Width $left -Title @('Coding agents','heading') -Status $agentNote -Rows $agentRows)
    $b = @(Format-SwCard @card -Width $right -Title @('Sessions','heading') -Status $sessionNote -Rows $sessionRows -Footer $footer -FooterStatus $more)
    for ($i = 0; $i -lt $high; $i++) { $body.Add($a[$i] + (' ' * $gap) + $b[$i]) }

    $hints = @()
    $setupLabel = 'Setup'
    if ($State.Index -lt $items.Count) {
        $item = $items[$State.Index].value
        if ($items[$State.Index].kind -eq 'agent') {
            if ($item.installed) { $hints += 'Enter','Start' }
            else { $hints += 'Enter','Setup'; $setupLabel = 'Agents' }
        }
        elseif ($item.state -eq 'live' -and $item.backend -eq 'herdr') { $hints += 'Enter','Attach' }
        else { $hints += 'Enter','Open' }
    }
    return @{ Body=$body; Hints=($hints + @('w',$setupLabel,'t','Teams','f','Refresh',':','Commands','/','Filter','Tab','Pages')) }
}

function Format-SwSettingRow {
    param([string]$Name, [string]$Value, [string]$Token, [string[]]$Keys, $Capabilities, [int]$Width)
    # A label, its value and the keys that change it, always in the same columns.
    $cells = @(@('',2,''),@($Name,12,'dim'),@($Value,($Width - 40),$Token))
    for ($i = 0; $i -lt $Keys.Count; $i += 2) {
        $cells += @($Keys[$i],2,'accent'),@($Keys[$i + 1],($Keys[$i + 1].Length + 3),'dim')
    }
    return Format-SwCardRow -Cells $cells -Width $Width -Capabilities $Capabilities
}

function Format-SwSessionView {
    param($State, $Capabilities, [int]$Width, [int]$Room)
    $row = @{ Capabilities=$Capabilities; Width=$Width }
    $checking = "Checking$(Get-SwGlyph more $Capabilities)"
    $body = [Collections.Generic.List[string]]::new()
    $note = @()
    if ($State.Agents.Count) { $note = @($(if ($State.Herdr) { 'Herdr installed' } else { 'Herdr not installed' }),'dim') }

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
    $path = Format-SwTuiPath -Path $State.Project -Width ($Width - 41) -Capabilities $Capabilities
    $backend = $checking
    $keys = @()
    if ($State.Backend -eq 'herdr') { $backend = 'Herdr, runs on after detaching' }
    elseif ($State.Backend) { $backend = 'This console, until you exit' }
    if ($State.Herdr) { $keys = @('b','change') }
    $sign = 'dim'
    if ($account -eq 'Signed in') { $sign = 'ok'; $account = "$(Get-SwGlyph ok $Capabilities) $account" }
    elseif ($account -eq 'Signed out') { $sign = 'warn'; $account = "$(Get-SwGlyph warn $Capabilities) $account" }
    $form = @(
        Format-SwSettingRow -Name Agent -Value $label -Token $tone -Keys a,change @row
        Format-SwSettingRow -Name Project -Value $path -Keys d,change @row
        Format-SwSettingRow -Name 'Run in' -Value $backend -Keys $keys @row
        Format-SwSettingRow -Name Account -Value $account -Token $sign -Keys s,check,l,'sign in' @row
    )
    foreach ($line in Format-SwCard @row -Title @('New session','heading') -Status $note -Rows $form) { $body.Add($line) }
    if ($Room -ge 20) { $body.Add('') }

    # Count headings before formatting, then style only the visible rows.
    $lines = @()
    $active = $recent = 0
    foreach ($entry in $State.Sessions) {
        if ($entry.state -eq 'live') { $active++ }
        elseif ($entry.state -eq 'stopped') { $recent++ }
    }
    $unverified = $State.Sessions.Count - $active - $recent
    if (!$active) {
        $text = 'No active sessions. Press n to start one.'
        if (!$State.SessionsReady) {
            $text = 'Session list unavailable. Press f to try again.'
            if ($State.Busy) { $text = $checking }
        }
        $lines += Format-SwNoteRow -Text $text @row
    } else { $lines += Format-SwNoteRow -Text Active -Token tide @row }
    $capacity = [Math]::Max(1,$Room - $body.Count - 2)
    $groups = [int]($unverified -gt 0) + [int]($recent -gt 0)
    $space = 1 + $State.Sessions.Count + 2 * $groups -le $capacity
    $selectedLine = 1 + $State.Index
    if ($unverified -and $State.Index -ge $active) { $selectedLine += 1 + [int]$space }
    if ($recent -and $State.Index -ge ($active + $unverified)) { $selectedLine += 1 + [int]$space }
    $first = [Math]::Max(0,$selectedLine - $capacity + 1)
    if ($first) { $lines = @() }
    $offset = 1
    foreach ($group in @('Active',$active),@('Unverified',$unverified),@('Recent',$recent)) {
        if (!$group[1]) { continue }
        if ($group[0] -ne 'Active') {
            if ($space) { $lines += ''; $offset++ }
            if ($offset -ge $first) { $lines += Format-SwNoteRow -Text $group[0] -Token tide @row }
            $offset++
        }
        $start = switch ($group[0]) { Active { 0 } Unverified { $active } Recent { $active + $unverified } }
        $end = [Math]::Min($group[1],$first + $capacity - $offset)
        for ($j = [Math]::Max(0,$first - $offset); $j -lt $end; $j++) {
            $i = $start + $j
            $lines += Format-SwSessionCell -Session $State.Sessions[$i] -Chosen ($i -eq $State.Index) -Backend @row
        }
        $offset += $group[1]
        if ($offset -ge $first + $capacity) { break }
    }
    $selectedLine -= $first
    $status = @()
    if ($State.SessionsReady) { $status = @(Get-SwSessionStatus -Sessions $State.Sessions -Capabilities $Capabilities -Recent) }
    $footer = @()
    $id = @()
    $view = @{ Body=$body; Hints=@('n','New') }
    if ($State.Index -ge 0 -and $State.Index -lt $State.Sessions.Count) {
        $item = $State.Sessions[$State.Index]
        $footer = @((Format-SwTuiPath -Path $item.cwd -Width ($Width - 28) -Capabilities $Capabilities),'dim')
        $id = @("id $($item.id)",'dim')
        if ($item.state -eq 'live' -and $item.backend -eq 'herdr') { $view.Hints += 'Enter','Attach','x','Stop' }
        elseif ($item.state -eq 'stopped' -and $item.canResume) { $view.Hints += 'r','Resume' }
    }
    foreach ($line in Format-SwListCard @row -Title @('Sessions','heading') -Status $status -Rows $lines -Index $selectedLine -Room ($Room - $body.Count) `
        -Footer $footer -FooterStatus $id) { $body.Add($line) }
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
    param($State, $Context, [int]$Width, [int]$Room)
    $caps = $Context.Capabilities
    $row = @{ Capabilities=$caps; Width=$Width }
    $verb = $State.Tabs[$State.Tab]
    $body = [Collections.Generic.List[string]]::new()
    $picked = @($State.Selected | Where-Object { $_ }).Count
    $about = @('The ShellWave app for this account','Background service, needs admin')
    $rows = @(foreach ($i in 0,1) {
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
        Format-SwCardRow -Selected:$chosen @row -Cells @(
            @($mark,2,'heading'),@((Get-SwGlyph $box $caps),4,$check),@(@('Desktop','Connect')[$i],10,$tone),
            @($about[$i],($Width - 37),$quiet),@($status,0,'dim'))
    })
    $note = @("$picked selected",$(if ($picked) { 'ok' } else { 'dim' }))
    foreach ($line in Format-SwCard @row -Title @("$verb components",'heading') -Status $note -Rows $rows -Air) { $body.Add($line) }
    $body.Add('')
    $path = 'Default'
    if ($State.Manifest) { $path = Format-SwTuiPath -Path $State.Manifest -Width ($Width - 41) -Capabilities $caps }
    $agreed = if ($State.Yes) { 'WinGet terms accepted' } else { 'WinGet terms not accepted yet' }
    $rows = @(
        Format-SwSettingRow -Name Manifest -Value $path -Keys m,change @row
        Format-SwSettingRow -Name Agreements -Value $agreed -Keys y,change @row
        if ($Context.Options.WhatIf) { Format-SwSettingRow -Name Preview -Value 'On, nothing will be changed' -Token accent @row }
    )
    foreach ($line in Format-SwCard @row -Title @('Options','heading') -Rows $rows) { $body.Add($line) }
    if ($State.Lines.Count) {
        $body.Add('')
        $rows = @(foreach ($line in $State.Lines) { Format-SwNoteRow -Text $line -Token '' @row })
        foreach ($line in Format-SwListCard @row -Title @('Results','heading') -Rows $rows -Room ($Room - $body.Count)) { $body.Add($line) }
    }
    return @{ Body=$body; Hints=@('Space','Select','Enter',$verb,':','Commands','Tab','Pages') }
}

function Format-SwListView {
    param($State, $Context, [int]$Width, [int]$Room)
    $caps = $Context.Capabilities
    $row = @{ Capabilities=$caps; Width=$Width }
    $rows = @(Get-SwTuiRow $State)
    $config = $State.Tab -eq 4
    $title = if ($config) { 'Settings' } else { 'Recent activity' }
    $status = @()
    if ($State.Filter) { $status = @("Filter: $($State.Filter)",'dim') }
    elseif ($config) { $status = @('Used from the next start','dim') }
    elseif ($rows.Count) { $status = @('Newest first, times in UTC','dim') }
    $lines = @(for ($i = 0; $i -lt $rows.Count; $i++) {
        $chosen = $i -eq $State.Index
        $mark,$main,$quiet = ' ','','dim'
        if ($chosen) { $mark,$main,$quiet = (Get-SwGlyph pointer $caps),'text','text' }
        $line = [string]$rows[$i]
        $cells = @(,@($mark,2,'heading'))
        if ($config -and $line -match '^(\S+)\s+(.*)$') {
            $name = $Matches[1]
            $value = $Matches[2]
            if ($value -in 'True','False') { $value = @{ True='On'; False='Off' }[$value] }
            $cells += @($name,16,$main),@($value,16,'accent'),@((Get-SwSettingText $name),0,$quiet)
        } elseif ($config) { $cells += ,@($line,0,$main) }
        else {
            $view = Get-SwLogView -Line $line
            $cells += ,@((Get-SwGlyph $view.glyph $caps),2,$view.token)
            if ($view.time) { $cells += @($view.time,21,$quiet),@($view.name,18,$main),@($view.words,0,$quiet) }
            else { $cells += ,@($view.name,0,$main) }
        }
        Format-SwCardRow -Cells $cells -Selected:$chosen @row
    })
    if (!$rows.Count) {
        $text = 'Nothing here yet.'
        if ($State.Filter) { $text = 'No matches. Press / and clear the filter.' }
        elseif ($State.Busy) { $text = "Reading$(Get-SwGlyph more $caps)" }
        $lines = @(Format-SwNoteRow -Text $text @row)
    }
    $body = [Collections.Generic.List[string]]::new()
    foreach ($line in Format-SwListCard -Title @($title,'heading') -Status $status -Rows $lines -Index $State.Index -Room $Room @row) { $body.Add($line) }
    $hints = @(':','Commands','f','Refresh','/','Filter','Tab','Pages')
    if ($config) { $hints = @('e','Edit') + $hints }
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
    param([AllowEmptyString()][string]$Text,[int]$Width,[switch]$Whole)
    # Turn an answer into rows of @(indent, text, token). Code starts in the first
    # column and keeps its fences, so a selection copies as it was written. Whole
    # leaves long code lines alone for output that the terminal can reflow. The
    # last result is kept, because scrolling asks for the same rows on every key.
    if ($script:SwAnswerRows -and $script:SwAnswerRows.width -eq $Width -and $script:SwAnswerRows.whole -eq $Whole -and
        $script:SwAnswerRows.text -ceq $Text) {
        return $script:SwAnswerRows.rows
    }
    $rows = [Collections.Generic.List[object]]::new()
    # The pattern that ends the open code block, or nothing outside one.
    $code = ''
    foreach ($line in $Text.Split("`n")) {
        $original = $line
        $line = (ConvertTo-SwPlainText -Text $line.Replace("`t",'    ')).TrimEnd()
        if ($code) { if ($line -match $code) { $code = ''; $rows.Add(@('',(Limit-SwText -Text $line -Limit $Width),'line')); continue } }
        elseif ($line -match '^( *)(`{3,})[^`]*$' -or $line -match '^( {0,3})(~{3,}) *[\w+#.-]*$') {
            # Quoted code can hold shorter fences and rows of ~~~ that mark an
            # error. Only the same character, as long and no deeper, ends a block.
            $code = '^ {0,' + ($Matches[1].Length + 3) + '}' + $Matches[2][0] + '{' + $Matches[2].Length + ',}$'
            $rows.Add(@('',(Limit-SwText -Text $line -Limit $Width),'line'))
            continue
        }
        $indent = 0
        $token = ''
        $mark = ''
        if ($code) {
            $token = 'accent'
            if ($Whole) {
                $clean = foreach ($part in $original.Split("`t")) { ConvertTo-SwPlainText -Text $part }
                $rows.Add(@('',($clean -join "`t"),$token))
                continue
            }
        } else {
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
    $script:SwAnswerRows = @{ text=$Text; width=$Width; whole=$Whole; rows=$rows.ToArray() }
    return $script:SwAnswerRows.rows
}

function Get-SwAnswerRoom {
    param([int]$Height)
    # Rows left for the answer below the question card and between its two edges.
    $room = Get-SwTuiRoom -Height $Height
    if ($room -ge 20) { return $room - 8 }
    return [Math]::Max(1,$room - 6)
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
    param($State, $Capabilities, [int]$Width, [int]$Room, [int]$Height)
    $row = @{ Capabilities=$Capabilities; Width=$Width }
    $ask = $State.Ask
    $body = [Collections.Generic.List[string]]::new()
    if ($ask.Answer -and !$ask.Typing) {
        $folder = Format-SwTuiPath -Path $ask.Folder -Width ($Width - 20) -Capabilities $Capabilities
        $question = Format-SwNoteRow -Text $ask.Question -Token text @row
        foreach ($line in Format-SwCard @row -Title @('Ask','heading') -Status @($folder,'dim') -Rows $question) { $body.Add($line) }
        $body.Add('')
        $lines = @(Get-SwAnswerLine -Text $ask.Answer -Width $Width)
        $count = Get-SwAnswerRoom -Height $Height
        $first = [Math]::Max(0,[Math]::Min($ask.Offset,$lines.Count - $count))
        $last = [Math]::Min($lines.Count,$first + $count)
        $place = 'Read only'
        $scroll = $lines.Count -gt $count
        if ($scroll) { $place = "Lines $($first + 1)-$last of $($lines.Count)" }
        # A short answer leaves room for a blank row at both ends in any window.
        $air = $Room -ge 20 -or $lines.Count + 2 -le $count
        $body.Add((Format-SwEdge -Place top -Left @((Get-SwAgentLabel $ask.AnswerAgent),'heading') -Right @($place,'dim') @row))
        if ($air) { $body.Add('') }
        for ($i = $first; $i -lt $last; $i++) {
            $body.Add((Format-SwRow @row -Cells @(,@(($lines[$i][0] + $lines[$i][1]),0,$lines[$i][2]))))
        }
        if ($air) { $body.Add('') }
        $end = Get-SwRunPart -Outcome $ask.Run -Capabilities $Capabilities
        $body.Add((Format-SwEdge -Place bottom -Left $end.Left -Right $end.Right @row))
        $hints = @('n','Ask again')
        if ($ask.Conversation) { $hints += 'c','Continue' }
        $hints += 'e','Edit','y','Copy'
        if ($scroll) { $hints += 'Up/Down','Scroll' }
        return @{ Body=$body; Hints=($hints + @(':','Commands','Tab','Pages')) }
    }

    $hint = 'Type a question about this project'
    if ($ask.Typing -and !$ask.Running) {
        $rows = @(Format-SwInputLine -Text $ask.Text -Cursor $ask.Cursor -Hint $hint -Width ($Width - 2) -Capabilities $Capabilities)
    } elseif ($ask.Text) { $rows = @(Format-SwNoteRow -Text $ask.Text -Token text @row) }
    else { $rows = @(Format-SwNoteRow -Text $hint @row) }
    $note = @()
    if ($ask.Notice) { $note = @(@("$(Get-SwGlyph warn $Capabilities) ",'warn'),@($ask.Notice,'warn')) }
    $path = Format-SwTuiPath -Path $State.Project -Width ($Width - 20) -Capabilities $Capabilities
    foreach ($line in Format-SwCard @row -Title @('Ask','heading') -Status @($path,'dim') -Rows $rows -Footer $note) { $body.Add($line) }
    $body.Add('')

    $chosen = Get-SwAskAgent -State $State
    $choices = @(Get-SwAskChoice -State $State)
    $rows = @(foreach ($agent in $choices) { Format-SwAgentCell -Agent $agent -Chosen ($agent.agent -eq $chosen) @row })
    if (!$choices.Count) {
        $text = 'Agent list unavailable. Press Enter to try again.'
        if ($State.Busy) { $text = "Checking$(Get-SwGlyph more $Capabilities)" }
        $rows = @(Format-SwNoteRow -Text $text @row)
    } elseif (!$chosen) { $rows += '',(Format-SwNoteRow -Text 'None is installed. Install one, then press Enter to check again.' @row) }
    $air = $Room -ge 20
    foreach ($line in Format-SwCard @row -Title @('Agent','heading') -Status @('Reads this project, cannot change it','dim') -Rows $rows -Air:$air) { $body.Add($line) }
    if ($ask.Problem) {
        $body.Add('')
        $rows = @(foreach ($line in @(Split-SwTextLine -Text (ConvertTo-SwPlainText -Text $ask.Problem) -Width ($Width - 6))) { Format-SwNoteRow -Text $line -Token '' @row })
        foreach ($line in Format-SwCard @row -Title @(@("$(Get-SwGlyph warn $Capabilities) ",'warn'),@('No answer','heading')) -Rows $rows) { $body.Add($line) }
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
                if ($State.Ask.Answer -and !$State.Ask.Typing) { @('Copy the answer','y'),@('Edit the last question','e') }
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
        # The command itself stays outside the card, so it copies cleanly.
        foreach ($line in $palette.Detail.usage) {
            $rows = @(foreach ($part in @(Split-SwTextLine -Text $line[1] -Width ($Width - 6))) { Format-SwNoteRow -Text $part -Token text @row })
            foreach ($part in Format-SwCard @row -Title @($palette.Detail.label,'heading') -Status @('Runs in a terminal','dim') -Rows $rows) { $body.Add($part) }
            $body.Add('')
            foreach ($part in @(Split-SwTextLine -Text "shellwave $($line[0])" -Width ($Width - 6))) {
                $body.Add('   ' + (Format-SwText -Text $part -Token accent -Capabilities $Capabilities))
            }
            $body.Add('')
        }
        $body.Add('   ' + (Format-SwText -Text 'Nothing was started. Select the text to copy it, then use it in a terminal.' -Token dim -Capabilities $Capabilities -Limit ($Width - 3)))
        return @{ Body=$body; Hints=@('Esc','Back') }
    }
    $found = @(Select-SwPaletteItem -Palette $palette)
    $note = 'No matches'
    if ($found.Count) { $note = "$($palette.Index + 1) of $($found.Count)" }
    $count = [Math]::Max(1,$Room - 4)
    $first = [Math]::Max(0,$palette.Index - $count + 1)
    $rows = @(
        Format-SwInputLine -Text $palette.Filter -Cursor $palette.Filter.Length -Hint 'Type to filter' -Width ($Width - 2) -Capabilities $Capabilities
        ''
        for ($i = $first; $i -lt [Math]::Min($found.Count,$first + $count); $i++) {
            $chosen = $i -eq $palette.Index
            $mark,$main,$quiet = ' ','','dim'
            if ($chosen) { $mark,$main,$quiet = (Get-SwGlyph pointer $Capabilities),'text','text' }
            Format-SwCardRow @row -Selected:$chosen -Cells @(@($mark,2,'heading'),@($found[$i].label,27,$main),@($found[$i].note,0,$quiet))
        }
    )
    # The card keeps its size while the list gets shorter, so nothing jumps.
    foreach ($line in Format-SwCard @row -Title @('Commands','heading') -Status @($note,'dim') -Rows $rows -Height $Room) { $body.Add($line) }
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
    $gap = if ($Width -ge 92) { 2 } else { 1 }
    $left = [int][Math]::Floor(($Width - $gap) / 2)
    $sides = @(
        @{ width=$left; cards=@(
            @('Everywhere','1-8','Open a page','Tab, arrows','Change the page',':, Ctrl+P','Find a command','j k, arrows','Move the selection',
                'Enter','Open or run','/','Filter a list','f','Refresh','q, Esc','Quit',
                'Dashboard w','Guided setup','Dashboard t','Watch teams'),
            @('Install and Update','Space','Select a component','Enter','Start the work','m','Manifest path','y','WinGet terms')) },
        @{ width=($Width - $gap - $left); cards=@(
            @('Ask','Enter','Send the question','Up, Down','Agent, or scroll','Esc','Stop','n, e, c','New, edit, continue','y','Copy the answer'),
            @('Sessions','a, d, b','Change the form','s, l','Account, sign in','n','Start a session','Enter','Attach','r, x','Resume, stop'),
            @('Config','e','Edit the setting')) })
    $space = $Room -ge 19
    $columns = @(foreach ($side in $sides) {
        $lines = @(foreach ($card in $side.cards) {
            $rows = @(for ($i = 1; $i -lt $card.Count; $i += 2) {
                Format-SwCardRow -Width $side.width -Capabilities $Capabilities -Cells @(@('',2,''),@($card[$i],13,'accent'),@($card[$i + 1],0,''))
            })
            Format-SwCard -Title @($card[0],'heading') -Rows $rows -Width $side.width -Capabilities $Capabilities
            if ($space) { '' }
        })
        ,$lines
    })
    for ($i = 0; $i -lt [Math]::Max($columns[0].Count,$columns[1].Count); $i++) {
        $line = ' ' * $left
        if ($i -lt $columns[0].Count -and $columns[0][$i]) { $line = $columns[0][$i] }
        if ($i -lt $columns[1].Count) { $line += (' ' * $gap) + $columns[1][$i] }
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
    $text = Format-SwTuiPath -Path $State.Buffer -Width ($Width - 8) -Capabilities $caps
    $row = Format-SwCardRow -Width $Width -Capabilities $caps -Selected -Cells @(@((Get-SwGlyph pointer $caps),2,'heading'),@("${text}_",0,'text'))
    $body = [Collections.Generic.List[string]]::new()
    foreach ($line in Format-SwCard -Title @($title,'heading') -Rows $row -Footer @($note,'dim') -Air -Width $Width -Capabilities $caps) { $body.Add($line) }
    return @{ Body=$body; Hints=@('Enter','Save','Esc','Cancel') }
}

function Format-SwSetupView {
    param($State,$Capabilities,[int]$Width)
    $wizard = $State.Setup
    $page = @{ Capabilities=$Capabilities; Width=$Width }
    if ($wizard.Step -eq 1) {
        $pick = 'Choose the one to use first, then press Enter.'
        if (!@($State.Agents | Where-Object { $_.installed }).Count) { $pick = 'None is installed yet. Choose one, then press Enter to see how to get it.' }
        $rows = @(foreach ($line in 'Run your coding agents from here, find their sessions again later,','and ask one or several of them about a project.','',$pick,'') {
            Format-SwNoteRow -Text $line -Token '' @page
        })
        $rows += @(for ($i = 0; $i -lt $State.Agents.Count; $i++) {
            Format-SwAgentCell -Agent $State.Agents[$i] -Chosen ($i -eq $wizard.Index) @page
        })
        $body = @(Format-SwCard -Title @('Welcome to ShellWave','heading') -Status @('1 of 2','accent') -Air -Rows $rows -Footer @('Nothing has been started or signed in','dim') @page)
        return @{ Body=$body; Hints=@('Up/Down','Agent','Enter','Next','Esc','Skip','q','Quit') }
    }
    $agent = $State.Agents[$wizard.Index]
    $title = Get-SwAgentLabel $agent.agent
    if ($State.Busy) {
        $body = @(Format-SwNoticeCard -Title @($title,'heading') -Text @('Refreshing discovery. Your selection will stay here.') @page)
        return @{ Body=$body; Hints=@('Esc','Close','q','Quit when finished') }
    }
    $hints = @()
    if ($agent.installed) {
        $access = switch ($agent.agent) {
            'opencode' { 'Choose a provider, or press s to count saved connections.' }
            'goose' { 'Choose a provider. Checking its access can use quota.' }
            'hermes' { 'Choose a model. Account status is unavailable.' }
            default { "Open $title's own sign-in, or press s to check." }
        }
        $lines = @(@('Enter',"Start $title in this folder. You confirm first."),
            @('',(Format-SwTuiPath -Path $State.Project -Width ($Width - 16) -Capabilities $Capabilities)),
            @('d','Choose another project folder.'),@('l',$access))
        $notes = @("$title can read this project and may use paid services.","Next time, run shellwave session start $($agent.agent) in a project.")
        # Herdr does not report the state of Goose.
        if (!$State.Herdr -and $agent.agent -ne 'goose') { $notes += "With Herdr, see when it needs you: $script:SwHerdrGuide" }
        $hints = @('Enter','Start','l','Sign in','d','Folder')
    } else {
        $lines = @(@('1',"Install $title for Windows from its publisher."),@('',(Get-SwAgentGuide $agent.agent)),
            @('2','Press f here to look again.'))
        $notes = @("Already installed? Set SHELLWAVE_AGENT_$($agent.agent.ToUpperInvariant()) to the full path of its .exe file and reopen your terminal.")
        $hints = @('f','Look again')
    }
    if ($agent.agent -eq 'opencode') { $notes += 'Local model? Run shellwave setup opencode loopback [PORT].' }
    $rows = @(foreach ($line in $lines) { Format-SwCardRow -Cells @(@('',2,''),@($line[0],8,'accent'),@($line[1],0,'')) @page })
    $rows += Format-SwNoteRow -Text '' @page
    foreach ($note in $notes) { foreach ($line in Split-SwTextLine -Text $note -Width ($Width - 6)) { $rows += Format-SwNoteRow -Text $line @page } }
    $body = @(Format-SwCard -Title @($title,'heading') -Status @('2 of 2','accent') -Air -Rows $rows @page)
    return @{ Body=$body; Hints=($hints + @('Backspace','Back','Esc','Close','q','Quit')) }
}

function Format-SwTuiFrame {
    param($State,$Context,[int]$Width,[int]$Height)
    $caps = $Context.Capabilities
    $screen = [string[]]::new([Math]::Max(1,$Height))
    if ($Width -lt 80 -or $Height -lt 24) {
        $screen[0] = Format-SwText 'Resize to at least 80x24. Press q to quit.' warn $caps -Limit ([Math]::Max(0,$Width - 1))
        return $screen -join [Environment]::NewLine
    }
    if ($State.TeamView) {
        $view = $State.TeamView
        $lines = @(Format-SwActivityFrame -Activity $view.Activity -Capabilities $caps -Width $Width -Height $Height -PageIndex $view.Page)
        for ($i=0; $i -lt $lines.Count; $i++) { $screen[$i] = $lines[$i] }
        return $screen -join [Environment]::NewLine
    }
    $limit = Get-SwTuiWidth -Width $Width
    $margin = ' ' * [Math]::Floor(($Width - $limit) / 2)
    # A tall window has a blank row above the tabs and below the keys.
    $room = Get-SwTuiRoom -Height $Height
    $top = ($Height - 6 - $room) / 2
    $foot = $Height - 3 - $top
    $exact = $State.Setup -or $State.Help -or $State.Edit -or $State.Palette
    if ($State.Setup) { $view = Format-SwSetupView -State $State -Capabilities $caps -Width $limit }
    elseif ($State.Help) { $view = Format-SwHelpView -Capabilities $caps -Width $limit -Room $room }
    elseif ($State.Palette) { $view = Format-SwPaletteView -State $State -Capabilities $caps -Width $limit -Room $room }
    elseif ($State.Edit) { $view = Format-SwEditView -State $State -Context $Context -Width $limit }
    elseif ($State.Tab -eq 0) {
        # Questions take one row more than messages, on this page and on Sessions.
        $view = Format-SwHomeView -State $State -Capabilities $caps -Width $limit -Room ($room - 1) -Quiet:([bool]$Context.Options.Quiet)
    } elseif ($State.Tab -eq 6) { $view = Format-SwSessionView -State $State -Capabilities $caps -Width $limit -Room ($room - 1) }
    elseif ($State.Tab -eq 7) { $view = Format-SwAskView -State $State -Capabilities $caps -Width $limit -Room $room -Height $Height }
    elseif ($State.Tab -in 1,2) { $view = Format-SwPackageView -State $State -Context $Context -Width $limit -Room $room }
    elseif ($State.Tab -eq 3) { $view = Format-SwDoctorView -State $State -Capabilities $caps -Width $limit -Room $room }
    else { $view = Format-SwListView -State $State -Context $Context -Width $limit -Room $room }

    $nav = @(Format-SwTuiTab -State $State -Capabilities $caps -Width $limit)
    $screen[$top] = $margin + $nav[0]
    $screen[$top + 1] = $margin + $nav[1]
    for ($i = 0; $i -lt [Math]::Min($view.Body.Count,$room); $i++) { $screen[$top + 3 + $i] = $margin + $view.Body[$i] }

    # The row above the footer holds progress, results and warnings. A question takes two.
    $hints = $view.Hints
    # Letters are text while a question is typed, so ? and q are not offered.
    $typing = !$exact -and (Test-SwTuiTyping -State $State)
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
        $screen[$foot] = $margin + (Format-SwProgress $progressCaps $message $State.Percent $State.Tick -Indeterminate:$waiting)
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
                $screen[$foot - 1] = $margin + (Format-SwInputLine -Text $State.Ask.Text -Cursor $State.Ask.Cursor -Hint 'Type a question about this project' -Capabilities $caps -Width $limit)
            }
        }
        $exact = $true
    } elseif ($State.Confirm -and !$exact) {
        $ask = Get-SwConfirmText -State $State
        $screen[$foot - 1] = $margin + (Format-SwText $ask.Question heading $caps -Limit $limit)
        $screen[$foot] = $margin + (Format-SwText $ask.Note $ask.Tone $caps -Limit $limit)
        $hints = @('y',$ask.Verb,'Any other key','Cancel')
        $exact = $true
    } elseif (!$exact) {
        $message = $State.Message
        $tone = $State.Tone
        if (!$message -and $State.Tab -eq 0) { $message = Get-SwTuiNotice -State $State; $tone = 'warn' }
        if ($message) {
            $mark = if ($tone -eq 'warn') { 'warn' } else { 'info' }
            $screen[$foot] = $margin + (Format-SwRow -Width $limit -Capabilities $caps -Cells @(
                @((Get-SwGlyph $mark $caps),2,$tone),@($message,0,$tone)))
        }
    }
    $screen[$foot + 1] = $margin + (Format-SwText ((Get-SwGlyph line $caps) * $limit) line $caps)
    $screen[$foot + 2] = $margin + (Format-SwTuiFooter -Hints $hints -Version $State.Version -Capabilities $caps -Width $limit -Exact:($exact -or $typing))
    return $screen -join [Environment]::NewLine
}

function Get-SwComponentLook {
    param($Item)
    # One mark and one short word for what Windows Installer reported.
    $look = @{ name='Connect'; glyph='active'; token='ok'; word=[string]$Item.version; state='Installed' }
    if ($Item.name -eq 'desktop') { $look.name = 'Desktop' }
    if (!$Item.installed -and $Item.detail -in 'Files or service found without matching MSI registration','Registration unavailable') {
        $look.glyph,$look.token,$look.word,$look.state = 'warn','warn','check MSI','Check MSI'
    }
    elseif (!$Item.installed) { $look.glyph,$look.token,$look.word,$look.state = 'inactive','dim','not installed','Not installed' }
    elseif (!$Item.healthy) {
        $look.glyph,$look.token,$look.word,$look.state = 'error','error','needs repair','Needs repair'
        if ($Item.detail -match '^Service not running') { $look.word,$look.state = 'stopped','Stopped' }
    }
    return $look
}

function Get-SwSessionStatus {
    param([object[]]$Sessions, $Capabilities, [switch]$Recent)
    # Parts for the title line of a session list. Blocked sessions come first.
    $live = $blocked = $stopped = 0
    foreach ($entry in $Sessions) {
        if ($entry.state -eq 'live') {
            $live++
            if ($entry.activity -eq 'blocked') { $blocked++ }
        } elseif ($entry.state -eq 'stopped') { $stopped++ }
    }
    $unverified = @($Sessions).Count - $live - $stopped
    if ($blocked) { ,@("$(Get-SwGlyph warn $Capabilities) $blocked blocked",'warn'); ,@(', ','dim') }
    ,@("$live active",'dim')
    if ($unverified) { ,@(", $unverified unverified",'dim') }
    if ($Recent -and $stopped) { ,@(", $stopped recent",'dim') }
}

function Format-SwNoteRow {
    param([AllowEmptyString()][string]$Text, [string]$Token = 'dim', [int]$Width, $Capabilities)
    return Format-SwCardRow -Width $Width -Capabilities $Capabilities -Cells @(@('',2,''),@($Text,0,$Token))
}

function Format-SwWorkspaceCard {
    param($State, $Capabilities, [int]$Width, [switch]$Strip)
    # Where the user works and what this PC has. One row when there is room,
    # otherwise one row per fact.
    $row = @{ Capabilities=$Capabilities; Width=$Width }
    $facts = @(foreach ($item in $State.Components) { Get-SwComponentLook $item })
    if (!$State.Components.Count) {
        $word = 'Unavailable'
        if ($State.Busy) { $word = "Checking$(Get-SwGlyph more $Capabilities)" }
        $facts = @(@{ name='This PC'; glyph=''; token='dim'; word=$word })
    }
    if ($State.Agents.Count) {
        $herdr = @{ name='Herdr'; glyph='inactive'; token='dim'; word='not installed' }
        if ($State.Herdr) { $herdr.glyph,$herdr.token,$herdr.word = 'active','ok','installed' }
        $facts += $herdr
    }
    if ($Strip) {
        $cells = @(foreach ($fact in $facts) {
            if ($fact.glyph) { ,@((Get-SwGlyph $fact.glyph $Capabilities),2,$fact.token) }
            $text = "$($fact.name) $($fact.word)"
            ,@($text,($text.Length + 3),$(if ($fact.token -eq 'dim') { 'dim' }))
        })
        # No gap after the last fact, so it ends at the inner edge.
        $cells[-1][1] -= 3
        $room = [Math]::Max(12,$Width - 6 - ($cells | ForEach-Object { $_[1] } | Measure-Object -Sum).Sum)
        $path = Format-SwTuiPath -Path $State.Project -Width ($room - 2) -Capabilities $Capabilities
        $rows = @(Format-SwCardRow @row -Cells (@(@('',2,''),@($path,$room,'text')) + $cells))
    } else {
        $path = Format-SwTuiPath -Path $State.Project -Width ($Width - 16) -Capabilities $Capabilities
        $rows = @(Format-SwCardRow @row -Cells @(@('',2,''),@('Folder',10,'dim'),@($path,0,'text')))
        foreach ($fact in $facts) {
            $cells = @(@('',2,''),@($fact.name,10,'dim'))
            if ($fact.glyph) { $cells += ,@((Get-SwGlyph $fact.glyph $Capabilities),2,$fact.token) }
            $word = if ($fact.word) { $fact.word.Substring(0,1).ToUpperInvariant() + $fact.word.Substring(1) } else { 'Installed' }
            $rows += Format-SwCardRow @row -Cells ($cells + ,@($word,0,$(if ($fact.token -eq 'dim') { 'dim' })))
        }
    }
    Format-SwCard @row -Title @('Workspace','heading') -Rows $rows -Height $(if ($Strip) { 3 } else { 6 })
}

function Format-SwListCard {
    param([object[]]$Title, [object[]]$Status, [AllowEmptyCollection()][AllowEmptyString()][string[]]$Rows, [int]$Index, [int]$Room, [int]$Least,
        [object[]]$Footer, [object[]]$FooterStatus, [int]$Width, $Capabilities)
    # A card that scrolls. Blank rows inside the edges go first when space is short.
    $air = $Rows.Count + 4 -le $Room
    $count = [Math]::Max(1,$Room - 2)
    $first = [Math]::Max(0,$Index - $count + 1)
    if ($Rows.Count -gt $count) { $Rows = $Rows[$first..([Math]::Min($Rows.Count,$first + $count) - 1)] }
    Format-SwCard -Title $Title -Status $Status -Rows $Rows -Air:$air -Footer $Footer -FooterStatus $FooterStatus -Width $Width `
        -Height ([Math]::Min($Room,$Least)) -Capabilities $Capabilities
}

function Get-SwTuiRoom {
    param([int]$Height)
    # Rows between the tabs and the message row. The outer blank rows go first.
    if ($Height -ge 26) { return $Height - 8 }
    return $Height - 6
}

function Format-SwCheckList {
    param([AllowEmptyCollection()][object[]]$Checks, [int]$Index, [int]$Width, [int]$Room, $Capabilities)
    # Checks arrive in groups, problems first. The group names need extra rows.
    $row = @{ Capabilities=$Capabilities; Width=$Width }
    $lines = @()
    $line = 0
    $names = @{ error='Failed'; warn='To review'; ok='Passed' }
    $groups = @($Checks | ForEach-Object { $_.state } | Select-Object -Unique)
    $spread = $Checks.Count + 2 * $groups.Count + 1 -le $Room
    for ($i = 0; $i -lt $Checks.Count; $i++) {
        $check = $Checks[$i]
        if ($spread -and (!$i -or $check.state -ne $Checks[$i - 1].state)) {
            if ($i) { $lines += '' }
            $lines += Format-SwNoteRow -Text $names[$check.state] -Token tide @row
        }
        $chosen = $i -eq $Index
        $mark,$main,$quiet = ' ','','dim'
        if ($chosen) { $mark,$main,$quiet = (Get-SwGlyph pointer $Capabilities),'text','text'; $line = $lines.Count }
        $lines += Format-SwCardRow -Selected:$chosen @row -Cells @(@($mark,2,'heading'),@((Get-SwGlyph $check.state $Capabilities),2,$check.state),
            @($check.title,15,$main),@($check.detail,0,$quiet))
    }
    return @{ Rows=$lines; Line=$line }
}

function Format-SwCheckDetail {
    param($Check, [int]$Width, $Capabilities, [switch]$Brief)
    # What was found, how to fix it, and the command that does it.
    $row = @{ Capabilities=$Capabilities; Width=$Width }
    $parts = @(,@('Found',"$($Check.detail). $($Check.reason)".Trim(),''))
    if ($Brief) { $parts = @(,@('',$Check.reason,'')) }
    if ($Check.state -ne 'ok') { $parts += @('Fix',$Check.fix,''),@('Command',$Check.command,'accent') }
    $first = $true
    foreach ($part in $parts) {
        if (!$part[1]) { continue }
        if (!$Brief) {
            if (!$first) { '' }
            Format-SwNoteRow -Text $part[0] -Token tide @row
        }
        $first = $false
        foreach ($line in @(Split-SwTextLine -Text (ConvertTo-SwPlainText -Text $part[1]) -Width ($Width - 6))) { Format-SwNoteRow -Text $line -Token $part[2] @row }
    }
}

function Format-SwDoctorView {
    param($State, $Capabilities, [int]$Width, [int]$Room)
    $body = [Collections.Generic.List[string]]::new()
    $checks = @(Get-SwTuiRow $State)
    $card = @{ Capabilities=$Capabilities }
    $title = @('System checks','heading')
    $hints = @('Up/Down','Select','f','Refresh','/','Filter',':','Commands','Tab','Pages')
    if (!$checks.Count) {
        $text = 'Nothing here yet. Press f to run the checks.'
        if ($State.Filter) { $text = 'No matches. Press / and clear the filter.' }
        elseif ($State.Busy) { $text = "Checking this PC$(Get-SwGlyph more $Capabilities)" }
        foreach ($line in Format-SwCard @card -Title $title -Width $Width -Rows @(Format-SwNoteRow -Text $text -Width $Width @card)) { $body.Add($line) }
        return @{ Body=$body; Hints=$hints }
    }
    $status = @(Get-SwCheckStatus -Checks $checks -Capabilities $Capabilities)
    if ($State.Filter) { $status = @("Filter: $($State.Filter)",'dim') }
    $check = $checks[[Math]::Min($State.Index,$checks.Count - 1)]
    $tone = @{ ok='ok'; warn='warn'; error='error' }[$check.state]
    $word = @{ ok='Passed'; warn='To review'; error='Failed' }[$check.state]
    $name = @(@("$(Get-SwGlyph $check.state $Capabilities) ",$tone),@($check.title,'heading'))
    if ($Width -ge 92) {
        $side = [Math]::Max(36,[int][Math]::Floor($Width * 0.36))
        $left = $Width - $side - 2
        $list = Format-SwCheckList -Checks $checks -Index $State.Index -Width $left -Room $Room @card
        $a = @(Format-SwListCard @card -Title $title -Status $status -Rows $list.Rows -Index $list.Line -Room $Room -Width $left)
        $detail = @(Format-SwCheckDetail -Check $check -Width $side @card)
        $b = @(Format-SwCard @card -Title $name -Status @($word,$tone) -Rows $detail -Air:($detail.Count + 4 -le $a.Count) -Height $a.Count -Width $side)
        for ($i = 0; $i -lt [Math]::Max($a.Count,$b.Count); $i++) {
            $line = if ($i -lt $a.Count) { $a[$i] } else { ' ' * $left }
            $body.Add("$line  $($b[$i])")
        }
        return @{ Body=$body; Hints=$hints }
    }
    $detail = @(Format-SwCheckDetail -Check $check -Width $Width -Brief @card)
    $rest = $Room
    if ($detail.Count) { $rest -= $detail.Count + 2 }
    $list = Format-SwCheckList -Checks $checks -Index $State.Index -Width $Width -Room $rest @card
    foreach ($line in Format-SwListCard @card -Title $title -Status $status -Rows $list.Rows -Index $list.Line -Room $rest -Width $Width) { $body.Add($line) }
    if ($detail.Count) {
        if ($body.Count + $detail.Count + 3 -le $Room) { $body.Add('') }
        foreach ($line in Format-SwCard @card -Title $name -Status @($word,$tone) -Rows $detail -Width $Width) { $body.Add($line) }
    }
    return @{ Body=$body; Hints=$hints }
}

function Get-SwLogView {
    param([string]$Line)
    # Say what one log line means. Lines come from Format-SwTuiLog.
    $view = @{ time=''; glyph='info'; token='dim'; name=$Line; words='' }
    if ($Line -notmatch '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)Z  (.*)$') { return $view }
    $view.time = $Matches[1]
    $parts = @($Matches[2] -split '  ')
    $level = ''
    if ($parts[0] -in 'debug','info','warn','error') { $level = $parts[0]; $parts = @($parts | Select-Object -Skip 1) }
    $verb = "$($parts[0])"
    $view.name = 'shellwave'
    if ($parts.Count -gt 1) { $view.name = $parts[1] }
    $rest = @($parts | Select-Object -Skip 2)
    if ($verb -eq 'start') { $view.words = 'Started' }
    elseif ($verb -eq 'end') {
        $view.glyph,$view.token,$view.words = 'ok','ok','Finished'
        foreach ($code in $rest -match '^exit [1-6]$') { $view.glyph,$view.token,$view.words = 'error','error',"Ended with $code" }
    } else { $view.words = $verb }
    foreach ($item in $rest) {
        if ($item -eq 'changed') { $view.words += ', made changes' }
        elseif ($item -notmatch '^exit \d$') { $view.words += "  $item" }
    }
    if ($level -in 'warn','error' -and $view.glyph -ne 'error') { $view.glyph,$view.token = $level,$level }
    return $view
}
