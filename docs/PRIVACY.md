# Privacy and agent access

ShellWave CLI has no telemetry. The agents you invoke can use network services, incur charges and retain their own transcripts. Check your provider settings before sending confidential material.

| Command | Material shared with the selected agent |
|---|---|
| Ask | Your question, selected prompt, file and piped input |
| Compare | The same assembled question for each selected agent |
| Review | Git changes, including eligible untracked files by default, and some omitted or binary file names |
| Commit-message | Staged changes and up to ten recent commit subjects |
| Explain | Your note and up to 65,536 UTF-8 bytes from each redacted log source |
| Session send | Your message goes through Herdr to an existing agent with its own permissions |

Review and commit-message exclude likely secret filenames from diff contents. Ordinary source can still contain credentials. Explain redaction is best effort. Inspect sensitive inputs yourself. Use `review --staged --what-if --json` to check the repository and selection. A preview does not freeze the files. Run it again if anything changes.

## Requested access

Claude Code, Codex, Grok and OpenCode support one-shot requests through their respective CLI adapters. Hermes and Goose are session-only. ShellWave requests read-only tools for Ask, Compare and Review by default. Only Ask supports `--edit`. To separate edits, use a dedicated Git worktree and inspect its changes before integrating them.

`--text-only` starts each agent in a temporary directory and asks it to use reduced tools. Explain and commit-message use this mode automatically. ShellWave still reads your selected prompt, file, pipe or Git changes. This setting cannot guarantee isolation from other files or services. Agent versions, user configuration and MCP integrations can change actual access. If data must stay local, avoid sending it to an agent without independently verifying its configuration.

## Local records

CLI logs and run records live under `%LOCALAPPDATA%\ShellWave\cli`. The empty `welcome.seen` file in this folder prevents setup from opening again automatically. It contains no agent selections. Run history can include project folders, timestamps, command and agent names, team and task IDs, outcome, duration, conversation identifiers, tokens and cost. It omits questions and answers. Use `SHELLWAVE_HISTORY=off` to stop recording and `shellwave history clear --yes` to clear run history. Saved prompts, session notes and external agent records are separate. Shell history and process arguments can expose command-line text. Prefer a file or pipe for arbitrary input. Grok uses a temporary prompt file during execution. Abrupt termination can leave temporary files behind.

## Team, budget and remote data

A team sends each instruction to the selected provider. Workflow dependencies forward upstream answers, potentially across providers. Review sends eligible Git changes to every selected reviewer. Inspect previews and use only trusted workflow files. Worktrees share the Git repository and local credentials. They persist until explicitly removed.

Team snapshots under the CLI's local teams folder include task IDs, provider names, project directories, dependencies, status and timing. They exclude answers and prompts. Disabling history removes finished snapshots on normal exit. Clearing run history leaves team files and any opt-in monthly budget intact. The budget stores aggregate amounts and counts in budget.json until disabled. Analytics exports include project paths.

Workspace exports omit paths and session IDs. Remote monitoring sends a fixed command to an approved Windows host. Stop also sends the session ID. No remote computer is contacted during ordinary setup or local inventory.
