# Optional -HerdrPath must point to a trusted, native Herdr executable.
# All agent and authentication interactions use a temporary console fixture.
[CmdletBinding()]
param([string]$Root,[string]$HerdrPath)
$ErrorActionPreference = 'Stop'
if (!$Root) { $Root = Split-Path $PSScriptRoot -Parent }
$Root = (Get-Item -LiteralPath $Root).FullName
if (!('ShellWave.Verification.TestConsole' -as [type])) { Add-Type -Path "$PSScriptRoot\TestConsole.cs" }
function Wait-SwAgentFrame {
    param([string]$Marker)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        $frame = $terminal.Read()
        # ConPTY can insert style and cursor sequences mid-word on a repaint.
        $plain = $frame.Substring($script:position) -replace '\x1b\[[0-9:;?]*[A-Za-z]',''
        if ($plain.Contains($Marker)) { $script:position = $frame.Length; return }
        Start-Sleep -Milliseconds 40
    } while ($clock.ElapsedMilliseconds -lt 20000)
    throw "Agent test timed out waiting for $Marker."
}

function Invoke-SwFixtureCli {
    param([string[]]$Words,[int]$Copies=1)
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $env:SHELLWAVE_PS
    $info.WorkingDirectory = $dir.FullName
    $info.Arguments = '-NoProfile -NonInteractive -File "' + $Root + '\src\Entry.ps1" "' + ($Words -join '" "') + '" --json'
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $info.RedirectStandardOutput = $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = $info.StandardErrorEncoding = [Text.Encoding]::UTF8
    $pending = @()
    try {
        for ($i=0; $i -lt $Copies; $i++) {
            $child = [Diagnostics.Process]::Start($info)
            $child.StandardInput.Close()
            $pending += @{child=$child; stdout=$child.StandardOutput.ReadToEndAsync(); stderr=$child.StandardError.ReadToEndAsync()}
        }
        foreach ($call in $pending) {
            if (!$call.child.WaitForExit(30000)) { throw "Timeout running $($Words[1])" }
            if (!$call.stdout.Wait(2000) -or !$call.stderr.Wait(2000)) { throw 'Inherited test pipe remained open.' }
            if (($call.stdout.Result + $call.stderr.Result).Contains('PRIVATE_FIXTURE_STATUS')) { throw 'Unsafe probe.' }
            $result = $call.stdout.Result | ConvertFrom-Json
            if ($call.child.ExitCode -ne 0 -or $result.exitCode -ne 0) {
                throw "Fixture $($Words[1]) failed ($($call.child.ExitCode)) $($result.message)"
            }
            $result
        }
    } finally {
        foreach ($call in $pending) {
            if (!$call.child.HasExited) { $call.child.Kill(); $null = $call.child.WaitForExit(3000) }
            $call.child.Dispose()
        }
    }
}

function Wait-SwFixtureLaunch {
    param([string]$Directory,[int]$Count)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        try {
            $lines = [IO.File]::ReadAllLines("$Directory\launch.txt")
            if ($lines.Count -ge $Count) { return $lines }
        } catch [IO.IOException] { Write-Verbose 'Waiting for fixture record.' }
        Start-Sleep -Milliseconds 75
    } while ($clock.ElapsedMilliseconds -lt 5000)
    throw 'Fixture launch was not observed.'
}

