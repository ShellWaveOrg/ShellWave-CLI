# Write the three WinGet manifest files for a published, signed installer. Never submits anything.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][uri]$InstallerUrl,
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (!$OutputDirectory) { $OutputDirectory = Join-Path $root 'artifacts\winget' }
$msi = (Get-Item -LiteralPath $Installer).FullName
if ($InstallerUrl.Scheme -ne 'https' -or $InstallerUrl.UserInfo -or $InstallerUrl.Query) { throw 'Use the public HTTPS release URL.' }

function Get-MsiProperty {
    param([string]$Path, [string[]]$Name)
    $com = New-Object -ComObject WindowsInstaller.Installer
    $invoke = { param($Target,$Member,$Kind,$Values) $Target.GetType().InvokeMember($Member,$Kind,$null,$Target,$Values) }
    $database = & $invoke $com 'OpenDatabase' 'InvokeMethod' @($Path,0)
    $result = @{}
    foreach ($item in $Name) {
        $view = & $invoke $database 'OpenView' 'InvokeMethod' @("SELECT ``Value`` FROM ``Property`` WHERE ``Property``='$item'")
        $null = & $invoke $view 'Execute' 'InvokeMethod' $null
        $record = & $invoke $view 'Fetch' 'InvokeMethod' $null
        if (!$record) { throw "The installer has no $item." }
        $result[$item] = & $invoke $record 'StringData' 'GetProperty' @(1)
        $null = & $invoke $view 'Close' 'InvokeMethod' $null
        foreach ($object in $record,$view) { $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($object) }
    }
    foreach ($object in $database,$com) { $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($object) }
    $result
}

$info = Get-MsiProperty -Path $msi -Name ProductName,ProductVersion,ProductCode,UpgradeCode,Manufacturer
if ($info.ProductName -ne 'ShellWave CLI') { throw 'Use the ShellWave CLI installer.' }
$version = $info.ProductVersion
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
  If Windows says that running scripts is disabled, allow local scripts for your account first:
  Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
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
  InstallerSha256: $((Get-FileHash -LiteralPath $msi -Algorithm SHA256).Hash)
ManifestType: installer
$end
"@
}
$folder = New-Item -ItemType Directory -Path (Join-Path $OutputDirectory $version) -Force
foreach ($name in $files.Keys) {
    [IO.File]::WriteAllText("$folder\$name",$files[$name].Replace("`r",'') + "`n",[Text.UTF8Encoding]::new($false))
}
$folder
