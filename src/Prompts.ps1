function Invoke-SwPrompt {
    param([hashtable]$Context)
    $null = $Context
    throw '3: This command is not ready yet.'
}

function Format-SwPromptSummary {
    param($Result,$Capabilities)
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
}

function Resolve-SwPromptText {
    param([string]$Name,[AllowEmptyString()][string]$Argument)
    $null = $Name,$Argument
    throw '2: No saved prompt has that name. Run shellwave prompt list.'
}
