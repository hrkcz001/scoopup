# Regression tests run without installing or updating any packages.
$ErrorActionPreference = 'Stop'
# Supply only an inert external entrypoint for the encoded elevation command.
$commandFixture = Join-Path $([IO.Path]::GetTempPath()) ('sup-command-' + [guid]::NewGuid())
New-Item $commandFixture -ItemType Directory -Force | Out-Null
Set-Content (Join-Path $commandFixture 'scoop.ps1') 'throw "Unit tests must never execute this entrypoint"'
$oldPath = $env:PATH
$env:PATH = "$commandFixture;$oldPath"
. (Join-Path $PSScriptRoot '..\ScoopUP.ps1')
function Assert($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }

# sup is an alias from the profile; define it here the same way the profile does.
Assert (-not (Get-Command sup -CommandType Function -ErrorAction SilentlyContinue)) 'sup must not be a function'
Set-Alias -Name sup -Value Invoke-ScoopUP -Scope Script
$aliasTarget = (Get-Command sup).Definition
Assert ($aliasTarget -eq 'Invoke-ScoopUP') 'sup must be an alias of Invoke-ScoopUP'

$script:calls = @()
$script:sudoCalls = @()
$script:adminApps = @()
function scoop { $script:calls += ,@($args) }
function sudo {
    $command = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($args[-1]))
    $script:sudoCalls += $command
}
function Test-SupAdmin { $false }

# --- manifest detection, against a synthetic bucket, not the real one
$fixture = Join-Path $([IO.Path]::GetTempPath()) ('sup-tests-' + [guid]::NewGuid())
New-Item (Join-Path $fixture 'np\bucket') -ItemType Directory -Force | Out-Null
New-Item (Join-Path $fixture 'main\bucket') -ItemType Directory -Force | Out-Null
Set-Content (Join-Path $fixture 'np\bucket\needs.json') '{"pre_install":["if (!(is_admin)) { error \"needs admin\" }"]}'
Set-Content (Join-Path $fixture 'main\bucket\portable.json') '{"version":"1.0"}'
Assert (Test-ScoopNeedsAdmin -App 'np/needs' -BucketRoot $fixture) 'must flag a manifest that checks is_admin'
Assert (-not (Test-ScoopNeedsAdmin -App 'main/portable' -BucketRoot $fixture)) 'must not flag a portable manifest'
Assert (-not (Test-ScoopNeedsAdmin -App 'main/absent' -BucketRoot $fixture)) 'must not flag a missing manifest'
Assert (-not (Test-ScoopNeedsAdmin -App 'unqualified' -BucketRoot $fixture)) 'must not flag an unqualified manifest'
Write-Host 'PASS: admin manifest detection'
function Test-ScoopNeedsAdmin { param([string]$App) $script:adminApps -contains $App }

# --- listing, unchanged contract
$Global:ScoopSets = @{ base = @('main/git', 'main/7zip'); tui = @('main/btop') }
$output = (sup -a 6>&1 | Out-String)
Assert ($output -match 'main/git' -and $output -match 'main/7zip' -and $output -match 'main/btop') '-a must list every bundle with contents'
Assert ($script:calls.Count -eq 0) 'Listing must not invoke Scoop'
Write-Host 'PASS: detailed listing without Scoop calls'
$output = (sup base -a 6>&1 | Out-String)
Assert ($output -match 'main/git' -and $output -notmatch 'main/btop') 'Named listing must filter contents'
Assert ($script:calls.Count -eq 0) 'Filtered listing must not invoke Scoop'
Write-Host 'PASS: named listing'
$output = (sup 6>&1 | Out-String)
Assert ($output -match 'base' -and $output -match 'tui' -and $output -notmatch 'main/git') 'Default listing must show names only'
Write-Host 'PASS: compact listing'

# --- membership queries are read-only and match exact names unless a wildcard is explicit
$Global:ScoopSets.shared = @('extras/git', 'main/git-lfs')
$output = (sup -s git 6>&1 | Out-String)
Assert ($output -match 'base' -and $output -match 'shared' -and $output -notmatch 'git-lfs') 'Find must report all bundles with an exact package name'
$output = (sup -s MAIN/GIT 6>&1 | Out-String)
Assert ($output -match 'base' -and $output -notmatch 'shared') 'Qualified search must respect the bucket and ignore case'
$output = (sup -s 'git*' 6>&1 | Out-String)
Assert ($output -match 'git-lfs') 'Explicit wildcards must be supported'
$output = (sup -s absent 6>&1 | Out-String)
Assert ($output -match 'not found') 'A missing package must be explained'
Assert ($script:calls.Count -eq 0 -and $script:sudoCalls.Count -eq 0) 'Search must never invoke Scoop or sudo'
$Global:ScoopSets.Remove('shared')
Write-Host 'PASS: package membership queries'

