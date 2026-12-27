function Get-SwConfigPath {
    param([string]$Scope)
    $base = $env:APPDATA
    if ($Scope -eq 'Machine') { $base = $env:PROGRAMDATA }
    if ($base -notmatch '^(?:[a-z]:\\|\\\\)') { throw '3: Configuration directory unavailable.' }
    return [IO.Path]::Combine($base, 'ShellWave\cli\config.json')
}

function ConvertTo-SwSetting {
    param([string]$Key, $Value, [switch]$Stored)
    switch ($Key) {
        provider { $choices = @('auto','winget','direct') }
        logLevel { $choices = @('info','debug','warn','error') }
        { $_ -in 'ascii','noColor' } {
            if ($Value -is [bool]) { return $Value }
            if (!$Stored -and $Value -is [string]) {
                if ($Value -in 'true','1') { return $true }
                if ($Value -in 'false','0') { return $false }
            }
            throw "2: $Key requires true or false."
        }
        default { throw '2: Unknown configuration key.' }
    }
    if ($Value -isnot [string] -or $Value -notin $choices) {
        throw "2: $Key requires one of $($choices -join ', ')."
    }
    return $Value.ToLowerInvariant()
}

function Read-SwConfigFile {
    param([string]$Path)
    $settings = @{}
    if ([IO.File]::Exists($Path)) {
        try {
            $json = [IO.File]::ReadAllText($Path)
            if ($json.TrimStart()[0] -ne '{') { throw 'Expected object.' }
            $parsed = ConvertFrom-Json -InputObject $json -ErrorAction Stop
            foreach ($p in $parsed.PSObject.Properties) {
                $settings[$p.Name] = ConvertTo-SwSetting -Key $p.Name -Value $p.Value -Stored
            }
        } catch { throw '2: Invalid or unreadable ShellWave CLI config.json.' }
    }
    return $settings
}

function Get-SwConfig {
    $result = @{ provider='auto'; logLevel='info'; noColor=$false; ascii=$false }
    foreach ($scope in 'Machine','User') {
        $layer = Read-SwConfigFile -Path (Get-SwConfigPath -Scope $scope)
        foreach ($key in $layer.Keys) { $result[$key] = $layer[$key] }
    }
    $overrides = @{
        provider=$env:SHELLWAVE_PROVIDER; logLevel=$env:SHELLWAVE_LOG_LEVEL
        noColor=$env:SHELLWAVE_NO_COLOR; ascii=$env:SHELLWAVE_ASCII
    }
    foreach ($key in $overrides.Keys) {
        if ($overrides[$key]) {
            $result[$key] = ConvertTo-SwSetting -Key $key -Value $overrides[$key]
        }
    }
    return $result
}

function Set-SwConfig {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='CLI supplies explicit DryRun.')]
    param([string]$Key, $Value, [ValidateSet('User','Machine')][string]$Scope='User', [bool]$DryRun=$false)
    $normalized = ConvertTo-SwSetting -Key $Key -Value $Value
    $path = Get-SwConfigPath -Scope $Scope
    if ($DryRun) {
        $layer = Read-SwConfigFile -Path $path
        return !($layer.ContainsKey($Key) -and $layer[$Key] -eq $normalized)
    }
    $guard = $null
    $folder = [IO.Path]::GetDirectoryName($path)
    $temp = [IO.Path]::Combine($folder,[IO.Path]::GetRandomFileName())
    try {
        $null = [IO.Directory]::CreateDirectory($folder)
        # The atomic replacement protects readers. A stable sibling lock also
        # prevents two writers reading the same old snapshot and losing a key.
        $timer = [Diagnostics.Stopwatch]::StartNew()
        while (!$guard) {
            try { $guard = [IO.File]::Open("$path.lock",'OpenOrCreate','ReadWrite','None') }
            catch [IO.IOException] {
                if ($timer.ElapsedMilliseconds -ge 3000) { throw }
                Start-Sleep -Milliseconds 30
            }
        }
        $layer = Read-SwConfigFile -Path $path
        if ($layer.ContainsKey($Key) -and $layer[$Key] -eq $normalized) { return $false }
        $layer[$Key] = $normalized
        [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $layer))
        if ([IO.File]::Exists($path)) { [IO.File]::Replace($temp,$path,[NullString]::Value) }
        else { [IO.File]::Move($temp,$path) }
    } catch [UnauthorizedAccessException] {
        if ($Scope -eq 'Machine') { throw '6: Machine configuration requires write access. Run as administrator.' }
        throw 'Cannot write user configuration.'
    } catch {
        if ($_.Exception.Message -like '2:*') { throw }
        throw 'Cannot write CLI configuration.'
    } finally {
        if ($guard) { $guard.Dispose() }
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
    return $true
}

