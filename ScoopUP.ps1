function Invoke-ScoopUP {
    <#
    .SYNOPSIS
    List Scoop bundles or update/install a named bundle.
    .DESCRIPTION
    Bundles live in $Global:ScoopSets. Switches: -a contents, -s <pkg> search,
    -i install, -e force sudo, -n never elevate. Apps whose manifest checks for
    admin rights (is_admin / RunAs) go through sudo; the rest stay unelevated,
    and an already elevated shell never invokes sudo. After refreshing repositories,
    up to four download-only child jobs fill Scoop's verified cache; official installs
    and updates still run sequentially. Prefetch failure prevents all app changes.
    .EXAMPLE
    sup
    .EXAMPLE
    sup -a
    .EXAMPLE
    sup prog -a
    .EXAMPLE
    sup -s git
    .EXAMPLE
    sup prog -i
    #>
    param(
        [Parameter(Position = 0)]
        [string]$SetName,
        [switch]$i,
        [switch]$a,
        [switch]$e,
        [switch]$n,
        [ValidateNotNullOrEmpty()]
        [string]$s
    )

    if (-not $Global:ScoopSets) {
        Write-Host "`$Global:ScoopSets is not defined." -ForegroundColor Red
        return
    }

    if ($e -and $n) {
        Write-Host '-e and -n are mutually exclusive.' -ForegroundColor Red
        return
    }

    if (($a -or $s) -and ($i -or $e -or $n)) {
        Write-Host 'Listing and search are read-only; do not combine them with -i, -e or -n.' -ForegroundColor Yellow
        return
    }

    if ($s) {
        if ($SetName -and -not $Global:ScoopSets.ContainsKey($SetName)) {
            Write-Host "Set '$SetName' not found." -ForegroundColor Red
            return
        }
        $hits = @(Find-SupPackage -Name $s | Where-Object { -not $SetName -or $_.Bundle -eq $SetName })
        if (-not $hits.Count) {
            $where = if ($SetName) { "bundle '$SetName'" } else { 'any bundle' }
            Write-Host "Package '$s' not found in $where." -ForegroundColor Yellow
            return
        }
        foreach ($hit in $hits) {
            Write-Host ("  {0,-12} {1}" -f $hit.Bundle, $hit.App)
        }
        Write-Host "$($hits.Count) match(es) across $(@($hits.Bundle | Select-Object -Unique).Count) bundle(s)." -ForegroundColor DarkGray
        return
    }

    if ($a) {
        $names = if ($SetName) { @($SetName) } else { @($Global:ScoopSets.Keys) }
        foreach ($name in $names) {
            if (-not $Global:ScoopSets.ContainsKey($name)) {
                Write-Host "Set '$name' not found." -ForegroundColor Red
                continue
            }
            $apps = @($Global:ScoopSets[$name])
            Write-Host "`n${name}: $($apps.Count) packages" -ForegroundColor Cyan
            foreach ($app in $apps) {
                Write-Host "  $app"
            }
            if (-not $apps.Count) { Write-Host '  No packages.' -ForegroundColor DarkGray }
        }
        return
    }

    if (-not $SetName) {
        Write-Host "Available sets:" -ForegroundColor Cyan
        foreach ($name in ($Global:ScoopSets.Keys | Sort-Object)) {
            Write-Host ("  {0,-12} {1} packages" -f $name, @($Global:ScoopSets[$name]).Count)
        }
        Write-Host "Use 'sup -a' or 'sup <set> -a' to list contents." -ForegroundColor DarkGray
        return
    }

    $apps = $Global:ScoopSets[$SetName]
    if (-not $apps) {
        if (-not $Global:ScoopSets.ContainsKey($SetName)) {
            Write-Host "Set '$SetName' not found." -ForegroundColor Red
            return
        }
        Write-Host "Set '$SetName' is empty." -ForegroundColor Yellow
        return
    }

    $failed = Invoke-SupScoop -Arguments 'update'
    if (-not $failed) {
        try { $failed = Invoke-SupPrefetch -Apps $apps -Install:$i }
        catch { Write-Host "sup: prefetch failed: $_" -ForegroundColor Red; $failed = $true }
    }
    if ($failed) {
        Write-Host 'sup: failed before installation; no apps changed.' -ForegroundColor Red
        $global:LASTEXITCODE = 1
        return
    }

    $regularApps = @()
    $adminApps = @()
    $alreadyAdmin = Test-SupAdmin
    foreach ($app in $apps) {
        if (-not $n -and -not $alreadyAdmin -and ($e -or (Test-ScoopNeedsAdmin $app))) {
            $adminApps += $app
        } else {
            $regularApps += $app
        }
    }

    if ($i) {
        if ($regularApps.Count) { $failed = (Invoke-SupScoop -Arguments (@('install') + $regularApps)) -or $failed }
        if ($adminApps.Count) { $failed = (Invoke-SupElevated -Action install -Apps $adminApps) -or $failed }
    }
    if ($regularApps.Count) { $failed = (Invoke-SupScoop -Arguments (@('update') + $regularApps)) -or $failed }
    if ($adminApps.Count) { $failed = (Invoke-SupElevated -Action update -Apps $adminApps) -or $failed }

    if ($failed) {
        Write-Host 'sup: failed, see the errors above.' -ForegroundColor Red
        $global:LASTEXITCODE = 1
    } else {
        $global:LASTEXITCODE = 0
    }
}

