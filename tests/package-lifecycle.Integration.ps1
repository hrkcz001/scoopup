# Called only by package-fixture.py with a disposable Scoop core and loopback server.
param(
    [Parameter(Mandatory)][string]$FixtureRoot,
    [Parameter(Mandatory)][string]$BaseUrl,
    [Parameter(Mandatory)][string]$ArchivePath,
    [Parameter(Mandatory)][string]$UpgradeArchive
)
$ErrorActionPreference = 'Stop'
function Assert($ok, [string]$message) { if (-not $ok) { throw $message } }
Assert ($env:SCOOP -eq (Join-Path $FixtureRoot 'scoop')) 'Scoop root must be the disposable fixture'
Assert ($BaseUrl -match '^http://127\.0\.0\.1:[0-9]+$') 'Test downloads must stay on loopback'
$shell = (Get-Process -Id $PID).Path
$core = Join-Path $env:SCOOP 'apps/scoop/current'
$cli = Join-Path $core 'bin/scoop.ps1'
$source = Split-Path $PSScriptRoot
$bucket = Join-Path $env:SCOOP 'buckets/fixture/bucket'
New-Item $bucket, (Join-Path $env:SCOOP 'shims') -ItemType Directory -Force | Out-Null
$manifestPath = Join-Path $bucket 'scoopup.json'
function Write-FixtureManifest([string]$Archive) {
    $manifest = & (Join-Path $source 'scripts/new-scoop-manifest.ps1') -ArchivePath $Archive -Homepage 'https://forge.example.test/owner/scoopup' -ReleaseBaseUrl 'https://files.example.test/releases/download' -CheckverUrl 'https://forge.example.test/api/latest' | ConvertFrom-Json
    # Only this test replaces HTTPS hosting with the controlled loopback server.
    $manifest.architecture.'64bit'.url = "$BaseUrl/$(Split-Path $Archive -Leaf)"
    $manifest.checkver.url = "$BaseUrl/latest"
    $manifest | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $manifestPath -Encoding UTF8
    return $manifest.version
}
function Invoke-FixtureScoop([string[]]$Arguments, [switch]$ExpectFailure) {
    $text = & $shell -NoLogo -NoProfile -File $cli @Arguments 2>&1 | Out-String
    $failed = $LASTEXITCODE -ne 0 -or $text -match '(?m)^\s*ERROR '
    if ($ExpectFailure) { Assert $failed "Expected Scoop failure: $text" }
    else { Assert (-not $failed) "Scoop failed: $text" }
}

# User-owned state lives outside the installation. Never open the real $PROFILE.
$hostRoot = Join-Path $FixtureRoot 'host'
New-Item $hostRoot -ItemType Directory | Out-Null
$profilePath = Join-Path $hostRoot 'profile.ps1'
$loadPath = (Join-Path $env:SCOOP 'apps/scoopup/current/ScoopUP.psd1').Replace("'", "''")
@('
# Preserve this user comment.
$Global:ScoopSets = @{ offline = @(''main/git'', ''extras/7zip'') }
', "Import-Module '$loadPath' -Force", 'Set-Alias sup Invoke-ScoopUP') | Set-Content -LiteralPath $profilePath -Encoding UTF8
# Redirect every automatic profile target before importing checkout code.
$global:PROFILE = $profilePath | Add-Member -NotePropertyMembers @{
    AllUsersAllHosts = $profilePath
    AllUsersCurrentHost = $profilePath
    CurrentUserAllHosts = $profilePath
    CurrentUserCurrentHost = $profilePath
} -PassThru
$profileHash = (Get-FileHash -LiteralPath $profilePath).Hash
function Assert-UserState {
    Assert ((Get-FileHash -LiteralPath $profilePath).Hash -eq $profileHash) 'Package operation changed the host profile'
    Assert (-not (Test-Path (Join-Path $env:SCOOP 'persist/scoopup'))) 'Stateless module must not create a persist tree'
}
function Assert-Installed([string]$Version) {
    Assert-UserState
    . $profilePath
    Assert ((Get-Module ScoopUP).Version.ToString() -eq $Version) "Stable current path did not load $Version"
    $output = sup offline -a 6>&1 | Out-String
    Assert ($output -match 'main/git' -and $output -match 'extras/7zip') 'Installed module lost host bundles'
    Remove-Module ScoopUP
}

$initialVersion = Write-FixtureManifest $ArchivePath
Invoke-FixtureScoop -Arguments @('install', 'fixture/scoopup')
Assert-Installed $initialVersion
Write-Host "PASS: real Scoop clean install $initialVersion and stable current import"
$nextVersion = Write-FixtureManifest $UpgradeArchive
$check = & $shell -NoLogo -NoProfile -File (Join-Path $core 'bin/checkver.ps1') -Dir $bucket -App scoopup 2>&1 | Out-String
Assert ($LASTEXITCODE -eq 0 -and $check -match '99\.0\.0') "Real Scoop JSON version discovery failed: $check"
Invoke-FixtureScoop -Arguments @('update', 'scoopup')
Assert-Installed $nextVersion
Write-Host 'PASS: real Scoop JSON checkver and fixture-only version upgrade; host profile preserved'
Invoke-FixtureScoop -Arguments @('uninstall', 'scoopup')
Assert-UserState
Assert (-not (Test-Path (Join-Path $env:SCOOP 'apps/scoopup/current'))) 'Uninstall left current installed'
Invoke-FixtureScoop -Arguments @('install', 'fixture/scoopup')
Assert-Installed $nextVersion
Write-Host 'PASS: real Scoop uninstall/reinstall without touching user-owned configuration'
Invoke-RestMethod "$BaseUrl/offline" | Out-Null
Assert-Installed $nextVersion
Invoke-FixtureScoop -Arguments @('uninstall', 'scoopup')
Invoke-FixtureScoop -Arguments @('install', 'fixture/scoopup')
Assert-Installed $nextVersion
Invoke-FixtureScoop -Arguments @('download', '-k', 'fixture/scoopup') -ExpectFailure
Assert-Installed $nextVersion
Write-Host 'PASS: offline listing and cached reinstall; uncached publisher failure surfaces'
Invoke-FixtureScoop -Arguments @('uninstall', '-p', 'scoopup')
Assert-UserState
Write-Host 'PASS: explicit purge leaves the external host profile intact'
