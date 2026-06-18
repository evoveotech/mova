# Sync Upstream Repository - Local PowerShell Script
# This script replicates the GitHub Actions workflow for syncing upstream changes

$ErrorActionPreference = "Stop"

Write-Host "=== Sync Upstream Repository ===" -ForegroundColor Cyan

# Configure Git
Write-Host "`n[1/9] Configuring Git..." -ForegroundColor Yellow
git config user.name "github-actions[bot]"
git config user.email "github-actions[bot]@users.noreply.github.com"

# Add upstream remote
Write-Host "`n[2/9] Adding upstream remote..." -ForegroundColor Yellow
git remote add upstream https://noop.fans/NoopApp/noop.git 2>$null
git remote set-url upstream https://noop.fans/NoopApp/noop.git 2>$null

# Fetch upstream
Write-Host "`n[3/9] Fetching upstream..." -ForegroundColor Yellow
git fetch upstream

# Check if upstream has new commits
Write-Host "`n[4/11] Checking for new commits from upstream..." -ForegroundColor Yellow
$CURRENT_BRANCH = git rev-parse --abbrev-ref HEAD
$LOCAL = git rev-parse HEAD
$UPSTREAM = git rev-parse upstream/main
Write-Host "Current branch: $CURRENT_BRANCH"
Write-Host "Local HEAD: $LOCAL"
Write-Host "Upstream HEAD: $UPSTREAM"

if ($LOCAL -eq $UPSTREAM) {
    Write-Host "No new commits from upstream. Exiting." -ForegroundColor Green
    exit 0
}

Write-Host "New commits detected from upstream" -ForegroundColor Green

# Merge upstream changes
Write-Host "`n[5/9] Merging upstream/main into main..." -ForegroundColor Yellow
git merge upstream/main --allow-unrelated-histories -X theirs -m "Merge upstream changes from noop.fans/NoopApp/noop [skip ci]" 2>$null

# Resolve conflicts
Write-Host "`n[6/9] Resolving merge conflicts..." -ForegroundColor Yellow
git status --short | Select-String "^UD" | ForEach-Object {
    $file = $_.Line.Split()[1]
    git checkout --theirs $file 2>$null
}
git status --short | Select-String "^DU" | ForEach-Object {
    $file = $_.Line.Split()[1]
    git checkout --theirs $file 2>$null
}
git add -A
git commit -m "Merge upstream changes from noop.fans/NoopApp/noop [skip ci]" 2>$null

# Pull latest from origin
Write-Host "`n[7/9] Pulling latest changes from origin..." -ForegroundColor Yellow
git pull origin main --rebase -X theirs 2>$null

# Resolve rebase conflicts
Write-Host "`n[8/9] Resolving rebase conflicts..." -ForegroundColor Yellow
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

# Apply evoveo identifier changes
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

# Preserve iOS CI/CD infrastructure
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

Write-Host "`n[11/11] Sync Complete ===" -ForegroundColor Cyan
Write-Host "Changes have been applied locally. Review the changes and push when ready:" -ForegroundColor Yellow
Write-Host "  git push origin $CURRENT_BRANCH" -ForegroundColor Green
