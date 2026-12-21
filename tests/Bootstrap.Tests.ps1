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
    It 'rejects a mismatched download before extracting and cleans up' {
        $before = $env:Path
        { & $bootstrap } | Should -Throw '*checksum mismatch*'
        $env:Path | Should -BeExactly $before
        Should -Invoke Expand-Archive -Times 0 -Exactly
        Test-Path -LiteralPath $result.work | Should -BeFalse
    }
    It 'installs the pinned release for the current user and removes staging files' {
        Mock Get-FileHash { @{ Hash='1C7D2D3F3C82CBB5D6D8479910F2FC76A7BD14AA801296BECF302661B1C05AB6' } } -ParameterFilter { $Algorithm -eq 'SHA256' }
        $before = $env:Path
        $output = & $bootstrap
        $result.url | Should -Be 'https://github.com/ShellWaveOrg/ShellWave-CLI/releases/download/v0.3.0/ShellWave.CLI-0.3.0-x64.zip'
        $output[0] | Should -BeExactly 'Fixture installed'
        $output[1] | Should -Match 'shellwave version'
        $expected = $before.TrimEnd(';') + ';' + (Join-Path $env:LOCALAPPDATA 'Programs\ShellWaveCLI')
        $env:Path | Should -BeExactly $expected
        $null = & $bootstrap
        $env:Path | Should -BeExactly $expected
        Test-Path -LiteralPath $result.work | Should -BeFalse
    }
}
