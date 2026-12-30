Describe 'Public PowerShell installer' {
    BeforeAll {
        $script:bootstrap = Join-Path $PSScriptRoot '..\get.ps1'
    }
    BeforeEach {
        $script:previousPath = $env:Path
        $script:previousLocal = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive 'Local Profile'
        $env:Path = "$TestDrive\session-only;$env:Path"
        $result = @{}
        # Pin the policy the script sees so results don't depend on the test host.
        Mock Get-ExecutionPolicy { 'RemoteSigned' }
        Mock Invoke-WebRequest {
            $result.url = $Uri
            $result.work = Split-Path $OutFile
            Set-Content -LiteralPath $OutFile -Value 'untrusted bytes'
        }
        Mock Expand-Archive {
            $null = New-Item -ItemType Directory -Path $DestinationPath
            Set-Content -LiteralPath "$DestinationPath\install.ps1" -Value '
                param($SourcePath, $Scope)
                if ($SourcePath -ne $PSScriptRoot -or $Scope -ne "User") { throw "Wrong installation parameters" }
                $dir = Join-Path $env:LOCALAPPDATA "Programs\ShellWaveCLI"
                $null = [IO.Directory]::CreateDirectory($dir)
                Set-Content -LiteralPath "$dir\shellwave.cmd" -Encoding Ascii -Value "@echo fixture"
                "Fixture installed"
            '
        }
    }
    AfterEach {
        $env:Path = $script:previousPath
        $env:LOCALAPPDATA = $script:previousLocal
    }
    It 'stops before downloading and explains how to allow scripts when the policy is Restricted' {
        Mock Get-ExecutionPolicy { 'Restricted' }
        Mock Get-ExecutionPolicy { [pscustomobject]@{ Scope='MachinePolicy'; ExecutionPolicy='Undefined' } } -ParameterFilter { $List }
        { & $bootstrap } | Should -Throw '*Set-ExecutionPolicy -Scope CurrentUser RemoteSigned*'
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly
    }
    It 'prints the blocked message once, without error details, and fails' {
        $shell = if ($PSVersionTable.PSVersion.Major -ge 7) { "$PSHOME\pwsh.exe" } else { "$PSHOME\powershell.exe" }
        # Stand-ins keep the child away from the policy of this PC and from the network.
        $code = "function Get-ExecutionPolicy { 'Restricted' }; function Invoke-WebRequest { exit 9 }; [IO.File]::ReadAllText('$($bootstrap.Replace("'","''"))') | Invoke-Expression"
        $text = @(& $shell -NoProfile -NonInteractive -Command $code 2>&1 | ForEach-Object { "$_" }) -join "`n"
        $LASTEXITCODE | Should -Be 1
        [regex]::Matches($text,'was not installed').Count | Should -Be 1
        [regex]::Matches($text,'Set-ExecutionPolicy').Count | Should -Be 1
        $text | Should -Not -Match 'CategoryInfo|FullyQualifiedErrorId|At line|Line \|'
    }
    It 'waits for a signed release when the policy is AllSigned' {
        Mock Get-ExecutionPolicy { 'AllSigned' }
        Mock Get-ExecutionPolicy { [pscustomobject]@{ Scope='LocalMachine'; ExecutionPolicy='AllSigned' } } -ParameterFilter { $List }
        { & $bootstrap } | Should -Throw '*Wait for a signed release*'
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly
    }
    It 'refers to the administrator when <Scope> sets <Policy>' -TestCases @(
        @{ Scope='MachinePolicy'; Policy='Restricted' }
        @{ Scope='UserPolicy'; Policy='AllSigned' }
    ) {
        param($Scope, $Policy)
        $managedScope = $Scope
        $managedPolicy = $Policy
        Mock Get-ExecutionPolicy { $managedPolicy }
        Mock Get-ExecutionPolicy { [pscustomobject]@{ Scope=$managedScope; ExecutionPolicy=$managedPolicy } } -ParameterFilter { $List }
        { & $bootstrap } | Should -Throw '*Ask your administrator*'
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly
    }
    It 'continues when the policy cannot be read' {
        Mock Get-ExecutionPolicy { throw 'Module unavailable' }
        { & $bootstrap } | Should -Throw '*checksum mismatch*'
    }
    It 'rejects a mismatched download before extracting and cleans up' {
        $before = $env:Path
        { & $bootstrap } | Should -Throw '*checksum mismatch*'
        $env:Path | Should -BeExactly $before
        Should -Invoke Expand-Archive -Times 0 -Exactly
        Test-Path -LiteralPath $result.work | Should -BeFalse
    }
    It 'installs the pinned release for the current user and removes staging files' {
        Mock Get-FileHash { @{ Hash='929D3CCBEFCF0D619326DF3DAACB2CD6225B6B7D92DD5127AD49B293D7524032' } } -ParameterFilter { $Algorithm -eq 'SHA256' }
        $before = $env:Path
        $output = & $bootstrap
        $result.url | Should -Be 'https://github.com/ShellWaveOrg/ShellWave-CLI/releases/download/v0.8.1/ShellWave.CLI-0.8.1-x64.zip'
        $output[0] | Should -BeExactly 'Fixture installed'
        $output[1] | Should -Match 'ShellWave CLI 0\.8\.1 installed'
        $output | Should -Contain '    shellwave'
        $expected = $before.TrimEnd(';') + ';' + (Join-Path $env:LOCALAPPDATA 'Programs\ShellWaveCLI')
        $env:Path | Should -BeExactly $expected
        $null = & $bootstrap
        $env:Path | Should -BeExactly $expected
        Test-Path -LiteralPath $result.work | Should -BeFalse
    }
}
