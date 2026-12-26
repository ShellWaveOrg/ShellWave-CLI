# shellwave review and shellwave commit-message. Both send Git changes to an agent,
# so one collector decides what leaves this computer. Neither changes the repository.
function Test-SwSecretFile {
    param([string]$Path)
    # Names only. A secret inside an ordinary source file is not detected.
    $name = $Path.Split('/')[-1]
    if ($Path -match '(^|/)\.(ssh|gnupg|aws|azure|kube)/') { return $true }
    if ($name -match '^id_(rsa|dsa|ecdsa|ed25519)' -and $name -notmatch '\.pub$') { return $true }
    return $name -match '^\.env(\..*)?$|^\.envrc$|\.(env|pem|key|pfx|p12|ppk|jks|keystore|kdbx|tfstate|tfvars)$|^[._]netrc$|^\.(npmrc|pypirc|pgpass|git-credentials|htpasswd)$|^(client_)?(secrets?|credentials?)(\.(json|ya?ml|toml|ini|txt))?$'
}

function Read-SwGitText {
    param([string]$Directory,[string[]]$Arguments)
    $result = Invoke-SwGit -Arguments $Arguments -Directory $Directory
    if ($result.overflow) { throw '3: There are too many changes to read at once. Commit or stage a smaller part.' }
    if ($result.exitCode -ne 0) { throw '3: Cannot read the Git changes in this folder. Run git status to see why.' }
    return $result.stdout
}

function Get-SwChangeRoot {
    param([string]$Directory)
    $root = Get-SwGitRoot -Directory $Directory
    if (!$root) { throw '2: This folder is not in a Git repository. Choose one with --cwd.' }
    # Some people keep settings in a repository at their home folder. Its new files are private, not a project.
    if ($root -eq [Environment]::GetFolderPath('UserProfile')) { throw '2: This repository is your home folder. Choose a project with --cwd.' }
    return $root
}

function Get-SwGitProjectFilter {
    param([string]$Root)
    # The names of the filters the repository itself defines. Git accepts an empty name too.
    $result = Invoke-SwGit -Arguments 'config','--show-scope','--name-only','-z','--get-regexp','^filter\.' -Directory $Root
    if ($result.exitCode -eq 1) { return }
    if ($result.exitCode -ne 0 -or $result.overflow) { throw '3: Cannot read the Git settings of this repository. Update Git, then try again.' }
    $fields = $result.stdout.Split([char]0)
    $names = for ($i = 0; $i + 1 -lt $fields.Count; $i += 2) {
        if ($fields[$i] -in 'local','worktree' -and $fields[$i + 1] -match '(?s)\Afilter\.(.*)\.[^.]+\z') { $Matches[1] }
    }
    foreach ($name in $names | Select-Object -Unique) {
        # Git reads -c up to the first equals sign, so other names could slip past the override.
        if ($name -cnotmatch '\A[A-Za-z0-9._ -]*\z') { throw '3: This repository defines a Git filter ShellWave cannot turn off. Check git config --local --list.' }
        $name
    }
}

function Get-SwGitFilterOverride {
    param([string]$Root,[AllowEmptyCollection()][AllowEmptyString()][string[]]$Name=@(Get-SwGitProjectFilter -Root $Root))
    # Comparing the work tree runs clean filters. Turn off those the repository itself
    # defines, so a copied project cannot run a program. The user's own filters stay on.
    foreach ($item in $Name) { '-c',"filter.$item.clean=",'-c',"filter.$item.process=",'-c',"filter.$item.required=false" }
}

function Test-SwGitFilterDoubt {
    param([string]$Directory,$Status)
    # True when every change could come only from a filter that was off. Git can compare the other files.
    if (!$Status.filters.Count -or !$Status.stdout) { return $false }
    $rows = @($Status.stdout.Split([char]0) | Where-Object { $_ })
    if (@($rows | Where-Object { !$_.StartsWith(' M ') }).Count) { return $false }
    # Enough files to decide, and few enough for one command line.
    $paths = @($rows | Select-Object -First 50 | ForEach-Object { $_.Substring(3) })
    $result = Invoke-SwGit -Arguments (@('check-attr','-z','filter','--') + $paths) -Directory $Directory
    if ($result.exitCode -ne 0) { return $true }
    $fields = $result.stdout.Split([char]0)
    for ($i = 2; $i -lt $fields.Count; $i += 3) { if ($fields[$i] -cnotin $Status.filters) { return $false } }
    return $true
}

