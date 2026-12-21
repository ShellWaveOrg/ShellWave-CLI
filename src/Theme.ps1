# Mint crest and blue shell from the Windows companion.
$script:SwPalette = @{
    truecolor = @{
        heading = '1;38;2;152;249;223'
        accent  = '38;2;100;192;255'
        dim     = '38;2;151;170;192'
        ok      = '38;2;70;222;202'
        warn    = '38;2;255;195;87'
        error   = '38;2;255;128;150'
    }
    '256' = @{
        heading = '1;38;5;122'
        accent  = '38;5;75'
        dim     = '38;5;146'
        ok      = '38;5;80'
        warn    = '38;5;221'
        error   = '38;5;210'
    }
    '16' = @{
        heading = '1;96'
        accent  = '96'
        dim     = '37'
        ok      = '92'
        warn    = '93'
        error   = '91'
    }
}

function Get-SwStyle {
    param([string]$Token, [string]$Depth)

    if ($script:SwPalette.ContainsKey($Depth)) {
        return [string]$script:SwPalette[$Depth][$Token]
    }
    return ''
}

function Get-SwBanner {
    param($Capabilities)

    $width = [Math]::Max(0, [int]$Capabilities.width)
    if ($width -lt 24) {
        return Format-SwText -Text ('ShellWave'.Substring(0, [Math]::Min(9, $width))) -Token heading -Capabilities $Capabilities
    }

    $title = 'ShellWave CLI'
    if ($width -lt 78) {
        return Format-SwText -Text "~>  $title" -Token heading -Capabilities $Capabilities
    }

    # The same four-line wordmark at two tracking widths. Each colon
    # separates letters, with a larger gap between the crest and the name.
    switch ($Capabilities.glyphs) {
        'unicode' {
            $rows = @(
                '     ▄████▄  :▄█████:██  ██:██████:██    :██    :██   ██:▄████▄:██  ██:██████'
                '   ▄██▀  ▀██ :██▄▄▄▄:██▄▄██:██▄▄  :██    :██    :██ ▄ ██:██▄▄██:██  ██:██▄▄  '
                ' ▄███  ▄█▀   : ▀▀▀██:██▀▀██:██▀▀  :██    :██    :██ █ ██:██▀▀██:▀█▄▄█▀:██▀▀  '
                '▀▀  ▀██████▀ :█████▀:██  ██:██████:██████:██████:▀██▀██▀:██  ██: ▀██▀ :██████'
            )
        }
        'box' {
            $rows = @(
                '     ╭────╮  :╭────:│   │:╭────:│    :│    :│     │:╭───╮:│   │:╭────'
                '   ╭─╯ ╭──╯  :╰───╮:├───┤:├──  :│    :│    :│  │  │:├───┤:│   │:├──  '
                ' ╭─╯   ╰╮    :    │:│   │:│    :│    :│    :│  │  │:│   │:╰╮ ╭╯:│    '
                '─╯  ╰───┴──╯ :────╯:│   │:╰────:╰────:╰────:╰──┴──╯:│   │: ╰─╯ :╰────'
            )
        }
        default {
            $rows = @(
                '      ____   : ____:     :_____:     :     :       : ___ :     :_____'
                '    /    _\  :/    :|   |:|    :|    :|    :|     |:/   \:\   /:|    '
                '  /    /     :\___ :|---|:|--- :|    :|    :|  |  |:|---|: \ / :|--- '
                '_/  \______/ :____/:|   |:|____:|____:|____: \_|_/ :|   |:  V  :|____'
            )
        }
    }
    $gap = if ($width -ge 100) { '  ' } else { ' ' }
    $tokens = @('heading', 'ok', 'accent', 'accent')
    $lines = for ($i = 0; $i -lt $rows.Count; $i++) {
        $line = $rows[$i].Replace(':', $gap).TrimEnd()
        Format-SwText -Text $line -Token $tokens[$i] -Capabilities $Capabilities
    }
    return $lines -join [Environment]::NewLine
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
            $solid = '█'
            $empty = '░'
        }
        $spinner = $frames[$Tick % $frames.Length]
        if ($Indeterminate) { $label = "$spinner" }
        else {
            $size = [Math]::Min(24, [int][Math]::Floor($width / 4))
            $filled = [int][Math]::Floor($percent * $size / 100)
            $bar = ($solid * $filled) + ($empty * ($size - $filled))
            $prefix = "$spinner [$bar] "
        }
    }
    $status = $prefix + $label
    if ($width -lt $status.Length) {
        if ($label.Trim().Length -le $width) { return $label.Trim() }
        return ''
    }
    $outputText = Format-SwText -Text $status -Token accent -Capabilities $Capabilities
    $space = $width - $status.Length - 1
    $message = ($Message -replace '\s+', ' ').Trim()
    if ($space -gt 0 -and $message) {
        $outputText += ' ' + (Format-SwText -Text $message -Token heading -Capabilities $Capabilities -Limit $space)
    }
    return $outputText
}
