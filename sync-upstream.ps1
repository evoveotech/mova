# Sync Upstream Repository - Local PowerShell Script
# This script replicates the GitHub Actions workflow for syncing upstream changes

$ErrorActionPreference = "Stop"

Write-Host "=== Sync Upstream Repository ===" -ForegroundColor Cyan

# Configure Git
Write-Host "`n[1/11] Configuring Git..." -ForegroundColor Yellow
git config user.name "github-actions[bot]"
git config user.email "github-actions[bot]@users.noreply.github.com"

# Add upstream remotes
Write-Host "`n[2/11] Adding upstream remotes..." -ForegroundColor Yellow
git remote add upstream-github https://github.com/NoopApp/noop.git 2>$null
git remote set-url upstream-github https://github.com/NoopApp/noop.git 2>$null
git remote add upstream-noopfans https://noop.fans/NoopApp/noop.git 2>$null
git remote set-url upstream-noopfans https://noop.fans/NoopApp/noop.git 2>$null

# Fetch all remotes
Write-Host "`n[3/11] Fetching all remotes..." -ForegroundColor Yellow
git fetch upstream-github
git fetch upstream-noopfans
git fetch origin

# Compare commits between all sources
Write-Host "`n[4/11] Comparing commits between local, upstream-github, upstream-noopfans, and origin..." -ForegroundColor Yellow
$CURRENT_BRANCH = git rev-parse --abbrev-ref HEAD
$LOCAL = git rev-parse HEAD
$UPSTREAM_GITHUB = git rev-parse upstream-github/main
$UPSTREAM_NOOPFANS = git rev-parse upstream-noopfans/main
$ORIGIN = git rev-parse origin/main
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

# Check if newer upstream is ahead of local
$mergeBase = git merge-base --is-ancestor $LOCAL $newerUpstreamCommit 2>$null; $LASTEXITCODE
if ($LASTEXITCODE -eq 0) {
    if ($LOCAL -ne $newerUpstreamCommit) {
        $source = $newerUpstream
        $hasChanges = $true
        Write-Host "$newerUpstream has new commits" -ForegroundColor Green
    } else {
        Write-Host "All sources are in sync" -ForegroundColor Green
    }
}
# Check if origin is ahead of local
else {
    $mergeBase = git merge-base --is-ancestor $LOCAL $ORIGIN 2>$null; $LASTEXITCODE
    if ($LASTEXITCODE -eq 0) {
        if ($LOCAL -ne $ORIGIN) {
            $source = "origin"
            $hasChanges = $true
            Write-Host "Origin has new commits" -ForegroundColor Green
        } else {
            Write-Host "All sources are in sync" -ForegroundColor Green
        }
    }
    else {
        # Diverged - check which is newer by commit date
        $originDate = git log -1 --format=%ct $ORIGIN
        if ([int]$newerUpstreamDate -gt [int]$originDate) {
            $source = $newerUpstream
            $hasChanges = $true
            Write-Host "Sources diverged, $newerUpstream is newer" -ForegroundColor Green
        } else {
            $source = "origin"
            $hasChanges = $true
            Write-Host "Sources diverged, origin is newer" -ForegroundColor Green
        }
    }
}

if (-not $hasChanges) {
    Write-Host "No changes detected. Exiting." -ForegroundColor Green
    exit 0
}

# Merge from the source that has changes
if ($source -eq "upstream-github") {
    Write-Host "`n[5/11] Merging upstream-github/main into main..." -ForegroundColor Yellow
    git merge upstream-github/main --allow-unrelated-histories -X theirs -m "Merge upstream changes from github.com/NoopApp/noop [skip ci]" 2>$null
} elseif ($source -eq "upstream-noopfans") {
    Write-Host "`n[5/11] Merging upstream-noopfans/main into main..." -ForegroundColor Yellow
    git merge upstream-noopfans/main --allow-unrelated-histories -X theirs -m "Merge upstream changes from noop.fans/NoopApp/noop [skip ci]" 2>$null
} elseif ($source -eq "origin") {
    Write-Host "`n[5/11] Merging origin/main into main..." -ForegroundColor Yellow
    git merge origin/main --allow-unrelated-histories -X theirs -m "Merge origin changes [skip ci]" 2>$null
}

