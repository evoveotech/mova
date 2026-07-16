# Sync Upstream Pull Requests, Discussions, Wiki, Issues & Releases - Local PowerShell Script
# Mirrors all open PRs, Discussions, Wiki, Issues and Releases from the upstream source
# (ryanbr/noop) into our repo (evoveotech/noop).

$ErrorActionPreference = "Stop"

# --- Configuration ---
$UpstreamGithubRepo   = "ryanbr/noop"            # github.com owner/repo
$OriginRepo           = "evoveotech/noop"        # our fork
$BaseBranch           = "main"
$SyncDiscussions      = $true                    # set to $false to skip discussion sync
$SyncWiki             = $true                    # set to $false to skip wiki sync
$SyncIssues           = $true                    # set to $false to skip issue sync
$SyncReleases         = $true                    # set to $false to skip release sync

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
    Write-Host "Listing PRs (all states) from github.com/$Repo via gh CLI..." -ForegroundColor Cyan
    $json = Invoke-NativeCommand { gh pr list --repo $Repo --state all --json number,title,state,headRefName,body,url,author --limit 200 }
    if ($LASTEXITCODE -ne 0) {
        Write-Host "gh pr list failed for $Repo : $json" -ForegroundColor Red
        return $null
    }
    $prs = $json | ConvertFrom-Json
    $openCount = ($prs | Where-Object { $_.state -eq "OPEN" }).Count
    $closedCount = ($prs | Where-Object { $_.state -ne "OPEN" }).Count
    Write-Host "Found $($prs.Count) PR(s) on github.com/$Repo (open: $openCount, closed/merged: $closedCount)" -ForegroundColor Green
    return $prs | ForEach-Object {
        [pscustomobject]@{
            Number      = [int]$_.number
            Title       = $_.title
            State       = $_.state
            HeadRefName = $_.headRefName
            Body        = $_.body
            HtmlUrl     = $_.url
            Author      = $_.author.login
            Source      = "upstream-ryanbr"
        }
    }
}

function Get-ExistingOriginPr {
    param([string]$Repo, [string]$HeadBranch)
    $json = Invoke-NativeCommand { gh pr list --repo $Repo --head $HeadBranch --state all --json number,title,state,url --limit 5 }
    if ($LASTEXITCODE -ne 0) { return $null }
    $list = $json | ConvertFrom-Json
    if ($list -and $list.Count -gt 0) { return $list[0] }
    return $null
}

function Sync-PrState {
    param([string]$Repo, [int]$PrNumber, [string]$UpstreamState, [string]$OurState)
    if ($UpstreamState -eq $OurState) { return $false }
    if ($UpstreamState -eq "CLOSED" -and $OurState -eq "OPEN") {
        Write-Host "  Closing PR #$PrNumber (upstream is closed)" -ForegroundColor Yellow
        $out = Invoke-NativeCommand { gh pr close $PrNumber --repo $Repo }
        if ($LASTEXITCODE -eq 0) { return $true }
        Write-Host "  Failed to close PR #$PrNumber : $out" -ForegroundColor Red
    } elseif ($UpstreamState -eq "OPEN" -and $OurState -eq "CLOSED") {
        Write-Host "  Reopening PR #$PrNumber (upstream is open)" -ForegroundColor Yellow
        $out = Invoke-NativeCommand { gh pr reopen $PrNumber --repo $Repo }
        if ($LASTEXITCODE -eq 0) { return $true }
        Write-Host "  Failed to reopen PR #$PrNumber : $out" -ForegroundColor Red
    }
    return $false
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
        isAnswered
        closed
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
            IsAnswered   = [bool]$_.isAnswered
            Closed       = [bool]$_.closed
        }
    }
}

function Get-OurDiscussions {
    param([string]$Owner, [string]$Name, [int]$Limit = 100)
    $q = @"
query {
  repository(owner: "$Owner", name: "$Name") {
    discussions(first: $Limit) {
      nodes { number title isAnswered closed }
    }
  }
}
"@
    $r = Invoke-GhGraphql -Query $q
    if (-not $r) { return @() }
    return @($r.data.repository.discussions.nodes)
}

function Sync-DiscussionState {
    param([string]$Owner, [string]$Name, [int]$Number, [bool]$UpstreamClosed, [bool]$UpstreamAnswered, [bool]$OurClosed, [bool]$OurAnswered)
    $changed = $false
    # Sync closed state via GraphQL mutation
    if ($UpstreamClosed -ne $OurClosed) {
        if ($UpstreamClosed) {
            Write-Host "  Closing discussion #$Number (upstream is closed)" -ForegroundColor Yellow
            $mut = @"
mutation {
  closeDiscussion(input: {discussionId: "$((Get-DiscussionNodeId -Owner $Owner -Name $Name -Number $Number))"}) {
    discussion { number closed }
  }
}
"@
            $r = Invoke-GhGraphql -Query $mut
            if ($r) { $changed = $true } else { Write-Host "  Failed to close discussion #$Number" -ForegroundColor Red }
        } else {
            Write-Host "  Reopening discussion #$Number (upstream is open)" -ForegroundColor Yellow
            $mut = @"
mutation {
  reopenDiscussion(input: {discussionId: "$((Get-DiscussionNodeId -Owner $Owner -Name $Name -Number $Number))"}) {
    discussion { number closed }
  }
}
"@
            $r = Invoke-GhGraphql -Query $mut
            if ($r) { $changed = $true } else { Write-Host "  Failed to reopen discussion #$Number" -ForegroundColor Red }
        }
    }
    # Sync answered state (mark as answer / unmark) - only if upstream is answered and ours is not
    if ($UpstreamAnswered -and -not $OurAnswered) {
        Write-Host "  Marking discussion #$Number as answered (upstream is answered)" -ForegroundColor Yellow
        # We can't easily mark a discussion as answered without a comment ID; just log it
        Write-Host "  Note: marking answered requires a chosen comment - skipping answered-state sync" -ForegroundColor DarkYellow
    }
    return $changed
}

