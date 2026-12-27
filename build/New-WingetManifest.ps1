# Write the three WinGet manifest files for a published, signed installer. Never submits anything.
[CmdletBinding(DefaultParameterSetName='Release')]
param(
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][uri]$InstallerUrl,
    [Parameter(ParameterSetName='Draft')][switch]$Draft,
    [Parameter(ParameterSetName='Release')][string]$Archive,
    [Parameter(ParameterSetName='Release')][string]$ArchiveSha256,
    [Parameter(ParameterSetName='Release')][string]$InstallerSha256,
    [Parameter(ParameterSetName='Release')][string]$PublisherThumbprint,
    [Parameter(ParameterSetName='Release')][string]$WixPath,
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$msi = (Get-Item -LiteralPath $Installer).FullName
if (!$InstallerUrl.IsAbsoluteUri -or $InstallerUrl.Scheme -ne 'https' -or $InstallerUrl.UserInfo -or
    $InstallerUrl.Query -or $InstallerUrl.Fragment -or $InstallerUrl.Segments[-1] -cne [IO.Path]::GetFileName($msi)) {
    throw 'Use the public HTTPS URL ending in the exact MSI filename, without credentials, query or fragment.'
}

if ($Draft) {
    if (!$OutputDirectory) { $OutputDirectory = Join-Path $root 'artifacts\winget-draft' }
    $digest = (Get-FileHash -LiteralPath $msi -Algorithm SHA256).Hash
} else {
    if (!$Archive -or !$ArchiveSha256 -or !$InstallerSha256 -or !$PublisherThumbprint) {
        throw 'Provide the signed archive, both approved SHA-256 digests and publisher thumbprint, or use -Draft for local validation.'
    }
    if (!$OutputDirectory) { $OutputDirectory = Join-Path $root 'artifacts\winget' }
    $null = & "$root\verification\Test-SignedRelease.ps1" -Archive $Archive -Installer $msi -WixPath $WixPath `
        -ArchiveSha256 $ArchiveSha256 -InstallerSha256 $InstallerSha256 -PublisherThumbprint $PublisherThumbprint
    $digest = $InstallerSha256.ToUpperInvariant()
}

. "$PSScriptRoot\InstallerPayload.ps1"
$version = (Import-PowerShellDataFile -LiteralPath "$root\ShellWave.psd1").ModuleVersion
$info = Get-SwReleaseIdentity -Msi $msi -Version $version
$common = "PackageIdentifier: ShellWave.CLI`nPackageVersion: $version"
$schema = '1.28.0'
$end = "ManifestVersion: $schema"
$header = '# yaml-language-server: $schema=https://aka.ms/winget-manifest.'
# Leave Scope out. Windows lists this per-user MSI under HKLM, so WinGet reads the installed copy as
# machine scope and would refuse to upgrade it to an installer marked "user".
$files = @{
    'ShellWave.CLI.yaml' = @"
${header}version.$schema.schema.json

$common
DefaultLocale: en-US
ManifestType: version
$end
"@
    'ShellWave.CLI.locale.en-US.yaml' = @"
${header}defaultLocale.$schema.schema.json

$common
PackageLocale: en-US
Publisher: $($info.Manufacturer)
PublisherUrl: https://shellwave.org/
PublisherSupportUrl: https://shellwave.org/support
PackageName: $($info.ProductName)
PackageUrl: https://github.com/ShellWaveOrg/ShellWave-CLI
License: Apache-2.0
LicenseUrl: https://github.com/ShellWaveOrg/ShellWave-CLI/blob/v$version/LICENSE
ShortDescription: Check coding agents, manage sessions and look after ShellWave from a Windows terminal.
Moniker: shellwave
Tags:
- agents
- cli
- powershell
- terminal
- tui
ReleaseNotesUrl: https://github.com/ShellWaveOrg/ShellWave-CLI/releases/tag/v$version
InstallationNotes: |-
  Open a new terminal window, then run: shellwave
  If execution policy blocks startup, ask your administrator to verify the publisher and applicable policy.
ManifestType: defaultLocale
$end
"@
    'ShellWave.CLI.installer.yaml' = @"
${header}installer.$schema.schema.json

$common
Platform:
- Windows.Desktop
MinimumOSVersion: 10.0.17763.0
InstallerType: wix
InstallModes:
- interactive
- silent
- silentWithProgress
UpgradeBehavior: install
Commands:
- shellwave
ProductCode: '$($info.ProductCode)'
AppsAndFeaturesEntries:
- ProductCode: '$($info.ProductCode)'
  UpgradeCode: '$($info.UpgradeCode)'
Installers:
- Architecture: x64
  InstallerUrl: $InstallerUrl
  InstallerSha256: $digest
ManifestType: installer
$end
"@
}
$folder = New-Item -ItemType Directory -Path (Join-Path $OutputDirectory $version) -Force
foreach ($name in $files.Keys) {
    $content = $files[$name]
    if ($Draft) { $content += "`n# DRAFT - for validation only. Do not submit." }
    [IO.File]::WriteAllText("$folder\$name",$content.Replace("`r",'') + "`n",[Text.UTF8Encoding]::new($false))
}
$folder
