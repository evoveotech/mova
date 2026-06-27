# Sync Upstream Pull Requests, Discussions, Wiki & Issues - Local PowerShell Script
# Mirrors all open PRs, Discussions, Wiki and Issues from the upstream source
# (NoopApp/noop) into our repo (evoveotech/noop).
# Source preference: upstream-github first, fall back to upstream-noopfans.
# Discussions, Wiki and Issues are GitHub-only (Gitea/noop.fans has none).

$ErrorActionPreference = "Stop"

# --- Configuration ---
$UpstreamGithubRepo   = "NoopApp/noop"           # github.com owner/repo
$UpstreamNoopfansRepo = "NoopApp/noop"           # noop.fans owner/repo
$UpstreamNoopfansApi  = "https://noop.fans/api/v1"
$OriginRepo           = "evoveotech/noop"        # our fork
$BaseBranch           = "main"
$SyncDiscussions      = $true                    # set to $false to skip discussion sync
$SyncWiki             = $true                    # set to $false to skip wiki sync
$SyncIssues           = $true                    # set to $false to skip issue sync

# Write a file as UTF-8 WITHOUT BOM (Windows PowerShell 5's Set-Content -Encoding
# UTF8 adds a BOM that breaks GraphQL queries sent via `gh api graphql -F query=@file`).
function Write-FileNoBom {
    param([string]$Path, [string]$Content)
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $enc)
}

# Run a native command (git/gh/...) capturing stderr+stdout without letting
# $ErrorActionPreference=Stop turn stderr lines into terminating errors.
function Invoke-NativeCommand {
    param([Parameter(Mandatory=$true)][scriptblock]$ScriptBlock)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $ScriptBlock 2>&1
    } finally {
        $ErrorActionPreference = $prev
    }
}

function Invoke-GitCommand {
    param(
        [Parameter(Mandatory=$true)]
        [string]$Command,
        [string]$ErrorMessage = "Git command failed",
        [switch]$AllowAlreadyExists
    )
    try {
        $output = Invoke-NativeCommand { Invoke-Expression $Command }
        if ($LASTEXITCODE -ne 0 -and $output -match "error|fatal") {
            if ($AllowAlreadyExists -and $output -match "already exists") {
                return $true
            }
            Write-Host "${ErrorMessage}: $output" -ForegroundColor Red
            return $false
        }
        return $true
    } catch {
        Write-Host "${ErrorMessage}: $_" -ForegroundColor Red
        return $false
    }
}

function Get-UpstreamPrsFromGithub {
    param([string]$Repo)
    Write-Host "Listing open PRs from github.com/$Repo via gh CLI..." -ForegroundColor Cyan
    $json = Invoke-NativeCommand { gh pr list --repo $Repo --state open --json number,title,headRefName,body,url,author --limit 200 }
    if ($LASTEXITCODE -ne 0) {
        Write-Host "gh pr list failed for $Repo : $json" -ForegroundColor Red
        return $null
    }
    $prs = $json | ConvertFrom-Json
    Write-Host "Found $($prs.Count) open PR(s) on github.com/$Repo" -ForegroundColor Green
    return $prs | ForEach-Object {
        [pscustomobject]@{
            Number      = [int]$_.number
            Title       = $_.title
            HeadRefName = $_.headRefName
            Body        = $_.body
            HtmlUrl     = $_.url
            Author      = $_.author.login
            Source      = "upstream-github"
        }
    }
}

function Get-UpstreamPrsFromNoopfans {
    param([string]$Repo, [string]$ApiBase)
    Write-Host "Listing open PRs from noop.fans/$Repo via REST API..." -ForegroundColor Cyan
    try {
        $resp = Invoke-RestMethod -Uri "$ApiBase/repos/$Repo/pulls?state=open&limit=200" -TimeoutSec 20
    } catch {
        Write-Host "noop.fans API request failed: $_" -ForegroundColor Red
        return $null
    }
    if (-not $resp) {
        Write-Host "noop.fans API returned no data for $Repo" -ForegroundColor Yellow
        return $null
    }
    $prs = @($resp)
    Write-Host "Found $($prs.Count) open PR(s) on noop.fans/$Repo" -ForegroundColor Green
    return $prs | ForEach-Object {
        [pscustomobject]@{
            Number      = [int]$_.number
            Title       = $_.title
            HeadRefName = $_.head.ref
            Body        = $_.body
            HtmlUrl     = $_.html_url
            Author      = $_.user.login
            Source      = "upstream-noopfans"
        }
    }
}

function Get-ExistingOriginPr {
    param([string]$Repo, [string]$HeadBranch)
    $json = Invoke-NativeCommand { gh pr list --repo $Repo --head $HeadBranch --state all --json number,title,url --limit 5 }
    if ($LASTEXITCODE -ne 0) { return $null }
    $list = $json | ConvertFrom-Json
    if ($list -and $list.Count -gt 0) { return $list[0] }
    return $null
}

# --- Discussion helpers (GitHub GraphQL) ---

function Invoke-GhGraphql {
    param([Parameter(Mandatory=$true)][string]$Query)
    $tmp = [System.IO.Path]::GetTempFileName()
    try {
        Write-FileNoBom -Path $tmp -Content $Query
        $out = Invoke-NativeCommand { gh api graphql -F "query=@$tmp" }
        if ($LASTEXITCODE -ne 0) {
            Write-Host "GraphQL call failed: $out" -ForegroundColor Red
            return $null
        }
        return $out | ConvertFrom-Json
    } finally {
        Remove-Item $tmp -ErrorAction SilentlyContinue
    }
}

