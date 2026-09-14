# AGENTS.md — AI agent guidance for the NOOP repository

This is an in-house fork of NOOP (Evoveo branding: bundle ID `com.evoveo.noop`, display name `MOVA`).
Read [`CLAUDE.md`](CLAUDE.md) first for the full project guidance (architecture, parity contract,
BLE safety, CI coverage). This file covers the build and workflow conventions specific to this fork.

## Canonical app build definition

Every pipeline or command that builds the app follows the two-phase definition in
[`sync-upstream.ps1`](sync-upstream.ps1) §13c (Build verification). Do not invent a different
build sequence — if you need to build the app, use this:

### Phase 1 — Swift packages (fastest pre-check)

Build each package with `swift build` before touching the slower app target. A package failure
here gives a fast, clear error and skips the expensive app build.

```bash
for pkg in WhoopProtocol WhoopStore StrandImport StrandAnalytics StrandDesign; do
  swift build --package-path "Packages/$pkg"
done
```

### Phase 2 — App target (xcodegen → build → verify)

```bash
xcodegen generate

# Compile verification (simulator, no signing needed):
xcodebuild -project Strand.xcodeproj -scheme NOOPiOS \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' \
  -configuration Debug -derivedDataPath build/sync-verify build

# Verify the built app's identity:
APP="build/sync-verify/Build/Products/Debug-iphonesimulator/NOOP Staging.app"
plutil -extract CFBundleIdentifier raw "$APP/Info.plist"   # must be com.evoveo.noop
plutil -extract CFBundleDisplayName raw "$APP/Info.plist"  # must be MOVA
```

Distribution builds (fork-testing-build, fork-release, ios-testflight) build for device
(`generic/platform=iOS`, Release) instead of the simulator, but still run Phase 1 first and
verify the bundle ID + display name after building.

## Workflow trigger policy

App-building workflows are **manual-only** (`workflow_dispatch`). They never run automatically
on push or pull request — macOS runners are billed at 10x Linux, so they only run on demand.

| Workflow | Builds | Trigger |
|---|---|---|
| `app-build.yml` | macOS (Strand) + iOS (NOOPiOS) | `workflow_dispatch` (optional PR input) |
| `android.yml` | Android debug APK + unit tests | `workflow_dispatch` |
| `fork-testing-build.yml` | All platforms (testing release) | `workflow_dispatch` |
| `fork-release.yml` | All platforms (release) | `workflow_dispatch` |
| `ios-testflight.yml` | iOS to TestFlight | `workflow_dispatch` |

Test/lint workflows stay automatic (they're cheap and run on Linux):
- `swift-packages.yml` — Swift package tests (active, path-filtered)
- `source-hygiene.yml` — doc comment lint (active)
- `i18n-coverage.yml` — translation audit (active)
- `tools-python.yml` — Python test suites (active, path-filtered)
- `parity-governance.yml` — parity governance tests (active)
- `prune-stale-branches.yml` — weekly branch cleanup (scheduled + dispatch)

## Fork identity

- **Bundle ID:** `com.evoveo.noop` (not `com.noopapp.noop`)
- **Display name:** `MOVA` (not `NOOP`)
- **Team ID:** `V64Y34CXW2`
- **Upstream:** `github.com/ryanbr/noop` (synced via `sync-upstream.ps1`)

The sync script re-applies these identifiers after every upstream merge. If a test or build
checks the bundle ID, it must expect `com.evoveo.noop`.

## Local build verification

When you change app-target Swift (anything under `Strand/`, `StrandiOS/`, `StrandiOSShared/`,
`StrandiOSWidgets/`), no default CI validates it — `app-build.yml` is manual-only. You MUST
build locally before claiming it works:

```bash
# Phase 1: packages
for pkg in WhoopProtocol WhoopStore StrandImport StrandAnalytics StrandDesign; do
  swift build --package-path "Packages/$pkg"
done

# Phase 2: app
xcodegen generate
xcodebuild -project Strand.xcodeproj -scheme NOOPiOS \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' \
  -configuration Debug -derivedDataPath build/sync-verify build
```
