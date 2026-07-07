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

Write-Host "=== Sync Upstream Repository ===" -ForegroundColor Cyan

# Configure Git
Write-Host "`n[1/11] Configuring Git..." -ForegroundColor Yellow
$null = Invoke-GitCommand "git config user.name 'github-actions[bot]'" "Failed to configure git user.name"
$null = Invoke-GitCommand "git config user.email 'github-actions[bot]@users.noreply.github.com'" "Failed to configure git user.email"

# Add upstream remotes
Write-Host "`n[2/11] Adding upstream remotes..." -ForegroundColor Yellow
$existingRemotes = git remote
if ($existingRemotes -notcontains "upstream-github") {
    $null = Invoke-GitCommand "git remote add upstream-github https://github.com/NoopApp/noop.git" "Failed to add upstream-github remote"
} else {
    $null = Invoke-GitCommand "git remote set-url upstream-github https://github.com/NoopApp/noop.git" "Failed to set upstream-github URL"
}
if ($existingRemotes -notcontains "upstream-noopfans") {
    $null = Invoke-GitCommand "git remote add upstream-noopfans https://noop.fans/NoopApp/noop.git" "Failed to add upstream-noopfans remote"
} else {
    $null = Invoke-GitCommand "git remote set-url upstream-noopfans https://noop.fans/NoopApp/noop.git" "Failed to set upstream-noopfans URL"
}

# Fetch all remotes
Write-Host "`n[3/11] Fetching all remotes..." -ForegroundColor Yellow
if (-not (Invoke-GitCommand "git fetch upstream-github" "Failed to fetch upstream-github")) {
    Write-Host "Warning: Failed to fetch upstream-github" -ForegroundColor Yellow
}
if (-not (Invoke-GitCommand "git fetch upstream-noopfans" "Failed to fetch upstream-noopfans")) {
    Write-Host "Warning: Failed to fetch upstream-noopfans" -ForegroundColor Yellow
}
if (-not (Invoke-GitCommand "git fetch origin" "Failed to fetch origin")) {
    Write-Host "Warning: Failed to fetch origin" -ForegroundColor Yellow
}

# Compare commits between all sources
Write-Host "`n[4/11] Comparing commits between local, upstream-github, upstream-noopfans, and origin..." -ForegroundColor Yellow
$CURRENT_BRANCH = git rev-parse --abbrev-ref HEAD
$LOCAL = git rev-parse HEAD
$UPSTREAM_GITHUB = git rev-parse upstream-github/main
$UPSTREAM_NOOPFANS = git rev-parse upstream-noopfans/main
$ORIGIN = git rev-parse origin/main

if (-not $LOCAL -or -not $UPSTREAM_GITHUB -or -not $UPSTREAM_NOOPFANS -or -not $ORIGIN) {
    Write-Host "Failed to get commit information" -ForegroundColor Red
    exit 1
}

Write-Host "Current branch: $CURRENT_BRANCH"
Write-Host "Local HEAD: $LOCAL"
Write-Host "Upstream GitHub HEAD: $UPSTREAM_GITHUB"
Write-Host "Upstream NoopFans HEAD: $UPSTREAM_NOOPFANS"
Write-Host "Origin HEAD: $ORIGIN"

$source = "none"
$hasChanges = $false

# Determine which upstream is newer
$upstreamGithubDate = git log -1 --format=%ct $UPSTREAM_GITHUB
$upstreamNoopfansDate = git log -1 --format=%ct $UPSTREAM_NOOPFANS

if (-not $upstreamGithubDate -or -not $upstreamNoopfansDate) {
    Write-Host "Failed to get commit timestamps" -ForegroundColor Red
    exit 1
}

if ([int]$upstreamGithubDate -gt [int]$upstreamNoopfansDate) {
    $newerUpstream = "upstream-github"
    $newerUpstreamCommit = $UPSTREAM_GITHUB
    $newerUpstreamDate = $upstreamGithubDate
    Write-Host "GitHub upstream is newer" -ForegroundColor Cyan
} else {
    $newerUpstream = "upstream-noopfans"
    $newerUpstreamCommit = $UPSTREAM_NOOPFANS
    $newerUpstreamDate = $upstreamNoopfansDate
    Write-Host "NoopFans upstream is newer" -ForegroundColor Cyan
}

# Simple comparison: if upstream has different commits, pull from upstream
# If origin has different commits, pull from origin
if ($LOCAL -ne $newerUpstreamCommit) {
    $source = $newerUpstream
    $hasChanges = $true
    Write-Host "$newerUpstream has different commits than local - will sync from upstream" -ForegroundColor Green
}
elseif ($LOCAL -ne $ORIGIN) {
    $source = "origin"
    $hasChanges = $true
    Write-Host "Origin has different commits than local - will sync from origin" -ForegroundColor Green
}
else {
    Write-Host "All sources are in sync" -ForegroundColor Green
}

