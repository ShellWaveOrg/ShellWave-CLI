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
        $text = Resolve-SwPromptText -Name $options.Prompt -Argument $text -Directory $directory -Context $Context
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
    # Compare before and after an edit. Two marks differ when a tracked, new or ignored file changed.
    # Git names an ignored folder without its files, so changes inside one stay unnoticed.
    $status = Read-SwGitStatus -Directory $Directory -Options '--untracked-files=all','--ignored=matching'
    if ($status.exitCode -ne 0 -or $status.overflow) { throw '3: Cannot read the Git status of this folder.' }
    $files = @{}
    $root = Get-SwGitRoot -Directory $Directory
    foreach ($entry in $status.stdout.Split([char]0)) {
        if ($entry.Length -lt 4) { continue }
        $path = $entry.Substring(3)
        $stamp = ''
        # The prefix lets Windows PowerShell open paths longer than 260 characters.
        $item = [IO.FileInfo]::new([IO.Path]::Combine("\\?\$root",$path.Replace('/','\')))
        if ($item.Exists) { $stamp = "$($item.Length) $($item.LastWriteTimeUtc.Ticks)" }
        $files[$path] = "$($entry.Substring(0,2)) $stamp"
    }
    return $files
}

function Compare-SwChangeMark {
    param([hashtable]$Before,[hashtable]$After)
    # A file named keys would hide the Keys property, but not the method.
    @(@($Before.get_Keys()) + @($After.get_Keys()) | Select-Object -Unique | Where-Object { $Before[$_] -ne $After[$_] } | Sort-Object)
}

function Get-SwEditNote {
    param([AllowEmptyCollection()][string[]]$File,[hashtable]$Before)
    if (!$File.Count) { return 'No changed files found. ShellWave does not check inside ignored folders.' }
    $note = "Files changed: $($File.Count) ($(Format-SwFileList -Path $File)). Check them with git status and git diff."
    # The second mark is the work tree. A blank there means Git holds the whole earlier version.
    $mixed = @($File | Where-Object { $Before.ContainsKey($_) -and $Before[$_][1] -ne ' ' }).Count
    if ($mixed) { $note += " $mixed of them already had work that is not in Git, so Git cannot undo only the agent's part." }
    return $note
}

function Get-SwAskContinuation {
    param([hashtable]$Context,$Outcome,[string]$Directory)
    # Agents look a conversation up by folder, so name the folder when it is not the current one.
    $command = "shellwave session start $($Outcome.agent) --conversation $($Outcome.conversation)"
    if (!$Context.Options.Cwd -or $Directory -eq ([string]$Context.StartDirectory).TrimEnd('\')) { return $command }
    Get-SwRunContinuation -Rows ([pscustomobject]@{command='ask';status='answered';agent=$Outcome.agent;conversation=$Outcome.conversation;project=$Directory})
}

function Invoke-SwAsk {
    param([hashtable]$Context)
    $options = $Context.Options
    $agent = Select-SwRunAgent -Agent $options.Agent
    $directory = Get-SwSessionDirectory $options.Cwd $Context.StartDirectory
    $access = if ($options.Edit) { 'edit' } elseif ($options.TextOnly) { 'text' } else { 'read' }
    # Git makes every edit reviewable and reversible.
    if ($options.Edit) {
        $top = Get-SwGitRoot -Directory $directory
        # Some people keep settings in a repository at their home folder. That is not a project.
        if (!$top -or $top -eq [Environment]::GetFolderPath('UserProfile')) {
            throw '2: --edit needs a project in a Git repository, so you can review and undo the changes.'
        }
    }
    if ($options.WhatIf) {
        $verb = if ($options.Edit) { 'and let it edit files in' } elseif ($options.TextOnly) {
            'in text-only mode with reduced tools in a temporary folder. Input folder:'
        } else { 'with read-only tools in' }
        return New-SwResult ask 0 "Would ask $($agent.label) $verb $directory. Nothing was sent." @{agent=$agent.agent;status='planned';text='';access=$access;directory=$directory}
    }
    $prompt = Get-SwAskPrompt -Context $Context
    $before = $null
    if ($options.Edit) { $before = Get-SwChangeMark -Directory $directory }
    Write-SwRunNotice -Context $Context -Message "Asking $($agent.label)"
    $outcome = Invoke-SwAgentRun -Command ask -Agent $agent -Prompt $prompt -Directory $directory -Access $access -TimeoutSeconds (Get-SwRunTimeout $options)
    $files = @()
    $changed = $false
    if ($options.Edit) {
        # Until the check proves otherwise, assume the agent changed something.
        $changed = $true
        try {
            $files = @(Compare-SwChangeMark -Before $before -After (Get-SwChangeMark -Directory $directory))
            $changed = [bool]$files.Count
            $note = Get-SwEditNote -File $files -Before $before
        } catch { $note = 'ShellWave could not check which files changed. Run git status to see them.' }
    }
    $result = New-SwRunResult -Command ask -Outcome $outcome -Directory $directory -Changed $changed -Extra @{access=$access;files=$files}
    if ($options.Edit) { $result.message += " $note" }
    elseif (!$options.TextOnly -and $outcome.status -eq 'answered' -and $outcome.conversation) {
        $next = Get-SwAskContinuation -Context $Context -Outcome $outcome -Directory $directory
        if ($next) { $result.message += " Continue with $next" }
    }
    return $result
}

function Format-SwAskSummary {
    param($Result,$Capabilities)
    # Plain text on purpose. The answer may go to a file or another command.
    if ($Result.data.status -eq 'planned') { return Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities }
    return [string]$Result.data.text
}
