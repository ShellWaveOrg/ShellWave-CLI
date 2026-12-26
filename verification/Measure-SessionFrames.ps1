# Measure just the renderer. No terminal, agent, registry or account is used.
[CmdletBinding()]
param([ValidateRange(1,100)][int]$Samples = 5)
$ErrorActionPreference = 'Stop'
Import-Module "$PSScriptRoot\..\ShellWave.psd1" -Force
& (Get-Module ShellWave) {
    param($Samples)
    $ctx = @{ Options=@{}; Config=@{provider='auto'}; Capabilities=[pscustomobject]@{
        vt=$false; glyphs='ascii'; colorDepth='none'; width=80; height=24; interactive=$true
    } }
    $state = New-SwTuiState $ctx
    $state.Request = ''
    $state.SessionsReady = $true
    foreach ($n in 10,100,500) {
        $state.Sessions = @(foreach ($i in 1..$n) {
            @{id=('{0:x12}' -f $i); agent='codex'; backend='herdr'; state='stopped'; cwd="C:\dev\project$i"}
        })
        $state.Index = $n - 1
        foreach ($tab in 0,6) {
            $state.Tab = $tab
            $null = Format-SwTuiFrame $state $ctx 80 24
            $times = @(foreach ($i in 1..$Samples) {
                (Measure-Command { $null = Format-SwTuiFrame $state $ctx 80 24 }).TotalMilliseconds
            })
            [pscustomobject]@{ Page=$state.Tabs[$tab]; Sessions=$n; Samples=$Samples
                MeanMs=[math]::Round(($times | Measure-Object -Average).Average,1) }
        }
    }
} $Samples
