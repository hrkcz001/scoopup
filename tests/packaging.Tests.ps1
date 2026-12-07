# Offline packaging tests. No bucket, profile, or installed application changes.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('sup-package-' + [guid]::NewGuid())
function Assert($ok, [string]$message) { if (-not $ok) { throw $message } }
try {
    $output = Join-Path $fixture 'output with spaces'
    & (Join-Path $root 'scripts/build.ps1') -OutputDirectory $output | Out-Null
    $version = (Import-PowerShellDataFile (Join-Path $root 'ScoopUP.psd1')).ModuleVersion
    $archive = Join-Path $output "scoopup-$version.zip"
    Assert (Test-Path -LiteralPath $archive) 'Build must honor an explicit output directory'
    $hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    Assert ((Get-Content -LiteralPath (Join-Path $output 'SHA256SUMS') -Raw).Trim() -eq "$hash  scoopup-$version.zip") 'Checksum must describe the exact archive'
    $unpacked = Join-Path $fixture 'unpacked'
    Expand-Archive -LiteralPath $archive -DestinationPath $unpacked
    foreach ($file in @('ScoopUP.psd1', 'ScoopUP.psm1', 'ScoopUP.ps1', 'sup/resolve.ps1', 'README.md', 'LICENSE')) {
        Assert (Test-Path -LiteralPath (Join-Path $unpacked $file)) "Missing root payload: $file"
    }
    Assert (-not (Test-Path (Join-Path $unpacked 'tests'))) 'Development fixtures must not ship in the archive'
    Write-Host 'PASS: output directory, real archive checksum and root payload'

    $generator = Join-Path $root 'scripts/new-scoop-manifest.ps1'
    Assert (Test-Path -LiteralPath $generator) 'Host-independent manifest generator is missing'
    $manifest = & $generator -ArchivePath $archive -Homepage 'https://forge.example.test/owner/scoopup' -ReleaseBaseUrl 'https://files.example.test/scoopup/releases/download/' -CheckverUrl 'https://forge.example.test/api/v1/repos/owner/scoopup/releases/latest' | ConvertFrom-Json
    Assert ($manifest.version -eq $version) 'Manifest version must match the archive'
    Assert ($manifest.architecture.'64bit'.hash -eq $hash) 'Manifest must hash the actual archive'
    Assert ($manifest.architecture.'64bit'.url -eq "https://files.example.test/scoopup/releases/download/v$version/scoopup-$version.zip") 'Download URL must use the selected release host'
    Assert ($manifest.autoupdate.architecture.'64bit'.url -eq 'https://files.example.test/scoopup/releases/download/v$version/scoopup-$version.zip') 'Autoupdate must retain literal version placeholders'
    Assert ($manifest.checkver.url -eq 'https://forge.example.test/api/v1/repos/owner/scoopup/releases/latest') 'Version discovery must use the explicit endpoint'
    Assert ($manifest.checkver.jsonpath -eq '$.tag_name' -and ('v' + $version) -match $manifest.checkver.regex -and $Matches[1] -eq $version) 'Version discovery must strip a tag prefix'
    Assert ($manifest.homepage -eq 'https://forge.example.test/owner/scoopup') 'Homepage must not imply a GitHub origin'
    foreach ($property in @('persist', 'bin', 'installer', 'uninstaller', 'pre_install', 'post_install', 'env_add_path', 'env_set')) {
        Assert (-not $manifest.PSObject.Properties[$property]) "Stateless module must not add $property"
    }
    Assert (($manifest.notes -join '\n') -match 'current/ScoopUP.psd1') 'Notes must retain the stable module load path'
    Assert (($manifest | ConvertTo-Json -Depth 10) -notmatch 'github.com') 'Alternate-host manifest must have no implicit GitHub dependency'
    Write-Host 'PASS: host-independent manifest, checksum, notes and update discovery'

    $valid = @{ ArchivePath = $archive; Homepage = 'https://forge.example.test/owner/scoopup'; ReleaseBaseUrl = 'https://files.example.test/releases/download'; CheckverUrl = 'https://forge.example.test/api/latest' }
    foreach ($field in @('Homepage', 'ReleaseBaseUrl', 'CheckverUrl')) {
        foreach ($url in @('http://forge.example.test/path', 'https://name:password@forge.example.test/path', 'https://forge.example.test/path?token=value', 'https://forge.example.test/path#fragment', 'https://forge.example.test/$version')) {
            $invalid = $valid.Clone(); $invalid[$field] = $url
            $caught = $null
            try { & $generator @invalid | Out-Null } catch { $caught = $_ }
            Assert ($caught -and "$caught" -match 'HTTPS URL') "Unsafe $field must fail before producing JSON: $url"
        }
    }
    Write-Host 'PASS: insecure, credential-bearing and templated hosting URLs are rejected'

    $renamed = Join-Path $output 'scoopup-99.0.0.zip'
    Copy-Item -LiteralPath $archive -Destination $renamed
    $invalid = $valid.Clone(); $invalid.ArchivePath = $renamed
    $caught = $null
    try { & $generator @invalid | Out-Null } catch { $caught = $_ }
    Assert ($caught -and "$caught" -match 'ModuleVersion') 'Renaming an archive must not forge its module version'
    $broken = Join-Path $fixture "scoopup-$version.zip"
    Compress-Archive -Path (Join-Path $unpacked 'LICENSE') -DestinationPath $broken
    $invalid.ArchivePath = $broken
    $caught = $null
    try { & $generator @invalid | Out-Null } catch { $caught = $_ }
    Assert ($caught -and "$caught" -match 'payload') 'Incomplete runtime archives must not produce a manifest'
    Write-Host 'PASS: archive module version and required runtime payload are validated'

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    foreach ($entryName in @('../escape.ps1', 'ScoopUP.ps1', 'unexpected.txt')) {
        $badLayout = Join-Path $fixture "layout-$([guid]::NewGuid())"
        New-Item $badLayout -ItemType Directory | Out-Null
        $badArchive = Join-Path $badLayout "scoopup-$version.zip"
        Copy-Item -LiteralPath $archive -Destination $badArchive
        $zip = [IO.Compression.ZipFile]::Open($badArchive, [IO.Compression.ZipArchiveMode]::Update)
        try { $zip.CreateEntry($entryName) | Out-Null } finally { $zip.Dispose() }
        $invalid.ArchivePath = $badArchive
        $caught = $null
        try { & $generator @invalid | Out-Null } catch { $caught = $_ }
        Assert ($caught -and "$caught" -match 'payload') "Unsafe or ambiguous archive entry must fail: $entryName"
    }
    Write-Host 'PASS: traversal, duplicate runtime entries and unexpected payload files are rejected'
} finally {
    Remove-Item -LiteralPath $fixture -Recurse -Force -ErrorAction SilentlyContinue
}
