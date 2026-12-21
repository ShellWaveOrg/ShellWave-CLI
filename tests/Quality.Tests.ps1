Describe 'CLI process contract through cmd.exe' {
    BeforeAll {
        $root = Split-Path $PSScriptRoot -Parent
        $hostPath = "$PSHOME\powershell.exe"
        if ($PSVersionTable.PSVersion.Major -ge 7) { $hostPath = "$PSHOME\pwsh.exe" }

        function Invoke-QualityCli {
            param([string]$CommandLine, [int]$Expected)
            $process = [Diagnostics.Process]::new()
            $start = $process.StartInfo
            $start.FileName = $env:ComSpec
            $start.WorkingDirectory = $root
            $start.EnvironmentVariables['PATH'] = "$root;$env:PATH"
            $start.Arguments = '/d /c shellwave ' + $CommandLine
            $start.UseShellExecute = $false
            $start.CreateNoWindow = $true
            $start.RedirectStandardInput = $true
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            foreach ($key in @($start.EnvironmentVariables.Keys)) {
                if ($key -like 'SHELLWAVE_*') { $start.EnvironmentVariables.Remove($key) }
            }
            $start.EnvironmentVariables['SHELLWAVE_PS'] = $hostPath
            foreach ($key in 'LOCALAPPDATA','APPDATA','PROGRAMDATA') {
                $start.EnvironmentVariables[$key] = $TestDrive
            }
            try {
                $started = $process.Start()
                $process.StandardInput.Close()
                $stdout = $process.StandardOutput.ReadToEndAsync()
                $stderr = $process.StandardError.ReadToEndAsync()
                $process.WaitForExit(20000) | Should -BeTrue
                if ($CommandLine -notlike 'apply *') { $stderr.Result | Should -BeNullOrEmpty }
                $process.ExitCode | Should -Be $Expected
                $stdout.Result | Should -Not -Match ([char]27).ToString()
                $result = ConvertFrom-Json -InputObject $stdout.Result -ErrorAction Stop
                ($result.PSObject.Properties.Name | Sort-Object) -join ',' |
                    Should -BeExactly 'changed,command,data,exitCode,message,schemaVersion'
                $result.schemaVersion | Should -Be 1
                $result.exitCode | Should -Be $Expected
                $result.command | Should -BeOfType [string]
                $result.changed | Should -BeOfType [bool]
                $result.changed | Should -BeFalse
                $result.message | Should -Not -BeNullOrEmpty
                $result.message | Should -Not -Match '[\r\n]'
                $result.data | Should -BeOfType [pscustomobject]
                return $result
            } finally {
                if ($started -and -not $process.HasExited) { $process.Kill() }
                $process.Dispose()
            }
        }
    }

    It 'returns version without decoration' {
        $value = Invoke-QualityCli '--json version' 0
        $value.command | Should -BeExactly 'version'
        $value.data.version | Should -BeExactly '0.4.0'
    }

    It 'exposes agent inventory and session preview in one JSON document' {
        (Invoke-QualityCli 'auth list --json' 0).data.agents.Count | Should -Be 6
        (Invoke-QualityCli 'session start codex --backend herdr --what-if --json' 0).data.backend | Should -Be herdr
        (Invoke-QualityCli 'auth login codex --device-auth --what-if --json' 0).data.status | Should -Be unknown
        (Invoke-QualityCli 'auth login claude --device-auth --json' 2).message | Should -Match 'device-auth'
    }

    It 'propagates usage errors through both exit channels' {
        $null = Invoke-QualityCli 'version extra --json' 2
    }

    It 'reports missing update pins without fetching anything' {
        $null = Invoke-QualityCli 'self-update --what-if --json' 3
    }

    It 'wraps the export manifest once' {
        $value = Invoke-QualityCli 'export --json' 0
        $value.data.schemaVersion | Should -Be 1
        $value.data.components.Count | Should -Be 2
        $value.data.settings | Should -BeOfType [pscustomobject]
    }

    It 'round trips a quoted manifest path without applying changes' {
        $path = Join-Path $TestDrive 'desired state.json'
        '{"schemaVersion":1,"components":[{"name":"connect","state":"present"}]}' |
            Set-Content -LiteralPath $path -Encoding UTF8
        $value = Invoke-QualityCli ('apply "' + $path + '" --json --what-if --provider direct') 0
        $value.data.operations[0].name | Should -BeExactly 'connect'
        $value.data.operations[0].changed | Should -BeFalse
    }
}