function Get-SwLogPath {
    if ($env:LOCALAPPDATA -notmatch '^(?:[a-z]:\\|\\\\)') { throw 'Log directory unavailable.' }
    return [IO.Path]::Combine($env:LOCALAPPDATA,'ShellWave\cli\logs\cli.log')
}

function Write-SwLog {
    param([Alias('Event')][string]$EventName, [hashtable]$Fields, [string]$Level='info')
    # Keep only known vocabulary, never arbitrary command text, paths or exceptions.
    try {
        $levels = @('debug','info','warn','error')
        if ($Level -notin $levels) { return }
        if ($EventName -notin 'start','end','provider') {
            $threshold = Get-Variable -Name SwLogLevel -Scope Script -ValueOnly -ErrorAction SilentlyContinue
            if ($threshold -notin $levels) { $threshold = (Get-SwConfig).logLevel }
            if ($levels.IndexOf($Level.ToLowerInvariant()) -lt $levels.IndexOf($threshold.ToLowerInvariant())) { return }
        }
        if ($EventName -notin 'start','end','finish','command','provider','error','complete','failure','success','dispatch','result') {
            $EventName = '[redacted]'
        }
        $record = [ordered]@{ time=[datetime]::UtcNow.ToString('o'); level=$Level; event=$EventName }
        $allowed = @{
            provider=@('auto','direct','winget')
            operation=@('Find','GetInstalled','Install','Upgrade','Uninstall')
            name=@('desktop','connect')
                command=@('install','update','uninstall','status','stats','doctor','version','help','export','apply','config','self-update','tui','session','auth') +
                    @('ask','explain','compare','review','commit-message','prompt','worktree','context','history','usage','shell-init','setup','analytics','team','tasks','workspace','connect','policy')
        }
        foreach ($key in $allowed.Keys) {
            if ($Fields[$key] -is [string] -and $Fields[$key] -in $allowed[$key]) { $record[$key]=$Fields[$key] }
        }
        if ($Fields['arguments'] -is [string[]] -or $Fields['arguments'] -is [object[]]) {
            $safe = $allowed.command + $allowed.name + @('get','set','list','--json','--quiet','--yes','--no-color','--ascii','--what-if','--help','--version')
            $maskNext = $false
            $record.arguments = @(foreach ($arg in ($Fields.arguments | Select-Object -First 64)) {
                if (($EventName -eq 'start' -and ($Fields['command'] -eq 'apply' -or ($Fields['command'] -eq 'config' -and $arg -notin 'get','set','list'))) -or $maskNext -or $arg -isnot [string]) { '[redacted]'; $maskNext=$false }
                elseif ($arg -in '--manifest','--scope','--provider','--log-level') { $arg; $maskNext=$true }
                elseif ($arg -in $safe) { $arg }
                else { '[redacted]' }
            })
        }
        if ($Fields['exitCode'] -is [int] -and $Fields.exitCode -in (0..6)) { $record.exitCode=$Fields.exitCode }
        if ($Fields['changed'] -is [bool]) { $record.changed=$Fields.changed }
        $path = Get-SwLogPath
        $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        if ([IO.File]::Exists($path) -and ([IO.FileInfo]$path).Length -ge 1MB) {
            [IO.File]::Delete("$path.1")
            [IO.File]::Move($path,"$path.1")
        }
        [IO.File]::AppendAllText($path, (ConvertTo-Json $record -Compress) + [Environment]::NewLine)
    } catch { return } # Logging is best-effort even when the configuration is broken.
}

function Get-SwLogTail {
    param([int]$Count=20)
    if ($Count -le 0) { return }
    try {
        $path = Get-SwLogPath
        $lines = [Collections.Generic.Queue[string]]::new()
        foreach ($file in "$path.1",$path) {
            if (![IO.File]::Exists($file)) { continue }
            foreach ($line in [IO.File]::ReadLines($file)) {
                if ($lines.Count -ge $Count) { $null = $lines.Dequeue() }
                $lines.Enqueue($line)
            }
        }
        return $lines
    } catch { return }
}

