Describe 'CLI and Desktop machine policy coexistence' {
    BeforeAll {
        . "$PSScriptRoot\..\src\Enterprise.ps1"
        function New-TestRegistryKey {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Only constructs in-memory test data.')]
            param([hashtable]$Values)
            $key = [pscustomobject]@{Values=$Values;ValueCount=$Values.Count;Children=@{};Closed=$false}
            $key | Add-Member ScriptMethod OpenSubKey {param($Path) $this.Children[$Path]}
            $key | Add-Member ScriptMethod GetValueNames { @($this.Values.Keys) }
            $key | Add-Member ScriptMethod GetValue {param($Name) $this.Values[$Name]}
            $key | Add-Member ScriptMethod Dispose { $this.Closed = $true }
            return $key
        }
    }
    BeforeEach {
        $script:registry = New-TestRegistryKey @{}
        $script:desktopPath = 'SOFTWARE\Policies\ShellWave'
        Mock Get-SwPolicyRoot { $script:registry }
    }
    It 'requires migration when only the legacy CLI subkey exists' {
        $registry.Children["$desktopPath\CLI"] = New-TestRegistryKey @{DisableSessions=1}
        { Get-SwMachinePolicy } | Should -Throw '3:*migrate*'
        $registry.Children["$($desktopPath)CLI"] = New-TestRegistryKey @{DisableSessions=1}
        $registry.Children.Remove("$desktopPath\CLI")
        $registry.Children["$desktopPath-Replacing"] = New-TestRegistryKey @{}
        (Get-SwMachinePolicy).DisableSessions | Should -BeTrue
        Test-SwConnectInstallAllowed | Should -BeFalse
    }
    It 'follows the Desktop machine DWORD and defaults to allowed only when absent' {
        Test-SwConnectInstallAllowed | Should -BeTrue
        $registry.Children[$desktopPath] = New-TestRegistryKey @{}
        Test-SwConnectInstallAllowed | Should -BeTrue
        foreach ($value in 0,2,'1',([long]1),$null) {
            $registry.Children[$desktopPath] = New-TestRegistryKey @{AllowConnectInstall=$value}
            Test-SwConnectInstallAllowed | Should -BeFalse
            $registry.Children[$desktopPath].Closed | Should -BeTrue
        }
        $registry.Children[$desktopPath] = New-TestRegistryKey @{AllowConnectInstall=1}
        Test-SwConnectInstallAllowed | Should -BeTrue
        $registry.Children["$desktopPath-Replacing"] = New-TestRegistryKey @{}
        Test-SwConnectInstallAllowed | Should -BeFalse
    }
    It 'blocks Connect deployment if policy cannot be read' {
        Mock Get-SwPolicyRoot { throw 'Access denied' }
        Test-SwConnectInstallAllowed | Should -BeFalse
        { Get-SwMachinePolicy } | Should -Throw '3:*Cannot read*'
    }
}

