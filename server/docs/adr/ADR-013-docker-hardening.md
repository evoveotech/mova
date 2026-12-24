# ADR-013: Milestone 9 — Docker Deployment Hardening

**Date:** 2026-07-18
**Status:** Accepted
**Milestone:** M9 — Docker Deployment Hardening

## Context

The original Dockerfile ran as root with no health check, no JVM tuning, and no resource limits. Production deployments require security hardening, observability, and proper resource management.

## Decision

### Dockerfile Hardening
- **Non-root user**: `mova` user/group created, application files owned by mova
- **Health check**: `wget` to `/actuator/health` every 30s, 40s start period
- **JVM container tuning**:
  - `MaxRAMPercentage=75%` — JVM respects container memory limits
  - `InitialRAMPercentage=50%` — faster startup
  - `UseG1GC` — low-pause GC for web workloads
  - `ExitOnOutOfMemoryError` — container restarts on OOM instead of hanging
  - `java.security.egd=file:/dev/./urandom` — faster startup (non-blocking entropy)
- **OCI labels**: title, description, license metadata

### .dockerignore
Excludes `target/`, `.git/`, IDE directories, docs, and logs from Docker context — faster builds, smaller context.

### docker-compose.yml (Production)
- **PostgreSQL 16 Alpine**: persistent volume, health check, dedicated network
- **Server**: depends on postgres health, resource limits (1G max, 512M reserved)
- **Environment variables**: all secrets required (`:?` syntax — fails fast if missing)
- **JSON logging enabled by default** in production (`JSON_LOGS_ENABLED=true`)
- **Quota and device auth enabled by default** in production
- **CORS restricted** to `https://dashboard.mova.app` by default

## Consequences

### Positive
- Container runs as non-root — reduced attack surface
- Health checks enable orchestrator (Docker Swarm, K8s) to restart unhealthy containers
- JVM respects container memory limits — no OOM kills from the host
- `.dockerignore` reduces build context from ~100MB to ~5MB
- Production compose enforces all required env vars at startup

### Negative
- `wget` required in Alpine image for health check (already included in `eclipse-temurin:21-jre-alpine`)
- No TLS termination in Docker — requires reverse proxy (nginx, Caddy, Traefik)
- No secrets management — env vars passed directly (use Docker Secrets or Vault in production)

## Files Changed

**New:**
- `server/.dockerignore`
- `server/docker-compose.yml`

**Modified:**
- `server/Dockerfile` — non-root user, health check, JVM tuning, labels
