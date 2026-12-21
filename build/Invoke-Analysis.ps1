$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Import-Module PSScriptAnalyzer -RequiredVersion 1.24.0
$settings = Import-PowerShellDataFile "$root\PSScriptAnalyzerSettings.psd1"
$profiles = @(Get-ChildItem "$root\.tools\profiles" -Filter '*.json' -File)
$targets = foreach ($version in '5.1','7.4') {
    $match = @($profiles | Where-Object { $_.BaseName -match "[-_]$([regex]::Escape($version))(\.|_|$)" })
    if ($match.Count -ne 1) { throw "Expected one $version profile. Run verification/New-CompatibilityProfile.ps1 with pwsh 7.4." }
    $match[0].FullName
}
$settings.Rules.PSUseCompatibleCommands.TargetProfiles = [string[]]$targets
$targets
$files = @(Get-ChildItem $root -File -Filter '*.ps*1')
foreach ($folder in 'src','tests','build','verification','packaging') {
    $files += @(Get-ChildItem "$root\$folder" -File -Recurse -Filter '*.ps*1')
}
# Load the large compatibility profiles once, excluding downloaded modules and artifacts.
$stage = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))
try {
    foreach ($file in $files) {
        $bytes = [IO.File]::ReadAllBytes($file.FullName)
        if ([BitConverter]::ToString($bytes,0,3) -ne 'EF-BB-BF') { throw "Missing UTF-8 BOM on $file" }
        $null = [Text.UTF8Encoding]::new($true,$true).GetString($bytes)
        $group = 'scripts'
        if ($file.Name -like '*.Tests.ps1') { $group = 'pester' }
        $path = Join-Path "$stage\$group" $file.FullName.Substring($root.Length + 1)
        $null = New-Item -ItemType Directory -Path (Split-Path $path) -Force
        Copy-Item -LiteralPath $file.FullName -Destination $path
    }
    $issues = @(Invoke-ScriptAnalyzer -Path "$stage\scripts" -Recurse -Settings $settings)
    # Both runners load Pester 5 instead of the inbox Pester DSL.
    $settings.Rules.PSUseCompatibleCommands.IgnoreCommands = @('Describe','Context','It','BeforeAll','BeforeEach','AfterEach','AfterAll','Should','Mock','InModuleScope','BeforeDiscovery','Invoke-Pester','New-MockObject','Set-ItResult')
    $issues += @(Invoke-ScriptAnalyzer -Path "$stage\pester" -Recurse -Settings $settings)
} finally {
    Remove-Item -LiteralPath $stage.FullName -Recurse -Force
}
if ($issues) {
    $issues | Format-Table ScriptName,Line,RuleName,Message -Wrap
    throw "Analyzer reported $(@($issues).Count) findings."
}
"Analyzed $($files.Count) files."
