[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -ne 7 -or $PSVersionTable.PSVersion.Minor -ne 4) {
    throw 'Run this script under PowerShell 7.4 on Windows.'
}
$analyzer = Import-Module PSScriptAnalyzer -PassThru
$profiles = Join-Path $PSScriptRoot '..\.tools\profiles'
$null = New-Item -Path $profiles -ItemType Directory -Force
Copy-Item -Path "$($analyzer.ModuleBase)\compatibility_profiles\win-48_*_5.1.*.json" -Destination $profiles
Import-Module "$($analyzer.ModuleBase)\PSv7\Microsoft.PowerShell.CrossCompatibility.dll"
# Include inbox modules only. The collector imports modules while inspecting them.
$original = $env:PSModulePath
try {
    $env:PSModulePath = "$PSHOME\Modules;$env:SystemRoot\System32\WindowsPowerShell\v1.0\Modules"
    New-PSCompatibilityProfile -OutFile "$profiles\windows_7.4.0.json" -PlatformId 'windows_7.4.0'
} finally {
    $env:PSModulePath = $original
}
Get-ChildItem -Path $profiles -Filter '*.json' | Select-Object Name, Length
