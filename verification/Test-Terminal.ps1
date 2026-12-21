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
    param($Terminal, [string]$Marker, [int]$Offset = 0)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    do {
        $frame = $Terminal.Read().Substring($Offset) -replace '\x1b\[[0-9;:]*m',''
        if ($frame.Contains($Marker)) { return }
        Start-Sleep -Milliseconds 25
    } while ($watch.ElapsedMilliseconds -lt 15000)
    throw "Timed out waiting for terminal text '$Marker'."
}

$Root = (Get-Item -LiteralPath $Root).FullName
$state = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$old = @{}
foreach ($key in 'PATH','CI','TERM','APPDATA','LOCALAPPDATA','PROGRAMDATA','SHELLWAVE_PS',
    'SHELLWAVE_PROVIDER','SHELLWAVE_ASCII','SHELLWAVE_LOG_LEVEL','SHELLWAVE_NO_COLOR') {
    $old[$key] = [Environment]::GetEnvironmentVariable($key)
}
try {
    $null = [IO.Directory]::CreateDirectory($state)
    $env:CI = $null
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
        if ($ms -le 0 -or $titleAt -lt 0 -or $trace.IndexOf('▄████▄') -le $titleAt) {
            throw 'Missing interactive banner or version.'
        }
        "PowerShell $($PSVersionTable.PSVersion) interactive version in $ms ms, banner verified"
        if ($PSVersionTable.PSVersion.Major -eq 5 -and $ms -ge 500) { throw 'Interactive startup exceeded target.' }
    } finally {
        $terminal.Dispose()
    }
    $esc = [char]27
    foreach ($key in 'q',[string][char]3) {
        $terminal = [ShellWave.Verification.TestConsole]::new($Root,$false)
        try {
            Wait-SwFrame -Terminal $terminal -Marker 'Installed components'
            $offset = $terminal.Read().Length
            $terminal.Resize(74,20)
            Wait-SwFrame -Terminal $terminal -Marker 'Resize to at least 80x24' -Offset $offset
            $offset = $terminal.Read().Length
            $terminal.Resize(110,30)
            Wait-SwFrame -Terminal $terminal -Marker '▄█████  ██  ██' -Offset $offset
            Wait-SwFrame -Terminal $terminal -Marker 'Installed components' -Offset $offset
            $navigationStart = $terminal.Read().Length
            $terminal.Send([string][char]9)
            Wait-SwFrame -Terminal $terminal -Marker 'Space select'
            $terminal.Send(' j ')
            Wait-SwFrame -Terminal $terminal -Marker '☑ Connect'
            $terminal.Send('?')
            Wait-SwFrame -Terminal $terminal -Marker 'Press any key to return'
            $offset = $terminal.Read().Length
            $terminal.Send([string]$esc)
            Wait-SwFrame -Terminal $terminal -Marker 'Space select' -Offset $offset
            $terminal.Send('3')
            Wait-SwFrame -Terminal $terminal -Marker 'Update components' -Offset $offset
            $change = $terminal.Read().Substring($navigationStart)
            if ($change.Contains("$esc[2J") -or $change.Contains('▄████▄')) {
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
            "Dashboard resize, selection, help, direct navigation without full repaint and exit via key $([int][char]$key) passed"
        } finally {
            $terminal.Dispose()
        }
    }
    $env:SHELLWAVE_ASCII = 'true'
    $env:SHELLWAVE_NO_COLOR = 'true'
    $terminal = [ShellWave.Verification.TestConsole]::new($Root,$false)
    try {
        Wait-SwFrame -Terminal $terminal -Marker 'Installed components'
        $terminal.Send('2')
        Wait-SwFrame -Terminal $terminal -Marker 'Space select'
        $terminal.Send(' ')
        Wait-SwFrame -Terminal $terminal -Marker '[x] Desktop'
        $trace = $terminal.Read()
        if ($trace.Contains('▄████▄') -or !$trace.Contains('\_|_/') -or $trace.Contains('☑')) {
            throw 'Expected plain ASCII banner and selection.'
        }
        $terminal.Send('q')
        if ($terminal.Finish() -ne 0) { throw 'ASCII exit failed.' }
        'ASCII banner and keyboard selection passed with color disabled'
    } finally {
        $terminal.Dispose()
    }
} finally {
    foreach ($key in $old.Keys) { [Environment]::SetEnvironmentVariable($key,$old[$key]) }
    if (Test-Path -LiteralPath $state) { Remove-Item -LiteralPath $state -Recurse -Force }
}
