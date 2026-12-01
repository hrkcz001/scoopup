$ErrorActionPreference = 'Stop'
$Global:ScoopSets = @{ tools = @('main/git') }
$before = $Global:ScoopSets
Import-Module (Join-Path $PSScriptRoot '../ScoopUP.psd1') -Force
Set-Alias sup Invoke-ScoopUP
if ($before -ne $Global:ScoopSets) { throw 'Module replaced host bundles' }
$exports = @((Get-Module ScoopUP).ExportedCommands.Keys)
if ($exports.Count -ne 1 -or $exports[0] -ne 'Invoke-ScoopUP') { throw 'Private helper exported' }
$text = sup tools -a 6>&1 | Out-String
if ($text -notmatch 'main/git') { throw 'Module cannot read host bundles' }
$text = sup -s git 6>&1 | Out-String
if ($text -notmatch 'tools') { throw 'Module search failed' }
foreach ($name in @('sup', 'Invoke-ScoopUP')) {
    $completion = [System.Management.Automation.CommandCompletion]::CompleteInput("$name to", ("$name to").Length, $null)
    if ('tools' -notin $completion.CompletionMatches.CompletionText) { throw "Missing completion for $name" }
}
Write-Host 'PASS: module exports, host scope, listing, search and both completers'
