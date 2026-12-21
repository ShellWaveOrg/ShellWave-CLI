Describe 'Herdr client and native process boundaries' {
    BeforeAll {
        . "$PSScriptRoot\..\src\Herdr.ps1"
        $script:fixture = Join-Path $TestDrive 'native response.ps1'
        $source = @'
switch ($args[0]) {
    'probe' {
        [Console]::Error.WriteLine('PRIVATE_FIXTURE_ERROR')
        [Console]::WriteLine('PRIVATE_FIXTURE_OUTPUT')
        exit 13
    }
    'oversized' { [Console]::Write('x' * 4MB) }
    'malformed' { [Console]::WriteLine('{"result": "PRIVATE_FIXTURE_ERROR"') }
    'empty' { [Console]::WriteLine('{}') }
    'error' { [Console]::WriteLine('{"error":{"message":"PRIVATE_FIXTURE_ERROR"}}') }
    'argv' {
        [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
        [Console]::WriteLine((ConvertTo-Json -InputObject @{result=@{words=$args}} -Compress -Depth 4))
    }
}
'@
        [IO.File]::WriteAllText($script:fixture,$source,[Text.UTF8Encoding]::new($true))
        function Invoke-FixtureProcess {
            param([string[]]$Words,[switch]$Probe)
            $exe = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
            $arguments = @('-NoProfile','-NonInteractive','-File',$script:fixture) + $Words
            $info = Get-SwProcessInfo -Path $exe -Arguments $arguments -Directory $TestDrive
            Invoke-SwBackgroundProcess -Info $info -Probe:$Probe
        }
    }
    It 'returns only a probe exit code, with no native output' {
        $captured = @(Invoke-FixtureProcess -Words probe -Probe *>&1)
        $captured.Count | Should -Be 1
        $captured[0] | Should -Be 13
    }
    It 'round trips quoted paths, Unicode, spaces, backslashes and metacharacters' {
        $words = 'argv','C:\A & B\共有\','start "quoted"','100%','C:\'
        $result = Invoke-FixtureProcess -Words $words
        $result.words | Should -BeExactly $words
    }
    It 'rejects an oversized native response' {
        { Invoke-FixtureProcess -Words oversized } | Should -Throw '3:*2 MiB*'
    }
    It 'rejects <mode> replies without reflecting native messages' -ForEach @(
        @{mode='empty'},@{mode='error'},@{mode='malformed'}
    ) {
        { Invoke-FixtureProcess -Words $mode } | Should -Throw '3: Invalid response from the Herdr client.'
    }
    It 'detects PID reuse from a mismatched start time' {
        $process = [Diagnostics.Process]::GetCurrentProcess()
        try {
            $owner = @{ processId=$process.Id; started=$process.StartTime.ToUniversalTime().Ticks.ToString() }
            Test-SwHerdrServer $owner | Should -BeTrue
            $owner.started = '1'
            Test-SwHerdrServer $owner | Should -BeFalse
        } finally { $process.Dispose() }
    }
}
