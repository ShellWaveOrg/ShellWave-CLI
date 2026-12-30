# Cards for the output of single commands. Only an interactive terminal gets them.
# Files, pipes, JSON, --quiet and narrow windows keep the plain text of Core.ps1.

function Get-SwCheckView {
    param($Check)
    # Say what one Doctor check found in plain words. JSON keeps the raw values.
    $view = @{ state=[string]$Check.state; title=[string]$Check.name; detail=[string]$Check.detail; reason=''; fix=[string]$Check.fix; command=''; step=''; text='' }
    $passed = $view.state -eq 'ok'
    switch ($view.title) {
        'OS' {
            $view.title = 'Windows'
            if ($view.detail -match '^Windows \d+\.\d+\.(\d+)[\d.]*, 64-bit process=(\w+)$') {
                $view.detail = "Build $($Matches[1]), " + $(if ($Matches[2] -eq 'True') { '64-bit' } else { 'but this PowerShell is 32-bit' })
            }
        }
        'Elevation' {
            $view.title = 'Administrator'
            $view.detail = if ($passed) { 'Administrator rights' } else { 'No administrator rights' }
            $view.reason = 'Needed to install, repair or remove Connect.'
            $view.fix = 'Open an administrator window when you change Connect.'
        }
        'ExecutionPolicy' {
            $view.title = 'Scripts'
            $view.detail = if ($passed) { "Allowed, policy $($view.detail)" } else { 'Blocked by policy' }
            $view.fix = 'Ask your administrator about the script policy.'
        }
        'LanguageMode' {
            $view.title = 'Language mode'
            if ($passed) { $view.detail = 'Full' }
        }
        'Console' {
            if ($view.detail -match '^Interactive=(\w+), VT=(\w+),') {
                $view.detail = 'Not interactive'
                if ($Matches[1] -eq 'True') { $view.detail = if ($Matches[2] -eq 'True') { 'Interactive, colors work' } else { 'Interactive, basic colors' } }
            }
            if (!$passed) { $view.reason = 'The dashboard needs a console that can read keys.'; $view.fix = 'Open Windows Terminal, or use single commands.' }
        }
        'Network' {
            $view.detail = if ($passed) { 'Package server answers' } else { 'Package server does not answer' }
            $view.reason = if (!$passed) { 'WinGet downloads come from this server.' }
        }
        'PATH' {
            $view.detail = if ($passed) { 'shellwave command found' } else { 'shellwave command not found' }
            if (!$passed) { $view.fix = 'Add the ShellWave folder to PATH, then open a new window.' }
        }
        { $_ -in 'desktop','connect' } {
            $name = $_
            $view.title = if ($name -eq 'desktop') { 'Desktop' } else { 'Connect' }
            if ($passed) { $view.detail = 'Installed' }
            elseif ($view.detail -eq 'MSI not installed') {
                $view.detail = 'Not installed'
                $view.reason = if ($name -eq 'desktop') { 'This is the ShellWave app.' } else { 'Other devices need it to reach this PC.' }
                $view.fix = 'Install it if you need it. The manifest names the installer.'
                $view.command = "shellwave install $name --manifest PATH"
                $view.step = "Install $($view.title)"
            } elseif ($view.detail -eq 'Service not running') {
                $view.detail = 'The background service is stopped'
                $view.reason = 'Other devices cannot reach this PC until it runs.'
                $view.fix = 'Open an administrator window and start the service.'
                $view.command = 'Start-Service ShellWaveConnect'
                $view.step = 'Start Connect, as administrator'
            } elseif ($view.detail -eq 'Registration unavailable') {
                $view.fix = 'Check Windows Installer access before changing this component.'
            } elseif ($view.detail -eq 'Files or service found without matching MSI registration') {
                $view.fix = 'Check the existing files or service and MSI registration before installing.'
            } else { $view.fix = 'Check the MSI registration and repair the installation with Windows Installer.' }
        }
    }
    $view.text = "$($view.title) $($view.detail) $($view.state) $(@{ error='Failed'; warn='To review'; ok='Passed' }[$view.state])"
    return $view
}

function Get-SwCheckGroup {
    param([AllowEmptyCollection()][object[]]$Checks)
    # Problems first. Each group keeps the order of the checks.
    $views = @(foreach ($check in $Checks) { Get-SwCheckView -Check $check })
    foreach ($state in 'error','warn','ok') { foreach ($view in $views) { if ($view.state -eq $state) { $view } } }
}

function Get-SwCheckStatus {
    param([AllowEmptyCollection()][object[]]$Checks, $Capabilities)
    # Parts for a title line, such as x 1 failed, ! 1 to review, 9 passed.
    $first = $true
    foreach ($group in @('error','failed','error'),@('warn','to review','warn'),@('ok','passed','dim')) {
        $count = @($Checks | Where-Object { $_.state -eq $group[0] }).Count
        if (!$count) { continue }
        if (!$first) { ,@(', ','dim') }
        $first = $false
        $text = "$count $($group[1])"
        if ($group[0] -ne 'ok') { $text = "$(Get-SwGlyph $group[0] $Capabilities) $text" }
        ,@($text,$group[2])
    }
}

function Get-SwRunPart {
    param($Outcome, $Capabilities)
    # Both sides of the bottom edge of an answer. Numbers the agent left out stay out.
    $left = @(,@("$(Get-SwGlyph ok $Capabilities) Answered",'ok'))
    $right = @()
    if ($Outcome) {
        if ($null -ne $Outcome.seconds) { $left = @(,@("$(Get-SwGlyph ok $Capabilities) Answered in $($Outcome.seconds) s",'ok')) }
        $tokens = $Outcome.tokens
        if ($tokens -and $null -ne $tokens.input -and $null -ne $tokens.output) {
            $right += ,@(('{0:N0} tokens in, {1:N0} out' -f $tokens.input,$tokens.output),'dim')
        }
        if ($Outcome.refused) {
            $noun = if ($Outcome.refused -eq 1) { 'action' } else { 'actions' }
            $left += ,@(", $($Outcome.refused) $noun not allowed",'warn')
        }
    }
    return @{ Left=$left; Right=$right }
}

function Copy-SwAnswer {
    param([string]$Text)
    # The only place that writes to the clipboard, and only after a key press.
    Set-Clipboard -Value $Text -ErrorAction Stop
}

function Get-SwSettingText {
    param([string]$Name)
    return @{
        provider='How packages are installed'; logLevel='How much the log records'
        ascii='Plain characters only'; noColor='No color'
    }[$Name]
}

function Format-SwToneText {
    param([AllowEmptyString()][string]$Text, [string]$Token, $Capabilities)
    # Text without a tone keeps the color of the terminal.
    if (!$Token) { return $Text }
    return Format-SwText -Text $Text -Token $Token -Capabilities $Capabilities
}

function Format-SwStep {
    param([hashtable[]]$Step, $Capabilities)
    # What to do next, below the card. Commands are never cut, so they can be copied.
    if (!$Step) { return }
    ''
    $size = ($Step | ForEach-Object { $_.label.Length } | Measure-Object -Maximum).Maximum + 3
    foreach ($item in $Step) {
        '   ' + (Format-SwText -Text $item.label.PadRight($size) -Token dim -Capabilities $Capabilities) +
            (Format-SwText -Text $item.command -Token accent -Capabilities $Capabilities)
    }
}

function Split-SwStep {
    param([string]$Text)
    # A message often ends with the next command. Take it out, so it stands alone.
    $step = $null
    $names = @{
        'help'='All commands'; 'doctor'='Check this PC'; 'auth list'='See your agents'; 'session list'='See your sessions'
        'prompt list'='See your prompts'; 'worktree list'='See your worktrees'; 'session attach'='Open it'; 'session read'='Read it'
        'session wait'='Wait for it'; 'session resume'='Resume it'; 'session start'='Start an agent there'; 'auth login'='Sign in'; 'worktree add'='Create one'; 'ask'='Use it'; 'setup'='Set it up'
    }
    if ($Text -cmatch '^(?<text>.*?)(?:^|(?<=[.!?]) )(?:To work there, run|Create one with|Use it with|Run) (?<command>shellwave (?<name>[a-z-]+(?: [a-z]+)?)(?: [\w.:/\\-]*[\w:/\\-])*)\.?$' -and
        $Matches.command -notmatch ' (?:to|first|before|and|or) ') {
        $command = $Matches.command
        $name = $Matches.name
        $Text = $Matches.text.Trim()
        $label = $names[$name]
        if (!$label -and $name -like 'help *') { $label = 'How to use it' }
        if (!$label) { $label = $names[($name -split ' ')[0]] }
        if (!$label) { $label = 'Next' }
        $step = @{ label=$label; command=$command }
    }
    return @{ Text=$Text; Step=$step }
}

