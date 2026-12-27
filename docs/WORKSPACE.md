# Desktop profiles, sessions and Connect

## Move an agent selection between PCs

Desktop and the PowerShell CLI share a portable workspace profile. In Desktop use **Copy profile**, then save the text as `.shellwave\workspace.json` under a trusted project or supply a local file explicitly.

```powershell
shellwave workspace show --file .\selection.json
shellwave workspace start codex --file .\selection.json --what-if
shellwave workspace start codex --file .\selection.json
```

The default file location is a CLI convention. Without a profile, `show` discovers all six supported agents. `start` requires a profile and runs only the explicitly named agent through the normal session launcher. A profile never launches programs on discovery. Use `--cwd` to select another project. Relative file names resolve against that folder. Linked files require explicit selection.

To reuse a selection across tasks, preview `shellwave team run "Check the tests" --workspace .\selection.json --what-if` or `shellwave team review --workspace .\selection.json --what-if`. See [team selection rules](TEAMS.md#reuse-a-team) for supported tools and retries.

To send the detected selection to Desktop, run `shellwave workspace export` and copy its JSON to **Paste profile** in Desktop. To send just the tools behind live CLI sessions, use `shellwave workspace active`. Either command returns exit 3 when there is no selection. Use the plain output for Desktop. With `--json` the profile is inside the CLI result's `data` field.

To export a specific team, use `shellwave workspace export --agents codex,claude --agent claude`. The plural `--agents` selects two to four different installed agents from Claude, Codex, Grok and OpenCode, in the order given. The optional singular `--agent` picks a preferred Desktop client from that selection. A missing agent stops the entire export with exit code 3. Only `workspace export` accepts `--agents`.

Without `--agents`, export includes every detected agent, including Hermes and Goose if installed. Those two support interactive sessions only. Use an explicit team selection when [saving a profile for team runs and reviews](TEAMS.md#reuse-a-team).

| CLI agent | Desktop tool |
| --- | --- |
| claude | claude-code |
| codex | codex-cli |
| grok | grok-build |
| opencode | opencode |
| hermes | hermes |
| goose | goose |

Use `shellwave workspace export --agent claude` to include a preferred Desktop client. Desktop accepts Claude Code, Codex CLI or OpenCode for this setting. The client must be part of the exported selection. The same option works with `workspace active`. Omitting the option leaves the preference unset.

On import, `workspace show` displays the selected client as `data.preferredAgent`. To use that client, inspect the profile and preview the launch with `shellwave workspace start preferred --file .\selection.json --what-if`. Remove `--what-if` to start it. The CLI requires an explicit file and verifies that the preferred client is listed in Tools. This does not change the default for other projects.

Use one JSON object with unique property names. A repeated field such as `Tools`, even if spelled with a JSON escape, stops the command with exit code 2. Comments and trailing commas are invalid. ShellWave checks the structure of model, server and skill references without fetching them or looking them up in a catalog.

Desktop owns its models, servers, skills, approvals and private preferences database. The CLI displays additional tool IDs in `data.otherTools` and ignores other resources. Keep the original profile for those settings. Exports omit credentials, paths, session handles and transcripts. Older Desktop builds may lack some tool IDs.

## Check this computer

```powershell
shellwave connect status
shellwave connect sessions --json
shellwave session list
```

Use `shellwave policy --json` to check [Desktop permission to install or upgrade Connect](ENTERPRISE.md#shared-desktop-policy-for-connect). Status reads the Windows service named ShellWaveConnect, checks for the standard per-user Desktop process in the current Windows session and reports the local CLI session list. Unavailable can mean missing or inaccessible. Portable and Store processes may be absent. The CLI has no supported interface for live Desktop conversation history. The active profile is a one-way selection snapshot. It cannot resume conversations in another product.

The local status response includes the registered Connect MSI version in `data.installedVersion` and a warning in `data.upgradeIssue` when the CLI cannot verify an in-place upgrade. Both fields are null on a clean machine. The CLI checks the installed MSI and service executable against Desktop's 0.27.0 minimum for preserving device approvals. It never reads the approvals. This check cannot guarantee that a third-party installer preserves them.

If the installed build is too old, review approvals in Desktop before deciding whether to uninstall and reinstall. Removal deletes those approvals. If a version is unreadable, check `shellwave doctor` and Windows Installed apps first. An upgrade issue does not prevent an explicitly confirmed removal.

## Monitor a managed host

ShellWave Connect serves approved device data. Its peer protocol does not provide remote CLI controls. The optional commands below use Windows PowerShell remoting over HTTPS with Kerberos and the current identity. They neither change Connect grants nor start a server. The machine administrator must approve each destination in [CLI policy](ENTERPRISE.md). Use a domain-joined host with a valid WinRM HTTPS listener, a matching DNS name, appropriate Windows permissions and this CLI installed machine-wide at `%ProgramFiles%\ShellWaveCLI`. No password prompt or credential forwarding is supported.

```powershell
shellwave connect sessions build01.example.org --what-if
shellwave connect sessions build01.example.org --json
shellwave connect stop build01.example.org 012345abcdef --what-if
```

Only ID, agent, backend, state and activity are returned for up to 200 sessions owned by the remote identity. Check `total` and `truncated`. If the remote host returns an incomplete page, duplicate IDs or an unrecognized session state, the command exits with code 3. Check the CLI version on the managed host before retrying. The remote Windows logon may not have access to interactive Herdr terminals. A stop is restricted to a managed session that passes the remote CLI's ownership checks. After reviewing the target, replace `--what-if` with `--yes` to stop it. Unsaved changes can be lost. On timeout, inspect session state before retrying. The command never accepts arbitrary remote script text.
