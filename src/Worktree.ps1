function Invoke-SwWorktree {
    param([hashtable]$Context)
    $null = $Context
    throw '3: This command is not ready yet.'
}

function Format-SwWorktreeSummary {
    param($Result,$Capabilities)
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
}
