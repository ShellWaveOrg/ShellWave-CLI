function Get-SwMsiFamily {
    return @{
        desktop = '{7D6A6BED-97E3-4F51-A5F2-AFC24F45F2CE}'
        connect = '{DEA39918-FC5D-4E72-973F-0B2D6B35C16B}'
    }
}

function Get-SwMsiRegistration {
    param([string]$Family, [int]$InstallContext)
    $installer = New-Object -ComObject WindowsInstaller.Installer -ErrorAction Stop
    foreach ($code in $installer.RelatedProducts($Family)) {
        $guid = [guid]::Empty
        if (-not [guid]::TryParseExact($code, 'B', [ref]$guid)) { continue }
        # ProductsEx restricts the family match to this user (3) or machine (4).
        foreach ($product in $installer.ProductsEx($code, '', $InstallContext)) {
            # Windows PowerShell does not reliably bind parameterless MSI COM properties.
            if ($product.GetType().InvokeMember('State', 'GetProperty', $null, $product, $null) -ne 5) { continue }
            $version = $product.InstallProperty('VersionString')
            if ($version -notmatch '^\d+(\.\d+){1,3}$') { $version = $null }
            [pscustomobject]@{ productCode = $code; version = $version }
        }
    }
}

function Get-SwComponent {
    param([Parameter(Mandatory)][ValidateSet('desktop','connect')][string]$Name)
    $family = (Get-SwMsiFamily)[$Name]
    if ($Name -eq 'desktop') {
        $scopeId = 3
        $path = "$env:LOCALAPPDATA\Programs\ShellWave\ShellWave.exe"
    } else {
        $scopeId = 4
        $path = "$env:ProgramFiles\ShellWave Connect\ShellWave.Connect.exe"
    }
    $result = [pscustomobject]@{
        name = $Name.ToLowerInvariant(); installed = $false; version = $null
        productCode = $null; path = $path; healthy = $false; detail = 'MSI not installed'
    }
    try {
        $records = @(Get-SwMsiRegistration -Family $family -InstallContext $scopeId)
    } catch { throw '3: Cannot query Windows Installer registration.' }
    $binary = Test-Path -LiteralPath $path -PathType Leaf -ErrorAction SilentlyContinue
    $service = $null
    if ($Name -eq 'connect') {
        $service = Get-Service -Name ShellWaveConnect -ErrorAction SilentlyContinue
    }
    $result.installed = $records.Count -gt 0
    if ($records.Count -eq 0) {
        if ($binary -or $service) { $result.detail = 'Files or service found without matching MSI registration' }
    } elseif ($records.Count -gt 1) {
        $result.detail = 'Multiple matching MSI registrations'
    } else {
        $result.version = $records[0].version
        $result.productCode = $records[0].productCode
        if (-not $result.version) { $result.detail = 'MSI version unavailable' }
        elseif (-not $binary) { $result.detail = 'Executable missing or inaccessible' }
        elseif ($Name -eq 'connect' -and -not $service) { $result.detail = 'Service missing or inaccessible' }
        elseif ($service -and $service.Status -ne 'Running') { $result.detail = 'Service not running' }
        else { $result.healthy = $true; $result.detail = 'Installed and healthy' }
    }
    $result
}

function Get-SwConnectFileVersion {
    param([string]$Path)
    try {
        $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
        return [version]::new($info.FileMajorPart,$info.FileMinorPart,$info.FileBuildPart)
    } catch { return $null }
}

function Get-SwConnectRetentionFloor {
    # Desktop ConnectAgent.Retained is the first shared MSI component layout.
    return [version]'0.27.0'
}

function Get-SwConnectUpgradeIssue {
    param($Current)
    if (!$Current.installed) { return $null }
    # Check registration and the service executable without opening any grants.
    $floor = Get-SwConnectRetentionFloor
    $registered = $null
    $unknown = 'Cannot verify the installed Connect version. Run shellwave doctor and check Installed apps before upgrading.'
    if (![version]::TryParse([string]$Current.version,[ref]$registered)) { return $unknown }
    $old = "Connect versions before $floor cannot be upgraded in place without risking device approvals. Review approvals in Desktop first. Uninstalling removes them."
    if ($registered -lt $floor) { return $old }
    $binary = Get-SwConnectFileVersion $Current.path
    if (!$binary) { return $unknown }
    if ($binary -lt $floor) { return $old }
    return $null
}

