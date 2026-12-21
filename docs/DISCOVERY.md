# ShellWave for Windows discovery

Based on ShellWave Desktop 0.59.4 and Connect 0.32.1. File references describe the Windows product sources reviewed for this inventory. The CLI is distributed independently.

## What ships

* build.ps1, src/ShellWave.App/ShellWave.App.csproj and packaging/ShellWave.wxs build ShellWave or ShellWave Preview 0.59.4, one x64 per-user MSI family (UpgradeCode 7D6A6BED-97E3-4F51-A5F2-AFC24F45F2CE). It installs ShellWave.exe and notices in %LOCALAPPDATA%\Programs\ShellWave, a Start menu shortcut, HKCU\Software\ShellWave\Installer values Installed and Preview, and InventoryConsent. Major upgrades reject downgrades. Removal clears consent and the optional ShellWave usage collector Run entry but leaves local data. The app also ships portable and through the Store, with separate update channels. Store updates belong to the Store. Portable updates replace the extracted distribution.
* packaging/Connect.wxs installs the separate optional ShellWave Connect 0.32.1 x64 MSI (DEA39918-FC5D-4E72-973F-0B2D6B35C16B), requiring administration. %ProgramFiles%\ShellWave Connect\ShellWave.Connect.exe runs as the automatic LocalService service ShellWaveConnect. HKLM\SOFTWARE\ShellWave\Connect holds UsageUser and Grants. Upgrades retain approvals. Removal deletes them. The preview can carry this MSI as a resource. Installing the desktop MSI alone does not start the service. Sharing depends on Tailscale, authorization and network availability (inventory TCP 47832).
* Both MSIs check for 64-bit build 16299 or newer. The Store floor is 17763. Both x64 executables package .NET 10 self-contained. The desktop app requires a graphical session. Core uses Windows SQLite, DPAPI, Tomlyn, Zstandard and Windows services. WinGet, WSL and individual developer tools support optional workflows. The catalog's third-party packages are not ShellWave prerequisites. No evidence establishes desktop UI support on Server Core.
* docs/Install.md and RELEASING.md describe a new MSI and release SHA256SUMS.txt for desktop upgrades. No verified public WinGet IDs or stable anonymous installer feed were found. Some downloads require account approval. A source version alone does not identify a trusted release.

## Data and statistics

* docs/Data.md, src/ShellWave.App/{Settings,EnvironmentStore}.cs show %LOCALAPPDATA%\ShellWave\preferences.db (SQLite). Preferences include access choices, rates, saved tools, projects, devices, update settings and optional history of up to 20 batches. PATH recovery is DPAPI protected. Store storage can be redirected. Other subfolders include MCP, Recovery, Skill receipts, Skill exports and Linux. These can contain sensitive data.
* src/ShellWave.Core/UpdateReport.cs keeps up to 20 failure reports in Logs matching `^update-\d{8}-\d{6}-\d{3}(-\d+)?\.txt$`. This count measures retained reports only. It cannot tell how many updates succeeded.
* README.md and src/ShellWave.Core/{RecentUsage,UsageImport,UsageLedger,LiveUsage}.cs describe tool inventory, provider and model usage, tokens, sessions, reported costs and estimates, live limits, local hardware and activity readings. Usage comes from permission-controlled provider histories including Claude Code, Codex, Gemini, Grok, Antigravity and OpenCode. The sharing ledger is a bounded peer snapshot. Scan results, live readings and usage history are transient. There is no documented general local stats API or persisted aggregate to query. The app has no telemetry.

## Consequences for the CLI

Manage the two MSI families independently using registration, version, file and service evidence. Require explicit trusted package coordinates, keep the desktop out of implicit headless installs and never launch it. Expose installed component counts and retained update report counts, label unavailable usage explicitly and leave provider histories, app settings and grants alone.