function Get-DiscussionNodeId {
    param([string]$Owner, [string]$Name, [int]$Number)
    $q = @"
query {
  repository(owner: "$Owner", name: "$Name") {
    discussion(number: $Number) { id }
  }
}
"@
    $r = Invoke-GhGraphql -Query $q
    if ($r -and $r.data.repository.discussion) { return $r.data.repository.discussion.id }
    return $null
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
    $tmpBase = if ($env:TEMP) { $env:TEMP } elseif ($env:TMPDIR) { $env:TMPDIR } else { '/tmp' }
    $workDir = Join-Path $tmpBase ("noop-wiki-" + [guid]::NewGuid().ToString('N'))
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

    $tmpBase = if ($env:TEMP) { $env:TEMP } elseif ($env:TMPDIR) { $env:TMPDIR } else { '/tmp' }
    $workDir = Join-Path $tmpBase ("noop-wiki-branch-" + [guid]::NewGuid().ToString('N'))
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
    param([string]$Repo, [int]$Limit = 2000)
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
    param([string]$Repo, [int]$Limit = 2000)
    $json = Invoke-NativeCommand { gh issue list --repo $Repo --state all --json number,title,state --limit $Limit }
    if ($LASTEXITCODE -ne 0) { return @() }
    return @($json | ConvertFrom-Json)
}

function Sync-IssueState {
    param([string]$Repo, [int]$IssueNumber, [string]$UpstreamState, [string]$OurState)
    if ($UpstreamState -eq $OurState) { return $false }
    if ($UpstreamState -eq "CLOSED" -and $OurState -eq "OPEN") {
        Write-Host "  Closing issue #$IssueNumber (upstream is closed)" -ForegroundColor Yellow
        $out = Invoke-NativeCommand { gh issue close $IssueNumber --repo $Repo }
        if ($LASTEXITCODE -eq 0) { return $true }
        Write-Host "  Failed to close issue #$IssueNumber : $out" -ForegroundColor Red
    } elseif ($UpstreamState -eq "OPEN" -and $OurState -eq "CLOSED") {
        Write-Host "  Reopening issue #$IssueNumber (upstream is open)" -ForegroundColor Yellow
        $out = Invoke-NativeCommand { gh issue reopen $IssueNumber --repo $Repo }
        if ($LASTEXITCODE -eq 0) { return $true }
        Write-Host "  Failed to reopen issue #$IssueNumber : $out" -ForegroundColor Red
    }
    return $false
}

function Remove-OldClosedMirroredIssues {
    param([string]$Repo, [int]$Limit = 2000)
    # If we hit the list limit, delete oldest closed mirrored issues to make room.
    $json = Invoke-NativeCommand { gh issue list --repo $Repo --state closed --search "Mirrored from upstream issue" --json number,createdAt --limit $Limit }
    if ($LASTEXITCODE -ne 0 -or -not $json) { return 0 }
    $closedMirrored = @($json | ConvertFrom-Json)
    if ($closedMirrored.Count -lt $Limit) { return 0 }

    # Sort by createdAt ascending (oldest first) and delete the excess.
    $toDelete = $closedMirrored | Sort-Object createdAt | Select-Object -First ($closedMirrored.Count - $Limit + 100)
    $deleted = 0
    foreach ($issue in $toDelete) {
        Write-Host "  Deleting old closed mirrored issue #$($issue.number)" -ForegroundColor DarkGray
        $out = Invoke-NativeCommand { gh issue delete $issue.number --repo $Repo --yes }
        if ($LASTEXITCODE -eq 0) { $deleted++ } else { Write-Host "  Failed to delete: $out" -ForegroundColor Red }
        Start-Sleep -Seconds 2
    }
    return $deleted
}

