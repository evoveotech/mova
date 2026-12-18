# ADR-012: Milestone 8 — CI/CD Pipeline

**Date:** 2026-07-18
**Status:** Accepted
**Milestone:** M8 — CI/CD Pipeline

## Context

The server has 101 integration tests that need to run on every push and PR. Without CI/CD, tests are only run locally, risking regressions and broken builds reaching production. Docker images need to be built and published for deployment.

## Decision

### GitHub Actions Workflow (`server-cicd.yml`)

**Triggers:**
- Push to `main` or `develop` branches (when `server/**` changes)
- Pull requests to `main` or `develop` branches

**Test Job:**
- Runs on `ubuntu-latest`
- PostgreSQL 16 service container with health checks
- JDK 21 (Temurin) with Maven cache
- Runs `mvn test -B` with all required env vars (JWT_SECRET, admin bootstrap)
- Uploads test results and JAR as artifacts (7-day retention)

**Docker Job:**
- Runs only on push to `main` (not PRs)
- Depends on test job passing
- Builds and pushes Docker image to GitHub Container Registry (`ghcr.io`)
- Image tags: `latest`, commit SHA, branch name
- Uses Buildx with GitHub Actions cache for faster builds

### Dockerfile (existing, unchanged)
- Multi-stage build: `eclipse-temurin:21-jdk-alpine` → `eclipse-temurin:21-jre-alpine`
- Final image is JRE-only (smaller attack surface)

## Consequences

### Positive
- Every push and PR is automatically tested
- Docker images published to GHCR on main branch pushes
- Maven cache speeds up builds
- Test artifacts available for debugging failures

### Negative
- CI uses GitHub-hosted runners (cost for private repos)
- Docker push only on main — develop branch builds are test-only
- No deployment stage (manual deploy from GHCR image)

## Test Coverage

No new tests — CI/CD pipeline runs existing 101 tests.

## Files Changed

**New:**
- `.github/workflows/server-cicd.yml`