if (-not $hasChanges) {
    Write-Host "No changes detected. Exiting." -ForegroundColor Green
    exit 0
}

# Merge from the source that has changes
$mergeMessage = switch ($source) {
    "upstream-github" { "Merge upstream changes from github.com/NoopApp/noop [skip ci]" }
    "upstream-noopfans" { "Merge upstream changes from noop.fans/NoopApp/noop [skip ci]" }
    "origin" { "Merge origin changes [skip ci]" }
    default { "Merge changes [skip ci]" }
}

Write-Host "`n[5/11] Merging from $source into main..." -ForegroundColor Yellow
$mergeBranch = switch ($source) {
    "upstream-github" { "upstream-github/main" }
    "upstream-noopfans" { "upstream-noopfans/main" }
    "origin" { "origin/main" }
    default { "origin/main" }
}

$null = Invoke-GitCommand "git merge $mergeBranch --allow-unrelated-histories -X theirs -m '$mergeMessage'" "Failed to merge from $source"

# Resolve conflicts
Write-Host "`n[6/11] Resolving merge conflicts..." -ForegroundColor Yellow
$conflictFiles = git diff --name-only --diff-filter=U
if ($conflictFiles) {
    foreach ($file in $conflictFiles) {
        $file = $file.Trim()
        if ($file) {
            Invoke-GitCommand "git checkout --theirs '$file'" "Failed to checkout --theirs for $file"
        }
    }
    git add -A
    $null = Invoke-GitCommand "git commit -m '$mergeMessage'" "Failed to commit after conflict resolution"
} else {
    Write-Host "No conflicts to resolve" -ForegroundColor Green
}

# Pull latest from origin (only after upstream merge)
if ($source -eq "upstream-github" -or $source -eq "upstream-noopfans") {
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
    $rebaseConflicts = git diff --name-only --diff-filter=U
    if ($rebaseConflicts) {
        foreach ($file in $rebaseConflicts) {
            $file = $file.Trim()
            if ($file) {
                Invoke-GitCommand "git checkout --theirs '$file'" "Failed to checkout --theirs for $file during rebase"
            }
        }
        git add -A
        $null = Invoke-GitCommand "git rebase --continue" "Failed to continue rebase"
    } else {
        Write-Host "No rebase conflicts to resolve" -ForegroundColor Green
    }
    # Restore stashed changes
    if ($hasStash) {
        Write-Host "Restoring stashed changes..." -ForegroundColor Yellow
        $null = Invoke-GitCommand "git stash pop" "Failed to pop stash"
    }
}

# Apply evoveo identifier changes (only after upstream merge)
if ($source -eq "upstream-github" -or $source -eq "upstream-noopfans") {
    Write-Host "`n[9/11] Applying evoveo identifier changes..." -ForegroundColor Yellow
    
    $filesUpdated = 0
    
    # Update StrandiOSShared/WidgetSnapshot.swift
    if (Update-FileContent "StrandiOSShared/WidgetSnapshot.swift" @('group\.com\.noopapp\.noop') @('group.com.evoveo.noop')) {
        Write-Host "Updated StrandiOSShared/WidgetSnapshot.swift" -ForegroundColor Green
        $filesUpdated++
    }
    
    # Update project.yml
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

    # Update altstore-source.json — the manifest must declare com.evoveo.noop (not com.noopapp.noop)
    # so AltStore accepts the ipa whose bundle ID is com.evoveo.noop.
    if (Update-FileContent "altstore-source.json" @('"bundleIdentifier": "com\.noopapp\.noop"') @('"bundleIdentifier": "com.evoveo.noop"')) {
        Write-Host "Updated altstore-source.json" -ForegroundColor Green
        $filesUpdated++
    }
    
    # Update NoopLocalAccess package
    if (Update-FileContent "Packages/NoopLocalAccess/Sources/NoopLocalAccessCore/LocalAccessCore.swift" @('com\.noopapp\.noop') @('com.evoveo.noop')) {
        Write-Host "Updated LocalAccessCore.swift" -ForegroundColor Green
        $filesUpdated++
    }
    
    # Update RawHistoryArchive
    if (Update-FileContent "Strand/Collect/RawHistoryArchive.swift" @('com\.noopapp\.noop') @('com.evoveo.noop')) {
        Write-Host "Updated RawHistoryArchive.swift" -ForegroundColor Green
        $filesUpdated++
    }
    
    # Update StorePaths
    if (Update-FileContent "Strand/Collect/StorePaths.swift" @('com\.noopapp\.noop') @('com.evoveo.noop')) {
        Write-Host "Updated StorePaths.swift" -ForegroundColor Green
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
if ($source -eq "upstream-github" -or $source -eq "upstream-noopfans") {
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
