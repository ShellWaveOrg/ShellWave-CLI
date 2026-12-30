# Follow the public install steps like a new user and print what they see. Hosted CI runners only:
# this changes the execution policy, PATH and installed apps. Run it with PowerShell 7.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Script','Msi','Scoop')][string]$Method,
    [string]$Version = '0.8.0',
    [string]$Installer,
    # For the published 0.8.0 MSI only, which shows just the Windows error when scripts are blocked.
    [switch]$NoScriptAdvice
)

$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'Run this only on a hosted CI runner.' }
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$failures = [Collections.Generic.List[string]]::new()
$legacy = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"

function Assert-That {
    param([string]$Name, [bool]$Condition)
    if ($Condition) { "PASS  $Name" } else { $failures.Add($Name); "FAIL  $Name" }
}
function Open-Terminal {
    # A new Windows PowerShell 5.1 window with the saved PATH. A new PC has no PowerShell 7, so hide it.
    param([string[]]$Commands)
    $saved = $env:PATH
    $paths = [Environment]::GetEnvironmentVariable('Path','Machine'),[Environment]::GetEnvironmentVariable('Path','User') -join ';'
    $env:PATH = @($paths -split ';' | Where-Object { $_ -and !(Test-Path "$_\pwsh.exe") }) -join ';'
    $script = foreach ($command in $Commands) {
        "Write-Host 'PS> $($command -replace "'","''")'; try { $command } catch { `$_ | Out-String }"
    }
    Push-Location -LiteralPath $env:USERPROFILE
    try { $text = & $legacy -NoLogo -NoProfile -Command ($script -join "`n") 2>&1 | Out-String }
    finally { Pop-Location; $env:PATH = $saved }
    "--- new terminal`n$text"
}

# Windows clients start with Restricted. Hosted images do not.
& $legacy -NoProfile -Command 'Set-ExecutionPolicy Restricted -Scope LocalMachine -Force; Get-ExecutionPolicy -List | Out-String'
$allow = 'Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force'
$expected = "(?m)^ShellWave CLI $([regex]::Escape($Version))\r?$"

if ($Method -eq 'Script') {
    $install = 'irm https://shellwave.org/install.ps1 | iex'
    ($text = Open-Terminal $install)
    Assert-That 'a blocked installer explains how to allow scripts' ($text -match 'Set-ExecutionPolicy -Scope CurrentUser RemoteSigned')
    Assert-That 'a blocked installer changes nothing' (!(Test-Path "$env:LOCALAPPDATA\Programs\ShellWaveCLI"))
    ($text = Open-Terminal $allow,$install,'shellwave version','shellwave setup')
} elseif ($Method -eq 'Msi') {
    $process = Start-Process msiexec.exe -ArgumentList '/i',"`"$Installer`"",'/qn','/norestart' -PassThru -Wait
    Assert-That 'the MSI installs' ($process.ExitCode -eq 0)
    ($text = Open-Terminal 'shellwave version')
    $advice = $text -match 'Set-ExecutionPolicy -Scope CurrentUser RemoteSigned'
    if ($NoScriptAdvice) {
        # The console wraps this error between any two words.
        Assert-That 'this release shows only the Windows error for blocked scripts' ($text -match 'running\s+scripts\s+is\s+disabled' -and !$advice)
    } else { Assert-That 'the installed command explains how to allow scripts' $advice }
    ($text = Open-Terminal $allow,'shellwave version','shellwave setup')
} else {
    # Hosted runners are elevated, which Scoop refuses without -RunAsAdmin.
    ($text = Open-Terminal $allow,'iex "& {$(irm get.scoop.sh)} -RunAsAdmin"',
        'scoop bucket add shellwave https://github.com/ShellWaveOrg/scoop-shellwave',
        'scoop info shellwave/shellwave-cli','scoop install shellwave/shellwave-cli','shellwave version','shellwave setup')
}
Assert-That 'the command works in the same session' ($text -match $expected)
($text = Open-Terminal 'shellwave version','shellwave setup','(shellwave setup --json | ConvertFrom-Json).data.available.Count')
Assert-That 'the command works in a new process' ($text -match $expected)
Assert-That 'setup finds no agents and says what to do' ($text -match 'Install a supported agent CLI|Install one of these first' -and $text -match '(?m)^0\r?$')
if ($failures.Count) { throw "$($failures.Count) newcomer checks failed: $($failures -join '; ')" }
'All newcomer checks passed.'
