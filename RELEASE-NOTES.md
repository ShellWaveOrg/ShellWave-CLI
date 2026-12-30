# ShellWave CLI 0.8.1 (unsigned preview)

Choose the per-user x64 MSI for installation or extract the ZIP to try the CLI without changing PATH. Both packages are unsigned. This release makes the first minutes easier. Your settings, session names and history carry over from 0.8.0.

* `shellwave help` starts with the four commands to try first. `--help`, `-h` and `--version` work too.
* `shellwave setup` lists one next step per line and links to each agent's installation page when none is installed.
* Guided setup starts, signs in or changes the folder with one key. Starting still asks first.
* Typing an agent name, `start` or `login` as a command suggests the full command, also in redirected output. Without a name it suggests an installed agent.
* A mistyped `session` or `auth` command points to `shellwave help session` or `shellwave help auth`.
* When Windows blocks PowerShell scripts, for example after an MSI install, `shellwave` says how to allow them. It never changes the setting.
* `shellwave setup` and guided setup say that seeing when an agent needs you takes the optional Herdr, when it is missing.
* Claude Code installed with npm is found on x64.
* The PowerShell installer prints its blocked-scripts message once, without error details.

# ShellWave CLI 0.8.0 (unsigned preview)

Choose the per-user x64 MSI for installation or extract the ZIP to try the CLI without changing PATH. Both packages are unsigned. Use the MSI to upgrade an existing MSI installation.

* Press **w** on Dashboard for onboarding or run `setup` from a script.
* Delegate work in parallel, request independent reviews and watch task progress. Use `--what-if` before sharing project data.
* Search retained runs, compare project and agent costs, and set a monthly reported-spend guard.
* Exchange agent selections with Desktop and inspect the local Connect service. Approved hosts support session listing and stop over WinRM HTTPS.
* Inspect administrator policy with `policy`. Signed per-user installations can opt into managed updates.

See the [migration notes](docs/MIGRATION.md) and [enterprise controls](docs/ENTERPRISE.md). No new settings, contacts with remote hosts or scheduled tasks are enabled by upgrading alone.

# ShellWave CLI 0.5.0 (unsigned preview)

* OpenCode 2 diagnostics distinguish sign-in problems from unreachable model servers without printing provider logs.
* Git operations reject inherited repository overrides. Review previews list included paths and diff size. Ask, Compare and Review support `--text-only`.
* Automatic removal uses MSI registration. Native package timeouts stop later writes and report uncertainty.
* Script updates verify the destination scope, version and staged module. Config writers serialize changes.
* Doctor reports workspace dependencies. Session views render visible rows, and package cards distinguish changes from no-ops.

* `ask`, `explain` and `compare` send a question, an error or a log to Claude Code, Codex, Grok or OpenCode and print the answer. `compare` asks up to four agents at once. ShellWave requests read-only tools unless you add `ask --edit` in a Git project.
* `review` looks for defects in your Git changes, and `commit-message` drafts a message for the staged ones. Neither changes files or commits.
* `prompt` keeps prompts to reuse with `ask` and `compare`. Projects can share theirs in `.shellwave\prompts`.
* `worktree` and `session start --worktree NAME` give each agent its own copy of a Git project. ShellWave refuses to remove a copy that holds unsaved work.
* `context` shows the instruction files, MCP servers and skills each agent would load in a folder. It starts no agent.
* Sessions can have names and notes. `session find`, `read`, `send` and `wait` search and control them from a script. The last three need Herdr.
* `history` and `usage` show past runs with time, tokens and cost. Questions and answers are never saved. `SHELLWAVE_HISTORY=off` turns this off.
* The dashboard has an Ask page on **8** and a command list on **Ctrl+P**.
* Commands print cards in a terminal: status, sessions, history, answers, checks and errors line up in one style, with the next command below. Scripts, pipes and `--json` get the same output as before.
* Every dashboard page uses the same cards. Doctor puts failed checks first and shows how to repair the selected one.
* `help COMMAND` explains one command, and `help --all` prints the complete syntax. A mistyped command suggests the closest one.
* Press **y** on the Ask page to copy the answer.
* `shell-init` prints an optional PowerShell script with Tab completion and `explain-last`. ShellWave never edits your profile.
* Adds a per-user Windows installer (MSI) that upgrades in place and uninstalls from Settings > Apps. It replaces a copy from the PowerShell installer.
* `shellwave self-update` and `install.ps1` no longer overwrite a copy that the Windows installer manages.

# ShellWave CLI 0.4.1 (unsigned preview)

