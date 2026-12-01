param([Parameter(Mandatory)][string]$BaseUrl, [string]$PackageRoot)
$ErrorActionPreference = 'Stop'
if (-not $PackageRoot) { $PackageRoot = Split-Path $PSScriptRoot }
. (Join-Path $PackageRoot 'ScoopUP.ps1')
function Assert($ok, $message) { if (-not $ok) { throw $message } }
$core = (& scoop prefix scoop | Out-String).Trim()
$fixture = Join-Path $([IO.Path]::GetTempPath()) ('sup-download-' + [guid]::NewGuid())
$oldScoop = $env:SCOOP; $oldCache = $env:SCOOP_CACHE; $oldConfig = $env:XDG_CONFIG_HOME
# Only the read-only prefix discovery is stubbed; workers run the real Scoop CLI.
function scoop { $core }
try {
    $env:SCOOP = $fixture; $env:SCOOP_CACHE = Join-Path $fixture 'cache'
    $env:XDG_CONFIG_HOME = Join-Path $fixture 'config'
    New-Item "$fixture/buckets/main/bucket", "$fixture/cache", "$fixture/shims", "$fixture/config/scoop" -ItemType Directory -Force | Out-Null
    '{"aria2-enabled":false,"last_update":"2099-01-01T00:00:00"}' | Set-Content "$fixture/config/scoop/config.json"
    foreach ($name in @('one','two','three','four','five')) {
        $payload = [Text.Encoding]::UTF8.GetBytes('sup-fixture-payload')
        $sha = [Security.Cryptography.SHA256]::Create()
        $hash = ([BitConverter]::ToString($sha.ComputeHash($payload))).Replace('-','').ToLowerInvariant()
        @{version='1.0';url="$BaseUrl/$name.exe";hash=$hash} | ConvertTo-Json | Set-Content "$fixture/buckets/main/bucket/$name.json"
    }
    $apps = @('one','two','three','four','five') | ForEach-Object { "main/$_" }
    $output = Invoke-SupPrefetch -Apps $apps -Install 6>&1
    $text = $output | Out-String
    Assert (-not ($output | Where-Object { $_ -is [bool] -and $_ })) "Real download failed: $text"
    Assert ($text -notmatch '#< CLIXML|<Objs') 'Output must be readable, not CLIXML'
    Assert (@(Get-ChildItem "$fixture/cache" -File).Count -eq 5) 'Official download must populate five cache files'
    $stats = Invoke-RestMethod "$BaseUrl/stats"
    Assert ($stats.max_active -ge 2 -and $stats.max_active -le 4) 'Downloads must overlap, with a bound of four'
    Assert ($stats.requests -eq 5) 'Exactly five HTTP requests expected'
    $output = Invoke-SupPrefetch -Apps $apps -Install 6>&1
    Assert (-not ($output | Where-Object { $_ -is [bool] -and $_ })) 'Cached second download failed'
    $second = Invoke-RestMethod "$BaseUrl/stats"
    Assert ($second.requests -eq 5) 'Second real scoop download must reuse cache without HTTP requests'
    Write-Host "PASS: real downloads max_active=$($stats.max_active), HTTP=$($second.requests), cache reuse verified"

    # Bad hash must fail, remove the invalid archive, and leave no jobs behind.
    @{version='1.0';url="$BaseUrl/bad.exe";hash=('0' * 64)} | ConvertTo-Json | Set-Content "$fixture/buckets/main/bucket/bad.json"
    $output = Invoke-SupPrefetch -Apps @('main/bad') -Install 6>&1
    Assert (@($output | Where-Object { $_ -is [bool] -and $_ }).Count -eq 1) 'Checksum mismatch must report failure'
    Assert (-not (Get-ChildItem "$fixture/cache" -Filter 'bad#*')) 'Scoop must remove bad checksum archive'
    Assert (@(Get-Job).Count -eq 0) 'Prefetch must clean up all owned jobs'
    Write-Host 'PASS: real checksum failure and job cleanup'
} finally {
    $env:SCOOP = $oldScoop; $env:SCOOP_CACHE = $oldCache; $env:XDG_CONFIG_HOME = $oldConfig
    Remove-Item $fixture -Recurse -Force -ErrorAction SilentlyContinue
}