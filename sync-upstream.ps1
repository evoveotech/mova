# Sync Upstream Repository - Local PowerShell Script
# This script replicates the GitHub Actions workflow for syncing upstream changes

$ErrorActionPreference = "Stop"
$env:GIT_EDITOR = "true"

function Invoke-GitCommand {
    param(
        [Parameter(Mandatory=$true)]
        [string]$Command,
        [string]$ErrorMessage = "Git command failed"
    )
    try {
        $output = Invoke-Expression $Command
        if ($LASTEXITCODE -ne 0) {
            Write-Host "${ErrorMessage}" -ForegroundColor Red
            if ($output) { Write-Host $output -ForegroundColor Red }
            return $false
        }
        if ($output) { Write-Host $output }
        return $true
    } catch {
        Write-Host "${ErrorMessage}: $_" -ForegroundColor Red
        return $false
    }
}

function Update-FileContent {
    param(
        [Parameter(Mandatory=$true)]
        [string]$FilePath,
        [Parameter(Mandatory=$true)]
        [string[]]$Patterns,
        [Parameter(Mandatory=$true)]
        [string[]]$Replacements
    )
    if (-not (Test-Path $FilePath)) {
        return $false
    }
    
    $content = Get-Content $FilePath -Raw
    $originalContent = $content
    for ($i = 0; $i -lt $Patterns.Count; $i++) {
        if ($Replacements[$i] -ne $null) {
            $content = $content -replace $Patterns[$i], $Replacements[$i]
        }
    }
    if ($content -ne $originalContent) {
        Set-Content $FilePath -Value $content -NoNewline
    }
    return $true
}

# Resolve all conflicted files by taking "theirs", then continue the in-progress
# merge or rebase. Used by both the merge and rebase conflict-resolution steps.
# Handles case-collision conflicts (e.g. upstream adds Tools/ when tools/ already
# exists) by preferring the lowercase variant — the canonical path on Windows.
function Resolve-GitConflicts {
    param(
        [string]$ContinueCommand,
        [string]$ContextLabel
    )
    $conflictFiles = git diff --name-only --diff-filter=U
    if ($conflictFiles) {
        foreach ($file in $conflictFiles) {
            $file = $file.Trim()
            if (-not $file) { continue }

            # Case-collision detection: if this file's lowercase equivalent also
            # exists in the index, we have a case duplicate (e.g. Tools/ vs tools/).
            # On Windows both paths point to the same physical file, so git can't
            # checkout --theirs without error. Resolve by removing the uppercase
            # variant from the index and keeping the lowercase (canonical) one.
            $lowerFile = $file.ToLower()
            if ($lowerFile -ne $file) {
                # This IS the uppercase variant — remove it from index, keep lowercase
                Write-Host "  Case-collision: removing uppercase '$file' (keeping '$lowerFile')" -ForegroundColor Yellow
                Invoke-GitCommand "git rm --cached '$file' 2>`$null" "Failed to remove case-duplicate $file"
                continue
            }

            # Check if an uppercase variant of this file also exists in the conflict list
            $upperVariants = $conflictFiles | Where-Object { $_ -ne $file -and $_.ToLower() -eq $lowerFile }
            if ($upperVariants) {
                # This is the lowercase (canonical) file — keep it, remove uppercase variants
                foreach ($upper in $upperVariants) {
                    $upper = $upper.Trim()
                    Write-Host "  Case-collision: removing uppercase '$upper' (keeping '$file')" -ForegroundColor Yellow
                    Invoke-GitCommand "git rm --cached '$upper' 2>`$null" "Failed to remove case-duplicate $upper"
                }
            }

            Invoke-GitCommand "git checkout --theirs '$file'" "Failed to checkout --theirs for $file ($ContextLabel)"
        }
        git add -A
        $null = Invoke-GitCommand $ContinueCommand "Failed to continue after conflict resolution ($ContextLabel)"
        return $true
    } else {
        Write-Host "No $ContextLabel conflicts to resolve" -ForegroundColor Green
        return $false
    }
}

