# Agent teams

Use a trusted Git repository with a commit. Run `shellwave auth list` to see which agents are available. ShellWave can ask Claude Code, Codex, Grok and OpenCode. Each task can use quota and incur a charge. Choose providers explicitly when the project contains private information.

```powershell
shellwave team run "Audit the error paths" --agents claude,codex --what-if
shellwave team run "Audit the error paths" --agents claude,codex
shellwave team run "Draft a fix for the failing parser" --agents claude,codex --edit
shellwave team run "Explain git rebase" --agents claude,codex --text-only
```

Without `--agents` or `--workspace`, run and review use all installed supported agents and require at least two. The foreground command owns the child processes. Keep its terminal open. Use another terminal to watch or cancel. A preview reads local metadata and resolves agent paths without starting agents, saving tasks or creating worktrees.

## Reuse a team

Save a trusted [Desktop workspace profile](WORKSPACE.md) once, then use it with different questions and reviews. To create a profile from installed agents in PowerShell, choose a new file outside the repository.

```powershell
$reviewers = shellwave workspace export --agents codex,claude
if ($LASTEXITCODE -eq 0) { $reviewers | Set-Content -LiteralPath ..\reviewers.json -Encoding UTF8 }
```

The profile contains the two selected agents in order. You can also save this JSON directly.

```json
{"Schema":1,"Tools":["codex-cli","claude-code"],"Models":[],"Servers":[],"Skills":[]}
```

```powershell
shellwave team run "Audit the error paths" --workspace ..\reviewers.json --what-if
shellwave team review --staged --workspace ..\reviewers.json --what-if
```

Check the recipients before removing `--what-if`. Relative paths start at `--cwd` or the current folder. Team commands only read a profile when you name it explicitly. Choose either `--workspace` or `--agents`. Workflows specify their own agents.

ShellWave takes two to four installed agents from `Tools` in profile order. Hermes and Goose support sessions only and cause an error. Unrecognized tool IDs are ignored. An invalid or undersized selection stops the run. The profile reader never adds client preferences, models, servers or skills to prompts. Files in a Git diff or committed worktree may still be visible to agents. Retrying a run or review uses the recorded agents even if the profile changes.

## Isolation and review

Run and workflow tasks get individual Git worktrees from the same starting commit. Uncommitted edits are absent. Read access is requested by default. Only `--edit` requests changes in the worktrees. A worktree shares the Git repository and the user's environment. It is not a security sandbox. ShellWave never automatically merges, commits or discards the agents' work. This preserves changes even on failure.

```powershell
shellwave worktree list
shellwave worktree remove NAME --yes
```

Replace NAME with a worktree name after saving anything you need. Git branches remain after removal. For a standalone prompt, `--text-only` runs each task in its own temporary folder with reduced tools and needs no Git repository.

```powershell
shellwave team review --what-if --json
shellwave team review --staged --agents claude,codex
shellwave team review --base main --json
```

Review always uses temporary folders with reduced tools. It sends the same filtered Git diff to each reviewer independently. By default this includes eligible untracked files and uncommitted changes. The filters cannot recognize every secret. Preview the included paths and inspect their contents before running. The preview contains the total diff size and names of omitted, excluded and binary files in JSON. No task starts for an empty diff.

The final line of every review must explicitly say `PASS` or `CHANGES_REQUIRED` for a unanimous result. Otherwise `data.consensus` is `split` for differing votes or `incomplete` for missing or invalid votes. Exit success describes execution only. Check the consensus and read the findings before making a decision.

## Reusable workflows

Save a trusted JSON file such as `audit.json`. The first two tasks can start together. The third receives their answers as labeled text and runs only if both answered. Each task sees its own fresh copy of the starting commit. Dependencies transfer answers, not file changes.

```json
{
  "tasks": [
    {"id":"compat","agent":"claude","prompt":"Check Windows compatibility."},
    {"id":"errors","agent":"codex","prompt":"Find failure paths that lose data."},
    {"id":"summary","agent":"grok","needs":["compat","errors"],"prompt":"Compare the findings against the source and rank confirmed defects."}
  ]
}
```