Describe 'Desktop profiles, Connect and enterprise controls' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
        . "$PSScriptRoot/../src/Inspect.ps1"
        Enter-SwFixture
        $script:sourceFile = "$work\selection.json"
    }
    AfterAll { Exit-SwFixture }
    BeforeEach {
        Mock Resolve-SwAgent { 'fixture.exe' } -ParameterFilter { $Agent -eq 'codex' }
        Mock Resolve-SwAgent { $null } -ParameterFilter { $Agent -ne 'codex' }
        Mock Get-SwMachinePolicy { @{RemoteHosts=@('node.example.org');DisabledAgents=@('grok');DisableEdits=$true} }
    }
    It 'exports the Desktop schema without project paths and round trips the agent projection' {
        $r = Invoke-SwTestCommand -Words workspace,export
        $r.exitCode | Should -Be 0
        $r.data.Tools | Should -Be 'codex-cli'
        $json = Format-SwWorkspaceSummary $r @{}
        $json | Should -Not -Match 'fixture|\\:|agent='
        [IO.File]::WriteAllText($sourceFile,$json)
        $read = Invoke-SwTestCommand -Words 'workspace','show','--file',$sourceFile
        $read.data.agents.agent | Should -Be 'codex'
        $read.data.agents.available | Should -BeTrue
    }
    It 'exports just the ordered team and preserves the order in a team preview' {
        Mock Resolve-SwAgent { 'fixture.exe' } -ParameterFilter { $Agent -in 'claude','goose','opencode' }
        (Invoke-SwTestCommand -Words workspace,export).data.Tools | Should -Contain 'goose'
        $team = Invoke-SwTestCommand -Words 'workspace','export','--agents','codex,claude','--agent','claude'
        $team.exitCode | Should -Be 0
        ($team.data.Tools -join ',') | Should -BeExactly 'codex-cli,claude-code'
        $team.data.Client | Should -BeExactly 'Claude Code'
        [IO.File]::WriteAllText($sourceFile,(Format-SwWorkspaceSummary $team @{}))
        $preview = Invoke-SwTestCommand -Words 'team','run','fixture','--workspace',$sourceFile,'--text-only','--what-if'
        $preview.exitCode | Should -Be 0
        ($preview.data.tasks.agent -join ',') | Should -BeExactly 'codex,claude'
        (Invoke-SwTestCommand -Words 'workspace','export','--agents','codex,claude','--agent','opencode').exitCode | Should -Be 2
    }
    It 'rejects incomplete teams, session-only agents and --agents outside export' {
        $missing = Invoke-SwTestCommand -Words 'workspace','export','--agents','codex,claude'
        $missing.exitCode | Should -Be 3
        $missing.message | Should -Match 'shellwave setup claude'
        foreach ($names in 'codex','codex,codex','codex,goose','hermes,claude') {
            (Invoke-SwTestCommand -Words 'workspace','export','--agents',$names).exitCode | Should -Be 2
        }
        foreach ($action in 'show','active') {
            (Invoke-SwTestCommand -Words 'workspace',$action,'--agents','codex,claude').exitCode | Should -Be 2
        }
        (Invoke-SwTestCommand -Words 'workspace','start','codex','--agents','codex,claude').exitCode | Should -Be 2
        (Invoke-SwTestCommand -Words 'workspace','--agents','codex,claude').exitCode | Should -Be 2
    }
    It 'round trips a preferred Desktop client without changing the global default' {
        $before = $env:SHELLWAVE_DEFAULT_AGENT
        $r = Invoke-SwTestCommand -Words 'workspace','export','--agent','codex'
        $r.data.Client | Should -BeExactly 'Codex CLI'
        [IO.File]::WriteAllText($sourceFile,(Format-SwWorkspaceSummary $r @{}))
        (Invoke-SwTestCommand -Words 'workspace','show','--file',$sourceFile).data.preferredAgent | Should -BeExactly 'codex'
        Mock Invoke-SwSession { New-SwResult session 0 'preview' @{agent=$Context.Operands[1]} }
        $start = Invoke-SwTestCommand -Words 'workspace','start','preferred','--file',$sourceFile,'--what-if'
        $start.data.agent | Should -BeExactly 'codex'
        $env:SHELLWAVE_DEFAULT_AGENT | Should -Be $before
    }
    It 'requires an explicit trusted selection before launching a preferred client' {
        Mock Invoke-SwSession { throw 'Unexpected session' }
        (Invoke-SwTestCommand -Words 'workspace','start','preferred').exitCode | Should -Be 2
        (Invoke-SwTestCommand -Words 'workspace','export','--agent','claude').exitCode | Should -Be 2
        foreach ($client in 'Claude Code','unrecognized') {
            $doc = @{Schema=1;Tools=@('codex-cli');Models=@();Servers=@();Skills=@();Client=$client}
            [IO.File]::WriteAllText($sourceFile,($doc | ConvertTo-Json))
            (Invoke-SwTestCommand -Words 'workspace','start','preferred','--file',$sourceFile).exitCode | Should -Be 2
        }
        Should -Invoke Invoke-SwSession -Times 0
    }
    It 'does not start agents outside a profile' {
        [IO.File]::WriteAllText($sourceFile,'{"Schema":1,"Tools":["codex-cli"],"Models":[],"Servers":[],"Skills":[]}')
        Mock Invoke-SwSession { throw 'Unexpected session launch' }
        (Invoke-SwTestCommand -Words 'workspace','start','claude','--file',$sourceFile).exitCode | Should -Be 2
        Should -Invoke Invoke-SwSession -Times 0
    }
    It 'exports only the tools of live sessions without session details' {
        Mock Invoke-SwSession { New-SwResult session 0 'fixture' @{sessions=@(
            @{id='abc123456789';agent='claude';backend='foreground';state='live';activity='unknown';note='private'}
            @{id='aaa123456789';agent='codex';backend='herdr';state='stopped';activity='unknown'}
        )} }
        $r = Invoke-SwTestCommand -Words workspace,active
        $r.data.Tools | Should -Be 'claude-code'
        ($r | ConvertTo-Json -Depth 6) | Should -Not -Match 'private|abc123|codex'
    }
    It 'validates the structure of references without loading the Desktop catalog' {
        $sampleProfile = '{"Schema":1,"Tools":["codex-cli"],"Client":null,"Models":["vendor/model"],"Servers":["learn"],"Skills":[{"Repo":"org/repo","Slug":"sample","Commit":"0123456789012345678901234567890123456789"}]}'
        [IO.File]::WriteAllText($sourceFile,($sampleProfile+[Environment]::NewLine))
        (Invoke-SwTestCommand -Words 'workspace','show','--file',$sourceFile).exitCode | Should -Be 0
        foreach ($text in @(
            $sampleProfile.Replace('"learn"','"learn","learn"')
            $sampleProfile.Replace('"vendor/model"','{}')
            $sampleProfile.Replace('"sample"','"nul"')
            $sampleProfile.Replace('"sample"','"sample","Slug":"other"')
            $sampleProfile.Replace('"org/repo"','"../repo"')
            $sampleProfile.Replace('"Commit":','"unknown":"field","Commit":')
            $sampleProfile.Replace('0123456789','x')
            $sampleProfile.Replace('"Schema":1','"Schema":1,"Schema":1')
        )) {
            [IO.File]::WriteAllText($sourceFile,$text)
            (Invoke-SwTestCommand -Words 'workspace','show','--file',$sourceFile).exitCode | Should -Be 2
        }
    }
    It 'rejects malformed profiles and embedded commands' {
        foreach ($json in '[]','{"Schema":1,"Tools":[],"Models":[],"Servers":[],"Skills":[],"Command":"unexpected"}',
            '{"Schema":1,"Tools":["codex-cli","codex-cli"],"Models":[],"Servers":[],"Skills":[]}') {
            [IO.File]::WriteAllText($sourceFile,$json)
            (Invoke-SwTestCommand -Words 'workspace','show','--file',$sourceFile).exitCode | Should -Be 2
        }
    }
    It 'applies machine restrictions to unattended and interactive agent launches' {
        { Assert-SwAgentPolicy grok text } | Should -Throw '3:*'
        { Assert-SwAgentPolicy codex edit } | Should -Throw '3:*'
        { Assert-SwAgentPolicy codex session } | Should -Throw '3:*'
        { Assert-SwAgentPolicy codex read } | Should -Not -Throw
    }
    It 'blocks denied authentication and budgeted probes before resolving executables' {
        Mock Assert-SwRunBudget { throw '3: Budget exceeded.' }
        (Invoke-SwTestCommand -Words auth,status,grok).message | Should -Match 'policy blocks'
        (Invoke-SwTestCommand -Words 'auth','status','goose','--check').message | Should -Match 'Budget exceeded'
        Should -Invoke Resolve-SwAgent -Times 0
    }
    It 'requires approval for scheduled updates even with a user-supplied pin' {
        Mock Get-SwCliInstallerFolder { $null }
        (Invoke-SwTestCommand -Words 'self-update','--managed','--what-if').message | Should -Match 'Managed updates require'
        (Invoke-SwTestCommand -Words 'ask','--managed').exitCode | Should -Be 2
    }
    It 'checks the signer of every staged PowerShell file' {
        $stage = New-Item "$TestDrive\signed" -ItemType Directory
        Set-Content "$stage\test.psd1" '@{}'
        Mock Get-AuthenticodeSignature { @{Status='Valid';SignerCertificate=@{Thumbprint='a'*40};TimeStamperCertificate=@{Subject='fixture'}} }
        { Assert-SwReleaseSigner $stage.FullName ('a'*40) } | Should -Not -Throw
        { Assert-SwReleaseSigner $stage.FullName ('b'*40) } | Should -Throw
    }
    It 'refuses unauthorized hosts and requires explicit confirmation for remote stops' {
        Mock Invoke-SwRemoteSession { throw 'Should not connect' }
        (Invoke-SwTestCommand -Words connect,sessions,other.example.org).exitCode | Should -Be 3
        (Invoke-SwTestCommand -Words connect,stop,node.example.org,aaaaaaaaaaaa).exitCode | Should -Be 2
        (Invoke-SwTestCommand -Words 'connect','stop','node.example.org','aaaaaaaaaaaa','--what-if').exitCode | Should -Be 0
        (Invoke-SwTestCommand -Words 'connect','stop','node.example.org','--yes').exitCode | Should -Be 2
        Should -Invoke Invoke-SwRemoteSession -Times 0
    }
    It 'projects only session state and stops only the chosen ID' {
        Mock Invoke-SwRemoteSession {
            @{changed=($Action -eq 'stop');total=1;sessions=@(@{agent='codex';id='aaaaaaaaaaaa';backend='herdr';state='live';activity='working';note='secret'})}
        }
        $r = Invoke-SwTestCommand -Words connect,sessions,node.example.org
        $r.data.sessions.agent | Should -Be 'codex'
        ($r | ConvertTo-Json -Depth 8) | Should -Not -Match 'secret'
        (Invoke-SwTestCommand -Words 'connect','stop','node.example.org','aaaaaaaaaaaa','--yes').changed | Should -BeTrue
        Should -Invoke Invoke-SwRemoteSession -Times 1 -ParameterFilter { $Id -eq 'aaaaaaaaaaaa' -and $Action -eq 'stop' }
    }
    It 'rejects a collection masquerading as a remote scalar' {
        Mock Invoke-SwRemoteSession { @{changed=$false;total=1;sessions=@(@{id=@('abc123456789');agent='claude';state='live';activity='unknown';backend='herdr'})} }
        (Invoke-SwTestCommand -Words connect,sessions,node.example.org).exitCode | Should -Be 3
    }
    It 'fails closed on missing, inconsistent, duplicate or oversized session pages' {
        Mock Invoke-SwRemoteSession { $script:page }
        $row = @{agent='codex';id='aaaaaaaaaaaa';backend='herdr';state='live';activity='working'}
        foreach ($invalid in @(
            @{changed=$false},
            @{changed=$false;total=0;sessions=$null},
            @{changed=$false;total='0';sessions=@()},
            @{changed=$false;total=1;sessions=@()},
            @{changed=$false;total=2;sessions=@($row,$row)},
            @{changed=$false;total=201;sessions=(@($row)*201)}
        )) {
            $script:page = $invalid
            (Invoke-SwTestCommand -Words connect,sessions,node.example.org).exitCode | Should -Be 3
        }
    }
    It 'runs the endpoint in a separate PowerShell process and preserves the page boundary through remoting serialization' {
        $folder = [IO.Directory]::CreateDirectory("$env:LOCALAPPDATA\ShellWave\cli")
        $path = "$($folder.FullName)\sessions.json"
        $items = @(foreach ($n in 1..201) {
            @{id=$n.ToString('x12');agent='codex';cwd='C:\private';backend='foreground';server='';terminal='';conversation='';requested='';owner=$null;note='secret'}
        })
        $db = @{version=1;server=$null;sessions=$items}
        [IO.File]::WriteAllText($path,(ConvertTo-Json $db -Depth 5))
        # Only substitute the machine install location, keeping the endpoint and module intact.
        $source = (Get-SwSessionEndpoint).ToString().Replace("[Environment]::GetFolderPath('ProgramFiles')",'$env:SW_TEST_ROOT').Replace('ShellWaveCLI\ShellWave.psd1','ShellWave.psd1')
        $source | Should -Not -Match 'GetFolderPath|ShellWaveCLI'
        $env:SW_TEST_ROOT = $root
        $job = $null
        try {
            $job = Start-Job -ScriptBlock ([scriptblock]::Create($source)) -ArgumentList 'sessions',''
            $null = Wait-Job $job -Timeout 45
            $job.State | Should -Be Completed
            $job.ChildJobs[0].Output.Count | Should -Be 1
            $script:page = $job.ChildJobs[0].Output[0]
            ($script:page.sessions | ConvertTo-Json -Depth 4) | Should -Not -Match 'private|secret|conversation'
            Mock Invoke-SwRemoteSession { $script:page }
            $r = Invoke-SwTestCommand -Words connect,sessions,node.example.org
            $r.exitCode | Should -Be 0
            $r.data.total | Should -Be 201
            $r.data.sessions.Count | Should -Be 200
            $r.data.truncated | Should -BeTrue
        } finally {
            if ($job) { Remove-Job $job -Force }
            [IO.File]::Delete($path)
        }
    }
    It 'reports service state without reading device grants' {
        Mock Get-SwConnectState { 'Running' }
        Mock Get-SwComponent { [pscustomobject]@{installed=$true;version='0.26.99'} }
        $r = Invoke-SwTestCommand -Words connect,status
        $r.data.service | Should -Be 'Running'
        $r.data.installedVersion | Should -Be '0.26.99'
        $r.data.upgradeIssue | Should -Match 'approvals'
        Mock Get-SwComponent { throw 'private MSI error' }
        $r = Invoke-SwTestCommand -Words connect,status
        $r.exitCode | Should -Be 0
        $r.data.upgradeIssue | Should -Match 'doctor'
        ($r | ConvertTo-Json -Depth 6) | Should -Not -Match 'private MSI error'
    }
}
