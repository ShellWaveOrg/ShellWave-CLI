# Moving from 0.5.0 to the 0.8.1 preview

Download the [unsigned 0.8.1 preview](https://github.com/ShellWaveOrg/ShellWave-CLI/releases/tag/v0.8.1). You can evaluate it without installing an MSI, changing PATH or moving any user files. An extracted copy still shares your Windows account's CLI state. Use a separate test account if you need independent settings and history.

If you deployed an earlier development build with registry controls, [migrate its policy key](ENTERPRISE.md#migrate-an-earlier-development-policy) before replacing the CLI or applying a Desktop policy kit. Public 0.5.0 installations have no CLI policy key to move.

**Before running agents**, check which launcher you are using. The 0.5.0 launcher does not enforce the preview's machine policy or monthly budget. Starting it can incur charges that the preview budget never sees.

## Identify and protect the current installation

In PowerShell, run these commands from a directory outside the preview.

```powershell
Get-Command shellwave -All
where.exe shellwave
shellwave version
shellwave config list --json
shellwave session list --json
```

Record the full path of the working CLI launcher and its installation channel. Desktop can also supply an executable called shellwave. In cmd.exe use `where shellwave`. If multiple launchers appear, verify the version by absolute path.

Run `shellwave worktree list` in each Git project. Save work in active sessions and worktrees before changing installations. Close writers before taking a backup. Keep a private copy of the following files as applicable.

| Location | What to preserve |
| --- | --- |
| `%APPDATA%\ShellWave\cli\config.json` | Per-user settings |
| `%PROGRAMDATA%\ShellWave\cli\config.json` | Machine settings, managed by the administrator |
| `%LOCALAPPDATA%\ShellWave\cli` | Personal prompts, session registry, history, logs and any preview team snapshots or budget |
| Each Git repository and its worktrees | Uncommitted files, branches, project prompts and workspace profiles |

The registry of sessions contains metadata. Copying it does not preserve running terminals. Avoid restoring stale process references over newer sessions. Keep backups and analytics exports private because they can include project locations and personal notes. `shellwave export` describes component state and settings. It cannot back up your agent work.

## Evaluate the preview

Open the checkout or a fresh directory containing a verified preview ZIP's extracted files. Run the local launcher explicitly.

```powershell
.\shellwave.cmd version
.\shellwave.cmd config list --json
.\shellwave.cmd setup --json
.\shellwave.cmd policy --json
.\shellwave.cmd session list --json
.\shellwave.cmd analytics report --days 30 --json
```

Check the version, settings and expected session IDs. On a first interactive launch press **Esc** to skip setup. From a trusted Git project, use the preview launcher's full path to try `team review --what-if`. Check the [review scope and worktree behavior](TEAMS.md) before starting paid work. A preview never needs your account credentials for these checks.

| Existing data | Behavior across versions |
| --- | --- |
| Settings, personal prompts and session labels | Both launchers use the same files. An edit can be visible immediately in the other version. |
| Ordinary run history | The preview reads retained 0.5.0 records. The older launcher skips team records. Switching back does not recover rotated or cleared records. |
| Team activity | Use the preview for `tasks watch all` and `analytics team ID`. Never use the older history view as a complete spending report. |
| Monthly budget | Tracking starts when enabled. Older calls are not charged retroactively, even when they appear in analytics. The counter is separate from history. |
| Automation | The JSON envelope stays at schema version 1. Check the CLI version before using new commands and tolerate additional fields. See [contracts](CONTRACTS.md). |

## Upgrade or roll back

For a side-by-side evaluation, finish or cancel team jobs using the preview and inspect each retained worktree. Close the preview and return to the saved launcher path. Verify its version before resuming work. No PATH edits are required. Do not delete shared state to remove an extracted copy. If you configured a scheduled update, follow the [unregistration instructions](MANAGED-UPDATES.md) before removing its target.

Once a release is published, use the channel that owns your installation.

- **MSI** users should run the newer MSI. Windows Installer can refuse a downgrade. Keep the prior installer and a backup. If a rollback is required, remove the newer MSI through Windows Installer before reinstalling the approved previous version.
- **Scoop** users should manage the package through Scoop. Check command precedence after any change.
- **Script installations** can use the [pinned update procedure](../packaging/README.md). Self-update only moves forward. The unsigned public preview is ineligible for the managed scheduled task.
- **Portable ZIP** users can keep each version in its own directory and switch launcher paths.

If an organization requires the preview's [machine policy](ENTERPRISE.md), coordinate rollback with the administrator. Use Windows application controls to restrict older binaries as needed. A CLI setting alone cannot enforce a policy across versions or other clients.

## Hosted upgrade tests

CI runs the portable migration check below on both PowerShell editions. The disposable installer jobs also compare the downloaded 0.5.0 MSI with its pinned SHA-256 before use. They test rollback after a forced upgrade failure, run the restored 0.5.0 launcher, then test a successful upgrade, downgrade refusal and removal. A separate synthetic predecessor covers deletion of an obsolete script. These are destructive Windows Installer tests for disposable runners only.

## Reproduce the compatibility check

From a trusted checkout, supply the original [0.5.0 release ZIP](https://github.com/ShellWaveOrg/ShellWave-CLI/releases/tag/v0.5.0) to the following command in each PowerShell edition.

```powershell
.\verification\Test-Migration.ps1 -PreviousArchive .\ShellWave.CLI-0.5.0-x64.zip
```

The verifier checks the published SHA-256, builds a fresh candidate ZIP, and exercises both launchers using temporary user directories, simulated agents and a synthetic stopped session. It checks rollback and reopening the preview. It does not install software, change PATH, use live accounts or test resuming a live terminal.
