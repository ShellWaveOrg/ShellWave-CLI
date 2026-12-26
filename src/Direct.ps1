function Test-SwDirectAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        return [Security.Principal.WindowsPrincipal]::new($identity).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    } finally { $identity.Dispose() }
}

function Get-SwDirectTempPath {
    Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N') + '.msi')
}

function Save-SwDirectMsi {
    param([uri]$Url, [IO.Stream]$Destination)
    # Refuse redirects so a pinned HTTPS source cannot redirect to HTTP.
    $request = [Net.WebRequest]::CreateHttp($Url)
    $request.AllowAutoRedirect = $false
    $request.Timeout = 30000
    $request.ReadWriteTimeout = 60000
    $response = $request.GetResponse()
    try {
        if ([int]$response.StatusCode -ne 200) { throw 'Download failed.' }
        $response.GetResponseStream().CopyTo($Destination)
    } finally { $response.Dispose() }
}

function Get-SwDirectMsiIdentity {
    param([string]$Path)
    $installer = $database = $view = $record = $null
    try {
        $installer = New-Object -ComObject WindowsInstaller.Installer
        $database = $installer.OpenDatabase($Path, 0)
        $view = $database.OpenView("SELECT ``Property``, ``Value`` FROM ``Property`` WHERE ``Property`` = 'UpgradeCode' OR ``Property`` = 'ProductVersion'")
        $view.Execute()
        $values = @{}
        while ($null -ne ($record = $view.Fetch())) {
            $values[$record.StringData(1)] = $record.StringData(2)
            [void][Runtime.InteropServices.Marshal]::ReleaseComObject($record)
            $record = $null
        }
        $view.Close()
        return $values
    } finally {
        foreach ($com in @($record,$view,$database,$installer)) {
            if ($null -ne $com) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($com) }
        }
    }
}

function Invoke-SwDirectMsi {
    param([string]$Arguments)
    $exe = Join-Path ([Environment]::SystemDirectory) 'msiexec.exe'
    $process = Start-Process -FilePath $exe -ArgumentList $Arguments -NoNewWindow -PassThru -ErrorAction Stop
    try { return Wait-SwPackageProcess -Process $process } finally { $process.Dispose() }
}

