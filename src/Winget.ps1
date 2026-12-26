function Resolve-SwWinget {
    # App execution aliases can be unavailable under SYSTEM and WinRM.
    $command = Get-Command winget.exe -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($command -and $command.Path -notlike '*\Microsoft\WindowsApps\winget.exe') {
        return $command.Path
    }

    $appx = Get-Command Get-AppxPackage -CommandType Cmdlet,Function -ErrorAction SilentlyContinue
    if ($appx) {
        try {
            foreach ($package in (& $appx -Name Microsoft.DesktopAppInstaller -ErrorAction Stop)) {
                if ($package.InstallLocation) {
                    $path = Join-Path $package.InstallLocation winget.exe
                    if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
                }
            }
        } catch {
            Write-Verbose 'AppX lookup failed. Checking provisioned packages.'
        }
    }
    if ($env:ProgramFiles) {
        $folders = Get-ChildItem -LiteralPath "$env:ProgramFiles\WindowsApps" -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^Microsoft\.DesktopAppInstaller_([0-9.]+)_x64__8wekyb3d8bbwe$' } |
            Sort-Object { [version]($_.Name.Split('_')[1]) } -Descending
        foreach ($folder in $folders) {
            $path = Join-Path $folder.FullName winget.exe
            if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
        }
    }
    if ($command) { return $command.Path }
    return $null
}

function Wait-SwPackageProcess {
    param([Diagnostics.Process]$Process,[int]$Milliseconds=1800000)
    # Windows Installer may already be servicing a transaction. Never terminate it on timeout.
    if (!$Process.WaitForExit($Milliseconds)) {
        throw [TimeoutException]::new('Package process is still running.')
    }
    return $Process.ExitCode
}

function Invoke-SwWingetNative {
    param([string]$Path, [string[]]$Arguments)
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $Path
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    # Only validated IDs, versions, switches and the system-generated export path.
    $info.Arguments = (@(foreach ($word in $Arguments) {
        if ($word -match '\s') { '"' + $word + '"' } else { $word }
    }) -join ' ')
    $info.RedirectStandardOutput = $info.RedirectStandardError = $true
    $process = [Diagnostics.Process]::Start($info)
    try {
        $null = $process.StandardOutput.BaseStream.CopyToAsync([IO.Stream]::Null)
        $null = $process.StandardError.BaseStream.CopyToAsync([IO.Stream]::Null)
        Wait-SwPackageProcess -Process $process
    } finally { $process.Dispose() }
}

function Read-SwWingetInventory {
    param([string]$Path, [string]$Id, [psobject]$Result)
    $inventory = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop |
        ConvertFrom-Json -ErrorAction Stop
    if ($inventory.Sources -isnot [array]) { throw 'Invalid WinGet export.' }
    foreach ($source in $inventory.Sources) {
        if ($source.Packages -isnot [array]) { throw 'Invalid WinGet package list.' }
        foreach ($package in $source.Packages) {
            if ($package.PackageIdentifier -isnot [string]) { throw 'Invalid WinGet identifier.' }
            if ($package.PackageIdentifier -ceq $Id) {
                $Result.installed = $true
                $Result.message = 'WinGet package installed.'
                if ($package.PSObject.Properties['Version'] -and $package.Version -is [string]) {
                    $Result.version = $package.Version
                }
                return
            }
        }
    }
    $Result.message = 'WinGet package not installed.'
}

