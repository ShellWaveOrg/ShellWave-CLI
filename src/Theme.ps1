# Every color and piece of art lives here. Body text keeps the terminal's own
# foreground, so names, paths and results stay readable on any background.
# Set SHELLWAVE_THEME=light for terminals with a light background.
$script:SwPalette = @{
    dark = @{
        truecolor = @{
            heading = '1;38;2;152;249;223'
            tide    = '38;2;70;222;202'
            accent  = '38;2;100;192;255'
            dim     = '38;2;151;170;192'
            line    = '38;2;52;70;90'
            ok      = '38;2;93;228;180'
            warn    = '38;2;245;199;119'
            error   = '38;2;255;128;150'
            text    = '1;38;2;230;237;245'
            surface = '48;2;21;44;61'
        }
        '256' = @{
            heading = '1;38;5;122'
            tide    = '38;5;80'
            accent  = '38;5;75'
            dim     = '38;5;146'
            line    = '38;5;239'
            ok      = '38;5;79'
            warn    = '38;5;222'
            error   = '38;5;210'
            text    = '1;38;5;255'
            surface = '48;5;236'
        }
        '16' = @{
            heading = '1;96'
            tide    = '96'
            accent  = '94'
            dim     = '37'
            line    = '90'
            ok      = '92'
            warn    = '93'
            error   = '91'
            text    = '1;97'
        }
    }
    light = @{
        truecolor = @{
            heading = '1;38;2;0;107;94'
            tide    = '38;2;0;121;110'
            accent  = '38;2;0;92;168'
            dim     = '38;2;82;98;117'
            line    = '38;2;184;197;210'
            ok      = '38;2;0;116;78'
            warn    = '38;2;138;84;0'
            error   = '38;2;180;32;62'
            text    = '1;38;2;18;32;48'
            surface = '48;2;214;235;244'
        }
        '256' = @{
            heading = '1;38;5;23'
            tide    = '38;5;30'
            accent  = '38;5;25'
            dim     = '38;5;240'
            line    = '38;5;250'
            ok      = '38;5;29'
            warn    = '38;5;94'
            error   = '38;5;125'
            text    = '1;38;5;234'
            surface = '48;5;153'
        }
        '16' = @{
            heading = '1;36'
            tide    = '36'
            accent  = '34'
            dim     = '90'
            line    = '90'
            ok      = '32'
            warn    = '35'
            error   = '31'
            text    = '1;30'
        }
    }
}

function Get-SwStyle {
    param([string]$Token, [string]$Depth, [string]$Theme = 'dark', [switch]$Selected, [string]$Behind)

    if ($Theme -ne 'light') { $Theme = 'dark' }
    $colors = $script:SwPalette[$Theme][$Depth]
    if (!$colors) { return '' }
    if ($Behind) {
        # Reuse a foreground as the background of a two-color cell.
        $back = $colors[$Behind] -replace '^1;',''
        if ($back -match '^38;') { $back = $back -replace '^38','48' } else { $back = [string]([int]$back + 10) }
        return "$($colors[$Token]);$back"
    }
    if (!$Selected) { return [string]$colors[$Token] }
    # Sixteen colors have no quiet surface tone. One solid bar stays readable.
    if (!$colors.surface) { return '30;46' }
    if (!$Token) { $Token = 'text' }
    return "$($colors[$Token]);$($colors.surface)"
}

function Get-SwBrand {
    param($Capabilities)

    return (Format-SwText -Text Shell -Token heading -Capabilities $Capabilities) +
        (Format-SwText -Text Wave -Token accent -Capabilities $Capabilities)
}

