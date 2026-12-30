function Test-SwAgentFile {
    param([string]$Path, [switch]$Directory)
    if ($Path -notmatch '^[A-Za-z]:\\[^:*?"<>|/\x00-\x1f]+\z') { return $false }
    try {
        if (![string]::Equals([IO.Path]::GetFullPath($Path), $Path, [StringComparison]::Ordinal)) { return $false }
        $node = $Path.Substring(0,3)
        if ([IO.DriveInfo]::new($node).DriveType -ne 'Fixed') { return $false }
        foreach ($part in $Path.Substring(3).Split('\')) {
            if (!$part -or $part -match '[. ]$|^(con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³]) *(\.|$)') { return $false }
            $node = [IO.Path]::Combine($node,$part)
            $flags = [IO.File]::GetAttributes($node)
            # Reject reparse points, offline files, devices and cloud placeholders.
            if ($flags -band 0x441440) { return $false }
            if ([bool]($flags -band 16) -ne ($Directory -or $node -ne $Path)) { return $false }
        }
        if ($Directory) { return $true }
        if ([IO.Path]::GetExtension($Path) -ne '.exe') { return $false }
        # Check PE signature, executable image, and console subsystem. In particular,
        # reject npm placeholders, scripts and the Goose desktop application.
        $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
        try {
            if ($reader.ReadUInt16() -ne 0x5a4d) { return $false }
            $reader.BaseStream.Position = 60
            $offset = $reader.ReadInt32()
            if ($offset -lt 64 -or $offset -gt $reader.BaseStream.Length - 94) { return $false }
            $reader.BaseStream.Position = $offset
            if ($reader.ReadUInt32() -ne 0x4550) { return $false }
            $machine = $reader.ReadUInt16()
            $sections = $reader.ReadUInt16()
            if ($machine -notin 0x8664,0x14c -or $sections -lt 1 -or $sections -gt 96) { return $false }
            $reader.BaseStream.Position = $offset + 20
            $headerSize = $reader.ReadUInt16()
            $tableEnd = [long]$offset + 24 + $headerSize + 40 * $sections
            if ($headerSize -lt 70 -or $tableEnd -gt $reader.BaseStream.Length) { return $false }
            if (($reader.ReadUInt16() -band 0x2002) -ne 2) { return $false }
            $magic = $reader.ReadUInt16()
            if (($machine -eq 0x8664 -and $magic -ne 0x20b) -or
                ($machine -eq 0x14c -and $magic -ne 0x10b)) { return $false }
            $reader.BaseStream.Position = $offset + 92
            return ($reader.ReadUInt16() -eq 3)
        } finally { $reader.Dispose() }
    } catch { return $false }
}

function Get-SwAgentRelease {
    param([string]$Link, [string]$Releases)
    if (!(Test-SwAgentFile -Path ([IO.Path]::GetDirectoryName($Link)) -Directory)) { return }
    try {
        $item = Get-Item -LiteralPath $Link -Force -ErrorAction Stop
        if ($item.LinkType -ne 'Junction' -or !$item.Target) { return }
        $target = [string]$item.Target
    } catch { return }
    $target = ($target -replace '^\\\?\?\\','').TrimEnd('\')
    $pattern = '^' + [regex]::Escape($Releases) + '\\[a-z0-9_-][a-z0-9_.-]*-x86_64-pc-windows-msvc\z'
    if ($target -match $pattern) { return $target }
}

function Get-SwAgentCandidate {
    param([string]$Agent)
    $profileRoot = [Environment]::GetFolderPath('UserProfile')
    $local = [Environment]::GetFolderPath('LocalApplicationData')
    $roaming = [Environment]::GetFolderPath('ApplicationData')
    $modules = "$roaming\npm\node_modules"
    switch ($Agent) {
        'claude' {
            "$profileRoot\.local\bin\claude.exe"
            # npm's install script replaces a text placeholder in bin with the program. Without it, only the second path runs.
            $package = "$modules\@anthropic-ai\claude-code"
            "$package\bin\claude.exe"
            "$package\node_modules\@anthropic-ai\claude-code-win32-x64\claude.exe"
        }
        'codex' {
            "$profileRoot\.local\bin\codex.exe"
            $top = "$profileRoot\.codex\packages\standalone"
            $release = Get-SwAgentRelease -Link "$top\current" -Releases "$top\releases"
            if ($release) { "$release\bin\codex.exe"; "$release\codex.exe" }
            $vendor = "$modules\@openai\codex\node_modules\@openai\codex-win32-x64\vendor\x86_64-pc-windows-msvc"
            "$vendor\bin\codex.exe"
            "$vendor\codex\codex.exe"
        }
        'grok' { "$profileRoot\.grok\bin\grok.exe" }
        'opencode' {
            "$profileRoot\.opencode\bin\opencode.exe"
            "$modules\@opencode\cli\bin\opencode.exe"
            "$modules\opencode-ai\node_modules\opencode-windows-x64-baseline\bin\opencode.exe"
            "$modules\opencode-ai\node_modules\opencode-windows-x64\bin\opencode.exe"
        }
        'hermes' {
            "$profileRoot\.local\bin\hermes.exe"
            "$profileRoot\.hermes\hermes-agent\venv\Scripts\hermes.exe"
            "$profileRoot\.hermes\hermes-agent\.venv\Scripts\hermes.exe"
        }
        'goose' { "$profileRoot\.local\bin\goose.exe" }
        'herdr' {
            $bin = "$local\Programs\Herdr\bin"
            "$bin\herdr.exe"
            $release = Get-SwAgentRelease -Link $bin -Releases "$profileRoot\.herdr\packages\standalone\releases"
            if ($release) { "$release\herdr.exe" }
            "$profileRoot\.local\bin\herdr.exe"
        }
    }
}

function Resolve-SwAgent {
    param([ValidateSet('claude','codex','grok','opencode','hermes','goose','herdr')][string]$Agent)
    $override = [Environment]::GetEnvironmentVariable('SHELLWAVE_AGENT_' + $Agent.ToUpperInvariant())
    if ($override) {
        if (Test-SwAgentFile -Path $override) { return $override }
        return $null
    }
    foreach ($candidate in Get-SwAgentCandidate -Agent $Agent) {
        if (Test-SwAgentFile -Path $candidate) { return $candidate }
    }
    return $null
}

function Get-SwAgentArgument {
    param([ValidateSet('claude','codex','grok','opencode','hermes','goose')][string]$Agent, [string]$Conversation)
    if (!$Conversation) {
        if ($Agent -eq 'goose') { 'session' }
        return
    }
    if ($Conversation -cnotmatch '^[a-zA-Z0-9][a-zA-Z0-9_-]{0,127}\z') { throw '2: Invalid conversation ID.' }
    switch ($Agent) {
        'codex' { 'resume', $Conversation }
        'opencode' { '--session', $Conversation }
        'goose' { 'session', '--resume', '--session-id', $Conversation }
        default { '--resume', $Conversation }
    }
}

function Test-SwAgentErrorRedirected {
    try { return [Console]::IsErrorRedirected }
    catch { return $true }
}

function Get-SwAgentAuthDirectory {
    $directory = [Environment]::GetFolderPath('UserProfile')
    if (Test-SwAgentFile -Path $directory -Directory) { return $directory }
    throw '3: A local user profile directory is required for authentication.'
}

function Open-SwAgentImage {
    param([string]$Path)
    # Keep the executable read-locked from the final validation through native exit.
    $failure = '3: Agent executable unavailable or changed. Check the CLI installation.'
    try { $stream = [IO.File]::OpenRead($Path) }
    catch { throw $failure }
    try {
        if (!(Test-SwAgentFile -Path $Path)) { throw $failure }
        return $stream
    } catch {
        $stream.Dispose()
        throw $failure
    }
}

function Get-SwAgentLoginArgument {
    param([string]$Agent)
    switch ($Agent) {
        'claude' { 'auth','login' }
        'opencode' { 'auth','login' }
        'hermes' { 'model' }
        'goose' { 'configure' }
        default { 'login' }
    }
}

function Test-SwOpenCodeReconnect {
    param([string]$Diagnostic)
    # Only identify the Console-specific warning. Other connections may still work.
    return $Diagnostic -match 'Reconnect OpenCode Console to continue'
}

function ConvertFrom-SwAuthResponse {
    param([string]$Agent,[string]$Text)
    # Never return native messages, IDs, labels, URLs or provider names.
    if ($Agent -eq 'grok') {
        # Grok 1.0.104 also lists public models on exit 0. Only an explicit
        # first-line declaration is evidence. Unknown formats stay unknown.
        $first = ($Text -split '\r?\n',2)[0]
        if ($first.Equals('You are not authenticated.')) { return @{status='signed-out'} }
        if ($first.Equals('You are authenticated.') -or $first.Equals('You are logged in with grok.com.')) {
            return @{status='signed-in'}
        }
        return
    }
    if ($Agent -ne 'opencode' -or !$Text.TrimStart().StartsWith('[')) { return }
    try {
        # Preserve the top-level array, including a single item, on 5.1.
        $items = (ConvertFrom-Json -InputObject ('{"items":' + $Text + '}') -ErrorAction Stop).items
        if ($items -isnot [array]) { return }
        $total = 0
        foreach ($provider in $items) {
            if ($provider -isnot [pscustomobject] -or $provider.connections -isnot [array]) { return }
            foreach ($entry in $provider.connections) {
                if ($entry -isnot [pscustomobject] -or $entry.type -isnot [string]) { return }
                if ($entry.type -ceq 'credential') { $total++ }
            }
        }
        return @{savedConnections=$total}
    } catch { return }
}

function Invoke-SwAuth {
    param([hashtable]$Context)
    $options = $Context.Options
    $action = $Context.Operands[0]
    $names = 'claude','codex','grok','opencode','hermes','goose'
    if ($action -eq 'list' -and $Context.Operands.Count -eq 1 -and !$options.DeviceAuth) {
        $agents = foreach ($name in $names) {
            $installed = [bool](Resolve-SwAgent -Agent $name)
            $login = (Get-SwAgentLoginArgument -Agent $name) -join ' '
            [pscustomobject]@{ agent = $name; installed = $installed; login = $login }
        }
        $data = @{ agents = $agents; herdr = [bool](Resolve-SwAgent -Agent herdr) }
        $present = @($agents | Where-Object installed | ForEach-Object agent)
        $summary = 'No supported agents found.'
        if ($present.Count) { $summary = 'Installed agents ' + ($present -join ', ') + '.' }
        return New-SwResult -Command auth -ExitCode 0 -Message $summary -Data $data
    }
    $agent = $Context.Operands[1]
    if ($Context.Operands.Count -ne 2 -or $agent -notin $names -or $action -notin 'login','logout','status') {
        throw '2: Invalid auth command.'
    }
    if ($options.DeviceAuth -and ($action -ne 'login' -or $agent -notin 'codex','grok')) {
        throw '2: --device-auth requires Codex or Grok login.'
    }
    if ($action -eq 'logout' -and $agent -eq 'goose') { throw '2: Use goose configure to manage provider access.' }
    if ($action -eq 'logout' -and $agent -eq 'hermes') { throw '2: Use hermes auth to manage provider access.' }
    $status = 'unknown'
    if ($options.WhatIf) {
        return New-SwResult -Command auth -ExitCode 0 -Message "Would request $agent $action." -Data @{ status = $status }
    }
    if ($action -eq 'logout' -and ($options.Yes -isnot [bool] -or !$options.Yes)) { throw '2: Logout requires --yes.' }
    if ($action -ne 'logout') { Assert-SwAgentPolicy $agent auth }
    if ($agent -eq 'goose' -and $options.Check) { Assert-SwRunBudget }
    $path = Resolve-SwAgent -Agent $agent
    if (!$path) {
        return New-SwResult -Command auth -ExitCode 3 -Message "$agent is not installed. Run shellwave setup $agent." -Data @{ status = $status }
    }
    if ($action -eq 'status') {
        if ($agent -eq 'goose' -and !$options.Check) {
            return New-SwResult auth 0 'Goose unverified. Use auth status goose --check (sends a model request).' @{status='unknown';providerCheck='not-run'}
        }
        if ($agent -in 'grok','opencode','goose') {
            $directory = Get-SwAgentAuthDirectory
            $image = Open-SwAgentImage -Path $path
            try {
                if ($agent -eq 'goose') {
                    $probe = 'info','--check'
                    if ($Context.Capabilities.interactive -and !$Context.Capabilities.isRemoting -and
                        !$Context.Capabilities.isRedirected -and !$options.Json -and !$options.Quiet -and
                        !(Test-SwAgentErrorRedirected)) {
                        $code = Invoke-SwConsoleChild -Path $path -Arguments $probe -Directory $directory
                    } else {
                        $code = Invoke-SwAgentProbe -Path $path -Arguments $probe
                    }
                    if ($code -is [int] -and $code -eq 0) {
                        # The explicit check uses the model but reports no cost.
                        # Keep authentication probes out of project history.
                        Update-SwRunBudget -Outcome @{cost=$null}
                        return New-SwResult auth 0 'Goose provider access verified.' @{status='unknown';providerCheck='verified'}
                    }
                } else {
                    $probe = @('models')
                    if ($agent -eq 'opencode') { $probe = 'auth','list','--format','json' }
                    $meta = Invoke-SwAgentProbe -Path $path -Arguments $probe -Metadata $agent
                    if ($meta -is [hashtable]) {
                        if ($agent -eq 'opencode' -and $meta.savedConnections -is [int] -and $meta.savedConnections -ge 0) {
                            $count = $meta.savedConnections
                            if ($meta.reconnectRequired -eq $true) {
                                return New-SwResult auth 0 "OpenCode saved connections: $count. OpenCode Console needs reconnection. Run shellwave auth login opencode." @{
                                    status='unknown'; savedConnections=$count; reconnectRequired=$true
                                }
                            }
                            return New-SwResult auth 0 "OpenCode saved connections: $count. Access unverified." @{status='unknown';savedConnections=$count}
                        }
                        if ($agent -eq 'grok' -and $meta.status -is [string] -and $meta.status -cin 'signed-out','signed-in') {
                            $status = $meta.status
                        }
                    }
                }
            } catch { $status = 'unknown' }
            finally { $image.Dispose() }
            if ($agent -eq 'goose') {
                return New-SwResult auth 1 'Goose provider check incomplete. Run goose info --check in a terminal.' @{status='unknown';providerCheck='unverified'}
            }
        } elseif ($agent -in 'codex','claude') {
            $null = Get-SwAgentAuthDirectory
            $probe = 'login','status'
            if ($agent -eq 'claude') { $probe = 'auth','status' }
            $image = Open-SwAgentImage -Path $path
            try {
                $code = Invoke-SwAgentProbe -Path $path -Arguments $probe
                # Codex also returns 1 for credential-store and configuration errors.
                if ($code -is [int] -and $code -eq 0) { $status = 'signed-in' }
                elseif ($agent -eq 'claude' -and $code -is [int] -and $code -eq 1) { $status = 'signed-out' }
            } catch { $status = 'unknown' }
            finally { $image.Dispose() }
        }
        return New-SwResult -Command auth -ExitCode 0 -Message "$agent authentication $status." -Data @{ status = $status }
    }
    if ($options.Json -or $options.Quiet -or $Context.Capabilities.isRemoting -or
        $Context.Capabilities.interactive -isnot [bool] -or !$Context.Capabilities.interactive -or
        $Context.Capabilities.isRedirected -or (Test-SwAgentErrorRedirected)) {
        throw '2: Login and logout require an interactive console without redirection, --json or --quiet.'
    }
    $arguments = @('logout')
    if ($action -eq 'login') { $arguments = @(Get-SwAgentLoginArgument -Agent $agent) }
    elseif ($agent -in 'claude','opencode') { $arguments = 'auth','logout' }
    if ($options.DeviceAuth) { $arguments += '--device-auth' }
    $directory = Get-SwAgentAuthDirectory
    $image = Open-SwAgentImage -Path $path
    try { $code = Invoke-SwConsoleChild -Path $path -Arguments $arguments -Directory $directory }
    catch { $code = -1 }
    finally { $image.Dispose() }
    if ($code -is [int] -and $code -eq -2) { return New-SwResult auth 1 "$agent $action cancelled." }
    if ($code -isnot [int] -or $code -ne 0) { return New-SwResult -Command auth -ExitCode 1 -Message "$agent $action failed." }
    New-SwResult -Command auth -ExitCode 0 -Message "$agent $action finished." -Changed $true
}
