# Automation contract

Use `--json` and read stdout separately from stderr. Progress can appear on stderr. Add `--quiet` to suppress progress. Capture the native exit code immediately, before invoking another program.

```powershell
$text = shellwave status --json
$code = $LASTEXITCODE
$result = $text | ConvertFrom-Json
if ($result.schemaVersion -ne 1 -or $result.exitCode -ne $code) { throw 'Unexpected CLI response' }
$result.data.components
```

Each JSON invocation that reaches the CLI returns one object, including on command errors. Host startup or policy failures may prevent execution.

| Field | Meaning |
| --- | --- |
| schemaVersion | Integer 1 |
| command | Lowercase command string, possibly empty before parsing completes |
| exitCode | Integer matching the process status |
| message | Human summary on one line. Use structured fields for automation. |
| changed | Boolean indicating changes. False for successful previews. |
| data | Object, empty when there is no payload |

Version returns `version`, help returns `text`, status returns `components`, and doctor returns `provider` and `checks` with name, state, detail and fix. Stats returns installedComponents, updateFailureReports, usage and usageNote. Config returns settings and self-update reports version. Package operations report an `operations` array with name, action, exitCode, message and changed. Export places the [manifest](MANIFEST.md) directly in data. The assistant commands describe their fields in the [command reference](COMMANDS.md#ask-your-agents).

| Code | Meaning | Action |
| --- | --- | --- |
| 0 | Success | Check changed for a no-op. |
| 1 | Failure | Review the message and local logs. If stdout is empty, PowerShell may have blocked the CLI's scripts. The advice is on stderr. If a managed launch returns `changed: true`, check `session list` for `data.id` before retrying. |
| 2 | Usage | Correct arguments, manifest or consent flags. |
| 3 | Missing prerequisite | Run doctor and check host, provider and package coordinates. |
| 4 | Partial success | Inspect individual operations and reconcile remaining work. |
| 5 | Reboot required | Schedule a restart and verify status afterward. |
| 6 | Elevation required | Use an authorized elevated session. |
