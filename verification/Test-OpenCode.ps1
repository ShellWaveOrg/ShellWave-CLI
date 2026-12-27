# Optional Windows check with a trusted OpenCode 2 executable. The fixture
# serves a fixed chat completion and never forwards requests or runs tools.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$OpenCodePath,[string]$Root)
$ErrorActionPreference = 'Stop'
if (!$Root) { $Root = Split-Path $PSScriptRoot -Parent }
$Root = (Get-Item -LiteralPath $Root).FullName
$exe = (Get-Item -LiteralPath $OpenCodePath).FullName
$work = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
$key = [guid]::NewGuid().ToString('N')

function Send-SwFixtureAnswer {
    param($Client)
    $Client.ReceiveTimeout = $Client.SendTimeout = 3000
    $stream = $Client.GetStream()
    $reader = [IO.StreamReader]::new($stream,[Text.Encoding]::ASCII)
    try {
        if ($reader.ReadLine() -ne 'POST /v1/chat/completions HTTP/1.1') { throw 'Unexpected model route.' }
        $authorized = $false
        $size = 0
        for ($n=0; $n -lt 64; $n++) {
            $line = $reader.ReadLine()
            if (!$line) { break }
            if ($line -match '^Content-Length: (\d+)$') { $size = [int]$Matches[1] }
            if ($line -eq "Authorization: Bearer $key") { $authorized = $true }
        }
        if (!$authorized -or $size -lt 1 -or $size -gt 1MB) { throw 'Expected a bounded local fixture request.' }
        # ASCII decoding preserves byte counts. Only the synthetic ASCII
        # question, model ID and presence of tools matter to this check.
        $body = [char[]]::new($size)
        if ($reader.ReadBlock($body,0,$size) -ne $size) { throw 'Incomplete local request.' }
        $json = [string]::new($body)
        $request = ConvertFrom-Json -InputObject $json
        if ($request.model -cne 'echo' -or !$request.stream -or $request.tools.Count) {
            throw 'Expected the local streaming model with no tools.'
        }
        $frames = @(
            'data: {"id":"chatcmpl-local","object":"chat.completion.chunk","model":"echo","created":1777777777,"choices":[{"index":0,"delta":{"role":"assistant","content":"ShellWave fixture answer"},"finish_reason":null}]}'
            'data: {"id":"chatcmpl-local","object":"chat.completion.chunk","model":"echo","created":1777777777,"choices":[{"index":0,"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":19,"completion_tokens":4,"total_tokens":23}}'
            'data: [DONE]'
            ''
        ) -join "`n`n"
        $reply = "HTTP/1.1 200 OK`r`nContent-Type: text/event-stream`r`nConnection: close`r`nContent-Length: $($frames.Length)`r`n`r`n$frames"
        $bytes = [Text.Encoding]::ASCII.GetBytes($reply)
        $stream.Write($bytes,0,$bytes.Length)
        return $json.Contains('ShellWave fixture question')
    } finally { $reader.Dispose() }
}

function Invoke-SwIsolatedClient {
    param([string]$Arguments,[switch]$Native,[switch]$Serve)
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.WorkingDirectory = $work
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $info.RedirectStandardError = $true
    $info.FileName = $env:ComSpec
    $info.Arguments = "/d /c shellwave $Arguments"
    if ($Native) { $info.FileName = $exe; $info.Arguments = $Arguments }
    $info.EnvironmentVariables.Clear()
    foreach ($name in $isolated.Keys) { $info.EnvironmentVariables[$name] = $isolated[$name] }
    $child = [Diagnostics.Process]::Start($info)
    try {
        $output = $child.StandardOutput.ReadToEndAsync()
        $errors = $child.StandardError.ReadToEndAsync()
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $received = $false
        while (!$child.WaitForExit(25)) {
            if ($clock.Elapsed.TotalSeconds -gt 40) { throw "Timeout during $Arguments." }
            if ($Serve -and $listener.Pending()) {
                $client = $listener.AcceptTcpClient()
                try { if (Send-SwFixtureAnswer $client) { $received = $true } }
                finally { $client.Close() }
            }
        }
        if ($child.ExitCode -or !$output.Wait(3000) -or !$errors.Wait(3000)) { throw "Client failed during $Arguments." }
        if ($Serve -and !$received) { throw 'No synthetic question reached the local endpoint.' }
        return $output.Result.Trim()
    } finally {
        if (!$child.HasExited) { $child.Kill(); $child.WaitForExit() }
        $child.Dispose()
    }
}

