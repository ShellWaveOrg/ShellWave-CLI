# A child scope gives piped script text its own parameter binder and ShouldProcess context.
& {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact='Low')]
    param(
        [ValidateSet('User','Machine')][string]$Scope = 'User',
        [ValidateNotNullOrEmpty()][string]$SourcePath
    )

    $ErrorActionPreference = 'Stop'

    function Add-SwCliPath {
        param([string]$Directory, [string]$Scope)
        if ($Scope -eq 'User') {
            $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
        } else {
            $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
                'SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $true)
        }
        try {
            # Reading PATH through Environment would expand existing %variables%.
            $current = $key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            foreach ($part in $current.Split(';')) {
                if ([Environment]::ExpandEnvironmentVariables($part.Trim().Trim('"')).TrimEnd('\') -eq $Directory) { return }
            }
            $kind = [Microsoft.Win32.RegistryValueKind]::ExpandString
            if ($current) { $kind = $key.GetValueKind('Path') }
            $key.SetValue('Path', ($current.TrimEnd(';') + ';' + $Directory).TrimStart(';'), $kind)
        } finally {
            $key.Dispose()
        }
    }

    function Save-SwCliRelease {
        param([string]$Directory, [uri]$Uri, [string]$Digest)
        $zip = Join-Path $Directory 'release.zip'
        $client = [Net.WebClient]::new()
        try { $client.DownloadFile($Uri, $zip) }
        catch { throw '3: Could not download the CLI release.' }
        finally { $client.Dispose() }
        if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $Digest) {
            throw '3: CLI release SHA256 mismatch.'
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::OpenRead($zip)
        try {
            $src = [IO.Directory]::CreateDirectory((Join-Path $Directory 'src'))
            if ($archive.Entries.Count -gt 256) { throw '3: Too many ZIP entries.' }
            $total = 0L
            foreach ($entry in $archive.Entries) {
                $total += $entry.Length
                if ($total -gt 32MB -or $entry.FullName -match '[/\\](con|prn|aux|nul|com[0-9]|lpt[0-9])\.' -or
                    ($entry.ExternalAttributes -band 0xF0000000L) -eq 0xA0000000L -or
                    ($entry.ExternalAttributes -band 1024)) { throw '3: Unsafe CLI ZIP entry.' }
                # Extract only direct children of the two known release directories.
                if ($entry.FullName -in $releaseFiles) {
                    $file = Join-Path $Directory $entry.FullName
                } elseif ($entry.FullName -match '\Asrc[/\\]([a-z0-9_-]+\.ps1)\z') {
                    $file = Join-Path $src.FullName $Matches[1]
                } elseif ($entry.FullName -in 'src/','src\') {
                    continue
                } else {
                    throw '3: Unexpected CLI ZIP entry.'
                }
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $file)
            }
        } finally { $archive.Dispose() }
    }

    $releaseFiles = 'shellwave.cmd','install.ps1','ShellWave.psd1','ShellWave.psm1','LICENSE','NOTICE'
    $base = if ($Scope -eq 'Machine') { $env:ProgramFiles } else { Join-Path $env:LOCALAPPDATA 'Programs' }
    $destination = Join-Path $base 'ShellWaveCLI'
    if (!$SourcePath -and (!$PSScriptRoot -or $env:SHELLWAVE_CLI_URL -or $env:SHELLWAVE_CLI_SHA256)) {
        $uri = $null
        if (!$env:SHELLWAVE_CLI_URL -or ![uri]::TryCreate($env:SHELLWAVE_CLI_URL, [UriKind]::Absolute, [ref]$uri) -or
            $uri.Scheme -ne 'https' -or $uri.UserInfo -or $env:SHELLWAVE_CLI_SHA256 -notmatch '\A[0-9a-f]{64}\z') {
            throw '3: Set SHELLWAVE_CLI_URL to an HTTPS URL and SHELLWAVE_CLI_SHA256 to its SHA256 digest.'
        }
    } elseif (!$SourcePath) {
        $SourcePath = $PSScriptRoot
    }
    # Replacing files the Windows installer owns would leave Installed apps with the wrong version.
    $managed = [Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\ShellWave\CLI', 'InstallFolder', $null)
    if ($managed -and $managed.TrimEnd('\') -eq $destination) {
        throw 'ShellWave CLI was installed with the Windows installer. Run the newer installer, or uninstall ShellWave CLI in Settings > Apps first.'
    }
    if (!$PSCmdlet.ShouldProcess($destination, "Install ShellWave CLI and update $Scope PATH")) { return }
    if ($Scope -eq 'Machine') {
        $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
        if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            throw '6: Machine installation requires administrator rights.'
        }
    }
    $id = [guid]::NewGuid().ToString('N')
    $stage = "$destination.stage-$id"
    $backup = "$destination.previous-$id"
    $installLock = $null
    try {
        $null = [IO.Directory]::CreateDirectory($stage)
        if ($SourcePath) {
            $root = (Get-Item -LiteralPath $SourcePath).FullName
            foreach ($name in $releaseFiles) {
                [IO.File]::Copy((Join-Path $root $name), (Join-Path $stage $name))
            }
            $src = [IO.Directory]::CreateDirectory((Join-Path $stage 'src'))
            foreach ($scriptFile in Get-ChildItem -LiteralPath (Join-Path $root 'src') -File -Filter '*.ps1') {
                $scriptFile.CopyTo((Join-Path $src.FullName $scriptFile.Name)) | Out-Null
            }
        } else {
            Save-SwCliRelease -Directory $stage -Uri $uri -Digest $env:SHELLWAVE_CLI_SHA256
            [IO.File]::Delete((Join-Path $stage 'release.zip'))
        }
        foreach ($name in $releaseFiles + @('src\Entry.ps1','src\Core.ps1','src\Arguments.ps1','src\Release.ps1')) {
            if (![IO.File]::Exists((Join-Path $stage $name))) { throw '3: Incomplete CLI release.' }
        }
        . "$stage\src\Release.ps1"
        if (!(Test-SwReleaseModule -Directory $stage)) { throw '3: Incomplete CLI release or module failed to load.' }
        $candidate = [version](Import-PowerShellDataFile -LiteralPath "$stage\ShellWave.psd1").ModuleVersion
        # Serialize the version check and swap across concurrent bootstrap runs.
        $installLock = [IO.FileStream]::new("$destination.install.lock",'OpenOrCreate','ReadWrite','None',4096,'DeleteOnClose')
        if ([IO.Directory]::Exists($destination)) {
            $existing = Get-Item -LiteralPath $destination -Force
            if (($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                ![IO.File]::Exists((Join-Path $destination 'ShellWave.psd1'))) {
                throw 'Refusing to replace an unrelated directory.'
            }
            $installed = [version](Import-PowerShellDataFile -LiteralPath "$destination\ShellWave.psd1").ModuleVersion
            if (!$installed -or $candidate -lt $installed) { throw 'Refusing CLI downgrade or unreadable installed version.' }
            [IO.Directory]::Move($destination, $backup)
        }
        try {
            [IO.Directory]::Move($stage, $destination)
            Add-SwCliPath -Directory $destination -Scope $Scope
        } catch {
            if (![IO.Directory]::Exists($stage)) { [IO.Directory]::Move($destination, $stage) }
            if ([IO.Directory]::Exists($backup)) { [IO.Directory]::Move($backup, $destination) }
            throw
        }
        if ([IO.Directory]::Exists($backup)) { [IO.Directory]::Delete($backup, $true) }
        # Registry changes do not refresh the PowerShell process running this script.
        $entries = foreach ($part in ($env:Path -split ';')) { $part.Trim().Trim('"').TrimEnd('\') }
        if ($destination -notin $entries) {
            if ($env:Path) { $env:Path = $env:Path.TrimEnd(';') + ';' + $destination }
            else { $env:Path = $destination }
        }
    } finally {
        if ($installLock) { $installLock.Dispose() }
        if ([IO.Directory]::Exists($stage)) { [IO.Directory]::Delete($stage, $true) }
    }
} @args