function Read-SwGitStatus {
    param([string]$Directory,[string[]]$Options)
    # The one safe way to compare a work tree. It runs no filter the project defines, and does not
    # look inside submodules, because Git would use the settings of that repository there.
    # filters names those that were off, because unchanged files can then look modified.
    $filters = @(Get-SwGitProjectFilter -Root $Directory)
    $words = @(Get-SwGitFilterOverride -Root $Directory -Name $filters) + @('-c','core.longpaths=true','status','--porcelain','-z','--no-renames','--ignore-submodules=dirty') + $Options
    $result = Invoke-SwGit -Arguments $words -Directory $Directory
    $result | Add-Member -NotePropertyName filters -NotePropertyValue $filters -PassThru -Force
}

function Resolve-SwChangeBase {
    param([string]$Root,[string]$Base)
    $found = Invoke-SwGit -Arguments 'rev-parse','--verify','--quiet','--end-of-options',"$Base^{commit}" -Directory $Root
    if ($found.exitCode -ne 0 -or $found.stdout.Trim() -cnotmatch '\A[0-9a-f]{40,64}\z') {
        throw '2: Git does not know that --base name. Use an existing branch, tag or commit.'
    }
    $merge = Invoke-SwGit -Arguments 'merge-base',$found.stdout.Trim(),'HEAD' -Directory $Root
    if ($merge.exitCode -ne 0) { throw '2: This branch shares no history with --base. Choose another branch, tag or commit.' }
    return $merge.stdout.Trim()
}

function ConvertTo-SwNewFileDiff {
    param([string]$Path,[AllowEmptyString()][string]$Text)
    # Git shows no diff for untracked files, so write the one it would show after git add.
    $header = "diff --git a/$Path b/$Path`nnew file`n"
    if (!$Text) { return $header }
    $lines = $Text.Replace("`r`n","`n").TrimEnd("`n").Split("`n")
    return "$header--- /dev/null`n+++ b/$Path`n@@ -0,0 +1,$($lines.Count) @@`n+" + ($lines -join "`n+") + "`n"
}

