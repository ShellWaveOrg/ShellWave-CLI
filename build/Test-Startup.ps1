[CmdletBinding()]
param([string]$Root)

$ErrorActionPreference = 'Stop'
if (!$Root) { $Root = Split-Path $PSScriptRoot -Parent }
$process = [Diagnostics.Process]::new()
$start = $process.StartInfo
$start.FileName = $env:ComSpec
$start.WorkingDirectory = $Root
$start.EnvironmentVariables['PATH'] = "$Root;$env:PATH"
$start.EnvironmentVariables['SHELLWAVE_PS'] = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$start.Arguments = '/d /c shellwave version'
$start.UseShellExecute = $false
$start.RedirectStandardOutput = $true
$start.CreateNoWindow = $true
$scratch = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))
try {
    foreach ($key in 'APPDATA','LOCALAPPDATA','PROGRAMDATA') { $start.EnvironmentVariables[$key] = $scratch.FullName }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $started = $process.Start()
    $first = $process.StandardOutput.ReadAsync([char[]]::new(1),0,1)
    if (-not $first.Wait(10000) -or $first.Result -ne 1) { throw 'Missing first output' }
    $clock.Stop()
    if (-not $process.WaitForExit(10000) -or $process.ExitCode -ne 0) { throw 'Version failed' }
    "Windows PowerShell 5.1 first output in $($clock.Elapsed.TotalMilliseconds) ms"
    if ($clock.Elapsed.TotalMilliseconds -ge 500) { throw 'Startup must be under 500 ms' }
} finally {
    if ($started -and -not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
    $process.Dispose()
    Remove-Item -LiteralPath $scratch.FullName -Recurse -Force
}
