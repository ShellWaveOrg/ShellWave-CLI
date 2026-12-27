# Machine policy and deployment

The CLI reads the 64-bit registry view at `HKLM\SOFTWARE\Policies\ShellWaveCLI`. Configure these values using your existing Windows management system. Use `shellwave policy --json` to inspect effective controls. Defaults allow local use, enable no remote destinations and configure no managed feed.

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

## Shared Desktop policy for Connect

The CLI also reads Desktop's machine-only `AllowConnectInstall` DWORD at `HKLM\SOFTWARE\Policies\ShellWave` in the 64-bit view. A value of 0 blocks installation and upgrades of the Connect service through either package provider, including `apply`. A value of 1 or an absent setting permits normal package checks. An invalid value, an unreadable policy or Desktop's `ShellWave-Replacing` marker blocks deployment. The effective decision is `data.allowConnectInstall` in `shellwave policy --json`. User policy cannot override it.

A blocked plan returns exit 3 before any package or settings changes. The CLI checks again before dispatching a Connect install or upgrade. If policy changes after another component was installed, check the per-operation results for partial success. Inventory, already satisfied requests and explicit removal are outside this control. This setting does not authorize remote access or grant device sharing.

## Migrate an earlier development policy

Earlier unreleased builds used `HKLM\SOFTWARE\Policies\ShellWave\CLI`. Desktop's policy kit replaces the parent tree, so applying a Desktop policy can erase that subkey. Before updating either product, pause deployment and preserve the approved settings in your management system. Deploy the complete CLI values and types to `HKLM\SOFTWARE\Policies\ShellWaveCLI`. The new key takes precedence as a unit. The CLI refuses policy-dependent operations if only the old key is present.

Compare `shellwave policy --json` with the intended settings and verify the managed URL and digest separately. Retire the old key after retiring launchers that depend on it. If Desktop already replaced the tree, restore settings from the approved source. The CLI cannot distinguish erased policy from a new installation. It never writes or migrates the registry automatically.

## Migrate from 0.5.0

Follow the [migration and rollback guide](MIGRATION.md) before deploying the preview. Version 0.5.0 does not enforce the new registry policy or account for agent calls against the new budget. Restrict access to older launchers independently if enforcement is required.
