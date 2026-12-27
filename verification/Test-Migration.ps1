# Exercise a shared disposable profile with the published portable ZIP and a
# trusted candidate built from this checkout. Never install or change PATH.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$PreviousArchive)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$archive = (Get-Item -LiteralPath $PreviousArchive).FullName
$pin = 'E249DEB4EF58E29583A73BC1E44892EB546CF4B4073928B720E52F7C66CF8432'
if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $pin) { throw 'Expected the published 0.5.0 x64 ZIP.' }
$dir = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
. "$repo\tests\AssistFixture.ps1" -Root $repo -Work $dir

function Read-SwMigrationResult {
    param([string]$Launcher,[string[]]$Words)
    $text = (& $Launcher @Words --json) -join [Environment]::NewLine
    $reply = ConvertFrom-Json -InputObject $text
    if ($LASTEXITCODE -or $reply.exitCode -ne 0 -or $reply.schemaVersion -ne 1 -or $reply.command -cne $Words[0]) {
        throw "Unexpected response for $Words from $Launcher. $($reply.message)"
    }
    return $reply.data
}

try {
    Enter-SwFixture
    $env:SHELLWAVE_PS = (Get-Process -Id $PID).Path
    foreach ($agent in 'claude','codex') {
        $path = [Environment]::GetEnvironmentVariable("SHELLWAVE_AGENT_$($agent.ToUpperInvariant())")
        if ($path -ne "$dir\agents\$agent.exe" -or ![IO.File]::Exists($path)) { throw 'Missing simulated agent.' }
    }
    $candidate = & "$repo\build\New-Package.ps1" -OutputDirectory "$dir\build"
    Expand-Archive -LiteralPath $archive -DestinationPath "$dir\old"
    Expand-Archive -LiteralPath $candidate.FullName -DestinationPath "$dir\new"
    $prior = "$dir\old\shellwave.cmd"
    $next = "$dir\new\shellwave.cmd"
    $version = (Import-PowerShellDataFile "$repo\ShellWave.psd1").ModuleVersion
    Push-Location -LiteralPath $dir
    try {
        if ((Read-SwMigrationResult $prior version).version -ne '0.5.0' -or
            (Read-SwMigrationResult $next version).version -ne $version) { throw 'Unexpected package versions.' }
        $null = Read-SwMigrationResult $prior config,set,ascii,true
        [IO.File]::WriteAllText("$dir\sample.md",'Migration sample')
        $null = Read-SwMigrationResult $prior @('prompt','save','example','--file','sample.md')
        $null = Read-SwMigrationResult $prior @('ask','sample','--agent','claude','--text-only')
        # Synthetic stopped session, no process or account handles.
        $id = '1234abcdef56'
        $row = @{id=$id;agent='claude';cwd=$dir;backend='foreground';server='';terminal='';conversation='';requested='';owner=$null}
        $db = @{version=1;server=$null;sessions=@($row)}
        [IO.File]::WriteAllText((Get-SwDataPath sessions.json),(ConvertTo-Json $db -Depth 6))
        $null = Read-SwMigrationResult $prior session,rename,$id,original
        if (!(Read-SwMigrationResult $next config,list).settings.ascii -or
            (Read-SwMigrationResult $next prompt,show,example).text.Trim() -ne 'Migration sample' -or
            (Read-SwMigrationResult $next session,find,original).sessions[0].id -ne $id -or
            (Read-SwMigrationResult $next analytics,report).total.runs -ne 1) { throw 'Prior state missing after upgrade.' }
        $null = Read-SwMigrationResult $next config,set,noColor,true
        $null = Read-SwMigrationResult $next session,note,$id,updated
        $null = Read-SwMigrationResult $next @('analytics','budget','10','--yes')
        $team = Read-SwMigrationResult $next @('team','run','sample','--agents','claude,codex','--text-only')
        $before = (Read-SwMigrationResult $next analytics,budget).budget
        if ($before.spentUsd -ne 0.0125 -or $before.unpricedRuns -ne 1) { throw 'Unexpected budget baseline.' }
        $settings = (Read-SwMigrationResult $prior config,list).settings
        if (!$settings.ascii -or !$settings.noColor -or
            (Read-SwMigrationResult $prior session,find,updated).sessions[0].name -ne 'original' -or
            (Read-SwMigrationResult $prior history).total -ne 1) { throw 'Unexpected rollback state.' }
        $null = Read-SwMigrationResult $prior @('ask','rollback','--agent','claude','--text-only')
        $null = Read-SwMigrationResult $prior session,rename,$id,restored
        $after = (Read-SwMigrationResult $next analytics,budget).budget
        if ($before.spentUsd -ne $after.spentUsd -or
            (Read-SwMigrationResult $next analytics,report).total.runs -ne 4 -or
            (Read-SwMigrationResult $next analytics,team,$team.id).total.runs -ne 2 -or
            (Read-SwMigrationResult $next session,find,restored).sessions[0].note -ne 'updated') { throw 'Reopening the preview lost shared state.' }
        "PowerShell $($PSVersionTable.PSVersion) 0.5.0 to $version and back passed. Legacy calls bypass the preview budget."
    } finally { Pop-Location }
} finally {
    Exit-SwFixture
    if ([IO.Directory]::Exists($dir)) { [IO.Directory]::Delete($dir,$true) }
}
