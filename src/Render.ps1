# Keep restoration data private so it never appears in doctor output.
$script:swTerminalModes = @{}
$script:swLegacyScreens = @{}

function Get-SwConsoleInfo {
    $inputRedirected = $outputRedirected = $true
    $supportsVT = $readable = $false
    $background = ''
    $size = @{ Width = 0; Height = 0 }
    try {
        $inputRedirected = [Console]::IsInputRedirected
        $outputRedirected = [Console]::IsOutputRedirected
    } catch { $outputRedirected = $true }

    if (-not ($inputRedirected -or $outputRedirected)) {
        try { $background = [string]$Host.UI.RawUI.BackgroundColor } catch { $background = '' }
        try { $size = $Host.UI.RawUI.WindowSize } catch { $size = $null }
        try { $supportsVT = [bool]$Host.UI.SupportsVirtualTerminal } catch { $supportsVT = $false }
        try {
            $null = [Console]::KeyAvailable
            $readable = $true
        } catch { $readable = $false }
    }
    @{
        redirected = $inputRedirected -or $outputRedirected
        remote = $Host.Name -eq 'ServerRemoteHost'
        ise = $Host.Name -match 'ISE Host'
        readable = $readable
        supportsVT = $supportsVT
        width = if ($null -eq $size) { 0 } else { [int]$size.Width }
        height = if ($null -eq $size) { 0 } else { [int]$size.Height }
        background = $background
    }
}

function Get-SwTheme {
    param([string]$Background)
    # Terminals cannot report their background reliably, so an explicit choice
    # wins. COLORFGBG and the legacy console color are the only passive hints.
    if ($env:SHELLWAVE_THEME -in 'light','dark') { return $env:SHELLWAVE_THEME.ToLowerInvariant() }
    if ($env:COLORFGBG -match ';(\d+)$') {
        if ($Matches[1] -in '7','15') { return 'light' }
        return 'dark'
    }
    if (!$env:WT_SESSION -and $Background -in 'White','Gray') { return 'light' }
    return 'dark'
}

function Invoke-SwConsoleModeChange {
    param([IntPtr]$Handle, [uint32]$Mode)
    return [ShellWave.ConsoleMode]::SetConsoleMode($Handle, $Mode)
}

function Enable-SwVirtualTerminal {
    param($Capabilities)
    # Hosts that already support VT never need to compile interop code.
    try {
        if (-not ('ShellWave.ConsoleMode' -as [type])) {
            Add-Type -ErrorAction Stop -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace ShellWave {
    public static class ConsoleMode {
        [DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int id);
        [DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr handle, out uint mode);
        [DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr handle, uint mode);
    }
}
"@
        }
        $handle = [ShellWave.ConsoleMode]::GetStdHandle(-11)
        [uint32]$mode = 0
        if (-not [ShellWave.ConsoleMode]::GetConsoleMode($handle, [ref]$mode)) { return $false }
        # ENABLE_PROCESSED_OUTPUT | ENABLE_VIRTUAL_TERMINAL_PROCESSING
        if (($mode -band 5) -eq 5) { return $true }
        if (-not (Invoke-SwConsoleModeChange -Handle $handle -Mode ($mode -bor 5))) { return $false }
        $script:swTerminalModes[$Capabilities] = @{ handle = $handle; mode = $mode }
        return $true
    } catch { return $false }
}

function Restore-SwTerminal {
    param($Capabilities)
    if ($null -eq $Capabilities) { return }
    $saved = $script:swTerminalModes[$Capabilities]
    if ($saved) {
        if (-not (Invoke-SwConsoleModeChange -Handle $saved.handle -Mode $saved.mode)) { return }
        $script:swTerminalModes.Remove($Capabilities)
    }
}