function Remove-OldClosedMirroredPrs {
    param([string]$Repo, [int]$Limit = 500)
    # If we hit the list limit, delete oldest closed mirrored PRs to make room.
    $json = Invoke-NativeCommand { gh pr list --repo $Repo --state closed --search "Mirrored from upstream PR" --json number,createdAt --limit $Limit }
    if ($LASTEXITCODE -ne 0 -or -not $json) { return 0 }
    $closedMirrored = @($json | ConvertFrom-Json)
    if ($closedMirrored.Count -lt $Limit) { return 0 }

    # Sort by createdAt ascending (oldest first) and delete the excess.
    $toDelete = $closedMirrored | Sort-Object createdAt | Select-Object -First ($closedMirrored.Count - $Limit + 50)
    $deleted = 0
    foreach ($pr in $toDelete) {
        Write-Host "  Deleting old closed mirrored PR #$($pr.number)" -ForegroundColor DarkGray
        $out = Invoke-NativeCommand { gh pr delete $pr.number --repo $Repo --yes }
        if ($LASTEXITCODE -eq 0) { $deleted++ } else { Write-Host "  Failed to delete: $out" -ForegroundColor Red }
        Start-Sleep -Seconds 2
    }
    return $deleted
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
        [string[]]$Labels = @(),
        [int]$MaxRetries = 5,
        [int]$RetryDelaySec = 30
    )
    # Use & gh with array splatting for cross-platform compatibility.
    # This avoids cmd /c (Windows-only) and handles titles with embedded quotes.
    $bodyFile = [System.IO.Path]::GetTempFileName()
    try {
        Write-FileNoBom -Path $bodyFile -Content $Body

        $issueArgs = @('issue','create','--repo',$Repo,'--title',$Title,'--body-file',$bodyFile)
        if ($Labels -and $Labels.Count -gt 0) {
            $issueArgs += @('--label',($Labels -join ','))
        }

        for ($attempt = 1; $attempt -le $MaxRetries; $attempt++) {
            $prev = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
                $out = & gh @issueArgs 2>&1
            } finally {
                $ErrorActionPreference = $prev
            }
            $code = $LASTEXITCODE

            if ($code -eq 0 -and $out) {
                $url = ($out | Where-Object { $_ -match 'https://' } | Select-Object -First 1)
                if ($url) { return $url.Trim() }
                if ($out -match 'evoveotech/noop/issues/\d+') { return ($out | Select-Object -First 1).Trim() }
                Start-Sleep -Seconds 1
                $latest = Invoke-NativeCommand { gh issue list --repo $Repo --state all --json number,title,url --limit 1 }
                if ($LASTEXITCODE -eq 0) {
                    $latestIssue = ($latest | ConvertFrom-Json | Select-Object -First 1)
                    if ($latestIssue -and $latestIssue.title -eq $Title) {
                        return $latestIssue.url
                    }
                }
                return "created (URL not captured)"
            }

            $allOut = "$out"
            if (($allOut -match "submitted too quickly" -or $allOut -match "secondary rate limit" -or $allOut -match "temporarily blocked") -and $attempt -lt $MaxRetries) {
                $wait = $RetryDelaySec * $attempt
                Write-Host "  Rate limited. Waiting ${wait}s before retry ($attempt/$MaxRetries)..." -ForegroundColor Yellow
                Start-Sleep -Seconds $wait
                continue
            }
            if ($code -ne 0) {
                Write-Host "gh issue create failed (exit $code): $allOut" -ForegroundColor Red
                return $null
            }
            if ($attempt -lt $MaxRetries) {
                $wait = $RetryDelaySec * $attempt
                Write-Host "  No output (possible silent rate limit). Waiting ${wait}s before retry ($attempt/$MaxRetries)..." -ForegroundColor Yellow
                Start-Sleep -Seconds $wait
                continue
            }
            return "created (URL not captured)"
        }
        return $null
    } finally {
        Remove-Item $bodyFile -ErrorAction SilentlyContinue
    }
}

# --- Release helpers (GitHub REST + gh CLI) ---

function Get-UpstreamReleases {
    param([string]$Repo, [int]$Limit = 500)
    Write-Host "Listing releases from github.com/$Repo via gh CLI..." -ForegroundColor Cyan
    # `gh release list --json` only supports: createdAt, isDraft, isLatest,
    # isPrerelease, name, publishedAt, tagName. Body and assets must be fetched
    # per-release via `gh release view`.
    $json = Invoke-NativeCommand { gh release list --repo $Repo --limit $Limit --json tagName,name,isDraft,isPrerelease,publishedAt }
    if ($LASTEXITCODE -ne 0) {
        Write-Host "gh release list failed for $Repo : $json" -ForegroundColor Red
        return $null
    }
    $releases = $json | ConvertFrom-Json
    Write-Host "Found $($releases.Count) release(s) on github.com/$Repo" -ForegroundColor Green
    Write-Host "Fetching release details (body + assets) for each release..." -ForegroundColor Cyan

    $result = @()
    foreach ($rel in $releases) {
        $tag = $rel.tagName
        $viewJson = Invoke-NativeCommand { gh release view $tag --repo $Repo --json tagName,name,body,isDraft,isPrerelease,url,assets }
        if ($LASTEXITCODE -ne 0) {
            Write-Host "  WARN: Failed to fetch details for $tag - using minimal data" -ForegroundColor Yellow
            $result += [pscustomobject]@{
                TagName      = $rel.tagName
                Name         = $rel.name
                Body         = ""
                IsDraft      = [bool]$rel.isDraft
                IsPrerelease = [bool]$rel.isPrerelease
                HtmlUrl      = "https://github.com/$Repo/releases/tag/$tag"
                Assets       = @()
                CreatedAt    = $rel.publishedAt
            }
            continue
        }
        $view = $viewJson | ConvertFrom-Json
        $result += [pscustomobject]@{
            TagName      = $view.tagName
            Name         = $view.name
            Body         = $view.body
            IsDraft      = [bool]$view.isDraft
            IsPrerelease = [bool]$view.isPrerelease
            HtmlUrl      = $view.url
            Assets       = @($view.assets)
            CreatedAt    = $rel.publishedAt
        }
    }
    return $result
}

function Get-OurReleases {
    param([string]$Repo, [int]$Limit = 500)
    $json = Invoke-NativeCommand { gh release list --repo $Repo --limit $Limit --json tagName,isDraft,isPrerelease }
    if ($LASTEXITCODE -ne 0) { return @() }
    return @($json | ConvertFrom-Json)
}