# The ShellWave nautilus, one character per half-height pixel. s is the lit
# shell, t its shaded side and o the body. Eyes and ribs are gaps, so the art
# reads the same without color. Kick rows sweep the arms back for a jet stroke
# and blink rows close the eyes.
$script:SwNautilus = @{
    large = @{
        rows = @(
            '.....sssss.........'
            '...sss.ssss........'
            '..ss.ss.sss........'
            '.sss.s.ssssss......'
            '.s.ss.ssssssss....o'
            'ss.ss.sooooooo...oo'
            'tt..t.oooo.oo.o.oo.'
            'tttt..oooo.oo.ooo..'
            '.t..t.oooooooooo..o'
            '.tttt..ooo.oo.o..oo'
            '..tttt..ooo..oo.oo.'
            '....ttttooooooooo..'
        )
        kick = @{
            4 = '.s.ss.ssssssss.....'
            5 = 'ss.ss.sooooooo.....'
            6 = 'tt..t.oooo.oo.o..oo'
            7 = 'tttt..oooo.oo.oooo.'
            8 = '.t..t.oooooooooo...'
            9 = '.tttt..ooo.oo.o.ooo'
            10 = '..tttt..ooo..oooo..'
        }
        blink = @{ 6 = 'tt..t.ooooooooo.oo.' }
    }
    small = @{
        rows = @(
            '..sssss........'
            '.ss.ssss.......'
            's.ss.ssssss...o'
            'ss.s.ooo.oo.ooo'
            'tt.t.ooo.oo.oo.'
            't.tt.oooooooo..'
            '.tttt.ooo..o.oo'
            '...ttttoooooo..'
        )
        kick = @{
            2 = 's.ss.ssssss....'
            3 = 'ss.s.ooo.oo.oo.'
            4 = 'tt.t.ooo.oo.ooo'
            6 = '.tttt.ooo..ooo.'
        }
        blink = @{ 3 = 'ss.s.oooooooooo' }
    }
}
$script:SwWordmark = @(
    ' ▄▄▄▄▄ ▄▄            ▄▄ ▄▄:▄▄      ▄▄'
    '██     ██▄▄▄   ▄▄▄▄  ██ ██:██  ▄▄  ██  ▄▄▄▄  ▄▄  ▄▄  ▄▄▄▄'
    ' ▀▀▀█▄ ██  ██ ██▄▄██ ██ ██:██ ▄██▄ ██  ▄▄▄██ ██  ██ ██▄▄██'
    '▄▄▄▄█▀ ██  ██ ▀█▄▄▄▄ ██ ██:▀██▀  ▀██▀ ▀█▄▄██  ▀██▀  ▀█▄▄▄▄'
)
$script:SwLetters = $null
$script:SwBannerCache = @{}
# The nautilus swims in, its wave crosses the name and it blinks once.
$script:SwSwim = @{ arrive=700; wave=300; calm=1650; blink=1650; end=1800 }

function Get-SwLetterPixel {
    # Turn the wordmark's half blocks into columns of eight pixels, once.
    if ($script:SwLetters) { return $script:SwLetters }
    $script:SwLetters = @(foreach ($part in 0,1) {
        $token = 'so'[$part]
        $text = @($script:SwWordmark | ForEach-Object { $_.Split(':')[$part] })
        $size = ($text | Measure-Object -Property Length -Maximum).Maximum
        for ($x = 0; $x -lt $size; $x++) {
            $column = [char[]]::new(8)
            for ($y = 0; $y -lt 4; $y++) {
                $cell = if ($x -lt $text[$y].Length) { $text[$y][$x] } else { ' ' }
                $column[2 * $y] = if ($cell -in '▀','█') { $token } else { '.' }
                $column[2 * $y + 1] = if ($cell -in '▄','█') { $token } else { '.' }
            }
            [string]::new($column)
        }
        if (!$part) { '........'; '........' }
    })
    return $script:SwLetters
}

