# Run from a verified source tree. Never import the scheduled installation here.
[CmdletBinding(SupportsShouldProcess)]
param([switch]$Unregister)

. "$PSScriptRoot\..\src\Enterprise.ps1"
. "$PSScriptRoot\..\src\State.ps1"

function Get-SwScheduleIdentity {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $principal = [Security.Principal.WindowsPrincipal]::new($identity)
        if (!$identity.IsAuthenticated -or $identity.IsSystem -or
            $identity.User.Value -in 'S-1-5-19','S-1-5-20' -or
            $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            throw 'Run this script in a non-elevated PowerShell window as the intended Windows user.'
        }
        return $identity.User.Value
    } finally { $identity.Dispose() }
}

function Get-SwScheduleDirectory {
    $local = [Environment]::GetFolderPath('LocalApplicationData')
    $windows = [Environment]::GetFolderPath('Windows')
    if (!$local -or $local -ne $env:LOCALAPPDATA -or !$windows -or $windows -ne $env:SystemRoot -or
        $local -notmatch '\A[A-Za-z]:\\' -or $local -match '[%"\x00-\x1f]') {
        throw 'Use the standard local Windows profile and system paths.'
    }
    return Join-Path $local 'Programs\ShellWaveCLI'
}

function Invoke-SwManagedSchedule {
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([string])]
    param([switch]$Remove)
    $ErrorActionPreference = 'Stop'
    $sid = Get-SwScheduleIdentity
    $name = "ShellWave CLI update $sid"
    $marker = "ShellWave CLI managed daily update for $sid"
    $existing = Get-ScheduledTask -TaskPath '\' | Where-Object { $_.TaskName -eq $name }
    if ($existing -and $existing.Description -cne $marker) {
        throw 'An unrelated scheduled task has this name. No changes made.'
    }
    if ($Remove) {
        if (!$existing) { return 'No managed update task is registered.' }
        if ($PSCmdlet.ShouldProcess($name,'Unregister daily update')) {
            Unregister-ScheduledTask -TaskPath '\' -TaskName $name -Confirm:$false
            'Removed the daily update task.'
        }
        return
    }

    $policy = Get-SwMachinePolicy
    $url = $policy.UpdateUrl -as [uri]
    if (!$url -or !$url.IsAbsoluteUri -or $url.Scheme -ne 'https' -or $url.UserInfo -or
        !$policy.UpdateSha256 -or !$policy.PublisherThumbprint) {
        throw 'Configure the HTTPS update URL, ZIP SHA-256 and publisher thumbprint in machine policy first.'
    }
    $directory = Get-SwScheduleDirectory
    $installer = Get-SwCliInstallerFolder
    if ($installer -and $installer.TrimEnd('\') -eq $directory) { throw 'Use the newer MSI to update an MSI installation.' }
    foreach ($file in 'ShellWave.psd1','ShellWave.psm1','src\Entry.ps1','src\State.ps1','src\Enterprise.ps1','src\Arguments.ps1') {
        if (![IO.File]::Exists("$directory\$file")) { throw 'Install a signed per-user CLI with managed update support first.' }
    }
    Assert-SwReleaseSigner -Directory $directory -Thumbprint $policy.PublisherThumbprint
    $exe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $arguments = '-NoProfile -NonInteractive -File "' + $directory + '\src\Entry.ps1" self-update --managed --quiet'
    if ($existing) {
        $principal = $existing.Principal
        $owner = $principal.UserId
        if ($owner -ne $sid) { $owner = [Security.Principal.NTAccount]::new($owner).Translate([Security.Principal.SecurityIdentifier]).Value }
        if ($owner -ne $sid -or $principal.LogonType -ne 'Interactive' -or $principal.RunLevel -ne 'Limited' -or
            $existing.Actions.Count -ne 1 -or $existing.Actions[0].Execute -ne $exe -or $existing.Actions[0].Arguments -cne $arguments -or
            $existing.Triggers.Count -ne 1 -or $existing.Triggers[0].DaysInterval -ne 1 -or
            !$existing.Triggers[0].Enabled -or !$existing.Settings.Enabled) {
            throw 'The managed task differs from the requested schedule. Review it, unregister it, then register it again.'
        }
        return 'Daily updates are already registered.'
    }

    if ($PSCmdlet.ShouldProcess($name,'Register a daily update at noon local time')) {
        $action = New-ScheduledTaskAction -Execute $exe -Argument $arguments
        $trigger = New-ScheduledTaskTrigger -Daily -At ([datetime]::Today.AddHours(12))
        $principal = New-ScheduledTaskPrincipal -UserId $sid -LogonType Interactive -RunLevel Limited
        $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew
        $null = Register-ScheduledTask -TaskPath '\' -TaskName $name -Description $marker -Action $action -Trigger $trigger -Principal $principal -Settings $settings
        'Registered a daily managed update at noon local time.'
    }
}

if ($MyInvocation.InvocationName -ne '.') { Invoke-SwManagedSchedule -Remove:$Unregister }
