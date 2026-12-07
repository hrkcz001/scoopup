<#
.SYNOPSIS
Create a candidate Scoop manifest from a release archive and explicit hosting URLs.
.DESCRIPTION
Writes JSON to stdout. Does not contact a server, publish files, or edit a bucket.
The selected version endpoint must return a JSON object with a stable vX.Y.Z tag_name.
#>
param(
    [Parameter(Mandatory)][string]$ArchivePath,
    [Parameter(Mandatory)][string]$Homepage,
    [Parameter(Mandatory)][string]$ReleaseBaseUrl,
    [Parameter(Mandatory)][string]$CheckverUrl
)
$ErrorActionPreference = 'Stop'
foreach ($value in @($Homepage, $ReleaseBaseUrl, $CheckverUrl)) {
    $uri = $null
    if (-not [uri]::TryCreate($value, [UriKind]::Absolute, [ref]$uri) -or
        $uri.Scheme -ne 'https' -or -not $uri.Host -or $uri.UserInfo -or
        $uri.Query -or $uri.Fragment -or $value -match '[\s\\$]') {
        throw 'Expected a concrete HTTPS URL without credentials, query, fragment or placeholders.'
    }
}
$archive = Get-Item -LiteralPath $ArchivePath
if ($archive.Name -notmatch '^scoopup-([0-9]+\.[0-9]+\.[0-9]+)\.zip$') {
    throw 'Expected an archive named scoopup-X.Y.Z.zip.'
}
$version = $Matches[1]
# Inspect known entries only; never extract archive paths or execute module code.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($archive.FullName)
$inspection = Join-Path ([IO.Path]::GetTempPath()) ('sup-manifest-' + [guid]::NewGuid())
try {
    $required = @('ScoopUP.psd1', 'ScoopUP.psm1', 'ScoopUP.ps1', 'sup/resolve.ps1', 'README.md', 'LICENSE')
    $names = @($zip.Entries | ForEach-Object { $_.FullName.Replace('\', '/') })
    foreach ($name in $required) {
        if (@($names | Where-Object { $_ -ceq $name }).Count -ne 1) { throw "Invalid release payload: expected one $name at the archive root." }
    }
    foreach ($name in $names) {
        if ($name -cnotin ($required + 'sup/')) { throw "Unexpected release payload entry: $name" }
    }
    New-Item $inspection -ItemType Directory | Out-Null
    $dataFile = Join-Path $inspection 'ScoopUP.psd1'
    [IO.Compression.ZipFileExtensions]::ExtractToFile($zip.GetEntry('ScoopUP.psd1'), $dataFile)
    if ((Import-PowerShellDataFile -LiteralPath $dataFile).ModuleVersion -cne $version) {
        throw 'Archive filename and ModuleVersion must match.'
    }
} finally {
    $zip.Dispose()
    Remove-Item -LiteralPath $inspection -Recurse -Force -ErrorAction SilentlyContinue
}
$base = $ReleaseBaseUrl.TrimEnd('/')
[ordered]@{
    version = $version
    description = 'Scoop bundle manager with bounded parallel cache prefetch.'
    homepage = $Homepage
    license = 'MIT'
    notes = @(
        'ScoopUP does not ship bundle definitions. Define them in your profile:'
        "    `$Global:ScoopSets = @{ tools = @('main/git') }"
        'Then load the installed module and alias it:'
        "    `$root = if (`$env:SCOOP) { `$env:SCOOP } else { Join-Path `$HOME 'scoop' }"
        "    Import-Module (Join-Path `$root 'apps/scoopup/current/ScoopUP.psd1')"
        '    Set-Alias sup Invoke-ScoopUP'
        'Add these lines to $PROFILE or ~/.posh.ps1. After upgrading, restart the shell or use Import-Module -Force.'
    )
    architecture = @{
        '64bit' = @{
            url = "$base/v$version/scoopup-$version.zip"
            hash = (Get-FileHash -LiteralPath $archive.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    }
    checkver = @{
        url = $CheckverUrl
        jsonpath = '$.tag_name'
        regex = '^v?([0-9]+\.[0-9]+\.[0-9]+)$'
    }
    autoupdate = @{
        architecture = @{
            '64bit' = @{ url = "$base/v`$version/scoopup-`$version.zip" }
        }
    }
} | ConvertTo-Json -Depth 10
