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

Set the three release values together. The ZIP pin covers the entire package including the command shim. ShellWave requires Windows to validate every PowerShell signature against the selected signer and checks that each signature has a timestamp certificate before loading the update. Invalid settings fail closed for operations that require policy. The policy command omits the update URL. For signed installations see [daily updates](MANAGED-UPDATES.md).

These are client controls. Users who can change the CLI or run an agent directly can bypass client restrictions. Use OS permissions and execution controls separately. Do not use read-only tool requests as a sandbox. A local monthly budget is a usage warning and launch guard, not a provider billing limit.

## Migrate from 0.5.0

Follow the [migration and rollback guide](MIGRATION.md) before deploying the preview. Version 0.5.0 does not enforce the new registry policy or account for agent calls against the new budget. Restrict access to older launchers independently if enforcement is required.
