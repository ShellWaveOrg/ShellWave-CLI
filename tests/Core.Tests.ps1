Describe 'Integrated ShellWave dispatcher' {
    BeforeAll {
        $root = Split-Path $PSScriptRoot -Parent
        Import-Module "$root\ShellWave.psd1" -Force
        function Invoke-CapturedShellWave {
            param([string[]]$Words)
            $writer = [IO.StringWriter]::new()
            $previousOut = [Console]::Out
            try {
                [Console]::SetOut($writer)
                $code = Invoke-SwCli -Arguments ($Words + @('--json','--quiet')) -Root $root
            } finally {
                [Console]::SetOut($previousOut)
                $writer.Dispose()
            }
            $lines = $writer.ToString().Trim() -split '\r?\n'
            $lines.Count | Should -Be 1
            $doc = ConvertFrom-Json -InputObject $lines[0] -ErrorAction Stop
            $doc.exitCode | Should -Be $code
            $doc.schemaVersion | Should -Be 1
            $doc.changed | Should -BeOfType [bool]
            $doc
        }
    }
    BeforeEach {
        $saved = @{}
        foreach ($key in 'APPDATA','LOCALAPPDATA','PROGRAMDATA','SHELLWAVE_PROVIDER','SHELLWAVE_LOG_LEVEL','SHELLWAVE_ASCII','SHELLWAVE_NO_COLOR','SW_TEST_CODE') {
            $saved[$key] = [Environment]::GetEnvironmentVariable($key)
            [Environment]::SetEnvironmentVariable($key,$null)
        }
        $sandbox = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $env:APPDATA = "$sandbox\user"
        $env:PROGRAMDATA = "$sandbox\machine"
        $env:LOCALAPPDATA = $sandbox
        $null = [IO.Directory]::CreateDirectory($sandbox)
        Mock -ModuleName ShellWave Get-SwComponent {
            [pscustomobject]@{ name=$Name;installed=$false;healthy=$false;version=$null;detail='absent' }
        }
        Mock -ModuleName ShellWave Resolve-SwWinget { $null }
        Mock -ModuleName ShellWave Invoke-SwWingetProvider { throw 'Unexpected WinGet call' }
        Mock -ModuleName ShellWave Invoke-SwDirectProvider { throw 'Unexpected direct call' }
        $manifest = "$sandbox\plan.json"
        $entry = '{"name":"desktop","state":"present","version":"1.0","url":"https://example.invalid/d.msi","sha256":"' + ('A' * 64) + '"}'
        [IO.File]::WriteAllText($manifest, '{"schemaVersion":1,"components":[' + $entry + ']}')
    }
    AfterEach {
        foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key,$saved[$key]) }
    }
    AfterAll { Remove-Module ShellWave }
    It 'uses direct when an installed WinGet executable cannot run' {
        Mock -ModuleName ShellWave Test-SwPackageServerCore { $false }
        Mock -ModuleName ShellWave Resolve-SwWinget { 'winget.exe' }
        Mock -ModuleName ShellWave Get-SwInspectWingetVersion { $null }
        $doc = Invoke-CapturedShellWave @('install','desktop','--what-if')
        $doc.data.operations[0].message | Should -Match 'direct'
    }
    It 'reports explicit settings and records debug details only when requested' {
        $doc = Invoke-CapturedShellWave @('config','list','--provider','direct','--ascii','--log-level','debug')
        $doc.data.settings.provider | Should -Be direct
        $doc.data.settings.ascii | Should -BeTrue
        $doc.data.settings.logLevel | Should -Be debug
        [IO.File]::ReadAllText("$sandbox\ShellWave\cli\logs\cli.log") | Should -Match '"event":"dispatch"'
    }
    It 'preserves provider status <Code> through JSON and the return value' -ForEach @(
        @{Code=1}; @{Code=5}; @{Code=6}
    ) {
        $env:SW_TEST_CODE = [string]$Code
        try {
            Mock -ModuleName ShellWave Invoke-SwDirectProvider {
                @{exitCode=[int]$env:SW_TEST_CODE;message='fixture';changed=($env:SW_TEST_CODE -eq '5')}
            }
            $doc = Invoke-CapturedShellWave @('apply',$manifest,'--provider','direct')
            $doc.exitCode | Should -Be $Code
            $doc.changed | Should -Be ($Code -eq 5)
            $doc.data.operations[0].exitCode | Should -Be $Code
        } finally { $env:SW_TEST_CODE = $null }
    }
    It 'reports partial success when only one install succeeds' {
        $second = $entry.Replace('desktop','connect')
        [IO.File]::WriteAllText($manifest, '{"schemaVersion":1,"components":[' + $entry + ',' + $second + ']}')
        Mock -ModuleName ShellWave Invoke-SwDirectProvider {
            if ($Component.name -eq 'desktop') { return @{exitCode=0;message='installed';changed=$true} }
            @{exitCode=6;message='requires elevation';changed=$false}
        }
        $doc = Invoke-CapturedShellWave @('apply',$manifest,'--provider','direct')
        $doc.exitCode | Should -Be 4
        $doc.data.operations.Count | Should -Be 2
        $doc.changed | Should -BeTrue
    }
    It 'exports a manifest that can round trip with no installer calls' {
        $doc = Invoke-CapturedShellWave @('export')
        [IO.File]::WriteAllText($manifest,($doc.data | ConvertTo-Json -Depth 10))
        $plan = Invoke-CapturedShellWave @('apply',$manifest,'--what-if')
        $plan.exitCode | Should -Be 0
        $plan.changed | Should -BeFalse
        Test-Path "$env:APPDATA\ShellWave\cli\config.json" | Should -BeFalse
        $first = Invoke-CapturedShellWave @('apply',$manifest)
        $first.changed | Should -BeTrue
        $second = Invoke-CapturedShellWave @('apply',$manifest)
        $second.exitCode | Should -Be 0
        $second.changed | Should -BeFalse
        Should -Invoke -ModuleName ShellWave Invoke-SwDirectProvider -Times 0 -Exactly
        Should -Invoke -ModuleName ShellWave Invoke-SwWingetProvider -Times 0 -Exactly
    }
    It 'honors provider precedence without writing the override to disk' {
        $null = Invoke-CapturedShellWave @('config','set','provider','winget')
        $env:SHELLWAVE_PROVIDER = 'direct'
        $doc = Invoke-CapturedShellWave @('apply',$manifest,'--provider','winget','--what-if')
        $doc.data.operations[0].message | Should -Match 'winget'
        (Invoke-CapturedShellWave @('config','get','provider')).data.settings.provider | Should -Be direct
        $env:SHELLWAVE_PROVIDER = $null
        (Invoke-CapturedShellWave @('config','get','provider')).data.settings.provider | Should -Be winget
    }
    It 'logs errors without leaking invalid values or manifest paths' {
        $doc = Invoke-CapturedShellWave @('config','set','ascii','secret-marker')
        $doc.exitCode | Should -Be 2
        $doc.message | Should -Not -Match 'secret-marker'
        $null = Invoke-CapturedShellWave @('apply',$manifest,'--what-if')
        $log = [IO.File]::ReadAllText("$sandbox\ShellWave\cli\logs\cli.log")
        $log | Should -Not -Match 'secret-marker|plan\.json'
        $log | Should -Match '"exitCode":2'
    }
}
