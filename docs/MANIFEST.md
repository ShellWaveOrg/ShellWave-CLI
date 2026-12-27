# Reconcile a machine

Save this plan as UTF-8 JSON in `desired.json`. It asks for Connect and ASCII output. It leaves Desktop alone. This example is for preview and contains no live package source.

```json
{
  "schemaVersion": 1,
  "components": [
    { "name": "connect", "state": "present" }
  ],
  "settings": { "ascii": true }
}
```

```powershell
shellwave apply .\desired.json --provider direct --what-if --json
```

Inspect `data.operations`. To deploy, supply trusted coordinates, review the plan again and omit `--what-if` in the appropriate security context. A missing source can still produce a useful preview. A live action that needs the missing source returns 3.

## Version 1 rules

The [schema](../schema/shellwave.schema.json) describes the JSON structure. The CLI also validates entries before mutation. Unknown keys are rejected.

* Require integer `schemaVersion` 1 and a `components` array. Each name (`desktop` or `connect`) appears at most once.
* Require `state` on each entry. `present` ensures presence or a minimum `version`, a string of two to four dot-separated numbers. Newer versions stay installed. `absent` requests removal. Removing Connect deletes grants and needs `--yes`. An in-place Connect upgrade requires both the installed MSI and service executable to report at least 0.27.0. If the version is older or unavailable, the plan stops with exit 3. See [Connect status](WORKSPACE.md#check-this-computer).
* For WinGet, provide a verified dotted `wingetId`. Live installation and upgrade require `--yes` for agreements. For direct installation or upgrade, provide `version`, an HTTPS `url` without credentials, and the MSI's trusted 64-hex-digit `sha256`. Never substitute the CLI ZIP digest. Only use sources you trust.
* Optional `settings` accepts `provider` (auto, winget, direct), `logLevel` (debug, info, warn, error), and booleans `noColor` and `ascii`. These are CLI settings. Supply `--provider` explicitly to select the provider for this run.

## Export and review

```powershell
shellwave export | Set-Content -Encoding UTF8 .\current.json
shellwave apply --manifest .\current.json --what-if
```

Plain export writes the manifest. With `--json`, extract the envelope's `data` property first. Export includes absent components, so applying it elsewhere can remove software. Review settings and removal intent and supply missing source details. Export includes no inferred package IDs, MSI URLs or hashes.

## Package identity and timeouts

Automatic removal uses the product code registered for the ShellWave MSI family. Explicit WinGet removal is refused because matching versions cannot establish identity. Use `--provider direct` for removal. Live WinGet inventory that conflicts with registration stops the plan. Offline previews do not query WinGet. Always verify the supplied package ID with your publisher.

JSON includes `data.preview` and an `outcome` on each operation. Values are `planned`, `changed`, `unchanged`, `blocked`, `failed`, `rebootRequired` and `unknown`. Component rows include the provider and target (product code for removal, WinGet ID or direct version for installation). A missing target means the corresponding detail is unavailable.

Each WinGet or MSI process has a 30-minute wait limit. An unknown outcome stops subsequent writes. Check running installers and `shellwave status` before retrying. A direct installation that times out leaves its temporary MSI in place. Once Windows Installer finishes, remove the exact file listed in `pendingInstaller` if it is no longer needed.
