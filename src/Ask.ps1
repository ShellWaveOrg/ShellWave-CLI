# shellwave ask sends one question to an installed agent and prints the answer.
function Get-SwRunTimeout {
    param([hashtable]$Options)
    if ($Options.Timeout) { return [int]$Options.Timeout }
    return 300
}

function Write-SwRunNotice {
    param([hashtable]$Context,[string]$Message)
    # JSON callers read one document, so they get no progress text.
    if ($Context.Progress -and !$Context.Options.Json) { & $Context.Progress $Message -1 }
}

function Get-SwAskPrompt {
    param([hashtable]$Context)
    # Combine the question, a saved prompt, a file and piped input into one prompt.
    $options = $Context.Options
    $text = ($Context.Operands -join ' ').Trim()
    if ($options.Prompt) {
        $directory = Get-SwSessionDirectory $options.Cwd $Context.StartDirectory
        $text = Resolve-SwPromptText -Name $options.Prompt -Argument $text -Directory $directory
    }
    $file = ''
    if ($options.File) { $file = Read-SwTextFile -Path $options.File -Base $Context.StartDirectory }
    $piped = (Read-SwPipedText -Context $Context).Trim()
    if (!$text) {
        if (!$piped) { throw "2: Add a question, for example shellwave $($Context.Command) ""What does this project do?""" }
        $text = $piped
        $piped = ''
    }
    $text = Join-SwPrompt -Instruction $text -Material $file -Name file
    return Join-SwPrompt -Instruction $text -Material $piped -Name input
}

function Get-SwChangeMark {
    param([string]$Directory)
    # Compare before and after an edit. Two marks differ when any tracked or new file changed.
    # Status compares the work tree, which would run a filter the repository defines.
    $words = @(Get-SwGitFilterOverride -Root $Directory) + @('status','--porcelain','-z','--untracked-files=all')
    $status = Invoke-SwGit -Arguments $words -Directory $Directory
    if ($status.exitCode -ne 0 -or $status.overflow) { throw '3: Cannot read the Git status of this folder.' }
    $files = @{}
    $root = Get-SwGitRoot -Directory $Directory
    $entries = $status.stdout.Split([char]0)
    for ($i = 0; $i -lt $entries.Count; $i++) {
        if ($entries[$i].Length -lt 4) { continue }
        $path = $entries[$i].Substring(3)
        # A rename lists the old name next.
        if ($entries[$i][0] -in 'R','C') { $i++ }
        $stamp = ''
        $item = [IO.FileInfo]::new([IO.Path]::Combine($root,$path.Replace('/','\')))
        if ($item.Exists) { $stamp = "$($item.Length) $($item.LastWriteTimeUtc.Ticks)" }
        $files[$path] = "$($entries[$i].Substring(0,2)) $stamp"
    }
    return $files
}

function Compare-SwChangeMark {
    param([hashtable]$Before,[hashtable]$After)
    @(@($Before.Keys) + @($After.Keys) | Select-Object -Unique | Where-Object { $Before[$_] -ne $After[$_] } | Sort-Object)
}

function Invoke-SwAsk {
    param([hashtable]$Context)
    $options = $Context.Options
    $agent = Select-SwRunAgent -Agent $options.Agent
    $directory = Get-SwSessionDirectory $options.Cwd $Context.StartDirectory
    $access = if ($options.Edit) { 'edit' } else { 'read' }
    # Git makes every edit reviewable and reversible.
    if ($options.Edit) {
        $top = Get-SwGitRoot -Directory $directory
        # Some people keep settings in a repository at their home folder. That is not a project.
        if (!$top -or $top -eq [Environment]::GetFolderPath('UserProfile')) {
            throw '2: --edit needs a project in a Git repository, so you can review and undo the changes.'
        }
    }
    if ($options.WhatIf) {
        $verb = if ($options.Edit) { 'and let it edit files' } else { 'with read-only tools' }
        return New-SwResult ask 0 "Would ask $($agent.label) $verb. Nothing was sent." @{agent=$agent.agent;status='planned';text='';access=$access;directory=$directory}
    }
    $prompt = Get-SwAskPrompt -Context $Context
    $before = $null
    if ($options.Edit) { $before = Get-SwChangeMark -Directory $directory }
    Write-SwRunNotice -Context $Context -Message "Asking $($agent.label)"
    $outcome = Invoke-SwAgentRun -Command ask -Agent $agent -Prompt $prompt -Directory $directory -Access $access -TimeoutSeconds (Get-SwRunTimeout $options)
    $files = @()
    if ($options.Edit) { $files = @(Compare-SwChangeMark -Before $before -After (Get-SwChangeMark -Directory $directory)) }
    $result = New-SwRunResult -Command ask -Outcome $outcome -Directory $directory -Changed ([bool]$files.Count) -Extra @{access=$access;files=$files}
    if ($options.Edit) { $result.message += " Files changed: $($files.Count). Review them with git diff." }
    elseif ($outcome.status -eq 'answered' -and $outcome.conversation) {
        $result.message += " Continue with shellwave session start $($agent.agent) --conversation $($outcome.conversation)"
    }
    return $result
}

function Format-SwAskSummary {
    param($Result,$Capabilities)
    # Plain text on purpose. The answer may go to a file or another command.
    if ($Result.data.status -eq 'planned') { return Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities }
    return [string]$Result.data.text
}