function Sync-ReleaseState {
    param([string]$Repo, [string]$Tag, [bool]$UpstreamIsDraft, [bool]$UpstreamIsPrerelease, [bool]$OurIsDraft, [bool]$OurIsPrerelease)
    $changed = $false
    if ($UpstreamIsDraft -ne $OurIsDraft) {
        Write-Host "  Toggling draft state for release $Tag (upstream draft=$UpstreamIsDraft, ours=$OurIsDraft)" -ForegroundColor Yellow
        if ($UpstreamIsDraft) {
            $out = Invoke-NativeCommand { gh release edit $Tag --repo $Repo --draft }
        } else {
            $out = Invoke-NativeCommand { gh release edit $Tag --repo $Repo --draft=false }
        }
        if ($LASTEXITCODE -eq 0) { $changed = $true } else { Write-Host "  Failed to update draft state: $out" -ForegroundColor Red }
    }
    if ($UpstreamIsPrerelease -ne $OurIsPrerelease) {
        Write-Host "  Toggling prerelease state for release $Tag (upstream pre=$UpstreamIsPrerelease, ours=$OurIsPrerelease)" -ForegroundColor Yellow
        if ($UpstreamIsPrerelease) {
            $out = Invoke-NativeCommand { gh release edit $Tag --repo $Repo --prerelease }
        } else {
            $out = Invoke-NativeCommand { gh release edit $Tag --repo $Repo --prerelease=false }
        }
        if ($LASTEXITCODE -eq 0) { $changed = $true } else { Write-Host "  Failed to update prerelease state: $out" -ForegroundColor Red }
    }
    return $changed
}

function Test-TagExists {
    param([string]$Repo, [string]$Tag)
    # Check if a tag exists in the remote repo via git ls-remote.
    $out = Invoke-NativeCommand { git ls-remote --tags "https://github.com/$Repo.git" "refs/tags/$Tag" }
    return ($LASTEXITCODE -eq 0 -and $out -and $out.Trim().Length -gt 0)
}

function Push-TagToOrigin {
    param([string]$Tag)
    # Push a single tag to origin. The tag must already exist locally
    # (fetched from upstream-ryanbr in the earlier fetch step).
    $pushOk = Invoke-GitCommand "git push --quiet origin $Tag" "Failed to push tag $Tag to origin"
    return $pushOk
}

function Download-ReleaseAssets {
    param(
        [string]$Repo,
        [string]$Tag,
        [string]$DestDir
    )
    # Download all assets for a release into DestDir. Returns list of downloaded files.
    if (-not (Test-Path $DestDir)) { New-Item -ItemType Directory -Path $DestDir -Force | Out-Null }
    $out = Invoke-NativeCommand { gh release download $Tag --repo $Repo --dir $DestDir --clobber }
    if ($LASTEXITCODE -ne 0) {
        Write-Host "  gh release download failed: $out" -ForegroundColor Red
        return $null
    }
    $files = Get-ChildItem -Path $DestDir -File | Select-Object -ExpandProperty FullName
    return $files
}

function Create-Release {
    param(
        [string]$Repo,
        [string]$Tag,
        [string]$Name,
        [string]$Body,
        [bool]$IsDraft = $false,
        [bool]$IsPrerelease = $false,
        [string[]]$AssetFiles = @(),
        [int]$MaxRetries = 3,
        [int]$RetryDelaySec = 15
    )
    # Create a GitHub release with the given tag, name, body and assets.
    # Uses & gh with array splatting for cross-platform compatibility.
    $notesFile = [System.IO.Path]::GetTempFileName()
    try {
        Write-FileNoBom -Path $notesFile -Content $Body

        for ($attempt = 1; $attempt -le $MaxRetries; $attempt++) {
            $releaseArgs = @('release','create',$Tag,'--repo',$Repo,'--title',$Name,'--notes-file',$notesFile)
            if ($IsDraft) { $releaseArgs += '--draft' }
            if ($IsPrerelease) { $releaseArgs += '--prerelease' }

            $prev = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
                $out = & gh @releaseArgs 2>&1
            } finally {
                $ErrorActionPreference = $prev
            }
            $code = $LASTEXITCODE

            if ($code -eq 0 -and $out) {
                $url = ($out | Where-Object { $_ -match 'https://' } | Select-Object -First 1)
                $releaseUrl = if ($url) { $url.Trim() } else { "created (URL not captured)" }

                # Upload assets if any.
                if ($AssetFiles -and $AssetFiles.Count -gt 0) {
                    Write-Host "  Uploading $($AssetFiles.Count) asset(s)..." -ForegroundColor Cyan
                    foreach ($assetFile in $AssetFiles) {
                        $assetName = Split-Path $assetFile -Leaf
                        $uploadArgs = @('release','upload',$Tag,'--repo',$Repo,'--clobber',$assetFile)
                        $prev2 = $ErrorActionPreference
                        $ErrorActionPreference = 'Continue'
                        try {
                            $uploadOut = & gh @uploadArgs 2>&1
                        } finally {
                            $ErrorActionPreference = $prev2
                        }
                        if ($LASTEXITCODE -ne 0) {
                            Write-Host "  Failed to upload asset $assetName : $uploadOut" -ForegroundColor Red
                        } else {
                            Write-Host "  Uploaded: $assetName" -ForegroundColor Green
                        }
                    }
                }
                return $releaseUrl
            }

            # Check for rate limits or "already exists"
            $allOut = "$out"
            if ($allOut -match "already exists" -or $allOut -match "already a release") {
                Write-Host "  Release $Tag already exists - skipping creation" -ForegroundColor Yellow
                return "already_exists"
            }
            if (($allOut -match "submitted too quickly" -or $allOut -match "secondary rate limit" -or $allOut -match "temporarily blocked") -and $attempt -lt $MaxRetries) {
                $wait = $RetryDelaySec * $attempt
                Write-Host "  Rate limited. Waiting ${wait}s before retry ($attempt/$MaxRetries)..." -ForegroundColor Yellow
                Start-Sleep -Seconds $wait
                continue
            }
            if ($code -ne 0) {
                Write-Host "  gh release create failed (exit $code): $allOut" -ForegroundColor Red
                if ($attempt -lt $MaxRetries) {
                    Start-Sleep -Seconds $RetryDelaySec
                    continue
                }
                return $null
            }
            # Exit 0 but no output - retry
            if ($attempt -lt $MaxRetries) {
                Start-Sleep -Seconds $RetryDelaySec
                continue
            }
            return "created (URL not captured)"
        }
        return $null
    } finally {
        Remove-Item $notesFile -ErrorAction SilentlyContinue
    }
}