try {
    $null = [IO.Directory]::CreateDirectory($work)
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    $isolated = @{
        USERPROFILE=$work; HOME=$work; HOMEDRIVE=$work.Substring(0,2); HOMEPATH=$work.Substring(2)
        PATH="$Root;$env:SystemRoot\System32;$env:SystemRoot\System32\WindowsPowerShell\v1.0"
        CI='1'; SHELLWAVE_PS=(Get-Process -Id $PID).Path; SHELLWAVE_AGENT_OPENCODE=$exe
        OPENCODE_DISABLE_AUTOUPDATE='1'; OPENCODE_DISABLE_MODELS_FETCH='1'; OPENCODE_DISABLE_DEFAULT_PLUGINS='1'
        OPENCODE_DISABLE_PROJECT_CONFIG='1'; OPENCODE_CONFIG_DIR="$work\config"; OPENCODE_CONFIG="$work\opencode.json"
        HTTP_PROXY='http://127.0.0.1:1'; HTTPS_PROXY='http://127.0.0.1:1'; NO_PROXY='127.0.0.1,localhost'
    }
    foreach ($name in 'SystemRoot','WINDIR','ComSpec','ProgramFiles','PATHEXT','SystemDrive') {
        $isolated[$name] = [Environment]::GetEnvironmentVariable($name)
    }
    foreach ($name in 'APPDATA','LOCALAPPDATA','PROGRAMDATA','XDG_CONFIG_HOME','XDG_DATA_HOME','XDG_CACHE_HOME','XDG_STATE_HOME','TEMP','TMP') {
        $isolated[$name] = [IO.Directory]::CreateDirectory("$work\$name").FullName
    }
    $config = @{
        model='shellwave-local/echo'; small_model='shellwave-local/echo'; enabled_providers=@('shellwave-local')
        provider=@{'shellwave-local'=@{
            npm='@ai-sdk/openai-compatible'; name='ShellWave local fixture'
            options=@{baseURL="http://127.0.0.1:$port/v1"; apiKey=$key; timeout=5000}
            models=@{echo=@{name='Synthetic Echo';limit=@{context=32000;output=256}}}
        }}
    }
    [IO.File]::WriteAllText($isolated.OPENCODE_CONFIG,(ConvertTo-Json $config -Depth 8))
    $version = Invoke-SwIsolatedClient -Native -Arguments '--version'
    if ($version -notmatch '\Aopencode v2\.\d+\.\d+\z') { throw 'Expected OpenCode 2.' }
    $paths = Invoke-SwIsolatedClient -Native -Arguments 'debug paths'
    $locations = @($paths -split '\r?\n')
    if ($locations.Count -lt 6 -or @($locations | Where-Object { !$_.Contains($work) }).Count) { throw 'OpenCode profile isolation failed.' }
    if ((Invoke-SwIsolatedClient -Native -Arguments 'models --standalone') -cne 'shellwave-local/echo') {
        throw 'Expected only the local model.'
    }
    $setup = Invoke-SwIsolatedClient -Arguments "setup opencode loopback $port --json" | ConvertFrom-Json
    if ($setup.data.loopback -ne 'reachable' -or !$listener.Pending()) { throw 'Loopback discovery failed.' }
    $probe = $listener.AcceptTcpClient()
    try {
        $probe.ReceiveTimeout = 2000
        if ($probe.GetStream().ReadByte() -ne -1) { throw 'Setup sent application data.' }
    } finally { $probe.Close() }
    $result = Invoke-SwIsolatedClient -Serve -Arguments 'ask "ShellWave fixture question" --text-only --agent opencode --timeout 20 --json' | ConvertFrom-Json
    if ($result.data.text -cne 'ShellWave fixture answer' -or $result.data.tokens.input -ne 19 -or $result.data.tokens.output -ne 4) {
        throw 'Unexpected OpenCode response or token count.'
    }
    $report = Invoke-SwIsolatedClient -Arguments 'analytics report --agent opencode --json' | ConvertFrom-Json
    $total = $report.data.total
    if ($total.runs -ne 1 -or $total.answered -ne 1 -or $total.tokens.input -ne 19 -or $total.tokens.output -ne 4) {
        throw 'Unexpected OpenCode analytics.'
    }
    "$version on PowerShell $($PSVersionTable.PSVersion) passed loopback, text-only streaming and reported usage."
} finally {
    $listener.Stop()
    if ([IO.Directory]::Exists($work)) { [IO.Directory]::Delete($work,$true) }
}