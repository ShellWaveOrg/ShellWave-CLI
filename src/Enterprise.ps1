# Machine policy is independent of user config, project files and environment.
function Get-SwPolicyRoot {
    [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine','Registry64')
}

function Test-SwConnectInstallAllowed {
    # Desktop PolicyKit replaces the whole ShellWave tree. A missing value
    # during replacement must not grant permission to deploy the service.
    $root = $key = $guard = $again = $null
    try {
        $root = Get-SwPolicyRoot
        $path = 'SOFTWARE\Policies\ShellWave'
        $key = $root.OpenSubKey($path)
        $guard = $root.OpenSubKey("$path-Replacing")
        if ($guard) { return $false }
        if (!$key) {
            $again = $root.OpenSubKey($path)
            return $null -eq $again
        }
        $allowed = $true
        if ('AllowConnectInstall' -in $key.GetValueNames()) {
            $value = $key.GetValue('AllowConnectInstall',$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            $allowed = $value -is [int] -and $value -eq 1
        }
        $guard = $root.OpenSubKey("$path-Replacing")
        $null = $key.ValueCount
        return $allowed -and !$guard
    } catch { return $false }
    finally {
        foreach ($handle in $again,$guard,$key,$root) { if ($handle) { $handle.Dispose() } }
    }
}

function Get-SwMachinePolicy {
    $policy = [ordered]@{
        DisabledAgents=@(); DisableEdits=$false; DisableSessions=$false
        RemoteHosts=@(); UpdateUrl=''; UpdateSha256=''; PublisherThumbprint=''
    }
    $baseKey = $key = $null
    try {
        $baseKey = Get-SwPolicyRoot
        # Keep CLI-only controls outside the tree replaced by Desktop PolicyKit.
        $key = $baseKey.OpenSubKey('SOFTWARE\Policies\ShellWaveCLI')
        if (!$key) {
            $key = $baseKey.OpenSubKey('SOFTWARE\Policies\ShellWave\CLI')
            if ($key) { throw 'Legacy policy' }
        }
        if ($key) {
            foreach ($name in @($policy.Keys)) {
                if ($name -notin $key.GetValueNames()) { continue }
                $v = $key.GetValue($name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                if ($null -eq $v) { throw 'Unsupported value type' }
                if ($name -in 'DisableEdits','DisableSessions') {
                    if ($v -isnot [int] -or $v -notin 0,1) { throw 'DWORD' }
                    $policy[$name] = [bool]$v
                } elseif ($name -in 'RemoteHosts','DisabledAgents') {
                    if ($v -isnot [string[]]) { throw 'Multi-string' }
                    foreach ($item in $v) {
                        if ($name -eq 'RemoteHosts') { Assert-SwRemoteHost $item }
                        elseif ($item -notin 'claude','codex','grok','opencode','goose','hermes') { throw 'Agent' }
                    }
                    $policy[$name] = $v
                } else {
                    if ($key.GetValueKind($name) -ne 'String' -or $v -isnot [string] -or !$v) { throw 'String' }
                    $policy[$name] = $v
                }
            }
            if ($policy.UpdateUrl -or $policy.UpdateSha256 -or $policy.PublisherThumbprint) {
                if ($policy.UpdateSha256 -notmatch '\A[a-f0-9]{64}\z' -or
                    $policy.UpdateUrl -notmatch '\Ahttps://[^/@\s?#]+/[^?#\s]+\z' -or
                    ![uri]::IsWellFormedUriString($policy.UpdateUrl,[UriKind]::Absolute) -or !$policy.PublisherThumbprint) { throw 'Release' }
            }
            if ($policy.PublisherThumbprint -and $policy.PublisherThumbprint -notmatch '\A[a-f0-9]{40}\z') { throw 'Signer' }
        }
    } catch {
        if ($_.Exception.Message -eq 'Legacy policy') {
            throw '3: Ask the administrator to migrate preview CLI policy to HKLM\SOFTWARE\Policies\ShellWaveCLI. See docs/ENTERPRISE.md.'
        }
        throw '3: Cannot read machine policy. Ask the administrator to check HKLM\SOFTWARE\Policies\ShellWaveCLI.'
    }
    finally {
        if ($key) { $key.Dispose() }
        if ($baseKey) { $baseKey.Dispose() }
    }
    return $policy
}

function Assert-SwRemoteHost {
    param([string]$Computer)
    if ($Computer.Length -gt 253 -or $Computer -notmatch '\A(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]\z') {
        throw '2: Use the approved fully qualified DNS name.'
    }
}

function Assert-SwAgentPolicy {
    param([string]$Agent,[string]$Access)
    $policy = Get-SwMachinePolicy
    if ($Agent -in $policy.DisabledAgents -or ($Access -eq 'edit' -and $policy.DisableEdits) -or
        ($Access -eq 'session' -and ($policy.DisableSessions -or $policy.DisableEdits))) {
        throw '3: Machine policy blocks this agent or access mode. Run shellwave policy.'
    }
}

function Invoke-SwPolicyCommand {
    param($Context)
    $policy = Get-SwMachinePolicy
    $data = [ordered]@{
        disabledAgents=$policy.DisabledAgents; disableEdits=$policy.DisableEdits
        disableSessions=$policy.DisableSessions; remoteHosts=$policy.RemoteHosts
        allowConnectInstall=(Test-SwConnectInstallAllowed)
        managedUpdate=[bool]$policy.UpdateUrl; publisherThumbprint=$policy.PublisherThumbprint
    }
    New-SwResult $Context.Command 0 'ShellWave CLI machine policy.' $data
}

function Assert-SwReleaseSigner {
    param([string]$Directory,[string]$Thumbprint)
    if ($Thumbprint -notmatch '\A[a-f0-9]{40}\z') { throw 'Missing or invalid publisher thumbprint.' }
    foreach ($file in [IO.Directory]::EnumerateFiles($Directory,'*',[IO.SearchOption]::AllDirectories)) {
        if ([IO.Path]::GetExtension($file) -notin '.ps1','.psm1','.psd1') { continue }
        $signature = Get-AuthenticodeSignature -LiteralPath $file -ErrorAction Stop
        if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $Thumbprint) {
            throw 'Untrusted publisher.'
        }
        if (!$signature.TimeStamperCertificate) {
            throw "Missing signature timestamp on $([IO.Path]::GetFileName($file))."
        }
    }
}
