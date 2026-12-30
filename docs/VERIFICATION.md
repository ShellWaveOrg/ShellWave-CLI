# ShellWave CLI 0.8.1 published release

Hosted checks on 30 December 2026 of the public `ShellWave.CLI-0.8.1-x64.msi`, SHA-256 `15EDB68200743C8E2BB7FFB6A053BB6E9FD29D1ECA8F31BB1A31C67EEDBEE8E0`, and `ShellWave.CLI-0.8.1-x64.zip`, SHA-256 `929D3CCBEFCF0D619326DF3DAACB2CD6225B6B7D92DD5127AD49B293D7524032`. [GitHub Actions run](https://github.com/ShellWaveOrg/ShellWave-CLI/actions/runs/52802216508). Every job passed.

| Check | Windows 11 Enterprise 26200, ARM64 | Windows Server 2025, x64 |
| --- | --- | --- |
| Install, new terminal, PATH, repair, uninstall | Passed | Passed |
| Upgrade from the public 0.5.0 MSI, failed upgrade rollback, downgrade refusal | Passed | Passed |
| Standard account without administrator rights | Passed | Refused by Windows, nothing installed |
| `irm https://shellwave.org/install.ps1 \| iex`, then `version` and `setup` | Passed | Passed |
| Scoop from the public bucket, then `version` and `setup` | Passed | Passed |
| MSI with scripts blocked: `shellwave` explains how to allow them | Passed | Passed |
| MSI, then `version` and `setup` with `RemoteSigned` | Passed | Passed |

The last four rows use Windows PowerShell 5.1 with PowerShell 7 hidden from PATH, no agents and the `Restricted` policy that Windows clients start with. The advice about blocked scripts covers that policy only.

Not covered: a signed release (these files are unsigned), the SmartScreen prompt, the installer window (installs were silent), the interactive welcome wizard, an upgrade from the public 0.8.0 MSI, and an x64 Windows 10 or 11 PC.

# ShellWave CLI 0.8.0 published release

Hosted checks on 30 December 2026 of the public `ShellWave.CLI-0.8.0-x64.msi`, SHA-256 `D7803AF9CC56805775E59476D32309895CFC3E1F86B47AAB76D372A5552E1ACA`, and `ShellWave.CLI-0.8.0-x64.zip`, SHA-256 `F4504D1CA71845718FE6F3A500E90A94DAD46AC6B7B68E5B02F06121B621843C`. [GitHub Actions run](https://github.com/ShellWaveOrg/ShellWave-CLI/actions/runs/52758112138). One check failed, so the run is red.

| Check | Windows 11 Enterprise 26200, ARM64 | Windows Server 2025, x64 |
| --- | --- | --- |
| Install, new terminal, PATH, repair, uninstall | Passed | Passed |
| Upgrade from the public 0.5.0 MSI, failed upgrade rollback, downgrade refusal | Passed | Passed |
| Standard account without administrator rights | Passed | Refused by Windows, nothing installed |
| `irm https://shellwave.org/install.ps1 \| iex`, then `version` and `setup` | Passed | Passed |
| Scoop from the public bucket, then `version` and `setup` | Passed | Passed |
| MSI, then `version` with scripts blocked | **Failed** | **Failed** |
| MSI, then `version` and `setup` with `RemoteSigned` | Passed | Passed |

The last four rows use Windows PowerShell 5.1 with PowerShell 7 hidden from PATH, no agents and the `Restricted` policy that Windows clients start with. The install command stops and explains how to allow scripts. The MSI installs without a warning, but `shellwave` then shows only the Windows error that running scripts is disabled. [Allowing local scripts](../README.md#powershell-blocks-scripts) fixes it. From 0.8.1, `shellwave` prints that advice itself, and the Quality workflow checks it on every built MSI.

Not covered: a signed release (these files are unsigned), the SmartScreen prompt, the installer window (installs were silent), the interactive welcome wizard, and an x64 Windows 10 or 11 PC.

# 0.8.0 development preview

On 27 December 2026 the packaged CLI passed the [Windows pseudoconsole checks](../verification/Test-Terminal.ps1) on Windows PowerShell 5.1 and PowerShell 7.4.22. An isolated first launch started with no agents. A temporary console executable appeared at the configured Claude path. Refresh detected it without leaving setup or executing the file. Interactive version output took 299 ms and 359 ms respectively in that run. Both editions passed 107 setup and TUI tests.

On 27 December 2026 both local editions passed 951 Pester tests with no skips. The team checks cover changes to workflow recipients on retry, live teams outside the recent list and filtering unexpected snapshot fields. The packaged ZIP passed the [headless checks](../tests/Headless.ps1) under Windows PowerShell 5.1 and PowerShell 7.4.22 on the local Windows host. These check policy, setup, analytics, tasks, workspace and Connect with a fresh profile. The [Server Core 2022 job](https://github.com/ShellWaveOrg/ShellWave-CLI/actions/runs/52069463486/job/161000691004) at `cca2885` passed these six checks on both editions.

On 27 December 2026 the [result contract check](../verification/Test-ResultSchema.ps1) passed with the Windows PowerShell 5.1 and PowerShell 7.4.22 launchers. PowerShell 7.4 validated the JSON from both. The check rejected malformed results, validated the exported manifest, previewed it with apply and preserved Codex then Claude in a team preview from an ordered workspace export. Agent responses were simulated. All package operations used `--what-if`.

The [hosted Windows 11 Arm installer job](https://github.com/ShellWaveOrg/ShellWave-CLI/actions/runs/52068139053/job/160996459343) on commit `7f03fc4` installed the pinned public x64 MSI as a per-user 0.5.0 product. A forced upgrade failure restored the old files, registration and PATH. The restored 0.5.0 launcher ran successfully. The job then upgraded to the preview, checked the new launcher, rejected a downgrade and uninstalled it. The [hosted x64 installer job](https://github.com/ShellWaveOrg/ShellWave-CLI/actions/runs/52068139053/job/160996459648) passed the same public upgrade and rollback checks.

On 27 December 2026, the [migration check](MIGRATION.md#reproduce-the-compatibility-check) passed on Windows PowerShell 5.1 and PowerShell 7.4.22 with the pinned public 0.5.0 ZIP and a fresh candidate package. It verified settings, personal prompt retrieval, stopped-session labels, run history and team attribution across a rollback and reopening. The legacy launcher skipped team records and its new calls did not increment the preview budget. All agents were simulated.

Local Windows checks on 26 December 2026 used Windows PowerShell 5.1 and PowerShell 7.4.22. Both passed 913 Pester tests with zero skips. Terminal checks covered startup, input, resize, alternate screen exit, the live team observer and the ASCII fallback. Windows PowerShell first output was 212 ms redirected and 304 ms interactively in the final dedicated terminal run. Real Herdr 0.9.5 with simulated agents passed concurrent request deduplication, session replay, independent shutdown, resume and log privacy on both editions.

The independent code review identified six issues. The fixes require the complete managed update pin, apply policy and budget checks to probes, prepare worktrees before polling active agents, disallow linked profiles during auto-discovery, preflight comparison costs and validate remote session projections with an explicit truncation indicator. This review did not certify external services or prove provider isolation.

WiX built and validated an unsigned MSI and checked its payload against the ZIP. Local WinGet validation passed for the draft manifest. The signed release gate rejected an unsigned MSI. On 27 December 2026, Windows PowerShell 5.1 and PowerShell 7.4.22 both produced a native in-memory task definition with a local noon trigger and no UTC offset. Provisioning tests simulated signatures, registration, schedule drift and removal. No signing key was used and no task was registered.

On 27 December 2026 both editions passed the expanded offline profile exchange with Desktop Core SHA-256 `CDD394110A4420EAB160165CFC64437199CE526F2567E88E2D096190FF95AC58`. Both editions also matched the Connect approval retention minimum against `ConnectAgent.Retained` in this assembly (0.27.0). Package tests simulated the installed MSI and service versions without touching grants. Desktop accepted the CLI export, and the CLI read Desktop's React template and previewed its Web Developer template as Codex, Claude and OpenCode in order. This exercised Desktop's serializer with model, server and skill references. No agent ran. Both editions also rejected duplicate recipient fields in separate synthetic tests.

The offline Desktop integration check passed on both editions against the local Desktop Core assembly (SHA-256 `1F8913EE119A61899019E6B7988ABAB7F72F58761F80B6F877C6DE0DB2F9058E`). The real Desktop parser accepted all six CLI agent IDs and the Claude Code preference. The CLI read the Desktop React template, including the Codex CLI preference. Reproduce with `verification/Test-DesktopProfile.ps1 -DesktopCore PATH` and a .NET 10 SDK. The helper is test-only. The CLI still has no SDK requirement.

An isolated child process on each PowerShell edition ran the remote session endpoint against 201 simulated sessions. The serialized response contained 200 projected rows, reported the full count and omitted private notes and directories. The test substituted the module install path and used local process remoting. Domain Kerberos, Desktop clipboard import, the signed rollout and Server Core 2019 require separate live verification. No local virtual machine was started.

## OpenCode 2 local integration

On 27 December 2026 the installed OpenCode 2.6.7 client passed on Windows PowerShell 5.1 and PowerShell 7.4.22 with both the checkout and an extracted 0.8.0 preview ZIP built from `31c6efb`. The fixture supplied a streaming model response with 19 input and 4 output tokens. ShellWave returned the expected answer and recorded one answered run with those counts. The setup probe sent no application bytes. The client's text-only model requests included no tool definitions.

To reproduce, pass the full path of a trusted native OpenCode 2 executable from a PowerShell prompt in this checkout. Optionally add `-Root` with the extracted CLI directory.

```powershell
.\verification\Test-OpenCode.ps1 -OpenCodePath "$env:APPDATA\npm\node_modules\@opencode\cli\bin\opencode.exe"
```

The check starts a temporary HTTP server bound to 127.0.0.1 on an automatically assigned port. It gives child processes a temporary home and a minimal environment, checks the client's paths and requires the local model to be its only listed model. It removes the test profile on exit. The fixture tests the installed client and the ShellWave adapter. It cannot validate a provider account, actual inference, pricing or the user's tunnel. The configured loopback port 8000 still refused connections during the separate setup check.

# Windows installer verification (unreleased)

Hosted checks on 24 December 2026 of an unsigned MSI built from this source with version number 0.4.1. It is a test build and has not been published. [GitHub Actions run](https://github.com/ShellWaveOrg/ShellWave-CLI/actions/runs/51700077222).

| Check | Windows 11 Enterprise 26200, ARM64 | Windows Server 2025, x64 |
| --- | --- | --- |
| Install, repair and repeat | Passed | Passed |
| Uninstall, PATH restored and settings kept | Passed | Passed |
| Upgrade, failed upgrade rollback and downgrade refusal | Passed | Passed |
| Takeover from `install.ps1`, including a failed takeover | Passed | Passed |
| Missing, plain text and trailing separator PATH values | Passed | Passed |
| Installed copy runs in PowerShell 5.1 and 7 | Passed | Passed |
| Standard account without administrator rights | Passed | Refused by Windows, nothing installed |

The server log reports `DisableMsi` as 1, which blocks per-user installs by standard accounts. The test does not change that policy.

Not covered yet: the complete set on an x64 Windows 10 or 11 PC, a signed MSI, SmartScreen, and an actual WinGet installation.

# ShellWave CLI 0.4.1 verification

Windows x64 checks on 23 December 2026. ZIP results are for the published `ShellWave.CLI-0.4.1-x64.zip`, SHA-256 `87583778D4734AA6D3A3D760BE35F3C3FFAA270235CCBC1737499E2D9351C7A9`. It was built from a clean clone of commit `f051c1d`. Apart from the version number, `src/Entry.ps1` is the only file in it that changed since 0.4.0.

| Check | Windows PowerShell 5.1.26100.10248 | PowerShell 7.4.22 |
| --- | --- | --- |
| Pester 5.7.1 | 282 passed, no failures or skips | 282 passed, no failures or skips |
| PSScriptAnalyzer and UTF-8 BOM | 46 files, zero findings | 46 files, zero findings |
| Packaged interactive version, first line | 291 ms | 418 ms |
| Resize, direct navigation, help, selection, q and Ctrl+C from the ZIP | Passed | Passed |
| Foreground and Herdr 0.9.5 session fixtures from the ZIP | Passed | Passed |
| ZIP smoke, direct inventory and updater validation | Passed | Passed |
| Server Core LTSC 2025 container, [GitHub Actions](https://github.com/ShellWaveOrg/ShellWave-CLI/actions/runs/51372012298) | Passed | Passed |

A new test starts the 5.1 launcher with PowerShell 7's module folders in `PSModulePath`. It failed in both editions before the fix and passes after it. With `SHELLWAVE_PS` set to 5.1, `doctor` and `self-update --what-if` also ran from a PowerShell 7.7.1 window on the development checkout. No live update or MSI install was part of these checks.

The 5.1 startup check through cmd.exe measured 230 ms to first stdout with the fix and 216 ms without it. The limit is 500 ms. Timings are local measurements and vary with machine load.

# ShellWave CLI 0.4.0 verification

Windows x64 checks on 21 December 2026. ZIP results are for the published `ShellWave.CLI-0.4.0-x64.zip`, SHA-256 `AAB4DB7D06DF0006D5FD3C5A1BBEAC80FD45F2D247DBFB02A1ACA51A6528605C`. It was built from a clean clone of commit `833d88c`.

| Check | Windows PowerShell 5.1.26100.10248 | PowerShell 7.4.22 |
| --- | --- | --- |
| Pester 5.7.1 | 276 passed, no failures or skips | 276 passed, no failures or skips |
| PSScriptAnalyzer and UTF-8 BOM | 46 files, zero findings | 46 files, zero findings |
| Packaged interactive version, first line | 283 ms | 333 ms |
| Resize, direct navigation, help, selection, q and Ctrl+C from the ZIP | Passed | Passed |
| No output from an idle dashboard for 1.2 seconds | Passed | Passed |
| Logo opening plays once, then no output | 19 frames | 20 frames |
| Logo stays still with `SHELLWAVE_MOTION=off` | Passed | Passed |
| Plain ASCII with color off | Passed | Passed |
| Foreground and Herdr 0.9.5 session fixtures from the ZIP | Passed | Passed |
| ZIP smoke, direct inventory and updater validation | Passed | Passed |
| Server Core LTSC 2025 container, [GitHub Actions](https://github.com/ShellWaveOrg/ShellWave-CLI/actions/runs/50926543460) | Passed | Passed |

The 5.1 startup check through cmd.exe ranged from 194 to 203 ms to first stdout over 3 runs of this build. Earlier 0.4.0 builds ranged from 173 to 408 ms over 13 runs. The limit is 500 ms. Timings are local measurements and vary with machine load. The [pseudoconsole test](../verification/Test-Terminal.ps1) also checks for full clears and banner redraws during navigation.

Layout tests build every page at 80×24, 100×30, 120×35, 160×45 and 320×60 with 60 sessions, long paths and wide characters. They check that no row exceeds the viewport. The dark, light, 16-color, box drawing and ASCII versions were also reviewed as rendered images.

The session checks used fixture agents and a local Herdr executable. The legacy console rectangle was tested with a simulated RawUI. No live sign-ins were part of these checks.

# ShellWave CLI 0.3.0 verification

Local Windows x64 build 26300, 20 December 2026. These results describe the unsigned 0.3.0 snapshot. Check the [Quality workflow](https://github.com/ShellWaveOrg/ShellWave-CLI/actions/workflows/quality.yml) for current hosted results.

| Check | Windows PowerShell 5.1.26100.10248 | PowerShell 7.4.22 |
| --- | --- | --- |
| Pester 5.7.1 | 244 passed, zero failures or skips | 244 passed, zero failures or skips |
| PSScriptAnalyzer 1.24.0 | 43 files, zero findings | 43 files, zero findings |
| UTF-8 BOM and strict decoding | 43 passed | 43 passed |
| cmd.exe shim, JSON and exit status | Passed | Passed |
| ZIP smoke, direct inventory and update validation | Passed | Passed |
| Interactive version banner | 373 ms | 422 ms |
| Dashboard resize, selection, help, quit and Ctrl+C | Passed | Passed |
| Foreground and Herdr session fixtures | Passed | Passed |
| Server Core LTSC 2025 | Blocked before container start | Blocked before container start |

A new Windows PowerShell 5.1 process reached first stdout through cmd.exe in 235.8 ms. The limit is 500 ms. These are individual local measurements. The [interactive test](../verification/Test-Terminal.ps1) measures the first version line inside a Windows pseudoconsole and separately verifies the banner. The test helper ships only in the source tree.

Both analyzer runs used command and syntax checks targeting 5.1 and 7.4. The generator collects a profile on 7.4.22. Pester commands are exempt from inbox command comparison in tests. Pester exercises all seven exit codes with mocked provider outcomes, six render samples, redaction, isolated configuration, bootstrap, update rejection when either license file is missing and constrained-language handling. PowerShell 7.7.0 also passed all 244 tests on the development checkout.

## Runtime archive

The local preview ZIP contains 21 files including the license and notice. The [smoke test](../verification/Test-Release.ps1) verifies its sidecar, uses a path with spaces and exercises version, doctor, status, direct GetInstalled, stats, export, apply preview and updater extraction. The installer tests use isolated directories and simulated PATH changes. Compare the release digest against a trusted source before installing. A new build can have different timestamps.

## Agents

The [console fixture](../verification/Test-AgentConsole.ps1) uses simulated agents and a real terminal. It covers sign-in handoff, status output suppression, cancellation and log privacy. Herdr 0.9.5 hosted two workspaces. Concurrent requests and a replay produced a single launch. The test stopped and resumed a Claude workspace while the Codex workspace remained live.

A separate test opened OpenCode 2.6.6 in isolated profiles. Both versions of the Herdr plugin displayed an interactive prompt. Only v10 logged a plugin definition error. The v13 installer preserved existing CLI preferences and registered the new TUI plugin. Provider access requires a separate check. See [session troubleshooting](SESSIONS.md#opencode-and-herdr).

## Outstanding checks

* The [Server Core runner](../verification/Test-ServerCore.ps1) stopped with `Docker engine unavailable` on each host. A local Windows container engine compatible with LTSC 2025 is required. Mocked staging and cleanup tests cannot establish container compatibility.
* Actionlint 1.7.12 passed locally. The [workflow](../.github/workflows/quality.yml) checks Docker readiness on the hosted runner and requires a Windows engine. See [local reproduction](../README.md#verify-a-checkout).
* Signed AllSigned execution, remote bootstrap, live package changes, machine PATH, SYSTEM and remoting, legacy conhost and the full supported Windows matrix still require disposable targets and approved release inputs. See [open questions](QUESTIONS.md).

## Development checks for 0.5.0

Use Pester 5.7.1 on both supported editions. For quick feedback run `Invoke-Pester -Path ./tests/Packages.Tests.ps1,./tests/Direct.Tests.ps1,./tests/Winget.Tests.ps1` or the test files for the area being changed. Run the full suite before release. CI records warmed renderer timings with `verification/Measure-SessionFrames.ps1`. Compare like-for-like hosts with 10, 100 and 500 sessions.

Build the ZIP with `build/New-Package.ps1` and run `verification/Test-Release.ps1 -Archive <zip>` on both hosts. On approved, compatible Windows container hosts select `-ImageTag ltsc2019`, `ltsc2022` or `ltsc2025` in `verification/Test-ServerCore.ps1`. Hosted CI defaults to 2025. A mocked runner test only checks command construction.

Before release, record the installed agent versions and exercise text-only, read, edit, interruption and failure handling in a disposable project with test accounts. Review outbound material and integration settings first. Recheck MSI lifecycle, rollback, signing and bootstrap pins on the release candidate. The historical installer results above do not certify this branch.


## Local candidate verification, 25 December 2026

This run used the unsigned 0.4.99 development ZIP on Windows. The ZIP matched all 35 source files. WiX 4.0.6 built and validated the per-user x64 MSI, then extracted and verified every file against the ZIP. The older-version test MSI and three WinGet draft files were generated locally with a placeholder download address. No software was installed. No signing, publishing, Windows Sandbox or Server Core run occurred.

| Artifact | SHA-256 |
|---|---|
| ShellWave.CLI-0.4.99-x64.zip | F47C4B372A0FDEB09A804D72A78947892A154EE708C61A962A91373673907200 |
| ShellWave.CLI-0.4.99-x64.msi | 3B8606ABE61A18EED66E1DD58AE6F663E3E227328F4DF9CC1F71774F1CD4FF8E |

The packaged CLI passed the console and managed-session tests with Herdr 0.8.2 and 0.9.5 on both Windows PowerShell 5.1 and PowerShell 7.4.22. These tests used simulated agents with real Herdr, including concurrent requests, two workspaces, replay, independent shutdown, resume and log privacy.

One live Ask request per adapter ran on PowerShell 7.4.22 from an empty folder with text-only access, input redirection disabled, CLI history disabled and a 45-second deadline. The prompt asked for a fixed synthetic phrase without tools.

| Adapter | Version | Result |
|---|---|---|
| Claude Code | 2.1.358 | Exact reply in 1.5 s |
| Codex | 0.180.0 | Exact reply in 6.5 s |
| Grok | 1.0.116 | Exact reply in 5.7 s |
| OpenCode | 2.6.7 | Timeout at 45 s, exit 1 |

The input folder remained empty. A connection warning appeared in OpenCode logs during the test window. Its relationship to the timeout is unconfirmed. No retry was made. These tests do not certify provider isolation, read or edit behavior, or compatibility with other provider configurations. Keep the candidate in preview pending OpenCode diagnosis and disposable-host installer verification.


### OpenCode diagnostic follow-up

OpenCode 2.6.7 requested reconnection to OpenCode Console while loading provider configuration. The same warning appeared during a standalone authentication listing with five saved connections. This confirms an account configuration issue, but does not establish the sole cause of the timeout. No account was changed and no further live model request was made.

Both packaged PowerShell hosts reported `data.reconnectRequired=true` with overall access unknown. Tests cover successful answers despite a warning, error and timeout handling, and suppression of private provider messages. Reconnect interactively with `shellwave auth login opencode` and choose OpenCode, then OpenCode account. Check `shellwave auth status opencode --json` before a separately authorized live retry.

The rebuilt unsigned 0.4.99 files are in the separate local `artifacts/opencode` directory. These hashes distinguish them from the earlier build above.

| Artifact | SHA-256 |
|---|---|
| ZIP | 20FA231C5F7621CBBBC11C28600C5F20E48BA524DCE62C9D0D42B90D1A452050 |
| MSI | E0F0DE7CB2D5A9D5B4D0DA9B58FBCB82F540E13A98D4774E54E5D01DEF9B0B72 |


### OpenCode retry after reconnection

The Console reconnection warning cleared on two status checks. One authorized text-only request from an empty directory failed after 86.4 seconds with a refused connection. The configured model relied on a local tunnel. A separate TCP check found no listener on the configured loopback port. This is consistent with the failure. The original 45-second timeout ended before this condition could be diagnosed. No provider was substituted and no remote infrastructure was started.

The updated adapter distinguishes connection refusal from login failures and suggests checking the configured model server or tunnel. The unsigned build in `artifacts/opencode-retry` supersedes the earlier local packages. A live OpenCode reply remains unverified.

| Artifact | SHA-256 |
|---|---|
| ZIP | 6E0B9F6AAA06AE8EC679BD021B493B22257AEAA654B8E8075A83F8476D1645F0 |
| MSI | 1D709CFB386357A7BB85AD3F75431E4C775F4A79AA13137EF30F27986C098387 |
