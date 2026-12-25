BeforeAll {
    . "$PSScriptRoot\..\src\Inspect.ps1"
    function Resolve-SwWinget { }
    function Resolve-SwGit { }
    function Resolve-SwAgent { param($Agent) if ($Agent -eq 'codex') { 'codex.exe' } }
    function Get-SwDataPath { Join-Path $TestDrive 'sessions.json' }
    function Read-SwRegistryFile { [pscustomobject]@{sessions=@()} }
    function Get-SwCliInstallerFolder { }
    function New-SwResult {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Test stub only returns a result object.')]
        [CmdletBinding()]
        param($Command, $ExitCode, $Message, $Data)
        [pscustomobject]@{ command = $Command; exitCode = $ExitCode; message = $Message; data = $Data }
    }
}

Describe 'MSI component inspection' {
    BeforeEach {
        Mock Get-SwMsiRegistration { [pscustomobject]@{ version = '1.2.3'; productCode = '{00000000-0000-0000-0000-000000000001}' } }
        Mock Test-Path { $true } -ParameterFilter { $LiteralPath -like '*ShellWave*.exe' }
        Mock Get-Service { [pscustomobject]@{ Status = 'Running' } }
    }

    It 'checks both families in their respective MSI contexts' {
        $items = (Invoke-SwInspect -Context @{ Command = 'status' }).data.components
        $items.Count | Should -Be 2
        $items[0].name | Should -Be desktop
        $items[0].healthy | Should -BeTrue
        $items[1].healthy | Should -BeTrue
        $items[1].version | Should -Be '1.2.3'
        Should -Invoke Get-SwMsiRegistration -Times 1 -Exactly -ParameterFilter {
            $Family -eq '{7D6A6BED-97E3-4F51-A5F2-AFC24F45F2CE}' -and $InstallContext -eq 3
        }
        Should -Invoke Get-SwMsiRegistration -Times 1 -Exactly -ParameterFilter {
            $Family -eq '{DEA39918-FC5D-4E72-973F-0B2D6B35C16B}' -and $InstallContext -eq 4
        }
        Should -Invoke Get-Service -Times 1 -Exactly -ParameterFilter { $Name -eq 'ShellWaveConnect' }
    }

    It 'does not treat stray binaries or a service as MSI ownership' {
        Mock Get-SwMsiRegistration { }
        $item = Get-SwComponent -Name connect
        $item.installed | Should -BeFalse
        $item.productCode | Should -BeNullOrEmpty
    }

    It 'withholds ambiguous product codes' {
        Mock Get-SwMsiRegistration { 1,2 }
        $item = Get-SwComponent -Name desktop
        $item.installed | Should -BeTrue
        $item.healthy | Should -BeFalse
        $item.productCode | Should -BeNullOrEmpty
    }

    It 'fails safely if MSI cannot be queried' {
        Mock Get-SwMsiRegistration { throw 'private detail' }
        { Get-SwComponent -Name desktop } | Should -Throw '3: Cannot query Windows Installer registration.'
    }

    It 'preserves registration for a missing executable' {
        Mock Test-Path { $false } -ParameterFilter { $LiteralPath -like '*ShellWave.exe' }
        $item = Get-SwComponent -Name desktop
        $item.installed | Should -BeTrue
        $item.healthy | Should -BeFalse
        $item.productCode | Should -Match '0001}$'
    }

    It 'reports stopped Connect as unhealthy' {
        Mock Get-Service { [pscustomobject]@{ Status = 'Stopped' } }
        (Get-SwComponent -Name connect).healthy | Should -BeFalse
    }
}

Describe 'Aggregate statistics' {
    It 'counts only retained failure filenames in the log directory' {
        Get-SwReportCount -Root $TestDrive | Should -Be 0
        $logs = New-Item -ItemType Directory -Path "$TestDrive\ShellWave\Logs" -Force
        foreach ($file in 'update-20261219-120000-123.txt','update-20261219-120000-123-2.txt','update-other.txt','preferences.db') {
            $null = New-Item -ItemType File -Path "$logs\$file"
        }
        Get-SwReportCount -Root $TestDrive | Should -Be 2
    }

    It 'distinguishes unavailable data from zero' {
        Mock Get-SwComponent { [pscustomobject]@{ installed = $Name -eq 'desktop' } }
        Mock Get-SwReportCount { $null }
        $data = (Invoke-SwInspect -Context @{ Command = 'stats' }).data
        $data.installedComponents | Should -Be 1
        $data.updateFailureReports | Should -BeNullOrEmpty
        $data.usage | Should -BeNullOrEmpty
        $data.usageNote | Should -Match 'unavailable'
    }
}

Describe 'Doctor' {
    BeforeEach {
        Mock Resolve-SwWinget { }
        Mock Test-SwInspectNetwork { $false }
        Mock Test-SwInspectPath { $false }
        Mock Test-SwInspectElevation { $false }
        Mock Get-ExecutionPolicy { 'RemoteSigned' }
        Mock Get-SwComponent { [pscustomobject]@{ healthy = $false; detail = 'Absent' } }
        $script:inspectContext = @{ Command = 'doctor'; Provider = 'direct'; Capabilities = @{
            interactive = $false; canReadKey = $false; vt = $false; glyphs = 'ascii'
        } }
    }

    It 'keeps missing optional features as actionable warnings' {
        $result = Invoke-SwInspect -Context $script:inspectContext
        $result.exitCode | Should -Be 0
        $result.data.provider | Should -Be direct
        $result.data.checks.Count | Should -Be 16
        ($result.data.checks | Where-Object name -eq Agents).detail | Should -Be 'codex'
        ($result.data.checks | Where-Object name -eq Herdr).state | Should -Be warn
        foreach ($key in 'WinGet','Elevation','Network','Console','PATH','desktop','connect') {
            $check = $result.data.checks | Where-Object name -eq $key
            $check.state | Should -Be warn
            $check.fix | Should -Not -BeNullOrEmpty
        }
    }

    It 'preserves fix hints for every doctor check in JSON, including successful checks' {
        $result = Invoke-SwInspect -Context $script:inspectContext | ConvertTo-Json -Depth 6 | ConvertFrom-Json
        $policy = $result.data.checks | Where-Object name -eq ExecutionPolicy
        $policy.state | Should -Be ok
        $policy.fix | Should -Be 'Consult your administrator about script policy.'
        foreach ($check in $result.data.checks) {
            [string]::IsNullOrWhiteSpace($check.fix) | Should -BeFalse
        }
    }

    It 'includes the resolved WinGet version' {
        Mock Resolve-SwWinget { 'X:\winget.exe' }
        Mock Get-SwInspectWingetVersion { 'v1.9.0' }
        $checks = (Invoke-SwInspect -Context $script:inspectContext).data.checks
        ($checks | Where-Object name -eq WinGet).detail | Should -Be 'v1.9.0'
    }
}
