function Invoke-SwHistory {
    param([hashtable]$Context)
    $null = $Context
    throw '3: This command is not ready yet.'
}

function Format-SwHistorySummary {
    param($Result,$Capabilities)
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
}

function Invoke-SwUsage {
    param([hashtable]$Context)
    $null = $Context
    throw '3: This command is not ready yet.'
}

function Format-SwUsageSummary {
    param($Result,$Capabilities)
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
}

function Add-SwRunRecord {
    param([string]$Command,$Outcome,[string]$Directory)
    $null = $Command,$Outcome,$Directory
}
