# Git worktrees that give each agent its own copy of the project.
# They live beside the main folder, in <project>.worktrees\NAME, on branch shellwave/NAME.
function Invoke-SwWorktreeGit {
    param([string[]]$Arguments,[string]$Directory,[int]$TimeoutSeconds=60,[switch]$NoHook,[switch]$AllowFetch)
    # A worktree path is longer than the project path, so files can pass 260 characters.
    $words = @('-c','core.longpaths=true') + $Arguments
    if (!$NoHook) { return Invoke-SwGit -Arguments $words -Directory $Directory -TimeoutSeconds $TimeoutSeconds -AllowFetch:$AllowFetch }
    # Hooks are programs. Git runs them from a folder, and newer versions also from settings.
    # An empty folder turns off the first kind. The second kind is turned off by name.
    $scratch = Join-Path ([IO.Path]::GetTempPath()) "shellwave-$([guid]::NewGuid().ToString('N'))"
    try {
        $null = [IO.Directory]::CreateDirectory("$scratch\hooks")
        $text = "[core]`n`thooksPath = `"$("$scratch\hooks".Replace('\','/'))`"`n"
        $names = Invoke-SwGit -Arguments 'config','--null','--name-only','--get-regexp','^hook\..*\.' -Directory $Directory
        if ($names.exitCode -notin 0,1) { throw '3: Cannot read the Git settings of this project.' }
        foreach ($key in ($names.stdout.Split([char]0) | Where-Object { $_ })) {
            $name = $key.Substring(5,$key.LastIndexOf('.') - 5).Replace('\','\\').Replace('"','\"')
            $text += "[hook `"$name`"]`n`tenabled = false`n"
        }
        [IO.File]::WriteAllText("$scratch\config",$text,[Text.UTF8Encoding]::new($false))
        $words = @('-c',"include.path=$("$scratch\config".Replace('\','/'))") + $words
        return Invoke-SwGit -Arguments $words -Directory $Directory -TimeoutSeconds $TimeoutSeconds -AllowFetch:$AllowFetch
    } finally {
        try { if ([IO.Directory]::Exists($scratch)) { [IO.Directory]::Delete($scratch,$true) } }
        catch { Write-Verbose 'Temporary Git settings could not be removed.' }
    }
}

function Get-SwWorktreeSet {
    param([string]$Directory)
    # Returns the main folder, the ShellWave folder beside it, and every worktree Git knows.
    if ($env:GIT_DIR -or $env:GIT_WORK_TREE -or $env:GIT_COMMON_DIR -or $env:GIT_INDEX_FILE) {
        throw '2: Clear GIT_DIR, GIT_WORK_TREE, GIT_COMMON_DIR and GIT_INDEX_FILE first. They point Git at another folder.'
    }
    $list = Invoke-SwWorktreeGit -Arguments 'worktree','list','--porcelain','-z' -Directory $Directory
    if ($list.exitCode -eq 129) { throw '3: This Git version is too old. Update Git for Windows, then try again.' }
    if ($list.exitCode -ne 0) { throw '2: Git cannot open a repository in this folder. Choose a project with --cwd.' }
    $entries = @(foreach ($block in $list.stdout.Split([string[]]@("`0`0"),[StringSplitOptions]::RemoveEmptyEntries)) {
        $entry = @{}
        foreach ($line in $block.Split([char]0)) {
            $key,$value = $line -split ' ',2
            $entry[$key] = [string]$value
        }
        $entry
    })
    # Git lists the main folder first. A bare repository has none, and a submodule reports a folder inside .git.
    $main = ([string]$entries[0].worktree).Replace('/','\')
    if ($main -notmatch '^[A-Za-z]:\\.' -or !([IO.Directory]::Exists("$main\.git") -or [IO.File]::Exists("$main\.git")) -or
        $main -eq [Environment]::GetFolderPath('UserProfile')) {
        throw '2: Worktrees need a project folder on a local drive with its own Git repository.'
    }
    $refs = Invoke-SwWorktreeGit -Arguments 'for-each-ref','--format=%(refname)','refs/heads/shellwave' -Directory $main
    if ($refs.exitCode -ne 0) { throw '3: Cannot read the branches of this project.' }
    $branches = @($refs.stdout -split "`n" | Where-Object { $_ } | ForEach-Object { $_.Trim() -replace '^refs/heads/','' })
    $rows = @(foreach ($entry in $entries) {
        $path = $entry.worktree.Replace('/','\')
        $name = [IO.Path]::GetFileName($path)
        # Other tools use the same folder. The branch tells which worktrees are ours.
        $managed = [IO.Path]::GetDirectoryName($path) -eq "$main.worktrees" -and "shellwave/$name" -cin $branches
        [pscustomobject][ordered]@{
            name=$name; path=$path; branch=([string]$entry.branch -replace '^refs/heads/',''); head=$entry.HEAD
            main=($path -eq $main); managed=$managed; missing=![IO.Directory]::Exists($path)
            locked=$entry.ContainsKey('locked'); incomplete=($entry.locked -eq 'initializing'); dirty=$null; merged=$null
        }
    })
    return @{main=$main;root="$main.worktrees";head=$entries[0].HEAD;branches=$branches;rows=$rows}
}

function Get-SwWorktreeAhead {
    param([string]$Head,$Set)
    # Commits the main folder does not have yet, or nothing when Git cannot tell.
    $count = Invoke-SwWorktreeGit -Arguments 'rev-list','--count',"$($Set.head)..$Head",'--' -Directory $Set.main
    if ($count.exitCode -eq 0) { return [int]$count.stdout }
}

function Assert-SwWorktreeComplete {
    param($Row)
    if ($Row.incomplete) {
        throw "3: Worktree $($Row.name) is still being created, or that was interrupted. Wait, or clear it with git worktree remove -f -f `"$($Row.path)`""
    }
}

function Get-SwWorktreePlan {
    param([string]$Name,[string]$Directory,[string]$Base)
    # Check everything first and change nothing. New-SwWorktree carries the plan out.
    $set = Get-SwWorktreeSet -Directory $Directory
    $path = "$($set.root)\$Name"
    $branch = "shellwave/$Name"
    $plan = [pscustomobject]@{name=$Name;path=$path;branch=$branch;head='';main=$set.main;exists=$false;newBranch=$false;note=''}
    $row = $set.rows | Where-Object path -eq $path
    if ($row) {
        if (!$row.managed) { throw "2: ShellWave did not create the worktree in $path. Choose another name." }
        Assert-SwWorktreeComplete -Row $row
        if ($row.missing) { throw "2: The folder of worktree $Name is gone. Run shellwave worktree remove $Name --yes, then try again." }
        $plan.exists = $true
        $plan.head = $row.head
        $plan.branch = $row.branch
        return $plan
    }
    # Windows cannot start a program in a longer folder.
    if ($path.Length -gt 240) { throw '2: The worktree path would be too long. Choose a shorter name.' }
    $folder = [IO.DirectoryInfo]::new($set.root)
    if ($folder.Exists -and ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "2: $($set.root) is a link. Replace it with a normal folder." }
    if ([IO.File]::Exists($set.root) -or [IO.File]::Exists($path) -or ([IO.Directory]::Exists($path) -and [IO.Directory]::GetFileSystemEntries($path).Count)) {
        throw "2: Files are in the way at $path. Move them or choose another name."
    }
    if ('shellwave' -in $set.branches) { throw "2: Rename the branch called shellwave first. Git cannot create $branch beside it." }
    $start = 'HEAD'
    if ($branch -in $set.branches) {
        if ($Base) { throw "2: Branch $branch already exists. Leave out --base to use it, or choose another name." }
        $holder = $set.rows | Where-Object branch -eq $branch | Select-Object -First 1
        if ($holder) { throw "2: Branch $branch is in use in $($holder.path). Choose another name." }
        $start = "refs/heads/$branch"
    } else {
        $plan.newBranch = $true
        if ($Base) { $start = $Base }
    }
    $commit = Invoke-SwWorktreeGit -Arguments 'rev-parse','--verify','--quiet','--end-of-options',"$start^{commit}" -Directory $Directory
    if ($commit.exitCode -ne 0 -or $commit.stdout -notmatch '\A([0-9a-f]{40,64})\s*\z') {
        if ($Base) { throw "2: Git cannot find $Base. Name an existing branch, tag or commit, such as main or origin/main." }
        throw '2: This project has no commits yet. Commit something first, then try again.'
    }
    $plan.head = $Matches[1]
    return $plan
}

function New-SwWorktree {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Callers handle WhatIf before creating a worktree.')]
    param([hashtable]$Context,$Plan)
    # Returns a note for the user, or an empty string.
    Write-SwRunNotice -Context $Context -Message "Creating worktree $($Plan.name)"
    $words = 'worktree','add','--quiet',$Plan.path,$Plan.branch
    if ($Plan.newBranch) { $words = 'worktree','add','--quiet','--no-track','-b',$Plan.branch,$Plan.path,$Plan.head }
    # A large checkout or Git LFS download can take a long time. A partial clone needs the
    # missing files here, so this is the only call that may fetch.
    $made = Invoke-SwWorktreeGit -Arguments $words -Directory $Plan.main -TimeoutSeconds 3600 -NoHook -AllowFetch
    if ($made.exitCode -ne 0) { throw '3: Git could not create the worktree. Check free disk space and Git LFS, then try again.' }
    # Without this setting Git shows long files as deleted, and an agent could commit that.
    $setting = Invoke-SwGit -Arguments 'config','--type=bool','--get','core.longpaths' -Directory $Plan.path
    if ($setting.stdout.Trim() -ne 'true') {
        $files = Invoke-SwWorktreeGit -Arguments 'ls-files','-z' -Directory $Plan.path
        if ($files.stdout -match "[^\x00]{$(259 - $Plan.path.Length),}") {
            return ' Some file paths are longer than Windows allows by default. Run git config core.longpaths true in this project before you work there.'
        }
    }
    return ''
}

function Resolve-SwSessionWorktree {
    param([hashtable]$Context,[string]$Registry)
    # Plan the folder for session start. The caller creates it when exists is false.
    $options = $Context.Options
    $directory = Get-SwSessionDirectory $options.Cwd $Context.StartDirectory
    if ($options.RequestId) {
        $id = Get-SwSessionId $options.RequestId
        if ((Read-SwRegistryFile $Registry).sessions | Where-Object id -eq $id) {
            # A repeated request returns its session, even after the worktree was removed.
            $path = "$((Get-SwWorktreeSet -Directory $directory).root)\$($options.Worktree)"
            return [pscustomobject]@{name=$options.Worktree;path=$path;branch='';exists=$true;note=''}
        }
    }
    $plan = Get-SwWorktreePlan -Name $options.Worktree -Directory $directory
    if (!$plan.exists -and $options.Conversation) {
        throw '2: A conversation belongs to the folder it started in. Leave out --conversation to start in a new worktree.'
    }
    return $plan
}

function Test-SwInsideFolder {
    param([string]$Path,[string]$Folder)
    if ("$Path\".StartsWith("$Folder\",[StringComparison]::OrdinalIgnoreCase)) { return $true }
    # A short name or a link can hide the real location. Git reports the full one.
    if (![IO.Directory]::Exists($Path)) { return $false }
    $top = Get-SwGitRoot -Directory $Path
    return [bool]($top -and "$top\".StartsWith("$Folder\",[StringComparison]::OrdinalIgnoreCase))
}

function Assert-SwWorktreeSettled {
    param([string]$Name,[string]$Path)
    # Git keeps work it set aside for a rebase or merge in the private folder of the worktree.
    # Status does not mention it, and removing the worktree deletes it.
    $private = Invoke-SwWorktreeGit -Arguments 'rev-parse','--absolute-git-dir' -Directory $Path
    $files = Invoke-SwWorktreeGit -Arguments 'ls-files','--stage','-z' -Directory $Path
    if ($private.exitCode -ne 0 -or $files.exitCode -ne 0) { throw '3: Cannot check this worktree for unsaved files, so it was not removed.' }
    $folder = $private.stdout.Trim().Replace('/','\')
    foreach ($item in 'rebase-merge','rebase-apply','MERGE_HEAD','MERGE_AUTOSTASH') {
        if ([IO.Directory]::Exists("$folder\$item") -or [IO.File]::Exists("$folder\$item")) {
            throw "2: Worktree $Name has an unfinished rebase or merge. Finish or abort it first. To see it, run git -C `"$Path`" status"
        }
    }
    # Looking for changes in a submodule would run Git with its settings. Git does not remove such a worktree either.
    $used = [IO.Directory]::Exists("$folder\modules")
    foreach ($match in [regex]::Matches($files.stdout,'(?<=\A|\x00)160000 [^\t]*\t([^\x00]+)')) {
        $place = "\\?\$Path\$($match.Groups[1].Value.Replace('/','\'))"
        if ([IO.Directory]::Exists($place) -and [IO.Directory]::GetFileSystemEntries($place).Count) { $used = $true }
    }
    if ($used) { throw "2: Worktree $Name contains a submodule. Save any work in it, then run git worktree remove --force `"$Path`"" }
}

function Get-SwWorktreeLoss {
    param([string]$Path)
    # Count what removing the folder would destroy. Git itself deletes ignored files without asking.
    # Returns {counts,filtered}.
    $loss = [ordered]@{uncommitted=0;untracked=0;ignored=0;hidden=0}
    $status = Read-SwGitStatus -Directory $Path -Options '--untracked-files=all','--ignored=matching'
    # H marks normal files. Git does not report changes in files with other marks.
    $marks = Invoke-SwWorktreeGit -Arguments 'ls-files','-v','-z' -Directory $Path
    if ($status.exitCode -ne 0 -or $marks.exitCode -ne 0) { throw '3: Cannot check this worktree for unsaved files, so it was not removed.' }
    foreach ($entry in $status.stdout.Split([char]0)) {
        if ($entry.Length -lt 4) { continue }
        switch ($entry.Substring(0,2)) {
            '??' { $loss.untracked++ }
            '!!' { $loss.ignored++ }
            default { $loss.uncommitted++ }
        }
    }
    foreach ($match in [regex]::Matches($marks.stdout,'(?<=\A|\x00)[a-zS] ([^\x00]+)')) {
        # The prefix lets Windows PowerShell see paths longer than 260 characters.
        if ([IO.File]::Exists("\\?\$Path\$($match.Groups[1].Value.Replace('/','\'))")) { $loss.hidden++ }
    }
    return @{counts=$loss;filtered=($status.filtered -and $loss.uncommitted)}
}

function Remove-SwWorktree {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Handles the WhatIf option of the command.')]
    param([hashtable]$Context,[string]$Name,[string]$Directory)
    $set = Get-SwWorktreeSet -Directory $Directory
    $row = $set.rows | Where-Object { $_.managed -and $_.name -eq $Name }
    if (!$row) { throw "2: There is no ShellWave worktree called $Name. Run shellwave worktree list." }
    $path = $row.path
    Assert-SwWorktreeComplete -Row $row
    if ($row.locked) { throw "2: Worktree $Name is locked. To unlock it, run git worktree unlock `"$path`"" }
    if (Test-SwInsideFolder -Path $Context.StartDirectory -Folder $path) { throw "2: You are inside worktree $Name. Go to another folder first, such as $($set.main)" }
    $db = Read-SwRegistryFile (Join-Path $env:LOCALAPPDATA 'ShellWave\cli\sessions.json')
    $snapshot = Get-SwSessionSnapshot $db
    foreach ($item in $db.sessions) {
        $session = Get-SwSessionRow -Record $item -Database $db -Snapshot $snapshot
        if ($session.state -eq 'stopped' -or !(Test-SwInsideFolder -Path $session.cwd -Folder $path)) { continue }
        if ($session.state -eq 'unknown') { throw "3: Session $($session.id) may still use worktree $Name. Check Herdr before retrying." }
        throw "2: Session $($session.id) uses worktree $Name. Close it first."
    }
    if (!$row.branch) {
        # Commits made without a branch disappear with the worktree.
        $holder = Invoke-SwWorktreeGit -Arguments 'for-each-ref','--count=1','--contains',$row.head,'refs/heads','refs/remotes','refs/tags' -Directory $set.main
        if ($holder.exitCode -ne 0 -or !$holder.stdout.Trim()) {
            throw "2: Worktree $Name has commits that are on no branch. To keep them, run git branch NEW-NAME $($row.head.Substring(0,12))"
        }
        $row.branch = "shellwave/$Name"
    }
    $data = @{name=$Name;path=$path;branch=$row.branch}
    if (!$row.missing) {
        $check = Get-SwWorktreeLoss -Path $path
        $loss = $check.counts
        foreach ($key in $loss.Keys) { $data[$key] = $loss[$key] }
        $parts = @($loss.Keys | Where-Object { $loss[$_] } | ForEach-Object { "$($loss[$_]) $_" })
        if ($parts.Count) {
            $text = $parts -join ', '
            $message = "Worktree $Name was not removed. Files or folders that would be lost: $text. Commit, move or delete them first."
            if ($loss.hidden) { $message += ' Hidden files are marked in Git with skip-worktree or assume-unchanged.' }
            else { $message += " To list them, run git -C `"$path`" status --ignored" }
            if ($check.filtered) {
                # That command also lets Git record which files are unchanged.
                $message += ' This project has its own Git filter, which ShellWave does not run, so unchanged files can count as uncommitted. If Git lists none, try again.'
            }
            return New-SwResult worktree 2 $message $data
        }
        Assert-SwWorktreeSettled -Name $Name -Path $path
    }
    $tip = Invoke-SwWorktreeGit -Arguments 'rev-parse','--verify','--quiet','--end-of-options',"refs/heads/$($row.branch)" -Directory $set.main
    $ahead = Get-SwWorktreeAhead -Head $tip.stdout.Trim() -Set $set
    $data.unmerged = $ahead
    $kept = "Branch $($row.branch) still exists. To delete it, run git branch -d $($row.branch)"
    if ($ahead) {
        $kept = "Branch $($row.branch) still exists. Commits the main folder does not have: $ahead. Merge the branch, or delete it and its commits with git branch -D $($row.branch)"
    }
    if ($Context.Options.WhatIf) {
        $data.status = 'planned'
        return New-SwResult worktree 0 "Would remove worktree $Name. Branch $($row.branch) would stay." $data
    }
    # Git checks the status in the worktree once more, so its filters must be off here as well.
    $filters = @(Get-SwGitFilterOverride -Root $(if ($row.missing) { $set.main } else { $path }))
    $gone = Invoke-SwWorktreeGit -Arguments ($filters + @('worktree','remove',$path)) -Directory $set.main -TimeoutSeconds 600 -NoHook
    if ($gone.exitCode -ne 0) {
        if ((Get-SwWorktreeSet -Directory $set.main).rows | Where-Object path -eq $path) {
            return New-SwResult worktree 1 "Git did not remove worktree $Name. It may contain submodules or new files. Check $path" $data
        }
        # Everything was committed, so the files left behind are only copies.
        return New-SwResult worktree 1 "Worktree $Name is removed, but some of its files were in use. Close programs that use them, then delete $path. $kept" $data $true
    }
    # Leave no empty folder beside the project. Windows refuses this while others remain.
    try { [IO.Directory]::Delete($set.root) } catch { Write-Verbose 'The worktree folder is not empty.' }
    New-SwResult worktree 0 "Removed worktree $Name. $kept" $data $true
}

function Invoke-SwWorktree {
    param([hashtable]$Context)
    $options = $Context.Options
    $action = $Context.Operands[0]
    $name = $Context.Operands[1]
    if ($options.Base -and $action -ne 'add') { throw '2: Use --base only with worktree add.' }
    if ($options.Yes -and $action -ne 'remove') { throw '2: Use --yes only with worktree remove.' }
    $directory = Get-SwSessionDirectory $options.Cwd $Context.StartDirectory
    if ($action -eq 'remove') { return Remove-SwWorktree -Context $Context -Name $name -Directory $directory }
    if ($action -eq 'add') {
        $plan = Get-SwWorktreePlan -Name $name -Directory $directory -Base $options.Base
        if ($plan.exists) { throw "2: Worktree $name already exists at $($plan.path). Choose another name." }
        $data = @{name=$name;path=$plan.path;branch=$plan.branch;head=$plan.head;newBranch=$plan.newBranch}
        $kind = if ($plan.newBranch) { 'new' } else { 'existing' }
        $where = "worktree $name on $kind branch $($plan.branch)."
        if ($options.WhatIf) {
            $data.status = 'planned'
            return New-SwResult worktree 0 "Would create $where" $data
        }
        $note = New-SwWorktree -Context $Context -Plan $plan
        return New-SwResult worktree 0 "Created $where$note To work there, run shellwave session start AGENT --worktree $name" $data $true
    }
    $set = Get-SwWorktreeSet -Directory $directory
    foreach ($row in $set.rows) {
        if ($row.missing) { continue }
        # One worktree Git cannot check must not hide the others.
        try {
            $status = Read-SwGitStatus -Directory $row.path -Options '--untracked-files=normal'
            # With a filter of the project turned off, unchanged files can look modified.
            $unsure = $status.filtered -and $status.stdout -and $status.stdout -notmatch '(?<=\A|\x00)(?! M )[^\x00]'
            if ($status.exitCode -eq 0 -and !$unsure) { $row.dirty = [bool]$status.stdout }
        } catch { Write-Verbose 'The state of this worktree is unknown.' }
        if ($row.main) { continue }
        $ahead = Get-SwWorktreeAhead -Head $row.head -Set $set
        if ($null -ne $ahead) { $row.merged = !$ahead }
    }
    $count = @($set.rows | Where-Object managed).Count
    $message = "ShellWave worktrees: $count"
    if (!$count) { $message = 'No ShellWave worktrees yet. Create one with shellwave worktree add NAME' }
    New-SwResult worktree 0 $message @{worktrees=$set.rows;main=$set.main;root=$set.root}
}

function Format-SwWorktreeSummary {
    param($Result,$Capabilities)
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
    # A path alone on its line is easy to copy.
    if ($Result.data.status -or $null -ne $Result.data.newBranch) { Format-SwText -Text "  $($Result.data.path)" -Token dim -Capabilities $Capabilities }
    foreach ($managed in $true,$false) {
        $rows = @($Result.data.worktrees | Where-Object { $_ -and $_.managed -eq $managed })
        if (!$rows.Count) { continue }
        if (!$managed) { ''; Format-SwText -Text 'Not managed by ShellWave' -Token heading -Capabilities $Capabilities }
        foreach ($row in $rows) {
            $words = @(
                if ($row.main) { 'main folder' }
                if ($row.missing) { 'folder missing' }
                elseif ($row.incomplete) { 'not finished' }
                elseif ($row.dirty) { 'uncommitted changes' }
                elseif ($null -ne $row.dirty) { 'clean' }
                else { 'changes unknown' }
                if ($row.locked -and !$row.incomplete) { 'locked' }
                if ($row.merged) { 'merged' } elseif ($null -ne $row.merged) { 'not merged' }
            )
            $branch = if ($row.branch) { $row.branch } else { 'no branch' }
            Format-SwText -Text "  $($row.name)  $branch  $($words -join ', ')" -Token text -Capabilities $Capabilities
            Format-SwText -Text "      $($row.path)" -Token dim -Capabilities $Capabilities
        }
    }
}