function Test-SwWorkspacePair {
    $first = (New-Item -ItemType Directory -Path "$dir\private alpha").FullName
    $second = (New-Item -ItemType Directory -Path "$dir\private beta & 共有").FullName
    $a = (Invoke-SwFixtureCli @('session','start','claude','--cwd',$first,'--request-id','private-alpha')).data.id
    $request = 'session','start','codex','--cwd',$second,'--request-id','private-beta'
    $pair = @(Invoke-SwFixtureCli -Words $request -Copies 2)
    $b = $pair[0].data.id
    if ($pair.Count -ne 2 -or $pair[1].data.id -cne $b -or @($pair | Where-Object changed).Count -ne 1) {
        throw 'Concurrent requests must start exactly one terminal.'
    }
    if (!$a -or !$b -or $a -eq $b) { throw 'Expected distinct session identities.' }
    $same = Invoke-SwFixtureCli $request
    if ($same.changed -ne $false -or $same.data.session.id -ne $b) { throw 'Request replay created a new session.' }
    $rows = (Invoke-SwFixtureCli @('session','list')).data.sessions
    if ($rows.Count -ne 2 -or @($rows | Where-Object state -eq live).Count -ne 2 -or
        ($rows | Where-Object id -eq $a).cwd -ne $first -or ($rows | Where-Object id -eq $b).cwd -ne $second) {
        throw 'Missing live workspaces.'
    }
    $launch = @(Wait-SwFixtureLaunch $first 1)
    if ($launch.Count -ne 1 -or $launch[0] -cnotmatch '^claude --session-id ([a-f0-9-]{36})$') { throw 'Missing initial Claude launch.' }
    $conversation = $Matches[1]
    $peer = @(Wait-SwFixtureLaunch $second 1)
    if ($peer.Count -ne 1 -or $peer[0] -notmatch '^codex $') { throw 'Expected just one Codex launch.' }
    foreach ($step in 'stop','resume','stop') {
        $words = 'session',$step,$a
        if ($step -eq 'stop') { $words += '--yes' }
        $reply = Invoke-SwFixtureCli $words
        $rows = (Invoke-SwFixtureCli @('session','list')).data.sessions
        $expected = if ($step -eq 'resume') { 'live' } else { 'stopped' }
        if (!$reply.changed -or $rows.Count -ne 2 -or ($rows | Where-Object id -eq $a).state -ne $expected -or
            ($rows | Where-Object id -eq $b).state -ne 'live') { throw "Independent $step failed." }
        if ($step -eq 'resume') {
            $launch = @(Wait-SwFixtureLaunch $first 2)
            if ($launch.Count -ne 2 -or $launch[1] -cne "claude --resume $conversation") { throw 'Wrong resume arguments.' }
        }
    }
    if (@(Wait-SwFixtureLaunch $second 1).Count -ne 1) { throw 'Peer agent was relaunched.' }
    $null = Invoke-SwFixtureCli @('session','stop',$b,'--yes')
    $rows = (Invoke-SwFixtureCli @('session','list')).data.sessions
    if (@($rows | Where-Object state -eq stopped).Count -ne 2) { throw 'Final shutdown failed.' }
    $conversation
}

function Stop-SwFixtureServer {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Test-only cleanup of the isolated server.')]
    [CmdletBinding()]
    param()
    $file = "$dir\ShellWave\cli\sessions.json"
    if (!$HerdrPath -or ![IO.File]::Exists($file)) { return }
    $server = ([IO.File]::ReadAllText($file) | ConvertFrom-Json).server
    if (!$server -or !(Test-SwHerdrServer $server)) { return }
    $process = [Diagnostics.Process]::GetProcessById($server.processId)
    try {
        if ($server.name -cnotmatch '^sw-[a-f0-9]{16}\z' -or $process.StartTime.ToUniversalTime() -lt $started -or
            $process.StartTime.ToUniversalTime().Ticks.ToString() -ne $server.started -or $process.MainModule.FileName -ne $HerdrPath) {
            throw 'Cannot verify test server ownership.'
        }
        $info = Get-SwProcessInfo -Path $HerdrPath -Arguments @('session','stop',$server.name,'--json') -Directory $dir.FullName
        Protect-SwHerdrEnvironment $info
        try { $null = Invoke-SwBackgroundProcess -Info $info -Probe }
        finally {
            if (!$process.WaitForExit(4000)) { $process.Kill(); if (!$process.WaitForExit(3000)) { throw 'Server did not exit.' } }
        }
    } finally { $process.Dispose() }
}

