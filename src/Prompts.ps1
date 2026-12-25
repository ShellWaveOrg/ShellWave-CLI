# Saved prompts are Markdown files. Personal ones live in the ShellWave data folder.
# Project ones live in .shellwave\prompts and come from whoever wrote the repository.
function Get-SwPromptPlace {
    param([ValidateSet('personal','project')][string]$Source,[string]$Directory)
    # Base is trusted. Everything in Folder and below it is checked for links.
    if ($Source -eq 'personal') {
        return @{source=$Source;base=[IO.Path]::GetDirectoryName((Get-SwDataPath prompts));folder='prompts'}
    }
    $top = $null
    # Prompts work without Git and outside a repository.
    try { $top = Get-SwGitRoot -Directory $Directory } catch { Write-Verbose 'No repository found.' }
    # A repository at the home folder holds settings. It is not a project.
    if (!$top -or $top -eq [Environment]::GetFolderPath('UserProfile')) { $top = $Directory }
    return @{source=$Source;base=$top;folder='.shellwave\prompts'}
}

function Get-SwPromptState {
    param([string]$Base,[string]$Path)
    # Returns missing, link or ok. Check from the top down, because even looking
    # behind a link in a downloaded project can contact another computer.
    foreach ($part in $Path.Split('\')) {
        $Base = [IO.Path]::Combine($Base,$part)
        try { $attributes = [IO.File]::GetAttributes($Base) } catch { return 'missing' }
        if ($attributes -band [IO.FileAttributes]::ReparsePoint) { return 'link' }
    }
    return 'ok'
}

function Find-SwPrompt {
    param([string]$Name,[string]$Directory,[string[]]$Source=@('personal','project'))
    # A personal prompt wins, so a project cannot replace what a name means to the user.
    foreach ($item in $Source) {
        if ($item -eq 'project' -and !$Directory) { continue }
        $place = Get-SwPromptPlace -Source $item -Directory $Directory
        $state = Get-SwPromptState -Base $place.base -Path "$($place.folder)\$Name.md"
        if ($state -eq 'link') { throw "2: The $item prompt $Name is a link. ShellWave only uses regular files and folders." }
        if ($state -eq 'ok') {
            return [pscustomobject]@{name=$Name;source=$item;path=[IO.Path]::Combine($place.base,$place.folder,"$Name.md")}
        }
    }
}

function ConvertFrom-SwPromptText {
    param([AllowEmptyString()][string]$Text)
    # Clean once, so show prints exactly what an agent would receive.
    $clean = ConvertTo-SwAnswerText -Text $Text
    $prompt = [pscustomobject]@{text=$clean;body=$clean;description=''}
    # Text between two rules is front matter only when every line looks like YAML.
    if ($clean -match '\A---[ \t]*\n((?:(?:[ \t#-].*|\w[\w.-]*[ \t]*:.*|)\n)*?)---[ \t]*(?:\n|\z)') {
        $prompt.body = $clean.Substring($Matches[0].Length).Trim()
        # A folded block value starts with > or |. Use the first line of the prompt instead.
        if ($Matches[1] -match '(?m)^description[ \t]*:[ \t]*([^\s>|].*)$') {
            $prompt.description = $Matches[1].Trim() -replace '\A(["''])(.*)\1\z','$2'
        }
    }
    if (!$prompt.body.Trim()) { throw '2: That prompt is empty. Add the text to send.' }
    if (!$prompt.description.Trim()) { $prompt.description = ($prompt.body -split '\n' | Where-Object { $_.Trim() } | Select-Object -First 1) }
    $prompt.description = Limit-SwText -Text (ConvertTo-SwPlainText -Text $prompt.description.Replace("`t",' ')).Trim() -Limit 100 -Mark '...'
    return $prompt
}

function Read-SwPrompt {
    param([string]$Path)
    ConvertFrom-SwPromptText -Text (Read-SwTextFile -Path $Path -Limit 64KB)
}

function Resolve-SwPromptText {
    param([string]$Name,[AllowEmptyString()][string]$Argument,[string]$Directory,[hashtable]$Context=@{Options=@{}})
    # Without a directory only personal prompts are used.
    $found = Find-SwPrompt -Name $Name -Directory $Directory
    if (!$found) { throw '2: No saved prompt has that name. Run shellwave prompt list.' }
    $body = (Read-SwPrompt -Path $found.path).body
    # The authors of the project wrote this one, so the user should know it is in use.
    if ($found.source -eq 'project') { Write-SwRunNotice -Context $Context -Message "Using the prompt $Name from this project" }
    if ($body.Contains('$ARGUMENTS')) {
        if (!$Argument) { throw "2: The prompt $Name needs your text. Add it in quotes, for example shellwave ask ""your text"" --prompt $Name" }
        # A plain replacement. The text is never a pattern and never runs.
        return $body.Replace('$ARGUMENTS',$Argument)
    }
    if ($Argument) { return "$body`n`n$Argument" }
    return $body
}

function Get-SwPromptList {
    param([string]$Directory)
    $rows = @()
    $skipped = @()
    foreach ($source in 'personal','project') {
        $place = Get-SwPromptPlace -Source $source -Directory $Directory
        $state = Get-SwPromptState -Base $place.base -Path $place.folder
        if ($state -eq 'missing') { continue }
        $files = @()
        try {
            if ($state -eq 'link') { throw 'link' }
            $files = [IO.Directory]::GetFiles([IO.Path]::Combine($place.base,$place.folder))
        } catch { $skipped += $source }
        foreach ($path in $files) {
            if ([IO.Path]::GetExtension($path) -ne '.md') { continue }
            # Windows ignores case in file names, so Review.md answers to review.
            $name = [IO.Path]::GetFileNameWithoutExtension($path).ToLowerInvariant()
            try { $null = ConvertTo-SwOptionValue -Key Prompt -Value $name } catch { continue }
            # One bad file must not hide the others.
            try {
                if ((Get-SwPromptState -Base $place.base -Path "$($place.folder)\$name.md") -ne 'ok') { throw '2: It is a link.' }
                $description = (Read-SwPrompt -Path $path).description
            } catch {
                $description = 'Cannot be used.'
                if ($_.Exception.Message -match '^2: (.+)$') { $description += " $($Matches[1])" }
            }
            $hidden = $source -eq 'project' -and $name -in $rows.name
            $rows += [pscustomobject]@{name=$name;description=$description;source=$source;hidden=$hidden}
        }
    }
    return @{prompts=@($rows | Sort-Object name,source);skipped=$skipped}
}

function Save-SwPrompt {
    param([hashtable]$Context,[string]$Name)
    $options = $Context.Options
    if ($options.File) { $text = Read-SwTextFile -Path $options.File -Base $Context.StartDirectory -Limit 64KB }
    else { $text = Read-SwPipedText -Context $Context -Limit 64KB }
    if (!$text.Trim()) { throw "2: There is no text to save. Name a file, for example shellwave prompt save $Name --file prompt.md" }
    # Text from another encoding can grow when saved as UTF-8.
    if ([Text.Encoding]::UTF8.GetByteCount($text) -gt 64KB) { throw '2: That prompt is larger than 64 KB. Shorten it first.' }
    $null = ConvertFrom-SwPromptText -Text $text
    $old = Find-SwPrompt -Name $Name -Source personal
    if ($options.WhatIf) {
        $message = "Would save the prompt $Name."
        if ($old) { $message = "Would replace the prompt $Name. Replacing needs --yes." }
        return New-SwResult prompt 0 $message @{name=$Name;source='personal'}
    }
    if ($old -and !$options.Yes) { throw "2: You already have a prompt named $Name. Add --yes to replace it." }
    try { Save-SwTextFile -Path (Get-SwDataPath "prompts\$Name.md") -Text $text }
    catch { return New-SwResult prompt 1 'Cannot save the prompt. Check that its file is not open or read-only, then try again.' }
    $verb = if ($old) { 'Replaced' } else { 'Saved' }
    New-SwResult prompt 0 "$verb the prompt $Name. Use it with shellwave ask --prompt $Name" @{name=$Name;source='personal'} $true
}

function Remove-SwPrompt {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='The command handles WhatIf and consent.')]
    param([hashtable]$Context,[string]$Name)
    $found = Find-SwPrompt -Name $Name -Directory $Context.StartDirectory
    if (!$found) { throw '2: No saved prompt has that name. Run shellwave prompt list.' }
    if ($found.source -eq 'project') { throw "2: The prompt $Name belongs to this project. Remove its file from .shellwave\prompts instead." }
    $data = @{name=$Name;source='personal'}
    if ($Context.Options.WhatIf) { return New-SwResult prompt 0 "Would remove the prompt $Name." $data }
    try { [IO.File]::Delete($found.path) }
    catch { return New-SwResult prompt 1 'Cannot remove the prompt. Check that its file is not open or read-only, then try again.' }
    New-SwResult prompt 0 "Removed the prompt $Name." $data $true
}

