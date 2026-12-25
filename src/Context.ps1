function Invoke-SwContext {
    param([hashtable]$Context)
    $null = $Context
    throw '3: This command is not ready yet.'
}

function Format-SwContextSummary {
    param($Result,$Capabilities)
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
}
