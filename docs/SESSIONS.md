# Agent sessions on Windows

ShellWave CLI opens installed Windows agents in your current console or in a persistent [Herdr workspace](https://herdr.dev/tui/docs/windows-beta/). Herdr is optional. The CLI does not install agents, grant permissions, run account setup automatically or open a network listener.

## Sign in

Run `shellwave auth list` to check installed agents and Herdr. Run `shellwave auth login AGENT` in a real terminal. Use the provider's own prompts for browser sign-in, device codes, credentials, model selection or account switching. The child owns the console. ShellWave does not intercept the exchange, read credential files or store tokens.

| Agent | Native login or setup | Status | Sign out |
| --- | --- | --- | --- |
| [Claude Code](https://code.claude.com/docs/en/cli-reference) | `claude auth login` | `claude auth status` | `claude auth logout` |
| [Codex](https://developers.openai.com/codex/auth/) | `codex login` | `codex login status` | `codex logout` |
| [Grok Build](https://docs.grok.com/build/cli/reference) | `grok login` | Explicit authentication notice from `grok models` | `grok logout` |
| [OpenCode](https://opencode.ai/docs/cli/providers/) | `opencode auth login` opens the provider picker | Saved connection count | `opencode auth logout` |
| [Hermes](https://hermesagent.com/docs/reference/cli-commands) | `hermes model` | Unknown | Manage credentials directly with `hermes auth` |
| [Goose](https://goose-docs.ai/docs/getting-started/providers/) | `goose configure` | Optional provider test with `--check` | Manage providers directly with `goose configure` |

```powershell
shellwave auth login codex --device-auth
shellwave auth status codex --json
shellwave auth login opencode
shellwave auth logout grok --yes --what-if
```

* Device authentication is available for Codex and Grok. It still requires a person to approve sign-in. Login and logout refuse redirection, `--json` and `--quiet`. Use `--what-if` to preview either. Logout requires `--yes`. Signing out does not close running agents.
* Press Ctrl+C during device login to cancel. Approval happens in your browser. ShellWave watches for the interrupt key while the device command waits and returns exit 1 on cancellation. Your previous account may still be signed in.
* Status is explicit. The CLI and Sessions screen report `signed-in`, `signed-out` or `unknown`. Noninteractive probes discard stderr. Only Grok and OpenCode require inspecting bounded stdout in memory. Raw provider output never enters the result or ShellWave logs.
* Grok can return exit 0 and list public models while signed out. Only a recognized first-line authentication notice counts. Other formats return `unknown`. OpenCode reports `data.savedConnections` from `auth list --format json` without exposing account labels. Stored connections alone leave `data.status` unknown.
* `shellwave auth status goose` skips the provider test. Adding `--check` runs [Goose's own provider test](https://github.com/block/goose/blob/v1.45.0/crates/goose-cli/src/commands/info.rs). This can request device approval and sends a small model request that may use quota. In a terminal, follow Goose's prompts. With JSON, quiet mode or redirection the check runs without input for up to 30 seconds. A successful test returns `data.providerCheck=verified`. An incomplete or failed test returns `unverified` and exit 1. A skipped test returns `not-run`. Account status stays unknown because a provider can also be local. Use `--what-if` to preview without contacting it.
* A failed Codex status check returns `unknown` because a failed probe can have several causes. Claude's status exit code 1 maps to `signed-out`. ShellWave accepts no password or token arguments. Duplicate flags and options unrelated to the action are rejected.
* For shell-specific keys, custom endpoints, profiles or configuration directories, use `--backend foreground`. New Herdr servers inherit only selected Windows runtime, profile and console variables, including PATH. ShellWave rejects known conflicting overrides on managed launch. An existing server keeps its original environment. Agents can still access files and credentials available to the Windows user. Use trusted projects and approved binaries.
* Discovery checks fixed native paths, including npm's installed x64 executable for Claude Code, Codex and OpenCode. ARM64 executables are not recognized yet. The resolver skips scripts, reparse points outside recognized installation layouts, GUI binaries and project-local PATH shims. For a trusted portable console executable, set `SHELLWAVE_AGENT_CLAUDE`, `SHELLWAVE_AGENT_CODEX`, `SHELLWAVE_AGENT_GROK`, `SHELLWAVE_AGENT_OPENCODE`, `SHELLWAVE_AGENT_HERMES`, `SHELLWAVE_AGENT_GOOSE` or `SHELLWAVE_AGENT_HERDR` to its absolute path on a local fixed drive. The binary format checks do not authenticate its publisher. An invalid override disables fallback.

## Run and reconnect

```powershell
shellwave session start claude --cwd "C:\projects\app" --backend foreground
shellwave session start goose --backend herdr --what-if

# Capture a managed session ID and attach in this terminal.
$raw = shellwave session start codex --backend herdr --request-id review42 --json
if ($LASTEXITCODE) { throw ($raw | ConvertFrom-Json).message }
$result = $raw | ConvertFrom-Json
$id = $result.data.id
shellwave session list
shellwave session attach $id
```

The default backend selects Herdr when available, otherwise foreground. Without Herdr a foreground command holds the console until the agent exits. It cannot detach. JSON, quiet and redirected commands cannot open an interactive client. A managed start returns immediately after terminal creation. Check agent readiness in the terminal. `session attach ID --json` gives connection instructions without switching consoles.

Each managed launch creates a workspace in a dedicated local Herdr session. ShellWave tracks the returned terminal identity and the host process start time. Inside Herdr, press **Ctrl+B, then q** to detach while keeping the agent running. A server shutdown or reboot ends its processes. An empty server may stay available for later sessions. Use `herdr session list --json` to inspect named servers. A manual server stop affects every workspace in that server.

* Use `session stop ID --yes` to close an owned managed terminal. Unsaved work can be lost. Prefer exiting normally inside the agent. `session forget ID --yes` removes a stopped record and leaves provider history alone.
* Use `session resume ID` for a stopped conversation. Claude and Grok receive an explicit UUID at launch. When available, ShellWave records an ID reported by Herdr for the same agent. It ignores transcript paths. For other sessions supply `--conversation PROVIDER_ID`. Use the exact ID from the agent in the correct account and directory. OpenCode can create a new conversation if the ID is missing. ShellWave never guesses from the latest history. See [Herdr restore semantics](https://herdr.dev/tui/docs/session-state/).
* Use `--request-id` on start to return the same 12-character `data.id` on retry while the record exists. Conflicting launch settings fail. Concurrent writers wait up to four seconds for the registry lock. If it stays busy, retry with the same key. Preview commands do not launch agents.
* ShellWave records the terminal before sending the launch command. If it cannot confirm delivery, it returns exit code 1, `changed: true` and the ID. Check `session list` and attach to inspect the terminal. A retry with the same key returns the saved record without sending a second command. An unreachable server gives unknown state.
* ShellWave rejects malformed registry data, duplicate terminal identities and Herdr replies over 2 MiB. The registry limit is 4 MiB. Forget old stopped sessions before the registry fills. If a pane changes during an operation, refresh the list and verify your selection.
* Local records live in `%LOCALAPPDATA%\ShellWave\cli\sessions.json`. They include agent, project, backend, process and terminal identifiers, and available conversation IDs. ShellWave excludes this registry from export and never logs terminal output. Herdr and the agents manage their own files and logs independently. ShellWave disables Herdr pane history and automatic conversation restoration in its dedicated configuration.

## Work in a separate copy

```powershell
shellwave session start codex --worktree fix-login
```

This starts the agent in its own Git worktree on the branch `shellwave/fix-login`, so two agents can work on one project without changing each other's files. ShellWave creates the worktree if it is missing. Stopping or forgetting the session keeps it. See [worktrees](COMMANDS.md#worktrees) for listing and removing them.

## Name, search and control

```powershell
shellwave session rename $id "Login fix"
shellwave session note "Login fix" "Waiting for the API key from Kim"
shellwave session find login

shellwave session send "Login fix" "Run the tests and fix what fails"
$raw = shellwave session wait "Login fix" --timeout 900 --json
if (($raw | ConvertFrom-Json).data.state -in 'idle','done') { shellwave session read "Login fix" --lines 40 }
```

* `rename`, `note`, `find`, `read`, `send` and `wait` accept the session ID or a name that only one session has. The other actions need the ID. Names and notes are saved in the local session file, so do not put passwords in them. They appear in `session list` and in its JSON as `name` and `note`.
* `read`, `send` and `wait` need a running Herdr session. ShellWave checks the server, the terminal and the agent before it reads or sends. A foreground session belongs to its own console and returns exit code 2.
* `read` prints terminal text without colors or control sequences. Herdr may scroll an idle full-screen agent for a few seconds to collect older lines. While an agent works, you may get only the visible screen.
* `send` works only when Herdr reports the agent as `idle` or `done`. It refuses when the agent is working, waiting for an answer or in an unknown state. It also refuses when the screen seems to show a menu or a yes/no question. This check is a safeguard. It cannot recognize every dialog, and an answer that contains such text can also trigger it. Use `session attach` to answer questions and approvals yourself.
* `send` takes text on one line and submits it once. ShellWave refuses a line break on the command line with exit code 2. With the [profile script](COMMANDS.md#add-tab-completion-and-explain-last), several lines are accepted and joined into one. If delivery cannot be confirmed, it returns exit code 1 with `changed: true`. Read the session before sending again. ShellWave never repeats the text on its own.
* `wait` returns `data.state` as `idle`, `done`, `blocked` or `stopped` with exit code 0. When the time runs out, it returns exit code 1 with `data.timedOut` set to `true`. An agent that is already idle ends the wait at once. Stopping a wait does not stop the agent.
* Herdr does not report the state of Goose. You can read a Goose session, but `send` and `wait` refuse it with exit code 2.

## Dashboard

The 0.4.1 dashboard lists each supported agent and your saved sessions, with running sessions first. Select a row and press **Enter** to open it in Sessions. For an installed agent, ShellWave then offers to start a session. For a running Herdr session, it offers to attach. Nothing starts until you press **y**.

Press **7** to open Sessions directly. Press **a** to change the agent, **d** to change the project and **b** to change where it runs. Use **s** to check the account, **l** to sign in or **n** to start. Select a row with j/k or the arrows, then press **Enter** to attach, **r** to resume, **x** to stop or **f** to refresh. Quitting ShellWave leaves managed sessions running.

Discovery only checks for installed executables and reads session state. ShellWave shows an account as unchecked until you press **s**. A session whose state cannot be confirmed is listed as unverified, separate from the active count. Attach and stop stay unavailable for it.

## OpenCode and Herdr

Herdr's integration is optional. If OpenCode opens but Herdr misses activity, check the OpenCode log locally for `Plugin must export a default definition`. OpenCode 2.6.6 can display a normal prompt even after rejecting Herdr plugin v10. Herdr 0.8.2 can report its own bundled v10 as current.

Back up your OpenCode configuration and plugins first. With a trusted [Herdr 0.9.5](https://github.com/herdrdev/herdr/releases/tag/v0.9.5) executable, run the following commands to update only the OpenCode integration.

```powershell
herdr --version
herdr integration status
herdr integration install opencode
herdr integration status
```

Expect v13 with this version. The installer writes plugin files and registers the TUI integration in OpenCode's configuration. Review the diff if you have custom plugins. Start a fresh OpenCode process after saving your work. Plugin loading does not establish provider login or model access.

## Verification

The [console fixture](../verification/Test-AgentConsole.ps1) exercises native sign-in handoff, status output suppression, keyboard input and the foreground lifecycle. Pass `-HerdrPath` with a trusted Herdr executable to also test managed launch, attach, detach and stop. The fixture never authenticates a real account. Agent readiness notifications depend on Herdr detection. Goose runs as an ordinary terminal program. See [verification](VERIFICATION.md) for tested versions and limitations.