# Detect and fix case-collision duplicates in the git index after a merge or
# rebase. On Windows (case-insensitive filesystem) git with core.ignorecase=true
# should prevent these, but upstream merges can still introduce them via rename
# detection or --allow-unrelated-histories. This is a safety net.
# Strategy: for any set of tracked paths that differ only in case, keep the
# lowercase variant (canonical) and remove the uppercase duplicates.
function Repair-CaseCollisions {
    $allFiles = git ls-files
    if (-not $allFiles) { return }

    # Group by lowercase path to find case-duplicates
    $groups = @{}
    foreach ($f in $allFiles) {
        $lower = $f.ToLower()
        if (-not $groups.ContainsKey($lower)) {
            $groups[$lower] = @()
        }
        $groups[$lower] += $f
    }

    $fixed = 0
    foreach ($lower in $groups.Keys) {
        $variants = $groups[$lower]
        if ($variants.Count -gt 1) {
            # Keep the lowercase variant, remove all others
            $toKeep = $variants | Where-Object { $_ -eq $lower } | Select-Object -First 1
            if (-not $toKeep) {
                # No exact lowercase match — keep the first one and rename it to lowercase
                $toKeep = $variants[0]
            }
            $toRemove = $variants | Where-Object { $_ -ne $toKeep }
            foreach ($remove in $toRemove) {
                Write-Host "  Fixing case-collision: removing '$remove' (keeping '$toKeep')" -ForegroundColor Yellow
                Invoke-GitCommand "git rm --cached '$remove' 2>`$null" "Failed to remove case-duplicate $remove"
                $fixed++
            }
        }
    }

    if ($fixed -gt 0) {
        git add -A
        Write-Host "  Fixed $fixed case-collision duplicate(s)" -ForegroundColor Green
        # Amend the last commit to include the fix, or create one if none exists
        $null = Invoke-GitCommand "git commit --amend --no-edit 2>`$null" "Failed to amend commit with case-collision fix"
    }
}

Write-Host "=== Sync Upstream Repository ===" -ForegroundColor Cyan

# ── Upstream source definitions ──────────────────────────────────────────────
# Each entry: name, URL, and a human-friendly label for commit messages / logs.
# To add a 4th fallback source, just append another row here — the rest of the
# script is fully data-driven and will pick it up automatically.
$upstreamSources = @(
    @{ Name = "upstream-github";   Url = "https://github.com/NoopApp/noop.git";  Label = "github.com/NoopApp/noop" }
    @{ Name = "upstream-noopfans"; Url = "https://noop.fans/NoopApp/noop.git";   Label = "noop.fans/NoopApp/noop" }
    @{ Name = "upstream-ryanbr";   Url = "https://github.com/ryanbr/noop.git";   Label = "github.com/ryanbr/noop (fallback mirror)" }
)

# Configure Git
Write-Host "`n[1/11] Configuring Git..." -ForegroundColor Yellow
$null = Invoke-GitCommand "git config user.name 'github-actions[bot]'" "Failed to configure git user.name"
$null = Invoke-GitCommand "git config user.email 'github-actions[bot]@users.noreply.github.com'" "Failed to configure git user.email"
# Enforce case-insensitive index on Windows — prevents Tools/ vs tools/ duplicates
# from being created during upstream merges. This is the correct setting for NTFS.
$null = Invoke-GitCommand "git config core.ignorecase true" "Failed to set core.ignorecase"

# Add upstream remotes (data-driven — no copy-paste per source)
Write-Host "`n[2/11] Adding upstream remotes..." -ForegroundColor Yellow
$existingRemotes = git remote
foreach ($src in $upstreamSources) {
    if ($existingRemotes -notcontains $src.Name) {
        $null = Invoke-GitCommand "git remote add $($src.Name) $($src.Url)" "Failed to add $($src.Name) remote"
    } else {
        $null = Invoke-GitCommand "git remote set-url $($src.Name) $($src.Url)" "Failed to set $($src.Name) URL"
    }
}

# Fetch all remotes — track which ones succeed so we can fall back gracefully
# if a source is taken down or unreachable.
Write-Host "`n[3/11] Fetching all remotes..." -ForegroundColor Yellow
$fetchStatus = @{}

foreach ($src in $upstreamSources) {
    if (Invoke-GitCommand "git fetch $($src.Name)" "Failed to fetch $($src.Name)") {
        $fetchStatus[$src.Name] = $true
        Write-Host "  $($src.Name) ($($src.Label)) : OK" -ForegroundColor Green
    } else {
        $fetchStatus[$src.Name] = $false
        Write-Host "  $($src.Name) ($($src.Label)) : UNREACHABLE — will skip this source" -ForegroundColor Yellow
    }
}
if (Invoke-GitCommand "git fetch origin" "Failed to fetch origin") {
    $fetchStatus["origin"] = $true
    Write-Host "  origin : OK" -ForegroundColor Green
} else {
    $fetchStatus["origin"] = $false
    Write-Host "  origin : UNREACHABLE" -ForegroundColor Yellow
}

