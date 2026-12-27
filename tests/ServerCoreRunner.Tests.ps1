Describe 'Server Core host runner' {
    BeforeAll {
        $script:coreRunner = Join-Path $PSScriptRoot '..\verification\Test-ServerCore.ps1'
        $release = Join-Path $TestDrive 'release.zip'
        $runtime = Join-Path $TestDrive 'runtime.zip'
        Set-Content "$TestDrive\shellwave.cmd" 'fixture'
        Set-Content "$TestDrive\pwsh.exe" 'fixture'
        Compress-Archive -LiteralPath "$TestDrive\shellwave.cmd" -DestinationPath $release
        Compress-Archive -LiteralPath "$TestDrive\pwsh.exe" -DestinationPath $runtime
        (Get-FileHash $release).Hash | Set-Content "$release.sha256"
        function docker.exe {
            if ($args[0] -eq 'info') {
                $global:LASTEXITCODE = 0
                return $fixture.engine
            }
            $fixture.calls.Add(($args -join ' '))
            $fixture.stage = ($args[3] -split 'source=|,target=')[1]
            foreach ($file in 'cli\shellwave.cmd','pwsh\pwsh.exe','ServerCore.ps1','Headless.ps1') {
                if (!(Test-Path -LiteralPath "$($fixture.stage)\$file")) { throw "Missing $file" }
            }
            $global:LASTEXITCODE = $fixture.exit
        }
    }

    BeforeEach {
        $script:corePriorExit = $global:LASTEXITCODE
        $fixture = @{ engine='windows'; exit=0 }
        $fixture.calls = [Collections.Generic.List[string]]::new()
        Mock Get-FileHash -ParameterFilter { $LiteralPath -eq $runtime } -MockWith {
            @{ Hash='5F89F51860A1A3B07937945663AFD7CBD44387361FF9985F5758939CB9BD6359' }
        }
    }
    AfterEach { $global:LASTEXITCODE = $script:corePriorExit }

    It 'stages only test inputs, uses a read-only mount and runs each host explicitly' {
        & $script:coreRunner -Archive $release -PowerShellArchive $runtime
        $fixture.calls.Count | Should -Be 2
        $fixture.calls[0] | Should -BeLike 'run --rm --mount *target=C:\quality,readonly *:ltsc2025 powershell.exe * -ExpectedEdition 5.1'
        $fixture.calls[1] | Should -BeLike 'run --rm --mount *target=C:\quality,readonly *:ltsc2025 C:\quality\pwsh\pwsh.exe * -ExpectedEdition 7.4'
        Test-Path -LiteralPath $fixture.stage | Should -BeFalse
    }
    It 'selects older Windows images on compatible hosts' {
        foreach ($tag in 'ltsc2019','ltsc2022') {
            & $script:coreRunner -Archive $release -PowerShellArchive $runtime -ImageTag $tag
            $fixture.calls[-1] | Should -BeLike "*servercore:$tag *"
        }
    }
    It 'rejects a Linux engine before launch' {
        $fixture.engine = 'linux'
        { & $script:coreRunner -Archive $release -PowerShellArchive $runtime } | Should -Throw '*Windows container engine*linux*'
        $fixture.calls.Count | Should -Be 0
    }
    It 'propagates container failures and cleans up the staged files' {
        $fixture.exit = 125
        { & $script:coreRunner -Archive $release -PowerShellArchive $runtime } | Should -Throw '*5.1*125*'
        $fixture.calls.Count | Should -Be 1
        Test-Path -LiteralPath $fixture.stage | Should -BeFalse
    }
    It 'rejects the wrong PowerShell ZIP before launch' {
        { & $script:coreRunner -Archive $release -PowerShellArchive $release } | Should -Throw '*pinned PowerShell*'
        $fixture.calls.Count | Should -Be 0
    }
}
