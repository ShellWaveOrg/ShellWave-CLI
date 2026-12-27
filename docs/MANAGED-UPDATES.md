# Opt-in managed updates

Use this procedure for an existing signed **per-user script installation** that supports `self-update --managed`. The public unsigned 0.5.0 preview is ineligible. Keep MSI installations on their MSI upgrade path. Scoop, machine-wide and portable installations do not use this task.

An administrator configures three string values under `HKLM\SOFTWARE\Policies\ShellWaveCLI` from an independently verified release.

| Value | Required content |
| --- | --- |
| `UpdateUrl` | Direct HTTPS ZIP URL without redirects, credentials, query or fragment |
| `UpdateSha256` | 64 hexadecimal characters for the exact signed ZIP |
| `PublisherThumbprint` | 40 hexadecimal characters identifying the trusted Authenticode signer |

Provisioning and policy-controlled updates require a valid timestamped Authenticode signature from the pinned publisher on every installed or incoming PowerShell file, respectively. The approved publisher must be trusted by Windows for non-interactive script execution. Use [release preparation](../packaging/README.md) to prepare signed releases. Advance the policy URL and digest together for each rollout. No automatic feed discovery is involved.

From the verified source checkout, use a **non-elevated** PowerShell session as the intended user. The provisioning script depends on the adjacent source tree and Windows' inbox ScheduledTasks module. Use the source checkout matching the installed release. Preview checks policy, required runtime files, the installed publisher, module identity and existing tasks. The earliest supported version is 0.8.0.

```powershell
.\packaging\Register-ManagedUpdate.ps1 -WhatIf
.\packaging\Register-ManagedUpdate.ps1
```

The task is named `ShellWave CLI update <user SID>` in the scheduler root. It runs at local noon with the signed-in user's limited interactive token. Task Scheduler may catch up after a missed start. It stores no credentials. A concurrent invocation is ignored. The action invokes Windows PowerShell with `-NoProfile -NonInteractive -File` and the installed `src\Entry.ps1 self-update --managed --quiet`. Managed mode requires machine policy on every run and ignores environment fallback. Keep the installed directory and the provisioning source protected against tampering. The scheduler runs the installed entry script under the existing Windows execution policy.

The trigger stores noon without a UTC offset so Windows follows the local time zone and daylight saving rules. See [Microsoft's StartBoundary reference](https://learn.microsoft.com/en-us/windows/win32/api/taskschd/nf-taskschd-itrigger-get_startboundary). Earlier preview tasks may have stored a fixed UTC time. If preview reports a different schedule, inspect the task in Task Scheduler. For a confirmed ShellWave task, use the removal commands below and register it again. The script does not overwrite modified tasks.

Check Last Run Result in Task Scheduler and inspect `%LOCALAPPDATA%\ShellWave\cli\logs`. If creation is denied, ask your administrator about the local task creation policy. Do not elevate this task. Verify a real rollout and rollback on a disposable managed host before wider deployment.

## Stop scheduled updates

```powershell
.\packaging\Register-ManagedUpdate.ps1 -Unregister -WhatIf
.\packaging\Register-ManagedUpdate.ps1 -Unregister
```

Removal works even after the policy or installation has been removed. It leaves the CLI, settings and machine policy in place. A running update may still finish.
