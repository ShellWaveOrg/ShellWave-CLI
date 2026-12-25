# Keep unbound arguments intact, including GNU-style flags.
$jsonRequested = $args -contains '--json'
# shellwave.cmd sets this when cmd.exe cut the command line. Clear it before anything else starts.
$cut = $env:SHELLWAVE_LINE
$env:SHELLWAVE_LINE = $null
if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    if ($jsonRequested) {
        '{"schemaVersion":1,"command":"","exitCode":3,"message":"ShellWave requires FullLanguage mode.","changed":false,"data":{}}'
    } else {
        'ShellWave requires FullLanguage mode.'
    }
    exit 3
}
if ($cut) {
    $message = 'Text on the command line must be on one line. With ask, explain and compare, you can pipe it or use --file.'
    if ($cut -eq 'symbol') {
        $message = 'Command Prompt would run part of this text, because of its quotes or symbols. With ask, explain and compare, you can pipe it or use --file.'
    }
    if ($jsonRequested) {
        '{"schemaVersion":1,"command":"","exitCode":2,"message":"' + $message + '","changed":false,"data":{}}'
    } else {
        [Console]::Error.WriteLine($message)
    }
    exit 2
}

$code = 1
try {
    $previousEncoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
    $cliRoot = [IO.Path]::GetDirectoryName($PSScriptRoot)
    $manifestPath = "$cliRoot\ShellWave.psd1"
    # The plain version line needs only the manifest. Options still use normal dispatch.
    if ($args.Count -eq 1 -and $args[0] -eq 'version' -and
        [IO.File]::ReadAllText($manifestPath) -match '(?m)^[ \t]*ModuleVersion\s*=\s*[''"](\d+(?:\.\d+){1,3})[''"][ \t]*;?[ \t]*\r?$') {
        [Console]::Out.WriteLine("ShellWave CLI $($Matches[1])")
        $ErrorActionPreference = 'Stop'
        . "$PSScriptRoot\State.ps1"
        . "$PSScriptRoot\Render.ps1"
        $caps = $null
        try {
            $options = Get-SwConfig
            $caps = Get-SwCapabilities -Options $options
            if ($caps.interactive) {
                . "$PSScriptRoot\Theme.ps1"
                [Console]::Out.WriteLine((Get-SwBanner -Capabilities $caps))
            }
            $code = 0
        } catch {
            if ($_.Exception.Message -notmatch '^([23]): (.+)$') { throw }
            $code = [int]$Matches[1]
            [Console]::Error.WriteLine($Matches[2])
        } finally {
            Restore-SwTerminal -Capabilities $caps
        }
        Write-SwLog -Event start -Fields @{ command='version'; arguments=@() }
        Write-SwLog -Event end -Fields @{ command='version'; exitCode=$code; changed=$false }
    } else {
        # cmd.exe passes PowerShell 7's own module folder on to 5.1, which cannot load those built-in modules.
        if ($PSVersionTable.PSVersion.Major -lt 6) {
            $env:PSModulePath = @($env:PSModulePath -split ';' |
                Where-Object { ![IO.File]::Exists("$_\..\pwsh.dll") }) -join ';'
        }
        # Windows PowerShell cannot start in a folder with square brackets in its name. It uses its own folder instead.
        $folder = [Environment]::CurrentDirectory
        if ((Get-Location).ProviderPath -ne $folder) { Set-Location -LiteralPath $folder -ErrorAction Ignore }
        Import-Module -Name $manifestPath -ErrorAction Stop
        $code = Invoke-SwCli -Arguments $args -Root $cliRoot
    }
} catch {
    if ($jsonRequested) {
        '{"schemaVersion":1,"command":"","exitCode":1,"message":"ShellWave failed to start.","changed":false,"data":{}}'
    } else {
        'ShellWave failed to start. Check the CLI installation and execution policy.'
    }
} finally {
    if ($previousEncoding) { [Console]::OutputEncoding = $previousEncoding }
}
exit $code