function Enable-Discussions {
    param([string]$Repo)
    Write-Host "Enabling Discussions on $Repo..." -ForegroundColor Cyan
    $out = Invoke-NativeCommand { gh api -X PATCH "repos/$Repo" -F has_discussions=true }
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Failed to enable Discussions on $Repo (need admin scope): $out" -ForegroundColor Red
        return $false
    }
    Write-Host "Discussions enabled on $Repo" -ForegroundColor Green
    return $true
}

function Get-RepoDiscussionsState {
    param([string]$Owner, [string]$Name)
    $q = @"
query {
  repository(owner: "$Owner", name: "$Name") {
    id
    hasDiscussionsEnabled
    discussionCategories(first: 20) {
      nodes { id name slug }
    }
    discussions(first: 1) { totalCount }
  }
}
"@
    $r = Invoke-GhGraphql -Query $q
    if (-not $r) { return $null }
    return $r.data.repository
}

function Get-UpstreamDiscussions {
    param([string]$Owner, [string]$Name, [int]$Limit = 100)
    Write-Host "Listing discussions from github.com/$Owner/$Name via GraphQL..." -ForegroundColor Cyan
    $q = @"
query {
  repository(owner: "$Owner", name: "$Name") {
    discussions(first: $Limit, orderBy: {field: CREATED_AT, direction: DESC}) {
      totalCount
      nodes {
        number
        title
        body
        createdAt
        url
        author { login }
        category { name slug }
      }
    }
  }
}
"@
    $r = Invoke-GhGraphql -Query $q
    if (-not $r) { return $null }
    $nodes = $r.data.repository.discussions.nodes
    Write-Host "Found $($r.data.repository.discussions.totalCount) discussion(s) on github.com/$Owner/$Name" -ForegroundColor Green
    return $nodes | ForEach-Object {
        [pscustomobject]@{
            Number       = [int]$_.number
            Title        = $_.title
            Body         = $_.body
            CategoryName = $_.category.name
            CategorySlug = $_.category.slug
            Author       = if ($_.author) { $_.author.login } else { "unknown" }
            HtmlUrl      = $_.url
            CreatedAt    = $_.createdAt
        }
    }
}

function Get-OurDiscussions {
    param([string]$Owner, [string]$Name, [int]$Limit = 100)
    $q = @"
query {
  repository(owner: "$Owner", name: "$Name") {
    discussions(first: $Limit) {
      nodes { number title }
    }
  }
}
"@
    $r = Invoke-GhGraphql -Query $q
    if (-not $r) { return @() }
    return @($r.data.repository.discussions.nodes)
}

function Create-Discussion {
    param(
        [Parameter(Mandatory=$true)][string]$RepositoryId,
        [Parameter(Mandatory=$true)][string]$CategoryId,
        [Parameter(Mandatory=$true)][string]$Title,
        [Parameter(Mandatory=$true)][string]$Body,
        [int]$MaxRetries = 3,
        [int]$RetryDelaySec = 5
    )
    # Build a full GraphQL JSON body (query + variables) and send via --input.
    # The -F "variables=@file" approach does NOT work with gh api graphql;
    # --input sends the raw JSON body correctly.
    $mutation = 'mutation($repositoryId:ID!, $categoryId:ID!, $title:String!, $body:String!) {
  createDiscussion(input: {repositoryId: $repositoryId, categoryId: $categoryId, title: $title, body: $body}) {
    discussion { number url }
  }
}'

    $bodyObj = @{
        query     = $mutation
        variables = @{
            repositoryId = $RepositoryId
            categoryId   = $CategoryId
            title        = $Title
            body         = $Body
        }
    }
    $jsonBody = $bodyObj | ConvertTo-Json -Depth 5 -Compress

    $inputFile = [System.IO.Path]::GetTempFileName()
    try {
        Write-FileNoBom -Path $inputFile -Content $jsonBody
        for ($attempt = 1; $attempt -le $MaxRetries; $attempt++) {
            $out = Invoke-NativeCommand { gh api graphql --input $inputFile }
            if ($LASTEXITCODE -eq 0) {
                $parsed = $out | ConvertFrom-Json
                if ($parsed.data.createDiscussion.discussion) {
                    return $parsed.data.createDiscussion.discussion
                }
            }
            # Check for rate limit ("was submitted too quickly")
            if ($out -match "submitted too quickly" -and $attempt -lt $MaxRetries) {
                $wait = $RetryDelaySec * $attempt
                Write-Host "  Rate limited. Waiting ${wait}s before retry ($attempt/$MaxRetries)..." -ForegroundColor Yellow
                Start-Sleep -Seconds $wait
                continue
            }
            Write-Host "createDiscussion failed: $out" -ForegroundColor Red
            return $null
        }
        return $null
    } finally {
        Remove-Item $inputFile -ErrorAction SilentlyContinue
    }
}

# --- Wiki helpers (GitHub wiki.git repos) ---

function Enable-Wiki {
    param([string]$Repo)
    Write-Host "Enabling Wiki on $Repo..." -ForegroundColor Cyan
    $out = Invoke-NativeCommand { gh api -X PATCH "repos/$Repo" -F has_wiki=true }
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Failed to enable Wiki on $Repo (need admin scope): $out" -ForegroundColor Red
        return $false
    }
    Write-Host "Wiki enabled on $Repo" -ForegroundColor Green
    return $true
}

function Get-RepoHasWiki {
    param([string]$Repo)
    $out = Invoke-NativeCommand { gh api "repos/$Repo" --jq '.has_wiki' }
    if ($LASTEXITCODE -ne 0) { return $null }
    return ($out -match 'true')
}

