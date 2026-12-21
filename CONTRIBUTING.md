# Contributing to ShellWave CLI

Start with the [checkout instructions](README.md#try-it-from-the-checkout) on x64 Windows. Try `.\shellwave.cmd help` and `.\shellwave.cmd status --json` without installing anything. For a bug report, include the smallest sanitized reproduction, expected and observed results, Windows build, shell version, terminal and exit code. Report sensitive issues [privately](SECURITY.md).

## Before submitting a change

1. Read the [contracts](docs/CONTRACTS.md) and [open questions](docs/QUESTIONS.md). Explain changes to JSON, exit codes, manifests, provider selection or authentication in the pull request. Keep the TUI and scripts on the same command path.
2. Use Windows PowerShell 5.1 syntax, .NET Framework 4.8 APIs and no required third-party runtime modules. Save PowerShell files as UTF-8 with BOM. Use the theme and rendering helpers for terminal output.
3. Add a regression test. Use temporary profiles and mock package changes, network requests and agent accounts. Never require a real login or upload transcripts. Update the relevant command examples and release notes.
4. Follow [Verify a checkout](README.md#verify-a-checkout) in Windows PowerShell 5.1 and PowerShell 7.4. Include the test and analyzer summaries, any skipped checks and the reason. For packaging changes, run the archive smoke test. For terminal changes, run the console fixture and check the golden files.

Keep generated archives, local tools, provider settings and credentials out of commits. Submit only material you have the right to contribute. Contributions are accepted under the [Apache License 2.0](LICENSE). See the [code of conduct](CODE_OF_CONDUCT.md).