function Get-SwCapabilities {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Frozen v1 function name')]
    [CmdletBinding()]
    param([hashtable]$Options)
    $info = Get-SwConsoleInfo
    $interactive = -not ($info.redirected -or $info.remote -or $info.ise -or
        $env:CI -or $env:TERM -eq 'dumb' -or $Options.Json -or $Options.Quiet)
    $caps = [pscustomobject]@{
        interactive = $interactive
        vt = $false
        colorDepth = 'none'
        glyphs = 'ascii'
        theme = Get-SwTheme -Background $info.background
        width = 80
        height = 24
        isRemoting = $info.remote
        isRedirected = $info.redirected
        canReadKey = $interactive -and $info.readable -and $info.width -gt 0 -and $info.height -gt 0
    }
    if ($info.width -gt 0) { $caps.width = $info.width }
    if ($info.height -gt 0) { $caps.height = $info.height }
    if (-not $interactive) { return $caps }

    $caps.vt = $info.supportsVT -or (Enable-SwVirtualTerminal -Capabilities $caps)
    if ($caps.vt -and -not ($Options.NoColor -or $env:NO_COLOR)) {
        $caps.colorDepth = '16'
        if ($env:WT_SESSION -or $env:COLORTERM -match '^(truecolor|24bit)$' -or $env:TERM -match 'direct|truecolor') {
            $caps.colorDepth = 'truecolor'
        } elseif ($env:TERM -match '256color') {
            $caps.colorDepth = '256'
        } elseif (!$env:TERM -and !$env:SSH_CONNECTION -and !$env:SSH_TTY) {
            # Every console host on the minimum supported build accepts 24-bit color.
            $caps.colorDepth = 'truecolor'
        }
    }
    if (-not $Options.Ascii) {
        $caps.glyphs = 'box'
        if ($caps.vt -and ($env:WT_SESSION -or $env:TERM -match 'xterm|screen|tmux|linux|color')) {
            $caps.glyphs = 'unicode'
        }
    }
    return $caps
}

# Two-cell characters, common emoji, surrogate pairs, combining marks and
# joiners. A match means the display width can differ from the string length.
$script:SwWide = '[\u1100-\u115f\u231a\u231b\u23e9-\u23ec\u23f0\u23f3\u25fd\u25fe\u2614\u2615\u2648-\u2653\u267f\u2693\u26a1' +
    '\u26aa\u26ab\u26bd\u26be\u26c4\u26c5\u26ce\u26d4\u26ea\u26f2\u26f3\u26f5\u26fa\u26fd\u2705\u270a\u270b\u2728\u274c\u274e' +
    '\u2753-\u2755\u2757\u2795-\u2797\u27b0\u27bf\u2b1b\u2b1c\u2b50\u2b55\u2e80-\ua4cf\uac00-\ud7a3\uf900-\ufaff\ufe10-\ufe1f\ufe30-\ufe6f\uff01-\uff60\uffe0-\uffe6\ud800-\udbff]'
$script:SwZero = '[\u0300-\u036f\u200b-\u200f\ufe00-\ufe0f\udc00-\udfff]'

function ConvertTo-SwPlainText {
    param([AllowEmptyString()][string]$Text)
    if ($Text -notmatch '[^\x20-\x7e]') { return $Text }
    # Strip CSI, OSC and remaining control characters, including C1 and bidi overrides.
    $clean = $Text -replace '(?:\x1b\]|\x9d)[^\x07\x1b\x9c]*(?:\x07|\x1b\\|\x9c)', ''
    $clean = $clean -replace '(?:\x1b\[|\x9b)[0-?]*[ -/]*[@-~]', ''
    return $clean -replace '[\p{Cc}\u2028-\u202e\u2066-\u2069]', ''
}

function Get-SwTextWidth {
    param([AllowEmptyString()][string]$Text)
    if ($Text -notmatch "$SwWide|$SwZero") { return $Text.Length }
    return $Text.Length + [regex]::Matches($Text,$SwWide).Count - [regex]::Matches($Text,$SwZero).Count
}

function Limit-SwText {
    param([AllowEmptyString()][string]$Text, [int]$Limit, [string]$Mark = '', [switch]$Tail)
    # Clip by display cells. Tail keeps the end, which identifies a long path.
    if ((Get-SwTextWidth -Text $Text) -le $Limit) { return $Text }
    if ($Limit -le $Mark.Length) { $Mark = '' }
    $room = [Math]::Max(0,$Limit - $Mark.Length)
    if ($Tail) {
        $start = $Text.Length
        $cells = 0
        while ($start -gt 0) {
            $step = 1
            if ($start -gt 1 -and [char]::IsLowSurrogate($Text[$start - 1])) { $step = 2 }
            $cells += Get-SwTextWidth -Text $Text.Substring($start - $step,$step)
            if ($cells -gt $room) { break }
            $start -= $step
        }
        return $Mark + $Text.Substring($start)
    }
    # A longer start is never narrower, so halve the range until it fits. A
    # surrogate pair counts on its first half, which keeps the pair together.
    $end = 0
    $over = $Text.Length + 1
    while ($over - $end -gt 1) {
        $middle = [int][Math]::Floor(($end + $over) / 2)
        if ((Get-SwTextWidth -Text $Text.Substring(0,$middle)) -le $room) { $end = $middle } else { $over = $middle }
    }
    return $Text.Substring(0,$end) + $Mark
}