function Get-SwReportCount {
    param([string]$Root = $env:LOCALAPPDATA)
    $directory = "$Root\ShellWave\Logs"
    try {
        $count = 0
        foreach ($file in [IO.Directory]::EnumerateFiles($directory, 'update-*.txt')) {
            if ([IO.Path]::GetFileName($file) -cmatch '^update-\d{8}-\d{6}-\d{3}(-\d+)?\.txt$') { $count++ }
        }
        return $count
    } catch [IO.DirectoryNotFoundException] { return 0 }
    catch { return $null }
}

function Test-SwInspectNetwork {
    $client = New-Object Net.Sockets.TcpClient
    try {
        $task = $client.ConnectAsync('cdn.winget.microsoft.com', 443)
        return ($task.Wait(2000) -and $client.Connected)
    } catch { return $false }
    finally { $client.Dispose() }
}

function Get-SwInspectWingetVersion {
    param([string]$Path)
    $process = New-Object Diagnostics.Process
    try {
        $process.StartInfo.FileName = $Path
        $process.StartInfo.Arguments = '--version'
        $process.StartInfo.UseShellExecute = $false
        $process.StartInfo.CreateNoWindow = $true
        $process.StartInfo.RedirectStandardOutput = $true
        $process.StartInfo.RedirectStandardError = $true
        $null = $process.Start()
        $line = $process.StandardOutput.ReadLineAsync()
        if (-not $process.WaitForExit(3000)) { $process.Kill(); return }
        if ($process.ExitCode -eq 0 -and $line.Wait(200) -and $line.Result -match '^v?\d+(\.\d+){1,3}[-.\w]*$') {
            return $line.Result
        }
    } catch { return }
    finally { $process.Dispose() }
}

function Test-SwInspectElevation {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } finally { $identity.Dispose() }
}

function Get-SwInspectCheck {
    param([string]$Name, [bool]$Passed, [string]$Detail, [string]$Fix, [switch]$Required)
    $state = 'warn'
    if ($Passed) { $state = 'ok' }
    elseif ($Required) { $state = 'error' }
    [pscustomobject]@{ name = $Name; state = $state; detail = $Detail; fix = $Fix }
}

function Test-SwInspectPath {
    [bool](Get-Command shellwave.cmd -CommandType Application -ErrorAction SilentlyContinue)
}

