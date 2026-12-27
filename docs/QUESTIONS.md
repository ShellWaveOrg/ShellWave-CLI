# Open questions

1. Which WinGet IDs and approved HTTPS URLs, versions and SHA-256 hashes should ship for each desktop edition and Connect? How should account-gated downloads work unattended?
2. The bootstrap pins a ShellWaveOrg GitHub release. Who owns signing, publisher verification and approval of future self-update pins and the final WinGet manifest?
3. Should Server Core support installing the desktop payload at all, and which Connect scenarios are supported there?
4. Is there a supported consent-aware, read-only export for token, cost, session, limit and tool inventory statistics? The `shellwave usage` command does not answer this. It adds up only the runs started with ShellWave CLI.
5. Should manifests ever manage desktop preferences, Store or portable installations, or migrate between editions? Which settings and transitions are supported?

6. Which installed agent versions have passed a live access and protocol check? Simulated agents cannot establish third-party tool isolation.
7. Which controlled Windows host can run the Server Core 2019 check? The hosted [2022](https://github.com/ShellWaveOrg/ShellWave-CLI/actions/runs/52067683764/job/160995007592) and [2025](https://github.com/ShellWaveOrg/ShellWave-CLI/actions/runs/52067683764/job/160995007544) containers passed doctor, status, apply preview and direct provider checks on both PowerShell editions at `65d19c5`.

8. Will Desktop expose an approved session bridge for the CLI? The shared profile currently carries tool selections only.
9. Which test domain and approved hosts should validate Kerberos session management? Which Connect API, if any, should replace this optional transport?
10. Which release service will sign the MSI and PowerShell scripts, supply trusted digests and host the direct ZIP for managed updates?
