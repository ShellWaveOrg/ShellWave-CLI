# Local analytics and spending limits

Run `shellwave analytics` to compare agents and projects. The default window covers the last 30 days of retained local runs. Use `--days 1` through `--days 365` to change it. History rotates across two 1 MiB files, so high-volume projects can have shorter coverage.

```powershell
shellwave analytics report --days 7
shellwave analytics report --cwd . --agent claude
shellwave analytics team 012345abcdef --json
shellwave analytics search timeout
shellwave analytics search "project folder" --days 90
shellwave analytics export --days 7 > weekly.json
```

The report groups runs by agent and by recorded working directory. `--cwd` matches one directory exactly. Median response time covers successful answers. Failures count toward runs, tokens and costs whenever the agent reports them. A missing measurement stays null. Check `runsWithoutTokens` and `runsWithoutCost` before comparing totals. Interactive agent sessions are excluded.

Use the team ID shown by shellwave tasks list to see costs by task and totals for that exact team. The report covers recorded outcomes in the selected window. Tasks that never started, runs before team attribution was available and work omitted from history do not appear. Retries have distinct team IDs. The monthly budget always covers all projects and teams.

Search matches a literal substring of the folder, command, status, agent, team ID, task ID or run ID, ignoring case. It returns up to 200 recent matches and reports the matching count. ShellWave stores no question or answer in history. Set `SHELLWAVE_HISTORY=off` to stop adding run records. Use `shellwave history clear --yes` to delete existing records.

Export writes JSON to stdout with totals and every matching retained run. It omits provider conversation IDs. Folder paths and local run, team and task IDs remain visible, so check the file before sharing. With `--json`, the same report is in the normal command envelope under `data`. No analytics leave the machine automatically.

## Optional monthly budget

```powershell
shellwave analytics budget 20 75 --what-if
shellwave analytics budget 20 75 --yes
shellwave analytics budget
shellwave analytics budget off --yes
```

The example sets a USD 20 limit and warns on stderr as soon as a recorded charge reaches 75%. ShellWave also reports the first unpriced run and when the limit is reached. Each subsequent launch checks the latest recorded balance, including dependent workflow tasks. The default warning is 80%. Use a positive USD amount with up to two decimal places and an optional whole percentage from 1 through 100. Changing a limit retains this month’s balance and the previous warning percentage unless you specify a new one.

A successful `shellwave auth status goose --check` counts as an unpriced model request when the budget is enabled. The check adds no authentication data to project history. A failed check can still consume quota without confirming a request.

Accounting starts when you enable it. All projects share one counter. The balance resets at the start of a UTC calendar month. The opt-in counter in `%LOCALAPPDATA%\ShellWave\cli\budget.json` stores the month, limit, warning percentage, reported USD total and number of unpriced runs. It continues when history is off or cleared. Disabling the budget deletes the counter.

**This is a local spending guard.** Once reported spending reaches the limit, ShellWave blocks new one-shot agent requests, including comparison and team requests. A run already in progress can exceed the limit. Providers can omit cost or return estimates, and interrupted runs can go unrecorded. Sessions, calls from 0.5.0 and requests outside ShellWave are outside this guard. [Check which launcher is active](MIGRATION.md) when evaluating two versions. Use provider-side billing controls for a guaranteed cap.