function Format-SwParagraph {
    param([string]$Text, [string]$Token = 'dim', [int]$Width, $Capabilities)
    # A note below a card, aligned with the text inside it.
    if (!$Text) { return }
    ''
    foreach ($line in @(Split-SwTextLine -Text (ConvertTo-SwPlainText -Text $Text) -Width ($Width - 3))) {
        '   ' + (Format-SwToneText -Text $line -Token $Token -Capabilities $Capabilities)
    }
}

function Format-SwNoticeCard {
    param([object[]]$Title, [object[]]$Status, [AllowEmptyString()][string[]]$Text, [int]$Width, $Capabilities)
    # A short message in a card. Long text wraps between words.
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $rows = @(foreach ($part in $Text) {
        if (!$part) { continue }
        foreach ($line in @(Split-SwTextLine -Text (ConvertTo-SwPlainText -Text $part) -Width ($Width - 6))) { Format-SwNoteRow -Text $line -Token '' @page }
    })
    Format-SwCard -Title $Title -Status $Status -Rows $rows @page
}

function Format-SwTableRow {
    param([hashtable[]]$Column, [AllowEmptyCollection()][hashtable[]]$Row, [int]$Width, $Capabilities, [switch]$Plain)
    # Rows of a table inside a card. A column has a name and can have right, rest
    # (takes the free space), tail (keeps the end), token and drop. When space is
    # short, the column with the highest drop leaves first. A row has a glyph,
    # its tone, cells, and can have tones by column, notes below it and dim.
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $room = $Width - 8
    $sizes = @(for ($i = 0; $i -lt $Column.Count; $i++) {
        $size = if ($Plain) { 0 } else { $Column[$i].name.Length }
        foreach ($item in $Row) { $size = [Math]::Max($size,(Get-SwTextWidth -Text (ConvertTo-SwPlainText -Text $item.cells[$i]))) }
        $size
    })
    $shown = @(0..($Column.Count - 1))
    while ($true) {
        $fixed = 3 * ($shown.Count - 1)
        $wanted = 0
        foreach ($i in $shown) { if ($Column[$i].rest) { $wanted = [Math]::Min(16,$sizes[$i]) } else { $fixed += $sizes[$i] } }
        if ($fixed + $wanted -le $room) { break }
        $last = $shown | Where-Object { $Column[$_].drop } | Sort-Object { -$Column[$_].drop } | Select-Object -First 1
        if ($null -eq $last) { break }
        $shown = @($shown | Where-Object { $_ -ne $last })
    }
    foreach ($i in $shown) { if ($Column[$i].rest) { $sizes[$i] = [Math]::Max(1,$room - $fixed) } }
    $more = Get-SwGlyph more $Capabilities
    $head = @{ glyph=''; tone=''; cells=@($Column | ForEach-Object { $_.name }); head=$true }
    foreach ($item in $(if ($Plain) { $Row } else { @($head) + $Row })) {
        $mark = if ($item.glyph) { Get-SwGlyph $item.glyph $Capabilities } else { '' }
        $cells = @(@('',2,''),@($mark,2,$item.tone))
        foreach ($i in $shown) {
            $text = ConvertTo-SwPlainText -Text $item.cells[$i]
            if ($Column[$i].right) { $text = (' ' * [Math]::Max(0,$sizes[$i] - (Get-SwTextWidth -Text $text))) + $text }
            else { $text = Limit-SwText -Text $text -Limit $sizes[$i] -Mark $more -Tail:([bool]$Column[$i].tail) }
            $token = [string]$Column[$i].token
            if ($item.tones -and $item.tones[$i]) { $token = $item.tones[$i] }
            if ($item.head -or $item.dim) { $token = 'dim' }
            $size = if ($i -eq $shown[-1]) { 0 } else { $sizes[$i] + 3 }
            $cells += ,@($text,$size,$token)
        }
        Format-SwCardRow -Cells $cells @page
        foreach ($note in $item.notes) {
            foreach ($line in @(Split-SwTextLine -Text (ConvertTo-SwPlainText -Text $note) -Width ($Width - 10))) {
                Format-SwCardRow -Cells @(@('',4,''),@($line,0,'dim')) @page
            }
        }
    }
}

function Format-SwSheet {
    param([string]$Text, [int]$Width, $Capabilities, [switch]$Raw)
    # An answer between two edges. There are no side walls, so a selection copies cleanly.
    ''
    if ($Raw) { foreach ($line in $Text.Split("`n")) { ConvertTo-SwPlainText -Text $line.TrimEnd("`r") } }
    else {
        foreach ($line in @(Get-SwAnswerLine -Text $Text -Width $Width -Whole)) {
            if (!$line[1].Contains("`t")) {
                $line[0] + (Format-SwToneText -Text $line[1] -Token $line[2] -Capabilities $Capabilities)
                continue
            }
            # Format-SwText strips control characters, including tabs. Each
            # segment is sanitized separately so literal code tabs survive.
            $parts = foreach ($part in $line[1].Split("`t")) {
                Format-SwToneText -Text $part -Token $line[2] -Capabilities $Capabilities
            }
            $line[0] + ($parts -join "`t")
        }
    }
    ''
}

function Format-SwAnswerCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $data = $Result.data
    if ($data.status -eq 'planned') {
        return Format-SwNoticeCard -Title @('Preview','heading') -Status @('Nothing was sent','dim') -Text ($Result.message -replace ' ?Nothing was sent\.','') @page
    }
    if ($data.status -eq 'empty') {
        return Format-SwNoticeCard -Title @('Review','heading') -Status @("$(Get-SwGlyph inactive $Capabilities) Nothing to review",'dim') -Text $data.text,
            ($Result.message -replace '^Nothing to review, so no agent was started\. ?','') @page
    }
    # The edges already hold the time and the tokens. The rest of the message stays.
    $note = Format-SwRunNote -Outcome $data
    $extra = $Result.message
    if ($extra.StartsWith($note)) { $extra = $extra.Substring($note.Length).Trim() }
    $step = @()
    # Nothing was removed, so there is nothing to tell.
    $extra = $extra -replace '^Likely secrets removed before sending: 0\. ?',''
    if ($extra -match '^(.*?)\s*Continue with (shellwave .+)$') {
        $extra = $Matches[1]
        $step = @(@{ label='Continue'; command=$Matches[2] })
    }
    $about = @('Read only','dim')
    switch ($Result.command) {
        'ask' {
            if ($data.access -eq 'edit') { $about = @('Could edit files','warn') }
            elseif ($data.access -eq 'text') { $about = @('Text only, temporary folder','dim') }
        }
        'explain' { $about = @('Suggested commands were not run','dim') }
        'review' {
            $mode = if ($data.access -eq 'text') { 'text only' } else { 'read only' }
            $about = @("$(Format-SwFileCount $data.files), $mode",'dim')
            $extra = $extra -replace '^Reviewed [^()]*\([^()]*\)\. ?',''
        }
        'commit-message' { $about = @('Nothing was committed','dim') }
    }
    $end = Get-SwRunPart -Outcome $data -Capabilities $Capabilities
    Format-SwEdge -Place top -Left @((Get-SwAgentLabel $data.agent),'heading') -Right $about @page
    Format-SwSheet -Text ([string]$data.text) -Raw:($Result.command -eq 'commit-message') @page
    Format-SwEdge -Place bottom -Left $end.Left -Right $end.Right @page
    Format-SwParagraph -Text $extra @page
    Format-SwStep -Step $step -Capabilities $Capabilities
}

function Format-SwCost {
    param($Value)
    if ($null -eq $Value) { return 'Not reported' }
    return '$' + ([double]$Value).ToString('0.00####',[cultureinfo]::InvariantCulture)
}

function Format-SwCount {
    param($Value)
    if ($null -eq $Value) { return 'Not reported' }
    return '{0:N0}' -f $Value
}

