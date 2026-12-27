# Preview three dashboard frames with synthetic data. No live discovery or agent calls.
[CmdletBinding()]
param([ValidateSet('Home','Choose','Access','All')][string]$Step='All')
$ErrorActionPreference = 'Stop'
foreach ($part in 'Setup','Tui','Render','Theme','Cards','Screen') {
    . "$PSScriptRoot/../src/$part.ps1"
}
$caps = Get-SwCapabilities -Options @{}
$width = [math]::Max(80,[math]::Min(110,$caps.width))
$ctx = @{ Config=@{}; Options=@{}; Capabilities=$caps }
$state = New-SwTuiState $ctx
$state.Version = (Import-PowerShellDataFile "$PSScriptRoot/../ShellWave.psd1").ModuleVersion
$state.Project = 'C:\work\shop'
$state.Request = ''
$state.Agents = @(foreach ($name in 'claude','codex','grok','opencode','hermes','goose') {
    @{ agent=$name; installed=($name -eq 'codex') }
})
$state.Components = @(@{name='desktop';installed=$false},@{name='connect';installed=$false})
$state.SessionsReady = $true
$state.Index = 1
foreach ($frame in 'Home','Choose','Access') {
    if ($frame -eq 'Choose') { Update-SwTuiKey $state @{Key='W';KeyChar='w'} }
    if ($frame -eq 'Access') { Update-SwTuiKey $state @{Key='Enter';KeyChar=[char]13} }
    if ($Step -eq 'All' -or $Step -eq $frame) {
        Format-SwTuiFrame $state $ctx $width 24
    }
}