Write-Host "=== Sync Upstream Pull Requests, Discussions, Wiki, Issues & Releases ===" -ForegroundColor Cyan

# Configure Git
Write-Host "`n[1/20] Configuring Git..." -ForegroundColor Yellow
Invoke-GitCommand "git config user.name 'github-actions[bot]'" "Failed to configure git user.name"
Invoke-GitCommand "git config user.email 'github-actions[bot]@users.noreply.github.com'" "Failed to configure git user.email"

# Add upstream remote (idempotent - ignore "already exists")
Write-Host "`n[2/20] Adding upstream remote..." -ForegroundColor Yellow
Invoke-GitCommand "git remote add upstream-ryanbr https://github.com/$UpstreamGithubRepo.git" "Failed to add upstream-ryanbr remote" -AllowAlreadyExists
Invoke-GitCommand "git remote set-url upstream-ryanbr https://github.com/$UpstreamGithubRepo.git" "Failed to set upstream-ryanbr URL"

# Fetch all remotes
Write-Host "`n[3/20] Fetching all remotes..." -ForegroundColor Yellow
Invoke-GitCommand "git fetch upstream-ryanbr" "Failed to fetch upstream-ryanbr"
Invoke-GitCommand "git fetch origin" "Failed to fetch origin"

# Make sure we're on the base branch and up to date
Write-Host "`n[4/20] Ensuring base branch '$BaseBranch' is current..." -ForegroundColor Yellow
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

# Collect PRs from upstream
Write-Host "`n[5/20] Collecting PRs (all states) from upstream..." -ForegroundColor Yellow
$prs = Get-UpstreamPrsFromGithub -Repo $UpstreamGithubRepo
if (-not $prs -or $prs.Count -eq 0) {
    Write-Host "No PRs found from upstream." -ForegroundColor Green
    $prs = @()
}

# Mirror each PR into our repo
Write-Host "`n[6/20] Mirroring $($prs.Count) PR(s) into $OriginRepo..." -ForegroundColor Yellow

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
    # GitHub exposes PR heads via refs/pull/<num>/head.
    $remoteName = "upstream-ryanbr"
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
        Write-Host "PR already exists in $OriginRepo for branch '$headBranch' (#$($existing.number): $($existing.title))" -ForegroundColor Yellow
        # Sync state (open/closed) to match upstream exactly
        $upState = if ($pr.State) { $pr.State.ToUpper() } else { "OPEN" }
        $ourState = if ($existing.state) { $existing.state.ToUpper() } else { "OPEN" }
        $null = Sync-PrState -Repo $OriginRepo -PrNumber ([int]$existing.number) -UpstreamState $upState -OurState $ourState
        $skipped++
        continue
    }

    # Only create NEW PRs for upstream PRs that are still OPEN.
    # Closed/merged PRs are only state-synced (above) if they already exist in our repo.
    $upState = if ($pr.State) { $pr.State.ToUpper() } else { "OPEN" }
    if ($upState -ne "OPEN") {
        Write-Host "Skipping PR #$($pr.Number): upstream state is '$upState' (not open) and no existing PR in our repo" -ForegroundColor Yellow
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
        # Use splatting to pass the title as a single argument, avoiding shell
        # re-parsing of embedded quotes (e.g. titles containing "no banked history").
        $prArgs = @('pr','create','--repo',$OriginRepo,'--head',$headBranch,'--base',$BaseBranch,'--title',$pr.Title,'--body-file',$bodyFile)
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $createOut = & gh @prArgs 2>&1
        } finally {
            $ErrorActionPreference = $prev
        }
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