function Format-SwCompareCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $data = $Result.data
    if ($data.status -eq 'planned') { return Format-SwAnswerCard -Result $Result @page }
    $runs = @($data.runs)
    $answered = @($runs | Where-Object { $_.status -eq 'answered' })
    if ($answered.Count) {
        $place = 'top'
        foreach ($run in $answered) {
            Format-SwEdge -Place $place -Left @((Get-SwAgentLabel $run.agent),'heading') -Right @("$($run.seconds) s",'dim') @page
            Format-SwSheet -Text ([string]$run.text) @page
            $place = 'join'
        }
        Format-SwEdge -Place bottom @page
        ''
    }
    $rows = @(foreach ($run in $runs) {
        $row = @{ glyph='ok'; tone='ok'; cells=@((Get-SwAgentLabel $run.agent),"$($run.seconds) s",(Format-SwCount $run.tokens.input),(Format-SwCount $run.tokens.output),(Format-SwCost $run.cost)) }
        if ($run.status -ne 'answered') {
            $row.glyph = $row.tone = 'error'
            $row.cells = @($row.cells[0],$(if ($run.status -eq 'timeout') { 'Timed out' } else { 'Failed' }),'','','')
            $row.notes = @($run.reason)
        }
        $row
    })
    $columns = @{name='Agent';rest=$true},@{name='Time';right=$true;token='dim'},@{name='Tokens in';right=$true;token='dim';drop=2},
        @{name='Tokens out';right=$true;token='dim';drop=1},@{name='Cost';right=$true;token='dim';drop=3}
    $tone,$mark = 'ok','ok'
    if (!$answered.Count) { $tone,$mark = 'error','error' } elseif ($answered.Count -lt $runs.Count) { $tone,$mark = 'warn','warn' }
    $footer = @()
    if ($answered.Count -and $Width -ge 80) { $footer = @('Cost as reported by each agent','dim') }
    if ($data.access -eq 'text') { $footer = @('Text only, temporary folders','dim') }
    Format-SwCard -Title @('Compare','heading') -Status @("$(Get-SwGlyph $mark $Capabilities) $($answered.Count) of $($runs.Count) answered",$tone) -Footer $footer -Air `
        -Rows @(Format-SwTableRow -Column $columns -Row $rows @page) @page
}

function Format-SwStatusCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $about = @{ desktop='The ShellWave app'; connect='Background service for your other devices' }
    $steps = @()
    $bad = $good = 0
    $rows = @(foreach ($item in $Result.data.components) {
        $look = Get-SwComponentLook -Item $item
        # Doctor explains the same facts, so both use its words.
        $view = Get-SwCheckView -Check @{ name=$item.name; state=$(if ($item.healthy) { 'ok' } else { 'warn' }); detail=$item.detail; fix='' }
        $text = $about[$item.name]
        if (!$item.healthy -and ($item.installed -or $look.token -eq 'warn')) { $bad++; $text = $view.detail } elseif ($item.installed) { $good++ }
        if ($view.command) { $steps += @{ label=$view.step; command=$view.command } }
        $row = @{ glyph=$look.glyph; tone=$look.token; cells=@($look.name,$look.state,[string]$item.version,$text); tones=@{ 1=$look.token } }
        if ($look.token -eq 'warn') { $row.notes = @($view.detail); $row.cells[3] = '' }
        elseif (!$item.installed) { $row.tones = @{ 0='dim'; 1='dim' } }
        $row
    })
    $status = @("$good installed",'dim')
    if ($bad) {
        $words = if ($bad -eq 1) { 'needs attention' } else { 'need attention' }
        $status = @("$(Get-SwGlyph error $Capabilities) $bad $words",'error')
    }
    $columns = @{name='Name'},@{name='State'},@{name='Version'},@{name='About';rest=$true;token='dim'}
    Format-SwCard -Title @('Components','heading') -Status $status -Rows @(Format-SwTableRow -Column $columns -Row $rows -Plain @page) -Air @page
    Format-SwStep -Step $steps -Capabilities $Capabilities
}

function Format-SwStatsCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $data = $Result.data
    $count = $data.updateFailureReports
    $token = ''
    if ($null -eq $count) { $count = 'Unavailable'; $token = 'dim' } elseif ($count) { $token = 'warn' }
    $rows = @(
        Format-SwCardRow -Cells @(@('',2,''),@('Installed components',32,'dim'),@("$($data.installedComponents)",0,'')) @page
        Format-SwCardRow -Cells @(@('',2,''),@('Saved update failure reports',32,'dim'),@("$count",0,$token)) @page
    )
    Format-SwCard -Title @('This PC','heading') -Status @('Read on this PC only','dim') -Rows $rows @page
    Format-SwParagraph -Text $data.usageNote @page
    if ($token -eq 'warn') { Format-SwStep -Step @{ label='Check this PC'; command='shellwave doctor' } -Capabilities $Capabilities }
}

function Format-SwDoctorCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $checks = @(Get-SwCheckGroup -Checks $Result.data.checks)
    $steps = @()
    $rows = @(foreach ($group in @('error','Failed'),@('warn','To review')) {
        $found = @($checks | Where-Object { $_.state -eq $group[0] })
        if (!$found.Count) { continue }
        Format-SwNoteRow -Text $group[1] -Token tide @page
        for ($i = 0; $i -lt $found.Count; $i++) {
            $check = $found[$i]
            if ($i) { '' }
            Format-SwCardRow -Cells @(@('',2,''),@((Get-SwGlyph $check.state $Capabilities),2,$check.state),@($check.title,15,'heading'),@($check.detail,0,'')) @page
            foreach ($text in $check.reason,$check.fix) {
                if (!$text) { continue }
                foreach ($line in @(Split-SwTextLine -Text $text -Width ($Width - 25))) { Format-SwCardRow -Cells @(@('',19,''),@($line,0,'dim')) @page }
            }
            if ($check.command) { $steps += @{ label=$check.step; command=$check.command } }
        }
        ''
    })
    $passed = @($checks | Where-Object { $_.state -eq 'ok' })
    if ($passed.Count) {
        $rows += Format-SwNoteRow -Text Passed -Token tide @page
        # Passed checks need no attention, so they share rows when there is room.
        $columns = if ($Width -ge 92) { 2 } else { 1 }
        $high = [int][Math]::Ceiling($passed.Count / $columns)
        $half = [int][Math]::Floor(($Width - 6) / 2)
        for ($i = 0; $i -lt $high; $i++) {
            $cells = @(,@('',2,''))
            for ($j = 0; $j -lt $columns; $j++) {
                $at = $i + $j * $high
                if ($at -ge $passed.Count) { continue }
                $size = if ($j -eq $columns - 1) { 0 } else { $half - 17 }
                $cells += @((Get-SwGlyph ok $Capabilities),2,'ok'),@($passed[$at].title,15,''),@($passed[$at].detail,$size,'dim')
            }
            $rows += Format-SwCardRow -Cells $cells @page
        }
    } elseif ($rows.Count) { $rows = $rows[0..($rows.Count - 2)] }
    $footer = @{ winget='Packages come from WinGet'; direct='Packages are downloaded directly' }[[string]$Result.data.provider]
    if ($footer) { $footer = @($footer,'dim') }
    Format-SwCard -Title @('Doctor','heading') -Status @(Get-SwCheckStatus -Checks $checks -Capabilities $Capabilities) -Rows $rows -Footer $footer -Air @page
    Format-SwStep -Step $steps -Capabilities $Capabilities
}

function Format-SwConfigCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $rows = @(foreach ($name in 'provider','logLevel','ascii','noColor') {
        $value = [string]$Result.data.settings.$name
        if ($value -in 'True','False') { $value = @{ True='On'; False='Off' }[$value] }
        Format-SwCardRow -Cells @(@('',2,''),@($name,16,''),@($value,16,'accent'),@((Get-SwSettingText $name),0,'dim')) @page
    })
    Format-SwCard -Title @('Settings','heading') -Rows $rows @page
    Format-SwStep -Step @{ label='Change one'; command='shellwave config set KEY VALUE' } -Capabilities $Capabilities
}

function Format-SwAuthCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $data = $Result.data
    $rows = @(foreach ($agent in $data.agents) {
        if ($agent.installed) { @{ glyph='active'; tone='ok'; cells=@((Get-SwAgentLabel $agent.agent),'Installed',"shellwave auth login $($agent.agent)") } }
        else { @{ glyph='inactive'; tone='dim'; dim=$true; cells=@((Get-SwAgentLabel $agent.agent),'Not installed','') } }
    })
    $count = @($data.agents | Where-Object { $_.installed }).Count
    $footer = if ($data.herdr) { 'Herdr installed, so sessions keep running in the background' } else { 'Herdr not installed, so sessions use this console' }
    $columns = @{name='Agent'},@{name='State';token='dim'},@{name='Sign in';rest=$true;token='dim'}
    Format-SwCard -Title @('Coding agents','heading') -Status @("$count installed",'dim') -Rows @(Format-SwTableRow -Column $columns -Row $rows @page) -Footer @($footer,'dim') @page
    $first = @($data.agents | Where-Object { $_.installed })[0]
    $step = @{ label='How to install one'; command='shellwave setup' }
    if ($first) { $step = @{ label='Start one'; command="shellwave session start $($first.agent)" } }
    Format-SwStep -Step $step -Capabilities $Capabilities
}

function Format-SwSessionCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $sessions = @($Result.data.sessions)
    $quiet = "$(Get-SwGlyph inactive $Capabilities) "
    if (!$sessions.Count) {
        if ($Result.message -like 'No matching*') {
            Format-SwNoticeCard -Title @('Sessions','heading') -Status @("${quiet}No match",'dim') -Text 'No session has this text in its name, note, agent or folder.' @page
            return Format-SwStep -Step @{ label='See your sessions'; command='shellwave session list' } -Capabilities $Capabilities
        }
        Format-SwNoticeCard -Title @('Sessions','heading') -Status @("${quiet}None yet",'dim') -Text 'Start an agent in this folder. It appears here, and you can come back to it later.' @page
        return Format-SwStep -Step @{ label='Start one'; command='shellwave session start claude' } -Capabilities $Capabilities
    }
    $rows = @(foreach ($state in 'live','unknown','stopped') {
        foreach ($item in $sessions) {
            if ($item.state -ne $state) { continue }
            $look = Get-SwSessionLook $item
            $name = if ($item.name) { $item.name } else { Get-SwProjectLabel $item.cwd }
            $where = if ($item.backend -eq 'herdr') { 'Herdr' } else { 'Console' }
            $row = @{ glyph=$look.glyph; tone=$look.token; cells=@((Get-SwAgentLabel $item.agent),$name,$look.label,$where,$item.id); tones=@{ 2=$look.token }; notes=@() }
            if ($item.cwd) { $row.notes += $item.cwd }
            if ($item.note) { $row.notes += $item.note }
            $row
        }
    })
    $columns = @{name='Agent'},@{name='Project';rest=$true;tail=$true},@{name='State'},@{name='Runs in';token='dim';drop=1},@{name='ID';token='dim'}
    Format-SwCard -Title @('Sessions','heading') -Status @(Get-SwSessionStatus -Sessions $sessions -Capabilities $Capabilities -Recent) `
        -Rows @(Format-SwTableRow -Column $columns -Row $rows @page) @page
    $open = @($sessions | Where-Object { $_.state -eq 'live' -and $_.backend -eq 'herdr' })
    $again = @($sessions | Where-Object { $_.state -eq 'stopped' -and $_.canResume })
    $steps = @()
    if ($open.Count) { $steps += @{ label='Open one'; command="shellwave session attach $($open[0].id)" } }
    if ($again.Count) { $steps += @{ label='Resume one'; command="shellwave session resume $($again[0].id)" } }
    Format-SwStep -Step $steps -Capabilities $Capabilities
}