function Get-SwBanner {
    param($Capabilities, [int]$Elapsed = -1, [switch]$Alone)
    # Alone draws the large nautilus without the name, for a card beside it.
    $width = [Math]::Max(0, [int]$Capabilities.width)
    if (!$Alone -and $width -lt 24) {
        return Format-SwText -Text ('ShellWave'.Substring(0, [Math]::Min(9, $width))) -Token heading -Capabilities $Capabilities
    }
    if (!$Alone -and $width -lt 76) {
        $mark = if ($Capabilities.glyphs -eq 'ascii') { '~' } else { '≈' }
        return (Format-SwText -Text $mark -Token tide -Capabilities $Capabilities) + ' ' + (Get-SwBrand -Capabilities $Capabilities)
    }
    if ($Elapsed -ge $script:SwSwim.end) { $Elapsed = -1 }
    $size = if ($Alone -or ($width -ge 82 -and $Capabilities.height -ge 26)) { 'large' } else { 'small' }
    $key = "$size $Alone $($Capabilities.glyphs) $($Capabilities.vt) $($Capabilities.colorDepth) $($Capabilities.theme)"
    if ($Elapsed -lt 0 -and $script:SwBannerCache[$key]) { return $script:SwBannerCache[$key] }

    # The nautilus swims in from the left in two strokes, facing the name.
    $sprite = $script:SwNautilus[$size]
    $high = $sprite.rows.Count
    # Nothing has swum into view yet. Skip the drawing, so the first screen appears sooner.
    if (!$Elapsed) { return [Environment]::NewLine * ($high / 2 - 1) }
    $letters = @()
    if (!$Alone) { $letters = Get-SwLetterPixel }
    $long = $sprite.rows[0].Length
    $first = $long + $(if ($size -eq 'large') { 3 } else { 2 })
    $total = $first + $letters.Count
    if ($Alone) { $total = $long }
    $left = 0
    $pose = @{}
    $crest = $total
    $moving = $Elapsed -ge 0 -and $Elapsed -lt $script:SwSwim.calm
    if ($Elapsed -ge 0) {
        $time = [Math]::Min(1.0,$Elapsed / $script:SwSwim.arrive)
        $stroke = [Math]::Sin(4 * [Math]::PI * $time)
        $left = -[int][Math]::Round($long * [Math]::Pow(1 - $time,1.8))
        # The wave leaves the nautilus and rolls on past the last letter.
        if ($moving) { $crest = $first + [int][Math]::Floor(($Elapsed - $script:SwSwim.wave) / 15) }
        if ($time -lt 1 -and $stroke -gt 0) { $pose = $sprite.kick }
        elseif ($Elapsed -ge $script:SwSwim.blink) { $pose = $sprite.blink }
    }

    $grid = @(for ($y = 0; $y -lt $high; $y++) { ,('.' * $total).ToCharArray() })
    $top = ($high - 8) / 2
    $reach = if ($top) { 3 } else { 2 }
    for ($i = 0; $i -lt $letters.Count; $i++) {
        $x = $first + $i
        $age = $crest - $x
        # Letters surface as the crest reaches them, then settle behind it.
        if ($age -lt 0) { continue }
        $shift = $top
        if ($moving) { $shift += [int][Math]::Round($reach * [Math]::Cos($age / 3.5) * [Math]::Exp(-$age / 16)) }
        $column = $letters[$i]
        for ($y = 0; $y -lt 8; $y++) {
            $row = $y + $shift
            if ($column[$y] -ne '.' -and $row -ge 0 -and $row -lt $high) { $grid[$row][$x] = $column[$y] }
        }
    }
    if ($moving) {
        # Bubbles rise behind the crest in the gaps between letters.
        foreach ($x in 25,35,48,56,65,74) {
            $age = $crest - $x
            $row = $high - 1 - [int][Math]::Floor($age / 2)
            if ($age -ge 0 -and $x -lt $total -and $row -ge 0 -and $grid[$row][$x] -eq '.') { $grid[$row][$x] = 't' }
        }
    }
    for ($y = 0; $y -lt $high; $y++) {
        $line = if ($pose[$y]) { $pose[$y] } else { $sprite.rows[$y] }
        for ($i = 0; $i -lt $long; $i++) {
            if ($line[$i] -ne '.' -and $left + $i -ge 0) { $grid[$y][$left + $i] = $line[$i] }
        }
    }

    # Two pixels share a cell, upper over lower. These three block characters
    # exist in every Windows console font, including legacy raster fonts.
    $both,$upper,$lower = '█','▀','▄'
    if ($Capabilities.glyphs -eq 'ascii') { $both,$upper,$lower = '8','"','o' }
    $paint = $Capabilities.vt -and $Capabilities.colorDepth -ne 'none' -and $Capabilities.glyphs -ne 'ascii'
    $names = @{ s='heading'; t='tide'; o='accent' }
    $lines = for ($y = 0; $y -lt $high; $y += 2) {
        $line = [Text.StringBuilder]::new()
        $run = [Text.StringBuilder]::new()
        $ink = ''
        $a = $grid[$y]
        $b = $grid[$y + 1]
        for ($x = 0; $x -lt $total; $x++) {
            $over = $a[$x]
            $under = $b[$x]
            if ($over -eq '.' -and $under -eq '.') { $null = $run.Append(' '); continue }
            $next = [string]$over
            $cell = $both
            if ($over -eq '.') { $next = [string]$under; $cell = $lower }
            elseif ($under -eq '.') { $cell = $upper }
            elseif ($over -ne $under -and $paint) { $next = "$over$under"; $cell = $upper }
            if ($next -ne $ink) {
                if ($ink) { $null = $line.Append((Format-SwPixelRun -Text $run.ToString() -Ink $ink -Name $names -Capabilities $Capabilities)) }
                else { $null = $line.Append($run.ToString()) }
                $null = $run.Clear()
                $ink = $next
            }
            $null = $run.Append($cell)
        }
        if ($ink) { $null = $line.Append((Format-SwPixelRun -Text $run.ToString().TrimEnd() -Ink $ink -Name $names -Capabilities $Capabilities)) }
        $line.ToString()
    }
    $art = $lines -join [Environment]::NewLine
    if ($Elapsed -lt 0) { $script:SwBannerCache[$key] = $art }
    return $art
}