function Format-SwText {
    param(
        [AllowEmptyString()][string]$Text,
        [ValidateSet('accent','ok','warn','error','dim','heading','tide','line','text')][string]$Token,
        $Capabilities,
        [int]$Limit = -1,
        [switch]$Highlight,
        [string]$Behind
    )
    $clean = ConvertTo-SwPlainText -Text $Text
    if ($Limit -ge 0) { $clean = Limit-SwText -Text $clean -Limit $Limit }
    if (-not $clean -or (-not $Token -and -not $Highlight) -or -not $Capabilities.vt -or $Capabilities.colorDepth -eq 'none') { return $clean }
    $style = Get-SwStyle -Token $Token -Depth $Capabilities.colorDepth -Theme $Capabilities.theme -Selected:$Highlight -Behind $Behind
    if ($style -notmatch '^[0-9;]+$') { return $clean }
    $esc = [char]27
    return "$esc[${style}m$clean$esc[0m"
}

function Format-SwRow {
    param([object[]]$Cells, [int]$Width, $Capabilities, [switch]$Selected, [switch]$Fill, [int]$Pad)
    # One row of aligned cells, each @(text, columns, token). Zero columns takes
    # the rest of the row. Measure display cells so wide names never break the grid.
    # Pad adds empty columns after the row, so text never touches a card's edge.
    $mark = Get-SwGlyph -Name more -Capabilities $Capabilities
    $color = $Capabilities.vt -and $Capabilities.colorDepth -ne 'none'
    $esc = [char]27
    $row = [Text.StringBuilder]::new()
    $used = 0
    foreach ($cell in $Cells) {
        $room = $Width - $used
        if ($room -le 0) { break }
        $size = $room
        $limit = $room
        if ($cell[1] -gt 0 -and $cell[1] -lt $room) { $size = $cell[1]; $limit = [Math]::Max(1,$size - 1) }
        $clean = Limit-SwText -Text (ConvertTo-SwPlainText -Text $cell[0]) -Limit $limit -Mark $mark
        $length = Get-SwTextWidth -Text $clean
        if ($cell[1] -gt 0) { $clean += ' ' * ($size - $length); $length = $size }
        $used += $length
        # The text is clean and measured here, so only add its style.
        $style = ''
        if ($color -and $clean -and ($cell[2] -or $Selected)) {
            $style = Get-SwStyle -Token $cell[2] -Depth $Capabilities.colorDepth -Theme $Capabilities.theme -Selected:$Selected
        }
        if ($style) { $null = $row.Append("$esc[${style}m$clean$esc[0m") } else { $null = $row.Append($clean) }
    }
    if (($Selected -or $Fill) -and $used -lt $Width + $Pad) {
        $null = $row.Append((Format-SwText -Text (' ' * ($Width + $Pad - $used)) -Capabilities $Capabilities -Highlight:$Selected))
    }
    return $row.ToString()
}

function Get-SwLineWidth {
    param([string]$Line)
    # For trusted, single-cell banner and navigation art only.
    return ($Line -replace '\x1b\[[0-9;]+m','').Length
}

function Format-SwScreenUpdate {
    param([string[]]$Rows, [string[]]$Previous, $Capabilities)
    # Address each changed row directly. Erase only the tail after its new
    # content, so a shorter line never leaves stale characters or flashes blank.
    $buffer = [Text.StringBuilder]::new()
    $esc = [char]27
    for ($i = 0; $i -lt $Rows.Count; $i++) {
        if ($Previous -and [string]::Equals($Rows[$i],$Previous[$i],[StringComparison]::Ordinal)) { continue }
        if (!$Capabilities.vt) { return $Rows -join [Environment]::NewLine }
        $null = $buffer.Append("$esc[$($i + 1);1H").Append($Rows[$i]).Append("$esc[K")
    }
    return $buffer.ToString()
}

