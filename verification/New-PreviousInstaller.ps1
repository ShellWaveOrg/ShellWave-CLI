# Build a fake older version from a release ZIP, only for testing upgrades. Never publish it.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Archive,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$WixPath
)

$ErrorActionPreference = 'Stop'
$directory = New-Item -ItemType Directory -Path $OutputDirectory -Force
$work = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))
try {
    Expand-Archive -LiteralPath $Archive -DestinationPath $work.FullName
    $manifest = Join-Path $work.FullName 'ShellWave.psd1'
    $text = [IO.File]::ReadAllText($manifest) -replace "(ModuleVersion = )'[^']+'","`$1'0.0.1'"
    [IO.File]::WriteAllText($manifest,$text,[Text.UTF8Encoding]::new($true))
    [IO.File]::WriteAllText("$work\src\Dropped.ps1",'# a script the release no longer has')
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = Join-Path $directory.FullName 'ShellWave.CLI-0.0.1-x64.zip'
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip }
    [IO.Compression.ZipFile]::CreateFromDirectory($work.FullName,$zip)
    "$((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash)  test" | Set-Content -LiteralPath "$zip.sha256" -Encoding Ascii
    & "$PSScriptRoot\..\build\New-Installer.ps1" -Archive $zip -OutputDirectory $directory.FullName -WixPath $WixPath
} finally {
    Remove-Item -LiteralPath $work.FullName -Recurse -Force
}
