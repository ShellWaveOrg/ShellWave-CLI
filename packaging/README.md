# Prepare an unsigned local ZIP

From the checkout root run `.\build\New-Package.ps1`. It stages the shim, installer, module manifest and module at the archive root. The PowerShell entry point and command implementations live under src so that `shellwave` resolves to the same shim in every shell. The ZIP and a SHA-256 sidecar go to artifacts. Use `-OutputDirectory` for a separate destination. The build never signs, installs or publishes.

The runtime archive must contain `LICENSE` and `NOTICE` at its root. Preserve both files when redistributing. Build a separate source snapshot from a clean, reviewed commit. For example, use `git archive --format=zip --prefix=ShellWave.CLI-0.5.0/ --output=artifacts/ShellWave.CLI-0.5.0-source.zip HEAD`. Inspect the extracted snapshot for secrets, local paths and non-redistributable files. Keep history, credentials, build tools and test logs outside the snapshot. Use the runtime ZIP for updates.

# Build the Windows installer

The per-user MSI needs [WiX](https://wixtoolset.org/) 4.0.6, which needs the .NET SDK. It is built from the release ZIP and holds the same files.

```powershell
dotnet tool install wix --version 4.0.6 --tool-path .tools\wix
.\build\New-Installer.ps1
```

`New-Installer.ps1` builds a new ZIP first. Pass `-Archive` to use an existing ZIP and its sidecar. The build runs Windows Installer validation, then reads the finished MSI back and compares every file with the ZIP. The MSI and its SHA-256 sidecar go to artifacts. The build never signs, installs or publishes.

* **Location.** The installer uses `%LOCALAPPDATA%\Programs\ShellWaveCLI`, the same folder as `install.ps1`. It replaces a copy from the PowerShell installer, so an account has one copy and one PATH entry. It needs no administrator rights.
* **Updates.** A newer MSI upgrades in place. An older one is refused. `shellwave self-update` and `install.ps1` leave a copy from the MSI alone.
* **Removal.** Uninstalling removes the program folder and its PATH entry. Settings and logs stay in `%APPDATA%\ShellWave\cli` and `%LOCALAPPDATA%\ShellWave\cli`.
* **Windows Server.** Standard accounts are refused with error 1625 when the `DisableMSI` policy is 1, as on the hosted Windows Server 2025 image. An administrator can install it for their own account.
* **UpgradeCode.** Keep the value in [ShellWave.CLI.wxs](ShellWave.CLI.wxs) for every release. Windows uses it to find earlier versions.

`verification/Test-Installer.ps1` installs, repairs, upgrades and removes the MSI for real. It changes the account's PATH and refuses to run on an ordinary PC. Use the `installer` job in GitHub Actions. Windows Sandbox also works, but it runs a virtual machine for about 45 minutes, so start one only with the PC owner's agreement, one at a time, and close it with `wsb stop`.

## Release checklist for the publisher

1. Select the approved publisher, release channel and version. Run both host suites, analyzer, startup and container checks on a clean checkout.
2. Keep the clean, unsigned checkout for verification. In a separate copy of the same commit in a dedicated release environment, use the approved code-signing certificate and timestamp service with Set-AuthenticodeSignature and SHA256 on every shipped ps1, psm1 and psd1, including source scripts. Preserve UTF-8 BOMs. Keep the private key in the signing service. Verify Valid status and the expected signer with Get-AuthenticodeSignature on each file.
3. Build from those signed files. Extract into a clean directory and repeat signature and smoke checks. Verify the final ZIP with Get-FileHash -Algorithm SHA256. Provide the authenticated digest independently for bootstrap and self-update. A checksum beside an untrusted ZIP alone cannot establish publisher identity.
4. Host the verified bootstrap script and signed release ZIP at separate, immutable HTTPS URLs. The updater requires a direct ZIP response without redirects. Set `SHELLWAVE_CLI_URL` to that ZIP and `SHELLWAVE_CLI_SHA256` to the independently authenticated digest. Test first installation, repeat installation and an upgrade on disposable hosts. Include the [migration guide](../docs/MIGRATION.md) for older installations.
5. Build the Windows installer from the signed ZIP with `New-Installer.ps1 -Archive`. Sign the MSI itself, verify its signature, then create its SHA-256 sidecar again, because signing changes the file. Run `verification/Test-Installer.ps1` on the signed MSI on a GitHub Actions runner before publishing it.
6. After the MSI is public, [generate and validate the release manifests](#winget-manifests). Check the schema version against the current [winget-pkgs](https://github.com/microsoft/winget-pkgs) instructions. Submit the three files only with the publisher's approval.
7. After publishing a GitHub release, update the [Scoop bucket](https://github.com/ShellWaveOrg/scoop-shellwave#maintain-this-bucket) to the new version and hash, then run its tests.

## Managed publication gate

After external signing and final digest calculation, return to the clean, unsigned checkout of the reviewed release commit. Run `verification/Test-SignedRelease.ps1` with the ZIP, MSI, approved signer thumbprint and independent final SHA-256 values for both artifacts. Supply WiX 4.0.6 at `.tools\wix\wix.exe` or pass `-WixPath`. The gate requires valid Authenticode signatures from the pinned publisher with a timestamp certificate on the MSI and every shipped PowerShell file. It checks the artifact digests, MSI product and upgrade identity, runtime module list, and unsigned shim and license files against the trusted checkout. It also compares every signed PowerShell file with the corresponding unsigned source, including the BOM, line endings and letter case. Only a final Authenticode comment block and its separating line break may be appended. If a signing service rewrites the files, resolve that discrepancy before release. Do not copy the signed scripts back over the reference checkout.

It decompiles the final MSI without installation and compares the embedded file hashes against the verified ZIP again after signing. These checks do not exercise the installation lifecycle. Keep the separate hosted lifecycle tests. Run `winget validate --manifest <version folder>` on the manifests regenerated after signing. Passing local validation does not publish the package. See [managed updates](../docs/MANAGED-UPDATES.md).

## WinGet manifests

For local validation, run `build/New-WingetManifest.ps1 -Draft -Installer <local MSI> -InstallerUrl <HTTPS URL ending in the MSI filename>`. Drafts default to `artifacts\winget-draft` and each file carries a warning. They skip the signed release gate. Never submit drafts.

For publication, supply the same independently approved inputs used in the managed publication gate. The generator repeats the gate before writing files under `artifacts\winget`. It checks the local artifacts. Verify that the public URL serves those exact MSI bytes separately.

```powershell
$release = @{
    Archive = $signedZipPath
    Installer = $signedMsiPath
    PublisherThumbprint = $approvedPublisher
    ArchiveSha256 = $approvedZipHash
    InstallerSha256 = $approvedMsiHash
}
$folder = .\build\New-WingetManifest.ps1 @release -InstallerUrl $publicMsiUrl
winget validate --manifest $folder.FullName
```
