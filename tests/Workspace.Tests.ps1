Describe 'Desktop profiles, Connect and enterprise controls' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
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
        Mock Get-AuthenticodeSignature { @{Status='Valid';SignerCertificate=@{Thumbprint='a'*40}} }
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
            @{changed=($Action -eq 'stop');sessions=@(@{agent='codex';id='aaaaaaaaaaaa';backend='herdr';state='live';activity='working';note='secret'})}
        }
        $r = Invoke-SwTestCommand -Words connect,sessions,node.example.org
        $r.data.sessions.agent | Should -Be 'codex'
        ($r | ConvertTo-Json -Depth 8) | Should -Not -Match 'secret'
        (Invoke-SwTestCommand -Words 'connect','stop','node.example.org','aaaaaaaaaaaa','--yes').changed | Should -BeTrue
        Should -Invoke Invoke-SwRemoteSession -Times 1 -ParameterFilter { $Id -eq 'aaaaaaaaaaaa' -and $Action -eq 'stop' }
    }
    It 'rejects a collection masquerading as a remote scalar' {
        Mock Invoke-SwRemoteSession { @{changed=$false;sessions=@(@{id=@('abc123456789');agent='claude';state='live';activity='unknown';backend='herdr'})} }
        (Invoke-SwTestCommand -Words connect,sessions,node.example.org).exitCode | Should -Be 3
    }
    It 'reports service state without reading device grants' {
        Mock Get-SwConnectState { 'Running' }
        (Invoke-SwTestCommand -Words connect,status).data.service | Should -Be 'Running'
    }
}
