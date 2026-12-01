# Standalone, no installs. Real Scoop libraries resolve a synthetic Scoop tree.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../ScoopUP.ps1')
function Assert($ok, $message) { if (-not $ok) { throw $message } }
$scoopRoot = (& scoop prefix scoop | Out-String).Trim()
$fixture = Join-Path $([IO.Path]::GetTempPath()) ('sup-plan-' + [guid]::NewGuid())
$oldScoop = $env:SCOOP
function Write-Json($path, $data) {
    $full = Join-Path $fixture $path
    New-Item (Split-Path $full) -ItemType Directory -Force | Out-Null
    $data | ConvertTo-Json -Depth 10 | Set-Content $full -Encoding UTF8
}
try {
    $env:SCOOP = $fixture
    foreach ($name in @('old', 'held', 'latest')) {
        Write-Json "apps/$name/current/manifest.json" @{ version = '1.0' }
        Write-Json "apps/$name/1.0/install.json" @{ bucket = 'main'; architecture = '32bit'; hold = ($name -eq 'held') }
        Write-Json "buckets/main/bucket/$name.json" @{ version = $(if ($name -eq 'latest') { '1.0' } else { '2.0' }); url = 'https://example.invalid/file.exe'; depends = 'main/dep' }
    }
    foreach ($name in @('dep', 'missing')) {
        Write-Json "buckets/main/bucket/$name.json" @{ version = '1.0'; url = 'https://example.invalid/file.exe' }
    }
    Write-Json "apps/oldnoarch/current/manifest.json" @{ version = '1.0' }
    Write-Json "apps/oldnoarch/1.0/install.json" @{ bucket = 'main' }
    Write-Json "buckets/main/bucket/oldnoarch.json" @{ version = '2.0'; url = 'https://example.invalid/file.exe' }
    $resolver = Join-Path $PSScriptRoot '../sup/resolve.ps1'
    Assert (Test-Path $resolver) 'Scoop-native prefetch resolver is missing'
    $plan = @(& $resolver -ScoopRoot $scoopRoot -Apps @('main/old', 'main/held', 'main/latest', 'main/missing'))
    $downloads = @($plan | Where-Object Kind -eq 'Download')
    Assert (($downloads.App -join ',') -eq 'main/dep,main/old') 'Update must include only outdated non-held installed app plus missing dependency'
    Assert ($downloads[-1].Architecture -eq '32bit') 'Update must reuse installed architecture'
    Assert ($plan[-1].Kind -eq 'Ready') 'Resolver must finish with success marker'
    $plan = @(& $resolver -ScoopRoot $scoopRoot -Apps @('main/old', 'main/held', 'main/latest', 'main/missing') -Install)
    Assert ((@($plan | Where-Object Kind -eq 'Download').App -join ',') -eq 'main/dep,main/old,main/missing') '-i must also prefetch missing bundle apps'
    Write-Host 'PASS: native resolver selection, holds, dependencies, architecture'
    $plan = @(& $resolver -ScoopRoot $scoopRoot -Apps @('main/missing', 'missing') -Install)
    Assert (@($plan | Where-Object Kind -eq 'Download').Count -eq 1) 'Qualified/unqualified duplicate targets must not race'
    $plan = @(& $resolver -ScoopRoot $scoopRoot -Apps @('main/missing@0.5'))
    Assert (@($plan | Where-Object Kind -eq 'Download').Count -eq 0) 'Versioned entries must remain sequential'
    $plan = @(& $resolver -ScoopRoot $scoopRoot -Apps @('main/oldnoarch'))
    $item = @($plan | Where-Object Kind -eq 'Download')
    Assert ($item.Count -eq 1 -and $item[0].Architecture -eq '64bit') 'Missing install architecture must fall back to Scoop default'
    Write-Host 'PASS: duplicate targets and explicit version fallback'
} finally {
    $env:SCOOP = $oldScoop
    Remove-Item $fixture -Recurse -Force -ErrorAction SilentlyContinue
}