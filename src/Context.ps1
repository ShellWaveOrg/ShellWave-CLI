# shellwave context lists what each agent would load in a folder: instructions,
# MCP servers, skills, commands and subagents. It only looks at files. It never
# starts an agent, follows a link, or keeps a command, address, header or value.
$script:SwContextAgents = 'claude','codex','grok','opencode'

function Get-SwContextHome {
    # One place for the home folder, so tests can use their own.
    [Environment]::GetFolderPath('UserProfile')
}

function Get-SwContextFolder {
    param([string]$Directory)
    # The folder itself, then each folder above it.
    while ($Directory) {
        $Directory
        $Directory = [IO.Path]::GetDirectoryName($Directory)
    }
}

function Get-SwContextSetting {
    param([string]$Name,[string]$Default)
    # Agents let a variable move their settings folder. Ignore network and relative paths.
    $value = [Environment]::GetEnvironmentVariable($Name)
    if ($value -match '^[A-Za-z]:[\\/][^:*?"<>|\x00-\x1f]*\z') { return [IO.Path]::GetFullPath($value).TrimEnd('\') }
    return $Default
}

function Get-SwContextView {
    param([string]$Directory)
    # Everything the four collectors share. Files are parsed once and cached here.
    $user = Get-SwContextHome
    $root = ''
    if (Resolve-SwGit) {
        try {
            $root = [string](Get-SwGitRoot -Directory $Directory)
            if ($root) {
                # Git resolves short names and links. Use its spelling, so the root is always above the folder.
                $prefix = (Invoke-SwGit -Arguments 'rev-parse','--show-prefix' -Directory $Directory).stdout.TrimEnd("`r","`n")
                $Directory = [IO.Path]::Combine($root,$prefix.Replace('/','\')).TrimEnd('\')
                if ($Directory.Length -eq 2) { $Directory += '\' }
            }
        } catch { $root = '' }
    }
    $view = @{
        directory=$Directory; root=$root; repository=[bool]$root; home=$user; folders=@(); cache=@{}
        known=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        claude=(Get-SwContextSetting CLAUDE_CONFIG_DIR "$user\.claude")
        codex=(Get-SwContextSetting CODEX_HOME "$user\.codex")
        grok=(Get-SwContextSetting GROK_HOME "$user\.grok")
        opencode=(Get-SwContextSetting OPENCODE_CONFIG_DIR "$(Get-SwContextSetting XDG_CONFIG_HOME "$user\.config")\opencode")
    }
    # Outside a repository, only the folder itself is the project.
    if (!$root) { $view.root = $Directory }
    $scope = 'project'
    foreach ($folder in Get-SwContextFolder -Directory $Directory) {
        $null = $view.known.Add($folder)
        # Without the last backslash, C:\ joins like any other folder.
        $view.folders += @{path=$folder.TrimEnd('\');scope=$(if ($folder -eq $user) { 'user' } else { $scope });inside=($scope -eq 'project')}
        if ($folder -eq $view.root) { $scope = 'parent' }
    }
    $null = $view.known.Add($user)
    foreach ($name in 'CLAUDE_CONFIG_DIR','CODEX_HOME','GROK_HOME','OPENCODE_CONFIG_DIR','XDG_CONFIG_HOME') {
        # A folder the user chose may itself be a link.
        $folder = Get-SwContextSetting $name ''
        if ($folder) { $null = $view.known.Add($folder) }
    }
    return $view
}

function Get-SwContextLabel {
    param($View,[string]$Path)
    # Show a path from the project, or from ~ for the home folder.
    $sets = @(@($View.root,''),@($View.home,'~\'))
    if ($View.root -eq $View.home) { $sets = @(,$sets[1]) }
    foreach ($set in $sets) {
        $start = $set[0].TrimEnd('\') + '\'
        if ($Path.StartsWith($start,[StringComparison]::OrdinalIgnoreCase)) { return $set[1] + $Path.Substring($start.Length) }
    }
    return $Path
}

function Add-SwContextWarning {
    param($Row,[string]$Text)
    if (!$Row.warnings.Contains($Text)) { $Row.warnings.Add($Text) }
}

function Get-SwContextItem {
    param($Row,[string]$Path)
    # File or folder information, or nothing. A link can lead anywhere and an online-only
    # file would be downloaded, so report those and stop. Check from the top down, because
    # even asking whether a file exists behind a link can contact another computer.
    $parts = [Collections.Generic.Stack[string]]::new()
    try {
        for ($node = $Path; $node -and !$Row.view.known.Contains($node); $node = [IO.Path]::GetDirectoryName($node)) { $parts.Push($node) }
        foreach ($node in $parts) {
            # A missing file or folder has the attributes -1.
            $flags = [int][IO.FileInfo]::new($node).Attributes
            if ($flags -eq -1) { return }
            if ($flags -band 0x441440) {
                $Row.linked = $true
                Add-SwContextWarning $Row "$(Get-SwContextLabel $Row.view $node) is a link or an online-only file. ShellWave did not follow it."
                return
            }
        }
        if ([IO.Directory]::Exists($Path)) { return [IO.DirectoryInfo]::new($Path) }
        if ([IO.File]::Exists($Path)) { return [IO.FileInfo]::new($Path) }
    } catch { Add-SwContextWarning $Row "$(Get-SwContextLabel $Row.view $Path) could not be read." }
}

function Add-SwContextFile {
    param($Row,[string]$Path,[string]$Scope,[string]$Kind='instructions')
    # Returns true when the agent has this file, even if another rule listed it first.
    $item = Get-SwContextItem $Row $Path
    if ($item -isnot [IO.FileInfo]) { return $false }
    if ($Row.seen.Add("file|$Path")) {
        $Row.files.Add([pscustomobject][ordered]@{path=(Get-SwContextLabel $Row.view $Path);scope=$Scope;kind=$Kind;bytes=[long]$item.Length})
    }
    return $true
}

function Add-SwContextName {
    param($Row,[string]$List,[string]$Name,[string]$Scope)
    # The first source to use a name wins, so callers go from high to low priority.
    $clean = Limit-SwText -Text (ConvertTo-SwPlainText -Text $Name) -Limit 100
    if ($clean -and $Row.seen.Add("$List|$clean")) { $Row[$List].Add([pscustomobject][ordered]@{name=$clean;scope=$Scope}) }
}

function Get-SwContextTree {
    param($Row,[string]$Path,[string]$Match='\.md\z',[int]$Depth=0,[switch]$Skill)
    # Named files below a folder as {name,path}. With Skill, folders that hold SKILL.md.
    if ((Get-SwContextItem $Row $Path) -isnot [IO.DirectoryInfo] -or !$Row.seen.Add("tree|$Path")) { return }
    $label = Get-SwContextLabel $Row.view $Path
    $queue = [Collections.Generic.Queue[object]]::new()
    $queue.Enqueue(@{path=$Path;prefix='';level=0})
    $count = 0
    $links = 0
    while ($queue.Count) {
        $folder = $queue.Dequeue()
        try { $children = @([IO.DirectoryInfo]::new($folder.path).EnumerateFileSystemInfos() | Select-Object -First 501 | Sort-Object Name) }
        catch { Add-SwContextWarning $Row "$label could not be read completely."; continue }
        foreach ($child in $children) {
            if (++$count -gt 500) {
                Add-SwContextWarning $Row "$label has more than 500 entries. The list is not complete."
                return
            }
            $isFolder = $child -is [IO.DirectoryInfo]
            $wanted = !$isFolder -and $Match -and $child.Name -match $Match -and (!$Skill -or !$folder.level)
            if (!$isFolder -and !$wanted) { continue }
            if ([int]$child.Attributes -band 0x441440) { $links++; continue }
            $name = $folder.prefix + $child.Name
            if ($wanted) { [pscustomobject]@{name=($name -replace '\.[^.]+\z','');path=$child.FullName} }
            elseif ($Skill -and (Get-SwContextItem $Row "$($child.FullName)\SKILL.md") -is [IO.FileInfo]) {
                [pscustomobject]@{name=$name;path="$($child.FullName)\SKILL.md"}
            } elseif ($folder.level -lt $Depth) { $queue.Enqueue(@{path=$child.FullName;prefix="$name/";level=$folder.level + 1}) }
        }
    }
    if ($links) { Add-SwContextWarning $Row "$label holds links or online-only files ($links). ShellWave did not follow them." }
}

function Read-SwContextFile {
    param($Row,[string]$Path,[ValidateSet('json','toml')][string]$Format)
    # Returns the parsed settings, or nothing. A broken file is worth a warning, not a failure.
    if ((Get-SwContextItem $Row $Path) -isnot [IO.FileInfo]) { return }
    if (!$Row.view.cache.ContainsKey($Path)) {
        $entry = @{value=$null;problem=''}
        $text = $null
        try { $text = Read-SwTextFile -Path $Path -Limit $(if ($Format -eq 'json') { 16MB } else { 1MB }) }
        catch { $entry.problem = 'could not be read, or is too large' }
        if ($null -ne $text) {
            # The parser error can quote the file, so it is dropped.
            try { $entry.value = if ($Format -eq 'json') { ConvertFrom-SwContextJson -Text $text } else { ConvertFrom-SwContextToml -Text $text } }
            catch { $entry.problem = "is not valid $($Format.ToUpperInvariant())" }
        }
        $Row.view.cache[$Path] = $entry
    }
    $entry = $Row.view.cache[$Path]
    if ($entry.problem) { Add-SwContextWarning $Row "$(Get-SwContextLabel $Row.view $Path) $($entry.problem). Its settings are not listed." }
    return $entry.value
}

function ConvertFrom-SwContextJson {
    param([string]$Text)
    # ConvertFrom-Json rejects comments in 5.1 and keys that differ only by case, which
    # ~/.claude.json often has. The .NET reader maps JSON to XML elements and accepts both
    # once comments and trailing commas are gone. Keep only the sections this view uses.
    $keep = 'mcpServers','projects','hooks','disabledMcpjsonServers','mcp','instructions','plugin','plugins','command','commands','agent','agents'
    $string = '("[^"\\]*(?:\\.[^"\\]*)*")'
    $Text = [regex]::Replace($Text,"(?s)$string|//[^\r\n]*|/\*.*?\*/",'$1')
    # The reader accepts a file that ends early, so compare the brackets first.
    $bare = [regex]::Replace($Text,"(?s)$string",'')
    foreach ($pair in '{}','[]') { if ($bare.Split($pair[0]).Count -ne $bare.Split($pair[1]).Count) { throw 'Unfinished file.' } }
    $Text = [regex]::Replace($Text,"(?s)$string|,(?=\s*[}\]])",'$1')
    Add-Type -AssemblyName System.Runtime.Serialization
    $quota = [Xml.XmlDictionaryReaderQuotas]::new()
    foreach ($name in 'MaxStringContentLength','MaxArrayLength','MaxBytesPerRead','MaxNameTableCharCount') { $quota.$name = [int]::MaxValue }
    $quota.MaxDepth = 64
    $reader = [Runtime.Serialization.Json.JsonReaderWriterFactory]::CreateJsonReader([Text.Encoding]::UTF8.GetBytes($Text),$quota)
    try {
        $document = [Xml.XmlDocument]::new()
        $top = $document.CreateElement('root')
        $null = $reader.MoveToContent()
        if ($reader.GetAttribute('type') -ne 'object') { throw 'Expected an object.' }
        $null = $reader.Read()
        while ($reader.NodeType -eq [Xml.XmlNodeType]::Element) {
            if ($reader.LocalName -cin $keep) { $null = $top.AppendChild($document.ReadNode($reader)) } else { $reader.Skip() }
        }
        # Reading on finds text after the object.
        while ($reader.Read()) { continue }
        return $top
    } finally { $reader.Dispose() }
}

function Get-SwContextNode {
    param($Node,[string]$Name)
    # Child entries as {name,node}. PowerShell lets element names hide XML properties,
    # and a file chooses those names, so only call methods here.
    if ($null -eq $Node) { return }
    $count = 0
    foreach ($child in $Node.get_ChildNodes()) {
        if ($child -isnot [Xml.XmlElement]) { continue }
        # Keys that are not XML names arrive in an attribute.
        $key = if ($child.HasAttribute('item')) { $child.GetAttribute('item') } else { $child.get_LocalName() }
        if ($Name -and $key -cne $Name) { continue }
        if (++$count -gt 5000) { return }
        [pscustomobject]@{name=$key;node=$child}
    }
}

function Get-SwContextValue {
    param($Node,[string]$Name)
    # The text of one simple value. The last duplicate wins, as in the agents.
    $entry = Get-SwContextNode $Node $Name | Select-Object -Last 1
    if ($entry -and $entry.node.GetAttribute('type') -notin 'object','array') { return $entry.node.get_InnerText() }
}

function ConvertFrom-SwContextToml {
    param([string]$Text)
    # A small part of TOML: tables, dotted keys, strings and arrays. It keeps server names,
    # which kind of server each is, and three Codex settings. Everything else is dropped.
    $data = @{servers=[ordered]@{};hooks=$false;limit=0;fallback=@()}
    $quoted = '"[^"\\\n]*(?:\\.[^"\\\n]*)*"|''[^''\n]*'''
    $Text = [regex]::Replace($Text.Replace("`r`n","`n"),"(?s)`"`"`".*?`"`"`"|'''.*?'''|($quoted)|#[^\n]*",'$1')
    $key = "(?:[A-Za-z0-9_-]+|$quoted)"
    $keys = "$key(?:\s*\.\s*$key)*"
    $table = @()
    $path = @()
    $value = ''
    $depth = 0
    foreach ($line in $Text.Split("`n")) {
        $line = $line.Trim()
        if (!$line) { continue }
        $bare = [regex]::Replace($line,$quoted,'""')
        if ($depth) { $value += " $line" }
        elseif ($line -match "\A(\[\[?)\s*($keys)\s*(\]\]?)\z" -and $Matches[1].Length -eq $Matches[3].Length) {
            $table = @([regex]::Matches($Matches[2],$key) | ForEach-Object { $_.Value.Trim('"','''') })
            Add-SwContextToml -Data $data -Path $table
            continue
        } elseif ($line -match "\A($keys)\s*=\s*(.*)\z") {
            $value = $Matches[2]
            $path = $table + @([regex]::Matches($Matches[1],$key) | ForEach-Object { $_.Value.Trim('"','''') })
        } else { throw 'Expected a table or a key.' }
        # A value can continue on the next lines until its brackets close.
        $depth += [regex]::Matches($bare,'[\[{]').Count - [regex]::Matches($bare,'[\]}]').Count
        if ($depth -lt 0 -or $bare.Replace('""','') -match '["'']') { throw 'Unbalanced value.' }
        if (!$depth) { Add-SwContextToml -Data $data -Path $path -Value $value }
    }
    if ($depth) { throw 'Unfinished value.' }
    return $data
}

function Add-SwContextToml {
    param($Data,[string[]]$Path,[string]$Value)
    if ($Path[0] -ceq 'hooks') { $Data.hooks = $true }
    if ($Path.Count -eq 1 -and $Path[0] -ceq 'project_doc_max_bytes') {
        $number = 0
        if ([int]::TryParse($Value.Replace('_',''),[ref]$number)) { $Data.limit = $number }
    }
    if ($Path.Count -eq 1 -and $Path[0] -ceq 'project_doc_fallback_filenames') {
        $Data.fallback = @([regex]::Matches($Value,'["'']([^"''\\/:*?<>|]{1,100})["'']') | ForEach-Object { $_.Groups[1].Value })
    }
    if ($Path[0] -cne 'mcp_servers' -or $Path.Count -lt 2) { return }
    if (!$Data.servers.Contains($Path[1])) { $Data.servers[$Path[1]] = @{command=$false;url=$false;off=$false} }
    $server = $Data.servers[$Path[1]]
    # NAME = { command = "..." } holds the same keys on one line. Blank strings first, so arguments are not read as keys.
    $words = [regex]::Replace($Value,'"[^"\\]*(?:\\.[^"\\]*)*"|''[^'']*''','""')
    if ($Path.Count -eq 3) { $words = "$($Path[2]) = $words" } elseif ($Path.Count -gt 3) { return }
    if ($words -match '(?:\A|[{,\s])command\s*=') { $server.command = $true }
    if ($words -match '(?:\A|[{,\s])url\s*=') { $server.url = $true }
    if ($words -match '(?:\A|[{,\s])enabled\s*=\s*false') { $server.off = $true }
}

function Add-SwContextServer {
    param($Row,[string]$Name,[string]$Transport,[string]$Scope,[string]$File,[bool]$Off)
    # A server that is turned off still replaces one with the same name in a lower layer.
    $clean = Limit-SwText -Text (ConvertTo-SwPlainText -Text $Name) -Limit 100
    if (!$clean -or !$Row.seen.Add("mcp|$clean") -or $Off) { return }
    $Row.mcp.Add([pscustomobject][ordered]@{name=$clean;transport=$Transport;scope=$Scope})
    if ($Transport -eq 'stdio' -and $Scope -in 'project','parent') {
        Add-SwContextWarning $Row "MCP servers in $(Get-SwContextLabel $Row.view $File) start programs on this computer. Check that file before you open this folder."
    }
}

function Add-SwContextJsonServer {
    param($Row,$Node,[string]$Scope,[string]$File,[string[]]$Blocked=@())
    foreach ($entry in @(Get-SwContextNode $Node)) {
        if ($entry.node.GetAttribute('type') -ne 'object') { continue }
        $type = [string](Get-SwContextValue $entry.node type)
        # Print a known word only. The value comes from the file.
        $transport = switch ($type) {
            { $_ -in 'stdio','local' } { 'stdio' }
            { $_ -in 'http','remote','streamable-http','streamableHttp' } { 'http' }
            { $_ -in 'sse','ws' } { $_.ToLowerInvariant() }
            default {
                # Also covers a group of servers or another setting that OpenCode keeps beside them.
                if (@(Get-SwContextNode $entry.node command).Count) { 'stdio' } elseif (@(Get-SwContextNode $entry.node url).Count) { 'http' } else { 'unknown' }
            }
        }
        $off = $entry.name -cin $Blocked
        if ($Row.agent -eq 'opencode') {
            if ($transport -eq 'unknown') { continue }
            $off = (Get-SwContextValue $entry.node disabled) -eq 'true' -or (Get-SwContextValue $entry.node enabled) -eq 'false'
        }
        Add-SwContextServer $Row $entry.name -Transport $transport -Scope $Scope -File $File -Off $off
    }
}

function Add-SwContextTomlServer {
    param($Row,[string]$Path,[string]$Scope)
    $data = Read-SwContextFile $Row $Path -Format toml
    foreach ($name in $data.servers.Keys) {
        $server = $data.servers[$name]
        $transport = if ($server.command) { 'stdio' } elseif ($server.url) { 'http' } else { 'unknown' }
        Add-SwContextServer $Row $name -Transport $transport -Scope $Scope -File $Path -Off $server.off
    }
    return $data
}

function Add-SwContextHook {
    param($Row,[string]$Path,[string]$Scope)
    # Agents run hooks without asking each time. The user's own hooks need no warning.
    if ($Scope -notin 'project','parent') { return }
    $data = Read-SwContextFile $Row $Path -Format json
    $hooks = Get-SwContextNode $data hooks | Select-Object -Last 1
    if ($hooks -and @(Get-SwContextNode $hooks.node).Count) { Add-SwContextHookWarning $Row $Path }
}

function Add-SwContextHookWarning {
    param($Row,[string]$Path)
    Add-SwContextWarning $Row "Hooks in $(Get-SwContextLabel $Row.view $Path) can run programs. Check them before you open this folder."
}

function Add-SwContextImport {
    param($Row,[string]$Path,[string]$Scope,[int]$Level=0)
    # CLAUDE.md can pull in other files with @path. Follow only Markdown and text files
    # inside the project or the Claude folder, so a line in a file cannot aim this at a secret.
    if ($Level -gt 4) { return }
    try { $text = Read-SwTextFile -Path $Path }
    catch { Add-SwContextWarning $Row "$(Get-SwContextLabel $Row.view $Path) could not be read. Its imports are not listed."; return }
    $text = [regex]::Replace($text,'(?s)```.*?```|`[^`\r\n]*`','')
    foreach ($found in @([regex]::Matches($text,'(?m)(?:^|\s)@([^\s@]{1,300})') | Select-Object -First 50)) {
        $name = $found.Groups[1].Value.TrimEnd('.',',',';',':',')').Replace('/','\')
        if ($name -notmatch '\.(md|txt)\z' -or $name -match '^\\|[*?"<>|\x00-\x1f]') { continue }
        if ($name.StartsWith('~\')) { $name = $Row.view.home + $name.Substring(1) }
        try { $target = [IO.Path]::GetFullPath([IO.Path]::Combine([IO.Path]::GetDirectoryName($Path),$name)) } catch { continue }
        $inside = $Row.view.root,$Row.view.claude | Where-Object { $target.StartsWith($_.TrimEnd('\') + '\',[StringComparison]::OrdinalIgnoreCase) }
        if (!$inside -or $Row.seen.Contains("file|$target")) { continue }
        if (Add-SwContextFile $Row $target -Scope $Scope -Kind import) { Add-SwContextImport $Row $target -Scope $Scope -Level ($Level + 1) }
    }
}

function Get-SwContextFrontName {
    param([string]$Path,[string]$Default)
    # Claude Code names a subagent by its name field. Accept a plain name only.
    try { $text = Read-SwTextFile -Path $Path -Limit 256KB } catch { return $Default }
    if ($text -match '\A---\r?\n(?s:(.*?))\r?\n---' -and $Matches[1] -match '(?m)^name:[ \t]*["'']?([A-Za-z0-9][\w.:-]{0,63})["'']?[ \t]*\r?$') { return $Matches[1] }
    return $Default
}

function Add-SwContextClaude {
    param($Row)
    $folders = $Row.view.folders
    # Broad to specific, the order Claude Code reads them in.
    if (Add-SwContextFile $Row "$($Row.view.claude)\CLAUDE.md" -Scope user) { Add-SwContextImport $Row "$($Row.view.claude)\CLAUDE.md" -Scope user }
    foreach ($rule in Get-SwContextTree $Row "$($Row.view.claude)\rules" -Depth 4) { $null = Add-SwContextFile $Row $rule.path -Scope user -Kind rule }
    $own = $false
    for ($i = $folders.Count - 1; $i -ge 0; $i--) {
        $base = $folders[$i].path
        # Claude Code does not read the top folder of a drive.
        if ($base.Length -eq 2 -and $i) { continue }
        foreach ($name in 'CLAUDE.md','.claude\CLAUDE.md','CLAUDE.local.md') {
            $path = "$base\$name"
            if ($Row.seen.Contains("file|$path")) { continue }
            $scope = if ($name -eq 'CLAUDE.local.md') { 'local' } else { $folders[$i].scope }
            if (Add-SwContextFile $Row $path -Scope $scope) { $own = $true; Add-SwContextImport $Row $path -Scope $scope }
        }
        foreach ($rule in Get-SwContextTree $Row "$base\.claude\rules" -Depth 4) { $null = Add-SwContextFile $Row $rule.path -Scope $folders[$i].scope -Kind rule }
    }
    for ($i = $folders.Count - 1; $i -ge 0; $i--) {
        foreach ($name in 'AGENTS.md','.claude\AGENTS.md') {
            $path = "$($folders[$i].path)\$name"
            if (!$own) {
                if (Add-SwContextFile $Row $path -Scope $folders[$i].scope) {
                    Add-SwContextWarning $Row 'Claude Code reads AGENTS.md from version 2.1.277. An older version needs a CLAUDE.md with the line @AGENTS.md.'
                }
            } elseif ($folders[$i].inside -and !$Row.seen.Contains("file|$path") -and (Get-SwContextItem $Row $path) -is [IO.FileInfo]) {
                Add-SwContextWarning $Row "Claude Code does not read $(Get-SwContextLabel $Row.view $path) here, because a CLAUDE.md exists. Import it with a line such as @AGENTS.md in CLAUDE.md."
            }
        }
    }

    $project = @($folders | Where-Object inside)
    $blocked = @()
    foreach ($folder in $project) {
        foreach ($name in 'settings.local.json','settings.json') {
            $path = "$($folder.path)\.claude\$name"
            Add-SwContextHook $Row $path -Scope $folder.scope
            $blocked += Get-SwContextBlocked $Row $path
        }
    }
    $blocked += Get-SwContextBlocked $Row "$($Row.view.claude)\settings.json"
    # This file also holds account details. Only the names and types of servers are used.
    $state = "$($Row.view.home)\.claude.json"
    if ($Row.view.claude -ne "$($Row.view.home)\.claude") { $state = "$($Row.view.claude)\.claude.json" }
    $data = Read-SwContextFile $Row $state -Format json
    foreach ($entry in @(Get-SwContextNode $data projects | ForEach-Object { Get-SwContextNode $_.node })) {
        if ($entry.name.Replace('/','\').TrimEnd('\') -notin $Row.view.directory.TrimEnd('\'),$Row.view.root.TrimEnd('\')) { continue }
        foreach ($servers in Get-SwContextNode $entry.node mcpServers) { Add-SwContextJsonServer $Row $servers.node -Scope local -File $state }
    }
    foreach ($folder in $project) {
        foreach ($servers in Get-SwContextNode (Read-SwContextFile $Row "$($folder.path)\.mcp.json" -Format json) mcpServers) {
            Add-SwContextJsonServer $Row $servers.node -Scope $folder.scope -File "$($folder.path)\.mcp.json" -Blocked $blocked
        }
    }
    foreach ($servers in Get-SwContextNode $data mcpServers) { Add-SwContextJsonServer $Row $servers.node -Scope user -File $state }

    # A personal skill wins over a project skill. For subagents it is the reverse.
    $user = @{path=$Row.view.home;scope='user';claude=$Row.view.claude}
    $levels = @($project | ForEach-Object { @{scope=$_.scope;claude="$($_.path)\.claude"} })
    foreach ($level in @($user) + $levels) {
        foreach ($skill in Get-SwContextTree $Row "$($level.claude)\skills" -Match '' -Skill) { Add-SwContextName $Row skills -Name $skill.name -Scope $level.scope }
        foreach ($file in Get-SwContextTree $Row "$($level.claude)\commands" -Depth 4) { Add-SwContextName $Row commands -Name $file.name.Replace('/',':') -Scope $level.scope }
    }
    foreach ($level in $levels + @($user)) {
        foreach ($file in Get-SwContextTree $Row "$($level.claude)\agents" -Depth 4) {
            Add-SwContextName $Row subagents -Name (Get-SwContextFrontName -Path $file.path -Default ($file.name -replace '^.*/','')) -Scope $level.scope
        }
    }
}

function Get-SwContextBlocked {
    param($Row,[string]$Path)
    # Names of .mcp.json servers the user turned down.
    foreach ($list in Get-SwContextNode (Read-SwContextFile $Row $Path -Format json) disabledMcpjsonServers) {
        foreach ($entry in Get-SwContextNode $list.node) { $entry.node.get_InnerText() }
    }
}

function Add-SwContextCodex {
    param($Row)
    $project = @($Row.view.folders | Where-Object inside)
    $limit = 32KB
    foreach ($folder in $project) {
        $path = "$($folder.path)\.codex\config.toml"
        $data = Add-SwContextTomlServer $Row $path -Scope $folder.scope
        if ($data -and $folder.scope -eq 'project') {
            Add-SwContextWarning $Row "Codex uses $(Get-SwContextLabel $Row.view $path) only after you trust this folder."
            if ($data.hooks) { Add-SwContextHookWarning $Row $path }
        }
        Add-SwContextHook $Row "$($folder.path)\.codex\hooks.json" -Scope $folder.scope
    }
    $settings = Add-SwContextTomlServer $Row "$($Row.view.codex)\config.toml" -Scope user
    if ($settings.limit -gt 0) { $limit = $settings.limit }

    # One file per folder. Codex skips empty files.
    $names = 'AGENTS.override.md','AGENTS.md'
    foreach ($name in $names) { if (Add-SwContextCodexFile $Row "$($Row.view.codex)\$name" -Scope user) { break } }
    $start = $Row.files.Count
    if ($settings) { $names += $settings.fallback }
    for ($i = $project.Count - 1; $i -ge 0; $i--) {
        foreach ($name in $names) { if (Add-SwContextCodexFile $Row "$($project[$i].path)\$name" -Scope $project[$i].scope) { break } }
    }
    $total = 0
    for ($i = $start; $i -lt $Row.files.Count; $i++) { $total += $Row.files[$i].bytes }
    if ($total -gt $limit) {
        Add-SwContextWarning $Row "Project instructions add up to $(Format-SwContextSize $total). Codex reads about $(Format-SwContextSize $limit), so the end may be left out."
    }

    foreach ($folder in $project) {
        foreach ($skill in Get-SwContextTree $Row "$($folder.path)\.agents\skills" -Match '' -Skill) { Add-SwContextName $Row skills -Name $skill.name -Scope $folder.scope }
        foreach ($file in Get-SwContextTree $Row "$($folder.path)\.codex\agents" -Match '\.toml\z') { Add-SwContextName $Row subagents -Name $file.name -Scope $folder.scope }
    }
    foreach ($skill in Get-SwContextTree $Row "$($Row.view.home)\.agents\skills" -Match '' -Skill) { Add-SwContextName $Row skills -Name $skill.name -Scope user }
    foreach ($file in Get-SwContextTree $Row "$($Row.view.codex)\agents" -Match '\.toml\z') { Add-SwContextName $Row subagents -Name $file.name -Scope user }
}

function Add-SwContextCodexFile {
    param($Row,[string]$Path,[string]$Scope)
    $item = Get-SwContextItem $Row $Path
    if ($item -isnot [IO.FileInfo] -or !$item.Length) { return $false }
    return Add-SwContextFile $Row $Path -Scope $Scope
}

function Add-SwContextGrok {
    param($Row)
    # Grok also reads the files of Claude Code and Cursor.
    $project = @($Row.view.folders | Where-Object inside)
    $user = $Row.view.grok,"$($Row.view.home)\.claude","$($Row.view.home)\.cursor"
    $names = 'AGENTS.md','AGENT.md','CLAUDE.md','CLAUDE.local.md'
    foreach ($base in $user) {
        foreach ($name in $names) { $null = Add-SwContextFile $Row "$base\$name" -Scope user }
        foreach ($rule in Get-SwContextTree $Row "$base\rules" -Match '\.mdc?\z') { $null = Add-SwContextFile $Row $rule.path -Scope user -Kind rule }
    }
    for ($i = $project.Count - 1; $i -ge 0; $i--) {
        $base = $project[$i].path
        foreach ($name in $names) {
            $scope = if ($name -eq 'CLAUDE.local.md') { 'local' } else { $project[$i].scope }
            if ((Add-SwContextFile $Row "$base\$name" -Scope $scope) -and $scope -eq 'local') {
                Add-SwContextWarning $Row 'Grok skips files that Git ignores, which often includes CLAUDE.local.md. ShellWave does not check that.'
            }
        }
        foreach ($folder in '.grok','.claude','.cursor') {
            $match = if ($folder -eq '.cursor') { '\.mdc?\z' } else { '\.md\z' }
            foreach ($rule in Get-SwContextTree $Row "$base\$folder\rules" -Match $match) { $null = Add-SwContextFile $Row $rule.path -Scope $project[$i].scope -Kind rule }
        }
    }

    foreach ($folder in $project) { $null = Add-SwContextTomlServer $Row "$($folder.path)\.grok\config.toml" -Scope $folder.scope }
    $null = Add-SwContextTomlServer $Row "$($Row.view.grok)\config.toml" -Scope user
    $sources = @(@{path="$($Row.view.home)\.claude.json";scope='user'})
    foreach ($folder in $project) { $sources += @{path="$($folder.path)\.cursor\mcp.json";scope=$folder.scope} }
    $sources += @{path="$($Row.view.home)\.cursor\mcp.json";scope='user'}
    foreach ($folder in $project) { $sources += @{path="$($folder.path)\.mcp.json";scope=$folder.scope} }
    foreach ($source in $sources) {
        foreach ($servers in Get-SwContextNode (Read-SwContextFile $Row $source.path -Format json) mcpServers) {
            Add-SwContextJsonServer $Row $servers.node -Scope $source.scope -File $source.path
        }
    }

    $levels = @($project | ForEach-Object { @{base=$_.path;grok="$($_.path)\.grok";scope=$_.scope} }) + @(@{base=$Row.view.home;grok=$Row.view.grok;scope='user'})
    $trust = $false
    foreach ($level in $levels) {
        $before = $Row.skills.Count
        foreach ($folder in $level.grok,"$($level.base)\.agents","$($level.base)\.claude","$($level.base)\.cursor") {
            foreach ($skill in Get-SwContextTree $Row "$folder\skills" -Match '' -Skill) { Add-SwContextName $Row skills -Name $skill.name -Scope $level.scope }
        }
        foreach ($folder in $level.grok,"$($level.base)\.claude","$($level.base)\.agents") {
            foreach ($file in Get-SwContextTree $Row "$folder\commands") { Add-SwContextName $Row commands -Name $file.name -Scope $level.scope }
        }
        foreach ($file in Get-SwContextTree $Row "$($level.grok)\agents") { Add-SwContextName $Row subagents -Name $file.name -Scope $level.scope }
        if ($level.scope -eq 'project') {
            if ($Row.skills.Count -gt $before) { $trust = $true }
            if (@(Get-SwContextTree $Row "$($level.grok)\hooks" -Match '.').Count) { $trust = $true; Add-SwContextHookWarning $Row "$($level.grok)\hooks" }
            foreach ($name in '.claude\settings.json','.cursor\hooks.json') { Add-SwContextHook $Row "$($level.base)\$name" -Scope project }
        }
    }
    if ($trust) { Add-SwContextWarning $Row 'Grok skips project skills and hooks until you trust this folder.' }
}

function Add-SwContextOpenCode {
    param($Row)
    $folders = $Row.view.folders
    if (!(Add-SwContextFile $Row "$($Row.view.opencode)\AGENTS.md" -Scope user)) { $null = Add-SwContextFile $Row "$($Row.view.home)\.claude\CLAUDE.md" -Scope user }
    # Inside the home folder OpenCode looks up to it. Elsewhere it stops at the project.
    $reach = 0
    while ($reach -lt $folders.Count -and $folders[$reach].path -ne $Row.view.home) { $reach++ }
    if ($reach -eq $folders.Count) { $reach = @($folders | Where-Object inside).Count - 1 }
    for ($i = $reach; $i -ge 0; $i--) {
        foreach ($name in 'AGENTS.md','CLAUDE.md') {
            if (Add-SwContextFile $Row "$($folders[$i].path)\$name" -Scope $folders[$i].scope) { break }
        }
    }

    $sources = @()
    foreach ($prefix in '.opencode\','') {
        foreach ($folder in $folders) {
            foreach ($name in 'opencode.jsonc','opencode.json') { $sources += @{path="$($folder.path)\$prefix$name";scope=$folder.scope} }
        }
    }
    foreach ($name in 'opencode.jsonc','opencode.json') { $sources += @{path="$($Row.view.opencode)\$name";scope='user'} }
    foreach ($source in $sources) {
        $data = Read-SwContextFile $Row $source.path -Format json
        if ($null -eq $data) { continue }
        foreach ($servers in Get-SwContextNode $data mcp) {
            # Version 2 groups servers under mcp.servers. Version 1 puts them directly under mcp.
            foreach ($group in @(Get-SwContextNode $servers.node servers) + $servers) {
                Add-SwContextJsonServer $Row $group.node -Scope $source.scope -File $source.path
            }
        }
        foreach ($pair in @('command','commands'),@('commands','commands'),@('agent','subagents'),@('agents','subagents')) {
            foreach ($list in Get-SwContextNode $data $pair[0]) {
                foreach ($entry in Get-SwContextNode $list.node) { Add-SwContextName $Row $pair[1] -Name $entry.name -Scope $source.scope }
            }
        }
        if (Get-SwContextNode $data instructions) { Add-SwContextWarning $Row "$(Get-SwContextLabel $Row.view $source.path) names more instruction files. They are not listed here." }
        if ($source.scope -ne 'user' -and @('plugin','plugins' | ForEach-Object { Get-SwContextNode $data $_ } | ForEach-Object { Get-SwContextNode $_.node }).Count) {
            Add-SwContextWarning $Row "Plugins in $(Get-SwContextLabel $Row.view $source.path) run code. Check them before you open this folder."
        }
    }

    foreach ($folder in $folders) {
        $base = $folder.path
        Add-SwContextOpenCodeFolder $Row "$base\.opencode" -Scope $folder.scope
        foreach ($name in '.claude','.agents') {
            foreach ($skill in Get-SwContextTree $Row "$base\$name\skills" -Depth 5 -Skill) { Add-SwContextName $Row skills -Name $skill.name -Scope $folder.scope }
        }
        if ($folder.scope -ne 'user' -and @(Get-SwContextTree $Row "$base\.opencode\plugins" -Match '.').Count) {
            Add-SwContextWarning $Row "Plugins in $(Get-SwContextLabel $Row.view "$base\.opencode\plugins") run code. Check them before you open this folder."
        }
    }
    Add-SwContextOpenCodeFolder $Row $Row.view.opencode -Scope user
    foreach ($name in '.claude','.agents') {
        foreach ($skill in Get-SwContextTree $Row "$($Row.view.home)\$name\skills" -Depth 5 -Skill) { Add-SwContextName $Row skills -Name $skill.name -Scope user }
    }
}

function Add-SwContextOpenCodeFolder {
    param($Row,[string]$Path,[string]$Scope)
    foreach ($skill in Get-SwContextTree $Row "$Path\skills" -Depth 5 -Skill) { Add-SwContextName $Row skills -Name $skill.name -Scope $Scope }
    foreach ($name in 'commands','command') {
        foreach ($file in Get-SwContextTree $Row "$Path\$name" -Depth 4) { Add-SwContextName $Row commands -Name $file.name -Scope $Scope }
    }
    foreach ($file in Get-SwContextTree $Row "$Path\agents") { Add-SwContextName $Row subagents -Name $file.name -Scope $Scope }
}

function Invoke-SwContext {
    param([hashtable]$Context)
    $agent = $Context.Options.Agent
    if ($agent -and $agent -notin $script:SwContextAgents) { throw '2: This view covers claude, codex, grok and opencode.' }
    $directory = Get-SwSessionDirectory $Context.Options.Cwd $Context.StartDirectory
    $view = Get-SwContextView -Directory $directory
    $rows = @()
    $without = @()
    foreach ($name in $script:SwContextAgents) {
        if ($agent -and $name -ne $agent) { continue }
        $row = @{agent=$name;view=$view;linked=$false;warnings=[Collections.Generic.List[string]]::new();seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)}
        foreach ($list in 'files','mcp','skills','commands','subagents') { $row[$list] = [Collections.Generic.List[object]]::new() }
        $path = Resolve-SwAgent -Agent $name
        switch ($name) {
            'claude' { Add-SwContextClaude $row }
            'codex' { Add-SwContextCodex $row }
            'grok' { Add-SwContextGrok $row }
            'opencode' {
                Add-SwContextOpenCode $row
                if ($path -match '\\opencode-ai\\') { Add-SwContextWarning $row 'This list follows OpenCode 2. OpenCode 1 can load fewer instruction files.' }
            }
        }
        if (($path -or $agent) -and $view.root -ne $view.home -and !$row.linked -and !@($row.files | Where-Object { $_.scope -in 'project','local' }).Count) {
            $file = if ($name -eq 'claude' -and ($agent -or @($row.files | Where-Object scope -eq 'parent').Count)) { 'CLAUDE.md' } else { 'AGENTS.md' }
            $without += @{agent=$name;file=$file}
        }
        $rows += [pscustomobject][ordered]@{
            agent=$name; installed=[bool]$path; files=$row.files.ToArray(); mcp=$row.mcp.ToArray(); skills=$row.skills.ToArray()
            commands=$row.commands.ToArray(); subagents=$row.subagents.ToArray(); warnings=$row.warnings.ToArray()
        }
    }
    $hint = ''
    # A CLAUDE.md in a parent folder makes Claude Code ignore AGENTS.md.
    foreach ($file in 'AGENTS.md','CLAUDE.md') {
        $labels = @($without | Where-Object { $_.file -eq $file } | ForEach-Object { Get-SwAgentLabel $_.agent })
        if (!$labels.Count) { continue }
        $list = $labels[-1]
        if ($labels.Count -gt 1) { $list = "$($labels[0..($labels.Count - 2)] -join ', ') and $list" }
        $hint = "$hint No project instructions for $list. Create $file in the project folder to add some.".Trim()
    }
    $data = [pscustomobject][ordered]@{directory=$view.directory;root=$view.root;repository=$view.repository;agents=$rows;hint=$hint}
    New-SwResult -Command context -ExitCode 0 -Message "Agent files for $($view.directory)" -Data $data
}

function Format-SwContextSize {
    param([long]$Bytes)
    if ($Bytes -lt 1KB) { return "$Bytes B" }
    return [string]::Format([Globalization.CultureInfo]::InvariantCulture,'{0:0.#} KB',$Bytes / 1KB)
}

function Split-SwContextLine {
    param([string]$Text,[int]$Width,[string]$Separator=' ')
    # Break between words only, so names and paths stay easy to copy.
    $line = ''
    foreach ($part in $Text -split [regex]::Escape($Separator)) {
        $next = if ($line) { "$line$Separator$part" } else { $part }
        if ($line -and (Get-SwTextWidth -Text $next) -gt $Width) {
            "$line$($Separator.TrimEnd())"
            $next = $part
        }
        $line = $next
    }
    $line
}

function Format-SwContextSummary {
    param($Result,$Capabilities)
    $data = $Result.data
    $width = [Math]::Max(60,[Math]::Min(100,[int]$Capabilities.width)) - 1
    Format-SwText -Text $Result.message -Token heading -Capabilities $Capabilities
    if (!$data.repository) { Format-SwText -Text 'Not a Git repository. Only this folder counts as the project.' -Token dim -Capabilities $Capabilities }
    elseif ($data.root -ne $data.directory) { Format-SwText -Text "Project root $($data.root)" -Token dim -Capabilities $Capabilities }
    $missing = @()
    foreach ($agent in $data.agents) {
        if (!$agent.installed -and $data.agents.Count -gt 1) { $missing += Get-SwAgentLabel $agent.agent; continue }
        ''
        $title = Get-SwAgentLabel $agent.agent
        if (!$agent.installed) { $title += ' (not installed)' }
        Format-SwText -Text $title -Token accent -Capabilities $Capabilities
        $label = 'Instructions'
        foreach ($file in $agent.files) {
            $note = if ($file.kind -eq 'import') { ' (imported)' } else { '' }
            ConvertTo-SwPlainText -Text ('  {0,-13} {1,-8} {2,8}  {3}{4}' -f $label,$file.scope,(Format-SwContextSize $file.bytes),$file.path,$note)
            $label = ''
        }
        if (!$agent.files.Count) { '  Instructions  none' }
        foreach ($list in @('MCP servers','mcp'),@('Skills','skills'),@('Commands','commands'),@('Subagents','subagents')) {
            $label = $list[0]
            foreach ($scope in 'local','project','parent','user') {
                $names = @($agent.($list[1]) | Where-Object scope -eq $scope | ForEach-Object { if ($_.transport) { "$($_.name) ($($_.transport))" } else { $_.name } })
                # Long personal lists would hide the project. JSON has every name.
                if ($names.Count -gt 10) { $names = @($names[0..7]) + "and $($names.Count - 8) more" }
                if (!$names.Count) { continue }
                $source = $scope
                foreach ($line in Split-SwContextLine -Text ($names -join ', ') -Width ($width - 25) -Separator ', ') {
                    ConvertTo-SwPlainText -Text ('  {0,-13} {1,-8} {2}' -f $label,$source,$line)
                    $label = $source = ''
                }
            }
        }
        $mark = Get-SwGlyph -Name warn -Capabilities $Capabilities
        foreach ($warning in $agent.warnings) {
            foreach ($line in Split-SwContextLine -Text $warning -Width ($width - 4)) {
                Format-SwText -Text "  $mark $line" -Token warn -Capabilities $Capabilities
                $mark = ' ' * $mark.Length
            }
            $mark = Get-SwGlyph -Name warn -Capabilities $Capabilities
        }
    }
    if ($missing) { ''; Format-SwText -Text "Not installed: $($missing -join ', '). Name one with --agent to see its files." -Token dim -Capabilities $Capabilities }
    if ($data.hint) {
        ''
        foreach ($line in Split-SwContextLine -Text $data.hint -Width $width) { Format-SwText -Text $line -Token text -Capabilities $Capabilities }
    }
}