# --- switch order is irrelevant, and switches are never silently ignored
$output = (sup -a tui 6>&1 | Out-String)
Assert ($output -match 'main/btop' -and $output -notmatch 'base') 'Switches must work before the bundle name'
$output = (sup tui -a 6>&1 | Out-String)
Assert ($output -match 'main/btop' -and $output -notmatch 'base') 'Switches must work after the bundle name'
$Global:ScoopSets.shared = @('main/btop', 'main/7zip')
$output = (sup tui -s btop 6>&1 | Out-String)
Assert ($output -match 'main/btop' -and $output -notmatch 'shared') 'Search must respect a bundle given as a positional argument'
$output = (sup shared -s btop 6>&1 | Out-String)
Assert ($output -match 'shared' -and $output -notmatch 'tui') 'Search must be scoped to the named bundle'
$output = (sup nosuch -s btop 6>&1 | Out-String)
Assert ($output -match 'not found') 'Scoped search must reject an unknown bundle'
$Global:ScoopSets.Remove('shared')
$script:calls = @(); $script:sudoCalls = @()
$output = (sup -a -i 6>&1 | Out-String)
Assert ($output -match 'read-only' -and $script:calls.Count -eq 0 -and $script:sudoCalls.Count -eq 0) 'Listing must refuse to run -i and say so'
Write-Host 'PASS: switch order and ignored-switch guards'

# --- sync: repository refresh -> prefetch barrier -> sequential official Scoop
$script:prefetchCalls = @()
function Invoke-SupPrefetch {
    param([string[]]$Apps, [switch]$Install)
    $script:prefetchCalls += ,@($Apps)
    if ($script:calls.Count) { Assert (($script:calls[-1] -join '|') -eq 'update') 'Prefetch must follow repo update, before any app mutations' }
    return $false
}
sup base
Assert ($script:prefetchCalls.Count -eq 1) 'Default update must prefetch before updating apps'
Assert ($script:calls.Count -eq 2) 'Update must invoke Scoop twice'
Assert (($script:calls[0] -join '|') -eq 'update') 'First call must update Scoop'
Assert (($script:calls[1] -join '|') -eq 'update|main/git|main/7zip') 'Second call must update the whole bundle'
Assert ($script:sudoCalls.Count -eq 0) 'Portable bundle must not use sudo'
Write-Host 'PASS: update regression'

$script:calls = @(); $script:sudoCalls = @(); $script:prefetchCalls = @()
function Invoke-SupPrefetch { param([string[]]$Apps, [switch]$Install) $script:prefetchCalls += ,@($Apps); return $false }
sup base -i
Assert (($script:prefetchCalls[0] -join '|') -eq 'main/git|main/7zip') 'Install prefetch must see the bundle apps'
Assert ($script:calls[0] -join '|' -eq 'update') 'Prefetch must be preceded only by the repo update'
Write-Host 'PASS: prefetch receives bundle before install'

$script:calls = @(); $script:sudoCalls = @(); $script:prefetchCalls = @()
function Invoke-SupPrefetch { param([string[]]$Apps, [switch]$Install) return $true }
$output = (sup base 6>&1 | Out-String)
Assert ($script:calls.Count -eq 1) 'A prefetch failure must stop before app installs/updates'
Assert ($output -match 'no apps changed' -and $LASTEXITCODE -eq 1) 'A prefetch failure must be reported with a failing exit code'
Write-Host 'PASS: prefetch failure is a hard barrier'

$script:calls = @(); $script:sudoCalls = @(); $script:prefetchCalls = @()
$script:realSupScoop = ${function:Invoke-SupScoop}
function Invoke-SupScoop { param([string[]]$Arguments) $script:calls += ,@($Arguments); return ($Arguments -contains 'update' -and $Arguments.Count -eq 1) }
sup base
Assert ($script:calls.Count -eq 1 -and $script:prefetchCalls.Count -eq 0) 'A failed repo update must skip prefetch'
Set-Item -Path function:Invoke-SupScoop -Value $script:realSupScoop
function Invoke-SupPrefetch { param([string[]]$Apps, [switch]$Install) return $false }
Write-Host 'PASS: repo update failure skips prefetch'
$script:calls = @()
sup base -i
Assert ($script:calls.Count -eq 3) 'Install must invoke Scoop three times'
Assert (($script:calls[1] -join '|') -eq 'install|main/git|main/7zip') 'Install must receive bundle contents'
Write-Host 'PASS: install regression'

# --- elevation
$script:calls = @(); $script:sudoCalls = @()
$script:adminApps = @('main/7zip')
sup base
Assert ($script:sudoCalls.Count -eq 1) 'Admin app update must run through sudo'
$joinedSudo = $script:sudoCalls -join ' '
Assert ($joinedSudo -match '7zip' -and $joinedSudo -notmatch 'git') 'sudo must receive only the admin app'
$joinedScoop = ($script:calls | ForEach-Object { $_ -join '|' }) -join ' '
Assert ($joinedScoop -match 'main/git' -and $joinedScoop -notmatch '7zip') 'Portable app must stay unelevated'
Assert (($script:calls[0] -join '|') -eq 'update') 'Repo update must never be elevated'
Write-Host 'PASS: mixed bundle splits portable and admin apps'