function Invoke-SwPrompt {
    param([hashtable]$Context)
    $action,$name = $Context.Operands
    if ($Context.Options.File -and $action -ne 'save') { throw '2: Use --file only with prompt save.' }
    switch ($action) {
        'save' { return Save-SwPrompt -Context $Context -Name $name }
        'remove' { return Remove-SwPrompt -Context $Context -Name $name }
        'show' {
            $found = Find-SwPrompt -Name $name -Directory $Context.StartDirectory
            if (!$found) { throw '2: No saved prompt has that name. Run shellwave prompt list.' }
            $prompt = Read-SwPrompt -Path $found.path
            return New-SwResult prompt 0 "The $($found.source) prompt $name." @{name=$name;source=$found.source;description=$prompt.description;text=$prompt.text}
        }
    }
    $list = Get-SwPromptList -Directory $Context.StartDirectory
    $count = $list.prompts.Count
    $message = if ($count -eq 1) { '1 saved prompt.' } else { "$count saved prompts." }
    if (!$count) { $message = 'No saved prompts yet.' }
    foreach ($source in $list.skipped) { $message += " The $source prompts folder was skipped because it is a link or cannot be read." }
    New-SwResult prompt 0 $message @{prompts=$list.prompts}
}

function Format-SwPromptSummary {
    param($Result,$Capabilities)
    $data = $Result.data
    # The prompt alone, so it can go to a file.
    if ($data.text) { return ConvertTo-SwAnswerText -Text $data.text }
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
    if (!$data.ContainsKey('prompts')) { return }
    if (!$data.prompts.Count) {
        'Save one from PowerShell, then use it with --prompt:'
        '  ''Explain $ARGUMENTS to a new developer.'' | shellwave prompt save explain-file'
        '  shellwave ask "src/app.ts" --prompt explain-file'
        '$ARGUMENTS marks where your text goes. To save from a file, add --file PATH.'
        return
    }
    $wide = ($data.prompts.name | Measure-Object -Property Length -Maximum).Maximum
    foreach ($row in $data.prompts) {
        $label = if ($row.hidden) { 'project, hidden' } else { $row.source }
        $line = "  {0,-$wide}  {1,-15}  {2}" -f $row.name,$label,$row.description
        $token = if ($row.hidden) { 'dim' } else { 'text' }
        Format-SwText -Text $line -Token $token -Capabilities $Capabilities
    }
    if ($data.prompts | Where-Object hidden) { 'You have a prompt with the same name as each hidden one. Yours is used.' }
    if ($data.prompts | Where-Object source -eq project) {
        'Project prompts were written by the authors of this project, not by you.'
        'Read one with shellwave prompt show NAME before you use it.'
    }
}