function Expand-SwCliRelease {
    param([string]$Archive, [string]$Destination)
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    $zip = [IO.Compression.ZipFile]::OpenRead($Archive)
    try {
        $seen = @{}
        $required = @('shellwave.cmd','install.ps1','ShellWave.psd1','ShellWave.psm1','LICENSE','NOTICE')
        $size = 0L
        if ($zip.Entries.Count -gt 256) { throw 'Too many entries.' }
        foreach ($entry in $zip.Entries) {
            $name = $entry.FullName.Replace('\','/')
            if ($name -eq 'src/' -and !$entry.Length) { continue }
            $size += $entry.Length
            if ($seen.ContainsKey($name) -or $size -gt 32MB -or
                ($name -notin $required -and $name -notmatch '\Asrc/[a-z0-9_-]+\.ps1\z') -or
                $name -match '^src/(con|prn|aux|nul|com[0-9]|lpt[0-9])\.' -or
                ($entry.ExternalAttributes -band 0xF0000000L) -eq 0xA0000000L -or
                ($entry.ExternalAttributes -band 1024)) { throw 'Unsafe archive entry.' }
            $seen[$name] = $true
        }
        foreach ($name in $required + @('src/Entry.ps1','src/Core.ps1','src/Arguments.ps1','src/Release.ps1')) {
            if (!$seen.ContainsKey($name)) { throw 'Incomplete release.' }
        }
        $null = [IO.Directory]::CreateDirectory([IO.Path]::Combine($Destination,'src'))
        foreach ($entry in $zip.Entries) {
            if ($entry.Name) {
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,[IO.Path]::Combine($Destination,$entry.FullName))
            }
        }
    } finally { $zip.Dispose() }
}