function Invoke-SupPrefetch {
    <#
    .SYNOPSIS
    Download bundle archives into Scoop's cache without installing anything.
    .DESCRIPTION
    Scoop's own libraries decide what is outdated, held, missing, and which
    dependencies are absent. Each 'scoop download -u' runs in a bounded child
    job, so the later sequential 'scoop install/update' reuses verified cache
    entries. Returns $true when anything failed, so the caller can stop before
    touching installed apps.
    #>
    param([Parameter(Mandatory)][string[]]$Apps, [switch]$Install)

    $root = (& scoop prefix scoop | Out-String).Trim()
    if (-not (Test-Path (Join-Path $root 'lib/core.ps1'))) { throw 'Cannot locate Scoop core.' }
    $resolver = Join-Path $PSScriptRoot 'sup/resolve.ps1'
    # Use the core entrypoint, not a profile function/hook or a shell-dependent shim.
    $scoop = Join-Path $root 'bin/scoop.ps1'

    $plan = @()
    $job = Start-Job -ScriptBlock {
        param($Resolver, $Root, $Apps, $Install)
        & $Resolver -ScoopRoot $Root -Apps $Apps -Install:$Install
    } -ArgumentList $resolver, $root, $Apps, ([bool]$Install)
    try {
        $plan = @(Receive-Job -Job $job -Wait -ErrorAction Stop)
        if ($job.State -ne 'Completed') { throw 'Resolver job failed.' }
    } finally {
        if ($job.State -eq 'Running') { Stop-Job -Job $job -ErrorAction SilentlyContinue }
        Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
    }

    $downloads = @($plan | Where-Object { $_ -is [pscustomobject] -and $_.Kind -eq 'Download' })
    $ready = @($plan | Where-Object { $_ -is [pscustomobject] -and $_.Kind -eq 'Ready' }).Count -gt 0
    $plan | Where-Object { $_ -isnot [pscustomobject] } | ForEach-Object { Write-Host $_ }
    if (-not $ready) {
        Write-Host 'sup: prefetch planning did not complete; not installing.' -ForegroundColor Red
        return $true
    }
    if (-not $downloads.Count) { return $false }

    $limit = [Math]::Max(1, [Math]::Min(4, $downloads.Count))
    Write-Host "prefetch: $($downloads.Count) package(s), up to $limit in parallel" -ForegroundColor Cyan

    $worker = {
        param($Scoop, $App, $Architecture)
        $global:LASTEXITCODE = 0
        $failed = $false
        # A pwsh-launched Windows PowerShell can inherit PS7's module path.
        # Load its own Utility module so Scoop gets the 5.1 Get-FileHash function.
        if ($PSVersionTable.PSVersion.Major -eq 5) {
            Import-Module "$PSHOME/Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1" -Force
        }
        try {
            $text = & $Scoop download -u -a $Architecture $App *>&1 | ForEach-Object {
                if ($_ -is [System.Management.Automation.ErrorRecord]) { $failed = $true }
                "$_"
            } | Out-String
        } catch { $text = "$_"; $failed = $true }
        [pscustomobject]@{ Text = $text.TrimEnd(); Exit = $LASTEXITCODE; Failed = $failed }
    }

    $queue = [System.Collections.Generic.Queue[object]]::new()
    $downloads | ForEach-Object { $queue.Enqueue($_) }
    $active = @()
    $failed = $false
    try {
        while ($queue.Count -or $active.Count) {
            while (-not $failed -and $queue.Count -and $active.Count -lt $limit) {
                $item = $queue.Dequeue()
                $active += Start-Job -Name $item.App -ScriptBlock $worker -ArgumentList $scoop, $item.App, $item.Architecture
            }
            if (-not $active.Count) { break }
            $finished = Wait-Job -Job $active -Any -Timeout 2
            foreach ($done in @($finished)) {
                if (-not $done) { continue }
                $result = @(Receive-Job -Job $done | Where-Object { $_ -is [pscustomobject] }) | Select-Object -First 1
                $active = @($active | Where-Object { $_.Id -ne $done.Id })
                Remove-Job -Job $done -Force -ErrorAction SilentlyContinue
                $name = $done.Name
                Write-Host "prefetch: $name" -ForegroundColor DarkCyan
                if ($result.Text) { Write-Host $result.Text }
                if (-not $result -or $done.State -ne 'Completed' -or $result.Failed -or $result.Exit -ne 0 -or $result.Text -match '(?m)^\s*ERROR ') { $failed = $true }
            }
        }
    } finally {
        $active | Stop-Job -ErrorAction SilentlyContinue
        $active | Remove-Job -Force -ErrorAction SilentlyContinue
    }

    if ($failed) {
        Write-Host 'sup: prefetch failed; Scoop cache may be incomplete.' -ForegroundColor Red
        return $true
    }
    return $false
}

