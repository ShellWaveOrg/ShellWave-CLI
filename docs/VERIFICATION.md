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
