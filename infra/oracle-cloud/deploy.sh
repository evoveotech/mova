#!/usr/bin/env bash
# MOVA backend → Oracle Always Free VM deploy.
#
# Run from the repo root on an Apple-Silicon Mac (arm64 image for the A1 VM):
#
#   infra/oracle-cloud/deploy.sh <vm-public-ip> [admin-email]
#
# What it does:
#   1. Builds mova-server:prod locally (arm64 — matches the Ampere A1 VM).
#   2. Generates .env with fresh secrets on FIRST deploy only (re-runs reuse
#      it — regenerating would invalidate every issued JWT).
#   3. Streams the image over SSH (docker save | gunzip | docker load) — no
#      registry, no repo credentials on the VM.
#   4. Ships compose.prod.yml / Caddyfile / .env to /opt/mova and starts the
#      stack.
#   5. Verifies the public health endpoint once DNS + TLS are in place.
#
# Prerequisites on the VM: the cloud-init.yaml from this directory (installs
# Docker, opens 80/443, creates /opt/mova). Plus in OCI Console: security-list
# ingress for TCP 80 and 443, and a DNS A record for $MOVA_DOMAIN → VM IP.

set -euo pipefail

VM_IP="${1:?usage: deploy.sh <vm-public-ip> [admin-email]}"
ADMIN_EMAIL="${2:-${ADMIN_EMAIL:-}}"
SSH="ssh -i ~/.ssh/mova-oracle -o StrictHostKeyChecking=accept-new ubuntu@${VM_IP}"
INFRA_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$INFRA_DIR/../.." && pwd)"
ENV_FILE="$INFRA_DIR/.env"

echo "==> Target: ubuntu@${VM_IP}"

# --- 1. Secrets (generate once; reuse on redeploys) ---
if [[ ! -f "$ENV_FILE" ]]; then
  if [[ -z "$ADMIN_EMAIL" ]]; then
    echo "First deploy: set the super-admin login email — either pass it as"
    echo "  ./deploy.sh $VM_IP you@example.com   or   ADMIN_EMAIL=you@example.com ./deploy.sh $VM_IP"
    exit 1
  fi
  cat > "$ENV_FILE" <<EOF
# Generated $(date -u +%Y-%m-%dT%H:%M:%SZ) — secrets are VM-side state, never commit (.env is gitignored).
MOVA_DOMAIN=sync.invito.space
DB_USERNAME=mova
DB_PASSWORD=$(openssl rand -hex 24)
JWT_SECRET=$(openssl rand -hex 32)
MOVA_ENCRYPTION_MASTER_KEY=$(openssl rand -hex 32)
ADMIN_BOOTSTRAP_EMAIL=${ADMIN_EMAIL}
ADMIN_BOOTSTRAP_PASSWORD=$(openssl rand -base64 18 | tr -d '/+=')
AUTH_RATE_LIMIT=30
# JVM container cap — 700m for the 1 GB E2.1.Micro; raise to 1G on A1.Flex
SERVER_MEM_LIMIT=${SERVER_MEM_LIMIT:-1G}
EOF
  chmod 600 "$ENV_FILE"
  echo "==> Generated $ENV_FILE (admin password inside — store it in a password manager)"
else
  echo "==> Reusing existing $ENV_FILE"
fi
# shellcheck disable=SC1090
source "$ENV_FILE"

# --- 2. Build image for the VM's architecture ---
ARCH=$($SSH 'uname -m')
echo "==> VM arch: $ARCH"
if [[ "$ARCH" == "aarch64" ]]; then
  docker build --platform linux/arm64 -t mova-server:prod "$REPO_ROOT/server"
else
  # amd64: compile the jar natively (fast) then package without emulation
  if ! ls "$REPO_ROOT/server/target/"mova-server-*.jar >/dev/null 2>&1; then
    echo "==> Building jar with maven"
    (cd "$REPO_ROOT/server" && mvn -q -B package -DskipTests)
  fi
  CTX=$(mktemp -d)
  cp "$REPO_ROOT/server/target/"mova-server-*.jar "$CTX/app.jar"
  docker build --platform linux/amd64 -f "$INFRA_DIR/Dockerfile.prebuilt" -t mova-server:prod "$CTX"
  rm -rf "$CTX"
fi

# --- 3. Ship image ---
echo "==> Shipping image to VM (this is the slow step)"
docker save mova-server:prod | gzip | $SSH 'gunzip | docker load'

# --- 4. Ship stack files + start ---
echo "==> Shipping compose stack"
scp -i ~/.ssh/mova-oracle \
  "$INFRA_DIR/compose.prod.yml" "$INFRA_DIR/Caddyfile" "$ENV_FILE" \
  "ubuntu@${VM_IP}:/opt/mova/"
$SSH 'cd /opt/mova && docker compose -f compose.prod.yml --env-file .env up -d'

# --- 5. Verify ---
echo "==> Waiting for health"
sleep 15
$SSH 'docker ps --format "table {{.Names}}\t{{.Status}}"'
$SSH 'curl -sf http://localhost:8080/actuator/health && echo " <- local health OK"'

if curl -sf "https://${MOVA_DOMAIN}/actuator/health" >/dev/null 2>&1; then
  echo ""
  echo "✅ LIVE: https://${MOVA_DOMAIN} is serving the MOVA backend"
  echo "   Admin:  https://${MOVA_DOMAIN}/admin-login.html  ($ADMIN_BOOTSTRAP_EMAIL — password in $ENV_FILE)"
  echo "   App:    Settings → Account & sync → Server → https://${MOVA_DOMAIN}"
else
  echo ""
  echo "⏳ Container stack is up but https://${MOVA_DOMAIN} isn't answering yet."
  echo "   Checklist: DNS A record 'sync' → $VM_IP in Hostinger, OCI security"
  echo "   list ingress 80+443, then: ssh ubuntu@$VM_IP 'docker logs mova-caddy-1 --tail 20'"
fi