function Get-SwCliInstallerFolder {
    # Written by the Windows installer (packaging/ShellWave.CLI.wxs) and removed when it uninstalls.
    [Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\ShellWave\CLI','InstallFolder',$null)
}

function Invoke-SwCliUpdate {
    param($Context)
    $managed = Get-SwCliInstallerFolder
    if ($managed -and $managed.TrimEnd('\') -eq "$($Context.Root)".TrimEnd('\')) {
        return New-SwResult -Command self-update -ExitCode 1 -Data @{} -Message (
            'This copy was installed with the Windows installer. Run the newer installer to update it.')
    }
    $current = [version](Import-PowerShellDataFile -LiteralPath (Join-Path $Context.Root 'ShellWave.psd1') -ErrorAction Stop).ModuleVersion
    $data = @{version=$current.ToString()}
    $policy = Get-SwMachinePolicy
    if ($Context.Options.Managed -and !$policy.UpdateUrl) {
        throw '3: Managed updates require an approved URL, SHA-256 and publisher in machine policy.'
    }
    if ($policy.UpdateUrl) {
        $url = $policy.UpdateUrl -as [uri]
        $pin = $policy.UpdateSha256
    } else {
        $url = $env:SHELLWAVE_CLI_URL -as [uri]
        $pin = $env:SHELLWAVE_CLI_SHA256
    }
    if (!$url -or !$url.IsAbsoluteUri -or $url.Scheme -ne 'https' -or $url.UserInfo -or $pin -notmatch '\A[a-f0-9]{64}\z') {
        throw '3: Set SHELLWAVE_CLI_URL to an HTTPS release ZIP and SHELLWAVE_CLI_SHA256 to its trusted SHA-256.'
    }
    $running = [IO.Path]::GetFullPath($Context.Root).TrimEnd('\')
    $scope = $null
    if ($running -eq "$env:LOCALAPPDATA\Programs\ShellWaveCLI") { $scope = 'User' }
    elseif ($running -eq "$env:ProgramFiles\ShellWaveCLI") { $scope = 'Machine' }
    if ($scope -and $Context.Options.Scope -and $Context.Options.Scope -ne $scope) {
        throw "2: This CLI is installed for $scope. Omit --scope or select the matching installation."
    }
    if (!$scope) {
        $code = if ($Context.Options.WhatIf) { 0 } else { 1 }
        return New-SwResult -Command self-update -ExitCode $code -Message 'This copy is outside the CLI installer folders. Use its original installation method.' -Data $data
    }
    if ($Context.Options.WhatIf) {
        return New-SwResult -Command self-update -ExitCode 0 -Message 'Would verify the pinned release and install if newer.' -Data $data
    }
    $work = [IO.Path]::Combine([IO.Path]::GetTempPath(),[guid]::NewGuid().ToString())
    $archive = Join-Path $work 'release.zip'
    $source = Join-Path $work 'release'
    $stage = 'download'
    try {
        $null = [IO.Directory]::CreateDirectory($work)
        $ProgressPreference = 'SilentlyContinue'
        $null = Invoke-WebRequest -Uri $url -UseBasicParsing -OutFile $archive -TimeoutSec 60 -MaximumRedirection 0 -ErrorAction Stop
        $stage = 'SHA-256 verification'
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256 -ErrorAction Stop).Hash -ne $pin) { throw 'Mismatch.' }
        $stage = 'archive validation'
        Expand-SwCliRelease -Archive $archive -Destination $source
        $stage = 'publisher verification'
        if ($policy.UpdateUrl) { Assert-SwReleaseSigner -Directory $source -Thumbprint $policy.PublisherThumbprint }
        $target = [version](Import-PowerShellDataFile -LiteralPath (Join-Path $source 'ShellWave.psd1') -ErrorAction Stop).ModuleVersion
        if ($target -lt $current) {
            return New-SwResult -Command self-update -ExitCode 1 -Message 'Refusing CLI downgrade.' -Data $data
        }
        if ($target -eq $current) {
            return New-SwResult -Command self-update -ExitCode 0 -Message 'CLI already at pinned version.' -Data $data
        }
        $stage = 'installation'
        $ErrorActionPreference = 'Stop'
        . "$PSScriptRoot\Release.ps1"
        if (!(Test-SwReleaseModule -Directory $source)) { throw 'Incomplete release.' }
        $null = & (Join-Path $source 'install.ps1') -SourcePath $source -Scope $scope
        $stage = 'installed version verification'
        if ([version](Import-PowerShellDataFile -LiteralPath "$running\ShellWave.psd1").ModuleVersion -ne $target) {
            throw 'Installation did not update the running copy.'
        }
        $data.version = $target.ToString()
        return New-SwResult -Command self-update -ExitCode 0 -Message "Updated CLI to $target." -Changed $true -Data $data
    } catch {
        if ($stage -eq 'installation' -and $_.Exception.Message -match '^6:') { throw '6: CLI installation requires elevation.' }
        return New-SwResult -Command self-update -ExitCode 1 -Message "CLI update failed during $stage." -Data $data
    } finally {
        if ([IO.Directory]::Exists($work)) { [IO.Directory]::Delete($work,$true) }
    }
}

function Invoke-SwState {
    param($Context)
    if ($Context.Command -eq 'self-update') { return Invoke-SwCliUpdate -Context $Context }
    $settings = $Context.Config
    $changed = $false
    $message = 'Current CLI settings.'
    switch ($Context.Operands[0]) {
        'get' {
            $key = $Context.Operands[1]
            if ($key -notin 'provider','logLevel','ascii','noColor') { throw '2: Unknown configuration key.' }
            $settings = @{$key=$settings[$key]}
            $message = "$key = $($settings[$key])"
        }
        'set' {
            $dry = [bool]$Context.Options.WhatIf
            $would = Set-SwConfig -Key $Context.Operands[1] -Value $Context.Operands[2] -Scope $Context.Options.Scope -DryRun $dry
            $message = 'Setting already saved.'
            if ($would -and $dry) { $message = 'Would save CLI setting.' }
            elseif ($would) {
                $changed = $true
                $settings = Get-SwConfig
                $message = 'Saved CLI setting.'
            }
        }
        'list' { $message = "provider=$($settings.provider), logLevel=$($settings.logLevel), noColor=$($settings.noColor), ascii=$($settings.ascii)" }
        default { throw '2: Expected config get, set or list.' }
    }
    return New-SwResult -Command config -ExitCode 0 -Message $message -Data @{settings=$settings} -Changed $changed
}
