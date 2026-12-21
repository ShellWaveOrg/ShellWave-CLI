# Keep restoration data private so it never appears in doctor output.
$script:swTerminalModes = @{}
$script:swLegacyScreens = @{}

function Get-SwConsoleInfo {
    $inputRedirected = $outputRedirected = $true
    $supportsVT = $readable = $false
    $size = @{ Width = 0; Height = 0 }
    try {
        $inputRedirected = [Console]::IsInputRedirected
        $outputRedirected = [Console]::IsOutputRedirected
    } catch { $outputRedirected = $true }

    if (-not ($inputRedirected -or $outputRedirected)) {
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
    }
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

function Format-SwText {
    param(
        [AllowEmptyString()][string]$Text,
        [ValidateSet('accent','ok','warn','error','dim','heading')][string]$Token,
        $Capabilities,
        [int]$Limit = -1,
        [switch]$Highlight
    )
    # Strip CSI, OSC and remaining control characters, including C1 and bidi overrides.
    $clean = $Text -replace '(?:\x1b\]|\x9d)[^\x07\x1b\x9c]*(?:\x07|\x1b\\|\x9c)', ''
    $clean = $clean -replace '(?:\x1b\[|\x9b)[0-?]*[ -/]*[@-~]', ''
    $clean = $clean -replace '[\p{Cc}\u2028-\u202e\u2066-\u2069]', ''
    if ($Limit -ge 0) {
        # Reserve two cells for wide characters in paths and log messages.
        $wide = '[\u1100-\u115f\u2e80-\ua4cf\uac00-\ud7a3\uf900-\ufaff\ufe10-\ufe6f\uff01-\uff60\uffe0-\uffe6]'
        if ($clean -match $wide) {
            $cells = 0
            for ($i = 0; $i -lt $clean.Length; $i++) {
                $cells++
                if ($clean[$i] -match $wide) { $cells++ }
                if ($cells -gt $Limit) { $Limit = $i; break }
            }
        }
        if ($clean.Length -gt $Limit) {
            if ($Limit -gt 0 -and [char]::IsHighSurrogate($clean[$Limit - 1])) { $Limit-- }
            $clean = $clean.Substring(0,$Limit)
        }
    }
    if (-not $clean -or -not $Token -or -not $Capabilities.vt -or $Capabilities.colorDepth -eq 'none') { return $clean }
    $style = Get-SwStyle -Token $Token -Depth $Capabilities.colorDepth
    if ($style -notmatch '^[0-9;]+$') { return $clean }
    if ($Highlight) { $style = "7;$style" }
    $esc = [char]27
    return "$esc[${style}m$clean$esc[0m"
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
        [Console]::Out.Write($update)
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
        [ValidateSet('ok','warn','error','info','selected','empty','pointer','line')][string]$Name,
        $Capabilities
    )
    $symbols = @{ ok = '+'; warn = '!'; error = 'x'; info = 'i'; selected = '[x]'; empty = '[ ]'; pointer = '>'; line = '-' }
    if ($Capabilities.glyphs -eq 'unicode') {
        $symbols = @{ ok = '✓'; warn = '⚠'; error = '✗'; info = 'ℹ'; selected = '☑'; empty = '☐'; pointer = '›'; line = '─' }
    } elseif ($Capabilities.glyphs -eq 'box') {
        $symbols.line = '─'
    }
    return $symbols[$Name]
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