$script:calls = @(); $script:sudoCalls = @()
sup base -n
Assert ($script:sudoCalls.Count -eq 0) '-NoElevate must never use sudo'
Assert ($script:calls.Count -eq 2) '-NoElevate must run everything directly'
Write-Host 'PASS: -n'

$script:calls = @(); $script:sudoCalls = @()
$script:adminApps = @()
sup base -e
Assert ($script:sudoCalls.Count -eq 1) '-Elevated must route the update through sudo'
Assert ($script:calls.Count -eq 1) '-Elevated must keep only the repo update unelevated'
Write-Host 'PASS: -e forces sudo'

$script:calls = @(); $script:sudoCalls = @()
$script:adminApps = @('main/7zip')
function Test-SupAdmin { $true }
sup base -i
Assert ($script:sudoCalls.Count -eq 0) 'An elevated shell must not call sudo'
Assert ($script:calls.Count -eq 3) 'An elevated shell must run the full sequence directly'
function Test-SupAdmin { $false }
Write-Host 'PASS: already elevated'

$script:calls = @(); $script:sudoCalls = @()
sup base -i
Assert ($script:sudoCalls.Count -eq 2) 'Admin app must install and update through sudo'
Assert (($script:sudoCalls[0] -join ' ') -match 'install') 'Elevated install must come first'
Write-Host 'PASS: elevated install'

# --- scoop output must pass through intact, and failures must surface
$script:calls = @(); $script:sudoCalls = @()
$script:adminApps = @()
function scoop {
    Write-Host 'btop: 1.0.5 (latest version)'
    Write-Host "ERROR 'nope' isn't installed." -ForegroundColor DarkRed
}
$output = (sup base 6>&1 | Out-String)
Assert ($output -match 'btop: 1\.0\.5 \(latest version\)') 'scoop output must reach the console intact'
Assert ($output -match "ERROR 'nope' isn't installed") 'scoop error lines must reach the console intact'
Assert ($output -match '1 error' -or $output -match 'failed') 'sup must summarise the failure'
Assert ($LASTEXITCODE -eq 1) 'sup must set a failing exit code'
Write-Host 'PASS: scoop errors are surfaced and set the exit code'
function scoop { Write-Host 'Everything is fine' }
sup base | Out-Null
Assert ($LASTEXITCODE -eq 0) 'a clean run must leave exit code 0'
function scoop { $script:calls += ,@($args) }
Write-Host 'PASS: clean run exit code'

# --- elevated child output must be plain text and still parsed for errors
$script:sudoCalls = @()
$script:adminApps = @('main/7zip')
$script:calls = @()
function sudo {
    $script:sudoCalls += ,@($args)
    'ERROR elevated boom'
}
$output = (sup base 6>&1 | Out-String)
Assert ($output -match 'elevated boom') 'elevated output must be shown'
Assert ($output -match 'failed' -or $output -match 'error') 'elevated failure must be summarised'
Assert ($LASTEXITCODE -eq 1) 'elevated failure must set exit code 1'
$sudoArgs = $script:sudoCalls[0] -join ' '
Assert ($sudoArgs -match '-OutputFormat Text') 'elevated child must emit plain text, not CLIXML'
function sudo { $script:sudoCalls += ,@($args) }
$script:adminApps = @()
Write-Host 'PASS: elevated output handling'

# --- error paths
$script:calls = @(); $script:sudoCalls = @()
$script:adminApps = @()
$output = (sup missing -a 6>&1 | Out-String)
Assert ($output -match 'not found' -and $script:calls.Count -eq 0) 'Unknown bundle must not invoke Scoop'
Write-Host 'PASS: unknown bundle'
$Global:ScoopSets = @{ empty = @() }
$output = (sup empty -a 6>&1 | Out-String)
Assert ($output -match 'empty' -and $output -notmatch 'not found') 'Empty bundle must not be treated as missing'
sup empty
Assert ($script:calls.Count -eq 0 -and $script:sudoCalls.Count -eq 0) 'Empty bundle must not invoke anything'
Write-Host 'PASS: empty bundle safety'
$Global:ScoopSets = $null
$output = (sup -a 6>&1 | Out-String)
Assert ($output -match 'not defined') 'Missing configuration must be explained'
Write-Host 'PASS: missing configuration'
Remove-Item $fixture -Recurse -Force -ErrorAction SilentlyContinue
$env:PATH = $oldPath
Remove-Item $commandFixture -Recurse -Force -ErrorAction SilentlyContinue
$global:LASTEXITCODE = 0