function Invoke-SupScoop {
    <#
    .SYNOPSIS
    Run scoop, mirror its output unchanged, and report whether it failed.
    .DESCRIPTION
    Scoop prints through Write-Host and returns 0 for ordinary errors, so an ERROR
    line is the only reliable failure signal. Host colours are restored on re-emit.
    #>
    param([Parameter(Mandatory)][string[]]$Arguments)

    $global:LASTEXITCODE = 0
    $failed = $false
    & scoop @Arguments 6>&1 | ForEach-Object {
        $message = $_.MessageData
        $text = if ($_ -is [System.Management.Automation.InformationRecord]) { "$message" } else { "$_" }
        if ($message -is [System.Management.Automation.HostInformationMessage]) {
            Write-Host $message.Message -ForegroundColor $message.ForegroundColor -NoNewline:$message.NoNewLine
        } else {
            Write-Host $text
        }
        if ($text -match '^\s*ERROR ') { $failed = $true }
    }
    if ($LASTEXITCODE) { $failed = $true }
    return $failed
}

function Find-SupPackage {
    <#
    .SYNOPSIS
    Report every bundle that contains a package. Bare names match any bucket,
    qualified names match exactly, and an explicit wildcard broadens the match.
    #>
    param([Parameter(Mandatory)][string]$Name)

    $pattern = if ([System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($Name)) {
        $Name
    } else { [System.Management.Automation.WildcardPattern]::Escape($Name) }

    $hits = foreach ($bundle in $Global:ScoopSets.Keys) {
        foreach ($app in @($Global:ScoopSets[$bundle])) {
            $candidate = if ($Name.Contains('/')) { $app } else { ($app -split '/')[-1] }
            if ($candidate -like $pattern) {
                [pscustomobject]@{ Bundle = $bundle; App = $app }
            }
        }
    }
    $hits | Sort-Object Bundle, App
}

function Test-SupAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal $identity
    $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-ScoopNeedsAdmin {
    param([string]$App, [string]$BucketRoot)
    if (-not $BucketRoot) {
        $root = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $HOME 'scoop' }
        $BucketRoot = Join-Path $root 'buckets'
    }
    $parts = $App -split '/', 2
    if ($parts.Count -ne 2) { return $false }
    $manifest = Join-Path $BucketRoot "$($parts[0])/bucket/$($parts[1]).json"
    if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) { return $false }
    # Inspect text only. Never execute a manifest to decide whether to elevate it.
    $text = Get-Content -LiteralPath $manifest -Raw
    return ($text -match '(?i)\bis_admin\b|\bRunAs\b')
}

function Invoke-SupElevated {
    param([ValidateSet('install', 'update')][string]$Action, [string[]]$Apps)
    if (-not (Get-Command sudo -ErrorAction SilentlyContinue)) {
        throw "sudo is not available. Run this shell as administrator or use -n."
    }
    $scoopScript = (Get-Command scoop.ps1 -CommandType ExternalScript -ErrorAction Stop).Source
    $shell = (Get-Process -Id $PID).Path
    # Windows sudo cannot execute .ps1 directly. Use the same PowerShell without
    # loading the profile, and encode the command to preserve all argument boundaries.
    $quotedApps = @($Apps | ForEach-Object { "'" + $_.Replace("'", "''") + "'" }) -join ', '
    $command = "& '" + $scoopScript.Replace("'", "''") + "' '$Action' @($quotedApps); exit `$LASTEXITCODE"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    Write-Host "sudo scoop $Action $($Apps -join ' ')" -ForegroundColor Cyan
    # -OutputFormat Text keeps the child's Write-Host lines readable instead of CLIXML.
    $failed = $false
    & sudo $shell -NoLogo -NoProfile -OutputFormat Text -EncodedCommand $encoded 2>&1 | ForEach-Object {
        $text = "$_"
        Write-Host $text
        if ($text -match '^\s*ERROR ') { $failed = $true }
    }
    if ($LASTEXITCODE) { $failed = $true }
    return $failed
}

Register-ArgumentCompleter -CommandName Invoke-ScoopUP, sup -ParameterName SetName -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    if ($Global:ScoopSets) {
        $Global:ScoopSets.Keys | Where-Object { $_ -like "$wordToComplete*" } | ForEach-Object {
            [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
        }
    }
}