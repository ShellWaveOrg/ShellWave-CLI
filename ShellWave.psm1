# Explicit list so an unrelated file dropped in src is never executed.
. "$PSScriptRoot\src\Release.ps1"
foreach ($part in Get-SwRuntimePart) {
    . "$PSScriptRoot\src\$part.ps1"
}
Export-ModuleMember -Function Invoke-SwCli, Invoke-SwCommand
