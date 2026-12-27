# Machine policy and deployment

The CLI reads the 64-bit registry view at `HKLM\SOFTWARE\Policies\ShellWave\CLI`. Configure these values using your existing Windows management system. Use `shellwave policy --json` to inspect effective controls. Defaults allow local use, enable no remote destinations and configure no managed feed.

| Name | Registry type | Meaning |
| --- | --- | --- |
| DisabledAgents | REG_MULTI_SZ | One of claude, codex, grok, opencode, hermes or goose per string. Blocks agent calls and new sessions. Inventory and logout remain available. |
| DisableEdits | REG_DWORD | 1 blocks explicit agent editing and interactive session access because sessions can edit files. |
| DisableSessions | REG_DWORD | 1 blocks session launch, resume, attach and send. Monitoring and stopping remain available. |
| RemoteHosts | REG_MULTI_SZ | Exact fully qualified DNS names authorized as outgoing [WinRM destinations](WORKSPACE.md). No wildcards. |
| UpdateUrl | REG_SZ | Direct HTTPS URL of the approved ZIP. No credentials, query, fragment or redirect. |
| UpdateSha256 | REG_SZ | Approved 64-character SHA-256 digest of the entire ZIP. |
| PublisherThumbprint | REG_SZ | Approved 40-character Windows signer thumbprint. |

Set the three release values together. The ZIP pin covers the entire package including the command shim. Windows must validate every PowerShell file against the selected signer before ShellWave loads the update. Invalid settings fail closed for operations that require policy. The policy command omits the update URL. For signed installations see [daily updates](MANAGED-UPDATES.md).

These are client controls. Users who can change the CLI or run an agent directly can bypass client restrictions. Use OS permissions and execution controls separately. Do not use read-only tool requests as a sandbox. A local monthly budget is a usage warning and launch guard, not a provider billing limit.

## Migrate from 0.5.0

1. Keep existing configuration and session files in place. The new commands use the same schema version 1 result envelope. Existing scripts can continue using the public 0.5.0 release.
2. To evaluate the development build side by side, extract its ZIP into a fresh folder and invoke `.\shellwave.cmd version` and `.\shellwave.cmd setup`. Run `Get-Command shellwave -All` to check precedence if an unrelated Desktop command named shellwave.exe is present.
3. Use `team run "Check project layout" --what-if` before sending project data. Keep workflows under source control. Inspect agent worktrees before removal. Running agents may incur charges.
4. Use the original installation channel for upgrades once a release is published. MSI users should close the CLI and use the next MSI. Scoop users should use Scoop. Script installations support pinned updates. A newer development MSI can prevent downgrades, so prefer the ZIP for evaluation.
5. To roll back a side-by-side evaluation, stop its jobs and switch back to the old launcher. Unregister any scheduled update before removing its installation. Keep saved changes and back up local CLI metadata before removing files.
