# ShellWave CLI

Inspect ShellWave Desktop and Connect, preview package changes, and apply a JSON manifest from a Windows terminal. The CLI has its own installation and settings. It does not launch the GUI or collect telemetry.

Use the same command to start an installed coding agent in your terminal or manage persistent sessions with optional Herdr. [Session examples](docs/SESSIONS.md) cover Claude Code, Codex, Grok Build, OpenCode, Hermes and Goose.

This is an **unsigned preview**. The CLI, TUI, module, installer and tests are open source under [Apache-2.0](LICENSE). Desktop, Connect, hosted services and third-party tools are separate products with their own terms. See [NOTICE](NOTICE), [contributing](CONTRIBUTING.md), [security reporting](SECURITY.md) and [community conduct](CODE_OF_CONDUCT.md).

## Try the 0.8.0 preview

Run these examples from the extracted ZIP or a checkout. After installation, use `shellwave` from any project.

```powershell
.\shellwave.cmd setup
.\shellwave.cmd team review --what-if
.\shellwave.cmd tasks list
.\shellwave.cmd analytics report --days 7
.\shellwave.cmd workspace show
.\shellwave.cmd connect status
.\shellwave.cmd policy
```

Start with the [guided demo](docs/QUICKSTART.md). For details, see [teams](docs/TEAMS.md), [usage and budgets](docs/ANALYTICS.md), [Desktop profiles and sessions](docs/WORKSPACE.md), [migration and rollback](docs/MIGRATION.md), [machine policy](docs/ENTERPRISE.md) and [managed updates](docs/MANAGED-UPDATES.md).

## Choose a version

