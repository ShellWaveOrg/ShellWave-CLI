# Your first session

The setup wizard and `setup` command are included in the [0.8.0 preview](../README.md#choose-a-version). The sample demo below requires the source checkout.

## Try it without an account

From the repository root in Windows PowerShell 5.1 or PowerShell 7.4, run the following command.

```powershell
.\docs\demo.ps1
```

This prints four dashboard frames with sample data. Add `-Step Home`, `-Step Choose`, `-Step Access` or `-Step Teams` to see just one. It never probes your installed agents, logs in or sends a prompt. The images below show the demo output rendered at 92 columns with the dark theme. At narrower widths, press **?** on Dashboard for shortcuts that do not fit in the footer.

![Dashboard with a sample project and one installed agent](demo-home.png)

## Set up your own agent

1. Open a terminal in a project you trust. From a checkout, run `.\shellwave.cmd`. After installing this build on PATH, run `shellwave` in the project folder.
2. On first launch, wait for **Welcome to ShellWave**. On later launches, press **w** on Dashboard. Select an agent with the arrow keys and press **Enter**. ShellWave checks for supported executables. Installed does not establish sign-in or model access.
3. If an agent is missing, press **Enter** on its Dashboard row to see its publisher's installation page. Install its Windows CLI and press **f** on step 2. Setup checks again and keeps the same agent selected. Reopen your terminal if an environment variable changed. For a custom installation, see [executable discovery](SESSIONS.md).
4. With an installed agent selected, step 2 shows the project folder. Press **Enter** to start the agent there, then review the confirmation and press **y**. Press **d** to change the folder first, **l** to sign in or configure a provider, or **s** to check [account status](SESSIONS.md). Each key opens Sessions, where **n** starts another session. OpenCode reports saved connections. Hermes and Goose can show unknown status even when configured. Agents can read files, use network services and incur charges. See [privacy and agent access](PRIVACY.md).
5. Press **Esc** to leave setup, **Backspace** to go back one step, or **q** to quit. Setup is always available from Dashboard. An empty file at %LOCALAPPDATA%\ShellWave\cli\welcome.seen remembers that setup opened. It contains no wizard choices. If you navigate before discovery finishes or local storage is unavailable, use **w** to open setup manually.

![Setup showing detected and missing agents](demo-setup.png)

## Watch a running team

Press **t** on Dashboard to follow [teams](TEAMS.md#track-and-retry) started in other terminals. Leave this view open to catch new work. Use the left and right arrows to change pages and **Esc** to return. Try `.\docs\demo.ps1 -Step Teams` for a sample without launching agents.

![Teams view showing two sample teams with answered, running and waiting tasks](demo-teams.png)

## If a different command opens

Run `Get-Command shellwave -All` in PowerShell or `where.exe shellwave` in cmd. Multiple installations, Scoop shims or the separate Desktop command-line executable can take precedence. Check `shellwave.cmd version` and use the full path to the desired launcher if needed. The standard per-user script install lives in `%LOCALAPPDATA%\Programs\ShellWaveCLI`.

## From a script

```powershell
shellwave setup
shellwave setup codex --json
shellwave auth status codex
```

`setup` prints the installed agents and one next step per line. `setup` returns exit code 0 for a successful inventory, including an empty inventory. Naming a missing agent returns 3. Unknown agents and unsupported arguments return 2. The JSON data includes `agents`, `available`, `selected`, `installed`, `herdr`, `next` and `loopback`. The selection defaults to an installed `SHELLWAVE_DEFAULT_AGENT`, then the first installed agent. Setups without Herdr use the foreground terminal. Seeing when an agent waits for you needs [Herdr](https://herdr.dev/tui/docs/install/), so `setup` links to it when it is missing. Herdr does not report the state of Goose.

## OpenCode with a local model

For a server or tunnel on 127.0.0.1, specify its local TCP port. The default is 8000. The second example checks port 11434.

```powershell
shellwave setup opencode loopback --json
shellwave setup opencode loopback 11434 --json
```

Use a decimal port from 1 through 65535. The requested port appears in `data.loopbackPort`. This tests a TCP connection for up to one second. It sends no credentials or model requests. The value of `data.loopback` is `reachable`, `unreachable` or `not-checked` (including `--what-if`). Exit code 3 means the endpoint was unreachable or the OpenCode executable was missing. Check the server or tunnel and retry. For another provider or address, omit `loopback`. A reachable socket alone cannot confirm the selected model works.

Developers can [test the installed OpenCode 2 client with a local simulator](VERIFICATION.md#opencode-2-local-integration) without using a provider account.

See [commands](COMMANDS.md) for additional workflows.
