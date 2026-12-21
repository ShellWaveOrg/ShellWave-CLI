# Security policy

Report suspected vulnerabilities privately to **support@shellwave.org** with the subject **ShellWave CLI security**. Send a short description, affected CLI and Windows versions, likely impact and a safe way to contact you. Ask for a secure transfer method before sending sensitive details. Keep exploit details out of public issues while the report is being assessed.

Use invented data in a minimal reproduction. Omit device codes, cookies, tokens, credentials, account identifiers, agent histories, session registries, full logs and private URLs. If a credential has been exposed, revoke it with the provider.

## Deployment precautions

* Review manifests, package IDs and the source of each digest. A matching hash confirms the expected bytes only. Verify the bootstrap independently. Follow your execution policy.
* Treat the installer, configured agent executable paths, Herdr and its plugins as executable code. Run them with the least privileges needed. Only start agents in directories you trust.
* Use the agent's own authentication interface. ShellWave does not need a copy of your credentials. Treat local terminal output, paths, logs and session metadata as private.
* This preview is unsigned. The [release checklist](packaging/README.md) describes the signing and verification steps for publishers.