function Test-WikiRepoExists {
    param([string]$WikiUrl)
    # `git ls-remote` returns non-zero if the wiki repo doesn't exist yet.
    $out = Invoke-NativeCommand { git ls-remote "$WikiUrl" HEAD }
    return ($LASTEXITCODE -eq 0)
}

function Sync-Wiki {
    param(
        [Parameter(Mandatory=$true)][string]$UpstreamWikiUrl,
        [Parameter(Mandatory=$true)][string]$OriginWikiUrl
    )
    # Strategy: clone upstream wiki into a temp dir, then force-push to our wiki.
    # GitHub creates the wiki.git endpoint on first push when has_wiki=true.
    $workDir = Join-Path $env:TEMP ("noop-wiki-" + [guid]::NewGuid().ToString('N'))
    Write-Host "Cloning upstream wiki into $workDir ..." -ForegroundColor Cyan

    $cloneOk = Invoke-GitCommand "git clone --quiet `"$UpstreamWikiUrl`" `"$workDir`"" "Failed to clone upstream wiki"
    if (-not $cloneOk -or -not (Test-Path $workDir)) {
        Write-Host "Upstream wiki clone failed or is empty." -ForegroundColor Red
        if (Test-Path $workDir) { Remove-Item $workDir -Recurse -Force -ErrorAction SilentlyContinue }
        return @{ Ok = $false; Reason = "clone_failed" }
    }

    Push-Location $workDir
    try {
        # Identify the default branch of the upstream wiki (master or main).
        $wikiBranch = (Invoke-NativeCommand { git rev-parse --abbrev-ref HEAD }) | Select-Object -First 1
        if ([string]::IsNullOrWhiteSpace($wikiBranch)) { $wikiBranch = "master" }
        Write-Host "Upstream wiki default branch: $wikiBranch" -ForegroundColor Cyan

        # Configure the bot identity inside the wiki clone too.
        Invoke-GitCommand "git config user.name 'github-actions[bot]'" "Failed to set wiki git user.name"
        Invoke-GitCommand "git config user.email 'github-actions[bot]@users.noreply.github.com'" "Failed to set wiki git user.email"

        # Check whether our wiki repo already exists. If it does, fetch + reset to
        # detect no-op; otherwise force-push to create it.
        $oursExists = Test-WikiRepoExists -WikiUrl $OriginWikiUrl

        if ($oursExists) {
            Write-Host "Our wiki already exists - fetching and comparing..." -ForegroundColor Cyan
            Invoke-GitCommand "git remote add origin-wiki `"$OriginWikiUrl`"" "Failed to add origin-wiki remote" -AllowAlreadyExists
            $fetchOk = Invoke-GitCommand "git fetch --quiet origin-wiki" "Failed to fetch origin-wiki"
            if ($fetchOk) {
                $upstreamHead = (Invoke-NativeCommand { git rev-parse HEAD }) | Select-Object -First 1
                $oursHead     = (Invoke-NativeCommand { git rev-parse "origin-wiki/$wikiBranch" }) | Select-Object -First 1
                if (-not $oursHead) { $oursHead = (Invoke-NativeCommand { git rev-parse "origin-wiki/master" }) | Select-Object -First 1 }
                if (-not $oursHead) { $oursHead = (Invoke-NativeCommand { git rev-parse "origin-wiki/main" })  | Select-Object -First 1 }
                if ($upstreamHead -and $oursHead -and $upstreamHead -eq $oursHead) {
                    Write-Host "Wiki already in sync (HEAD $upstreamHead)." -ForegroundColor Green
                    return @{ Ok = $true; Reason = "in_sync"; Branch = $wikiBranch }
                }
            }
        }

        # Force-push upstream wiki content to our wiki repo. This overwrites our
        # wiki with the upstream content (intended - we mirror upstream).
        Write-Host "Force-pushing upstream wiki to $OriginWikiUrl (branch $wikiBranch)..." -ForegroundColor Yellow
        $pushOk = Invoke-GitCommand "git push --force --quiet `"$OriginWikiUrl`" ${wikiBranch}:${wikiBranch}" "Failed to push wiki to origin"
        if (-not $pushOk) {
            # Some wikis use 'master' as default; retry with master if branch wasn't master.
            if ($wikiBranch -ne "master") {
                Write-Host "Retrying push to 'master'..." -ForegroundColor Yellow
                $pushOk = Invoke-GitCommand "git push --force --quiet `"$OriginWikiUrl`" master:master" "Failed to push wiki to origin (master)"
            }
        }
        if ($pushOk) {
            Write-Host "Wiki synced to $OriginWikiUrl" -ForegroundColor Green
            return @{ Ok = $true; Reason = "pushed"; Branch = $wikiBranch }
        } else {
            return @{ Ok = $false; Reason = "push_failed"; Branch = $wikiBranch }
        }
    } finally {
        Pop-Location
        Remove-Item $workDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Sync-WikiToBranch {
    param(
        [Parameter(Mandatory=$true)][string]$UpstreamWikiUrl,
        [Parameter(Mandatory=$true)][string]$OriginRepoUrl,
        [string]$BranchName = "wiki"
    )
    # Fallback when the GitHub wiki.git endpoint is unavailable (has_wiki cannot
    # be enabled via API). Mirrors the upstream wiki content into an orphan
    # branch in our repo so it's browsable at:
    #   https://github.com/<owner>/<repo>/tree/<BranchName>
    # This is completely free - just a regular git branch with no feature flag.

    $workDir = Join-Path $env:TEMP ("noop-wiki-branch-" + [guid]::NewGuid().ToString('N'))
    Write-Host "Cloning upstream wiki into $workDir ..." -ForegroundColor Cyan

    $cloneOk = Invoke-GitCommand "git clone --quiet `"$UpstreamWikiUrl`" `"$workDir`"" "Failed to clone upstream wiki"
    if (-not $cloneOk -or -not (Test-Path $workDir)) {
        Write-Host "Upstream wiki clone failed or is empty." -ForegroundColor Red
        if (Test-Path $workDir) { Remove-Item $workDir -Recurse -Force -ErrorAction SilentlyContinue }
        return @{ Ok = $false; Reason = "clone_failed"; Branch = $BranchName }
    }

    Push-Location $workDir
    try {
        Invoke-GitCommand "git config user.name 'github-actions[bot]'" "Failed to set wiki git user.name"
        Invoke-GitCommand "git config user.email 'github-actions[bot]@users.noreply.github.com'" "Failed to set wiki git user.email"

        # Create a fresh orphan branch with only the wiki content.
        # `git checkout --orphan` keeps all working-tree files from the current
        # branch staged in the index. We just need to commit them directly.
        Invoke-GitCommand "git checkout --orphan $BranchName" "Failed to create orphan branch $BranchName"
        # Ensure all wiki files are staged (orphan checkout may leave some unstaged).
        Invoke-GitCommand "git add -A" "Failed to stage wiki files"

        # Check if there's anything to commit.
        $status = (Invoke-NativeCommand { git status --porcelain }) 2>$null
        if ([string]::IsNullOrWhiteSpace($status)) {
            Write-Host "Wiki content is empty - nothing to sync." -ForegroundColor Yellow
            return @{ Ok = $true; Reason = "empty"; Branch = $BranchName }
        }

        Invoke-GitCommand "git commit -m 'Mirror upstream wiki content [skip ci]'" "Failed to commit wiki content"

        # Check if the branch already exists on origin and compare.
        $remoteRef = (Invoke-NativeCommand { git ls-remote "$OriginRepoUrl" "refs/heads/$BranchName" }) 2>$null
        $remoteRef = ($remoteRef | Select-Object -First 1) -replace '\s.*',''
        $localHead  = (Invoke-NativeCommand { git rev-parse HEAD }) | Select-Object -First 1

        if ($remoteRef -and $localHead -and $remoteRef -eq $localHead) {
            Write-Host "Wiki branch '$BranchName' already in sync ($localHead)." -ForegroundColor Green
            return @{ Ok = $true; Reason = "in_sync"; Branch = $BranchName }
        }

        # Force-push the orphan branch to origin.
        Write-Host "Force-pushing wiki content to branch '$BranchName' on $OriginRepoUrl ..." -ForegroundColor Yellow
        $pushOk = Invoke-GitCommand "git push --force --quiet `"$OriginRepoUrl`" ${BranchName}:${BranchName}" "Failed to push wiki branch to origin"
        if ($pushOk) {
            Write-Host "Wiki content synced to branch '$BranchName'" -ForegroundColor Green
            return @{ Ok = $true; Reason = "pushed"; Branch = $BranchName }
        } else {
            return @{ Ok = $false; Reason = "push_failed"; Branch = $BranchName }
        }
    } finally {
        Pop-Location
        Remove-Item $workDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# --- Issue helpers (GitHub REST + gh CLI) ---

function Get-UpstreamIssues {
    param([string]$Repo, [int]$Limit = 500)
    Write-Host "Listing issues from github.com/$Repo via gh CLI..." -ForegroundColor Cyan
    $json = Invoke-NativeCommand { gh issue list --repo $Repo --state all --json number,title,state,labels,body,author,url,createdAt --limit $Limit }
    if ($LASTEXITCODE -ne 0) {
        Write-Host "gh issue list failed for $Repo : $json" -ForegroundColor Red
        return $null
    }
    $issues = $json | ConvertFrom-Json
    Write-Host "Found $($issues.Count) issue(s) on github.com/$Repo" -ForegroundColor Green
    return $issues | ForEach-Object {
        [pscustomobject]@{
            Number    = [int]$_.number
            Title     = $_.title
            State     = $_.state
            Labels    = @($_.labels | ForEach-Object { $_.name })
            Body      = $_.body
            Author    = if ($_.author) { $_.author.login } else { "unknown" }
            HtmlUrl   = $_.url
            CreatedAt = $_.createdAt
        }
    }
}

function Get-OurIssues {
    param([string]$Repo, [int]$Limit = 500)
    $json = Invoke-NativeCommand { gh issue list --repo $Repo --state all --json number,title --limit $Limit }
    if ($LASTEXITCODE -ne 0) { return @() }
    return @($json | ConvertFrom-Json)
}

function Get-UpstreamLabels {
    param([string]$Repo)
    $json = Invoke-NativeCommand { gh label list --repo $Repo --limit 100 --json name,color,description }
    if ($LASTEXITCODE -ne 0) { return @() }
    return @($json | ConvertFrom-Json)
}

function Get-OurLabels {
    param([string]$Repo)
    $json = Invoke-NativeCommand { gh label list --repo $Repo --limit 100 --json name }
    if ($LASTEXITCODE -ne 0) { return @() }
    return @($json | ConvertFrom-Json | ForEach-Object { $_.name })
}

function Sync-Labels {
    param([string]$UpstreamRepo, [string]$OriginRepo)
    Write-Host "Syncing labels from $UpstreamRepo to $OriginRepo..." -ForegroundColor Cyan
    $upstreamLabels = Get-UpstreamLabels -Repo $UpstreamRepo
    $ourLabels = Get-OurLabels -Repo $OriginRepo
    $ourLabelNames = @($ourLabels | ForEach-Object { $_ })
    $created = 0
    foreach ($label in $upstreamLabels) {
        if ($ourLabelNames -notcontains $label.name) {
            $desc = if ($label.description) { $label.description } else { "" }
            $out = Invoke-NativeCommand { gh label create $label.name --repo $OriginRepo --color $label.color --description $desc }
            if ($LASTEXITCODE -eq 0) {
                Write-Host "  Created label: $($label.name)" -ForegroundColor Green
                $created++
            } else {
                Write-Host "  Failed to create label '$($label.name)': $out" -ForegroundColor Red
            }
        }
    }
    Write-Host "Labels synced (created: $created, already present: $($upstreamLabels.Count - $created))" -ForegroundColor Green
}

function Create-Issue {
    param(
        [string]$Repo,
        [string]$Title,
        [string]$Body,
        [string[]]$Labels = @()
    )
    $args = @('issue', 'create', '--repo', $Repo, '--title', $Title)
    if ($Labels -and $Labels.Count -gt 0) {
        $args += @('--label', ($Labels -join ','))
    }
    $bodyFile = [System.IO.Path]::GetTempFileName()
    try {
        Write-FileNoBom -Path $bodyFile -Content $Body
        $args += @('--body-file', $bodyFile)
        $out = Invoke-NativeCommand { & gh @args }
        if ($LASTEXITCODE -eq 0) {
            return ($out | Select-Object -First 1)
        }
        Write-Host "gh issue create failed: $out" -ForegroundColor Red
        return $null
    } finally {
        Remove-Item $bodyFile -ErrorAction SilentlyContinue
    }
}

Write-Host "=== Sync Upstream Pull Requests, Discussions, Wiki & Issues ===" -ForegroundColor Cyan

# Configure Git
Write-Host "`n[1/16] Configuring Git..." -ForegroundColor Yellow
Invoke-GitCommand "git config user.name 'github-actions[bot]'" "Failed to configure git user.name"
Invoke-GitCommand "git config user.email 'github-actions[bot]@users.noreply.github.com'" "Failed to configure git user.email"

# Add upstream remotes (idempotent - ignore "already exists")
Write-Host "`n[2/16] Adding upstream remotes..." -ForegroundColor Yellow
Invoke-GitCommand "git remote add upstream-github https://github.com/$UpstreamGithubRepo.git" "Failed to add upstream-github remote" -AllowAlreadyExists
Invoke-GitCommand "git remote set-url upstream-github https://github.com/$UpstreamGithubRepo.git" "Failed to set upstream-github URL"
Invoke-GitCommand "git remote add upstream-noopfans https://noop.fans/$UpstreamNoopfansRepo.git" "Failed to add upstream-noopfans remote" -AllowAlreadyExists
Invoke-GitCommand "git remote set-url upstream-noopfans https://noop.fans/$UpstreamNoopfansRepo.git" "Failed to set upstream-noopfans URL"

# Fetch all remotes
Write-Host "`n[3/16] Fetching all remotes..." -ForegroundColor Yellow
Invoke-GitCommand "git fetch upstream-github" "Failed to fetch upstream-github"
Invoke-GitCommand "git fetch upstream-noopfans" "Failed to fetch upstream-noopfans"
Invoke-GitCommand "git fetch origin" "Failed to fetch origin"

# Make sure we're on the base branch and up to date
Write-Host "`n[4/16] Ensuring base branch '$BaseBranch' is current..." -ForegroundColor Yellow
$currentBranch = git rev-parse --abbrev-ref HEAD
if ($currentBranch -ne $BaseBranch) {
    Invoke-GitCommand "git checkout $BaseBranch" "Failed to checkout $BaseBranch"
}
# Try ff-only pull; if it fails (diverged), just fetch and warn - don't abort the whole sync.
$pullOk = Invoke-GitCommand "git pull origin $BaseBranch --ff-only" "Failed to pull origin $BaseBranch"
if (-not $pullOk) {
    Write-Host "Could not fast-forward $BaseBranch (may have local commits). Fetching only..." -ForegroundColor Yellow
    Invoke-GitCommand "git fetch origin $BaseBranch" "Failed to fetch origin $BaseBranch"
}

# Collect open PRs (github preferred, fall back to noopfans)
Write-Host "`n[5/16] Collecting open PRs from upstream..." -ForegroundColor Yellow
$prs = Get-UpstreamPrsFromGithub -Repo $UpstreamGithubRepo
if (-not $prs -or $prs.Count -eq 0) {
    Write-Host "No open PRs from upstream-github (or call failed). Trying upstream-noopfans..." -ForegroundColor Yellow
    $prs = Get-UpstreamPrsFromNoopfans -Repo $UpstreamNoopfansRepo -ApiBase $UpstreamNoopfansApi
}
if (-not $prs -or $prs.Count -eq 0) {
    Write-Host "No open PRs found on any upstream source." -ForegroundColor Green
    $prs = @()
}

# Mirror each PR into our repo
Write-Host "`n[6/16] Mirroring $($prs.Count) PR(s) into $OriginRepo..." -ForegroundColor Yellow

$created = 0
$skipped = 0
$failed  = 0

foreach ($pr in $prs) {
    Write-Host "`n--- PR #$($pr.Number): $($pr.Title) ---" -ForegroundColor Cyan

    $headBranch = $pr.HeadRefName
    if ([string]::IsNullOrWhiteSpace($headBranch) -or $headBranch -eq "main") {
        Write-Host "Skipping PR #$($pr.Number): head branch is '$headBranch' (invalid for mirroring)" -ForegroundColor Yellow
        $skipped++
        continue
    }

    # Fetch the PR head into a local branch mirroring the source branch name.
    # GitHub/Gitea both expose PR heads via refs/pull/<num>/head.
    $remoteName = if ($pr.Source -eq "upstream-github") { "upstream-github" } else { "upstream-noopfans" }
    $fetchOk = Invoke-GitCommand "git fetch $remoteName refs/pull/$($pr.Number)/head:${headBranch}" "Failed to fetch PR #$($pr.Number) head from $remoteName"
    if (-not $fetchOk) {
        # Fall back to fetching the branch ref directly
        $fetchOk = Invoke-GitCommand "git fetch $remoteName ${headBranch}:${headBranch}" "Failed to fetch branch '$headBranch' from $remoteName"
        if (-not $fetchOk) {
            $failed++
            continue
        }
    }

    # Check if a PR already exists in our repo for this branch
    $existing = Get-ExistingOriginPr -Repo $OriginRepo -HeadBranch $headBranch
    if ($existing) {
        Write-Host "PR already exists in $OriginRepo for branch '$headBranch' (#$($existing.number): $($existing.title)) - skipping" -ForegroundColor Yellow
        $skipped++
        continue
    }

    # Push the branch to origin
    $pushOk = Invoke-GitCommand "git push origin $headBranch" "Failed to push '$headBranch' to origin"
    if (-not $pushOk) {
        $failed++
        continue
    }

    # Build the mirrored PR body (preserve original body + attribution)
    $bodyLines = @()
    if (-not [string]::IsNullOrWhiteSpace($pr.Body)) {
        $bodyLines += $pr.Body
        $bodyLines += ""
        $bodyLines += "---"
    } else {
        $bodyLines += "_No description provided on the upstream PR._"
        $bodyLines += ""
        $bodyLines += "---"
    }
    $bodyLines += "> Mirrored from upstream PR #$($pr.Number) by @$($pr.Author): $($pr.HtmlUrl)"
    $bodyLines += "> Source: $($pr.Source)"
    $mirroredBody = $bodyLines -join "`n"

    $bodyFile = [System.IO.Path]::GetTempFileName()
    Write-FileNoBom -Path $bodyFile -Content $mirroredBody

    try {
        Write-Host "Creating PR in $OriginRepo from '$headBranch' -> '$BaseBranch'..." -ForegroundColor Yellow
        $createOut = Invoke-NativeCommand { gh pr create --repo $OriginRepo --head $headBranch --base $BaseBranch --title $pr.Title --body-file $bodyFile }
        if ($LASTEXITCODE -eq 0) {
            Write-Host "Created: $createOut" -ForegroundColor Green
            $created++
        } else {
            Write-Host "gh pr create failed: $createOut" -ForegroundColor Red
            $failed++
        }
    } finally {
        Remove-Item $bodyFile -ErrorAction SilentlyContinue
    }
}

$prCreated  = $created
$prSkipped  = $skipped
$prFailed   = $failed

# --- Discussion sync (GitHub only) ---
$discCreated = 0
$discSkipped = 0
$discFailed  = 0

if (-not $SyncDiscussions) {
    Write-Host "`n[7/16] Discussion sync disabled (`$SyncDiscussions = `$false). Skipping." -ForegroundColor Yellow
} else {
    Write-Host "`n[7/16] Syncing Discussions from upstream-github..." -ForegroundColor Yellow

    $originOwner, $originName = $OriginRepo -split '/'
    $upOwner,     $upName     = $UpstreamGithubRepo -split '/'

    # Ensure Discussions are enabled on our repo (needs admin token). If we can't
    # enable them, skip discussion sync gracefully.
    $ourState = Get-RepoDiscussionsState -Owner $originOwner -Name $originName
    if (-not $ourState) {
        Write-Host "Could not read repository state for $OriginRepo. Skipping discussions." -ForegroundColor Red
    } elseif (-not $ourState.hasDiscussionsEnabled) {
        Write-Host "Discussions not enabled on $OriginRepo. Attempting to enable..." -ForegroundColor Yellow
        $enabled = Enable-Discussions -Repo $OriginRepo
        if (-not $enabled) {
            Write-Host "Cannot sync discussions without the feature enabled. Skipping." -ForegroundColor Yellow
        } else {
            # Re-fetch state now that categories have been auto-created by GitHub.
            $ourState = Get-RepoDiscussionsState -Owner $originOwner -Name $originName
        }
    }

    if ($ourState -and $ourState.hasDiscussionsEnabled) {
        $ourRepoId = $ourState.id
        $ourCategories = @($ourState.discussionCategories.nodes)
        if ($ourCategories.Count -eq 0) {
            Write-Host "No discussion categories found on $OriginRepo. Skipping discussions." -ForegroundColor Yellow
        } else {
            $upstreamDiscussions = Get-UpstreamDiscussions -Owner $upOwner -Name $upName -Limit 100
            if (-not $upstreamDiscussions -or $upstreamDiscussions.Count -eq 0) {
                Write-Host "No upstream discussions to mirror." -ForegroundColor Green
            } else {
                # Build a title -> existing discussion map (case-insensitive) for dedup.
                $ourDiscussions = Get-OurDiscussions -Owner $originOwner -Name $originName -Limit 100
                $existingTitles = @{}
                foreach ($d in $ourDiscussions) {
                    if ($d.title) { $existingTitles[$d.title.ToLower()] = $true }
                }

                # Build category name -> id map for our repo.
                $catByName = @{}
                foreach ($c in $ourCategories) { $catByName[$c.name] = $c.id }

                Write-Host "`n[8/16] Mirroring $($upstreamDiscussions.Count) discussion(s) into $OriginRepo..." -ForegroundColor Yellow

                foreach ($disc in $upstreamDiscussions) {
                    Write-Host "`n--- Discussion #$($disc.Number): $($disc.Title) ---" -ForegroundColor Cyan

                    $titleKey = $disc.Title.ToLower()
                    if ($existingTitles.ContainsKey($titleKey)) {
                        Write-Host "Discussion with same title already exists in $OriginRepo - skipping" -ForegroundColor Yellow
                        $discSkipped++
                        continue
                    }

                    # Match category by name; fall back to first available category.
                    $categoryId = $null
                    if ($catByName.ContainsKey($disc.CategoryName)) {
                        $categoryId = $catByName[$disc.CategoryName]
                    } else {
                        $categoryId = $ourCategories[0].id
                        Write-Host "Category '$($disc.CategoryName)' not found on our repo; using '$($ourCategories[0].name)'." -ForegroundColor Yellow
                    }

                    # Build mirrored body: original body + attribution footer.
                    $bodyLines = @()
                    if (-not [string]::IsNullOrWhiteSpace($disc.Body)) {
                        $bodyLines += $disc.Body
                        $bodyLines += ""
                        $bodyLines += "---"
                    } else {
                        $bodyLines += "_No body provided on the upstream discussion._"
                        $bodyLines += ""
                        $bodyLines += "---"
                    }
                    $bodyLines += "> Mirrored from upstream discussion #$($disc.Number) by @$($disc.Author): $($disc.HtmlUrl)"
                    $bodyLines += "> Original category: $($disc.CategoryName)"
                    $mirroredBody = $bodyLines -join "`n"

                    $created2 = Create-Discussion -RepositoryId $ourRepoId -CategoryId $categoryId -Title $disc.Title -Body $mirroredBody
                    if ($created2) {
                        Write-Host "Created: $($created2.url)" -ForegroundColor Green
                        $discCreated++
                        $existingTitles[$titleKey] = $true
                    } else {
                        Write-Host "Failed to create discussion for #$($disc.Number)" -ForegroundColor Red
                        $discFailed++
                    }
                    # Throttle to avoid GitHub's "was submitted too quickly" rate limit.
                    Start-Sleep -Seconds 3
                }
            }
        }
    }
}

# --- Wiki sync (GitHub only) ---
$wikiOk       = $false
$wikiReason   = "skipped"
$wikiBranch   = ""

if (-not $SyncWiki) {
    Write-Host "`n[9/16] Wiki sync disabled (`$SyncWiki = `$false). Skipping." -ForegroundColor Yellow
} else {
    Write-Host "`n[9/16] Syncing Wiki from upstream-github..." -ForegroundColor Yellow

    $upstreamWikiUrl = "https://github.com/$UpstreamGithubRepo.wiki.git"
    $originWikiUrl   = "https://github.com/$OriginRepo.wiki.git"
    $originRepoUrl   = "https://github.com/$OriginRepo.git"
    $wikiBranchName  = "wiki"

    # Try the native wiki.git endpoint first. The GitHub REST API often silently
    # refuses to set has_wiki=true (known quirk). If wiki.git is unreachable,
    # fall back to mirroring the wiki content into an orphan branch.
    $hasWiki = Get-RepoHasWiki -Repo $OriginRepo
    $wikiGitExists = Test-WikiRepoExists -WikiUrl $originWikiUrl

    if (-not $hasWiki -and -not $wikiGitExists) {
        Write-Host "Wiki not enabled on $OriginRepo. Attempting to enable via API..." -ForegroundColor Yellow
        $enabled = Enable-Wiki -Repo $OriginRepo
        $hasWiki = Get-RepoHasWiki -Repo $OriginRepo
        $wikiGitExists = Test-WikiRepoExists -WikiUrl $originWikiUrl
    }

    if ($hasWiki -and $wikiGitExists) {
        # Native wiki.git sync.
        Write-Host "`n[10/16] Mirroring upstream wiki into $OriginRepo (native wiki.git)..." -ForegroundColor Yellow
        $result = Sync-Wiki -UpstreamWikiUrl $upstreamWikiUrl -OriginWikiUrl $originWikiUrl
        $wikiOk     = [bool]$result.Ok
        $wikiReason = $result.Reason
        $wikiBranch = $result.Branch
    } else {
        # Fallback: mirror wiki content into an orphan branch in our repo.
        Write-Host ""
        Write-Host "Native wiki.git endpoint unavailable on $OriginRepo." -ForegroundColor Yellow
        Write-Host "Falling back to orphan-branch mirror (free, no feature flag needed)." -ForegroundColor Cyan
        Write-Host "Wiki content will be browsable at: https://github.com/$OriginRepo/tree/$wikiBranchName" -ForegroundColor Cyan
        Write-Host ""
        Write-Host "`n[10/16] Mirroring upstream wiki into branch '$wikiBranchName'..." -ForegroundColor Yellow
        $result = Sync-WikiToBranch -UpstreamWikiUrl $upstreamWikiUrl -OriginRepoUrl $originRepoUrl -BranchName $wikiBranchName
        $wikiOk     = [bool]$result.Ok
        $wikiReason = $result.Reason
        $wikiBranch = $result.Branch
    }
}

# --- Issue sync (GitHub only) ---
$issueCreated = 0
$issueSkipped = 0
$issueFailed  = 0

if (-not $SyncIssues) {
    Write-Host "`n[11/16] Issue sync disabled (`$SyncIssues = `$false). Skipping." -ForegroundColor Yellow
} else {
    Write-Host "`n[11/16] Syncing Issues from upstream-github..." -ForegroundColor Yellow

    # Sync labels first so we can attach them to mirrored issues.
    Sync-Labels -UpstreamRepo $UpstreamGithubRepo -OriginRepo $OriginRepo

    $upstreamIssues = Get-UpstreamIssues -Repo $UpstreamGithubRepo -Limit 500
    if (-not $upstreamIssues -or $upstreamIssues.Count -eq 0) {
        Write-Host "No upstream issues to mirror." -ForegroundColor Green
    } else {
        # Build a title -> existing issue map (case-insensitive) for dedup.
        $ourIssues = Get-OurIssues -Repo $OriginRepo -Limit 500
        $existingTitles = @{}
        foreach ($i in $ourIssues) {
            if ($i.title) { $existingTitles[$i.title.ToLower()] = $true }
        }

        Write-Host "`n[12/16] Mirroring $($upstreamIssues.Count) issue(s) into $OriginRepo..." -ForegroundColor Yellow

        foreach ($issue in $upstreamIssues) {
            Write-Host "`n--- Issue #$($issue.Number): $($issue.Title) ---" -ForegroundColor Cyan

            $titleKey = $issue.Title.ToLower()
            if ($existingTitles.ContainsKey($titleKey)) {
                Write-Host "Issue with same title already exists in $OriginRepo - skipping" -ForegroundColor Yellow
                $issueSkipped++
                continue
            }

            # Build mirrored body: original body + attribution footer.
            $bodyLines = @()
            if (-not [string]::IsNullOrWhiteSpace($issue.Body)) {
                $bodyLines += $issue.Body
                $bodyLines += ""
                $bodyLines += "---"
            } else {
                $bodyLines += "_No description provided on the upstream issue._"
                $bodyLines += ""
                $bodyLines += "---"
            }
            $bodyLines += "> Mirrored from upstream issue #$($issue.Number) by @$($issue.Author): $($issue.HtmlUrl)"
            $bodyLines += "> Original state: $($issue.State)"
            $mirroredBody = $bodyLines -join "`n"

            # Filter labels to only those that exist in our repo.
            $ourLabelNames = Get-OurLabels -Repo $OriginRepo
            $labelsToApply = @($issue.Labels | Where-Object { $ourLabelNames -contains $_ })

            $createdUrl = Create-Issue -Repo $OriginRepo -Title $issue.Title -Body $mirroredBody -Labels $labelsToApply
            if ($createdUrl) {
                Write-Host "Created: $createdUrl" -ForegroundColor Green
                $issueCreated++
                $existingTitles[$titleKey] = $true
            } else {
                Write-Host "Failed to create issue for #$($issue.Number)" -ForegroundColor Red
                $issueFailed++
            }
            # Throttle to avoid GitHub's "was submitted too quickly" rate limit.
            Start-Sleep -Seconds 3
        }
    }
}

# --- Summaries ---
Write-Host "`n[13/16] PR Sync Summary ===" -ForegroundColor Cyan
Write-Host "PRs         -> Created: $prCreated  | Skipped: $prSkipped  | Failed: $prFailed" -ForegroundColor Cyan
if ($prCreated -gt 0) {
    Write-Host "Review the new PRs at https://github.com/$OriginRepo/pulls" -ForegroundColor Green
}

Write-Host "`n[14/16] Discussion Sync Summary ===" -ForegroundColor Cyan
if (-not $SyncDiscussions) {
    Write-Host "Discussions -> Skipped (disabled)" -ForegroundColor Yellow
} else {
    Write-Host "Discussions -> Created: $discCreated  | Skipped: $discSkipped  | Failed: $discFailed" -ForegroundColor Cyan
    if ($discCreated -gt 0) {
        Write-Host "Review the new discussions at https://github.com/$OriginRepo/discussions" -ForegroundColor Green
    }
}

Write-Host "`n[15/16] Wiki Sync Summary ===" -ForegroundColor Cyan
if (-not $SyncWiki) {
    Write-Host "Wiki        -> Skipped (disabled)" -ForegroundColor Yellow
} else {
    $wikiStatus = if ($wikiOk) { "OK ($wikiReason)" } else { "FAILED ($wikiReason)" }
    Write-Host "Wiki        -> $wikiStatus" -ForegroundColor Cyan
    if ($wikiOk) {
        if ($wikiReason -eq "pushed" -and $wikiBranch -eq "wiki") {
            # Orphan-branch fallback
            Write-Host "Review the wiki at https://github.com/$OriginRepo/tree/$wikiBranch" -ForegroundColor Green
        } else {
            # Native wiki.git
            Write-Host "Review the wiki at https://github.com/$OriginRepo/wiki" -ForegroundColor Green
        }
    }
}

Write-Host "`n[16/16] Issue Sync Summary ===" -ForegroundColor Cyan
if (-not $SyncIssues) {
    Write-Host "Issues      -> Skipped (disabled)" -ForegroundColor Yellow
} else {
    Write-Host "Issues      -> Created: $issueCreated  | Skipped: $issueSkipped  | Failed: $issueFailed" -ForegroundColor Cyan
    if ($issueCreated -gt 0) {
        Write-Host "Review the issues at https://github.com/$OriginRepo/issues" -ForegroundColor Green
    }
}

Write-Host "`n=== Sync Complete ===" -ForegroundColor Cyan
Write-Host "Target: match $OriginRepo with https://github.com/$UpstreamGithubRepo" -ForegroundColor Cyan