function Write-SwScreen {
    param([string[]]$Rows, [string[]]$Previous, $Capabilities)
    $update = Format-SwScreenUpdate -Rows $Rows -Previous $Previous -Capabilities $Capabilities
    if (!$update) { return }
    if ($Capabilities.vt) {
        # Console.Out splits text into 256-character writes, so a terminal can
        # paint a partial frame. Send one write, bracketed as a synchronized
        # update. Hosts without that mode ignore it.
        $esc = [char]27
        $bytes = [Console]::OutputEncoding.GetBytes("$esc[?2026h$update$esc[?2026l")
        $stream = [Console]::OpenStandardOutput()
        $stream.Write($bytes,0,$bytes.Length)
        $stream.Flush()
        return
    }
    # Paint a complete, padded rectangle in a single call on legacy conhost.
    $null = Get-SwControl -Name home -Capabilities $Capabilities
    $saved = $script:swLegacyScreens[$Capabilities]
    $ui = $saved.ui
    $padded = [string[]]$Rows.Clone()
    $padded[0] = $padded[0].PadRight($saved.view.size.Width)
    $cells = $ui.NewBufferCellArray($padded, $ui.ForegroundColor, $ui.BackgroundColor)
    if ($cells.GetLength(1) -le $saved.view.size.Width -and $cells.GetLength(0) -le $saved.view.size.Height) {
        $ui.SetBufferContents($saved.view.origin, $cells)
    }
}

function Get-SwGlyph {
    param(
        [ValidateSet('ok','warn','error','info','selected','empty','pointer','line','strong','active','inactive','more',
            'side','topLeft','topRight','bottomLeft','bottomRight','joinLeft','joinRight')][string]$Name,
        $Capabilities
    )
    # Only use characters found in Cascadia Mono, so a font fallback never
    # changes their weight or width. The box set is limited to code page 437.
    $symbols = @{
        ok = '+'; warn = '!'; error = 'x'; info = 'i'; selected = '[x]'; empty = '[ ]'
        pointer = '>'; line = '-'; strong = '='; active = '*'; inactive = 'o'; more = '..'
        side = '|'; topLeft = '.'; topRight = '.'; bottomLeft = "'"; bottomRight = "'"; joinLeft = '|'; joinRight = '|'
    }
    if ($Capabilities.glyphs -eq 'unicode') {
        $symbols = @{
            ok = '✓'; warn = '!'; error = '×'; info = '•'; selected = '[✓]'; empty = '[ ]'
            pointer = '▌'; line = '─'; strong = '━'; active = '●'; inactive = '○'; more = '…'
            side = '│'; topLeft = '╭'; topRight = '╮'; bottomLeft = '╰'; bottomRight = '╯'; joinLeft = '├'; joinRight = '┤'
        }
    } elseif ($Capabilities.glyphs -eq 'box') {
        $symbols = @{
            ok = '√'; warn = '!'; error = 'x'; info = 'i'; selected = '[x]'; empty = '[ ]'
            pointer = '▌'; line = '─'; strong = '═'; active = '■'; inactive = '·'; more = '..'
            side = '│'; topLeft = '┌'; topRight = '┐'; bottomLeft = '└'; bottomRight = '┘'; joinLeft = '├'; joinRight = '┤'
        }
    }
    return $symbols[$Name]
}