function Invoke-SwDirectProvider {
    param(
        [ValidateSet('Find','GetInstalled','Install','Upgrade','Uninstall')]
        [Parameter(Mandatory)][string]$Operation,
        [Parameter(Mandatory)]$Component,
        [Parameter(Mandatory)]$Context
    )
    $ErrorActionPreference = 'Stop'
    $families = Get-SwMsiFamily
    $name = $Component.name
    if ($name -isnot [string] -or $name -cnotin $families.Keys) { throw '2: Invalid component.' }
    Write-SwLog -Event provider -Fields @{provider='direct';operation=$Operation;name=$name}
    $current = Get-SwComponent -Name $name
    $result = [pscustomobject]@{
        exitCode=0; message="Checked $name."; changed=$false
        installed=[bool]$current.installed; version=$current.version
    }
    if ($Operation -eq 'GetInstalled') { return $result }
    $remove = $Operation -eq 'Uninstall'
    if (($remove -or $Operation -eq 'Upgrade') -and !$current.installed) {
        $result.message = "$name is not installed."
        return $result
    }
    $props = $Component.PSObject.Properties
    $version = $null
    if ($props['version']) { $version = $Component.version }
    if ($Context.Options.WhatIf -and $Operation -ne 'Find') {
        $result.message = "Would $Operation $name."
        return $result
    }
    if ($remove) {
        if ($name -eq 'connect' -and !$Context.Options.Yes) { throw '2: Removing Connect requires --yes.' }
        # Inspect supplies only family- and scope-verified MSI registrations.
        $code = $current.productCode
        if ($current.name -cne $name -or $code -isnot [string] -or
            $code -notmatch '^\{[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}\}\z' -or [guid]$code -eq [guid]::Empty) {
            $result.exitCode = 3
            $result.message = "No verified MSI registration for $name. Run doctor."
            return $result
        }
    } else {
        if (!$props['url'] -or !$props['sha256'] -or !$version) {
            $result.exitCode = 3
            $result.message = 'Supply --manifest with version, HTTPS url and sha256.'
            return $result
        }
        if ($version -isnot [string] -or $version -notmatch '^[0-9]+(?:\.[0-9]+){1,3}\z' -or
            $Component.url -isnot [string] -or !(Test-SwManifestUri $Component.url) -or
            $Component.sha256 -isnot [string] -or $Component.sha256 -notmatch '^[a-f0-9]{64}\z') {
            throw '2: Invalid direct MSI coordinates.'
        }
        if ($Operation -eq 'Find') {
            $result.version = $version
            $result.message = "Manifest specifies $name $version."
            return $result
        }
        if ($current.installed) {
            $installed = $target = $null
            if (![version]::TryParse($current.version,[ref]$installed) -or ![version]::TryParse($version,[ref]$target)) {
                throw '3: Cannot compare MSI versions. Run doctor.'
            }
            if ($installed -ge $target) {
                $result.message = "$name already meets the requested version."
                return $result
            }
        }
    }
    if ($name -eq 'connect' -and !(Test-SwDirectAdministrator)) {
        $result.exitCode = 6
        $result.message = 'Connect requires an administrator session.'
        return $result
    }
    $file = $lock = $null
    try {
        if ($remove) {
            $native = Invoke-SwDirectMsi -Arguments "/x $code /qn /norestart"
        } else {
            $path = Get-SwDirectTempPath
            $file = [IO.File]::Open($path,'CreateNew','Write','None')
            try { Save-SwDirectMsi -Url $Component.url -Destination $file }
            finally { $file.Dispose() }
            # Keep a read lock from hash verification through msiexec completion.
            $lock = [IO.File]::OpenRead($path)
            $hash = Get-FileHash -Algorithm SHA256 -InputStream $lock
            if ($hash.Hash -ne $Component.sha256) {
                $result.exitCode = 1
                $result.message = 'MSI SHA256 mismatch.'
                return $result
            }
            $metadata = Get-SwDirectMsiIdentity -Path $path
            if ($metadata.UpgradeCode -ne $families[$name] -or $metadata.ProductVersion -ne $version) {
                $result.exitCode = 1
                $result.message = 'MSI family or version mismatch.'
                return $result
            }
            $native = Invoke-SwDirectMsi -Arguments ('/i "{0}" /qn /norestart' -f $path)
        }
        if ($native -in 0,1641,3010) {
            $result.changed = $true
            $result.installed = !$remove
            $result.version = if ($remove) { $null } else { $version }
            $result.message = "$Operation completed for $name."
            if ($native -ne 0) {
                $result.exitCode = 5
                $result.message = "$Operation completed for $name. Restart required."
            }
        } elseif ($remove -and $native -eq 1605) {
            $result.installed = $false
            $result.version = $null
            $result.message = "$name is already absent."
        } else {
            $result.exitCode = if ($native -in 5,740,1925) { 6 } else { 1 }
            $result.message = "Windows Installer returned $native for $name."
        }
    } catch [TimeoutException] {
        $result.exitCode = 1
        $result | Add-Member -NotePropertyName unknown -NotePropertyValue $true
        if ($file) { $result | Add-Member -NotePropertyName pendingInstaller -NotePropertyValue $path }
        $result.message = 'Windows Installer timed out. It may still be running. Check status before retrying.'
    } catch {
        $result.exitCode = 1
        $result.message = "Direct $Operation failed for $name. Check source, permissions and MSI availability."
    } finally {
        if ($lock) { $lock.Dispose() }
        if ($file -and !$result.unknown) { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
    }
    return $result
}
