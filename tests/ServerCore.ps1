# Run in a fresh Server Core container against the unpacked release.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][ValidateSet('5.1','7.4')][string]$ExpectedEdition
)

$ErrorActionPreference = 'Stop'
$kind = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').InstallationType
if ($kind -ne 'Server Core') { throw "Expected Server Core, got $kind" }
$version = $PSVersionTable.PSVersion
$edition = if ($ExpectedEdition -eq '5.1') { 'Desktop' } else { 'Core' }
if ("$($version.Major).$($version.Minor)" -ne $ExpectedEdition -or $PSVersionTable.PSEdition -ne $edition) {
    throw "Expected PowerShell $ExpectedEdition ($edition), got $version ($($PSVersionTable.PSEdition))"
}

$original = @{}
foreach ($key in 'APPDATA','LOCALAPPDATA','PROGRAMDATA','SHELLWAVE_PS','SHELLWAVE_PROVIDER') {
    $original[$key] = [Environment]::GetEnvironmentVariable($key)
}
$scratch = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))
try {
    $env:APPDATA = $env:LOCALAPPDATA = $env:PROGRAMDATA = $scratch.FullName
    $env:SHELLWAVE_PS = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    $env:SHELLWAVE_PROVIDER = 'auto'
    $entry = [pscustomobject]@{
        name = 'connect'
        state = 'present'
        version = '1.0.0'
        url = 'https://example.invalid/connect.msi'
        sha256 = '0' * 64
    }
    $manifest = Join-Path $scratch.FullName 'desired.json'
    @{schemaVersion=1; components=@($entry)} | ConvertTo-Json -Depth 4 |
        Set-Content -LiteralPath $manifest -Encoding UTF8
    foreach ($command in 'doctor','status','apply') {
        $options = @('--json')
        if ($command -eq 'apply') { $options += @($manifest,'--what-if') }
        # Windows PowerShell may surface native progress on its error stream.
        try {
            $ErrorActionPreference = 'Continue'
            $output = & "$Root\shellwave.cmd" $command @options
            $code = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = 'Stop'
        }
        $result = ($output -join [Environment]::NewLine) | ConvertFrom-Json
        if ($code -ne 0 -or $result.exitCode -ne 0 -or $result.command -ne $command -or $result.changed -ne $false) {
            throw "$command failed ($code) $output"
        }
        if ($command -eq 'doctor') {
            $check = @($result.data.checks | Where-Object name -eq 'PowerShell')
            if ($check.Count -ne 1 -or $check[0].state -ne 'ok' -or $check[0].detail -cne $version.ToString()) {
                throw "Expected doctor to report PowerShell $version, got $($check.detail)"
            }
            if ($result.data.provider -ne 'direct') { throw 'Expected automatic direct selection' }
        }
        if ($command -eq 'status') {
            $items = $result.data.components
            if ($items.Count -ne 2 -or 'desktop' -notin $items.name -or 'connect' -notin $items.name) {
                throw 'Missing component status'
            }
            $connect = $items | Where-Object name -eq 'connect'
            if ($connect.installed -ne $false) { throw 'Expected a clean container without Connect' }
        }
        if ($command -eq 'apply') {
            $plan = $result.data.operations
            if ($plan.Count -ne 1 -or $plan[0].name -ne 'connect' -or $plan[0].action -ne 'install' -or
                $plan[0].exitCode -ne 0 -or $plan[0].changed -ne $false) {
                throw "Expected a non-mutating Connect install plan, got $output"
            }
        }
        "PowerShell $version $command passed"
    }

    & "$PSScriptRoot\Headless.ps1" -Root $Root -Directory $scratch.FullName
    $module = Import-Module "$Root\ShellWave.psd1" -PassThru
    foreach ($operation in 'Find','Install','GetInstalled') {
        $reply = & $module {
            param($Action, $Component)
            Invoke-SwDirectProvider -Operation $Action -Component $Component -Context @{Options=@{WhatIf=$true}}
        } $operation $entry
        if ($reply.exitCode -ne 0 -or $reply.changed -ne $false -or
            $reply.installed -isnot [bool] -or $reply.installed -ne $connect.installed) {
            throw "Direct $operation failed or disagrees with status"
        }
        if ($operation -eq 'Find' -and $reply.version -ne $entry.version) { throw 'Incorrect direct version' }
        if ($operation -eq 'Install' -and $reply.message -notlike 'Would install connect*') {
            throw 'Expected direct Install preview'
        }
        "PowerShell $version Direct $operation passed"
    }
} finally {
    foreach ($key in $original.Keys) { [Environment]::SetEnvironmentVariable($key, $original[$key]) }
    Remove-Item -LiteralPath $scratch.FullName -Recurse -Force
}