# If every upstream is down, there is nothing to sync from — abort with a clear message.
$availableUpstreams = $upstreamSources.Name | Where-Object { $fetchStatus[$_] }
if ($availableUpstreams.Count -eq 0) {
    Write-Host ""
    Write-Host "ERROR: All $($upstreamSources.Count) upstream sources are unreachable. Cannot sync." -ForegroundColor Red
    foreach ($src in $upstreamSources) {
        Write-Host "  - $($src.Label)   ($($src.Name))" -ForegroundColor Red
    }
    Write-Host "Check your network connection, VPN, or whether all sources have been taken down." -ForegroundColor Red
    exit 1
}

if ($availableUpstreams.Count -lt $upstreamSources.Count) {
    Write-Host "WARNING: Only $($availableUpstreams.Count) of $($upstreamSources.Count) upstream sources are reachable. Continuing with the available ones." -ForegroundColor Yellow
}

# Compare commits between all available sources
Write-Host "`n[4/11] Comparing commits between local, available upstreams, and origin..." -ForegroundColor Yellow
$CURRENT_BRANCH = git rev-parse --abbrev-ref HEAD
$LOCAL = git rev-parse HEAD
if (-not $LOCAL) {
    Write-Host "ERROR: Failed to resolve local HEAD. Are you on a valid branch?" -ForegroundColor Red
    exit 1
}

# Resolve HEAD for each available upstream, skipping any that fail to rev-parse.
$upstreamHeads = @{}
foreach ($remote in $availableUpstreams) {
    $head = git rev-parse "$remote/main" 2>$null
    if ($LASTEXITCODE -eq 0 -and $head) {
        $upstreamHeads[$remote] = $head.Trim()
    } else {
        Write-Host "Warning: could not resolve $remote/main — skipping it." -ForegroundColor Yellow
        $fetchStatus[$remote] = $false
    }
}

if ($upstreamHeads.Count -eq 0) {
    Write-Host "ERROR: No upstream remote had a resolvable 'main' branch." -ForegroundColor Red
    Write-Host "The available sources may use a different default branch name." -ForegroundColor Red
    exit 1
}

$ORIGIN = $null
if ($fetchStatus["origin"]) {
    $ORIGIN = git rev-parse origin/main 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $ORIGIN) {
        Write-Host "Warning: could not resolve origin/main — origin sync will be skipped." -ForegroundColor Yellow
        $ORIGIN = $null
    }
}

Write-Host "Current branch: $CURRENT_BRANCH"
Write-Host "Local HEAD: $LOCAL"
foreach ($remote in $upstreamHeads.Keys) {
    Write-Host "$remote HEAD: $($upstreamHeads[$remote])"
}
if ($ORIGIN) { Write-Host "Origin HEAD: $ORIGIN" } else { Write-Host "Origin HEAD: (unavailable)" }

$source = "none"
$hasChanges = $false

# Determine which available upstream is newest by commit timestamp
$newerUpstream = $null
$newerUpstreamCommit = $null
$newerUpstreamDate = 0
foreach ($remote in $upstreamHeads.Keys) {
    $date = git log -1 --format=%ct $upstreamHeads[$remote] 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $date) {
        Write-Host "Warning: could not read commit timestamp for $remote — skipping it." -ForegroundColor Yellow
        continue
    }
    if ([int]$date -gt [int]$newerUpstreamDate) {
        $newerUpstreamDate = [int]$date
        $newerUpstream = $remote
        $newerUpstreamCommit = $upstreamHeads[$remote]
    }
}

if (-not $newerUpstream) {
    Write-Host "ERROR: Could not determine the newest upstream — no commit timestamps could be read." -ForegroundColor Red
    exit 1
}

Write-Host "$newerUpstream is the newest available upstream" -ForegroundColor Cyan