. "$Root\src\Agent.ps1"
. "$Root\src\Herdr.ps1"
$agents = 'claude','codex','grok','opencode','hermes','goose'
$started = [datetime]::UtcNow
$saved = @{}
foreach ($name in $agents) {
    $key = 'SHELLWAVE_AGENT_' + $name.ToUpperInvariant()
    $saved[$key] = [Environment]::GetEnvironmentVariable($key)
}
foreach ($key in 'LOCALAPPDATA','PROGRAMDATA','APPDATA','SHELLWAVE_PS','SHELLWAVE_PROVIDER','CI','TERM','PATH',
    'USERPROFILE','HOME','XDG_CONFIG_HOME','XDG_DATA_HOME','XDG_STATE_HOME','SHELLWAVE_AGENT_HERDR','CODEX_HOME','OPENAI_API_KEY','CODEX_API_KEY',
    'CLAUDE_CONFIG_DIR','ANTHROPIC_API_KEY','ANTHROPIC_AUTH_TOKEN','CLAUDE_CODE_OAUTH_TOKEN') {
    $saved[$key] = [Environment]::GetEnvironmentVariable($key)
}
$dir = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ('sw-' + [guid]::NewGuid().ToString('N').Substring(0,10)))
try {
    $env:CODEX_HOME = $env:OPENAI_API_KEY = $env:CODEX_API_KEY = $null
    $env:CLAUDE_CONFIG_DIR = $env:ANTHROPIC_API_KEY = $env:ANTHROPIC_AUTH_TOKEN = $env:CLAUDE_CODE_OAUTH_TOKEN = $null
    $fixture = Join-Path $dir.FullName 'agent fixture.exe'
    $source = Join-Path $dir.FullName 'AgentFixture.cs'
    @'
using System;
using System.IO;
class AgentFixture {
    static int Main(string[] argv) {
        if (String.Join(" ",argv)=="models") {
            Console.WriteLine("You are not authenticated.");
            Console.WriteLine("Available models");
            return 0;
        }
        if (String.Join(" ",argv)=="auth list --format json") {
            Console.WriteLine("[{\"connections\":[{\"type\":\"credential\",\"label\":\"PRIVATE_FIXTURE_STATUS\"}]}]");
            return 0;
        }
        if (String.Join(" ",argv)=="info --check") {
            Console.WriteLine("PRIVATE_FIXTURE_STATUS");
            return 0;
        }
        if (String.Join(" ",argv)=="auth status" || String.Join(" ",argv)=="login status") {
            Console.WriteLine("PRIVATE_FIXTURE_STATUS");
            Console.Error.WriteLine("PRIVATE_FIXTURE_STATUS");
            return 0;
        }
        if (Console.IsInputRedirected || Console.IsOutputRedirected) return 8;
        // Even a failed attach or interrupted verifier cannot leave a waiting fixture indefinitely.
        var watchdog = new System.Threading.Thread(delegate() {
            System.Threading.Thread.Sleep(120000);
            Environment.Exit(10);
        });
        watchdog.IsBackground = true;
        watchdog.Start();
        if (String.Join(" ",argv)=="login --device-auth") {
            Console.WriteLine("Fixture device pending");
            System.Threading.Thread.Sleep(12000);
            return 0;
        }
        if (String.Join(" ",argv)=="auth login") {
            Console.WriteLine("Fixture sign-in");
            return Console.ReadKey(true).KeyChar=='y' ? 0 : 9;
        }
        string exe = System.Reflection.Assembly.GetExecutingAssembly().Location;
        if (String.Equals(Path.GetDirectoryName(Environment.CurrentDirectory),Path.GetDirectoryName(exe),StringComparison.OrdinalIgnoreCase))
            File.AppendAllText("launch.txt",Path.GetFileNameWithoutExtension(exe)+" "+String.Join(" ",argv)+Environment.NewLine);
        Console.WriteLine("Fixture agent ready");
        while (Console.ReadKey(true).KeyChar!='q') {}
        return 0;
    }
}
'@ | Set-Content -LiteralPath $source -Encoding UTF8
    & "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:exe "/out:$fixture" $source
    if ($LASTEXITCODE) { throw 'Fixture compilation failed.' }
    $env:CI = $null
    $env:TERM = 'xterm-256color'
    $env:LOCALAPPDATA = $env:PROGRAMDATA = $env:APPDATA = $dir.FullName
    $env:SHELLWAVE_PS = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    $env:SHELLWAVE_PROVIDER = 'direct'
    $env:USERPROFILE = $env:HOME = $env:XDG_CONFIG_HOME = $env:XDG_DATA_HOME = $env:XDG_STATE_HOME = $dir.FullName
    foreach ($name in $agents) {
        $path = "$dir\$name.exe"
        Copy-Item -LiteralPath $fixture -Destination $path
        [Environment]::SetEnvironmentVariable('SHELLWAVE_AGENT_' + $name.ToUpperInvariant(),$path)
        if ((Resolve-SwAgent $name) -cne $path) { throw "Unverified $name fixture." }
    }
    $env:SHELLWAVE_AGENT_HERDR = "$dir\missing.exe"
    $env:PATH = "$Root;$env:PATH"
    if ($HerdrPath) { $env:SHELLWAVE_AGENT_HERDR = $HerdrPath }
    if ([string](Resolve-SwAgent herdr) -cne $HerdrPath) { throw 'Invalid Herdr override.' }
    $inventory = Invoke-SwFixtureCli @('auth','list')
    if (@($inventory.data.agents | Where-Object installed).Count -ne 6 -or $inventory.data.herdr -ne [bool]$HerdrPath) { throw 'Invalid test inventory.' }
    foreach ($name in 'claude','codex') {
        $check = Invoke-SwFixtureCli @('auth','status',$name)
        if ($check.data.status -ne 'signed-in') { throw 'Unexpected fixture status.' }
    }
    if ((Invoke-SwFixtureCli @('auth','status','grok')).data.status -ne 'signed-out') { throw 'Expected Grok notice.' }
    if ((Invoke-SwFixtureCli @('auth','status','opencode')).data.savedConnections -ne 1) { throw 'Expected one saved connection.' }
    if ((Invoke-SwFixtureCli @('auth','status','goose','--check')).data.providerCheck -ne 'verified') { throw 'Expected verified provider.' }
    $terminal = [ShellWave.Verification.TestConsole]::new($Root,$false,$true)
    $script:position = 0
    try {
        Wait-SwAgentFrame 'Fixture device pending'
        $terminal.Send([string][char]3)
        if ($terminal.Finish() -ne 1 -or $terminal.Read() -notmatch 'login cancelled' -or
            $terminal.Read() -match 'Terminate batch job') { throw 'Device cancellation did not return a clean failure.' }
        'Device login cancellation returned exit 1.'
    } finally { $terminal.Dispose() }
    $terminal = [ShellWave.Verification.TestConsole]::new($Root,$false)
    $script:position = 0
    try {
        Wait-SwAgentFrame 'Welcome to ShellWave'
        $terminal.Send([string][char]27)
        Wait-SwAgentFrame 'f Refresh'
        $terminal.Send('7')
        Wait-SwAgentFrame 'Press n to start one.'
        $terminal.Send('l')
        Wait-SwAgentFrame 'Sign in to Claude Code?'
        $terminal.Send('y')
        Wait-SwAgentFrame 'Fixture sign-in'
        $terminal.Send('y')
        Wait-SwAgentFrame 'login finished'
        $terminal.Send('n')
        Wait-SwAgentFrame 'Start Claude Code in'
        $terminal.Send('y')
        if ($HerdrPath) {
            Wait-SwAgentFrame 'Started claude in'
            $terminal.Send([string][char]13)
            Wait-SwAgentFrame 'Attach to Claude Code in'
            $terminal.Send('y')
        }
        Wait-SwAgentFrame 'Fixture agent ready'
        if ($HerdrPath) {
            $terminal.Send(([string][char]2 + 'q'))
            Wait-SwAgentFrame 'Returned from'
            $terminal.Send('x')
            Wait-SwAgentFrame 'Stop Claude Code in'
            $terminal.Send('y')
            Wait-SwAgentFrame 'Closed terminal'
        } else {
            $terminal.Send('q')
            Wait-SwAgentFrame 'Returned from'
        }
        $terminal.Send('q')
        if ($terminal.Finish() -ne 0) { throw 'Dashboard exit failed.' }
        "PowerShell $($PSVersionTable.PSVersion) native login, status and session handoff passed. Herdr = $([bool]$HerdrPath)"
    } finally { $terminal.Dispose() }
    $patterns = @('PRIVATE_FIXTURE_STATUS','Fixture sign-in','Fixture agent ready','private-alpha','private-beta','private alpha','private beta',$dir.Name)
    if ($HerdrPath) {
        $rows = (Invoke-SwFixtureCli @('session','list')).data.sessions
        if ($rows.Count -ne 1 -or $rows[0].state -ne 'stopped') { throw 'Dashboard did not stop the session.' }
        $null = Invoke-SwFixtureCli @('session','forget',$rows[0].id,'--yes')
        $patterns += Test-SwWorkspacePair
        'Two workspaces, concurrent deduplication, request replay, independent shutdown and resume passed.'
    }
    $logs = @(Get-ChildItem -LiteralPath "$dir\ShellWave\cli\logs" -File)
    if (!$logs.Count -or !($logs | Where-Object Length)) { throw 'No logs to inspect.' }
    if ($logs | Select-String -SimpleMatch -Pattern $patterns) { throw 'Agent data leaked into a log.' }
    'Log privacy passed.'
} finally {
    try { Stop-SwFixtureServer }
    finally {
        foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key,$saved[$key]) }
        for ($attempt = 0; $attempt -lt 20; $attempt++) {
            try { Remove-Item -LiteralPath $dir.FullName -Recurse -Force; break }
            catch { if ($attempt -eq 19) { throw }; Start-Sleep -Milliseconds 150 }
        }
    }
}
