# Run in a fresh process. Exercise the command in a real Windows pseudoconsole,
# including when this script itself has no console (for example on a CI runner).
[CmdletBinding()]
param([string]$Root)

$ErrorActionPreference = 'Stop'
if (!$Root) { $Root = Split-Path $PSScriptRoot -Parent }
if (!('ShellWave.Verification.TestConsole' -as [type])) {
    Add-Type -Path "$PSScriptRoot\TestConsole.cs"
}

function Wait-SwFrame {
    param($Terminal, [string]$Marker, [int]$Offset = 0, [string]$After)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    do {
        $frame = $Terminal.Read().Substring($Offset) -replace '\x1b\[[0-9;:]*m',''
        $start = 0
        if ($After) {
            $at = $frame.IndexOf($After,[StringComparison]::Ordinal)
            if ($at -lt 0) { Start-Sleep -Milliseconds 25; continue }
            $start = $at + $After.Length
        }
        if ($frame.IndexOf($Marker,$start,[StringComparison]::Ordinal) -ge 0) { return }
        Start-Sleep -Milliseconds 25
    } while ($watch.ElapsedMilliseconds -lt 15000)
    throw "Timed out waiting for terminal text '$Marker'."
}

$Root = (Get-Item -LiteralPath $Root).FullName
$state = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$old = @{}
foreach ($key in 'PATH','CI','TERM','APPDATA','LOCALAPPDATA','PROGRAMDATA','SHELLWAVE_PS',
    'NO_COLOR','SHELLWAVE_THEME','SHELLWAVE_MOTION','SHELLWAVE_PROVIDER','SHELLWAVE_ASCII','SHELLWAVE_LOG_LEVEL','SHELLWAVE_NO_COLOR') {
    $old[$key] = [Environment]::GetEnvironmentVariable($key)
}
try {
    $null = [IO.Directory]::CreateDirectory($state)
    $env:CI = $env:NO_COLOR = $env:SHELLWAVE_THEME = $null
    $env:TERM = 'xterm-256color'
    $env:APPDATA = $env:LOCALAPPDATA = $env:PROGRAMDATA = $state
    $env:PATH = "$Root;$env:PATH"
    $env:SHELLWAVE_PS = (Get-Process -Id $PID).Path
    $env:SHELLWAVE_PROVIDER = 'direct'
    $env:SHELLWAVE_ASCII = 'false'
    $env:SHELLWAVE_NO_COLOR = 'false'
    $env:SHELLWAVE_LOG_LEVEL = 'info'
    $terminal = [ShellWave.Verification.TestConsole]::new($Root,$true)
    try {
        if ($terminal.Finish() -ne 0) { throw 'Interactive version failed.' }
        $ms = $terminal.FirstTitleMs
        $version = (Import-PowerShellDataFile "$Root\ShellWave.psd1").ModuleVersion
        $trace = $terminal.Read()
        $titleAt = $trace.IndexOf("ShellWave CLI $version")
        if ($ms -le 0 -or $titleAt -lt 0 -or $trace.IndexOf('▀▀▀█▄') -le $titleAt) {
            throw 'Missing interactive banner or version.'
        }
        "PowerShell $($PSVersionTable.PSVersion) interactive version in $ms ms, banner verified"
        if ($PSVersionTable.PSVersion.Major -eq 5 -and $ms -ge 500) { throw 'Interactive startup exceeded target.' }
    } finally {
        $terminal.Dispose()
    }
    $esc = [char]27
    # Start with no discoverable agents. Only the new pseudoconsole receives
    # these overrides. A regular console image appears during setup, never run.
    $overrides = @{}
    try {
        foreach ($name in 'CLAUDE','CODEX','GROK','OPENCODE','HERMES','GOOSE','HERDR') {
            $key = "SHELLWAVE_AGENT_$name"
            $overrides[$key] = [Environment]::GetEnvironmentVariable($key)
            [Environment]::SetEnvironmentVariable($key,"$state\$name.exe")
        }
        $terminal = [ShellWave.Verification.TestConsole]::new($Root,$false)
    } finally {
        foreach ($key in $overrides.Keys) { [Environment]::SetEnvironmentVariable($key,$overrides[$key]) }
    }
    try {
        Wait-SwFrame -Terminal $terminal -Marker 'Welcome to ShellWave'
        $terminal.Send([string][char]13)
        Wait-SwFrame -Terminal $terminal -Marker '2 of 2'
        Wait-SwFrame -Terminal $terminal -Marker 'SHELLWAVE_AGENT_CLAUDE'
        Copy-Item -LiteralPath "$env:SystemRoot\System32\where.exe" -Destination "$state\CLAUDE.exe"
        $offset = $terminal.Read().Length
        $terminal.Send('f')
        Wait-SwFrame -Terminal $terminal -Marker 'shellwave session start claude' -Offset $offset
        $offset = $terminal.Read().Length
        $terminal.Send([string]$esc)
        Wait-SwFrame -Terminal $terminal -Marker 'f Refresh' -Offset $offset
        $terminal.Send('q')
        if ($terminal.Finish() -ne 0) { throw 'First launch exit failed.' }
        'First launch, missing agent, in-place rediscovery and dismissal passed'
    } finally { $terminal.Dispose() }
    $shell = '██▀█▀'
    foreach ($key in 'q',[string][char]3) {
        # Play the opening once, then compare with motion turned off.
        $env:SHELLWAVE_MOTION = if ($key -eq 'q') { 'on' } else { 'off' }
        $terminal = [ShellWave.Verification.TestConsole]::new($Root,$false)
        try {
            # Refresh appears in the footer once every dashboard read is done.
            Wait-SwFrame -Terminal $terminal -Marker 'f Refresh'
            # Slow hosts cap animation progress per frame. Wait for the closed
            # eye and its subsequent reopening, even if both arrived in one read.
            if ($key -eq 'q') {
                Wait-SwFrame -Terminal $terminal -After '████▀██▀█▄█▀' -Marker '████ ██ █▄█▀'
            }
            # Let ConPTY drain the remainder of the last rendered row.
            Start-Sleep -Milliseconds 100
            $opening = $terminal.Read()
            if ($opening.Contains('Welcome to ShellWave')) { throw 'Setup reopened on repeat launch.' }
            $offset = $opening.Length
            # At 80x24 the nautilus swims in beside the first card. This row of its
            # shell shows early, so each later frame that moves it paints it again.
            $frames = [regex]::Matches(($opening -replace '\x1b\[[0-9;:]*m',''),$shell).Count
            if (($key -eq 'q' -and $frames -lt 5) -or ($key -ne 'q' -and $frames -gt 2)) { throw "Unexpected opening frames: $frames." }
            Start-Sleep -Milliseconds 1200
            if ($terminal.Read().Length -ne $offset) { throw 'The idle dashboard wrote to the terminal.' }
            $terminal.Resize(74,20)
            Wait-SwFrame -Terminal $terminal -Marker 'Resize to at least 80x24' -Offset $offset
            $offset = $terminal.Read().Length
            $terminal.Resize(110,30)
            Wait-SwFrame -Terminal $terminal -Marker '▀▀▀█▄ ██  ██' -Offset $offset
            Wait-SwFrame -Terminal $terminal -Marker 'Coding agents' -Offset $offset
            $navigationStart = $terminal.Read().Length
            $terminal.Send([string][char]9)
            Wait-SwFrame -Terminal $terminal -Marker 'Space Select'
            $terminal.Send(' j ')
            Wait-SwFrame -Terminal $terminal -Marker '[✓] Connect'
            $terminal.Send('?')
            Wait-SwFrame -Terminal $terminal -Marker 'Any key Close'
            $offset = $terminal.Read().Length
            $terminal.Send([string]$esc)
            Wait-SwFrame -Terminal $terminal -Marker 'Space Select' -Offset $offset
            $terminal.Send('3')
            Wait-SwFrame -Terminal $terminal -Marker 'Update components' -Offset $offset
            $change = $terminal.Read().Substring($navigationStart) -replace '\x1b\[[0-9;:]*m',''
            if ($change.Contains("$esc[2J") -or $change.Contains('▀▀▀█▄') -or $change.Contains($shell)) {
                throw 'Navigation erased the viewport or repainted the banner.'
            }
            $terminal.Send($key)
            if ($terminal.Finish() -ne 0) { throw 'Dashboard exit failed.' }
            $trace = $terminal.Read()
            $enter = $trace.IndexOf("$esc[?1049h")
            $leave = $trace.LastIndexOf("$esc[?1049l")
            $hidden = $trace.LastIndexOf("$esc[?25l")
            $shown = $trace.LastIndexOf("$esc[?25h")
            if ($enter -lt 0 -or $leave -le $enter -or $hidden -lt 0 -or $shown -le $hidden) {
                throw 'Missing alternate screen or cursor restoration.'
            }
            "Opening $($env:SHELLWAVE_MOTION), $frames logo frames, idle silence, resize, selection, help, direct navigation without full repaint and exit via key $([int][char]$key) passed"
        } finally {
            $terminal.Dispose()
        }
    }
    # Keep the coordinator lease open while a separate CLI watches a synthetic team.
    $folder = [IO.Directory]::CreateDirectory("$state\ShellWave\cli\teams")
    $path = "$($folder.FullName)\abcdef123456.json"
    $lease = [IO.File]::Open("$path.lock",'CreateNew','Write','None')
    try {
        [IO.File]::WriteAllText($path,'{"id":"abcdef123456","action":"run","access":"text","status":"running","tasks":[{"id":"sample","agent":"codex","status":"running"}]}')
        $panel = [ShellWave.Verification.TestConsole]::new($Root,$false)
        try {
            Wait-SwFrame -Terminal $panel -Marker 't Teams'
            $panel.Send('t')
            Wait-SwFrame -Terminal $panel -Marker 'Agent activity'
            Wait-SwFrame -Terminal $panel -Marker 'sample'
            $offset = $panel.Read().Length
            $changed = [IO.File]::ReadAllText($path).Replace('sample','updatedtask')
            [IO.File]::WriteAllText("$path.tmp",$changed)
            [IO.File]::Replace("$path.tmp",$path,[NullString]::Value)
            Wait-SwFrame -Terminal $panel -Marker 'updatedtask' -Offset $offset
            $offset = $panel.Read().Length
            $panel.Send([string]$esc)
            Wait-SwFrame -Terminal $panel -Marker 'Coding agents' -Offset $offset
            $panel.Send('q')
            if ($panel.Finish() -ne 0 -or [IO.File]::Exists("$path.cancel")) { throw 'Teams view interrupted the coordinator.' }
            [IO.File]::WriteAllText($path,$changed.Replace('updatedtask','sample'))
            'Dashboard Teams shortcut, background refresh and return passed'
        } finally { $panel.Dispose() }
        $watcher = [ShellWave.Verification.TestConsole]::new($Root,$false,$false,$true)
        try {
            Wait-SwFrame -Terminal $watcher -Marker 'Team abcdef123456'
            Wait-SwFrame -Terminal $watcher -Marker 'sample'
            $watcher.Resize(64,22)
            Wait-SwFrame -Terminal $watcher -Marker 'Resize to 80x24'
            $watcher.Send('q')
            if ($watcher.Finish() -ne 0 -or [IO.File]::Exists("$path.cancel")) { throw 'Watching cancelled the fixture.' }
            'Team dashboard, resize and observer exit passed'
        } finally { $watcher.Dispose() }
        $watcher = [ShellWave.Verification.TestConsole]::new($Root,$false,$false,$true,$true)
        $other = "$($folder.FullName)\fedcba654321.json"
        $second = $null
        try {
            Wait-SwFrame -Terminal $watcher -Marker 'Agent activity'
            Wait-SwFrame -Terminal $watcher -Marker 'sample'
            $second = [IO.File]::Open("$other.lock",'CreateNew','Write','None')
            $json = [IO.File]::ReadAllText($path).Replace('abcdef123456','fedcba654321').Replace('sample','secondtask')
            [IO.File]::WriteAllText($other,$json)
            Wait-SwFrame -Terminal $watcher -Marker 'secondtask'
            $offset = $watcher.Read().Length
            [IO.File]::WriteAllText("$other.tmp",$json.Replace('"running"','"completed"').Replace('"codex","status":"completed"','"codex","status":"answered"'))
            [IO.File]::Replace("$other.tmp",$other,[NullString]::Value)
            $second.Dispose()
            [IO.File]::Delete("$other.lock")
            Wait-SwFrame -Terminal $watcher -Marker '1 active' -Offset $offset
            $watcher.Send('q')
            if ($watcher.Finish() -ne 0 -or [IO.File]::Exists("$path.cancel") -or [IO.File]::Exists("$other.cancel")) { throw 'Unified observer exit failed.' }
            'Unified dashboard, late arrival, completion and observer exit passed'
        } finally {
            if ($second) { $second.Dispose() }
            $watcher.Dispose()
        }
    } finally { $lease.Dispose() }
    $env:SHELLWAVE_ASCII = 'true'
    $env:SHELLWAVE_NO_COLOR = 'true'
    $terminal = [ShellWave.Verification.TestConsole]::new($Root,$false)
    try {
        Wait-SwFrame -Terminal $terminal -Marker 'f Refresh'
        $terminal.Send('2')
        Wait-SwFrame -Terminal $terminal -Marker 'Space Select'
        $terminal.Send(' ')
        Wait-SwFrame -Terminal $terminal -Marker '[x] Desktop'
        $terminal.Send('1')
        $terminal.Resize(110,30)
        Wait-SwFrame -Terminal $terminal -Marker '"""8o 88  88'
        Wait-SwFrame -Terminal $terminal -Marker '.- Coding agents -'
        $trace = $terminal.Read()
        if ($trace.Contains('▀▀▀█▄') -or $trace.Contains($shell) -or $trace.Contains('│') -or $trace.Contains('[✓]')) {
            throw 'Expected plain ASCII banner, cards and selection.'
        }
        $terminal.Send('q')
        if ($terminal.Finish() -ne 0) { throw 'ASCII exit failed.' }
        'ASCII banner, cards and keyboard selection passed with color disabled'
    } finally {
        $terminal.Dispose()
    }
} finally {
    foreach ($key in $old.Keys) { [Environment]::SetEnvironmentVariable($key,$old[$key]) }
    if (Test-Path -LiteralPath $state) { Remove-Item -LiteralPath $state -Recurse -Force }
}
