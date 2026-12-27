# Run this verifier with PowerShell 7.4. The launcher under test can use 5.1 or 7.4.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$LauncherHost)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion -lt [version]'7.4') { throw 'Use PowerShell 7.4 for JSON Schema validation.' }
$validator = Get-Command Test-Json -CommandType Cmdlet
$repo = Split-Path $PSScriptRoot -Parent
$schema = [IO.File]::ReadAllText("$repo\docs\result.schema.json")
$engine = (Get-Command $LauncherHost -CommandType Application | Select-Object -First 1).Source
$dir = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
. "$repo\tests\AssistFixture.ps1" -Root $repo -Work $dir

function Read-SwSample {
    param([string[]]$Words,[int]$Expected=0)
    $raw = (& "$repo\shellwave.cmd" @Words --json) -join [Environment]::NewLine
    if ($LASTEXITCODE -ne $Expected) { throw "Unexpected exit code $LASTEXITCODE for $Words." }
    if (!(& $validator -Json $raw -Schema $schema)) { throw "Invalid result for $Words." }
    $reply = ConvertFrom-Json -InputObject $raw
    if ($reply.command -cne $Words[0] -or $reply.exitCode -ne $Expected) { throw "Wrong envelope for $Words." }
    return $reply
}

function Assert-SwInvalidSample {
    param($Sample)
    $json = ConvertTo-Json -InputObject $Sample -Depth 20 -Compress
    if (& $validator -Json $json -Schema $schema -ErrorAction SilentlyContinue) {
        throw "Malformed $($Sample.command) result passed schema validation."
    }
}

try {
    Enter-SwFixture
    $env:SHELLWAVE_PS = $engine
    if ($env:SHELLWAVE_AGENT_CLAUDE -ne "$dir\agents\claude.exe" -or $env:SHELLWAVE_AGENT_CODEX -ne "$dir\agents\codex.exe") {
        throw 'Expected isolated test agents.'
    }
    Push-Location -LiteralPath $dir
    try {
        $version = Read-SwSample -Words version
        $version.data.version = 8
        Assert-SwInvalidSample $version
        $inventory = Read-SwSample -Words status
        $inventory.data.components[0].healthy = 'yes'
        Assert-SwInvalidSample $inventory
        $stats = Read-SwSample -Words stats
        $stats.data.updateFailureReports = -1
        Assert-SwInvalidSample $stats
        $null = Read-SwSample -Words config,get,ascii
        $null = Read-SwSample -Words config,get,missing -Expected 2
        $config = Read-SwSample -Words config,list
        $config.data.settings.ascii = 'false'
        Assert-SwInvalidSample $config
        $export = Read-SwSample -Words export
        $manifest = ConvertTo-Json -InputObject $export.data -Depth 10
        if (!(& $validator -Json $manifest -SchemaFile "$repo\schema\shellwave.schema.json")) { throw 'Invalid exported manifest.' }
        [IO.File]::WriteAllText("$dir\snapshot.json",$manifest)
        $export.data.components[0].state = 'unknown'
        Assert-SwInvalidSample $export
        foreach ($verb in 'apply','install','update','uninstall') {
            $target = if ($verb -eq 'apply') { 'snapshot.json' } else { 'desktop' }
            $package = Read-SwSample -Words $verb,$target,'--what-if'
            if ($package.changed -or !$package.data.preview -or $package.data.operations.changed -contains $true) {
                throw "Unexpected mutation in $verb preview."
            }
            $package.data.operations[0].changed = 'false'
            Assert-SwInvalidSample $package
        }
        $sessions = Read-SwSample -Words session,list
        $sessions.data.sessions = @(@{id='broken'})
        Assert-SwInvalidSample $sessions
        $null = Read-SwSample -Words 'session','start','codex','--what-if'
        $null = Read-SwSample -Words 'ask','sample','--agent','claude','--text-only','--what-if'
        $answer = Read-SwSample -Words 'ask','sample','--agent','claude','--text-only'
        $answer.data.tokens = @{input=-1;output=1}
        Assert-SwInvalidSample $answer
        $setup = Read-SwSample -Words 'setup','opencode','loopback','8000','--what-if'
        $setup.data.loopbackPort = 65536
        Assert-SwInvalidSample $setup
        $null = Read-SwSample -Words setup,opencode,loopback,0 -Expected 2
        $policy = Read-SwSample -Words policy
        $policy.data.disableEdits = 'false'
        Assert-SwInvalidSample $policy
        $workspace = Read-SwSample -Words workspace,show
        $workspace.data.agents[0].available = 'yes'
        Assert-SwInvalidSample $workspace
        $profileResult = Read-SwSample -Words 'workspace','export','--agents','codex,claude','--agent','claude'
        [IO.File]::WriteAllText("$dir\saved team.json",(ConvertTo-Json $profileResult.data -Depth 5))
        $plan = Read-SwSample -Words 'team','run','fixture','--workspace','saved team.json','--text-only','--what-if'
        if (($plan.data.tasks.agent -join ',') -cne 'codex,claude') { throw 'Unexpected workspace recipients.' }
        $connect = Read-SwSample -Words connect,status
        $connect.data.upgradeIssue = $false
        Assert-SwInvalidSample $connect
        $connect.data.upgradeIssue = $null
        $connect.data.sessions = @(@{id='abcdef012345';agent='codex';backend='herdr';state='live';activity='invalid'})
        Assert-SwInvalidSample $connect
        $connect.data.sessions = @()
        $connect.data.total = -1
        Assert-SwInvalidSample $connect
        $team = Read-SwSample -Words 'team','run','fixture','--agents','claude,codex','--text-only'
        $id = $team.data.id
        $team.data.tasks[0].PSObject.Properties.Remove('id')
        Assert-SwInvalidSample $team
        $null = Read-SwSample -Words tasks,list
        $null = Read-SwSample -Words tasks,watch,$id
        $all = Read-SwSample -Words tasks,watch,all
        $all.data.running = 'zero'
        Assert-SwInvalidSample $all
        $null = Read-SwSample -Words analytics,report
        $null = Read-SwSample -Words analytics,search,$id
        $null = Read-SwSample -Words analytics,budget
        $null = Read-SwSample -Words analytics,export
        $report = Read-SwSample -Words analytics,team,$id
        if ($report.data.runs.Count -ne 2) { throw 'Expected two recorded fixture runs.' }
        $report.data.runs[0].cost = 'unknown'
        Assert-SwInvalidSample $report
        "Result schema passed for $engine including rejection of malformed payloads."
    } finally { Pop-Location }
} finally {
    Exit-SwFixture
    if ([IO.Directory]::Exists($dir)) { [IO.Directory]::Delete($dir,$true) }
}
