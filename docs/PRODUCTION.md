# From the 0.8 preview to 1.0

The public preview is unsigned. Do not deploy it through managed updates. Keep the following evidence for the exact candidate commit before promoting it to stable.

## Preview audit

The [CLI integration run](https://github.com/ShellWaveOrg/ShellWave-CLI/actions/runs/52073445487) passed seven jobs. Each PowerShell edition passed 969 tests. First output on Windows PowerShell took 301 ms. Both Server Core images (2022 and 2025) and both hosted Windows installer lifecycle jobs passed. [Verification](VERIFICATION.md) describes the fixture boundaries.

On an extracted 0.8 ZIP, an isolated Windows profile on each edition detected five agent executables, reported empty sessions, tasks and analytics, and explained why a clean Git checkout had nothing to review. No account requests were needed. The installer preview reported the expected user folder. The MSI payload matched the ZIP after decompilation. Mixed path separators caused a false mismatch in the build verifier. The verifier now normalizes its working directory and includes regression coverage.

The separate Desktop session view requires a Desktop build that includes the bridge. Local integration tests exercised a live owner process, stale process identity, error recovery and scheduled refresh. The view is opt-in. A portable ZIP alone does not register the CLI at the path Desktop checks. Verify the installed combination on the release host.

## Required release evidence

1. **Compatibility.** Freeze the [JSON envelope](result.schema.json), [commands](COMMANDS.md) and [exit codes](EXIT-CODES.md). Run both launcher suites, the migration verifier with the pinned 0.5.0 baseline, and a separate 0.8-to-candidate migration with retained settings, session names and budget history. Review removal and rollback for each [installation channel](MIGRATION.md).
2. **Enterprise test hosts.** Use approved Windows 10 build 17763 and Server Core 2019 hosts in addition to the hosted matrix. Record OS, engine, policy, package digest and exit codes. On an isolated domain, configure [machine policy](ENTERPRISE.md) for one WinRM HTTPS host. Confirm an unlisted destination is refused before network access. Verify listing, ownership rejection, preview and confirmed stop with a disposable managed session. Check that no notes, paths or credentials cross the boundary.
3. **Trust.** Have the release owner arrange external timestamped signing and independent digest approval. Follow the [publisher checklist](../packaging/README.md). Run the signed release gate and installer lifecycle on the final bytes. Verify AllSigned startup, an opt-in [managed update](MANAGED-UPDATES.md) from a signed baseline, rejection of incorrect pins and rollback. Record the immutable direct ZIP URL and approved public signer identity. Never place signing keys in this repository.
4. **Independent review.** Resolve security findings against the shipping commit. Verify provider isolation and live OpenCode access with authorized test accounts. Treat a successful port probe as transport evidence only.
5. **Distribution.** Verify the public MSI download against the approved digest. Generate release manifests without the draft flag and run WinGet validation. Submit only after publisher approval. Confirm install, upgrade and removal through the official source on a clean host before announcing WinGet availability.