**0.8.0 is available** as a [per-user Windows MSI](https://github.com/ShellWaveOrg/ShellWave-CLI/releases/download/v0.8.0/ShellWave.CLI-0.8.0-x64.msi) or [portable ZIP](https://github.com/ShellWaveOrg/ShellWave-CLI/releases/tag/v0.8.0). The MSI replaces the per-user script installation. Use newer MSIs to upgrade an MSI installation.

Read [what leaves your computer](docs/PRIVACY.md) before using agents. To inspect a Git review without starting an agent, run `.\shellwave.cmd review --text-only --what-if --json`.

## Install from PowerShell

Use x64 Windows build 17763 or newer, including Server Core, with Windows PowerShell 5.1 and .NET Framework 4.8 or PowerShell 7.4. No runtime modules are required. Scripts must be permitted by your organization's execution policy and run in FullLanguage mode.

**1. Install for your Windows account.** To upgrade a per-user install, quit ShellWave and run the same command. No administrator rights are required. This command runs the [versioned installer](https://raw.githubusercontent.com/ShellWaveOrg/ShellWave-CLI/v0.8.0/get.ps1), which verifies the [v0.8.0 ZIP](https://github.com/ShellWaveOrg/ShellWave-CLI/releases/tag/v0.8.0) against the SHA-256 in the [bootstrap source](get.ps1).

```powershell
irm https://raw.githubusercontent.com/ShellWaveOrg/ShellWave-CLI/v0.8.0/get.ps1 | iex
```

If PowerShell blocks scripts, [allow local scripts](#powershell-blocks-scripts) and run the install command again.

**2. Check the installation in the same PowerShell window.**

```powershell
shellwave version
```

You should see `ShellWave CLI 0.8.0`. If PowerShell says **“The term 'shellwave' is not recognized”**, [refresh this window's PATH](#shellwave-is-not-recognized).

**3. Open the dashboard.**

```powershell
shellwave
```

**Prefer [Scoop](https://scoop.sh)?** Use the [ShellWave bucket](https://github.com/ShellWaveOrg/scoop-shellwave) to install, update and uninstall the CLI. Update it with `scoop update shellwave-cli`, not `shellwave self-update`.

The first launch shows which coding agents are installed and how to start or get one. Press `q` to quit. Run `shellwave setup` to see the same steps as text. For manual or machine-wide installation, see [Install the CLI](#install-the-cli).

### PowerShell blocks scripts

Windows PowerShell 5.1 blocks script files by default on Windows clients. The public installer checks this before downloading and never changes the setting. The MSI does not check it, so `shellwave` prints the same advice when it cannot start. To allow local scripts for your Windows account, run this command and answer **Y** if asked. Then run the install command or `shellwave` again.

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

Scripts marked as downloaded still need a trusted signature. If your organization manages this setting, ask your administrator. If your PC only runs signed scripts, wait for a signed release.

### ShellWave is not recognized

If the installer reported success, your current window may still be using the old PATH. Open a new PowerShell window from Start and run `shellwave version`, or paste this into the existing window to keep working without reinstalling. It only changes PATH for this session.

```powershell
$bin = Join-Path $env:LOCALAPPDATA 'Programs\ShellWaveCLI'
if (Test-Path -LiteralPath "$bin\shellwave.cmd" -PathType Leaf) {
    if ($bin -notin ($env:Path -split ';')) { $env:Path += ";$bin" }
    shellwave version
} else {
    Write-Warning "No launcher found in $bin. Check the installer output for errors."
}
```

Once the version appears, run `shellwave`. For a machine-wide installation, replace the first line with `$bin = Join-Path $env:ProgramFiles 'ShellWaveCLI'`.

## Use the dashboard

Run `shellwave` in an interactive terminal. The dashboard lists your agents and sessions. Select one and press **Enter** to open it in Sessions, where ShellWave asks before it starts or attaches to anything. Press **1–8** or **Tab** to change pages, **Ctrl+P** for the command list, the up and down arrows to move, **?** for shortcuts and **q** to quit.

ShellWave uses your terminal's own font and background. Windows Terminal with Cascadia Mono shows the full logo. It works down to 80×24. On a light background, set `$env:SHELLWAVE_THEME = 'light'` before you launch it. The nautilus swims in once at launch, and any key skips it. Set `$env:SHELLWAVE_MOTION = 'off'` to keep the logo still. If characters look broken, try plain ASCII for one launch in PowerShell.

```powershell
& {
    $previous = $env:SHELLWAVE_ASCII
    try {
        $env:SHELLWAVE_ASCII = 'true'
        shellwave
    } finally {
        $env:SHELLWAVE_ASCII = $previous
    }
}
```

## Ask an agent from the command line

These commands use the agents you already installed and signed in to. Each run counts toward that agent's quota.

```powershell
shellwave ask "What does this project do?"
npm test 2>&1 | shellwave explain
shellwave compare "How should we cache this?" --agents claude,codex
shellwave review
shellwave commit-message
```

ShellWave requests read access by default. Only `ask --edit` requests edits, and it needs a Git project. Use `--text-only` with Ask, Compare or Review to run outside the project with reduced tools. Agent settings and integrations can still affect access. ShellWave saves the time, agent, folder, tokens and cost of each run on this computer, never the question or answer. Turn that off with `$env:SHELLWAVE_HISTORY = 'off'`.

Results appear as cards in a terminal and as plain text in scripts. Run `shellwave help ask` to see one command in full.

You can also [save prompts](docs/COMMANDS.md#saved-prompts), give each agent [its own worktree](docs/COMMANDS.md#worktrees), see [what each agent loads](docs/COMMANDS.md#context) in a folder and [send text to a running session](docs/COMMANDS.md#session-tools). Press **8** in the dashboard to ask a question there.

## Try it from the checkout

```powershell
.\shellwave.cmd version
.\shellwave.cmd doctor
.\shellwave.cmd status --json
.\shellwave.cmd install connect --provider direct --what-if
```

The shim prefers pwsh and falls back to Windows PowerShell. Set `SHELLWAVE_PS` to a trusted executable path to choose the host. Run `shellwave` without arguments in an interactive terminal for the dashboard. Use explicit commands over remoting and in automation.

## Install the CLI

**Upgrading from 0.2.3 or earlier?** Run the installer from the new extracted release once. The older bootstrap and self-updater reject archives containing the new license files. Keep the original installation scope.

From a trusted checkout or verified, extracted ZIP, preview the destination and PATH update with `.\install.ps1 -SourcePath $PWD -WhatIf`. Run it again without `-WhatIf` to install under `%LOCALAPPDATA%\Programs\ShellWaveCLI`. For all users, run from an elevated shell with `-Scope Machine` to target `%ProgramFiles%\ShellWaveCLI`.

The installer bundled in the v0.8.0 ZIP updates the saved PATH and the PowerShell window you run it in. Run `shellwave version`, then `shellwave`. In any other window that was already open, [refresh its PATH](#shellwave-is-not-recognized) or open a new one from Start.

### Managed deployments

Use the `install.ps1` bundled in the release ZIP for managed deployments. The public one-liner is a separate user installer and does not configure automatic updates.

The bundled installer can fetch a ZIP when both `SHELLWAVE_CLI_URL` (HTTPS) and `SHELLWAVE_CLI_SHA256` (trusted 64-digit hex digest) are set and you omit `-SourcePath`. The same pins are required for `shellwave self-update`, which needs a direct ZIP response without redirects.

Set both values from your approved release. The digest checks the ZIP only. Verify the bootstrap script separately before executing it. On AllSigned machines, run a signed copy from disk under the existing execution policy.

```powershell
$env:SHELLWAVE_CLI_URL = $approvedZipUrl
$env:SHELLWAVE_CLI_SHA256 = $approvedZipDigest
Invoke-RestMethod $approvedBootstrapUrl | Invoke-Expression
```

## Manage components

Start with the [manifest guide](docs/MANIFEST.md). Live installs and upgrades need trusted package IDs or versioned MSI coordinates. No verified public IDs or downloads ship here. The Desktop MSI is per-user and needs a graphical session. Connect is a separate machine service requiring administration. Removing Connect deletes approvals. Store and portable copies have their own update paths.

On Server Core, specify a component or manifest explicitly. Use doctor, status and direct dry runs for validation. Desktop GUI support and live Connect deployment there remain unverified.

See the [commands](docs/COMMANDS.md), [JSON and exit codes](docs/EXIT-CODES.md), [release notes](RELEASE-NOTES.md) and [release procedure](packaging/README.md).

## Work with an agent

Run `shellwave auth list` to see installed tools. Sign in through the agent's own CLI in an interactive terminal. ShellWave never asks for a token. Start in a trusted project directory.

```powershell
shellwave auth login codex
shellwave session start codex --cwd "C:\projects\app"
shellwave session list
```

With optional Herdr installed, start returns an ID. Use `shellwave session attach ID` to enter that terminal and Ctrl+B followed by q to detach. Without Herdr the agent runs in the foreground. The Sessions screen also supports Claude Code, Grok Build, OpenCode, Hermes and Goose. See [sessions and authentication](docs/SESSIONS.md) for device login, profile selection, recovery and stopped sessions.

See the [preview audit and production release gates](docs/PRODUCTION.md).

## Verify a checkout

Use the workflow in [.github/workflows/quality.yml](.github/workflows/quality.yml) to stage Pester 5.7.1, PSScriptAnalyzer 1.24.0 and PowerShell 7.4 under `.tools`. From the repository root, generate the profiles once, then run analysis and tests in each host.

```powershell
$env:PSModulePath = "$PWD\.tools\modules;$env:PSModulePath"
.\.tools\pwsh\pwsh.exe -NoProfile -File verification/New-CompatibilityProfile.ps1
.\build\Invoke-Analysis.ps1
Import-Module Pester -RequiredVersion 5.7.1
Invoke-Pester ./tests -CI
```

Run `.\build\Test-Startup.ps1` before other CLI calls to measure first stdout from a fresh 5.1 process via cmd. Use `.\verification\Test-Terminal.ps1` from each host to check interactive startup, resize, keyboard navigation and screen restoration on q and Ctrl+C. The verification script compiles a local Windows pseudoconsole helper for this test only. The 5.1 startup limit is strictly below 500 ms. CI also runs the unpacked ZIP in a Windows Server Core container.

Run `.\verification\Test-AgentConsole.ps1` in a fresh host to check foreground handoff with temporary agent executables. Add `-HerdrPath` with the absolute path of a trusted Herdr executable to check two workspaces, simultaneous requests, attach, detach, independent shutdown and resume. The test uses an isolated server and simulated accounts.

To smoke-test the archive in each host, run the following from a fresh PowerShell process. It checks the sidecar, resolves the extensionless command on a temporary PATH, runs read-only diagnostics and exercises export, apply preview and updater extraction.

```powershell
$zip = .\build\New-Package.ps1
.\verification\Test-Release.ps1 -Archive $zip.FullName
```

On a local Windows container engine compatible with LTSC 2025, run `.\verification\Test-ServerCore.ps1 -Archive $zip.FullName`. Keep the workflow's PowerShell 7.4.22 x64 ZIP at `.tools\pwsh.zip` or pass its path with `-PowerShellArchive`. The runner checks both hashes, then mounts the unpacked files read-only in two fresh Server Core containers. It checks the OS, PowerShell version, automatic direct provider selection, status, apply preview and direct provider operations without installing an MSI.