function Format-SwHistoryCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $data = $Result.data
    $period = (Get-SwRunPeriod $data.days).Substring(4)
    $period = $period.Substring(0,1).ToUpperInvariant() + $period.Substring(1)
    $title = @{ Title=@('History','heading') }
    if (!@($data.runs).Count) {
        Format-SwNoticeCard @title -Status @("$(Get-SwGlyph inactive $Capabilities) None yet",'dim') -Text (Get-SwRunEmptyHint) @page
        return Format-SwStep -Step @{ label='Ask something'; command='shellwave ask "What does this project do?"' } -Capabilities $Capabilities
    }
    $rows = @(foreach ($run in $data.runs) {
        $length = 'Unknown'
        if ($null -ne $run.seconds) {
            $length = "$($run.seconds) s"
            if ($run.seconds -ge 60) { $length = '{0} min {1:00} s' -f [Math]::Floor($run.seconds / 60),[Math]::Floor($run.seconds % 60) }
        }
        $local = [DateTimeOffset]::Parse($run.time,[cultureinfo]::InvariantCulture).LocalDateTime
        $look = @{ answered=@('ok','Answered'); timeout=@('warn','Timed out') }[[string]$run.status]
        if (!$look) { $look = @('error','Failed') }
        @{ glyph=$look[0]; tone=$look[0]; cells=@($local.ToString('yyyy-MM-dd HH:mm',[cultureinfo]::InvariantCulture),$run.command,(Get-SwAgentLabel $run.agent),$look[1],$length,$run.project); tones=@{ 3=$look[0] } }
    })
    $columns = @{name='When';token='dim'},@{name='Command'},@{name='Agent'},@{name='Result';drop=1},@{name='Time';right=$true;token='dim';drop=3},@{name='Project';rest=$true;tail=$true;token='dim';drop=2}
    $count = Format-SwRunCount $data.total
    if ($data.truncated) { $count = "Newest $(@($data.runs).Count) of $count" }
    Format-SwCard @title -Status @("$count, $($period.ToLowerInvariant())",'dim') -Rows @(Format-SwTableRow -Column $columns -Row $rows @page) -Footer @('Questions and answers are not saved','dim') @page
    if (!$data.recording) { Format-SwParagraph -Text (Get-SwRunEmptyHint) @page }
    if ($data.continue) { Format-SwStep -Step @{ label='Continue the newest'; command=$data.continue } -Capabilities $Capabilities }
}

function Format-SwUsageCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $data = $Result.data
    if (!@($data.agents).Count) {
        return Format-SwNoticeCard -Title @('Usage','heading') -Status @("$(Get-SwGlyph inactive $Capabilities) None yet",'dim') -Text (Get-SwRunEmptyHint) @page
    }
    $items = @($data.agents)
    if ($items.Count -gt 1) { $items += $data.total }
    $partial = $false
    $rows = @(foreach ($item in $items) {
        $name = if ($item.agent -eq 'all') { 'All agents' } else { Get-SwAgentLabel $item.agent }
        $typical = if ($null -eq $item.medianSeconds) { 'Unknown' } else { "$($item.medianSeconds) s" }
        # A star marks a total that some runs did not add to.
        $in,$out,$cost = (Format-SwCount $item.tokens.input),(Format-SwCount $item.tokens.output),(Format-SwCost $item.cost)
        if ($item.runsWithoutTokens -and $null -ne $item.tokens.input) { $in += '*'; $partial = $true }
        if ($item.runsWithoutTokens -and $null -ne $item.tokens.output) { $out += '*'; $partial = $true }
        if ($item.runsWithoutCost -and $null -ne $item.cost) { $cost += '*'; $partial = $true }
        $tones = @{}
        if ($item.failed) { $tones[2] = 'warn' }
        @{ glyph=''; tone=''; cells=@($name,"$($item.answered)","$($item.failed)",$typical,$in,$out,$cost); tones=$tones }
    })
    $columns = @{name='Agent';rest=$true},@{name='Answered';right=$true;token='dim'},@{name='Failed';right=$true;token='dim';drop=2},@{name='Typical';right=$true;token='dim';drop=3},
        @{name='Tokens in';right=$true;token='dim'},@{name='Tokens out';right=$true;token='dim'},@{name='Cost';right=$true;token='dim';drop=1}
    Format-SwCard -Title @('Usage','heading') -Status @($Result.message.TrimEnd('.'),'dim') -Rows @(Format-SwTableRow -Column $columns -Row $rows @page) @page
    $note = $data.note
    if ($partial) { $note = "* Some runs did not report this, so the total is higher. $note" }
    Format-SwParagraph -Text $note @page
    if (!$data.recording) { Format-SwParagraph -Text (Get-SwRunEmptyHint) @page }
}