function Invoke-SwWingetProvider {
    param(
        [ValidateSet('Find','GetInstalled','Install','Upgrade','Uninstall')][string]$Operation,
        [psobject]$Component,
        [hashtable]$Context
    )
    Write-SwLog -Event provider -Fields @{provider='winget'; operation=$Operation; name=$Component.name}
    $result = [pscustomobject]@{
        exitCode=0; message="WinGet $Operation planned."; changed=$false; installed=$false; version=$null
    }
    $id = $null
    $version = $null
    if ($Component.PSObject.Properties['wingetId']) { $id = $Component.wingetId }
    if ($Component.PSObject.Properties['version']) { $version = $Component.version }
    if ($id -and ($id -isnot [string] -or $id -notmatch '\A[a-zA-Z0-9_][a-zA-Z0-9_+-]*(\.[a-zA-Z0-9_+-]+)+\z')) {
        throw '2: Invalid WinGet package ID.'
    }
    if ($version -and ($version -isnot [string] -or $version -notmatch '\A[0-9]+(\.[0-9]+){1,3}\z')) {
        throw '2: Invalid WinGet version.'
    }
    if ($Context.Options.WhatIf) { return $result }
    if (!$id) { throw '3: Supply a manifest with a verified wingetId.' }
    $install = $Operation -in 'Install','Upgrade'
    if (!$Context.Options.Yes -and ($install -or ($Operation -eq 'Uninstall' -and $Component.name -eq 'connect'))) {
        throw '2: Use --yes to accept WinGet agreements or confirm Connect removal.'
    }
    $path = Resolve-SwWinget
    if (!$path) { throw '3: WinGet unavailable. Install App Installer or use --provider direct.' }

    $file = $null
    try {
        # Export has no exact ID filter or silent mode. Show also lacks silent mode.
        # Only install/upgrade support package agreements. All support source consent.
        if ($Operation -eq 'GetInstalled') {
            $file = [IO.Path]::GetTempFileName()
            $arguments = @('export','--output',$file,'--include-versions')
        } else {
            $verb = $Operation.ToLowerInvariant()
            if ($Operation -eq 'Find') { $verb = 'show' }
            $arguments = @($verb,'--id',$id,'--exact')
            if ($Operation -ne 'Find') { $arguments += '--silent' }
            if ($version -and $Operation -ne 'Uninstall') { $arguments += @('--version',$version) }
            if ($install) { $arguments += '--accept-package-agreements' }
        }
        if ($Context.Options.Yes) { $arguments += '--accept-source-agreements' }
        $arguments += '--disable-interactivity'
        $status = Invoke-SwWingetNative -Path $path -Arguments $arguments
        $code = '{0:X8}' -f ([long]$status -band 4294967295L)
        if ($code -eq '00000000') {
            if ($Operation -eq 'GetInstalled') {
                Read-SwWingetInventory -Path $file -Id $id -Result $result
            } else {
                $result.message = "WinGet $Operation succeeded."
                $result.changed = $Operation -ne 'Find'
                $result.installed = $install
                if ($install) { $result.version = $version }
            }
        } elseif ($code -eq '8A150014' -and $Operation -in 'GetInstalled','Uninstall') {
            $result.message = 'WinGet package not installed.'
        } elseif (($code -eq '8A15002B' -and $Operation -eq 'Upgrade') -or
                  ($code -in '8A150061','8A15010D' -and $Operation -eq 'Install')) {
            $result.installed = $true
            $result.message = "WinGet found no applicable change (0x$code)."
        } elseif ($code -in '8A15000F','8A150012','8A150015') {
            $result.exitCode = 3
            $result.message = "Check the configured WinGet sources (0x$code)."
        } elseif ($code -in '8A150010','8A150104','8A150113') {
            $result.exitCode = 3
            $result.message = "Check system compatibility and package prerequisites (0x$code)."
        } elseif ($code -in '8A150019','800702E4','000002E4') {
            $result.exitCode = 6
            $result.message = "WinGet requires elevation (0x$code)."
        } elseif ($code -in '8A150041','8A150046') {
            $result.exitCode = 2
            $result.message = "Use --yes to accept WinGet agreements (0x$code)."
        } elseif ($code -in '8A150109','8A15010A','8A15010B','00000BC2','00000669','80070BC2','80070669') {
            $result.exitCode = 5
            $result.changed = $code -ne '8A15010A'
            $result.installed = $install -and $result.changed
            $result.message = "Restart to finish WinGet $Operation (0x$code)."
            if (!$result.changed) { $result.message = "Restart before retrying WinGet $Operation (0x$code)." }
        } else {
            $result.exitCode = 1
            $result.message = "WinGet $Operation failed (0x$code)."
        }
    } catch [TimeoutException] {
        $result.exitCode = 1
        $result | Add-Member -NotePropertyName unknown -NotePropertyValue $true
        $result.message = 'WinGet timed out. It may still be running. Check status before retrying.'
    } catch {
        $result.exitCode = 1
        $result.message = "Unable to run WinGet $Operation or read its result."
    } finally {
        if ($file) {
            try { [IO.File]::Delete($file) } catch { Write-Verbose 'WinGet still holds its inventory file.' }
        }
    }
    return $result
}
