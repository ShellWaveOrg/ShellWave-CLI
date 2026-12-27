[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets','',Scope='Function',Target='*-ScheduledTask*',Justification='Inert Pester doubles prevent any access to the real Task Scheduler.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter','',Scope='Function',Target='*-ScheduledTask*',Justification='Pester binds the doubles by their parameter names.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Scope='Function',Target='New-ScheduledTask*',Justification='The fixture constructors always throw if not intercepted by Pester.')]
param()

Describe 'Managed daily update provisioning' {
    BeforeAll {
        . "$PSScriptRoot\..\packaging\Register-ManagedUpdate.ps1"
        $script:folder = "$TestDrive\user & one\Programs\ShellWaveCLI"
        $script:sid = 'S-1-5-21-1-2-3-1007'
        $script:taskName = "ShellWave CLI update $sid"
        $null = [IO.Directory]::CreateDirectory("$folder\src")
        foreach ($file in 'ShellWave.psd1','ShellWave.psm1','src\Entry.ps1','src\Arguments.ps1','src\Enterprise.ps1','src\State.ps1') {
            [IO.File]::WriteAllText("$folder\$file",'# inert')
        }
        # Simple local doubles keep CIM and the scheduler unreachable even if a mock is missed.
        function Get-ScheduledTask { param($TaskPath) throw 'Unexpected lookup' }
        function New-ScheduledTaskAction { param($Execute,$Argument) throw 'Unexpected action' }
        function New-ScheduledTaskPrincipal { param($UserId,$LogonType,$RunLevel) throw 'Unexpected principal' }
        function New-ScheduledTaskTrigger { param([switch]$Daily,$At) throw 'Unexpected trigger' }
        function New-ScheduledTaskSettingsSet { param([switch]$StartWhenAvailable,$MultipleInstances) throw 'Unexpected settings' }
        function Register-ScheduledTask {
            [CmdletBinding(SupportsShouldProcess)]
            param($TaskPath,$TaskName,$Description,$Action,$Trigger,$Principal,$Settings,[switch]$Force)
            if ($PSCmdlet.ShouldProcess($TaskName)) { throw 'Unexpected registration' }
        }
        function Unregister-ScheduledTask {
            [CmdletBinding(SupportsShouldProcess)]
            param($TaskPath,$TaskName)
            if ($PSCmdlet.ShouldProcess($TaskName)) { throw 'Unexpected removal' }
        }
    }
    BeforeEach {
        $script:registered = $null
        Mock Get-SwScheduleIdentity { $script:sid }
        Mock Get-SwScheduleDirectory { $script:folder }
        Mock Get-SwMachinePolicy { @{UpdateUrl='https://example.invalid/cli.zip';UpdateSha256='a'*64;PublisherThumbprint='b'*40} }
        Mock Get-SwCliInstallerFolder { $null }
        Mock Assert-SwReleaseSigner {}
        Mock Get-ScheduledTask { $script:registered }
        Mock New-ScheduledTaskAction { @{Execute=$Execute;Arguments=$Argument} }
        Mock New-ScheduledTaskPrincipal { @{UserId=$UserId;LogonType=$LogonType;RunLevel=$RunLevel} }
        Mock New-ScheduledTaskTrigger { @{DaysInterval=[int][bool]$Daily;Enabled=$true;StartBoundary=$At} }
        Mock New-ScheduledTaskSettingsSet { @{Enabled=$true;StartWhenAvailable=$StartWhenAvailable;MultipleInstances=$MultipleInstances} }
        Mock Register-ScheduledTask {
            $script:registered = @{TaskName=$TaskName;Description=$Description;Principal=$Principal;Actions=@($Action);Triggers=@($Trigger);Settings=$Settings}
        }
        Mock Unregister-ScheduledTask { $script:registered = $null }
    }

    It 'only schedules the pinned update for the interactive user, once' {
        Invoke-SwManagedSchedule | Should -Match 'Registered'
        $registered.TaskName | Should -Be $taskName
        $registered.Principal.UserId | Should -Be $sid
        $registered.Principal.LogonType | Should -Be 'Interactive'
        $registered.Principal.RunLevel | Should -Be 'Limited'
        $registered.Actions[0].Execute | Should -Be "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $registered.Actions[0].Arguments | Should -BeExactly ('-NoProfile -NonInteractive -File "'+$folder+'\src\Entry.ps1" self-update --managed --quiet')
        $registered.Triggers[0].DaysInterval | Should -Be 1
        $registered.Triggers[0].StartBoundary.Hour | Should -Be 12
        $registered.Settings.MultipleInstances | Should -Be 'IgnoreNew'
        Invoke-SwManagedSchedule | Should -Match 'already'
        Should -Invoke Register-ScheduledTask -Times 1 -Exactly -ParameterFilter { !$Force -and $TaskPath -eq '\' }
        Should -Invoke Assert-SwReleaseSigner -ParameterFilter { $Directory -eq $script:folder -and $Thumbprint -eq ('b'*40) }
    }

    It 'honors previews and permits removal after policy and CLI removal' {
        Invoke-SwManagedSchedule -WhatIf
        Should -Invoke Register-ScheduledTask -Times 0
        $null = Invoke-SwManagedSchedule
        Mock Get-SwMachinePolicy { throw 'Missing policy' }
        Mock Get-SwScheduleDirectory { throw 'Missing profile' }
        Invoke-SwManagedSchedule -Remove -WhatIf
        Should -Invoke Unregister-ScheduledTask -Times 0
        Invoke-SwManagedSchedule -Remove | Should -Match 'Removed'
        Invoke-SwManagedSchedule -Remove | Should -Match 'No managed'
        Should -Invoke Unregister-ScheduledTask -Times 1 -Exactly
    }

    It 'refuses an untrusted publisher, an MSI or incomplete policy' {
        Mock Assert-SwReleaseSigner { throw 'Untrusted publisher.' }
        { Invoke-SwManagedSchedule } | Should -Throw '*Untrusted*'
        Mock Get-SwCliInstallerFolder { $script:folder }
        { Invoke-SwManagedSchedule } | Should -Throw '*MSI*'
        Mock Get-SwMachinePolicy { @{} }
        { Invoke-SwManagedSchedule } | Should -Throw '*machine policy*'
        Should -Invoke Register-ScheduledTask -Times 0
    }

    It 'does not remove a name collision or overwrite a modified action' {
        $null = Invoke-SwManagedSchedule
        $registered.Actions[0].Arguments = 'other'
        { Invoke-SwManagedSchedule } | Should -Throw '*differs*'
        $registered.Description = 'other'
        { Invoke-SwManagedSchedule -Remove } | Should -Throw '*unrelated*'
        Should -Invoke Unregister-ScheduledTask -Times 0
        Should -Invoke Register-ScheduledTask -Times 1 -Exactly
    }
}
