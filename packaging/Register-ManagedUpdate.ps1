# Run from a verified source tree. Never import the scheduled installation here.
[CmdletBinding(SupportsShouldProcess)]
param([switch]$Unregister)

. "$PSScriptRoot\..\src\Enterprise.ps1"
. "$PSScriptRoot\..\src\State.ps1"
. "$PSScriptRoot\..\src\Release.ps1"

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

function New-SwDailyTrigger {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Creates an in-memory trigger only. Registration is guarded by ShouldProcess.')]
    param()
    $noon = [datetime]::Today.AddHours(12)
    $trigger = New-ScheduledTaskTrigger -Daily -At $noon
    # The Windows cmdlet emits UTC. Omit the offset so local noon follows DST.
    $trigger.StartBoundary = $noon.ToString('yyyy-MM-ddTHH:mm:ss',[cultureinfo]::InvariantCulture)
    return $trigger
}

function Test-SwDailyTrigger {
    param($Trigger)
    $start = [datetime]::MinValue
    if (!$Trigger.Enabled -or $Trigger.DaysInterval -ne 1 -or $Trigger.EndBoundary -or
        $Trigger.Repetition.Interval -or ($Trigger.RandomDelay -and $Trigger.RandomDelay -ne 'PT0S')) { return $false }
    if (![datetime]::TryParseExact($Trigger.StartBoundary,'yyyy-MM-ddTHH:mm:ss',[cultureinfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None,[ref]$start)) { return $false }
    return $start.Date -le [datetime]::Today -and $start.TimeOfDay -eq [timespan]::FromHours(12)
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
    $required = @('ShellWave.psd1','ShellWave.psm1','src\Entry.ps1','src\Release.ps1')
    $required += @(Get-SwRuntimePart | ForEach-Object { "src\$_.ps1" })
    foreach ($file in $required) {
        if (![IO.File]::Exists("$directory\$file")) { throw 'Install a signed per-user CLI with managed update support first.' }
    }
    Assert-SwReleaseSigner -Directory $directory -Thumbprint $policy.PublisherThumbprint
    # Inspect data only. Never load the installed module in the provisioning process.
    $manifest = Import-PowerShellDataFile -LiteralPath "$directory\ShellWave.psd1"
    if ($manifest.GUID -ne 'e62b869f-3ffd-4112-ad73-c8e63231061b' -or
        $manifest.RootModule -ne 'ShellWave.psm1' -or [version]$manifest.ModuleVersion -lt [version]'0.8.0') {
        throw 'Expected a signed ShellWave CLI installation with managed update support (0.8.0 or later).'
    }
    $exe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $arguments = '-NoProfile -NonInteractive -File "' + $directory + '\src\Entry.ps1" self-update --managed --quiet'
    if ($existing) {
        $principal = $existing.Principal
        $owner = $principal.UserId
        if ($owner -ne $sid) { $owner = [Security.Principal.NTAccount]::new($owner).Translate([Security.Principal.SecurityIdentifier]).Value }
        if ($owner -ne $sid -or $principal.LogonType -ne 'Interactive' -or $principal.RunLevel -ne 'Limited' -or
            $existing.Actions.Count -ne 1 -or $existing.Actions[0].Execute -ne $exe -or $existing.Actions[0].Arguments -cne $arguments -or
            $existing.Actions[0].WorkingDirectory -or $existing.Triggers.Count -ne 1 -or
            !(Test-SwDailyTrigger $existing.Triggers[0]) -or !$existing.Settings.Enabled -or
            !$existing.Settings.StartWhenAvailable -or $existing.Settings.MultipleInstances -ne 'IgnoreNew') {
            throw 'The managed task differs from the requested schedule. Review it, unregister it, then register it again.'
        }
        return 'Daily updates are already registered.'
    }

    if ($PSCmdlet.ShouldProcess($name,'Register a daily update at noon local time')) {
        $action = New-ScheduledTaskAction -Execute $exe -Argument $arguments
        $trigger = New-SwDailyTrigger
        $principal = New-ScheduledTaskPrincipal -UserId $sid -LogonType Interactive -RunLevel Limited
        $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew
        $null = Register-ScheduledTask -TaskPath '\' -TaskName $name -Description $marker -Action $action -Trigger $trigger -Principal $principal -Settings $settings
        'Registered a daily managed update at noon local time.'
    }
}

if ($MyInvocation.InvocationName -ne '.') { Invoke-SwManagedSchedule -Remove:$Unregister }
