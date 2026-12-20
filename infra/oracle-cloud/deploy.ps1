<#
.SYNOPSIS
  Deploy the MOVA backend to the Oracle Always Free VM — PowerShell twin of deploy.sh.

.DESCRIPTION
  Same stages as .github/workflows/deploy-oracle.yml, run locally:
    1. Generates .env with fresh secrets on FIRST deploy only (re-runs reuse it —
       regenerating would invalidate every issued JWT).
    2. Builds mova-server:prod for the VM's architecture (arm64 on A1.Flex,
       amd64 on the E2.1.Micro via Dockerfile.prebuilt + local `mvn package`).
    3. Ships the image over SSH (docker save -> gzip -> remote docker load) —
       no registry, no repo credentials on the VM.
    4. Ships compose.prod.yml / Caddyfile and restarts postgres+server.
       Caddy is NOT restarted — HestiaCP owns ports 80/443 on the current VM.
    5. Health-checks localhost:8080 and the public proxy endpoint.

.EXAMPLE
  pwsh ./infra/oracle-cloud/deploy.ps1 -VmIp 149.118.73.78 -AdminEmail you@example.com
  pwsh ./infra/oracle-cloud/deploy.ps1 -VmIp 149.118.73.78      # redeploy

.PARAMETER VmIp
  Public IPv4 of the VM (required).

.PARAMETER AdminEmail
  Super-admin login email — required only on first deploy (when .env is created).

.PARAMETER SshKey
  Path to the SSH private key. Default: ~/.ssh/mova-oracle

.PARAMETER ServerMemLimit
  JVM container cap. 700m for the 1 GB Micro; 1G on the 12 GB A1.Flex.

.PARAMETER WithCaddy
  Also (re)start the caddy service — only on a VM where HestiaCP does NOT own 80/443.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$VmIp,
    [string]$AdminEmail = $env:ADMIN_EMAIL,
    [string]$SshKey = "$HOME/.ssh/mova-oracle",
    [string]$ServerMemLimit = $env:SERVER_MEM_LIMIT,
    [switch]$WithCaddy
)

$ErrorActionPreference = 'Stop'
$InfraDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Resolve-Path "$InfraDir/../.."
$EnvFile  = "$InfraDir/.env"
$Target   = "ubuntu@$VmIp"

function New-Hex([int]$Bytes) {
    [Convert]::ToHexString([System.Security.Cryptography.RandomNumberGenerator]::GetBytes($Bytes)).ToLower()
}
function Invoke-Ssh([string]$Cmd) { & ssh -i $SshKey -o StrictHostKeyChecking=accept-new $Target $Cmd }

Write-Host "==> Target: $Target"

# --- 1. Secrets (generate once; reuse on redeploys) ---
if (-not (Test-Path $EnvFile)) {
    if (-not $AdminEmail) {
        throw "First deploy: pass -AdminEmail you@example.com (or set `$env:ADMIN_EMAIL)"
    }
    $adminPw = ([Convert]::ToBase64String([System.Security.Cryptography.RandomNumberGenerator]::GetBytes(18)) -replace '[/+=]', '')
    @"
# Generated $(Get-Date -Format 'yyyy-MM-ddTHH:mm:ssZ' -AsUTC) — secrets are VM-side state, never commit (.env is gitignored).
MOVA_DOMAIN=sync.invito.space
DB_USERNAME=mova
DB_PASSWORD=$(New-Hex 24)
JWT_SECRET=$(New-Hex 32)
MOVA_ENCRYPTION_MASTER_KEY=$(New-Hex 32)
ADMIN_BOOTSTRAP_EMAIL=$AdminEmail
ADMIN_BOOTSTRAP_PASSWORD=$adminPw
AUTH_RATE_LIMIT=30
SERVER_MEM_LIMIT=$(if ($ServerMemLimit) { $ServerMemLimit } else { '1G' })
"@ | Set-Content -NoNewline $EnvFile
    Write-Host "==> Generated $EnvFile (admin password inside — store it in a password manager)"
} else {
    Write-Host "==> Reusing existing $EnvFile"
}

