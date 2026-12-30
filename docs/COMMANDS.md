# Command reference

Run `shellwave help` for the first steps and the list of commands, `shellwave help ask` or `shellwave ask --help` for one command in full and `shellwave help --all` for the complete syntax. With no arguments the interactive dashboard opens in an 80×24 or larger terminal. The first interactive launch offers guided setup after discovery. Press **Esc** to skip it or **w** on Dashboard to reopen it. Press **1** Dashboard, **2** Install, **3** Update, **4** Doctor, **5** Config, **6** Logs, **7** Sessions or **8** Ask. **Ctrl+P** or **:** opens the command list. Tab, Shift+Tab and the left and right arrows also switch pages.

Use the up and down arrows or **j/k** to move, **/** to filter lists, **f** to refresh and **?** for help. On Dashboard, **t** opens the live Teams view and **Enter** opens the selected agent or session in Sessions. In Install and Update, **Space** selects components and **Enter** runs the action immediately. In Sessions, review the target before confirming with **y**. Use **Esc** to cancel a prompt. At the page level, **q** or **Esc** exits. During work, **q** requests exit after the command finishes.

| Command | Behavior |
| --- | --- |
| `setup [AGENT [loopback [PORT]]]` | [Discover agents](QUICKSTART.md) or press **w** on Dashboard for the wizard. Only OpenCode accepts loopback. |
| `team run TEXT`, `team review`, `team workflow FILE` | [Delegate work](TEAMS.md), review a diff or run a trusted task graph. Run and review accept `--workspace PATH` to reuse a Desktop team. Preview with `--what-if`. |
| `tasks list`, `watch [ID or all]`, `cancel ID`, `retry ID` | Monitor one team or all active teams from another terminal. Retrying starts a new run. |
| `analytics report`, `team ID`, `search TEXT`, `export`, `budget` | [Compare local usage and manage spending](ANALYTICS.md). |
| `workspace show`, `export`, `active`, `start AGENT` | [Use a Desktop profile](WORKSPACE.md) or transfer agent selections. |
| `connect status`, `sessions [HOST]`, `stop HOST ID --yes` | Check the local Connect service or manage approved WinRM hosts. |
| `policy`, `self-update --managed` | Read [machine policy](ENTERPRISE.md) or require the signed managed update channel. |
| `version`, `help [COMMAND]`, `help --all` | Show the CLI version, the list of commands, one command in full or the complete syntax. |
| `doctor` | Check Windows, shell, console, network, PATH, privileges, providers and components. Review each warning and suggested fix. |
| `status` | Report installation and health evidence for both MSI families. |
| `stats` | Count installed components and retained update failure reports. Reports cannot determine a success rate. Usage is null because no supported aggregate API is available. Private histories stay untouched. |
| `install [desktop] [connect]` | Ensure selected components are present. |
| `update [desktop] [connect]` | Upgrade installed components only. |
| `uninstall [desktop] [connect]` | Remove selected components. Connect requires explicit confirmation with `--yes`. |
| `export` | Print a manifest, or put it in the JSON result's data field. |
| `apply PATH`, `apply --manifest PATH` | Reconcile all components and CLI settings. Review absent entries before applying. |
| `config list`, `config get KEY`, `config set KEY VALUE` | Inspect effective settings or write one scoped value. |
| `auth list`, `auth status AGENT` | List agents with the command to sign in or the publisher's installation page, and check sign-in where supported. |
| `auth status goose --check` | Run the optional Goose provider test. It can require device approval and sends a small model request. See [authentication](SESSIONS.md). |
| `auth login AGENT [--device-auth]`, `auth logout AGENT --yes` | Hand the interactive console to the agent. See [supported flows](SESSIONS.md). |
| `session start AGENT [--cwd PATH] [--backend auto\|herdr\|foreground] [--request-id KEY]` | Create a managed terminal or launch an agent here. Add `--conversation PROVIDER_ID` to open a known conversation, or `--worktree NAME` to work in a [separate copy](#worktrees) of the project. |
| `session list`, `session attach ID`, `session resume ID [--conversation PROVIDER_ID]` | List local records, enter a live terminal or reopen a stopped conversation. Resume accepts `--backend`. |
| `session stop ID --yes`, `session forget ID --yes` | Close a live managed pane or remove a stopped local record. |
| `session rename`, `note`, `find`, `read`, `send`, `wait` | Label, search and control sessions. See [session tools](#session-tools). |
| `ask`, `explain`, `compare`, `review`, `commit-message` | Run an agent once and print its answer. See [Ask your agents](#ask-your-agents). |
| `prompt`, `worktree`, `context`, `history`, `usage`, `shell-init` | Support work with agents. Described in the same section. |
| `self-update` | Use the pinned CLI ZIP described in the [installation guide](../README.md). |

Install, update and uninstall default to desktop outside Server Core. With `--manifest PATH`, explicit component names select a subset. Omitting names processes every component in that file. Only apply interprets desired state and writes manifest settings. There is no automatic elevation. Use a matching elevated context for Connect and machine changes.

## Ask your agents

These commands run an agent you already installed and signed in to. ShellWave prints the answer and keeps no copy of the question or the answer.

Pipe text that contains quotes, `&`, `|`, `<`, `>`, `%` or line breaks, or put it in a file. Command Prompt starts ShellWave and can cut such text, run part of it or write to a file. ShellWave refuses text with a line break, and most text that Command Prompt would run, with exit code 2. It cannot detect a single `|`, `<`, `>` or a `%NAME%` that was already replaced. The [profile script](#add-tab-completion-and-explain-last) avoids this in PowerShell.

```powershell
'Why does "a & b" fail?' | shellwave ask
```

<!-- section: ask -->
### Ask a question

```powershell
shellwave ask "What does this project do?"
shellwave ask "Why does this fail?" --file .\test.log --agent codex
git diff | shellwave ask "Is anything missing here?"
shellwave ask "Add tests for the parser" --edit
```

`ask` sends one question to one agent and prints the answer to standard output, so you can save it or pass it on. Notes such as time and tokens go to standard error.

* ShellWave requests read-only project tools. See [access limits and data handling](PRIVACY.md). Choose another folder with `--cwd PATH`.
* `--edit` lets it change files. It needs a project in a Git repository. The result names the changed files. Check them with `git status`, which also shows new files, and `git diff`. ShellWave never commits. It does not notice changes inside ignored folders, inside submodules, or in files marked with skip-worktree or assume-unchanged. If a file already had work that is not in Git, the result says so, because Git cannot undo only the agent's part.
* `--file PATH` and piped input are added to the question. Each can hold up to 1 MB of text. If a script leaves its input open, add `--no-input`.
* `--prompt NAME` uses a [saved prompt](#saved-prompts). `--timeout SECONDS` accepts 5 to 3600. The default is 300.
* Without `--agent`, ShellWave uses `SHELLWAVE_DEFAULT_AGENT`, or the first installed agent in the order Claude Code, Codex, Grok, OpenCode. Hermes and Goose work in sessions only.
* OpenCode runs without the project's own OpenCode settings, so its plugins, MCP servers, agents, skills and model choice are not used. It still gets the project's `AGENTS.md` files. Your personal OpenCode settings stay on. This applies to all commands in this section.
* `--what-if` shows the agent, folder and access without sending anything.

Put text that starts with `-` after `--`. With `--json`, `data` holds `agent`, `status`, `text`, `conversation`, `directory`, `access`, `files`, `seconds`, `tokens`, `cost` and `refused`.

### Limit project access

`ask`, `compare` and `review` accept `--text-only`. The agent starts in a temporary directory with reduced tools. The option conflicts with `--edit`. It still sends explicit inputs and, for review, the collected Git diff. External provider integrations may remain available. See [privacy and agent access](PRIVACY.md).

For `review` and `commit-message`, inspect `--what-if --json` before sending. The result includes `data.directory`, every text path in `data.included` and the UTF-8 size of the diff in `data.diffBytes`. Instructions, filenames and recent commit subjects add to the total. Clear inherited Git directory, worktree, common-directory and index overrides before using project tools.

### Explain an error

```powershell
npm test 2>&1 | shellwave explain
shellwave explain --file .\build.log
shellwave explain "error MSB1003: Specify a project or solution file"
```

`explain` sends an error or log to one agent and prints what happened, the most likely cause and what to try. Suggestions that change your system are marked. ShellWave never runs them, and the agent gets no tools to read files and no project folder. Codex can still use MCP servers from your own Codex settings. With `--file` or piped input, any words you add are sent as a note about it. Only the last 64 KB of each file or pipe is sent.

Before sending, ShellWave removes text that looks like a secret: known token formats, `Authorization` and `Cookie` values, `password=` and similar settings, private keys and sign-in details in URLs. The note after the answer says how many it removed. In JSON the count is `data.redactions`. This is best effort. It can miss a secret or remove harmless text, and it keeps names, paths and addresses. Read a sensitive log before you send it.

### Add Tab completion and explain-last

`shell-init` prints an optional script for Windows PowerShell 5.1 and PowerShell 7. ShellWave never edits your profile. To use the script, open your profile:

```powershell
if (!(Test-Path $PROFILE)) { New-Item $PROFILE -ItemType File -Force }
notepad $PROFILE
```

Then add this line and open a new window:

```powershell
shellwave shell-init | Out-String | Invoke-Expression
```

This runs ShellWave each time PowerShell starts. For a faster start, save the script once with the first line below and put only the second line in your profile. Save it again after each ShellWave CLI update.

```powershell
shellwave shell-init > "$env:LOCALAPPDATA\ShellWave\cli\shell-init.ps1"
. "$env:LOCALAPPDATA\ShellWave\cli\shell-init.ps1"
```

Tab then completes commands, actions, options, agents and saved prompt names without starting a program. For options, type two dashes first. After a single dash, PowerShell offers its own options.

PowerShell keeps words such as `-v` and `-ErrorAction` for itself, so ShellWave refuses them in a question. Put the question between quotes.

The script also defines a `shellwave` function that starts ShellWave without Command Prompt, so quoted text arrives unchanged. Keep text with a comma in quotes. To call the program itself, use `shellwave.cmd`.

`explain-last` sends the last PowerShell error in this window to `shellwave explain`, with its position, script stack trace and the command line that caused it. It warns when that was not your latest command. It runs only when you call it, and the same secret removal applies. Options pass through, for example `explain-last --agent codex`. Programs such as `npm` do not always leave an error in PowerShell. Pipe their output to `shellwave explain` instead.

### Compare answers

`shellwave compare TEXT --agents claude,codex` asks two to four agents the same question at the same time and prints every answer, then a table with status, time and tokens. Without `--agents` it asks each installed agent of Claude Code, Codex, Grok and OpenCode.

```powershell
shellwave compare "How should we cache this?" --agents claude,codex --file .\src\Core.ps1
git diff | shellwave compare "Is this change safe?"
shellwave compare "What does this project do?" --what-if
```

* Every agent uses its own quota. Asking four agents sends the question, file and piped input to four services.
* All agents can read the project folder, and none can change files. Choose another folder with `--cwd PATH`.
* `--file`, `--prompt` and piped input work as they do for `ask`. `--timeout SECONDS` applies to each agent. The default is 300.
* A missing agent stops the command before anything is sent. If an agent fails later, you still get the other answers.
* Costs come from the agents. One that reports none shows `not reported`, which does not mean the run was free.

The exit code is 0 when every agent answered, 4 when only some did and 1 when none did. With `--json`, `data` holds `directory` and `runs`. Each run has agent, status, reason, text, conversation, seconds, tokens, cost and refused. The status is `answered`, `failed` or `timeout`. With `--what-if` it is `planned`.

### Review changes and draft commit messages

`shellwave review` asks an agent to look for defects in your Git changes. ShellWave requests read-only project tools.

| Command | What is reviewed |
| --- | --- |
| `review` | All uncommitted changes, staged or not, and new text files Git does not ignore |
| `review --staged` | Staged changes only |
| `review --base main` | Commits on this branch since it left `main`. Uncommitted changes are not included |

Choose an agent with `--agent`, a project with `--cwd` and a time limit in seconds with `--timeout`. Add `--what-if` to see what would be sent. With nothing to review, no agent starts and the exit code is 0.

`shellwave commit-message` drafts a message for the staged changes. It follows the style of your last 10 commit subjects and never commits. Only the message goes to standard output, so you can read it first or pass it to Git:

```powershell
shellwave commit-message
shellwave commit-message | git commit -F -
```

Windows PowerShell 5.1 can change accented and other non-English characters when it pipes one program to another. Use Command Prompt or PowerShell 7.4 or later for those. If the draft fails, nothing reaches Git and the commit stops.

Both commands send the changes to the agent's provider. Some files are left out, and a note after the answer names them:

- Files that may hold secrets, such as `.env`, `.env.*`, `*.pem`, `*.key`, `*.pfx` and `id_rsa`. ShellWave checks names only, so it does not find a password inside a source file. During a review the agent is asked not to open these files, but its read tool can still reach them.
- Binary files. The agent sees their names.
- Files that do not fit in 400 KB or cannot be read, such as a file with a merge conflict in the index. The agent sees their names. Files are never cut in the middle.
- Files behind a link or junction, because it can lead outside the project. The agent sees their names.

ShellWave never downloads missing files for a partial clone. If it cannot read the changes there, run the same comparison once with Git, for example `git diff main...HEAD`, then try again.

With `--json`, `data` also holds `scope` (`uncommitted`, `staged` or `base`), `files` (the number of files sent) and the names in `excluded`, `omitted` and `binary`.

### Saved prompts

Keep a prompt you use often, then send it with `--prompt NAME` on `ask` or `compare`.

```powershell
'Explain $ARGUMENTS to a new developer.' | shellwave prompt save explain-file
shellwave prompt save release-notes --file notes-prompt.md
shellwave ask "src/app.ts" --prompt explain-file
```

* `$ARGUMENTS` in a prompt is replaced with the text you give. The command fails if you give none. Without `$ARGUMENTS`, your text is added at the end. Your text is never run or expanded.
* `prompt list` shows each name, where it comes from and a description. `prompt show NAME` prints the whole prompt. `prompt remove NAME --yes` deletes one of yours.
* Names use lowercase letters, numbers, dots and dashes. A prompt can be up to 64 KB. Replacing one needs `--yes`. If Windows PowerShell changes accented letters in piped text, use `--file`.
* An optional first block sets the description. It is not sent to the agent. Without it, the list shows the first line.

```markdown
---
description: Explain one file
---
Explain $ARGUMENTS to a new developer.
```

Your prompts are Markdown files in `%LOCALAPPDATA%\ShellWave\cli\prompts`. A project can share its own in `.shellwave\prompts\NAME.md` at the top of the repository, or in the current folder outside one. The list labels these `project`. They were written by the authors of that project, not by you, so read one with `prompt show NAME` before you use it. `ask` and `compare` print a note when they use one, except with `--json`. If a project prompt has the same name as yours, yours is used and the list marks the other as `hidden`. Links are not followed.

With `--json`, `prompt list` returns `data.prompts` with `name`, `description`, `source` (`personal` or `project`) and `hidden`. `prompt show` returns `data.text` and `data.source`.

### Worktrees

A worktree is a second working folder of the same Git project. Give each agent its own, so they cannot change each other's files.

```powershell
shellwave worktree add fix-login --base main
shellwave session start claude --worktree fix-login
shellwave worktree list
shellwave worktree remove fix-login --yes
```

`worktree add NAME` creates the folder `<project>.worktrees\NAME` beside the main project folder, on the new branch `shellwave/NAME`. This location is the same when you run it from another worktree. The branch starts at `--base REF`, or at the commit you are on. If the branch already exists, leave out `--base` to use it. Names use lowercase letters, numbers, dots, dashes and underscores.

`session start AGENT --worktree NAME` starts the agent at the top of that worktree and creates it first if it is missing. `--cwd` selects the project. A repeated `--request-id` returns the first session and creates nothing. A conversation belongs to the folder it started in, so `--conversation` works only with a worktree that exists.

`worktree list` shows the worktrees of the project, including those ShellWave does not manage. ShellWave manages a worktree when it is in the folder above and its `shellwave/NAME` branch exists. `merged` means the main folder has all its commits. With `--json`, `data.worktrees` lists `name`, `path`, `branch`, `head`, `main`, `managed`, `missing`, `locked`, `incomplete`, `dirty` and `merged`. A value Git cannot give is null. If the project has its own Git filter, `dirty` is null when only files with that filter look changed, because ShellWave does not run it and cannot compare them.

`worktree remove NAME --yes` deletes only the folder. The branch and its commits stay, and the result tells you how to delete them. ShellWave refuses to remove a worktree that:

* has uncommitted, untracked or ignored files. Ignored files include `.env` files and folders such as `node_modules`. Move or delete them first
* has commits that are on no branch
* has an unfinished rebase or merge, because Git may have set work aside for it
* contains a submodule that is checked out
* is locked, contains your current folder, or is used by a session that is running

Repository hooks do not run when ShellWave creates or removes a worktree. If your project sets up files in a `post-checkout` hook, run that step yourself. Filters from your Git settings, such as Git LFS, do run because the files would be incomplete without them. Ignored files such as `.env` and installed packages are not copied to a new worktree.

### Context

`shellwave context [--agent AGENT] [--cwd PATH]` shows what Claude Code, Codex, Grok Build and OpenCode would load in a folder: instruction files with their sizes, MCP servers, skills, custom commands and subagents.

```powershell
shellwave context
shellwave context --agent codex --cwd C:\work\app
shellwave context --json
```

Each row has a scope. `project` is inside the Git root, `parent` is a folder above it, `user` is your home folder and `local` is for you in this project only. Outside a Git repository, only the current folder counts as the project. Agents that are not installed are named at the end. Use `--agent` to see their files.

Warnings point out common surprises:

* Claude Code skips AGENTS.md when a CLAUDE.md exists, unless CLAUDE.md imports it with a line such as `@AGENTS.md`.
* Codex reads about 32 KB of project instructions, or the `project_doc_max_bytes` value in your Codex settings.
* Project MCP servers, hooks and OpenCode plugins can run programs. Check them before you open a folder you do not trust.
* A settings file is broken, too large or in use.

This is a file check. ShellWave starts no agent and uses no network. It reports only the names and transports of MCP servers, never their commands, addresses, headers or environment values. It does not follow links and does not open sign-in files. `~\.claude.json` can hold account details, and ShellWave uses only its MCP server names and types.

The list follows each agent's documentation, so an old or new version can differ. It leaves out plugins, claude.ai connectors, built-in skills, organization settings and settings passed on the command line. OpenCode rows follow version 2. Hermes and Goose are not covered.

JSON output has `data.directory`, `data.root`, `data.repository`, `data.hint` and `data.agents`. Each agent has `agent`, `installed`, `files` (path, scope, kind, bytes), `mcp` (name, transport, scope), `skills`, `commands`, `subagents` (name, scope) and `warnings`. Transport is `stdio`, `http`, `sse`, `ws` or `unknown`.

### Session tools

These commands label, search and control the sessions from `shellwave session list`. `ID` is the 12-character session ID or a name that only one session has.

| Command | Purpose |
| --- | --- |
| `session rename ID NAME` | Give the session a name of up to 60 characters. |
| `session note ID TEXT` | Save a note of up to 500 characters. It replaces the previous note. |
| `session find TEXT` | List sessions whose ID, name, note, agent or folder contains the text. Case does not matter. |
| `session read ID [--lines N]` | Print the last lines of a running Herdr session. The default is 60 and the limit is 500. |
| `session send ID TEXT` | Send one line of up to 4000 characters to an agent that is `idle` or `done`. |
| `session wait ID [--timeout S] [--notify]` | Wait until the agent is `idle`, `done` or `blocked`, or the session has stopped. The default is 1800 seconds and the limit is 3600. |

```powershell
shellwave session rename 4f1c2d3e4a5b "Login fix"
shellwave session send "Login fix" "Run the tests and fix what fails"
shellwave session wait "Login fix" --notify
shellwave session read "Login fix" --lines 40
```

Put text that starts with `-` after `--`. `wait` returns exit code 1 when the time runs out. `--notify` rings the terminal bell when the wait ends. Read [Agent sessions](SESSIONS.md#name-search-and-control) for the safety rules of `send`.

### History and usage

```powershell
shellwave history list --days 7
shellwave usage
shellwave history clear --yes
```

`history list` shows past runs, newest first: the local time, command, agent, result, duration and project folder. It also prints the command that continues your newest `ask` conversation. Both commands cover the last 30 days unless you add `--days N` (1 to 365). The list stops at 200 runs and says when there are more.

`usage` adds up runs, typical answer time, tokens and cost for each agent. The time is the median of answered runs. Runs that timed out count as failed. The numbers are what each agent reported, and Claude Code reports an estimated cost. A missing number is shown as "not reported", never as zero. Only single runs started with ShellWave are counted, not sessions or work you do in an agent directly.

The records stay on this computer in `%LOCALAPPDATA%\ShellWave\cli\runs.jsonl` and `runs.1.jsonl`. Each holds the time, a run ID, command, agent, result, duration, reported tokens and cost, project folder and conversation ID. Questions, answers and file names are never saved. The oldest runs drop off when both files reach 1 MB. `history clear --yes` deletes both files. Your agents keep their own conversations. Set the environment variable `SHELLWAVE_HISTORY` to `off` to record nothing.

### Ask and find commands in the dashboard

Press **8** to open Ask. Type a question and press **Enter** to send it. The page lists Claude Code, Codex, Grok Build and OpenCode, and only installed agents can be chosen. Opening the page never starts an agent. If the dashboard is still reading when you press **8**, you can start typing at once.

* While you type, every letter and number is text. Use **Left**, **Right**, **Home**, **End**, **Backspace** and **Delete** to edit, **Up** and **Down** to change the agent and **Tab** to change page. **Esc** stops typing, so shortcuts such as **?** and **q** work again.
* ShellWave requests read-only access to the project shown on the page. A question can have up to 4,000 characters. A pasted line break becomes a space and does not send the question.
* While the agent works, the page shows its name and the seconds so far. **Esc** stops the agent and every process it started. The question stays on the page.
* Scroll a long answer with **Up**, **Down**, **Page Up**, **Page Down**, **Home** and **End**. Press **n** to ask a new question, **e** to edit the last one, **y** to copy the answer or **c** to continue the conversation in Sessions. Sessions asks you to confirm first.
* The question and answer are kept in memory and are gone when you close the dashboard or ask again. The agent may keep its own record of the conversation.

Press **:** or **Ctrl+P** to open the command list. Use **Ctrl+P** while you type a question. Type to filter by name or by letters in order, choose with **Up** and **Down**, then press **Enter**. Choosing a page opens it, and choosing an action does what its shortcut does. Choosing a command shows what it does and its syntax, so you can run it in a terminal. The list never installs, updates or stops anything by itself.

## Cards and plain text

In an interactive terminal that is at least 61 columns wide, commands print their results as cards. The commands to run next stand below a card on their own line, so you can select and copy them. Answers have no side borders, and code starts in the first column, but terminal wrapping and tab stops can affect selection. Use **y** on the Ask page or redirect plain output to preserve code whitespace.

Scripts always get plain text. ShellWave prints the plain form when standard output or standard error is redirected, over remoting and in narrower windows. For data, use `--json`. Its format does not change with the window.

## Terminal controls

Use Tab or the left and right arrows to switch screens. Use j/k or the up and down arrows to move. On Install or Update, Space selects each component, m edits the manifest path and y accepts WinGet agreements. Enter runs the selected action. On Config, e edits the selected user setting. Press Enter to save and relaunch to use the new settings. On the other screens, / filters rows. Press ? for help or q to exit. During an operation, q or Ctrl+C waits for it to finish before closing the terminal view.

## Global options

Flags can precede or follow the command. Quote paths containing spaces.

* `--json` returns one [result](EXIT-CODES.md). `--quiet` suppresses human output and progress. `--ascii` and `--no-color` simplify rendering.
* `--what-if` previews changes. Logs may still be written. Explicit mutation commands authorize live changes. `--yes` accepts WinGet agreements and confirms removal of Connect and its grants.
* `--provider auto|winget|direct` selects a provider. Auto prefers WinGet where available and direct on Server Core, without WinGet or for MSI-only entries. Direct checks the pinned MSI and uses Windows Installer.
* `--scope User|Machine` selects scope where supported. It cannot change an MSI's installation model. `--log-level debug|info|warn|error` selects logging detail.

WinGet uses exact IDs, silent install/upgrade and noninteractive operation. Package agreements apply to install/upgrade only. Show has no silent switch. Export has neither silent mode nor exact ID filtering. Inventory uses structured data instead of translated table text.

## Configuration

Precedence from lowest to highest is defaults, machine file, user file, environment, explicit options. Files live under `%PROGRAMDATA%\ShellWave\cli\config.json` and `%APPDATA%\ShellWave\cli\config.json`. Rotating logs live under `%LOCALAPPDATA%\ShellWave\cli\logs`.

| Key | Default | Environment |
| --- | --- | --- |
| provider | auto | SHELLWAVE_PROVIDER |
| logLevel | info | SHELLWAVE_LOG_LEVEL |
| noColor | false | SHELLWAVE_NO_COLOR |
| ascii | false | SHELLWAVE_ASCII |

Set `SHELLWAVE_THEME` to `light` or `dark` to choose the color palette. It is an environment variable only. Without it, ShellWave uses `COLORFGBG` or the legacy console background when available, then falls back to dark. Windows Terminal does not report its background, so set it there if you use a light scheme.

Set `SHELLWAVE_MOTION` to `off` for a still logo, or `on` to play the opening when Windows Animation effects are off. Without it, ShellWave follows the Windows setting. The opening never plays over SSH or remoting, on legacy consoles or with `--quiet`.

Set `SHELLWAVE_DEFAULT_AGENT` to `claude`, `codex`, `grok` or `opencode` to choose the agent for commands without `--agent`. Set `SHELLWAVE_HISTORY` to `off` to stop recording [runs](#history-and-usage). Both are environment variables only.

Use `shellwave config set ascii true --what-if` to preview a change. Provider and log level use the option values above. Boolean settings accept true or false.

### OpenCode Console connection

Use `shellwave auth status opencode --json` to inspect saved connections without sending a model request. OpenCode 2 can report a Console reconnection warning even when it lists credentials successfully. In that case ShellWave returns `data.reconnectRequired=true` and leaves overall access unknown. Run `shellwave auth login opencode`, choose OpenCode, then OpenCode account, then check status again. Other providers may still work. The absence of a warning does not establish access.

A refused connection is separate from authentication. Check the model and provider URL configured in OpenCode. When the provider uses a loopback address, verify the local model server or tunnel is listening on the configured port. A successful account login cannot start a model server.

A timed-out run retains its timeout status. If OpenCode also requested reconnection, check the account before increasing the timeout. ShellWave does not automatically retry or change accounts.

### Diagnostics and recovery

Doctor checks for Git, agent executables, Herdr, session registry readability and installation method. Discovery does not test logins or launch agents. The existing connectivity probe contacts the WinGet CDN.

Self-update infers scope from the running script installation. A conflicting scope is rejected. Use the original installation method for MSI, Scoop and custom copies. A release must load in staging and the installer checks the destination version before replacement.