# Resolve conflicts
Write-Host "`n[6/11] Resolving merge conflicts..." -ForegroundColor Yellow
git status --short | Select-String "^UD" | ForEach-Object {
    $file = $_.Line.Split()[1]
    git checkout --theirs $file 2>$null
}
git status --short | Select-String "^DU" | ForEach-Object {
    $file = $_.Line.Split()[1]
    git checkout --theirs $file 2>$null
}
git add -A
if ($source -eq "upstream-github") {
    git commit -m "Merge upstream changes from github.com/NoopApp/noop [skip ci]" 2>$null
} elseif ($source -eq "upstream-noopfans") {
    git commit -m "Merge upstream changes from noop.fans/NoopApp/noop [skip ci]" 2>$null
} else {
    git commit -m "Merge origin changes [skip ci]" 2>$null
}

# Pull latest from origin (only after upstream merge)
if ($source -eq "upstream-github" -or $source -eq "upstream-noopfans") {
    Write-Host "`n[7/11] Pulling latest changes from origin..." -ForegroundColor Yellow
    git pull origin main --rebase -X theirs 2>$null

    # Resolve rebase conflicts
    Write-Host "`n[8/11] Resolving rebase conflicts..." -ForegroundColor Yellow
    git status --short | Select-String "^UD" | ForEach-Object {
        $file = $_.Line.Split()[1]
        git checkout --theirs $file 2>$null
    }
    git status --short | Select-String "^DU" | ForEach-Object {
        $file = $_.Line.Split()[1]
        git checkout --theirs $file 2>$null
    }
    git add -A
    git rebase --continue 2>$null
}

# Apply evoveo identifier changes (only after upstream merge)
if ($source -eq "upstream-github" -or $source -eq "upstream-noopfans") {
    Write-Host "`n[9/11] Applying evoveo identifier changes..." -ForegroundColor Yellow

# Update StrandiOSShared/WidgetSnapshot.swift
if (Test-Path "StrandiOSShared/WidgetSnapshot.swift") {
    (Get-Content "StrandiOSShared/WidgetSnapshot.swift") -replace 'group\.com\.noopapp\.noop', 'group.com.evoveo.noop' | Set-Content "StrandiOSShared/WidgetSnapshot.swift"
    Write-Host "Updated StrandiOSShared/WidgetSnapshot.swift" -ForegroundColor Green
}

# Update project.yml
if (Test-Path "project.yml") {
    $content = Get-Content "project.yml" -Raw
    $content = $content -replace 'group\.com\.noopapp\.noop', 'group.com.evoveo.noop'
    $content = $content -replace 'com\.noopapp\.noop', 'com.evoveo.noop'
    $content = $content -replace 'com\.evoveo\.noops', 'com.evoveo.noop'
    $content = $content -replace '- "Data/AppleDemoSeeder\.swift"', ''
    Set-Content "project.yml" -Value $content -NoNewline
    Write-Host "Updated project.yml" -ForegroundColor Green
}

# Update NoopLocalAccess package
if (Test-Path "Packages/NoopLocalAccess/Sources/NoopLocalAccessCore/LocalAccessCore.swift") {
    (Get-Content "Packages/NoopLocalAccess/Sources/NoopLocalAccessCore/LocalAccessCore.swift") -replace 'com\.noopapp\.noop', 'com.evoveo.noop' | Set-Content "Packages/NoopLocalAccess/Sources/NoopLocalAccessCore/LocalAccessCore.swift"
    Write-Host "Updated LocalAccessCore.swift" -ForegroundColor Green
}

# Update RawHistoryArchive
if (Test-Path "Strand/Collect/RawHistoryArchive.swift") {
    $content = Get-Content "Strand/Collect/RawHistoryArchive.swift" -Raw
    $content = $content -replace 'com\.noopapp\.noop', 'com.evoveo.noop'
    Set-Content "Strand/Collect/RawHistoryArchive.swift" -Value $content -NoNewline
    Write-Host "Updated RawHistoryArchive.swift" -ForegroundColor Green
}

# Update StorePaths
if (Test-Path "Strand/Collect/StorePaths.swift") {
    (Get-Content "Strand/Collect/StorePaths.swift") -replace 'com\.noopapp\.noop', 'com.evoveo.noop' | Set-Content "Strand/Collect/StorePaths.swift"
    Write-Host "Updated StorePaths.swift" -ForegroundColor Green
}

    # Commit the changes
    git add StrandiOSShared/WidgetSnapshot.swift project.yml Packages/NoopLocalAccess/Sources/NoopLocalAccessCore/LocalAccessCore.swift Strand/Collect/RawHistoryArchive.swift Strand/Collect/StorePaths.swift
    git commit -m "Apply evoveo identifier changes after upstream sync [skip ci]" 2>$null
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
