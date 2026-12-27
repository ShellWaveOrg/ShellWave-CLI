# Run in a fresh process under each target host. Never install software or edit the real PATH.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Archive)

$ErrorActionPreference = 'Stop'
$zip = (Get-Item -LiteralPath $Archive).FullName
$expected = ([IO.File]::ReadAllText("$zip.sha256").Trim() -split '\s+')[0]
if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $expected) {
    throw 'Release ZIP does not match its sidecar.'
}
$dir = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))
$old = @{}
foreach ($name in 'PATH','APPDATA','LOCALAPPDATA','PROGRAMDATA','SHELLWAVE_PS','SHELLWAVE_PROVIDER',
    'SHELLWAVE_ASCII','SHELLWAVE_LOG_LEVEL','SHELLWAVE_NO_COLOR','SHELLWAVE_CLI_URL','SHELLWAVE_CLI_SHA256') {
    $old[$name] = [Environment]::GetEnvironmentVariable($name)
}
try {
    $root = Join-Path $dir.FullName 'CLI release'
    Expand-Archive -LiteralPath $zip -DestinationPath $root
    foreach ($key in $old.Keys) {
        if ($key -like 'SHELLWAVE_*') { [Environment]::SetEnvironmentVariable($key,$null) }
    }
    $env:PATH = "$root;$env:PATH"
    $env:APPDATA = $env:LOCALAPPDATA = $env:PROGRAMDATA = $dir.FullName
    $env:SHELLWAVE_PS = (Get-Process -Id $PID).Path
    if ((Get-Command shellwave).Path -ne "$root\shellwave.cmd") { throw 'Unexpected launcher.' }
    $module = Import-Module "$root\ShellWave.psd1" -PassThru
    $version = shellwave version
    if ($LASTEXITCODE -or $version -ne "ShellWave CLI $($module.Version)") { throw 'Version mismatch.' }
    "$version on $($PSVersionTable.PSVersion) via $env:SHELLWAVE_PS"
    # Check the distributed command table, bypassing the optimized version path.
    $help = shellwave help --all --json | ConvertFrom-Json
    if ($LASTEXITCODE -or $help.exitCode) { throw 'Packaged help failed.' }
    foreach ($verb in 'ask','compare','explain','review','commit-message','worktree','history','usage','context','prompt','team','tasks','analytics','setup','workspace','connect','policy') {
        if ($help.data.text -notmatch "shellwave $verb\b") { throw "Missing packaged command: $verb" }
    }
    $topic = shellwave help ask --json | ConvertFrom-Json
    if ($LASTEXITCODE -or $topic.data.text -notmatch '--text-only') { throw 'Packaged Ask help lacks text-only mode.' }
    foreach ($verb in 'policy','setup','analytics','tasks','workspace','connect') {
        $reply = shellwave $verb --json --what-if | ConvertFrom-Json
        if ($LASTEXITCODE -or $reply.schemaVersion -ne 1 -or $reply.command -ne $verb -or $reply.changed) {
            throw "Packaged contract failed for $verb."
        }
    }
    'Packaged assistant commands passed'
    $raw = shellwave export
    if ($LASTEXITCODE) { throw 'Export failed.' }
    $path = Join-Path $dir.FullName 'desired state.json'
    [IO.File]::WriteAllLines($path,[string[]]$raw)
    foreach ($cmd in 'doctor','status','stats','apply') {
        $flags = @('--json','--quiet','--provider','direct')
        if ($cmd -eq 'apply') { $flags += @('--what-if',$path) }
        $doc = shellwave $cmd @flags
        if ($LASTEXITCODE -or @($doc).Count -ne 1) { throw "Bad response for $cmd" }
        $result = ConvertFrom-Json -InputObject $doc
        if ($result.command -ne $cmd -or $result.exitCode -ne 0 -or $result.changed) { throw "Failed $cmd" }
        if ($cmd -eq 'doctor' -and $result.data.provider -ne 'direct') { throw 'Wrong provider.' }
        if ($cmd -eq 'status') {
            $inventory = & $module {
                Invoke-SwDirectProvider -Operation GetInstalled -Component ([pscustomobject]@{name='connect'}) -Context @{Options=@{WhatIf=$true}}
            }
            if ($inventory.exitCode -or $inventory.installed -ne ($result.data.components | Where-Object name -eq connect).installed) {
                throw 'Direct provider does not agree with status.'
            }
            'Direct GetInstalled passed'
        }
        "$cmd passed"
    }
    if (Test-Path "$env:APPDATA\ShellWave\cli\config.json") { throw 'Preview changed the configuration.' }
    $expanded = Join-Path $dir.FullName 'updater validation'
    & $module { param($Path,$Destination) Expand-SwCliRelease -Archive $Path -Destination $Destination } $zip $expanded
    if (!(Test-Path "$expanded\src\Entry.ps1")) { throw 'Release cannot self-update.' }
    foreach ($name in 'LICENSE','NOTICE') {
        $expectedHash = (Get-FileHash -LiteralPath "$PSScriptRoot\..\$name").Hash
        foreach ($copy in $root,$expanded) {
            if ((Get-FileHash -LiteralPath "$copy\$name").Hash -ne $expectedHash) {
                throw "Release changed $name."
            }
        }
    }
    'License and notice match the checkout'
    'Updater ZIP validation passed'
} finally {
    if ($module) { Remove-Module -ModuleInfo $module }
    foreach ($name in $old.Keys) { [Environment]::SetEnvironmentVariable($name,$old[$name]) }
    Remove-Item -LiteralPath $dir.FullName -Recurse -Force
}
