<img src="docs/images/icon.svg" alt="ScoopUP icon" width="64" height="64">

# ScoopUP

[![Scoop version](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2Fhrkcz001%2Fscoop_bucket%2Fmaster%2Fbucket%2Fscoopup.json&query=%24.version&label=Scoop&color=b6a16b&style=flat-square)](https://github.com/hrkcz001/scoop_bucket/blob/master/bucket/scoopup.json) [![Release](https://img.shields.io/github/v/release/hrkcz001/scoopup?style=flat-square&label=release)](https://github.com/hrkcz001/scoopup/releases) [![Tests](https://img.shields.io/github/actions/workflow/status/hrkcz001/scoopup/tests.yml?branch=main&label=Tests&style=flat-square)](https://github.com/hrkcz001/scoopup/actions/workflows/tests.yml) [![License: MIT](https://img.shields.io/badge/license-MIT-555555?style=flat-square)](LICENSE)

Manage named Scoop package bundles in your PowerShell session. ScoopUP prefetches downloads in up to four jobs, then lets Scoop install and update packages sequentially. Requires Windows, PowerShell 5.1 or 7 and [Scoop](https://scoop.sh/).

## Installation

```powershell
scoop bucket add hrkcz001 https://github.com/hrkcz001/scoop_bucket
scoop install hrkcz001/scoopup
```

Add your bundles and module import to `$PROFILE`:

```powershell
$Global:ScoopSets = @{ tools = @('main/git') }
$scoopRoot = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $HOME 'scoop' }
Import-Module (Join-Path $scoopRoot 'apps/scoopup/current/ScoopUP.psd1')
Set-Alias sup Invoke-ScoopUP
```

No bundles are shipped and installation never edits your profile. `sup` is a session alias, not a subprocess. Restart PowerShell after upgrades, or reimport the module with `-Force`.

## Usage

```powershell
sup                 # List bundles and counts
sup -a              # List all bundle contents
sup tools -a        # Inspect one bundle
sup -s git          # Exact package membership search
sup -s 'git*'       # Explicit wildcard search
sup tools           # Refresh repositories, prefetch, update
sup tools -i        # Refresh, prefetch, install, then update
sup tools -e        # Force app operations through sudo
sup tools -n        # Never elevate
```

Search also accepts qualified names such as `main/git`. Bundle names complete for both `sup` and `Invoke-ScoopUP`. Listing and search make no Scoop or network calls and cannot combine with `-i`, `-e` or `-n`. `-e` and `-n` conflict.

## Notes

Scoop verifies hashes and owns the download cache. Prefetch failure blocks app changes, but the repository refresh has already happened. Explicit version pins and custom manifest entries use Scoop's sequential path. No rollback or cross-session cache lock is provided; avoid overlapping Scoop runs.

`-i` means install then update the bundle, not only install missing packages. Elevating from an ordinary shell requires an available `sudo` command; ScoopUP does not install it. Alternatively, start an elevated shell or use `-n` to prevent elevation. Elevation detection scans manifest text for `is_admin` or `RunAs`; this is a heuristic, not a security boundary. Repository updates stay unelevated. Only trust your configured buckets because Scoop can execute manifest hooks.

ScoopUP stores no personal bundle data. To remove it, run `scoop uninstall scoopup` and remove the import/alias from your profile. Your bundle definitions remain yours.

## Development

```powershell
pwsh -NoProfile -File tests/pkg-utils.Tests.ps1
pwsh -NoProfile -File tests/module.Tests.ps1
pwsh -NoProfile -File tests/packaging.Tests.ps1
pwsh -NoProfile -File scripts/build.ps1
```

The [test workflow](.github/workflows/tests.yml) runs both PowerShell editions and isolated Scoop lifecycle fixtures. [Distribution and migration](docs/migration.md) covers packaging and profile ownership. ScoopUP uses internal Scoop APIs, so Scoop changes can require a module update.

## License

[MIT](LICENSE).

Documentation edited with help from [Hermes Agent](https://github.com/NousResearch/hermes-agent).
