# Preview four dashboard frames with synthetic data. No live discovery or agent calls.
[CmdletBinding()]
param([ValidateSet('Home','Choose','Access','Teams','All')][string]$Step='All')
$ErrorActionPreference = 'Stop'
foreach ($part in 'Setup','Tui','Render','Theme','Cards','Screen','Teams') {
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
foreach ($frame in 'Home','Choose','Access','Teams') {
    if ($frame -eq 'Choose') { Update-SwTuiKey $state @{Key='W';KeyChar='w'} }
    if ($frame -eq 'Access') { Update-SwTuiKey $state @{Key='Enter';KeyChar=[char]13} }
    if ($frame -eq 'Teams') {
        $state.Setup = $null
        Update-SwTuiKey $state @{Key='T';KeyChar='t'}
        $state.TeamView.Activity = @{running=2;teams=@(
            @{id='2d9c820314ad';status='running';tasks=@(
                @{id='tests';agent='codex';status='answered'}
                @{id='review';agent='claude';status='running'}
                @{id='summary';agent='codex';status='waiting'}
            )}
            @{id='8f402eb9dd1a';status='running';tasks=@(
                @{id='docs';agent='opencode';status='running'}
            )}
        )}
    }
    if ($Step -eq 'All' -or $Step -eq $frame) {
        Format-SwTuiFrame $state $ctx $width 24
    }
}
