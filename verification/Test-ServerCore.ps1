# Host-side runner. Mount only the release, test script and pinned PowerShell files.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Archive,
    [string]$PowerShellArchive,
    [ValidateSet('ltsc2019','ltsc2022','ltsc2025')][string]$ImageTag='ltsc2025'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (!$PowerShellArchive) { $PowerShellArchive = Join-Path $root '.tools\pwsh.zip' }
$zip = (Get-Item -LiteralPath $Archive).FullName
$expected = ([IO.File]::ReadAllText("$zip.sha256").Trim() -split '\s+')[0]
if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $expected) {
    throw 'Release ZIP does not match its sidecar.'
}
$pwshHash = '5F89F51860A1A3B07937945663AFD7CBD44387361FF9985F5758939CB9BD6359'
if ((Get-FileHash -LiteralPath $PowerShellArchive -Algorithm SHA256).Hash -ne $pwshHash) {
    throw 'Expected the pinned PowerShell 7.4.22 Windows x64 archive.'
}
if (!(Get-Command docker.exe -ErrorAction SilentlyContinue)) { throw 'Docker CLI required.' }
try {
    $ErrorActionPreference = 'Continue'
    $engine = docker.exe info --format '{{.OSType}}' 2>$null
    $code = $LASTEXITCODE
} finally {
    $ErrorActionPreference = 'Stop'
}
if ($code -ne 0) { throw 'Docker engine unavailable. Select a running local Windows container engine.' }
if ($engine -ne 'windows') { throw "Expected a Windows container engine, got $engine." }

$stage = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))
try {
    Expand-Archive -LiteralPath $zip -DestinationPath "$stage\cli"
    Expand-Archive -LiteralPath $PowerShellArchive -DestinationPath "$stage\pwsh"
    Copy-Item -LiteralPath "$root\tests\ServerCore.ps1","$root\tests\Headless.ps1" -Destination $stage.FullName
    $mount = "type=bind,source=$($stage.FullName),target=C:\quality,readonly"
    foreach ($edition in '5.1','7.4') {
        $exe = if ($edition -eq '5.1') { 'powershell.exe' } else { 'C:\quality\pwsh\pwsh.exe' }
        docker.exe run --rm --mount $mount "mcr.microsoft.com/windows/servercore:$ImageTag" $exe -NoProfile -NonInteractive -File C:\quality\ServerCore.ps1 -Root C:\quality\cli -ExpectedEdition $edition
        if ($LASTEXITCODE -ne 0) { throw "Server Core smoke failed under PowerShell $edition (exit $LASTEXITCODE)." }
    }
} finally {
    Remove-Item -LiteralPath $stage.FullName -Recurse -Force
}