To install or upgrade for your Windows account, quit ShellWave and run the [PowerShell one-liner](README.md#install-from-powershell). `shellwave version` should then show `ShellWave CLI 0.4.1`.

* Commands no longer fail when `SHELLWAVE_PS` selects Windows PowerShell 5.1 and you start ShellWave from PowerShell 7. This affected `doctor`, `self-update` and direct MSI installs. Version 5.1 was picking up PowerShell 7's built-in modules.

# ShellWave CLI 0.4.0 (unsigned preview)

To install or upgrade for your Windows account, quit ShellWave and run the [PowerShell one-liner](README.md#install-from-powershell). When `shellwave version` shows `ShellWave CLI 0.4.0`, run `shellwave` to open the dashboard.

**Public installer update, 23 December 2026.** The one-liner now checks the PowerShell execution policy before downloading. If scripts are blocked, it explains [how to allow local scripts](README.md#powershell-blocks-scripts). The v0.4.0 ZIP is unchanged.

* The dashboard now opens on your agents and sessions. It shows which agents are installed, which sessions are running, the project each one belongs to and anything that needs attention. Desktop and Connect moved to a single line below.
* Press **Enter** on an agent or session to open it in Sessions. ShellWave checks the inventory again and asks before it starts or attaches.
* Sessions shows the agent, project and next action together, and puts running sessions first. The list stays on screen while it refreshes.
* Flicker is fixed at its source. Each update now reaches the terminal as one write containing only the rows that changed. An idle screen writes nothing. Older consoles receive one complete screen per update.
* The logo is now the ShellWave nautilus. It swims in once at launch, its wave lifts the name into place, and then the screen stays still. Any key skips it. ShellWave follows the Windows Animation effects setting, and `SHELLWAVE_MOTION=off` turns it off.
* The logo has Unicode, box drawing and plain ASCII versions, with a larger nautilus in windows of at least 86 columns by 26 rows. Every symbol in the new screens is in Cascadia Mono or has a simpler fallback, so no special font is needed.
* Colors are calmer and follow your terminal's background. Set `SHELLWAVE_THEME` to `light` or `dark` if ShellWave picks the wrong one.
* Press **1–7** to jump to a page, including **7** for Sessions. Read-only discovery on Dashboard, Doctor and Sessions remembers the destination. Press **Esc** to cancel a pending switch.
* The installer in the ZIP now makes `shellwave` available in the PowerShell window you run it in, as well as in new windows.

# ShellWave CLI 0.3.0 (unsigned preview)

After the [PowerShell one-liner](README.md#install-from-powershell), run `shellwave version` in the same window. After a manual ZIP installation, open a new PowerShell window from Start first. When you see `ShellWave CLI 0.3.0`, run `shellwave` to open the dashboard. If the command is unrecognized, [refresh the current window's PATH](README.md#shellwave-is-not-recognized).

* The CLI source and runtime include the Apache 2.0 license and attribution notice. The installer, update validator and release checks now require both files.
* To upgrade from 0.2.3 or earlier, extract the verified new archive. From that folder run `.\install.ps1 -SourcePath $PWD -WhatIf`, review the plan, then repeat without `-WhatIf`. Add `-Scope Machine` in an elevated shell for an existing machine installation. Earlier updaters reject these new archive entries.
* See [OpenCode integration](docs/SESSIONS.md#opencode-and-herdr) for an optional plugin fix. ShellWave does not install or upgrade Herdr, agents or their plugins.
* [Verification](docs/VERIFICATION.md) tracks outstanding Server Core and signed deployment checks. No public update channel is configured.

## ShellWave CLI 0.2.3

* Recognize the explicit grok.com sign-in notice from Grok Build 1.0.104. Public model listings alone still leave authentication unverified.

## ShellWave CLI 0.2.2

* Ctrl+C during device login now cancels the child and returns exit 1 without the batch termination prompt.
* Grok status recognizes explicit authentication notices. OpenCode status counts saved connections while keeping account details private.
* Goose provider verification is opt-in via `auth status goose --check`. This can require device approval and consume model quota.

## ShellWave CLI 0.2.1

* Concurrent starts with the same request ID now return the same session ID. If a launch response is lost, check `shellwave session list` before trying again.
* ShellWave checks the selected terminal again before sending input, attaching or closing it. It rejects ambiguous session records, malformed replies and stale TUI confirmations.
* New Herdr servers inherit a limited set of Windows environment variables. Use `--backend foreground` for shell-specific credentials and profiles.
* Hardened native executable checks and authentication options. A failed Codex status probe now reports `unknown`.

## ShellWave CLI 0.2.0

* Added the Sessions screen, CLI session management, foreground launch and optional persistent Herdr workspaces.
* Added native sign-in and setup for Claude Code, Codex, Grok Build, OpenCode, Hermes and Goose. Codex and Grok Build support device-code sign-in. Credentials remain with each agent.
* Added a Windows pseudoconsole test with an isolated sign-in fixture. Real account access and Server Core remain unverified.

## ShellWave CLI 0.1.0

Initial Windows x64 CLI with an interactive dashboard, component health checks, troubleshooting, scoped configuration, package previews, JSON automation and version 1 manifests.

* Desktop and Connect have separate MSI lifecycles. Connect removal deletes approvals.
* WinGet and direct MSI operations require verified deployment inputs. No public package IDs, MSI feed or CLI update channel are bundled.
* Stats reports installation and retained failure counts. Usage totals are unavailable.
* Server Core CI is configured for diagnostics, status, direct inventory and preview. The container run and live deployment remain unverified.

This is an unsigned development build. The WinGet submission is a draft. See [release preparation](packaging/README.md) and [open questions](docs/QUESTIONS.md).
