# Runs in an isolated job: Scoop's abort() may exit, never exit the caller shell.
param([string]$ScoopRoot, [string[]]$Apps, [switch]$Install)
$ErrorActionPreference = 'Stop'
foreach ($lib in @('core', 'buckets', 'versions', 'manifest', 'depends', 'download')) {
    . (Join-Path $ScoopRoot "lib/$lib.ps1")
}
$seen = @{}
foreach ($spec in ($Apps | Select-Object -Unique)) {
    $app, $bucket, $requestedVersion = parse_app $spec
    # Bundle entries are Scoop names, optionally bucket-qualified. Custom manifests
    # and explicit versions remain sequential: install/download resolve pins differently.
    if ($requestedVersion -or $app -match '[/\\:]|\.json$' -or $app -eq 'scoop') {
        Write-Host "sup: prefetch skips custom/versioned entry '$spec'; Scoop handles it sequentially."
        continue
    }
    $arch = Get-DefaultArchitecture
    $source = $spec
    $isUpdate = installed $app $false
    if ($isUpdate) {
        $status = app_status $app $false
        if ($status.hold) {
            Write-Host "sup: '$app' is held; not prefetching."
            continue
        }
        if (-not $status.outdated) { continue }
        $info = install_info $app $status.version $false
        if ($info.architecture) {
            try { $arch = Format-ArchitectureString $info.architecture } catch { }
        }
        # update uses the original install source, not a potentially different bundle bucket.
        if ($info.bucket) { $source = "$($info.bucket)/$app" }
        elseif ($info.url) { $source = $info.url }
        else { $source = "main/$app" }
    } elseif (-not $Install) { continue }

    foreach ($dep in @(Get-Dependency $source $arch)) {
        $depName, $null, $null = parse_app $dep
        $isTarget = $dep -eq $source
        if (-not $isTarget -and (installed $depName)) { continue }
        # Scoop uses one cache per app/version; avoid racing duplicate targets.
        $key = "$depName|$arch".ToLowerInvariant()
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            [pscustomobject]@{ Kind = 'Download'; App = $dep; Architecture = $arch }
        }
    }
}
[pscustomobject]@{ Kind = 'Ready' }