function Get-SwMotionSetting {
    # Windows stores Settings > Accessibility > Animation effects as one bit.
    $mask = [Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Control Panel\Desktop','UserPreferencesMask',$null)
    if ($mask -is [byte[]] -and $mask.Length -gt 4) { return [bool]($mask[4] -band 2) }
    return $true
}

function Test-SwMotion {
    param($Capabilities)
    # Decoration only. Skip it where frames would crawl or motion is unwanted.
    if (!$Capabilities.vt -or $Capabilities.isRemoting -or $env:SSH_CONNECTION -or $env:SSH_TTY) { return $false }
    if ($env:SHELLWAVE_MOTION -in 'on','off') { return $env:SHELLWAVE_MOTION -eq 'on' }
    return (Get-SwMotionSetting)
}

function Get-SwLegacyConsole {
    @{ ui = $Host.UI.RawUI; visible = [Console]::CursorVisible }
}

function Invoke-SwCursorVisibility {
    param([bool]$Visible)
    [Console]::CursorVisible = $Visible
}

function Get-SwViewportSnapshot {
    param($UI)
    $origin = $UI.WindowPosition
    $size = $UI.WindowSize
    # Newlines return to buffer column zero. A horizontally scrolled window
    # would allow frame output to overwrite cells outside the saved rectangle.
    if ($null -eq $origin -or $origin.X -ne 0 -or $size.Width -le 0 -or $size.Height -lt 2) {
        throw 'Unsupported viewport.'
    }
    $rect = [System.Management.Automation.Host.Rectangle]::new(
        0, $origin.Y, ($size.Width - 1), ($origin.Y + $size.Height - 1))
    $cells = $UI.GetBufferContents($rect)
    if ($cells -isnot [System.Management.Automation.Host.BufferCell[,]] -or
        $cells.GetLength(0) -ne $size.Height -or $cells.GetLength(1) -ne $size.Width) {
        throw 'Incomplete viewport.'
    }
    @{ origin = $origin; size = $size; rect = $rect; cells = $cells }
}

function Restore-SwLegacyScreen {
    param($Capabilities)
    $saved = $script:swLegacyScreens[$Capabilities]
    if (!$saved) { return }
    $script:swLegacyScreens.Remove($Capabilities)
    $ui = $saved.ui
    try {
        $ui.SetBufferContents($saved.view.origin, $saved.view.cells)
    } finally {
        try { $ui.CursorPosition = $saved.cursor }
        finally {
            try { $ui.WindowPosition = $saved.origin }
            finally { Invoke-SwCursorVisibility -Visible $saved.visible }
        }
    }
}

function Get-SwControl {
    param(
        [ValidateSet('enter','leave','home','erase','reset')][string]$Name,
        $Capabilities
    )
    if (-not $Capabilities.interactive) { return '' }
    if ($Capabilities.vt) {
        $esc = [char]27
        switch ($Name) {
            enter { return "$esc[?1049h$esc[?25l" }
            leave { return "$esc[0m$esc[?25h$esc[?1049l" }
            home  { return "$esc[H" }
            erase { return "$esc[2J" }
            reset { return "$esc[0m" }
        }
    }
    # Capture only on TUI entry. A failed entry is followed by leave in the
    # caller's finally block, so never register a partial snapshot.
    $saved = $script:swLegacyScreens[$Capabilities]
    $guidance = '3: Cannot preserve this console. Use shellwave status or shellwave help.'
    try {
        if ($Name -eq 'enter') {
            if ($saved) { return '' }
            $saved = Get-SwLegacyConsole
            $saved.cursor = $saved.ui.CursorPosition
            if ($null -eq $saved.cursor -or $null -eq $saved.visible) { throw $guidance }
            $saved.view = Get-SwViewportSnapshot -UI $saved.ui
            $saved.origin = $saved.view.origin
            # Verify the array overload with unchanged cells before hiding the
            # cursor. Some hosts implement rectangle fill but cannot restore.
            $saved.ui.SetBufferContents($saved.origin, $saved.view.cells)
            $script:swLegacyScreens[$Capabilities] = $saved
            Invoke-SwCursorVisibility -Visible $false
        } elseif ($Name -eq 'leave') {
            Restore-SwLegacyScreen -Capabilities $Capabilities
        } elseif ($Name -in 'home','erase') {
            if (!$saved) { throw $guidance }
            $ui = $saved.ui
            if ($ui.WindowPosition -ne $saved.view.origin -or $ui.WindowSize -ne $saved.view.size) {
                # Restore the old overlap before capturing newly exposed cells.
                $ui.SetBufferContents($saved.view.origin, $saved.view.cells)
                $saved.view = Get-SwViewportSnapshot -UI $ui
            }
            if ($Name -eq 'home') {
                $ui.CursorPosition = $saved.view.origin
            } else {
                $cell = [System.Management.Automation.Host.BufferCell]::new(
                    ' ', $ui.ForegroundColor, $ui.BackgroundColor, 'Complete')
                $ui.SetBufferContents($saved.view.rect, $cell)
            }
        }
    } catch { throw $guidance }
    return ''
}

function Format-SwEdge {
    param([ValidateSet('top','join','bottom')][string]$Place, [object[]]$Left, [object[]]$Right, [int]$Width, $Capabilities)
    # The top or bottom of a card. Left and Right hold parts, each @(text, token).
    # The left part starts at column 3 and the right part ends 3 columns before
    # the edge. When space is short, the last right parts leave first.
    $corner = @{ top=@('topLeft','topRight'); join=@('joinLeft','joinRight'); bottom=@('bottomLeft','bottomRight') }[$Place]
    $line = Get-SwGlyph -Name line -Capabilities $Capabilities
    $more = Get-SwGlyph -Name more -Capabilities $Capabilities
    $start = Format-SwPartList -Part $Left -Limit ($Width - 8) -Mark $more -Capabilities $Capabilities
    $free = $Width - 4
    if ($start.Width) { $free -= $start.Width + 2 }
    $end = Format-SwPartList -Part $Right -Limit ($free - 3) -Capabilities $Capabilities
    if ($end.Width) { $free -= $end.Width + 2 }
    $head = (Get-SwGlyph -Name $corner[0] -Capabilities $Capabilities) + $line
    $tail = $line + (Get-SwGlyph -Name $corner[1] -Capabilities $Capabilities)
    $middle = $line * [Math]::Max(0,$free)
    $row = ''
    if ($start.Width) { $row = (Format-SwText -Text $head -Token line -Capabilities $Capabilities) + " $($start.Text) "; $head = '' }
    if (!$end.Width) { return $row + (Format-SwText -Text "$head$middle$tail" -Token line -Capabilities $Capabilities) }
    return $row + (Format-SwText -Text "$head$middle" -Token line -Capabilities $Capabilities) + " $($end.Text) " +
        (Format-SwText -Text $tail -Token line -Capabilities $Capabilities)
}

function Format-SwPartList {
    param([object[]]$Part, [int]$Limit, [string]$Mark, $Capabilities)
    # Join styled parts, or one @(text, token). Without a mark, a part that does
    # not fit is left out whole, and so are the parts after it.
    if ($Part.Count -eq 2 -and $Part[0] -is [string]) { $Part = @(,$Part) }
    $text = ''
    $used = 0
    foreach ($item in $Part) {
        if (!$item) { continue }
        $clean = ConvertTo-SwPlainText -Text $item[0]
        if ($used + (Get-SwTextWidth -Text $clean) -gt $Limit) {
            if (!$Mark) { break }
            $clean = Limit-SwText -Text $clean -Limit ($Limit - $used) -Mark $Mark
        }
        if (!$clean) { continue }
        $text += Format-SwText -Text $clean -Token $item[1] -Capabilities $Capabilities
        $used += Get-SwTextWidth -Text $clean
    }
    return @{ Text=$text; Width=$used }
}

function Format-SwCardRow {
    param([object[]]$Cells, [int]$Width, $Capabilities, [switch]$Selected)
    # The inside of one card row. Width is the whole card. Cells start with the
    # selection bar, so a mark lands on column 3 and a name on column 5.
    return Format-SwRow -Cells $Cells -Width ($Width - 4) -Pad 2 -Fill -Selected:$Selected -Capabilities $Capabilities
}

function Format-SwCard {
    param([object[]]$Title, [object[]]$Status, [AllowEmptyCollection()][AllowEmptyString()][string[]]$Rows, [object[]]$Footer, [object[]]$FooterStatus,
        [int]$Width, [int]$Height, [switch]$Air, $Capabilities)
    # Rows come from Format-SwCardRow. An empty string is a blank row. Height
    # adds blank rows, so cards side by side end on the same line.
    $side = Format-SwText -Text (Get-SwGlyph -Name side -Capabilities $Capabilities) -Token line -Capabilities $Capabilities
    $blank = $side + (' ' * ($Width - 2)) + $side
    Format-SwEdge -Place top -Left $Title -Right $Status -Width $Width -Capabilities $Capabilities
    $used = 2
    if ($Air) { $blank; $used++ }
    foreach ($row in $Rows) {
        if ($row) { "$side$row$side" } else { $blank }
        $used++
    }
    if ($Air) { $blank; $used++ }
    for (; $used -lt $Height; $used++) { $blank }
    Format-SwEdge -Place bottom -Left $Footer -Right $FooterStatus -Width $Width -Capabilities $Capabilities
}
