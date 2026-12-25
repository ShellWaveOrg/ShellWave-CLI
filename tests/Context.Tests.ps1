Describe 'Context command' {
    BeforeAll {
        . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive" -KeepGitPath
        Enter-SwFixture
        foreach ($name in 'CLAUDE_CONFIG_DIR','CODEX_HOME','GROK_HOME','OPENCODE_CONFIG_DIR','XDG_CONFIG_HOME') { [Environment]::SetEnvironmentVariable($name,$null) }
        # The real home folder and the folders above the test must never be read.
        function Get-SwContextHome { "$work\home" }
        function Get-SwContextFolder {
            param([string]$Directory)
            while ($Directory.Length -ge $work.Length) { $Directory; $Directory = [IO.Path]::GetDirectoryName($Directory) }
        }
        function Set-TestFile {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Test helper inside a temporary folder.')]
            param([string]$Path,[AllowEmptyString()][string]$Text='x')
            $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$work\$Path"))
            [IO.File]::WriteAllText("$work\$Path",$Text)
        }
        function Get-TestAgent {
            param([string]$Agent,[string]$Folder='repo')
            $result = Invoke-SwTestCommand -Words 'context','--agent',$Agent -Directory "$work\$Folder"
            $result.exitCode | Should -Be 0 -Because $result.message
            $result.data.agents[0]
        }
        function Get-TestText {
            param([int]$Width=80,[string[]]$Words=@('context'),[string]$Folder='repo')
            $result = Invoke-SwTestCommand -Words $Words -Directory "$work\$Folder"
            (Format-SwContextSummary $result @{vt=$false;glyphs='ascii';colorDepth='none';width=$Width}) -join "`n"
        }
    }
    AfterAll { Exit-SwFixture }
    BeforeEach {
        foreach ($name in 'home','repo','CLAUDE.md','.mcp.json') { if (Test-Path "$work\$name") { Remove-Item "$work\$name" -Recurse -Force } }
        $null = [IO.Directory]::CreateDirectory("$work\home")
        New-SwTestRepository "$work\repo"
        $null = [IO.Directory]::CreateDirectory("$work\repo\sub")
        Remove-Item "$env:SWFAKE_LOG\*"
    }

    It 'lists every agent and starts none' {
        Set-TestFile 'repo\AGENTS.md' 'rules'
        $result = Invoke-SwTestCommand -Words @('context') -Directory "$work\repo\sub"
        $result.exitCode | Should -Be 0
        $result.changed | Should -BeFalse
        $result.data.agents.agent -join ' ' | Should -BeExactly 'claude codex grok opencode'
        $result.data.agents.installed | Should -Not -Contain $false
        $result.data.directory | Should -Be "$work\repo\sub"
        $result.data.root | Should -Be "$work\repo"
        foreach ($agent in $result.data.agents) {
            $agent.files.Count | Should -Be 1
            $agent.files[0].path | Should -BeExactly 'AGENTS.md'
            $agent.files[0].bytes | Should -Be 5
        }
        Get-ChildItem $env:SWFAKE_LOG | Should -BeNullOrEmpty
    }

    It 'keeps empty and single lists as JSON arrays' {
        Set-TestFile 'repo\AGENTS.md'
        $json = ConvertTo-Json (Invoke-SwTestCommand -Words 'context','--agent','codex' -Directory "$work\repo") -Depth 12 -Compress
        $json | Should -Match '"agents":\[\{'
        $json | Should -Match '"files":\[\{"path":"AGENTS.md","scope":"project","kind":"instructions","bytes":1\}\]'
        foreach ($name in 'mcp','skills','commands','subagents','warnings') { $json | Should -Match "`"$name`":\[\]" }
    }

    It 'orders Claude Code files from broad to specific' {
        Set-TestFile 'home\.claude\CLAUDE.md'
        Set-TestFile 'home\.claude\rules\style.md'
        Set-TestFile 'CLAUDE.md'
        Set-TestFile 'repo\CLAUDE.md'
        Set-TestFile 'repo\CLAUDE.local.md'
        Set-TestFile 'repo\.claude\rules\api\http.md'
        Set-TestFile 'repo\sub\.claude\CLAUDE.md'
        $agent = Get-TestAgent claude 'repo\sub'
        ($agent.files | ForEach-Object { "$($_.scope) $($_.kind) $($_.path)" }) -join '|' | Should -BeExactly (@(
            'user instructions ~\.claude\CLAUDE.md','user rule ~\.claude\rules\style.md',"parent instructions $work\CLAUDE.md"
            'project instructions CLAUDE.md','local instructions CLAUDE.local.md','project rule .claude\rules\api\http.md'
            'project instructions sub\.claude\CLAUDE.md') -join '|')
    }

    It 'says when Claude Code ignores AGENTS.md, unless it is imported' {
        Set-TestFile 'repo\AGENTS.md'
        (Get-TestAgent claude).warnings | Should -Match '2\.1\.277'
        Set-TestFile 'repo\CLAUDE.md' 'Use `@AGENTS.md` in text'
        $agent = Get-TestAgent claude
        $agent.files.path | Should -Be 'CLAUDE.md'
        $agent.warnings | Should -Match 'does not read AGENTS\.md'
        Set-TestFile 'repo\CLAUDE.md' "Read this`n@docs/more.md."
        Set-TestFile 'repo\docs\more.md' '@../AGENTS.md and @more.md'
        $agent = Get-TestAgent claude
        $agent.files.path -join '|' | Should -BeExactly 'CLAUDE.md|docs\more.md|AGENTS.md'
        $agent.files[2].kind | Should -BeExactly import
        $agent.warnings | Should -BeNullOrEmpty
    }

    It 'does not follow imports out of the project' {
        Set-TestFile 'outside.md'
        Set-TestFile 'home\private.md'
        Set-TestFile 'repo\.env' 'KEY=PRIVATE'
        Set-TestFile 'repo\CLAUDE.md' '@../outside.md @~/private.md @.env @//server/share/x.md @C:/Windows/win.ini @C:/x.md'
        (Get-TestAgent claude).files.path | Should -Be 'CLAUDE.md'
    }

    It 'reads names and kinds of MCP servers, and never their settings' {
        $secret = '"command":"PRIVATE_COMMAND","args":["PRIVATE_ARG"],"env":{"KEY":"PRIVATE_ENV"}'
        Set-TestFile 'home\.claude.json' ('{"oauthAccount":{"emailAddress":"PRIVATE@example.com"},"mcpServers":{"mine":{' + $secret + '},"both":{"type":"http","url":"https://PRIVATE"}},"projects":{"C:/Other":{"mcpServers":{"other":{}}},"c:/other":{},"' +
            "$work\repo".Replace('\','/') + '":{"mcpServers":{"local one":{"type":"PRIVATE_TYPE"}}}}}')
        Set-TestFile 'repo\.mcp.json' ('{"mcpServers":{"both":{' + $secret + '},"stream":{"type":"sse","url":"https://PRIVATE","headers":{"A":"PRIVATE"}},"turned-off":{' + $secret + '}}}')
        Set-TestFile 'repo\.claude\settings.local.json' '{"disabledMcpjsonServers":["turned-off"]}'
        Set-TestFile 'repo\.codex\config.toml' "[mcp_servers.tool]`ncommand = 'PRIVATE'`nargs = [`"PRIVATE`"]`n[mcp_servers.tool.env]`nKEY = `"PRIVATE`""
        Set-TestFile 'repo\opencode.json' ('{"mcp":{"oc":{"type":"local","command":["PRIVATE"],"environment":{"K":"PRIVATE"}}}}')
        $result = Invoke-SwTestCommand -Words @('context') -Directory "$work\repo"
        $claude = $result.data.agents[0]
        ($claude.mcp | ForEach-Object { "$($_.name)/$($_.transport)/$($_.scope)" }) -join ' ' |
            Should -BeExactly 'local one/unknown/local both/stdio/project stream/sse/project mine/stdio/user'
        $claude.warnings | Should -Match '^MCP servers in \.mcp\.json start programs'
        ConvertTo-Json $result -Depth 12 | Should -Not -Match 'PRIVATE'
        Get-TestText | Should -Not -Match 'PRIVATE'
        Get-ChildItem "$env:LOCALAPPDATA\ShellWave\cli\logs" -File | Get-Content -Raw | Should -Not -Match 'PRIVATE'
    }

    It 'warns about broken files and carries on' {
        Set-TestFile 'repo\AGENTS.md'
        Set-TestFile 'repo\.mcp.json' '{"mcpServers":{"a":{"command":"PRIVATE"'
        Set-TestFile 'home\.codex\config.toml' "[mcp_servers.a]`ncommand = `"PRIVATE"
        Set-TestFile 'home\.config\opencode\opencode.json' '[1]'
        $result = Invoke-SwTestCommand -Words @('context') -Directory "$work\repo"
        $result.exitCode | Should -Be 0
        $result.data.agents[0].warnings | Should -Contain '.mcp.json is not valid JSON. Its settings are not listed.'
        $result.data.agents[1].warnings | Should -Contain '~\.codex\config.toml is not valid TOML. Its settings are not listed.'
        $result.data.agents[2].warnings | Should -Contain '.mcp.json is not valid JSON. Its settings are not listed.'
        $result.data.agents[3].warnings | Should -Contain '~\.config\opencode\opencode.json is not valid JSON. Its settings are not listed.'
        $result.data.agents[1].files.path | Should -Be 'AGENTS.md'
        ConvertTo-Json $result -Depth 12 | Should -Not -Match 'PRIVATE'
    }

    It 'warns about a file that is in use' {
        Set-TestFile 'repo\.mcp.json' '{}'
        $lock = [IO.File]::Open("$work\repo\.mcp.json",'Open','ReadWrite','None')
        try { (Get-TestAgent claude).warnings | Should -Match '^\.mcp\.json could not be read' } finally { $lock.Dispose() }
    }

    It 'warns about hooks a project would run' {
        Set-TestFile 'repo\.claude\settings.json' '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"PRIVATE"}]}]}}'
        Set-TestFile 'home\.claude\settings.json' '{"hooks":{"SessionStart":[{}]}}'
        Set-TestFile 'repo\.codex\hooks.json' '{"hooks":{"Stop":[{}]}}'
        Set-TestFile 'repo\.opencode\plugins\p.js'
        (Get-TestAgent claude).warnings | Should -Be 'Hooks in .claude\settings.json can run programs. Check them before you open this folder.'
        (Get-TestAgent codex).warnings | Should -Match '^Hooks in \.codex\\hooks\.json'
        (Get-TestAgent grok).warnings -join ' ' | Should -Match 'Hooks in \.claude\\settings\.json'
        (Get-TestAgent opencode).warnings | Should -Match '^Plugins in \.opencode\\plugins'
        Set-TestFile 'repo\.claude\settings.json' '{"hooks":{}}'
        (Get-TestAgent claude).warnings | Should -BeNullOrEmpty
    }

    It 'takes one Codex file per folder and measures the total' {
        Set-TestFile 'home\.codex\AGENTS.override.md' ''
        Set-TestFile 'home\.codex\AGENTS.md'
        Set-TestFile 'home\.codex\config.toml' "project_doc_max_bytes = 1_100`nproject_doc_fallback_filenames = [`n  `"TEAM.md`", # ours`n]"
        Set-TestFile 'repo\AGENTS.override.md' ('x' * 1000)
        Set-TestFile 'repo\AGENTS.md'
        Set-TestFile 'repo\CLAUDE.md'
        Set-TestFile 'repo\sub\TEAM.md' ('x' * 500)
        $agent = Get-TestAgent codex 'repo\sub'
        $agent.files.path -join '|' | Should -BeExactly '~\.codex\AGENTS.md|AGENTS.override.md|sub\TEAM.md'
        $agent.warnings | Should -Match 'add up to 1\.5 KB\. Codex reads about 1\.1 KB'
    }

    It 'reads the MCP part of TOML in its common forms' {
        $data = ConvertFrom-SwContextToml @'
model = "x" # [mcp_servers.comment]
notes = """
[mcp_servers.in-text]
"""
list = [
  ["mcp_servers.nested"],
]
[mcp_servers]
inline = { command = "a", args = ["url = b"] }
dotted.url = 'https://x'
[mcp_servers."quoted name"]
url = "https://x#y"
enabled = false
[mcp_servers.plain.env]
command = "not a command"
[[hooks.Stop]]
'@
        $data.servers.Keys -join '|' | Should -BeExactly 'inline|dotted|quoted name|plain'
        $data.servers['inline'].command | Should -BeTrue
        $data.servers['inline'].url | Should -BeFalse
        $data.servers['dotted'].url | Should -BeTrue
        $data.servers['quoted name'].off | Should -BeTrue
        $data.servers['plain'].command | Should -BeFalse
        $data.hooks | Should -BeTrue
        foreach ($text in 'just words','a = [1','a = "open','a = ]') { { ConvertFrom-SwContextToml $text } | Should -Throw }
    }

    It 'accepts comments, trailing commas and awkward keys in JSON' {
        $top = ConvertFrom-SwContextJson "{ // note`n `"mcpServers`": { `"LocalName`": {}, `"a b`": {`"url`":`"http://x//y`"}, /* { */ `"`": {}, },`n `"A`":1, `"a`":2, }"
        $servers = (Get-SwContextNode $top mcpServers).node
        @(Get-SwContextNode $servers).name -join '|' | Should -BeExactly 'LocalName|a b|'
        Get-SwContextValue (Get-SwContextNode $servers 'a b').node url | Should -BeExactly 'http://x//y'
        { ConvertFrom-SwContextJson ('{"mcp":' + '[' * 100 + ']' * 100 + '}') } | Should -Throw
    }

    It 'lists the files Grok shares with other agents' {
        foreach ($path in 'home\.grok\AGENTS.md','home\.claude\CLAUDE.md','repo\AGENTS.md','repo\CLAUDE.md','repo\CLAUDE.local.md','repo\.cursor\rules\a.mdc','repo\.grok\rules\b.md') { Set-TestFile $path }
        Set-TestFile 'home\.grok\config.toml' "[mcp_servers.same]`nurl = 'https://x'"
        Set-TestFile 'repo\.cursor\mcp.json' '{"mcpServers":{"same":{"command":"x"},"cursor":{"command":"x"}}}'
        Set-TestFile 'repo\.agents\skills\shared\SKILL.md'
        Set-TestFile 'repo\.claude\commands\ship.md'
        Set-TestFile 'repo\.grok\agents\helper.md'
        $agent = Get-TestAgent grok
        $agent.files.path -join '|' | Should -BeExactly '~\.grok\AGENTS.md|~\.claude\CLAUDE.md|AGENTS.md|CLAUDE.md|CLAUDE.local.md|.grok\rules\b.md|.cursor\rules\a.mdc'
        ($agent.mcp | ForEach-Object { "$($_.name)/$($_.transport)" }) -join ' ' | Should -BeExactly 'same/http cursor/stdio'
        $agent.skills.name | Should -Be shared
        $agent.commands.name | Should -Be ship
        $agent.subagents.name | Should -Be helper
        $agent.warnings -join ' ' | Should -Match 'until you trust this folder'
    }

    It 'reads both OpenCode config shapes, nearest first' {
        Set-TestFile 'repo\CLAUDE.md'
        Set-TestFile 'repo\sub\AGENTS.md'
        Set-TestFile 'repo\sub\CLAUDE.md'
        Set-TestFile 'home\.claude\CLAUDE.md'
        Set-TestFile 'home\.config\opencode\opencode.json' '{"mcp":{"timeout":5,"servers":{"two":{"type":"remote","url":"x"},"off":{"type":"local"}}},"command":{"test":{"template":"PRIVATE"}}}'
        Set-TestFile 'repo\opencode.jsonc' "{ // v1`n `"mcp`":{`"one`":{`"type`":`"local`",`"enabled`":true,},`"off`":{`"type`":`"local`",`"enabled`":false}},`"instructions`":[`"docs/*.md`"],`"plugin`":[`"x`"]}"
        Set-TestFile 'repo\.opencode\commands\git\ship.md'
        Set-TestFile 'repo\.opencode\skills\group\deep\SKILL.md'
        Set-TestFile 'repo\.opencode\agents\checker.md'
        $agent = Get-TestAgent opencode 'repo\sub'
        $agent.files.path -join '|' | Should -BeExactly '~\.claude\CLAUDE.md|CLAUDE.md|sub\AGENTS.md'
        ($agent.mcp | ForEach-Object { "$($_.name)/$($_.transport)/$($_.scope)" }) -join ' ' | Should -BeExactly 'one/stdio/project two/http/user'
        $agent.commands.name -join '|' | Should -BeExactly 'test|git/ship'
        $agent.skills.name | Should -Be 'group/deep'
        $agent.subagents.name | Should -Be checker
        $agent.warnings -join ' ' | Should -Match 'names more instruction files.*Plugins in opencode\.jsonc run code'
    }

    It 'names Claude Code skills, commands and subagents' {
        Set-TestFile 'home\.claude\skills\review\SKILL.md'
        Set-TestFile 'repo\.claude\skills\review\SKILL.md'
        Set-TestFile 'repo\.claude\skills\deploy\SKILL.md'
        Set-TestFile 'repo\.claude\skills\not-a-skill\notes.md'
        Set-TestFile 'repo\.claude\commands\db\reset.md'
        Set-TestFile 'repo\.claude\agents\file-name.md' "---`nname: tester`ndescription: PRIVATE`n---`nPRIVATE"
        Set-TestFile 'repo\.claude\agents\plain.md' "---`nname: `"$([char]27)[31mbad`"`n---"
        $agent = Get-TestAgent claude
        ($agent.skills | ForEach-Object { "$($_.name)/$($_.scope)" }) -join ' ' | Should -BeExactly 'review/user deploy/project'
        $agent.commands.name | Should -Be 'db:reset'
        $agent.subagents.name -join ' ' | Should -BeExactly 'tester plain'
    }

    It 'reports links without following them' {
        Set-TestFile 'elsewhere\secret\SKILL.md'
        Set-TestFile 'elsewhere\CLAUDE.md'
        $null = [IO.Directory]::CreateDirectory("$work\repo\.claude\skills")
        $null = New-Item -ItemType Junction -Path "$work\repo\.claude\skills\linked" -Target "$work\elsewhere\secret"
        $null = New-Item -ItemType Junction -Path "$work\home\.claude" -Target "$work\elsewhere"
        $agent = Get-TestAgent claude
        $agent.files | Should -BeNullOrEmpty
        $agent.skills | Should -BeNullOrEmpty
        $agent.warnings | Should -Contain '~\.claude is a link or an online-only file. ShellWave did not follow it.'
        $agent.warnings | Should -Contain '.claude\skills holds links or online-only files (1). ShellWave did not follow them.'
        [IO.Directory]::Delete("$work\home\.claude")
        [IO.Directory]::Delete("$work\repo\.claude\skills\linked")
    }

    It 'finds a link without looking behind it' {
        # With the target gone, only a check of the link itself can report it.
        $null = [IO.Directory]::CreateDirectory("$work\target")
        $null = New-Item -ItemType Junction -Path "$work\repo\.claude" -Target "$work\target"
        [IO.Directory]::Delete("$work\target")
        try {
            foreach ($agent in 'claude','grok') {
                (Get-TestAgent $agent).warnings | Should -Contain '.claude is a link or an online-only file. ShellWave did not follow it.'
            }
        } finally { [IO.Directory]::Delete("$work\repo\.claude") }
    }

    It 'stops at 500 entries' {
        Set-TestFile 'repo\.claude\commands\a.md'
        foreach ($i in 1..500) { [IO.File]::WriteAllText("$work\repo\.claude\commands\c$i.md",'') }
        $agent = Get-TestAgent claude
        $agent.commands.Count | Should -Be 500
        $agent.warnings | Should -Match 'more than 500 entries'
    }

    It 'follows a moved settings folder' {
        Set-TestFile 'moved\CLAUDE.md'
        Set-TestFile 'moved\.claude.json' '{"mcpServers":{"moved":{"command":"x"}}}'
        Set-TestFile 'home\.claude\CLAUDE.md'
        $env:CLAUDE_CONFIG_DIR = "$work\moved"
        try {
            $agent = Get-TestAgent claude
            $agent.files.path | Should -Be "$work\moved\CLAUDE.md"
            $agent.mcp.name | Should -Be moved
            $env:CLAUDE_CONFIG_DIR = '\\server\share'
            (Get-TestAgent claude).files.path | Should -Be '~\.claude\CLAUDE.md'
        } finally { $env:CLAUDE_CONFIG_DIR = $null }
    }

    It 'treats a folder outside Git as the whole project' {
        Set-TestFile 'plain\AGENTS.md'
        Set-TestFile 'plain\inner\AGENTS.md'
        $agent = Get-TestAgent codex 'plain\inner'
        $agent.files.path | Should -Be 'AGENTS.md'
        Get-TestText -Folder 'plain\inner' | Should -Match 'Not a Git repository'
    }

    It 'works without Git' {
        Set-TestFile 'repo\AGENTS.md'
        Mock Resolve-SwGit { }
        (Get-TestAgent codex).files.path | Should -Be 'AGENTS.md'
    }

    It 'prints a readable summary at 80 columns with a hint' {
        Set-TestFile 'repo\CLAUDE.md' ('x' * 2048)
        Set-TestFile 'repo\.mcp.json' '{"mcpServers":{"first-long-server-name":{"command":"x"},"second-long-server-name":{"command":"x"},"third":{"type":"http"}}}'
        foreach ($i in 1..20) { Set-TestFile "home\.claude\skills\skill-$i\SKILL.md" }
        $text = Get-TestText
        $text | Should -Match '(?m)^  Instructions  project      2 KB  CLAUDE\.md$'
        $text | Should -Match '(?m)^  MCP servers   project  first-long-server-name \(stdio\),'
        $text | Should -Match 'and 12 more'
        $text | Should -Match 'No project instructions for Codex\. Create AGENTS\.md in'
        ($text -split "`n" | Where-Object { $_ -notmatch [regex]::Escape($work) } | Measure-Object Length -Maximum).Maximum | Should -BeLessThan 80
        $env:SHELLWAVE_AGENT_GROK = "$work\agents\missing-grok.exe"
        try {
            Get-TestText | Should -Match 'Not installed: Grok Build\.'
            Get-TestText -Words 'context','--agent','grok' | Should -Match 'Grok Build \(not installed\)'
        } finally { $env:SHELLWAVE_AGENT_GROK = "$work\agents\grok.exe" }
    }

    It 'suggests the file each agent reads' {
        (Invoke-SwTestCommand -Words @('context') -Directory "$work\repo").data.hint | Should -Match '^No project instructions for Claude Code, Codex, Grok Build and OpenCode\. Create AGENTS\.md'
        (Invoke-SwTestCommand -Words 'context','--agent','claude' -Directory "$work\repo").data.hint | Should -Match 'Create CLAUDE\.md'
        Set-TestFile 'repo\AGENTS.md'
        (Invoke-SwTestCommand -Words @('context') -Directory "$work\repo").data.hint | Should -BeExactly ''
    }

    It 'removes control characters from names' {
        Set-TestFile 'repo\.mcp.json' '{"mcpServers":{"a\u001b[31mb\u202e":{"command":"x"}}}'
        (Get-TestAgent claude).mcp.name | Should -BeExactly ab
    }

    It 'refuses <words>' -TestCases @(@{words=@('context','--agent','hermes')},@{words=@('context','--agent','goose')},@{words=@('context','extra')},@{words=@('context','--cwd','missing')}) {
        param($words)
        $result = Invoke-SwTestCommand -Words $words -Directory "$work\repo"
        $result.exitCode | Should -Be 2 -Because $result.message
    }
}