# --- Close orphan PRs (mirrored PRs whose upstream source no longer exists) ---
if ($prs) {
    # If we're at the list limit, delete oldest closed mirrored PRs to make room.
    $deletedPrs = Remove-OldClosedMirroredPrs -Repo $OriginRepo -Limit 500
    if ($deletedPrs -gt 0) {
        Write-Host "Deleted $deletedPrs old closed mirrored PR(s) to stay under limit" -ForegroundColor Green
    }

    $upstreamBranches = @{}
    foreach ($pr in $prs) {
        if ($pr.HeadRefName) { $upstreamBranches[$pr.HeadRefName] = $true }
    }
    Write-Host "`nClosing orphan mirrored PRs (no longer exist upstream)..." -ForegroundColor Cyan
    $orphanPrsJson = Invoke-NativeCommand { gh pr list --repo $OriginRepo --state all --search "Mirrored from upstream PR" --json number,title,state,headRefName --limit 200 }
    if ($LASTEXITCODE -eq 0 -and $orphanPrsJson) {
        $ourMirroredPrs = @($orphanPrsJson | ConvertFrom-Json)
        $orphanPrClosed = 0
        foreach ($mpr in $ourMirroredPrs) {
            if (-not $upstreamBranches.ContainsKey($mpr.headRefName)) {
                $prState = if ($mpr.state) { $mpr.state.ToUpper() } else { "OPEN" }
                if ($prState -eq "OPEN") {
                    Write-Host "  Closing orphan PR #$($mpr.number) (branch '$($mpr.headRefName)' no longer exists upstream)" -ForegroundColor Yellow
                    $closeOut = Invoke-NativeCommand { gh pr close $mpr.number --repo $OriginRepo }
                    if ($LASTEXITCODE -eq 0) { $orphanPrClosed++ } else { Write-Host "  Failed to close: $closeOut" -ForegroundColor Red }
                }
            }
        }
        if ($orphanPrClosed -gt 0) {
            Write-Host "Closed $orphanPrClosed orphan PR(s)" -ForegroundColor Green
        } else {
            Write-Host "No orphan PRs to close" -ForegroundColor Green
        }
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
    Write-Host "`n[7/20] Discussion sync disabled (`$SyncDiscussions = `$false). Skipping." -ForegroundColor Yellow
} else {
    Write-Host "`n[7/20] Syncing Discussions from upstream..." -ForegroundColor Yellow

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
                # Build a title -> existing discussion map (case-insensitive) for dedup + state sync.
                $ourDiscussions = Get-OurDiscussions -Owner $originOwner -Name $originName -Limit 100
                $existingByTitle = @{}
                foreach ($d in $ourDiscussions) {
                    if ($d.title) { $existingByTitle[$d.title.ToLower()] = $d }
                }

                # Build category name -> id map for our repo.
                $catByName = @{}
                foreach ($c in $ourCategories) { $catByName[$c.name] = $c.id }

                Write-Host "`n[8/20] Mirroring $($upstreamDiscussions.Count) discussion(s) into $OriginRepo..." -ForegroundColor Yellow

                foreach ($disc in $upstreamDiscussions) {
                    Write-Host "`n--- Discussion #$($disc.Number): $($disc.Title) ---" -ForegroundColor Cyan

                    $titleKey = $disc.Title.ToLower()
                    if ($existingByTitle.ContainsKey($titleKey)) {
                        $existingDisc = $existingByTitle[$titleKey]
                        Write-Host "Discussion with same title already exists in $OriginRepo (#$($existingDisc.number))" -ForegroundColor Yellow
                        # Sync closed/answered state to match upstream exactly
                        $null = Sync-DiscussionState -Owner $originOwner -Name $originName -Number ([int]$existingDisc.number) `
                            -UpstreamClosed $disc.Closed -UpstreamAnswered $disc.IsAnswered `
                            -OurClosed ([bool]$existingDisc.closed) -OurAnswered ([bool]$existingDisc.isAnswered)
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
                        $existingByTitle[$titleKey] = $true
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
    Write-Host "`n[9/20] Wiki sync disabled (`$SyncWiki = `$false). Skipping." -ForegroundColor Yellow
} else {
    Write-Host "`n[9/20] Syncing Wiki from upstream..." -ForegroundColor Yellow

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
        Write-Host "`n[10/20] Mirroring upstream wiki into $OriginRepo (native wiki.git)..." -ForegroundColor Yellow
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
        Write-Host "`n[10/20] Mirroring upstream wiki into branch '$wikiBranchName'..." -ForegroundColor Yellow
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
    Write-Host "`n[11/20] Issue sync disabled (`$SyncIssues = `$false). Skipping." -ForegroundColor Yellow
} else {
    Write-Host "`n[11/20] Syncing Issues from upstream..." -ForegroundColor Yellow

    # Sync labels first so we can attach them to mirrored issues.
    Sync-Labels -UpstreamRepo $UpstreamGithubRepo -OriginRepo $OriginRepo

    $upstreamIssues = Get-UpstreamIssues -Repo $UpstreamGithubRepo -Limit 2000
    if (-not $upstreamIssues -or $upstreamIssues.Count -eq 0) {
        Write-Host "No upstream issues to mirror." -ForegroundColor Green
    } else {
        # Build a title -> existing issue map (case-insensitive) for dedup + state sync.
        $ourIssues = Get-OurIssues -Repo $OriginRepo -Limit 2000
        $existingByTitle = @{}
        foreach ($i in $ourIssues) {
            if ($i.title) { $existingByTitle[$i.title.ToLower()] = $i }
        }

        Write-Host "`n[12/20] Mirroring $($upstreamIssues.Count) issue(s) into $OriginRepo..." -ForegroundColor Yellow

        foreach ($issue in $upstreamIssues) {
            Write-Host "`n--- Issue #$($issue.Number): $($issue.Title) ---" -ForegroundColor Cyan

            $titleKey = $issue.Title.ToLower()
            if ($existingByTitle.ContainsKey($titleKey)) {
                $existingIssue = $existingByTitle[$titleKey]
                Write-Host "Issue with same title already exists in $OriginRepo (#$($existingIssue.number))" -ForegroundColor Yellow
                # Sync state (open/closed) to match upstream exactly
                $upState = if ($issue.State) { $issue.State.ToUpper() } else { "OPEN" }
                $ourState = if ($existingIssue.state) { $existingIssue.state.ToUpper() } else { "OPEN" }
                $null = Sync-IssueState -Repo $OriginRepo -IssueNumber ([int]$existingIssue.number) -UpstreamState $upState -OurState $ourState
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
                $existingByTitle[$titleKey] = $true
                # If upstream issue is closed, close our mirrored issue to match state
                $upState = if ($issue.State) { $issue.State.ToUpper() } else { "OPEN" }
                if ($upState -eq "CLOSED" -and $createdUrl -match '/issues/(\d+)') {
                    $newNum = [int]$Matches[1]
                    Write-Host "  Closing mirrored issue #$newNum (upstream is closed)" -ForegroundColor Yellow
                    $closeOut = Invoke-NativeCommand { gh issue close $newNum --repo $OriginRepo }
                    if ($LASTEXITCODE -ne 0) { Write-Host "  Failed to close: $closeOut" -ForegroundColor Red }
                }
            } else {
                Write-Host "Failed to create issue for #$($issue.Number)" -ForegroundColor Red
                $issueFailed++
            }
            # Throttle to avoid GitHub's "was submitted too quickly" rate limit.
            # 10s between issues to stay under the secondary rate limit for
            # bulk content creation (387 issues = ~65 min total).
            Start-Sleep -Seconds 10
        }
    }

    # --- Close orphan issues (mirrored issues whose upstream source no longer exists) ---
    if ($upstreamIssues) {
        # If we're at the list limit, delete oldest closed mirrored issues to make room.
        $deletedIssues = Remove-OldClosedMirroredIssues -Repo $OriginRepo -Limit 2000
        if ($deletedIssues -gt 0) {
            Write-Host "Deleted $deletedIssues old closed mirrored issue(s) to stay under limit" -ForegroundColor Green
        }

        $upstreamTitles = @{}
        foreach ($issue in $upstreamIssues) {
            if ($issue.Title) { $upstreamTitles[$issue.Title.ToLower()] = $true }
        }
        Write-Host "`nClosing orphan mirrored issues (no longer exist upstream)..." -ForegroundColor Cyan
        $orphanIssuesJson = Invoke-NativeCommand { gh issue list --repo $OriginRepo --state all --search "Mirrored from upstream issue" --json number,title,state --limit 2000 }
        if ($LASTEXITCODE -eq 0 -and $orphanIssuesJson) {
            $ourMirroredIssues = @($orphanIssuesJson | ConvertFrom-Json)
            $orphanIssueClosed = 0
            foreach ($mi in $ourMirroredIssues) {
                $titleKey = if ($mi.title) { $mi.title.ToLower() } else { "" }
                if (-not $upstreamTitles.ContainsKey($titleKey)) {
                    $issueState = if ($mi.state) { $mi.state.ToUpper() } else { "OPEN" }
                    if ($issueState -eq "OPEN") {
                        Write-Host "  Closing orphan issue #$($mi.number) (title no longer exists upstream)" -ForegroundColor Yellow
                        $closeOut = Invoke-NativeCommand { gh issue close $mi.number --repo $OriginRepo }
                        if ($LASTEXITCODE -eq 0) { $orphanIssueClosed++ } else { Write-Host "  Failed to close: $closeOut" -ForegroundColor Red }
                    }
                }
            }
            if ($orphanIssueClosed -gt 0) {
                Write-Host "Closed $orphanIssueClosed orphan issue(s)" -ForegroundColor Green
            } else {
                Write-Host "No orphan issues to close" -ForegroundColor Green
            }
        }
    }
}

# --- Release sync (GitHub only) ---
$releaseCreated = 0
$releaseSkipped = 0
$releaseFailed  = 0

if (-not $SyncReleases) {
    Write-Host "`n[13/20] Release sync disabled (`$SyncReleases = `$false). Skipping." -ForegroundColor Yellow
} else {
    Write-Host "`n[13/20] Syncing Releases from upstream..." -ForegroundColor Yellow

    $upstreamReleases = Get-UpstreamReleases -Repo $UpstreamGithubRepo -Limit 500
    if (-not $upstreamReleases -or $upstreamReleases.Count -eq 0) {
        Write-Host "No upstream releases to mirror." -ForegroundColor Green
    } else {
        # Build a tag -> existing release map for dedup + state sync.
        $ourReleases = Get-OurReleases -Repo $OriginRepo -Limit 500
        $existingByTag = @{}
        foreach ($r in $ourReleases) {
            if ($r.tagName) { $existingByTag[$r.tagName] = $r }
        }

        # Ensure all upstream tags are fetched and pushed to origin.
        Write-Host "`n[14/20] Ensuring upstream tags are pushed to $OriginRepo..." -ForegroundColor Yellow
        $tagsPushed = 0
        $tagsSkipped = 0
        foreach ($rel in $upstreamReleases) {
            $tag = $rel.TagName
            if (-not $tag) { continue }
            # Check if tag already exists on origin.
            $tagExists = Test-TagExists -Repo $OriginRepo -Tag $tag
            if ($tagExists) {
                $tagsSkipped++
                continue
            }
            # Tag doesn't exist on origin - try to push it from local.
            # (Tags were fetched from upstream-ryanbr in step [3/20].)
            $pushOk = Push-TagToOrigin -Tag $tag
            if ($pushOk) {
                Write-Host "  Pushed tag: $tag" -ForegroundColor Green
                $tagsPushed++
            } else {
                Write-Host "  Failed to push tag: $tag (may not exist locally)" -ForegroundColor Red
            }
        }
        Write-Host "Tags: pushed=$tagsPushed already_present=$tagsSkipped" -ForegroundColor Cyan

        Write-Host "`n[15/20] Mirroring $($upstreamReleases.Count) release(s) into $OriginRepo..." -ForegroundColor Yellow

        foreach ($rel in $upstreamReleases) {
            $tag = $rel.TagName
            if (-not $tag) { continue }

            Write-Host "`n--- Release: $tag ($($rel.Name)) ---" -ForegroundColor Cyan

            # Skip if release already exists in our repo (but sync state first).
            if ($existingByTag.ContainsKey($tag)) {
                $existingRel = $existingByTag[$tag]
                Write-Host "Release $tag already exists in $OriginRepo" -ForegroundColor Yellow
                # Sync draft/prerelease flags to match upstream exactly
                $null = Sync-ReleaseState -Repo $OriginRepo -Tag $tag `
                    -UpstreamIsDraft $rel.IsDraft -UpstreamIsPrerelease $rel.IsPrerelease `
                    -OurIsDraft ([bool]$existingRel.isDraft) -OurIsPrerelease ([bool]$existingRel.isPrerelease)
                $releaseSkipped++
                continue
            }

            # Build mirrored body: original body + attribution footer.
            $bodyLines = @()
            if (-not [string]::IsNullOrWhiteSpace($rel.Body)) {
                $bodyLines += $rel.Body
                $bodyLines += ""
                $bodyLines += "---"
            } else {
                $bodyLines += "_No release notes provided on the upstream release._"
                $bodyLines += ""
                $bodyLines += "---"
            }
            $bodyLines += "> Mirrored from upstream release ${tag}: $($rel.HtmlUrl)"
            $mirroredBody = $bodyLines -join "`n"

            # Download assets from upstream to a temp dir.
            $tmpBase = if ($env:TEMP) { $env:TEMP } elseif ($env:TMPDIR) { $env:TMPDIR } else { '/tmp' }
            $assetDir = Join-Path $tmpBase ("noop-release-" + [guid]::NewGuid().ToString('N'))
            $assetFiles = @()
            if ($rel.Assets -and $rel.Assets.Count -gt 0) {
                Write-Host "  Downloading $($rel.Assets.Count) asset(s) from upstream..." -ForegroundColor Cyan
                $downloaded = Download-ReleaseAssets -Repo $UpstreamGithubRepo -Tag $tag -DestDir $assetDir
                if ($downloaded -and $downloaded.Count -gt 0) {
                    $assetFiles = @($downloaded)
                } else {
                    Write-Host "  No assets downloaded - creating release without assets" -ForegroundColor Yellow
                }
            }

            # Create the release in our repo.
            $createdUrl = Create-Release -Repo $OriginRepo -Tag $tag -Name $rel.Name -Body $mirroredBody -IsDraft:$rel.IsDraft -IsPrerelease:$rel.IsPrerelease -AssetFiles $assetFiles

            # Clean up downloaded assets.
            if (Test-Path $assetDir) { Remove-Item $assetDir -Recurse -Force -ErrorAction SilentlyContinue }

            if ($createdUrl -and $createdUrl -ne "already_exists") {
                Write-Host "Created: $createdUrl" -ForegroundColor Green
                $releaseCreated++
                $existingByTag[$tag] = $true
            } elseif ($createdUrl -eq "already_exists") {
                Write-Host "Release $tag already exists - counted as skipped" -ForegroundColor Yellow
                $releaseSkipped++
            } else {
                Write-Host "Failed to create release for $tag" -ForegroundColor Red
                $releaseFailed++
            }
            # Throttle to avoid GitHub's secondary rate limit.
            Start-Sleep -Seconds 5
        }
    }
}

# --- Summaries ---
Write-Host "`n[16/20] PR Sync Summary ===" -ForegroundColor Cyan
Write-Host "PRs         -> Created: $prCreated  | Skipped: $prSkipped  | Failed: $prFailed" -ForegroundColor Cyan
if ($prCreated -gt 0) {
    Write-Host "Review the new PRs at https://github.com/$OriginRepo/pulls" -ForegroundColor Green
}

Write-Host "`n[17/20] Discussion Sync Summary ===" -ForegroundColor Cyan
if (-not $SyncDiscussions) {
    Write-Host "Discussions -> Skipped (disabled)" -ForegroundColor Yellow
} else {
    Write-Host "Discussions -> Created: $discCreated  | Skipped: $discSkipped  | Failed: $discFailed" -ForegroundColor Cyan
    if ($discCreated -gt 0) {
        Write-Host "Review the new discussions at https://github.com/$OriginRepo/discussions" -ForegroundColor Green
    }
}

Write-Host "`n[18/20] Wiki Sync Summary ===" -ForegroundColor Cyan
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

Write-Host "`n[19/20] Release Sync Summary ===" -ForegroundColor Cyan
if (-not $SyncReleases) {
    Write-Host "Releases    -> Skipped (disabled)" -ForegroundColor Yellow
} else {
    Write-Host "Releases    -> Created: $releaseCreated  | Skipped: $releaseSkipped  | Failed: $releaseFailed" -ForegroundColor Cyan
    if ($releaseCreated -gt 0) {
        Write-Host "Review the releases at https://github.com/$OriginRepo/releases" -ForegroundColor Green
    }
}

Write-Host "`n[20/20] Issue Sync Summary ===" -ForegroundColor Cyan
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