# Simple comparison: if upstream has different commits, pull from upstream
# If origin has different commits, pull from origin
if ($LOCAL -ne $newerUpstreamCommit) {
    $source = $newerUpstream
    $hasChanges = $true
    Write-Host "$newerUpstream has different commits than local - will sync from upstream" -ForegroundColor Green
}
elseif ($ORIGIN -and $LOCAL -ne $ORIGIN) {
    $source = "origin"
    $hasChanges = $true
    Write-Host "Origin has different commits than local - will sync from origin" -ForegroundColor Green
}
elseif (-not $ORIGIN) {
    Write-Host "Origin is unavailable and local matches the newest upstream — nothing more to sync." -ForegroundColor Yellow
}
else {
    Write-Host "All sources are in sync" -ForegroundColor Green
}

if (-not $hasChanges) {
    Write-Host "No changes detected. Exiting." -ForegroundColor Green
    exit 0
}

# Look up the merge branch and message for the chosen source from the config table.
$sourceConfig = $upstreamSources | Where-Object { $_.Name -eq $source }
$isUpstreamSource = $null -ne $sourceConfig

if ($isUpstreamSource) {
    $mergeBranch = "$source/main"
    $mergeMessage = "Merge upstream changes from $($sourceConfig.Label) [skip ci]"
} elseif ($source -eq "origin") {
    $mergeBranch = "origin/main"
    $mergeMessage = "Merge origin changes [skip ci]"
} else {
    $mergeBranch = "origin/main"
    $mergeMessage = "Merge changes [skip ci]"
}

Write-Host "`n[5/11] Merging from $source into main..." -ForegroundColor Yellow
$null = Invoke-GitCommand "git merge $mergeBranch --allow-unrelated-histories -X theirs -m '$mergeMessage'" "Failed to merge from $source"

# Resolve conflicts
Write-Host "`n[6/11] Resolving merge conflicts..." -ForegroundColor Yellow
$null = Resolve-GitConflicts "git commit -m '$mergeMessage'" "merge"

# Fix any case-collision duplicates introduced by the upstream merge
Write-Host "`n  Checking for case-collision duplicates..." -ForegroundColor Yellow
Repair-CaseCollisions

# Pull latest from origin (only after upstream merge)
if ($isUpstreamSource) {
    Write-Host "`n[7/11] Pulling latest changes from origin..." -ForegroundColor Yellow
    # Stash any uncommitted changes before rebase
    $hasStash = $false
    $dirtyFiles = git status --porcelain
    if ($dirtyFiles) {
        Write-Host "Stashing uncommitted changes before rebase..." -ForegroundColor Yellow
        $null = Invoke-GitCommand "git stash" "Failed to stash changes"
        $hasStash = $true
    }
    $null = Invoke-GitCommand "git pull origin main --rebase -X theirs" "Failed to pull from origin"

    # Resolve rebase conflicts
    Write-Host "`n[8/11] Resolving rebase conflicts..." -ForegroundColor Yellow
    $null = Resolve-GitConflicts "git rebase --continue" "rebase"

    # Fix any case-collision duplicates introduced by the rebase
    Write-Host "`n  Checking for case-collision duplicates..." -ForegroundColor Yellow
    Repair-CaseCollisions

    # Restore stashed changes
    if ($hasStash) {
        Write-Host "Restoring stashed changes..." -ForegroundColor Yellow
        $null = Invoke-GitCommand "git stash pop" "Failed to pop stash"
    }
}

