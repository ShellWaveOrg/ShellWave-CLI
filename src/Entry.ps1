# Keep unbound arguments intact, including GNU-style flags.
$jsonRequested = $args -contains '--json'
if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    if ($jsonRequested) {
        '{"schemaVersion":1,"command":"","exitCode":3,"message":"ShellWave requires FullLanguage mode.","changed":false,"data":{}}'
    } else {
        'ShellWave requires FullLanguage mode.'
    }
    exit 3
}

$code = 1
try {
    $previousEncoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
    $cliRoot = [IO.Path]::GetDirectoryName($PSScriptRoot)
    $manifestPath = "$cliRoot\ShellWave.psd1"
    # Load just the version dependencies before first output. Options still use normal dispatch.
    if ($args.Count -eq 1 -and $args[0] -eq 'version' -and
        [IO.File]::ReadAllText($manifestPath) -match '(?m)^[ \t]*ModuleVersion\s*=\s*[''"](\d+(?:\.\d+){1,3})[''"][ \t]*;?[ \t]*\r?$') {
        $title = "ShellWave CLI $($Matches[1])"
        $ErrorActionPreference = 'Stop'
        . "$PSScriptRoot\State.ps1"
        . "$PSScriptRoot\Render.ps1"
        . "$PSScriptRoot\Theme.ps1"
        $caps = $null
        try {
            $options = Get-SwConfig
            $caps = Get-SwCapabilities -Options $options
            if ($caps.interactive) {
                $banner = Get-SwBanner -Capabilities $caps
                $heading = Format-SwText -Text $title -Token heading -Capabilities $caps
                $title = $banner + [Environment]::NewLine + $heading
            }
            [Console]::Out.WriteLine($title)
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