```powershell
shellwave team workflow audit.json "Focus on config writes" --what-if
shellwave team workflow audit.json "Focus on config writes" --timeout 180
```

Use one JSON object with unique property names at every level. Duplicate agents or prompts within a task object, comments and trailing commas produce exit code 2 before any provider starts. A team can still assign different tasks to the same agent.

The optional text supplements each task. A workflow may contain 1–12 tasks, with up to four running concurrently. Use a unique lowercase ID beginning with a letter and up to 23 more letters, digits, hyphens or underscores. Dependencies must refer to earlier tasks, so circular dependencies cannot occur. The file limit is 64 KiB. A task input larger than 1 MiB, including prerequisite output, fails without sending that input. A failed prerequisite blocks its dependents. Other tasks can finish. Workflow prompts and agent replies may be untrusted. Review the file and every provider before allowing a workflow to share data across services.

## Track and retry

Press **t** on Dashboard to see all active local teams. Each row shows the team ID, task, agent and status. The view refreshes about once a second, including when no teams are running. Use Left and Right or Page Up and Page Down to change pages. **q** or **Esc** returns to Dashboard and leaves the teams running. Completed teams leave the view. Use `shellwave tasks list` to find retained results.

```powershell
shellwave tasks list
shellwave tasks watch
shellwave tasks watch all
shellwave tasks watch 012345abcdef --timeout 60
shellwave tasks cancel 012345abcdef
shellwave tasks retry 012345abcdef "Audit the error paths"
shellwave tasks retry 012345abcdef --file audit.json "Focus on config writes"
```

Use `shellwave tasks watch all` to follow active teams across projects on this PC. The dashboard shows team ID, task, agent and status. Use Left/Right or Page Up/Down to change pages. New teams appear while the observer is running. Finished teams leave the live view. The observer exits when no teams remain active. It never cancels work. Use a specific team ID for cancellation.

With `--json`, the command returns one document with a running team count and the last observed state for each team in data.teams. It omits prompts, answers and working directories. A removed snapshot reports removed, an unreadable one reports unavailable, and a crashed owner reports interrupted. Use `--what-if` for an immediate snapshot. This is a live view, so teams that start and finish between refreshes can be missed. Use tasks list to inspect recent history.

Use the 12-character ID printed by the original command. Watch follows one team, preferring the most recently updated active team when no ID is given. Interactive VT terminals show one row per task. Press Q or Esc to leave the dashboard without stopping the team. Other terminals print status changes. With `--json`, only the final snapshot is printed. The default watch limit and per-agent timeout are 300 seconds. Use `--timeout` with 5–3600 seconds. Timing out a watch leaves the team running. Cancellation is cooperative. The owner stops agent processes at the next scheduling check, which can be delayed by a Git checkout. Ctrl+C in the original terminal also runs cleanup.

Retry a failed, cancelled or interrupted team from its original directory. Retry starts a **new complete run**, including successful tasks, with current files and settings. It can incur charges again. Resupply your question or workflow file and any optional text. You can revise prompts on retry. Task IDs, order, agents and ordered dependencies must match the original workflow. To change who receives an answer, preview a new run with `shellwave team workflow FILE --what-if`. A review retry recomputes the diff. For edit runs, explicitly repeat `--edit`. Use `--what-if` first.

The run's JSON has `data.id`, `status`, `access`, `directory`, `head`, `tasks`, `retryOf` and `consensus`. Each task reports its ID, agent, worktree name, dependencies, status, duration and available answer, error, cost and token data. Exit codes are 0 for successful execution, 4 for partial success, 1 if no agent answered, 2 for invalid input and 3 for missing prerequisites or denied preflight.

Local status files in `%LOCALAPPDATA%\ShellWave\cli\teams` hold task IDs, project and branch metadata, timings, votes and statuses. ShellWave omits prompts, answers and review contents from these files. Treat task IDs as public labels. List returns the 50 newest records. Finished JSON files can be deleted independently of run history. `SHELLWAVE_HISTORY=off` removes a team's snapshot on normal exit, disabling later retry. Abrupt termination can leave interrupted snapshots. External agents may retain transcripts. See [privacy](PRIVACY.md).
