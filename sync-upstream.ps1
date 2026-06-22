# Sync Upstream Repository - Local PowerShell Script
# This script replicates the GitHub Actions workflow for syncing upstream changes

$ErrorActionPreference = "Stop"

function Invoke-GitCommand {
    param(
        [Parameter(Mandatory=$true)]
        [string]$Command,
        [string]$ErrorMessage = "Git command failed"
    )
    try {
        $output = Invoke-Expression $Command 2>&1
        if ($LASTEXITCODE -ne 0 -and $output -match "error|fatal") {
            Write-Host "${ErrorMessage}: $output" -ForegroundColor Red
            return $false
        }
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
    for ($i = 0; $i -lt $Patterns.Count; $i++) {
        if ($Replacements[$i] -ne $null) {
            $content = $content -replace $Patterns[$i], $Replacements[$i]
        }
    }
    Set-Content $FilePath -Value $content -NoNewline
    return $true
}

Write-Host "=== Sync Upstream Repository ===" -ForegroundColor Cyan

# Configure Git
Write-Host "`n[1/11] Configuring Git..." -ForegroundColor Yellow
Invoke-GitCommand "git config user.name 'github-actions[bot]'" "Failed to configure git user.name"
Invoke-GitCommand "git config user.email 'github-actions[bot]@users.noreply.github.com'" "Failed to configure git user.email"

# Add upstream remotes
Write-Host "`n[2/11] Adding upstream remotes..." -ForegroundColor Yellow
Invoke-GitCommand "git remote add upstream-github https://github.com/NoopApp/noop.git" "Failed to add upstream-github remote"
Invoke-GitCommand "git remote set-url upstream-github https://github.com/NoopApp/noop.git" "Failed to set upstream-github URL"
Invoke-GitCommand "git remote add upstream-noopfans https://noop.fans/NoopApp/noop.git" "Failed to add upstream-noopfans remote"
Invoke-GitCommand "git remote set-url upstream-noopfans https://noop.fans/NoopApp/noop.git" "Failed to set upstream-noopfans URL"

# Fetch all remotes
Write-Host "`n[3/11] Fetching all remotes..." -ForegroundColor Yellow
Invoke-GitCommand "git fetch upstream-github" "Failed to fetch upstream-github"
Invoke-GitCommand "git fetch upstream-noopfans" "Failed to fetch upstream-noopfans"
Invoke-GitCommand "git fetch origin" "Failed to fetch origin"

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

Invoke-GitCommand "git merge $mergeBranch --allow-unrelated-histories -X theirs -m '$mergeMessage'" "Failed to merge from $source"

# Resolve conflicts
Write-Host "`n[6/11] Resolving merge conflicts..." -ForegroundColor Yellow
$conflictFiles = git status --short | Select-String "^UD|DU"
if ($conflictFiles) {
    $conflictFiles | ForEach-Object {
        $file = $_.Line.Split()[1]
        Invoke-GitCommand "git checkout --theirs '$file'" "Failed to checkout --theirs for $file"
    }
    git add -A
    Invoke-GitCommand "git commit -m '$mergeMessage'" "Failed to commit after conflict resolution"
} else {
    Write-Host "No conflicts to resolve" -ForegroundColor Green
}

# Pull latest from origin (only after upstream merge)
if ($source -eq "upstream-github" -or $source -eq "upstream-noopfans") {
    Write-Host "`n[7/11] Pulling latest changes from origin..." -ForegroundColor Yellow
    Invoke-GitCommand "git pull origin main --rebase -X theirs" "Failed to pull from origin"

    # Resolve rebase conflicts
    Write-Host "`n[8/11] Resolving rebase conflicts..." -ForegroundColor Yellow
    $rebaseConflicts = git status --short | Select-String "^UD|DU"
    if ($rebaseConflicts) {
        $rebaseConflicts | ForEach-Object {
            $file = $_.Line.Split()[1]
            Invoke-GitCommand "git checkout --theirs '$file'" "Failed to checkout --theirs for $file during rebase"
        }
        git add -A
        Invoke-GitCommand "git rebase --continue" "Failed to continue rebase"
    } else {
        Write-Host "No rebase conflicts to resolve" -ForegroundColor Green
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
        Set-Content "project.yml" -Value $content -NoNewline
        Write-Host "Updated project.yml" -ForegroundColor Green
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
        git add StrandiOSShared/WidgetSnapshot.swift project.yml Packages/NoopLocalAccess/Sources/NoopLocalAccessCore/LocalAccessCore.swift Strand/Collect/RawHistoryArchive.swift Strand/Collect/StorePaths.swift
        Invoke-GitCommand "git commit -m 'Apply evoveo identifier changes after upstream sync [skip ci]'" "Failed to commit evoveo identifier changes"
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