function Get-SwWorkspaceCheck {
    param($Context)
    # Discovery only. Never sign in, start a server or call an agent for Doctor.
    $git = Resolve-SwGit
    Get-SwInspectCheck -Name Git -Passed ([bool]$git) -Detail $(if ($git) { 'Git found' } else { 'Git unavailable' }) -Fix 'Install Git for Windows for review, worktrees and editing.'
    $available = @(foreach ($name in 'claude','codex','grok','opencode','hermes','goose') {
        if (Resolve-SwAgent -Agent $name) { $name }
    })
    $detail = if ($available.Count) { $available -join ', ' } else { 'No supported agents found' }
    Get-SwInspectCheck -Name Agents -Passed ([bool]$available.Count) -Detail $detail -Fix 'Run shellwave auth list to check executable discovery. Agent requests can use external services.'
    $herdr = Resolve-SwAgent -Agent herdr
    Get-SwInspectCheck -Name Herdr -Passed ([bool]$herdr) -Detail $(if ($herdr) { 'Executable found' } else { 'Unavailable' }) -Fix 'Install Herdr for persistent sessions or use foreground sessions.'
    try {
        $path = Get-SwDataPath sessions.json
        $db = Read-SwRegistryFile -Path $path
        $detail = if ([IO.File]::Exists($path)) { "Readable, $($db.sessions.Count) records" } else { 'No registry yet' }
        Get-SwInspectCheck -Name Sessions -Passed $true -Detail $detail -Fix 'Back up sessions.json before changing the registry.'
    } catch { Get-SwInspectCheck -Name Sessions -Passed $false -Detail 'Session registry unavailable' -Fix 'Check access and the contents of sessions.json.' }
    $root = ([string]$Context.Root).TrimEnd('\')
    $managed = Get-SwCliInstallerFolder
    $owner = if ($managed -and $managed.TrimEnd('\') -eq $root) { 'Windows installer' }
        elseif ($root -eq "$env:LOCALAPPDATA\Programs\ShellWaveCLI") { 'User script installation' }
        elseif ($root -eq "$env:ProgramFiles\ShellWaveCLI") { 'Machine script installation' }
        elseif ($root -match '\\scoop\\apps\\shellwave-cli\\') { 'Scoop' }
        else { 'Source checkout or custom installation' }
    Get-SwInspectCheck -Name Installation -Passed $true -Detail $owner -Fix 'Update with the tool that installed this copy.'
}

function Get-SwDoctorCheck {
    param($Context)
    Get-SwWorkspaceCheck $Context
    $ps = $PSVersionTable.PSVersion
    Get-SwInspectCheck -Name PowerShell -Passed ($ps -ge [version]'5.1') -Detail "$ps" -Fix 'Use Windows PowerShell 5.1 or PowerShell 7.' -Required
    $os = [Environment]::OSVersion.Version
    $x64 = [Environment]::Is64BitProcess
    Get-SwInspectCheck -Name OS -Passed ($os.Build -ge 17763 -and $x64) -Detail "Windows $os, 64-bit process=$x64" -Fix 'Use 64-bit PowerShell on Windows build 17763 or newer.' -Required
    $winget = Resolve-SwWinget
    $version = $null
    $detail = 'Not found'
    if ($winget) {
        $version = Get-SwInspectWingetVersion -Path $winget
        $detail = 'Version unavailable'
        if ($version) { $detail = $version }
    }
    Get-SwInspectCheck -Name WinGet -Passed ([bool]$version) -Detail $detail -Fix 'Check App Installer or use --provider direct.'
    $admin = Test-SwInspectElevation
    Get-SwInspectCheck -Name Elevation -Passed $admin -Detail "Elevated=$admin" -Fix 'Use an administrator session for Connect installation or removal.'
    $policy = Get-ExecutionPolicy
    Get-SwInspectCheck -Name ExecutionPolicy -Passed ($policy -ne 'Restricted') -Detail "$policy" -Fix 'Consult your administrator about script policy.'
    $mode = $ExecutionContext.SessionState.LanguageMode
    Get-SwInspectCheck -Name LanguageMode -Passed ($mode -eq 'FullLanguage') -Detail "$mode" -Fix 'Use an approved FullLanguage session.' -Required
    $caps = $Context.Capabilities
    Get-SwInspectCheck -Name Console -Passed ([bool]$caps.canReadKey) -Detail "Interactive=$($caps.interactive), VT=$($caps.vt), glyphs=$($caps.glyphs)" -Fix 'Use CLI commands or an interactive console.'
    $online = Test-SwInspectNetwork
    Get-SwInspectCheck -Name Network -Passed $online -Detail "cdn.winget.microsoft.com TCP 443 reachable=$online" -Fix 'Check DNS, proxy or firewall settings.'
    $shim = Test-SwInspectPath
    Get-SwInspectCheck -Name PATH -Passed ([bool]$shim) -Detail "shellwave.cmd found=$([bool]$shim)" -Fix 'Add the CLI directory to PATH and reopen the shell.'
    foreach ($name in 'desktop','connect') {
        try {
            $item = Get-SwComponent -Name $name
            Get-SwInspectCheck -Name $name -Passed $item.healthy -Detail $item.detail -Fix "Install or repair $name if needed."
        } catch {
            Get-SwInspectCheck -Name $name -Passed $false -Detail 'Registration unavailable' -Fix 'Check Windows Installer access.'
        }
    }
}

function Invoke-SwInspect {
    param([hashtable]$Context)
    $command = $Context.Command
    if ($command -eq 'doctor') {
        $checks = @(Get-SwDoctorCheck -Context $Context)
        $errorsFound = @($checks | Where-Object state -eq error).Count
        $warnings = @($checks | Where-Object state -eq warn).Count
        $code = 0
        if ($errorsFound) { $code = 3 }
        return New-SwResult -Command $command -ExitCode $code -Message "Doctor found $errorsFound errors and $warnings warnings." -Data @{
            provider = $Context.Provider; checks = $checks
        }
    }
    $items = @(Get-SwComponent -Name desktop; Get-SwComponent -Name connect)
    $installed = @($items | Where-Object installed).Count
    if ($command -eq 'stats') {
        $reports = Get-SwReportCount
        $note = 'Usage unavailable because ShellWave has no supported aggregate usage API.'
        $label = "$reports"
        if ($null -eq $reports) { $label = 'unavailable' }
        return New-SwResult -Command $command -ExitCode 0 -Message "$installed installed, retained update failure reports $label. $note" -Data @{
            installedComponents = $installed; updateFailureReports = $reports; usage = $null; usageNote = $note
        }
    }
    $summary = ($items | ForEach-Object { "$($_.name) $($_.version) $($_.detail)" }) -join ', '
    New-SwResult -Command $command -ExitCode 0 -Message $summary -Data @{ components = $items }
}
