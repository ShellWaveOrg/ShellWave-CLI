# Open questions

1. Which WinGet IDs and approved HTTPS URLs, versions and SHA-256 hashes should ship for each desktop edition and Connect? How should account-gated downloads work unattended?
2. Which publisher and release channel will supply the CLI bootstrap and self-update ZIP, checksums and final ShellWave.CLI manifest?
3. Should Server Core support installing the desktop payload at all, and which Connect scenarios are supported there?
4. Is there a supported consent-aware, read-only export for token, cost, session, limit and tool inventory statistics? The `shellwave usage` command does not answer this. It adds up only the runs started with ShellWave CLI.
5. Should manifests ever manage desktop preferences, Store or portable installations, or migrate between editions? Which settings and transitions are supported?
