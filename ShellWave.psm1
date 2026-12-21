# Explicit list so an unrelated file dropped in src is never executed.
foreach ($part in 'Arguments','Render','Theme','State','Inspect','Manifest','Direct','Winget','Packages','Agent','Herdr','Sessions','Screen','Tui','Core') {
    . "$PSScriptRoot\src\$part.ps1"
}
Export-ModuleMember -Function Invoke-SwCli, Invoke-SwCommand
