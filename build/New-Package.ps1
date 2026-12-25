[CmdletBinding()]
param([string]$OutputDirectory)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (!$OutputDirectory) { $OutputDirectory = Join-Path $root 'artifacts' }
$version = (Import-PowerShellDataFile "$root\ShellWave.psd1").ModuleVersion
$directory = New-Item -ItemType Directory -Path $OutputDirectory -Force
$archive = Join-Path $directory.FullName "ShellWave.CLI-$version-x64.zip"
$stage = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))
try {
    foreach ($name in 'shellwave.cmd','install.ps1','ShellWave.psm1','ShellWave.psd1','LICENSE','NOTICE') {
        Copy-Item -LiteralPath "$root\$name" -Destination $stage.FullName
    }
    $source = New-Item -ItemType Directory "$stage\src"
    # Only distribute reviewed runtime files, never local experiments in src.
    . "$root\src\Release.ps1"
    foreach ($part in (@('Entry','Release') + @(Get-SwRuntimePart))) {
        Copy-Item -LiteralPath "$root\src\$part.ps1" -Destination $source.FullName
    }
    if (!(Test-SwReleaseModule -Directory $stage.FullName)) { throw 'Staged CLI module failed to load.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = "$stage.zip"
    [IO.Compression.ZipFile]::CreateFromDirectory($stage.FullName,$zip)
    Copy-Item -LiteralPath $zip -Destination $archive -Force
    $hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash
    "$hash  $(Split-Path $archive -Leaf)" | Set-Content -LiteralPath "$archive.sha256" -Encoding Ascii
    Get-Item -LiteralPath $archive
} finally {
    if ($zip -and (Test-Path -LiteralPath $zip)) { Remove-Item -LiteralPath $zip }
    Remove-Item -LiteralPath $stage.FullName -Recurse -Force
}