# --- 2. Build image for the VM's architecture ---
$arch = (Invoke-Ssh 'uname -m').Trim()
Write-Host "==> VM arch: $arch"
if ($arch -eq 'aarch64') {
    docker build --platform linux/arm64 -t mova-server:prod "$RepoRoot/server"
} else {
    $jar = Get-ChildItem "$RepoRoot/server/target/mova-server-*.jar" -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $jar) {
        Write-Host "==> Building jar with maven"
        Push-Location "$RepoRoot/server"; mvn -q -B package -DskipTests; Pop-Location
        $jar = Get-ChildItem "$RepoRoot/server/target/mova-server-*.jar" | Select-Object -First 1
    }
    $ctx = New-Item -ItemType Directory -Path ([IO.Path]::GetTempPath() + [Guid]::NewGuid().ToString())
    Copy-Item $jar.FullName "$ctx/app.jar"
    docker build --platform linux/amd64 -f "$InfraDir/Dockerfile.prebuilt" -t mova-server:prod $ctx.FullName
    Remove-Item -Recurse -Force $ctx.FullName
}

# --- 3. Ship image (save -> gzip locally -> scp -> remote docker load) ---
Write-Host "==> Shipping image to VM (this is the slow step)"
$tmp   = Join-Path ([IO.Path]::GetTempPath()) "mova-server-$(Get-Random).tar"
$tmpGz = "$tmp.gz"
docker save -o $tmp mova-server:prod
$fs = [IO.File]::OpenRead($tmp)
$gz = [IO.File]::Create($tmpGz)
$gs = New-Object IO.Compression.GzipStream($gz, [IO.Compression.CompressionMode]::Compress)
$fs.CopyTo($gs); $gs.Dispose(); $fs.Dispose(); $gz.Dispose()
scp -i $SshKey $tmpGz "${Target}:/tmp/mova-server.tar.gz"
Invoke-Ssh 'gunzip -c /tmp/mova-server.tar.gz | docker load && rm /tmp/mova-server.tar.gz'
Remove-Item $tmp, $tmpGz -Force

# --- 4. Ship stack files + restart (postgres + server only; Hestia owns 80/443) ---
Write-Host "==> Shipping compose stack"
scp -i $SshKey "$InfraDir/compose.prod.yml" "$InfraDir/Caddyfile" $EnvFile "${Target}:/opt/mova/"
$services = if ($WithCaddy) { 'postgres server caddy' } else { 'postgres server' }
Invoke-Ssh "cd /opt/mova && docker compose -f compose.prod.yml --env-file .env up -d $services"

# --- 5. Verify ---
Write-Host "==> Waiting for health (slow 1 GB VM — allow ~2 min)"
Invoke-Ssh 'for i in $(seq 1 24); do if curl -sf http://localhost:8080/actuator/health | grep -q UP; then echo "healthy"; exit 0; fi; sleep 5; done; docker ps; docker logs mova-server-1 --tail 30; exit 1'
Invoke-Ssh 'docker ps --format "table {{.Names}}\t{{.Status}}"'

# Hestia binds the private IP, not localhost — check through the public URL.
try {
    $health = [int](Invoke-WebRequest -Uri "http://149-118-73-78.sslip.io/actuator/health" -UseBasicParsing -TimeoutSec 15).StatusCode
} catch { $health = 0 }
if ($health -eq 200) {
    Write-Host ""
    Write-Host "LIVE: http://149-118-73-78.sslip.io is serving the MOVA backend"
    Write-Host "   App: Settings -> Account & sync -> Server -> http://149-118-73-78.sslip.io"
} else {
    Write-Host ""
    Write-Host "Stack is up but the proxy endpoint returned $health — check: ssh -i $SshKey $Target 'docker logs mova-server-1 --tail 30'"
}
