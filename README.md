# ScoopUP

Scoop bundle management in your existing PowerShell session. Author: **Hermes**.
MIT license; copyright Andrej Morozov.

ScoopUP keeps the `sup` interface while letting Scoop manage its installation
and upgrades. Requires Windows, PowerShell 5.1 or 7, and [Scoop](https://scoop.sh).

## Install

```powershell
scoop bucket add hrkcz001 https://github.com/hrkcz001/scoop_bucket
scoop install hrkcz001/scoopup
```

Add the following to `$PROFILE` (or `~/.posh.ps1` if that is your profile):

```powershell
# YOU define the bundles. ScoopUP does not ship or overwrite personal sets.
$Global:ScoopSets = @{ tools = @('main/git') }
$scoopRoot = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $HOME 'scoop' }
Import-Module (Join-Path $scoopRoot 'apps/scoopup/current/ScoopUP.psd1')
Set-Alias sup Invoke-ScoopUP
```

`$Global:ScoopSets` controls bundle names and their package contents. Keep it in
your host session: `sup` is an alias, not a subprocess shim. The stable `current`
path follows Scoop upgrades. If you prefer dot-sourcing instead of a module:

```powershell
. (Join-Path $scoopRoot 'apps/scoopup/current/ScoopUP.ps1')
Set-Alias sup Invoke-ScoopUP
```

Choose one load method. The module exports only `Invoke-ScoopUP`; dot-sourcing
also places implementation helpers in your scope. Installation never edits any
user's profile. Restart your shell after an upgrade, or import with `-Force`.

## Usage

```powershell
sup                 # bundle names and counts; no network or Scoop calls
sup -a              # all bundle contents
sup tools -a        # one bundle's contents
sup -s git          # exact bare package name across bundles (any bucket)
sup -s main/git     # exact qualified name, case insensitive
sup -s 'git*'       # explicit wildcard search
sup tools -s git    # restrict membership search to a bundle
sup tools           # refresh repositories, prefetch, update the bundle
sup tools -i        # refresh, prefetch, install then update the whole bundle
sup tools -e        # force app operations through sudo
sup tools -n        # never elevate
```

Bundle names complete for both `sup` and `Invoke-ScoopUP`. Listing/search are
read-only; they cannot be combined with `-i`, `-e`, or `-n`. `-e` and `-n` conflict.

## Downloads and safety

After an unelevated repository refresh, Scoop's own libraries select outdated,
non-held apps and missing dependencies. Up to **four** child jobs run real
`scoop download -u` commands. Scoop verifies hashes and owns the cache, which its
later sequential installer reuses. Prefetch failure prevents app installation
and updates (the repository refresh has already happened). Output remains text.
ScoopUP uses internal Scoop APIs, so future Scoop changes may require an update.

`-i` retains Scoop's install-then-update semantics, not "install only missing".
Explicit version pins and custom manifest entries bypass parallel prefetch and
remain Scoop's sequential responsibility. No install/update rollback is offered.
There is no cross-session cache lock; avoid concurrent overlapping Scoop runs.

For bucket-qualified apps, manifests containing `is_admin` or `RunAs` are detected
as text, never executed for elevation decisions. This is a heuristic, not a
security boundary. Such apps use `sudo` if needed; portable apps and repository
updates stay unelevated. An already elevated shell does not nest sudo. `-e`
requires `sudo`; `-n` lets Scoop report any missing permissions. Only trust your
configured buckets: Scoop can execute their manifest hooks. ScoopUP never disables
hash checking. Sync sets `$LASTEXITCODE` to 0 or 1; listing is intended for humans.

## Update and uninstall

```powershell
scoop update
scoop update scoopup
scoop uninstall scoopup
```

Uninstall does not remove `$Global:ScoopSets` or your profile lines. Remove the
import and alias lines yourself if uninstalling permanently. ScoopUP stores no
bundle configuration or other data inside its installation directory.

## Distribution preparation

The module stays standalone and keeps user bundles in the host profile. Packaging
tools can generate a candidate manifest for an explicit release host without
changing the live bucket or installation. See [distribution and hub migration](docs/migration.md)
for the storage contract, candidate generation, lifecycle checks and unresolved
hosting decisions. No hub service or new distribution source is required at runtime.

## Development and tests

```powershell
pwsh -NoProfile -File tests/pkg-utils.Tests.ps1
powershell -NoProfile -File tests/pkg-utils.Tests.ps1
pwsh -NoProfile -File tests/module.Tests.ps1
powershell -NoProfile -File tests/module.Tests.ps1
pwsh -NoProfile -File tests/packaging.Tests.ps1
powershell -NoProfile -File tests/packaging.Tests.ps1
python -m unittest discover -s tests -p test_package_fixture.py -v
python tests/package-fixture.py --scoop-root "$HOME/scoop/apps/scoop/current"
# These require Scoop; neither changes installed applications:
pwsh -NoProfile -File tests/sup-prefetch.Tests.ps1
powershell -NoProfile -File tests/sup-prefetch.Tests.ps1
python tests/sup-fixture.py
# Optionally test an installed payload:
python tests/sup-fixture.py --package-root "$HOME/scoop/apps/scoopup/current"
pwsh -NoProfile -File scripts/build.ps1
```

The HTTP fixture serves inert bytes on loopback and uses an isolated temporary
Scoop tree/cache/config. It checks bounded parallelism, cache reuse, checksum
failure and job cleanup under both shell versions. It never installs those bytes.
Tests use the OS temporary directory (`TMPDIR`/`TEMP` where configured).
Windows CI runs unit/module, packaging and isolated install/update/uninstall tests
under both shells. The package fixture copies Scoop core, serves release archives
on loopback and preserves an external test profile across the real Scoop lifecycle.
Release ZIPs contain only runtime files, README and LICENSE, at the archive root.