function Format-SwPixelRun {
    param([string]$Text, [string]$Ink, $Name, $Capabilities)
    # Two inks put the lower pixel's color behind the upper half block. Keep
    # trailing gaps outside that run so they never show a background.
    $clean = $Text.TrimEnd()
    $gap = ' ' * ($Text.Length - $clean.Length)
    $behind = ''
    if ($Ink.Length -gt 1) { $behind = $Name[[string]$Ink[1]] }
    return (Format-SwText -Text $clean -Token $Name[[string]$Ink[0]] -Behind $behind -Capabilities $Capabilities) + $gap
}

function Format-SwProgress {
    param($Capabilities, [string]$Message, [int]$Percent, [int]$Tick, [switch]$Indeterminate)

    $percent = [Math]::Max(0, [Math]::Min(100, $Percent))
    $label = '{0,3}%' -f $percent
    $width = [Math]::Max(0, [int]$Capabilities.width)
    $prefix = ''
    if ($Capabilities.interactive -and $width -ge 24) {
        $frames = '|/-\'
        $solid = '#'
        $empty = '-'
        if ($Capabilities.glyphs -eq 'unicode') {
            $frames = '⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
            $solid = '━'
            $empty = '─'
        }
        $spinner = $frames[$Tick % $frames.Length]
        if ($Indeterminate) { $label = "$spinner" }
        else {
            $size = [Math]::Min(24, [int][Math]::Floor($width / 4))
            $filled = [int][Math]::Floor($percent * $size / 100)
            $bar = ($solid * $filled) + ($empty * ($size - $filled))
            $prefix = "$spinner $bar "
        }
    }
    $status = $prefix + $label
    if ($width -lt $status.Length) {
        if ($label.Trim().Length -le $width) { return $label.Trim() }
        return ''
    }
    $outputText = Format-SwText -Text $status -Token tide -Capabilities $Capabilities
    $space = $width - $status.Length - 1
    $message = ($Message -replace '\s+', ' ').Trim()
    if ($space -gt 0 -and $message) {
        $outputText += ' ' + (Format-SwText -Text $message -Token dim -Capabilities $Capabilities -Limit $space)
    }
    return $outputText
}
