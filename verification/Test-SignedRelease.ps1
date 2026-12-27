# Publication gate for externally signed artifacts. Never imports a candidate module.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Archive,
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][ValidatePattern('\A[A-Fa-f0-9]{40}\z')][string]$PublisherThumbprint,
    [Parameter(Mandatory)][ValidatePattern('\A[A-Fa-f0-9]{64}\z')][string]$ArchiveSha256,
    [Parameter(Mandatory)][ValidatePattern('\A[A-Fa-f0-9]{64}\z')][string]$InstallerSha256,
    [string]$WixPath
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
. "$root\build\InstallerPayload.ps1"
if (!$WixPath) { $WixPath = Join-Path $root '.tools\wix\wix.exe' }
. "$root\src\State.ps1"
. "$root\src\Enterprise.ps1"
. "$root\src\Release.ps1"
$zip = (Get-Item -LiteralPath $Archive).FullName
$msi = (Get-Item -LiteralPath $Installer).FullName
$version = (Import-PowerShellDataFile -LiteralPath "$root\ShellWave.psd1").ModuleVersion
if ([IO.Path]::GetFileName($msi) -cne "ShellWave.CLI-$version-x64.msi" -or
    [IO.Path]::GetFileName($zip) -cne "ShellWave.CLI-$version-x64.zip") { throw 'Artifact names must match the release version.' }
if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $ArchiveSha256 -or
    (Get-FileHash -LiteralPath $msi -Algorithm SHA256).Hash -ne $InstallerSha256) { throw 'Release digest mismatch.' }
$signature = Get-AuthenticodeSignature -LiteralPath $msi
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $PublisherThumbprint) {
    throw 'MSI publisher verification failed.'
}
if (!$signature.TimeStamperCertificate) { throw 'Missing MSI signature timestamp.' }
Assert-SwWixVersion -WixPath $WixPath
$null = Get-SwReleaseIdentity -Msi $msi -Version $version
$work = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
$folder = Join-Path $work 'stage'
try {
    Expand-SwCliRelease -Archive $zip -Destination $folder
    $expected = @('Entry','Release') + @(Get-SwRuntimePart)
    $actual = @(Get-ChildItem -LiteralPath "$folder\src" -File -Force | ForEach-Object Name)
    if (Compare-Object -ReferenceObject @($expected | ForEach-Object { "$_.ps1" }) -DifferenceObject $actual -CaseSensitive) {
        throw 'Unexpected module payload.'
    }
    Assert-SwReleaseSigner -Directory $folder -Thumbprint $PublisherThumbprint
    foreach ($name in @('install.ps1','ShellWave.psm1','ShellWave.psd1') + @($actual | ForEach-Object { "src\$_" })) {
        Assert-SwSignedSource -Reference "$root\$name" -Candidate "$folder\$name"
    }
    if ((Import-PowerShellDataFile -LiteralPath "$folder\ShellWave.psd1").ModuleVersion -ne $version) { throw 'ZIP version mismatch.' }
    foreach ($name in 'shellwave.cmd','LICENSE','NOTICE') {
        if ((Get-FileHash -LiteralPath "$folder\$name").Hash -ne (Get-FileHash -LiteralPath "$root\$name").Hash) {
            throw "Unexpected $name."
        }
    }
    Assert-SwInstallerPayload -Installer $msi -Stage $folder -WixPath $WixPath -Work $work
    "Verified $version ZIP and MSI publisher, timestamps, release digests, reviewed source and matching payloads."
} finally {
    if ([IO.Directory]::Exists($work)) { [IO.Directory]::Delete($work,$true) }
}
