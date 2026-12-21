# Mint crest and blue shell from the Windows companion.
$script:SwPalette = @{
    truecolor = @{
        heading = '1;38;2;130;242;221'
        accent  = '38;2;2;152;211'
        dim     = '38;2;115;145;177'
        ok      = '38;2;56;204;189'
        warn    = '38;2;255;195;87'
        error   = '38;2;255;128;150'
    }
    '256' = @{
        heading = '1;38;5;122'
        accent  = '38;5;32'
        dim     = '38;5;67'
        ok      = '38;5;80'
        warn    = '38;5;221'
        error   = '38;5;210'
    }
    '16' = @{
        heading = '1;96'
        accent  = '94'
        dim     = '90'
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
    if ($width -lt 70) {
        return Format-SwText -Text "~>  $title" -Token heading -Capabilities $Capabilities
    }

    # Keep the wave and lettering on the same baseline in each font.
    switch ($Capabilities.glyphs) {
        'unicode' {
            $rows = @(
                '     ▄████▄     ▄████ █   █ █████ █     █     █   █  ▄█▄  █   █ █████'
                '   ▄██▀ ▄▀▀     ▀▀▀▀▄ █▄▄▄█ █▄▄   █     █     █ █ █ █▄▄▄█ █   █ █▄▄'
                '▁▄███▄▂▁▂▄█▀    ████▀ █   █ █████ █████ █████ ▀█▀█▀ █   █  ▀█▀  █████'
            )
            $rule = '━'
        }
        'box' {
            $rows = @(
                '     ┌────┐     ┌──── │   │ ┌──── │     │     │   │ ┌───┐ │   │ ┌────'
                '   ┌─┘ ┌──┘     └───┐ ├───┤ ├──   │     │     │ │ │ ├───┤ │   │ ├──'
                '───┘   └────┘   ────┘ │   │ └──── └──── └──── └─┴─┘ │   │  ╲─╱  └────'
            )
            $rule = '─'
        }
        default {
            $rows = @(
                '      ___        ____ |   | _____ |     |     |   |  ___  \   / _____'
                '    /   _\      |____ |___| |___  |     |     | | | /___\  \ /  |___'
                '___/   \____/   ____| |   | |____ |____ |____ |_|_| |   |   V   |____'
            )
            $rule = '-'
        }
    }
    # Mint, teal, blue. Render owns the terminal control sequences.
    $tokens = @('heading', 'ok', 'accent')
    $lines = for ($i = 0; $i -lt $rows.Count; $i++) {
        Format-SwText -Text $rows[$i] -Token $tokens[$i] -Capabilities $Capabilities
    }
    if ($width -ge 100) {
        $title += '    /    Desktop + Connect'
    }
    $footer = ($rule * 13) + '   ' + $title
    $lines += Format-SwText -Text $footer -Token dim -Capabilities $Capabilities
    return $lines -join [Environment]::NewLine
}

function Format-SwProgress {
    param($Capabilities, [string]$Message, [int]$Percent, [int]$Tick)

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
        $size = [Math]::Min(24, [int][Math]::Floor($width / 4))
        $filled = [int][Math]::Floor($percent * $size / 100)
        $bar = ($solid * $filled) + ($empty * ($size - $filled))
        $prefix = '{0} [{1}] ' -f $frames[$Tick % $frames.Length], $bar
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
        if ($message.Length -gt $space) {
            if ([char]::IsHighSurrogate($message[$space - 1])) { $space-- }
            $message = $message.Substring(0, $space)
        }
        $outputText += ' ' + (Format-SwText -Text $message -Token heading -Capabilities $Capabilities)
    }
    return $outputText
}
