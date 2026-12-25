# Dot-source this in BeforeAll. It loads the assistant sources and replaces every
# agent with a simulated one, so no test can reach a real account.
# Usage: . "$PSScriptRoot\AssistFixture.ps1" -Root (Split-Path $PSScriptRoot -Parent) -Work "$TestDrive"
param([string]$Root,[string]$Work)
# The helpers below read these from the test's own scope.
$script:root = $Root
$script:work = $Work
foreach ($part in 'Commands','Arguments','Render','Theme','State','Agent','Herdr','Sessions','SessionTools','Assist','Ask','Explain','Compare','Review','Prompts','Worktree','Context','History','Screen','Core') {
    . "$root\src\$part.ps1"
}

function Install-SwFakeAgent {
    # Real agent paths stay unreachable even for names a test leaves out.
    param([string]$Folder,[string[]]$Name=@('claude','codex','grok','opencode'))
    $null = [IO.Directory]::CreateDirectory($Folder)
    $built = "$Folder\fixture.exe"
    if (![IO.File]::Exists($built)) {
        $compiler = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
        $output = & $compiler /nologo /target:exe "/out:$built" "$root\tests\FakeAgent.cs"
        if ($LASTEXITCODE) { throw "Simulated agent did not compile: $output" }
    }
    foreach ($agent in 'claude','codex','grok','opencode','hermes','goose','herdr') {
        $path = "$Folder\missing-$agent.exe"
        if ($agent -in $Name) {
            $path = "$Folder\$agent.exe"
            [IO.File]::Copy($built,$path,$true)
        }
        [Environment]::SetEnvironmentVariable("SHELLWAVE_AGENT_$($agent.ToUpperInvariant())",$path)
    }
}

function Enter-SwFixture {
    # Saves every variable a test may change. Call Exit-SwFixture in AfterAll.
    $script:fixtureSaved = @{}
    foreach ($item in Get-ChildItem Env:) { $script:fixtureSaved[$item.Name] = $item.Value }
    foreach ($name in 'LOCALAPPDATA','APPDATA','PROGRAMDATA','USERPROFILE') {
        [Environment]::SetEnvironmentVariable($name,"$work\$name")
        $null = [IO.Directory]::CreateDirectory("$work\$name")
    }
    foreach ($item in Get-ChildItem Env: | Where-Object Name -match '^(SHELLWAVE_|SWFAKE_|GIT_)') { [Environment]::SetEnvironmentVariable($item.Name,$null) }
    $null = [IO.Directory]::CreateDirectory("$work\temp")
    $env:TEMP = $env:TMP = "$work\temp"
    # Keep the user's Git settings, hooks and signing out of test repositories.
    $env:GIT_CONFIG_GLOBAL = "$work\gitconfig"
    $env:GIT_CONFIG_NOSYSTEM = '1'
    # A home folder can itself be a repository. Tests must never look above their own folder.
    $env:GIT_CEILING_DIRECTORIES = [IO.Path]::GetDirectoryName($work).Replace('\','/')
    [IO.File]::WriteAllText($env:GIT_CONFIG_GLOBAL,"[user]`n`tname = Test`n`temail = test@example.invalid`n[init]`n`tdefaultBranch = main`n[core]`n`tautocrlf = false`n")
    $env:SWFAKE_LOG = "$work\seen"
    $null = [IO.Directory]::CreateDirectory($env:SWFAKE_LOG)
    Install-SwFakeAgent -Folder "$work\agents"
}

function Exit-SwFixture {
    foreach ($item in Get-ChildItem Env:) {
        if (!$script:fixtureSaved.ContainsKey($item.Name)) { [Environment]::SetEnvironmentVariable($item.Name,$null) }
    }
    foreach ($name in $script:fixtureSaved.Keys) { [Environment]::SetEnvironmentVariable($name,$script:fixtureSaved[$name]) }
}

function New-SwTestRepository {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Test helper inside a temporary folder.')]
    param([string]$Path)
    $null = [IO.Directory]::CreateDirectory($Path)
    [IO.File]::WriteAllText("$Path\readme.md","hello`n")
    foreach ($words in @('init','--quiet'),@('add','.'),@('commit','--quiet','-m','first')) {
        if ((Invoke-SwGit -Arguments $words -Directory $Path).exitCode) { throw 'Test repository failed.' }
    }
}

function Add-SwTestSubmodule {
    # A project whose submodule names a filter program in its own settings. Returns the marker
    # that program writes, after proving that a plain git status starts it.
    param([string]$Path,[string]$Source)
    New-SwTestRepository $Source
    $made = Invoke-SwGit -AllowFetch -Directory $Path -Arguments '-c','protocol.file.allow=always','submodule','add','--quiet',$Source.Replace('\','/'),'sub'
    if ($made.exitCode) { throw "Test submodule failed: $($made.stderr)" }
    if ((Invoke-SwGit -Arguments 'commit','--quiet','-m','sub' -Directory $Path).exitCode) { throw 'Test submodule commit failed.' }
    $mark = "$Source.ran"
    [IO.File]::WriteAllText("$Source.cmd","@echo ran>`"$mark`"`r`n@exit /b 1`r`n")
    foreach ($pair in @('filter.evil.clean',"$Source.cmd".Replace('\','/')),@('core.attributesFile',"$Source.attributes".Replace('\','/'))) {
        $null = Invoke-SwGit -Arguments (@('config') + $pair) -Directory "$Path\sub"
    }
    [IO.File]::WriteAllText("$Source.attributes","* filter=evil`n")
    # The same size makes Git compare the content, which is when it runs the filter.
    [IO.File]::WriteAllText("$Path\sub\readme.md","jello`n")
    $null = Invoke-SwGit -Arguments 'status' -Directory $Path
    if (![IO.File]::Exists($mark)) { throw 'The test filter did not run.' }
    [IO.File]::Delete($mark)
    return $mark
}

function Invoke-SwTestCommand {
    # Runs one command as the dispatcher does, without a new process. Returns the result envelope.
    param([string[]]$Words,[string]$Directory=$work,[AllowEmptyString()][string]$Piped='')
    $context = try { ConvertFrom-SwArguments -Arguments $Words } catch { return ConvertTo-SwFailure -Command '' -Message $_.Exception.Message }
    foreach ($pair in @('LogLevel','info'),@('Provider','auto'),@('Scope','User'),@('Manifest','')) {
        if (!$context.Options.ContainsKey($pair[0])) { $context.Options[$pair[0]] = $pair[1] }
    }
    $context.Root = $root
    $context.StartDirectory = $Directory
    $context.Arguments = $Words
    $context.Input = $Piped
    $context.Capabilities = @{vt=$false;glyphs='ascii';colorDepth='none';width=80;height=24;interactive=$false;isRedirected=$true;isRemoting=$false}
    Invoke-SwCommand -Context $context
}
