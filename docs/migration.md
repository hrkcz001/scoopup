# Distribution and hub migration

## Scope

ScoopUP remains a standalone PowerShell module. These packaging tools prepare a
future distribution move; they do not move the source repository, releases,
personal bucket, installed application, or user configuration. No hub endpoint
or final hosting provider is selected here. Paveconel and Broiler are separate
projects and are not dependencies of this package.

## Resource and storage inventory

| Concern | Current contract |
| --- | --- |
| Owner | Andrej Morozov, GitHub account `hrkcz001` |
| Source | `https://github.com/hrkcz001/scoopup` |
| Bucket | `https://github.com/hrkcz001/scoop_bucket`, package `scoopup` |
| Release asset | `scoopup-X.Y.Z.zip` under tag `vX.Y.Z`, plus `SHA256SUMS` |
| Runtime | Windows, PowerShell 5.1 or 7, local Scoop |
| User data | `$Global:ScoopSets` belongs to the host session, normally defined in the user's PowerShell profile or a file it loads |
| Package data | No mutable state, AppData directory, `persist`, background service, startup registration, shim, or automatic profile edits |
| Privileges | Import, listing and search need no elevation; requested package operations may use `sudo` according to the documented heuristic |
| Network | Import, listing and search are offline; synchronization refreshes Scoop repositories and downloads packages from the user's configured buckets |
| Offline behavior | The installed module remains usable for local listing and search. Scoop can reuse verified cached archives; uncached downloads need a reachable publisher |
| Retained copies | Bucket clones, manifests, archives, cache and installed files remain on recipients under Scoop's lifecycle |

Do not add `persist: data` or import an AppData tree to this stateless module.
Native utilities with executable-adjacent settings have a different storage
contract. Preserve the existing host-owned bundle definitions and profile
comments. Uninstall, including Scoop purge, does not delete that external file.
Remove obsolete import and alias lines manually when uninstalling permanently.

## Build and candidate manifest

`build.ps1` accepts an output directory so release checks can run outside the
checkout. It produces a root-layout ZIP and the hash of those exact bytes:

```powershell
./scripts/build.ps1 -OutputDirectory ./dist
```

`new-scoop-manifest.ps1` requires all hosting URLs explicitly. It validates the
runtime ZIP layout and agreement between its name and `ModuleVersion`, computes
the archive SHA256, and writes candidate JSON to stdout. It does not contact a
server, upload an archive, change a bucket, or install anything.

To describe an archive for the existing GitHub distribution:

```powershell
$version = (Import-PowerShellDataFile ./ScoopUP.psd1).ModuleVersion
./scripts/new-scoop-manifest.ps1 `
    -ArchivePath "./dist/scoopup-$version.zip" `
    -Homepage 'https://github.com/hrkcz001/scoopup' `
    -ReleaseBaseUrl 'https://github.com/hrkcz001/scoopup/releases/download' `
    -CheckverUrl 'https://api.github.com/repos/hrkcz001/scoopup/releases/latest' |
    Set-Content ./dist/scoopup.json -Encoding UTF8
```

This is a local candidate, not a manifest to publish blindly. Never replace an
existing release asset with rebuilt bytes under the same version. Preparation
does not bump the application version or publish a new release.

A future host must expose these concrete contracts:

- An HTTPS homepage and release base without credentials, queries or fragments.
- Downloads at `<ReleaseBaseUrl>/vX.Y.Z/scoopup-X.Y.Z.zip`.
- A specified HTTPS JSON version endpoint with a top-level `tag_name` containing
  `vX.Y.Z` or `X.Y.Z`. Stable numeric three-part versions only; other layouts,
  prereleases and authenticated distribution need a separately reviewed adapter.
- Scoop `checkver` reads that endpoint rather than inferring GitHub from the
  homepage. `autoupdate` retains literal `$version` placeholders and uses the
  chosen release base, which may differ from the forge host.

Supply verified replacement URLs to generate a candidate for another host.
The generator's offline tests use reserved example domains; those domains are
not a deployment proposal. Generation proves neither URL availability nor
publishing authority. Download every uploaded archive again and verify its
checksum and extraction before changing the live bucket.

## Reproducible acceptance checks

```powershell
pwsh -NoProfile -File tests/packaging.Tests.ps1
powershell -NoProfile -File tests/packaging.Tests.ps1
# Point at Scoop core, not a private bucket. The fixture copies this directory.
python tests/package-fixture.py --scoop-root "$HOME/scoop/apps/scoop/current"
# Optional: exercise the exact existing public release as the initial install.
python tests/package-fixture.py --scoop-root "$HOME/scoop/apps/scoop/current" `
    --published-archive ./scoopup-0.1.0.zip
```

The fixture binds only to loopback, copies Scoop core into a disposable custom
root, isolates global root/cache/config, and never opens the real `$PROFILE`.
It exercises real Scoop install, JSON `checkver`, version upgrade, uninstall,
reinstall, explicit purge, cached reinstall with an unavailable publisher and an
uncached download failure. Both shells load the module via stable `current`
and preserve an external test profile byte-for-byte. The `99.0.0` module version
exists only inside this fixture; it is not a product release. Test HTTP transport
is restricted to loopback and is not accepted by the manifest generator.

The public `v0.1.0` release ZIP has SHA256
`85cf1b9815bde525f2f6ecac22e4334adc04a66df5fd161223c7d69294cd2ee3`.
These tests also run against freshly built payloads in CI, using a pinned Scoop
core commit. Existing regression, module, resolver and bounded-download tests
remain separate checks.

## Decisions still required before switching users

1. Choose Git storage, release archive storage and the catalog's ownership and
   authorization model independently. Moving a bucket does not move its assets.
2. Decide whether GitHub remains primary, a mirror, or a fallback. Existing
   GitHub Actions and the bucket's Excavator are not automatically portable.
3. Verify the actual new version endpoint, archive layout, TLS, access policy,
   automated hash discovery, and update automation with the selected host.
4. Update source/project/license links if their canonical location changes.
   A homepage in module metadata is not a mandatory runtime service.
5. Preserve the bucket alias and package identifier where possible. Explicitly
   plan the installed bucket origin change; never silently rewrite user remotes.
6. Keep the old bucket commit and verified old archive available until upgrade,
   rollback and offline behavior have been accepted on the real destination.
   A rollback is an explicit Scoop uninstall/reinstall from a reviewed local old
   manifest and its matching archive, not an automatic downgrade transaction.

Future hub catalog access does not authorize running a manifest. Package
changes need local approval showing source, owner, version and action. Do not
expose arbitrary Scoop arguments or PowerShell through a remote control API.
Package permissions, denial and revocation are hub acceptance criteria, not
implemented features of this standalone module. Revoking catalog access cannot
erase archives or binaries already downloaded by recipients.