function Get-SwChangeSet {
    param([string]$Root,[ValidateSet('uncommitted','staged','base')][string]$Scope,[string]$Base,[int]$Limit=400KB)
    # Returns {scope,text,files,binary,excluded,omitted}. A file is included whole or named in a list.
    $set = [pscustomobject]@{scope=$Scope;text='';files=0;included=[string[]]@();binary=[string[]]@();excluded=[string[]]@();omitted=[string[]]@()}
    $names = @{binary=[Collections.Generic.List[string]]::new();excluded=[Collections.Generic.List[string]]::new();omitted=[Collections.Generic.List[string]]::new()}
    $included = [Collections.Generic.List[string]]::new()
    $parts = [Collections.Generic.List[string]]::new()
    $utf8 = [Text.UTF8Encoding]::new($false)
    $used = 0

    # Plumbing commands ignore the user's diff layout settings, never write the index and run no hooks.
    if ($Scope -eq 'base') {
        $compare = @('diff-tree','-r')
        $trees = @((Resolve-SwChangeBase -Root $Root -Base $Base),'HEAD')
    } else {
        $compare = @('diff-index')
        if ($Scope -eq 'staged') { $compare += '--cached' }
        $trees = @('HEAD')
        if ((Invoke-SwGit -Arguments 'rev-parse','--verify','--quiet','HEAD^{commit}' -Directory $Root).exitCode -ne 0) {
            # Before the first commit, compare with an empty tree. Ask Git for its ID, which depends on the hash format.
            $trees = @((Read-SwGitText -Directory $Root -Arguments 'hash-object','-t','tree','--stdin').Trim())
        }
    }
    $settings = @('--literal-pathspecs')
    if ($Scope -eq 'uncommitted') { $settings += @(Get-SwGitFilterOverride -Root $Root) }
    # A dirty submodule would run Git with that repository's settings.
    $compare += '--no-ext-diff','--no-textconv','--no-color','--no-renames','--submodule=short','--ignore-submodules=dirty'

    $links = @{}
    $paths = [Collections.Generic.List[string]]::new()
    foreach ($row in (Read-SwGitText -Directory $Root -Arguments ($settings + $compare + '--numstat' + '-z' + $trees)).Split([char]0)) {
        $cells = $row.Split([char[]]"`t",3)
        if ($cells.Count -lt 3) { continue }
        if (Test-SwSecretFile -Path $cells[2]) { $names.excluded.Add($cells[2]) }
        elseif ($Scope -eq 'uncommitted' -and $cells[2].Contains('/') -and (Test-SwLinkedPath -Root $Root -Path ($cells[2] -replace '/[^/]*\z','') -Known $links)) {
            # Git reads through a junction that replaced a folder.
            $names.omitted.Add($cells[2])
        }
        elseif ($cells[0] -eq '-') { $names.binary.Add($cells[2]) }
        else { $paths.Add($cells[2]) }
    }

    $step = 50
    for ($i = 0; $i -lt $paths.Count;) {
        if ($used -gt $Limit * 0.95) {
            # Almost full. Name the rest without reading it.
            $names.omitted.AddRange($paths.GetRange($i,$paths.Count - $i))
            break
        }
        $batch = $paths.GetRange($i,[Math]::Min($step,$paths.Count - $i))
        # A Windows command line holds 32767 characters.
        $large = ($batch -join '" "').Length -gt 24000
        if (!$large) {
            $result = Invoke-SwGit -Arguments ($settings + $compare + '-p' + $trees + '--' + $batch) -Directory $Root -Limit 4MB
            $large = $result.overflow
        }
        if ($large -and $batch.Count -gt 1) { $step = [Math]::Max(1,[Math]::Floor($batch.Count / 7)); continue }
        # Two paths can differ only by case, so a plain hashtable would mix them up.
        $sections = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
        if (!$large) {
            if ($result.exitCode -ne 0) { throw '3: Cannot read the Git changes in this folder. Run git status to see why.' }
            # Lines inside a hunk start with a space, a sign or a backslash, so this only matches headers.
            foreach ($section in [regex]::Split($result.stdout,'(?m)^(?=diff --git )')) {
                if ($section) { $sections[$section.Substring(0,$section.IndexOf("`n"))] += $section }
            }
        }
        foreach ($path in $batch) {
            $section = [string]$sections["diff --git a/$path b/$path"]
            $size = $utf8.GetByteCount($section)
            # No section means a merge conflict, an unusual name or a file that changed a moment ago.
            if (!$section -or $used + $size -gt $Limit) { $names.omitted.Add($path); continue }
            $included.Add($path)
            $parts.Add($section)
            $used += $size
        }
        $i += $batch.Count
        $step = 50
    }

    if ($Scope -eq 'uncommitted') {
        foreach ($path in (Read-SwGitText -Directory $Root -Arguments 'ls-files','--others','--exclude-standard','-z').Split([char]0)) {
            if (!$path) { continue }
            if (Test-SwSecretFile -Path $path) { $names.excluded.Add($path); continue }
            # Git lists files behind a junction as if they were in the project.
            if (Test-SwLinkedPath -Root $Root -Path $path -Known $links) { $names.omitted.Add($path); continue }
            $file = [IO.FileInfo]::new([IO.Path]::Combine($Root,$path.Replace('/','\')))
            # A folder here is another repository.
            if (!$file.Exists -or $used + $file.Length -gt $Limit) { $names.omitted.Add($path); continue }
            try { $bytes = [IO.File]::ReadAllBytes($file.FullName) } catch { $names.omitted.Add($path); continue }
            try { $text = ConvertFrom-SwTextByte -Bytes $bytes } catch { $names.binary.Add($path); continue }
            $section = ConvertTo-SwNewFileDiff -Path $path -Text $text
            $size = $utf8.GetByteCount($section)
            if ($used + $size -gt $Limit) { $names.omitted.Add($path); continue }
            $included.Add($path)
            $parts.Add($section)
            $used += $size
        }
    }
    $set.text = $parts -join ''
    $set.included = $included.ToArray()
    $set.files = $parts.Count
    foreach ($key in $names.Keys) { $set.$key = $names[$key].ToArray() }
    return $set
}

function Format-SwFileCount {
    param([int]$Count)
    if ($Count -eq 1) { return '1 file' }
    return "$Count files"
}

function Format-SwFileList {
    param([string[]]$Path)
    # Names come from the project, so clean them for the terminal.
    $shown = @($Path | Select-Object -First 3 | ForEach-Object { ConvertTo-SwPlainText -Text $_ }) -join ', '
    if ($Path.Count -gt 3) { $shown += " and $($Path.Count - 3) more" }
    return $shown
}

function Get-SwChangeNote {
    param($Set)
    # Say what the agent did not get. The full lists are in the JSON result.
    $notes = foreach ($kind in @('excluded','that may hold secrets'),@('omitted','that did not fit or could not be read'),@('binary','without readable text')) {
        $list = @($Set.($kind[0]))
        if (!$list.Count) { continue }
        "Left out $(Format-SwFileCount $list.Count) $($kind[1]): $(Format-SwFileList -Path $list)."
    }
    return $notes -join ' '
}

function Format-SwChangePreview {
    param([string]$Root,$Set)
    # Bound the human preview. JSON carries every path, even for large changes.
    $preview = "Repository: $(ConvertTo-SwPlainText -Text $Root)."
    if ($Set.files) { $preview += " Included: $(Format-SwFileList -Path $Set.included). Diff: $([Text.Encoding]::UTF8.GetByteCount($Set.text)) bytes." }
    if ($Set.files -gt 3) { $preview += ' Use --json for the complete list.' }
    return $preview
}

function Get-SwChangeMaterial {
    param($Set)
    # The agent should know a change is incomplete, but the names of secret files stay here.
    $names = @($Set.binary) + @($Set.omitted)
    if (!$names.Count) { return $Set.text }
    $list = @($names | Select-Object -First 200 | ForEach-Object { "- $_" })
    if ($names.Count -gt 200) { $list += "- and $($names.Count - 200) more" }
    return "$($Set.text)`nOther changed files, contents not included:`n$($list -join "`n")"
}

function Invoke-SwReview {
    param([hashtable]$Context)
    $options = $Context.Options
    if ($options.Staged -and $options.Base) { throw '2: Use --staged or --base, not both.' }
    $agent = Select-SwRunAgent -Agent $options.Agent
    $root = Get-SwChangeRoot -Directory (Get-SwSessionDirectory $options.Cwd $Context.StartDirectory)
    $access = if ($options.TextOnly) { 'text' } else { 'read' }
    $scope = 'uncommitted'
    $label = 'uncommitted changes'
    if ($options.Staged) { $scope = 'staged'; $label = 'staged changes' }
    if ($options.Base) { $scope = 'base'; $label = "changes since $($options.Base)" }
    $set = Get-SwChangeSet -Root $root -Scope $scope -Base $options.Base
    $note = Get-SwChangeNote -Set $set
    $extra = @{scope=$scope;access=$access;files=$set.files;included=$set.included;diffBytes=[Text.Encoding]::UTF8.GetByteCount($set.text);binary=$set.binary;excluded=$set.excluded;omitted=$set.omitted}
    if (!$set.files) {
        $text = "There are no $label to review."
        if ($note) { $text = "There are no $label that can be sent for review." }
        $data = @{agent=$agent.agent;status='empty';text=$text;directory=$root} + $extra
        return New-SwResult review 0 "Nothing to review, so no agent was started. $note".Trim() ([pscustomobject]$data)
    }
    $count = Format-SwFileCount $set.files
    if ($options.WhatIf) {
        $note = "$(Format-SwChangePreview -Root $root -Set $set) $note".Trim()
        $data = @{agent=$agent.agent;status='planned';text='';directory=$root} + $extra
        $mode = if ($options.TextOnly) { 'Text-only mode with reduced tools in a temporary folder.' } else { 'Read-only project tools.' }
        return New-SwResult review 0 "Would ask $($agent.label) to review $count ($label). Nothing was sent. $mode $note".Trim() ([pscustomobject]$data)
    }
    $guidance = if ($options.TextOnly) {
        'Use only the supplied changes. Do not use tools or open project files.'
    } else { 'You can read the project files for context.' }
    $instruction = @"
Review the Git changes below for real defects: wrong behavior, crashes, data loss, security problems, broken callers and missing error handling. $guidance Do not change anything.

List defects first, the most severe first. For each one give:
- the file and line as path:line
- the severity: critical, high, medium or low
- why it matters, with the input or state that triggers it
- a suggested fix

Check each defect against the code before you report it, and say when you are not certain. If nothing is wrong, say so plainly in one sentence. Leave out praise, summaries of the change and style preferences.
"@.Replace("`r`n","`n")
    if ($set.excluded.Count) { $instruction += "`n`nFiles that may hold secrets, such as .env and key files, were left out on purpose. Do not open them." }
    $prompt = Join-SwPrompt -Instruction $instruction -Material (Get-SwChangeMaterial -Set $set) -Name changes
    Write-SwRunNotice -Context $Context -Message "Asking $($agent.label) to review $count ($label)"
    $outcome = Invoke-SwAgentRun -Command review -Agent $agent -Prompt $prompt -Directory $root -Access $access -TimeoutSeconds (Get-SwRunTimeout $options)
    $result = New-SwRunResult -Command review -Outcome $outcome -Directory $root -Extra $extra
    if ($outcome.status -eq 'answered') { $result.message = "$($result.message) Reviewed $count ($label). $note".Trim() }
    return $result
}

function ConvertTo-SwCommitMessage {
    param([AllowEmptyString()][string]$Text)
    # Agents like to wrap the message. Remove the wrapping and leave the message as written.
    $text = $Text.Replace("`r`n","`n").Trim()
    $lead = '(?i)\A(?:(?:sure|certainly|of course|okay|ok)\b[^\n]*[:.!](?=\s*\S)|(?:here(?:''s|\u2019s| is| are)|based on|the following|(?:the |a |my )?(?:suggested |proposed |draft )?commit message)\b[^\n]*:)[ \t]*(?:\n+|\z)'
    $text = ($text -replace $lead,'').Trim()
    # Only an opening fence wraps the message. One further down belongs to it.
    if ($text -match '(?s)\A(`{3,}|~{3,})[^\n]*\n(?:(.*?)\n)?[ \t]*\1[ \t]*(?:\n|\z)') { $text = ([string]$Matches[2]).Trim() }
    $text = ($text -replace $lead,'' -replace '(?i)\A\*{0,2}(?:suggested |proposed )?commit message:\*{0,2}[ \t]*(?=\S)','').Trim()
    foreach ($pair in '``','""',"''","$([char]0x201C)$([char]0x201D)") {
        # Two quoted words at each end are not one quoted message.
        $inner = if ($text.Length -gt 2) { $text.Substring(1,$text.Length - 2) } else { '' }
        if ($inner -and $text[0] -eq $pair[0] -and $text[-1] -eq $pair[1] -and $inner.IndexOfAny($pair.ToCharArray()) -lt 0) { $text = $inner.Trim() }
    }
    return ($text -split "`n" | ForEach-Object { $_.TrimEnd() }) -join "`n"
}

function Invoke-SwCommitMessage {
    param([hashtable]$Context)
    $options = $Context.Options
    $agent = Select-SwRunAgent -Agent $options.Agent
    $root = Get-SwChangeRoot -Directory (Get-SwSessionDirectory $options.Cwd $Context.StartDirectory)
    $set = Get-SwChangeSet -Root $root -Scope staged
    $note = Get-SwChangeNote -Set $set
    if (!($set.files + $set.binary.Count + $set.omitted.Count)) {
        if ($set.excluded.Count) { throw '2: Every staged file may hold secrets, so nothing was sent. Check that you meant to stage them.' }
        throw '2: Nothing is staged. Choose changes with git add, then try again.'
    }
    $count = Format-SwFileCount ($set.files + $set.binary.Count + $set.omitted.Count)
    $extra = @{scope='staged';files=$set.files;included=$set.included;diffBytes=[Text.Encoding]::UTF8.GetByteCount($set.text);binary=$set.binary;excluded=$set.excluded;omitted=$set.omitted}
    if ($options.WhatIf) {
        $note = "$(Format-SwChangePreview -Root $root -Set $set) $note".Trim()
        $data = @{agent=$agent.agent;status='planned';text='';directory=$root} + $extra
        return New-SwResult commit-message 0 "Would ask $($agent.label) for a commit message about $count. Up to 10 recent commit subjects would also be sent. Nothing was sent. $note".Trim() ([pscustomobject]$data)
    }
    $instruction = @'
Write the commit message for the staged Git changes below. Say what changes and why, as far as the diff shows it. Start with one subject line of at most 72 characters. Add a blank line and a short body only when the subject is not enough. Match the style of the recent subjects when there are any.

Reply with the commit message only. No introduction, no code fence, no quotes and no trailers such as Co-authored-by.
'@.Replace("`r`n","`n")
    # Without a first commit there are no examples. Signature checks could start a program from the repository's settings.
    $log = Invoke-SwGit -Arguments 'log','--no-show-signature','--no-color','-n','10','--format=%s' -Directory $root
    if ($log.exitCode -eq 0) { $instruction = Join-SwPrompt -Instruction $instruction -Material $log.stdout -Name subjects }
    $prompt = Join-SwPrompt -Instruction $instruction -Material (Get-SwChangeMaterial -Set $set) -Name changes
    Write-SwRunNotice -Context $Context -Message "Asking $($agent.label) for a commit message about $count"
    $outcome = Invoke-SwAgentRun -Command commit-message -Agent $agent -Prompt $prompt -Directory $root -Access text -TimeoutSeconds (Get-SwRunTimeout $options)
    if ($outcome.status -eq 'answered') {
        $outcome.text = ConvertTo-SwCommitMessage -Text $outcome.text
        if (!$outcome.text) { $outcome.status = 'failed'; $outcome.reason = "$($agent.label) returned no commit message. Try again." }
    }
    $result = New-SwRunResult -Command commit-message -Outcome $outcome -Directory $root -Extra $extra
    if ($outcome.status -eq 'answered') { $result.message = "$($result.message) $note".Trim() }
    return $result
}