# Apply evoveo identifier changes (only after upstream merge)
if ($isUpstreamSource) {
    Write-Host "`n[9/11] Applying evoveo identifier changes..." -ForegroundColor Yellow
    
    # Each entry: file path, regex patterns, replacement strings.
    # Files with special post-processing (project.yml) are handled separately below.
    $evoveoUpdates = @(
        @{ File = "StrandiOSShared/WidgetSnapshot.swift"; Patterns = @('group\.com\.noopapp\.noop'); Replacements = @('group.com.evoveo.noop') }
        @{ File = "altstore-source.json"; Patterns = @('"bundleIdentifier": "com\.noopapp\.noop"'); Replacements = @('"bundleIdentifier": "com.evoveo.noop"') }
        @{ File = "Packages/NoopLocalAccess/Sources/NoopLocalAccessCore/LocalAccessCore.swift"; Patterns = @('com\.noopapp\.noop'); Replacements = @('com.evoveo.noop') }
        @{ File = "Strand/Collect/RawHistoryArchive.swift"; Patterns = @('com\.noopapp\.noop'); Replacements = @('com.evoveo.noop') }
        @{ File = "Strand/Collect/StorePaths.swift"; Patterns = @('com\.noopapp\.noop'); Replacements = @('com.evoveo.noop') }
    )

    $filesUpdated = 0

    foreach ($upd in $evoveoUpdates) {
        if (Update-FileContent $upd.File $upd.Patterns $upd.Replacements) {
            Write-Host "Updated $($upd.File)" -ForegroundColor Green
            $filesUpdated++
        }
    }
    
    # Update project.yml — needs special post-processing beyond simple regex replace
    if (Update-FileContent "project.yml" @('group\.com\.noopapp\.noop', 'com\.noopapp\.noop', 'com\.evoveo\.noops') @('group.com.evoveo.noop', 'com.evoveo.noop', 'com.evoveo.noop')) {
        # Remove Data/AppleDemoSeeder.swift line separately
        $content = Get-Content "project.yml" -Raw
        $content = $content -replace '- "Data/AppleDemoSeeder\.swift".*', ''
        # Strip .staging from iOS-family bundle IDs (PR #27 fix — AltStore requires the production
        # bundle ID, not .staging). Leave the macOS bundle ID and APP_GROUP_ID unchanged.
        # iOS app target: identified by the "Ship every *.appiconset" comment that only the iOS target has.
        $content = $content -replace '(PRODUCT_BUNDLE_IDENTIFIER: com\.evoveo\.noop)\.staging(\r?\n        PRODUCT_NAME: "NOOP Staging"\r?\n        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon\r?\n        # Ship every)', '$1$2'
        # Widgets, watch, complications, and WKCompanion — unique patterns, safe to replace globally.
        $content = $content -replace 'com\.evoveo\.noop\.staging\.widgets', 'com.evoveo.noop.widgets'
        $content = $content -replace 'com\.evoveo\.noop\.staging\.watch', 'com.evoveo.noop.watch'
        $content = $content -replace 'WKCompanionAppBundleIdentifier: com\.evoveo\.noop\.staging', 'WKCompanionAppBundleIdentifier: com.evoveo.noop'
        Set-Content "project.yml" -Value $content -NoNewline
        Write-Host "Updated project.yml" -ForegroundColor Green
        $filesUpdated++
    }
    
    if ($filesUpdated -gt 0) {
        $evoveoFiles = @(
            "StrandiOSShared/WidgetSnapshot.swift",
            "project.yml",
            "altstore-source.json",
            "Packages/NoopLocalAccess/Sources/NoopLocalAccessCore/LocalAccessCore.swift",
            "Strand/Collect/RawHistoryArchive.swift",
            "Strand/Collect/StorePaths.swift"
        )
        $existingFiles = $evoveoFiles | Where-Object { Test-Path $_ }
        if ($existingFiles) {
            git add $existingFiles
        }
        $stagedChanges = git diff --cached --name-only
        if ($stagedChanges) {
            $null = Invoke-GitCommand "git commit -m 'Apply evoveo identifier changes after upstream sync [skip ci]'" "Failed to commit evoveo identifier changes"
        } else {
            Write-Host "No changes to commit after evoveo identifier updates" -ForegroundColor Yellow
        }
    } else {
        Write-Host "No files needed updating" -ForegroundColor Yellow
    }
}

# Preserve iOS CI/CD infrastructure (only after upstream merge)
if ($isUpstreamSource) {
    Write-Host "`n[10/11] Preserving iOS CI/CD infrastructure..." -ForegroundColor Yellow
    
    $iosFiles = @(
        ".github/workflows/ios-testflight.yml",
        "codemagic.yaml",
        "exportOptions.plist"
    )
    
    foreach ($file in $iosFiles) {
        if (Test-Path $file) {
            Write-Host "✓ $file exists, keeping it" -ForegroundColor Green
        } else {
            Write-Host "⚠ WARNING: $file missing - may need manual restoration" -ForegroundColor Yellow
        }
    }
    
    # Check for sync-upstream workflow (should be preserved)
    if (Test-Path ".github/workflows/sync-upstream.yml") {
        Write-Host "✓ sync-upstream.yml exists, keeping it" -ForegroundColor Green
    } else {
        Write-Host "⚠ WARNING: sync-upstream.yml missing" -ForegroundColor Yellow
    }
}

Write-Host "`n[11/11] Sync Complete ===" -ForegroundColor Cyan
Write-Host "Changes have been applied locally. Review the changes and push when ready:" -ForegroundColor Yellow
Write-Host "  git push origin $CURRENT_BRANCH" -ForegroundColor Green
Write-Host "`nSynced from: $source" -ForegroundColor Cyan
