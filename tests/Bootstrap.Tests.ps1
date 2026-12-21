Describe 'Public PowerShell installer' {
    BeforeAll {
        $script:bootstrap = Join-Path $PSScriptRoot '..\get.ps1'
    }
    BeforeEach {
        $result = @{}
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
                "Fixture installed"
            '
        }
    }
    It 'rejects a mismatched download before extracting and cleans up' {
        { & $bootstrap } | Should -Throw '*checksum mismatch*'
        Should -Invoke Expand-Archive -Times 0 -Exactly
        Test-Path -LiteralPath $result.work | Should -BeFalse
    }
    It 'installs the pinned release for the current user and removes staging files' {
        Mock Get-FileHash { @{ Hash='1C7D2D3F3C82CBB5D6D8479910F2FC76A7BD14AA801296BECF302661B1C05AB6' } } -ParameterFilter { $Algorithm -eq 'SHA256' }
        $output = & $bootstrap
        $result.url | Should -Be 'https://github.com/ShellWaveOrg/ShellWave-CLI/releases/download/v0.3.0/ShellWave.CLI-0.3.0-x64.zip'
        $output[0] | Should -BeExactly 'Fixture installed'
        $output[1] | Should -Match 'shellwave version'
        Test-Path -LiteralPath $result.work | Should -BeFalse
    }
}
