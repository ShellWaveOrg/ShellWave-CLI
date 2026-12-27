# Build the unsigned per-user Windows installer from a release ZIP. Never signs, installs or publishes.
[CmdletBinding()]
param(
    [string]$Archive,
    [string]$OutputDirectory,
    [string]$WixPath
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (!$OutputDirectory) { $OutputDirectory = Join-Path $root 'artifacts' }
if (!$WixPath) { $WixPath = Join-Path $root '.tools\wix\wix.exe' }
. "$PSScriptRoot\InstallerPayload.ps1"
Assert-SwWixVersion -WixPath $WixPath
if ($Archive) { $zip = (Get-Item -LiteralPath $Archive).FullName }
else { $zip = (& "$PSScriptRoot\New-Package.ps1" -OutputDirectory $OutputDirectory).FullName }
$expected = ([IO.File]::ReadAllText("$zip.sha256").Trim() -split '\s+')[0]
if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $expected) { throw 'Release ZIP does not match its sidecar.' }

$work = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))
try {
    # Use the updater's own check, so the installer only accepts what self-update would.
    . "$root\src\State.ps1"
    $stage = Join-Path $work.FullName 'stage'
    Expand-SwCliRelease -Archive $zip -Destination $stage
    $version = (Import-PowerShellDataFile -LiteralPath "$stage\ShellWave.psd1").ModuleVersion
    if ($version -notmatch '\A\d{1,3}\.\d{1,3}\.\d{1,5}\z') { throw 'Windows Installer needs a three-part version.' }

    foreach ($group in @{ include='root'; folder=$stage },@{ include='source'; folder="$stage\src" }) {
        $lines = foreach ($file in Get-ChildItem -LiteralPath $group.folder -File | Sort-Object Name) {
            $id = "$($group.include)_$($file.Name -replace '[^A-Za-z0-9_.]','_')"
            '<File Id="{0}" Source="{1}"/>' -f $id,[Security.SecurityElement]::Escape($file.FullName)
        }
        [IO.File]::WriteAllText("$work\$($group.include).wxi","<Include xmlns=`"http://wixtoolset.org/schemas/v4/wxs`">`n$($lines -join "`n")`n</Include>")
    }

    $built = Join-Path $work.FullName "ShellWave.CLI-$version-x64.msi"
    Invoke-SwWix -WixPath $WixPath -Arguments @('build',"$root\packaging\ShellWave.CLI.wxs",'-arch','x64','-d',"Version=$version",'-d',"RootFiles=$work\root.wxi",
        '-d',"SourceFiles=$work\source.wxi",'-intermediateFolder',"$work\obj",'-pdbtype','none','-o',$built)
    # Expected here: ICE40 (always rewrite script files), ICE61 (replace a rebuild of the same version)
    # and ICE91 (every file belongs to one user). Any other warning fails the build.
    Invoke-SwWix -WixPath $WixPath -Arguments @('msi','validate',$built,'-sice','ICE40','-sice','ICE61','-sice','ICE91')

    Assert-SwInstallerPayload -Installer $built -Stage $stage -WixPath $WixPath -Work $work.FullName

    $directory = New-Item -ItemType Directory -Path $OutputDirectory -Force
    $msi = Join-Path $directory.FullName (Split-Path $built -Leaf)
    Copy-Item -LiteralPath $built -Destination $msi -Force
    $hash = (Get-FileHash -LiteralPath $msi -Algorithm SHA256).Hash
    "$hash  $(Split-Path $msi -Leaf)" | Set-Content -LiteralPath "$msi.sha256" -Encoding Ascii
    Get-Item -LiteralPath $msi
} finally {
    Remove-Item -LiteralPath $work.FullName -Recurse -Force
}
