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
if (!(Test-Path -LiteralPath $WixPath -PathType Leaf)) {
    throw "WiX 4.0.6 not found. Run: dotnet tool install wix --version 4.0.6 --tool-path .tools\wix"
}
if ("$(& $WixPath --version)" -notmatch '\A4\.0\.6(\+|\z)') { throw 'Use WiX 4.0.6.' }
if ($Archive) { $zip = (Get-Item -LiteralPath $Archive).FullName }
else { $zip = (& "$PSScriptRoot\New-Package.ps1" -OutputDirectory $OutputDirectory).FullName }
$expected = ([IO.File]::ReadAllText("$zip.sha256").Trim() -split '\s+')[0]
if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $expected) { throw 'Release ZIP does not match its sidecar.' }

function Invoke-Wix {
    param([string[]]$Arguments)
    $output = & $WixPath @Arguments 2>&1
    if ($LASTEXITCODE) { throw "WiX failed ($LASTEXITCODE).`n$($output -join "`n")" }
    if ("$output" -match ': warning ') { throw "WiX reported a warning.`n$($output -join "`n")" }
}

$work = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))
try {
    # Use the updater's own check, so the installer only accepts what self-update would.
    . "$root\src\State.ps1"
    $stage = Join-Path $work.FullName 'stage'
    Expand-SwCliRelease -Archive $zip -Destination $stage
    $version = (Import-PowerShellDataFile -LiteralPath "$stage\ShellWave.psd1").ModuleVersion
    if ($version -notmatch '\A\d{1,3}\.\d{1,3}\.\d{1,5}\z') { throw 'Windows Installer needs a three-part version.' }

    $ids = @{}
    foreach ($group in @{ include='root'; folder=$stage },@{ include='source'; folder="$stage\src" }) {
        $lines = foreach ($file in Get-ChildItem -LiteralPath $group.folder -File | Sort-Object Name) {
            $id = "$($group.include)_$($file.Name -replace '[^A-Za-z0-9_.]','_')"
            $ids[$id] = $file.FullName
            '<File Id="{0}" Source="{1}"/>' -f $id,[Security.SecurityElement]::Escape($file.FullName)
        }
        [IO.File]::WriteAllText("$work\$($group.include).wxi","<Include xmlns=`"http://wixtoolset.org/schemas/v4/wxs`">`n$($lines -join "`n")`n</Include>")
    }

    $built = Join-Path $work.FullName "ShellWave.CLI-$version-x64.msi"
    Invoke-Wix @('build',"$root\packaging\ShellWave.CLI.wxs",'-arch','x64','-d',"Version=$version",'-d',"RootFiles=$work\root.wxi",
        '-d',"SourceFiles=$work\source.wxi",'-intermediateFolder',"$work\obj",'-pdbtype','none','-o',$built)
    # Expected here: ICE40 (always rewrite script files), ICE61 (replace a rebuild of the same version)
    # and ICE91 (every file belongs to one user). Any other warning fails the build.
    Invoke-Wix @('msi','validate',$built,'-sice','ICE40','-sice','ICE61','-sice','ICE91')

    # Read the finished installer back and compare every file with the release ZIP.
    Invoke-Wix @('msi','decompile',$built,'-x',"$work\check",'-o',"$work\check.wxs")
    $packed = @(Get-ChildItem -LiteralPath "$work\check\File" -File)
    if ($packed.Count -ne $ids.Count) { throw "The installer has $($packed.Count) files. The ZIP has $($ids.Count)." }
    foreach ($file in $packed) {
        if (!$ids.ContainsKey($file.Name) -or
            (Get-FileHash -LiteralPath $file.FullName).Hash -ne (Get-FileHash -LiteralPath $ids[$file.Name]).Hash) {
            throw "The installer changed $($file.Name)."
        }
    }

    $directory = New-Item -ItemType Directory -Path $OutputDirectory -Force
    $msi = Join-Path $directory.FullName (Split-Path $built -Leaf)
    Copy-Item -LiteralPath $built -Destination $msi -Force
    $hash = (Get-FileHash -LiteralPath $msi -Algorithm SHA256).Hash
    "$hash  $(Split-Path $msi -Leaf)" | Set-Content -LiteralPath "$msi.sha256" -Encoding Ascii
    Get-Item -LiteralPath $msi
} finally {
    Remove-Item -LiteralPath $work.FullName -Recurse -Force
}