function Format-SwPromptCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $prompts = @($Result.data.prompts)
    # A folder that could not be read is named after the count.
    $skipped = $Result.message -replace '^(?:\d+ saved prompts?|No saved prompts yet)\. ?',''
    if (!$prompts.Count) {
        Format-SwNoticeCard -Title @('Prompts','heading') -Status @("$(Get-SwGlyph inactive $Capabilities) None yet",'dim') -Text 'Save a prompt once, then use it with --prompt. $ARGUMENTS marks where your text goes.' @page
        Format-SwParagraph -Text $skipped @page
        return Format-SwStep -Capabilities $Capabilities -Step @{ label='Save one'; command='''Explain $ARGUMENTS to a new developer.'' | shellwave prompt save explain-file' },
            @{ label='Use it'; command='shellwave ask "src/app.ts" --prompt explain-file' }
    }
    $rows = @(foreach ($item in $prompts) {
        $source = if ($item.hidden) { 'Project, not used' } elseif ($item.source -eq 'project') { 'Project' } else { 'Yours' }
        @{ glyph=''; tone=''; cells=@($item.name,$source,$item.description); dim=[bool]$item.hidden }
    })
    $columns = @{name='Name'},@{name='From';token='dim'},@{name='About';rest=$true;token='dim'}
    $count = if ($prompts.Count -eq 1) { '1 saved' } else { "$($prompts.Count) saved" }
    Format-SwCard -Title @('Prompts','heading') -Status @($count,'dim') -Rows @(Format-SwTableRow -Column $columns -Row $rows @page) @page
    if ($prompts | Where-Object { $_.hidden }) { Format-SwParagraph -Text 'You have a prompt with the same name as each one that is not used.' @page }
    if ($prompts | Where-Object { $_.source -eq 'project' }) {
        Format-SwParagraph -Text 'Project prompts were written by the authors of this project, not by you. Read one before you use it.' @page
    }
    Format-SwParagraph -Text $skipped @page
    Format-SwStep -Step @{ label='Read one'; command='shellwave prompt show NAME' } -Capabilities $Capabilities
}

function Format-SwWorktreeCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $trees = @($Result.data.worktrees | Where-Object { $_ })
    $own = @($trees | Where-Object { $_.managed })
    $create = @{ label='Create one'; command='shellwave worktree add NAME' }
    $rows = @(foreach ($group in $own,@($trees | Where-Object { !$_.managed })) {
        foreach ($item in $group) {
            $look = @('active','ok','Clean')
            if ($item.missing) { $look = @('error','error','Folder missing') }
            elseif ($item.incomplete) { $look = @('warn','warn','Not finished') }
            elseif ($item.dirty) { $look = @('active','warn','Uncommitted changes') }
            elseif ($null -eq $item.dirty) { $look = @('active','dim','Changes unknown') }
            $words = $look[2]
            if ($item.locked -and !$item.incomplete) { $words += ', locked' }
            if ($item.merged) { $words += ', merged' } elseif ($null -ne $item.merged) { $words += ', not merged' }
            $name = $item.name
            if ($item.main) { $name += ' (main folder)' } elseif (!$item.managed) { $name += ' (made with Git)' }
            $branch = if ($item.branch) { $item.branch } else { 'No branch' }
            @{ glyph=$look[0]; tone=$look[1]; cells=@($name,$branch,$words); tones=@{ 2=$look[1] }; notes=@($item.path) }
        }
    })
    if (!$own.Count) {
        $rows = @(Format-SwNoteRow -Text 'A worktree gives an agent its own copy of the project, on its own branch.' @page; if ($rows.Count) { '' }
            if ($rows.Count) { Format-SwTableRow -Column @{name='Name'},@{name='Branch';rest=$true;token='dim'},@{name='State'} -Row $rows @page })
        $status = @("$(Get-SwGlyph inactive $Capabilities) None yet",'dim')
    } else {
        $rows = @(Format-SwTableRow -Column @{name='Name'},@{name='Branch';rest=$true;token='dim'},@{name='State'} -Row $rows @page)
        $status = @("$($own.Count) made with ShellWave",'dim')
    }
    Format-SwCard -Title @('Worktrees','heading') -Status $status -Rows $rows @page
    $ready = @($own | Where-Object { !$_.missing -and !$_.incomplete })
    if ($ready.Count) { $create = @{ label='Work in one'; command="shellwave session start claude --worktree $($ready[0].name)" } }
    Format-SwStep -Step $create -Capabilities $Capabilities
}

function Format-SwContextCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $data = $Result.data
    $path = Format-SwTuiPath -Path $data.directory -Width ($Width - 6) -Capabilities $Capabilities
    $note = 'Project root: ' + $data.root
    if (!$data.repository) { $note = 'Not a Git repository. Only this folder counts as the project.' }
    elseif ($data.root -eq $data.directory) { $note = 'The files, servers and skills each agent loads when it starts here.' }
    Format-SwNoticeCard -Title @('Context','heading') -Text $path,$note @page
    $missing = @()
    foreach ($agent in $data.agents) {
        $label = Get-SwAgentLabel $agent.agent
        if (!$agent.installed -and @($data.agents).Count -gt 1) { $missing += $label; continue }
        $rows = @()
        $name = 'Instructions'
        foreach ($file in $agent.files) {
            $about = Format-SwContextSize $file.bytes
            if ($file.kind -eq 'import') { $about += ', imported' }
            $rows += Format-SwCardRow -Cells @(@('',2,''),@($name,15,'heading'),@($file.scope,10,'dim'),
                @((Format-SwTuiPath -Path $file.path -Width ($Width - 52) -Capabilities $Capabilities),($Width - 51),''),@($about,0,'dim')) @page
            $name = ''
        }
        if (!@($agent.files).Count) { $rows += Format-SwCardRow -Cells @(@('',2,''),@($name,15,'heading'),@('None',0,'dim')) @page }
        foreach ($list in @('MCP servers','mcp'),@('Skills','skills'),@('Commands','commands'),@('Subagents','subagents')) {
            $name = $list[0]
            foreach ($scope in 'local','project','parent','user') {
                $names = @($agent.($list[1]) | Where-Object { $_.scope -eq $scope } | ForEach-Object { if ($_.transport) { "$($_.name) ($($_.transport))" } else { $_.name } })
                # Long personal lists would hide the project. JSON has every name.
                if ($names.Count -gt 10) { $names = @($names[0..7]) + "and $($names.Count - 8) more" }
                if (!$names.Count) { continue }
                $source = $scope
                foreach ($line in Split-SwContextLine -Text ($names -join ', ') -Width ($Width - 31) -Separator ', ') {
                    $rows += Format-SwCardRow -Cells @(@('',2,''),@($name,15,'heading'),@($source,10,'dim'),@($line,0,'')) @page
                    $name = $source = ''
                }
            }
        }
        foreach ($warning in $agent.warnings) {
            $mark = Get-SwGlyph warn $Capabilities
            foreach ($line in @(Split-SwTextLine -Text (ConvertTo-SwPlainText -Text $warning) -Width ($Width - 8))) {
                $rows += Format-SwCardRow -Cells @(@('',2,''),@($mark,2,'warn'),@($line,0,'warn')) @page
                $mark = ''
            }
        }
        $count = @($agent.files).Count
        $status = @($(if ($count -eq 1) { '1 instruction file' } else { "$count instruction files" }),'dim')
        if (!$agent.installed) { $status = @("$(Get-SwGlyph inactive $Capabilities) Not installed",'dim') }
        ''
        Format-SwCard -Title @($label,'heading') -Status $status -Rows $rows @page
    }
    if ($data.hint) { Format-SwParagraph -Text $data.hint -Token '' @page }
    if ($missing) { Format-SwParagraph -Text "Not installed: $($missing -join ', '). Name one with --agent to see its files." @page }
}

function Format-SwPackageCard {
    param($Result, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $operations = @($Result.data.operations)
    $plan = $Result.data.preview
    if ($null -eq $plan) { $plan = $Result.message -like 'Planned *' }
    $verbs = @{ install='Install'; upgrade='Update'; uninstall='Remove'; set='Set'; skip='No change' }
    $done = @{ install='Installed'; upgrade='Updated'; uninstall='Removed'; set='Saved'; skip='No change' }
    $labels = @{ desktop='Desktop'; connect='Connect' }
    $steps = @()
    $rows = @(foreach ($op in $operations) {
        $name = $labels[[string]$op.name]
        if (!$name) { $name = [string]$op.name }
        $look = @('ok','ok',$done[[string]$op.action])
        if ($op.outcome -eq 'unknown') { $look = @('warn','warn','Check status') }
        elseif ($op.outcome -eq 'rebootRequired' -or $op.exitCode -eq 5) { $look = @('warn','warn','Restart needed') }
        elseif ($op.outcome -eq 'failed' -or $op.exitCode) { $look = @('error','error','Failed') }
        elseif ($op.outcome -eq 'blocked') { $look = @('warn','warn','Blocked') }
        elseif ($op.outcome -eq 'unchanged' -or $op.action -eq 'skip' -or
            (!$op.outcome -and !$plan -and $op.changed -eq $false)) { $look = @('inactive','dim','No change') }
        elseif ($plan -or $op.outcome -eq 'planned') { $look = @('info','accent',$verbs[[string]$op.action]) }
        $row = @{ glyph=$look[0]; tone=$look[1]; cells=@($name,$look[2],''); tones=@{ 1=$look[1] } }
        # Say how in a few words. Anything longer goes below the row.
        $view = Split-SwStep -Text ([string]$op.message)
        if ($op.exitCode -in 0,5) {
            if ($op.outcome -eq 'planned' -and $op.provider) {
                $row.cells[2] = if ($op.provider -eq 'winget') { 'With WinGet' } else { 'With MSI' }
                if ($op.target) { $row.notes = @("Target: $($op.target)") }
                $view.Text = ''
            }
            elseif ($view.Text -match '^(?:Already in requested state|Setting already matches)\.$') { $row.cells[2] = 'Already as requested'; $view.Text = '' }
            elseif ($view.Text -in 'Restart required.','Would configure setting.','Setting applied.') { $view.Text = '' }
        }
        if ($view.Step -and $view.Step.command -notin @($steps | ForEach-Object { $_.command })) { $steps += $view.Step }
        if ($view.Text) { $row.notes = @($view.Text) }
        $row
    })
    $title = @{ install='Install'; update='Update'; uninstall='Uninstall'; apply='Apply' }[$Result.command]
    $failed = @($operations | Where-Object { $_.exitCode -notin 0,5 }).Count
    $status = @("$(Get-SwGlyph ok $Capabilities) Done",'ok')
    if ($operations | Where-Object { $_.outcome -eq 'unknown' }) { $status = @('Outcome unknown, check status','warn') }
    elseif ($failed -and $plan) { $status = @("Preview, $failed failed",'error') }
    elseif ($failed) { $status = @("$(Get-SwGlyph error $Capabilities) $failed failed",'error') }
    elseif ($Result.exitCode -eq 5) { $status = @("$(Get-SwGlyph warn $Capabilities) Restart this PC",'warn') }
    elseif ($plan) { $status = @('Preview, nothing was changed','dim') }
    elseif (!$Result.changed) { $status = @('Nothing to do','dim') }
    Format-SwCard -Title @($title,'heading') -Status $status -Rows @(Format-SwTableRow -Column @{name='Name'},@{name='State'},@{name='How';rest=$true;token='dim'} -Row $rows -Plain @page) @page
    Format-SwStep -Step $steps -Capabilities $Capabilities
}

function Format-SwDoneLine {
    param($Result, [int]$Width, $Capabilities)
    # One sentence needs no card. A mark and the next command are enough.
    $text = $Result.message
    $glyph,$token = 'ok','ok'
    if ($text -like 'Would *' -or !$Result.changed) { $glyph,$token = 'info','dim' }
    $steps = @()
    if ($Result.command -eq 'auth' -and $Result.data.reconnectRequired) {
        $glyph,$token = 'warn','warn'
        $text = "OpenCode Console needs reconnection. Saved connections: $($Result.data.savedConnections)."
        $steps = @(@{ label='Choose OpenCode, then OpenCode account'; command='shellwave auth login opencode' })
    }
    elseif ($Result.command -eq 'auth' -and $Result.message -match '^(\w+) authentication ([\w-]+)\.$') {
        $agent = $Matches[1]
        $name = Get-SwAgentLabel $agent
        switch ($Matches[2]) {
            'signed-in' { $text = "$name is signed in."; $glyph,$token = 'ok','ok'; $steps = @(@{ label='Start it here'; command="shellwave session start $agent" }) }
            'signed-out' { $text = "$name is signed out."; $glyph,$token = 'warn','warn'; $steps = @(@{ label='Sign in'; command="shellwave auth login $agent" }) }
            default {
                $text = "ShellWave could not tell whether $name is signed in. If you have used it before, just start it."
                $glyph,$token = 'warn','warn'
                $steps = @(@{ label='Start it here'; command="shellwave session start $agent" },@{ label='Sign in'; command="shellwave auth login $agent" })
            }
        }
    }
    if ($Result.command -eq 'session' -and $text -match '^(.*)Started (\w+) in ([0-9a-f]{12})\.(.*)$') {
        $text = "$($Matches[1])Started $(Get-SwAgentLabel $Matches[2]) in session $($Matches[3]).$($Matches[4])"
    }
    $view = Split-SwStep -Text $text
    if ($view.Step) { $steps += $view.Step }
    $indent = (Get-SwGlyph $glyph $Capabilities) + ' '
    foreach ($line in @(Split-SwTextLine -Text (ConvertTo-SwPlainText -Text $view.Text) -Width ($Width - 2))) {
        (Format-SwText -Text $indent -Token $token -Capabilities $Capabilities) + $line
        $indent = '  '
    }
    # A path alone on its line is easy to copy.
    if ($Result.command -eq 'worktree' -and $Result.data.path) { '  ' + (Format-SwText -Text $Result.data.path -Token dim -Capabilities $Capabilities) }
    Format-SwStep -Step $steps -Capabilities $Capabilities
}

function Get-SwClosestCommand {
    param([string]$Word, [string[]]$Name)
    # Count changed, missing, extra and swapped letters. Two are a typing error, more are a guess.
    if (!$Word -or $Word.Length -gt 24) { return '' }
    $Word = $Word.ToLowerInvariant()
    $best = ''
    $least = [Math]::Min(2,[int][Math]::Floor($Word.Length / 2)) + 1
    foreach ($item in $Name) {
        if ($Word.Length -ge 3 -and $item.StartsWith($Word)) { return $item }
        $grid = New-Object 'int[,]' ($Word.Length + 1),($item.Length + 1)
        for ($i = 0; $i -le $Word.Length; $i++) { $grid[$i,0] = $i }
        for ($j = 0; $j -le $item.Length; $j++) { $grid[0,$j] = $j }
        for ($i = 1; $i -le $Word.Length; $i++) {
            for ($j = 1; $j -le $item.Length; $j++) {
                $cost = [int]($Word[$i - 1] -ne $item[$j - 1])
                $above = $grid[($i - 1),$j] + 1
                $before = $grid[$i,($j - 1)] + 1
                $value = $grid[($i - 1),($j - 1)] + $cost
                if ($above -lt $value) { $value = $above }
                if ($before -lt $value) { $value = $before }
                if ($i -gt 1 -and $j -gt 1 -and $Word[$i - 1] -eq $item[$j - 2] -and $Word[$i - 2] -eq $item[$j - 1]) {
                    $swapped = $grid[($i - 2),($j - 2)] + 1
                    if ($swapped -lt $value) { $value = $swapped }
                }
                $grid[$i,$j] = $value
            }
        }
        if ($grid[$Word.Length,$item.Length] -lt $least) { $least = $grid[$Word.Length,$item.Length]; $best = $item }
    }
    return $best
}

function Get-SwCommandHint {
    param([AllowEmptyCollection()][string[]]$Arguments, $Capabilities)
    # What the user probably meant, for the card and for plain text.
    $hint = @{ title=''; text=''; steps=@() }
    # Name only the first word. The rest can be private text.
    $names = @(Get-SwHelpTopic)
    $word = ''
    $prior = ''
    foreach ($item in $Arguments) {
        if ($item -and !$item.StartsWith('-') -and $prior -notin '--log-level','--provider','--scope','--manifest') { $word = $item; break }
        $prior = $item
    }
    if ($word -and $word -notin $names) {
        $hint.title = 'Unknown command'
        $hint.text = "$(Limit-SwText -Text $word -Limit 40 -Mark (Get-SwGlyph more $Capabilities)) is not a ShellWave command."
        # People type the agent or the action alone. Only known words are repeated.
        $agents = (Invoke-SwAuth -Context @{ Operands=@('list'); Options=@{} }).data.agents
        $agent = @($Arguments | Where-Object { $_ -in $agents.agent })[0]
        $action = @{ start='session start'; run='session start'; open='session start'; login='auth login' }[$word]
        if ($word -in $agents.agent) { $action = 'session start'; $hint.text = "$(Get-SwAgentLabel $word.ToLowerInvariant()) is an agent, not a command." }
        $close = ''
        if ($action) {
            if (!$agent) { $agent = (Get-SwSetupPlan -Agents $agents).selected }
            if (!$agent) { $agent = 'claude' }
            $hint.steps += @{ label='Did you mean'; command="shellwave $action $($agent.ToLowerInvariant())" }
        } else { $close = Get-SwClosestCommand -Word $word -Name $names }
        # These do nothing without an action, a name or text.
        if ($close -in 'session','auth','config','apply','ask','explain','compare','team') { $close = "help $close" }
        if ($close) { $hint.steps += @{ label='Closest match'; command="shellwave $close" } }
    } elseif ($word) {
        $hint.text = "$($word.ToLowerInvariant()) does not take the words after it."
        $hint.steps += @{ label='How to use it'; command="shellwave help $($word.ToLowerInvariant())" }
    }
    return $hint
}

function Format-SwErrorCard {
    param($Result, [AllowEmptyCollection()][string[]]$Arguments, [switch]$Unread, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $title = @{ 1='Did not finish'; 2='Check the command'; 3='Not available'; 6='Administrator rights needed' }[[int]$Result.exitCode]
    $view = Split-SwStep -Text $Result.message
    $text = $view.Text
    $steps = @()
    if ($Result.message -match '^Unknown command') {
        $hint = Get-SwCommandHint -Arguments $Arguments -Capabilities $Capabilities
        if ($hint.title) { $title = $hint.title }
        if ($hint.text) { $text = $hint.text }
        $steps += $hint.steps
    } elseif ($Result.data.status -in 'failed','timeout' -and $Result.data.agent) { $title = "$(Get-SwAgentLabel $Result.data.agent) did not answer" }
    if ($view.Step) { $steps += $view.Step }
    $status = @()
    if ($Unread) { $status = @('Nothing was run','dim') }
    Format-SwNoticeCard -Title @(@("$(Get-SwGlyph error $Capabilities) ",'error'),@($title,'heading')) -Status $status -Text $text @page
    Format-SwStep -Step $steps -Capabilities $Capabilities
}

function Get-SwHelpTopic {
    param([string]$Name)
    # Every command by name, or the syntax, description and options of one.
    if (!$script:SwHelpTable) {
        $package = 'Provider','Manifest','Yes','WhatIf'
        $script:SwHelpTable = [ordered]@{
            'status' = @{ usage=,@('status','Show the installed ShellWave components') }
            'doctor' = @{ usage=,@('doctor','Check this PC and say what to fix'); options=@('Provider') }
            'stats' = @{ usage=,@('stats','Count installed components and saved failure reports') }
            'install' = @{ usage=,@('install [desktop] [connect] [--manifest PATH]','Install components'); options=$package }
            'update' = @{ usage=,@('update [desktop] [connect] [--manifest PATH]','Update installed components'); options=$package }
            'uninstall' = @{ usage=,@('uninstall [desktop] [connect] [--manifest PATH]','Remove components'); options=$package }
            'apply' = @{ usage=,@('apply PATH','Set up this PC from a manifest you trust'); options='Provider','Yes','WhatIf','Scope' }
            'export' = @{ usage=,@('export','Write a manifest of this PC to standard output') }
            'config' = @{ usage=,@('config list | get KEY | set KEY VALUE','Read or change provider, logLevel, ascii and noColor'); options='Scope','WhatIf' }
            'auth' = @{
                usage=@('auth list','Show the agents on this PC'),@('auth status AGENT','Check whether an agent is signed in'),
                    @('auth login AGENT','Open the agent''s own sign-in'),@('auth logout AGENT --yes','Sign out with the agent''s own command')
                options='DeviceAuth','Check','Yes','WhatIf'
            }
            'session' = @{
                usage=@('session start AGENT','Start an agent in this folder'),@('session list','Show your sessions'),
                    @('session attach ID | resume ID','Go back to a session'),@('session stop ID --yes | forget ID --yes','End a session, or remove it from the list'),
                    @('session rename ID NAME | note ID TEXT | find TEXT','Label sessions and find them again'),
                    @('session read ID | send ID TEXT | wait ID','Use a Herdr session from a script')
                options='Cwd','Backend','Worktree','Conversation','RequestId','Lines','Timeout','Notify','Yes','WhatIf'
            }
            'self-update' = @{ usage=,@('self-update [--managed]','Update this CLI from a pinned release'); options='Scope','Managed','WhatIf' }
            'version' = @{ usage=,@('version','Show the version') }
            'help' = @{ usage=,@('help [COMMAND] | help --all','Show the commands, or one command in full') }
        }
    }
    $table = Get-SwCommandSpec
    if (!$Name) { return @($table.Keys) + @($script:SwHelpTable.Keys) }
    if ($table.Contains($Name)) {
        $options = @($table[$Name].options)
        if ($Name -notin 'context','usage','shell-init') { $options += 'WhatIf' }
        return @{ usage=$table[$Name].usage; options=$options }
    }
    if ($script:SwHelpTable.Contains($Name)) { return @{ usage=$script:SwHelpTable[$Name].usage; options=@($script:SwHelpTable[$Name].options | Where-Object { $_ }) } }
}

function Get-SwHelpOption {
    param([AllowEmptyCollection()][string[]]$Key)
    # Syntax and meaning of each option, in the order given.
    $table = @{
        Workspace=@('--workspace PATH','Select team members from a Desktop profile')
        TextOnly=@('--text-only','Run outside the project with text access')
        Agent=@('--agent AGENT','Choose the agent'); Agents=@('--agents A,B','Name two to four agents'); Cwd=@('--cwd PATH','Use another folder')
        File=@('--file PATH','Read text from a file'); Prompt=@('--prompt NAME','Start from a saved prompt'); Edit=@('--edit','Let the agent change files. Needs a Git repository')
        Timeout=@('--timeout SECONDS','Set a time limit'); NoInput=@('--no-input','Ignore piped input'); Base=@('--base REF','Start from this branch, tag or commit')
        Staged=@('--staged','Use staged changes only'); Worktree=@('--worktree NAME','Start in a worktree, created when needed'); Days=@('--days N','Look back this many days, normally 30')
        Lines=@('--lines N','How many lines to read, normally 60'); Notify=@('--notify','Ring the bell when a wait ends'); Yes=@('--yes','Confirm, or accept the agreements')
        WhatIf=@('--what-if','Preview only, change nothing'); Provider=@('--provider NAME','Install with auto, winget or direct'); Manifest=@('--manifest PATH','Trusted installer details')
        Managed=@('--managed','Require a machine-approved signed release')
        Scope=@('--scope NAME','User for this account, Machine for this PC'); Backend=@('--backend NAME','Run in auto, herdr or foreground'); Conversation=@('--conversation ID','Continue this conversation')
        RequestId=@('--request-id KEY','Return the same session when repeated'); DeviceAuth=@('--device-auth','Sign in with a code on another device'); Check=@('--check','Test Goose. This sends a model request')
    }
    foreach ($item in $Key) { ,$table[$item] }
}

function Get-SwHelpText {
    param([string]$Name)
    # The plain form of help for one command.
    $topic = Get-SwHelpTopic -Name $Name
    foreach ($line in $topic.usage) { "shellwave $($line[0])"; "    $($line[1])" }
    if (!$topic.options.Count) { return }
    ''
    'Options'
    foreach ($line in Get-SwHelpOption -Key $topic.options) { '  {0,-20} {1}' -f $line[0],$line[1] }
}

function Format-SwHelpTopicCard {
    param([string]$Name, [int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $topic = Get-SwHelpTopic -Name $Name
    $only = $topic.usage.Count -eq 1
    $rows = @(foreach ($line in $topic.usage) {
        if ($only) { Format-SwNoteRow -Text $line[1] -Token '' @page; continue }
        foreach ($part in @(Split-SwTextLine -Text $line[0] -Width ($Width - 6))) { Format-SwNoteRow -Text $part -Token accent @page }
        Format-SwCardRow -Cells @(@('',4,''),@($line[1],0,'dim')) @page
    })
    Format-SwCard -Title @("shellwave $Name",'heading') -Rows $rows @page
    if ($topic.options.Count) {
        $rows = @(foreach ($line in Get-SwHelpOption -Key $topic.options) { Format-SwCardRow -Cells @(@('',2,''),@($line[0],22,'accent'),@($line[1],0,'')) @page })
        ''
        Format-SwCard -Title @('Options','heading') -Rows $rows @page
    }
    if ($only) {
        ''
        foreach ($line in @(Split-SwTextLine -Text "shellwave $($topic.usage[0][0])" -Width ($Width - 3))) { '   ' + (Format-SwText -Text $line -Token accent -Capabilities $Capabilities) }
    }
}

function Get-SwStartHere {
    # The few commands a new user needs, in order.
    ,@('shellwave','Open the dashboard')
    ,@('shellwave setup','Find your agents')
    ,@('shellwave session start claude','Open an agent here')
    ,@('shellwave ask "What is this?"','Ask about this folder')
}

function Get-SwHelpGroup {
    # Every command by purpose. help --all has the syntax.
    ,@('Ask','ask, explain, compare, review, commit-message')
    ,@('Sessions','session start, list, attach, resume, stop')
    ,@('','session find, rename, note, read, send, wait, forget')
    ,@('Agents','setup, auth, team, tasks, prompt, context, worktree')
    ,@('Records','history, usage, analytics')
    ,@('This PC','status, stats, doctor, config, shell-init, policy')
    ,@('','self-update, version')
    ,@('Desktop','install, update, uninstall, apply, export')
    ,@('','workspace, connect')
    ,@('Options','--json, --quiet, --no-color, --ascii, --what-if')
}

function Get-SwHelpOverview {
    # The plain form of help without a command name.
    'ShellWave CLI runs and keeps track of coding agents: Claude Code, Codex,'
    'Grok Build, OpenCode, Hermes and Goose.'
    ''
    'Start here'
    foreach ($line in Get-SwStartHere) { '  {0,-32} {1}' -f $line[0],$line[1] }
    ''
    'All commands'
    foreach ($line in Get-SwHelpGroup) { '  {0,-12} {1}' -f $line[0],$line[1] }
    ''
    'More help'
    '  {0,-32} {1}' -f 'shellwave help ask','One command in full'
    '  {0,-32} {1}' -f 'shellwave help --all','The complete syntax'
}

function Format-SwHelpCard {
    param([int]$Width, $Capabilities)
    $page = @{ Width=$Width; Capabilities=$Capabilities }
    $rows = @(foreach ($line in Get-SwStartHere) { Format-SwCardRow -Cells @(@('',2,''),@($line[0],33,'accent'),@($line[1],0,'')) @page })
    Format-SwCard -Title @('Start here','heading') -Status @("ShellWave $($ExecutionContext.SessionState.Module.Version)",'dim') -Rows $rows @page
    # The full catalogue is available with --all. Keep the overview on one
    # screen in an 80x24 terminal, including room for a shell prompt.
    if ($Width -lt 92 -or $Capabilities.height -lt 40) {
        $rows = @(foreach ($line in Get-SwHelpGroup) {
            $title = $line[0]
            foreach ($part in Split-SwTextLine -Text $line[1] -Width ($Width - 18)) {
                Format-SwCardRow -Cells @(@('',2,''),@($title,12,'accent'),@($part,0,'')) @page
                $title = ''
            }
        })
        Format-SwCard -Title @('All commands','heading') -Rows $rows @page
        Format-SwStep -Step @{ label='One command'; command='shellwave help ask' },@{ label='Full syntax'; command='shellwave help --all' } -Capabilities $Capabilities
        return
    }
    # Cards share a row in pairs, so both of a pair hold the same number of lines.
    $groups = @(
        @{ title='Ask your agents'; about='Read by default'; rows=@('ask','Ask about this folder'),@('explain','Explain an error'),@('compare','Ask several agents'),
            @('review','Check your Git changes'),@('commit-message','Draft, never commits'),@('--agent NAME','Choose who answers') }
        @{ title='Sessions'; about='shellwave session'; rows=@('start','Start an agent here'),@('list, find','See your sessions'),@('attach, resume','Go back to one'),
            @('read, send, wait','Use one in a script'),@('rename, note','Label one'),@('stop, forget','End or remove one') }
        @{ title='Agents and records'; about=''; rows=@('setup, auth','Find and sign in'),@('team, tasks','Coordinate agents'),@('prompt','Prompts to reuse'),
            @('worktree','A copy for an agent'),@('context','What an agent loads'),@('workspace','Desktop profiles'),@('analytics','Compare usage and cost'),
            @('history, usage','Past runs and tokens'),@('connect, policy','Remote PCs and limits') }
        @{ title='This PC'; about=''; rows=@('status','Installed components'),@('doctor','Check this PC'),@('stats','Local failure reports'),@('install, update','Desktop and Connect'),
            @('uninstall','Remove a component'),@('apply, export','Set up from a file'),@('config','Read or change options'),@('shell-init','PowerShell shortcuts'),
            @('self-update, version','The CLI itself') }
    )
    $options = @('--json','Data for scripts','--cwd PATH','Use another folder'),@('--quiet','Suppress output','--timeout SECONDS','Set a time limit'),
        @('--no-color, --ascii','Plain output','--what-if','Preview only')
    $page = @{ Capabilities=$Capabilities }
    $first = 21
    $size = [int][Math]::Floor(($Width - 2) / 2)
    $cards = @(foreach ($group in $groups) {
        $rows = @(foreach ($line in $group.rows) { Format-SwCardRow -Width $size -Cells @(@('',2,''),@($line[0],$first,'accent'),@($line[1],0,'')) @page })
        $status = @()
        if ($group.about) { $status = @($group.about,'dim') }
        ,@(Format-SwCard -Title @($group.title,'heading') -Status $status -Rows $rows -Width $size @page)
    })
    foreach ($i in 0,2) {
        ''
        for ($j = 0; $j -lt $cards[$i].Count; $j++) { "$($cards[$i][$j])$(' ' * ($Width - 2 * $size))$($cards[$i + 1][$j])" }
    }
    $rows = @(foreach ($line in $options) {
        Format-SwCardRow -Width $Width -Cells @(@('',2,''),@($line[0],21,'accent'),@($line[1],($size - 19),''),@($line[2],21,'accent'),@($line[3],0,'')) @page
    })
    ''
    Format-SwCard -Title @('Options','heading') -Rows $rows -Width $Width @page
    Format-SwStep -Step @{ label='One command in full'; command='shellwave help ask' },@{ label='Every command in full'; command='shellwave help --all' } @page
}

function Format-SwResultCard {
    param($Result, $Capabilities, [AllowEmptyCollection()][string[]]$Arguments, [switch]$Unread)
    # Returns nothing when the plain form is the right one.
    if (!$Capabilities.interactive -or $Capabilities.width -lt 61) { return }
    # The last column stays free, because some consoles wrap after filling it.
    $page = @{ Width=[Math]::Min(100,$Capabilities.width - 1); Capabilities=$Capabilities }
    $data = $Result.data
    $name = [string]$Result.command
    if ($name -in 'doctor' -and $data.checks) { return Format-SwDoctorCard -Result $Result @page }
    if ($name -in 'install','update','uninstall','apply' -and $data.operations) { return Format-SwPackageCard -Result $Result @page }
    if ($name -eq 'compare' -and $data.runs) { return Format-SwCompareCard -Result $Result @page }
    if ($Result.exitCode -notin 0,4,5) { return Format-SwErrorCard -Result $Result -Arguments $Arguments -Unread:$Unread @page }
    switch ($name) {
        { $_ -in 'version','export','shell-init','team','tasks','setup','workspace','policy','connect','analytics' } { return }
        { $_ -in 'ask','explain','review','commit-message' } { return Format-SwAnswerCard -Result $Result @page }
        'help' {
            if ($data.topic) { return Format-SwHelpTopicCard -Name $data.topic @page }
            if ($data.all) { return }
            return Format-SwHelpCard @page
        }
        'status' { return Format-SwStatusCard -Result $Result @page }
        'stats' { return Format-SwStatsCard -Result $Result @page }
        'config' {
            if ($Result.message -like 'provider=*') { return Format-SwConfigCard -Result $Result @page }
            # One value on its own is what the user asked for.
            if ($Result.message -match '^\w+ = ') { return }
        }
        'auth' { if ($data.agents) { return Format-SwAuthCard -Result $Result @page } }
        'session' {
            if ($data.text) { return }
            if ($null -ne $data.sessions) { return Format-SwSessionCard -Result $Result @page }
        }
        'history' { if ($null -ne $data.runs) { return Format-SwHistoryCard -Result $Result @page } }
        'usage' { return Format-SwUsageCard -Result $Result @page }
        'prompt' {
            if ($data.text) { return }
            if ($null -ne $data.prompts) { return Format-SwPromptCard -Result $Result @page }
        }
        'worktree' { if ($null -ne $data.worktrees) { return Format-SwWorktreeCard -Result $Result @page } }
        'context' { return Format-SwContextCard -Result $Result @page }
    }
    return Format-SwDoneLine -Result $Result @page
}
