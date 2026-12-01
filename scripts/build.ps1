$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$version = (Import-PowerShellDataFile (Join-Path $root 'ScoopUP.psd1')).ModuleVersion
$dist = Join-Path $root 'dist'
New-Item $dist -ItemType Directory -Force | Out-Null
$zip = Join-Path $dist "scoopup-$version.zip"
$payload = @('ScoopUP.psd1', 'ScoopUP.psm1', 'ScoopUP.ps1', 'sup', 'README.md', 'LICENSE') | ForEach-Object { Join-Path $root $_ }
Compress-Archive -Path $payload -DestinationPath $zip -Force
$hash = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  scoopup-$version.zip" | Set-Content (Join-Path $dist 'SHA256SUMS') -Encoding ASCII
Write-Output "$zip SHA256=$hash"
