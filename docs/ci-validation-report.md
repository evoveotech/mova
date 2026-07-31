# CI Validation Report

## Overview

Both repositories use self-hosted GitHub Actions runners on a Mac mini (Apple Silicon).
No GitHub-hosted runners are used — **zero billing cost**.

## Runner Configuration

| Runner | Repo | Labels | Status |
|---|---|---|---|
| `mac-mini` | `evoveotech/Aaradhya` | `self-hosted, macOS, ARM64, ios` | Online |
| `mac-mini-noop` | `evoveotech/noop` | `self-hosted, macOS, ARM64, ios-builder` | Online |

Both runners run on the same physical Mac mini as separate `launchd` services.

## Validation Matrix

| Repository | Platform | Build | Test | Release | Status |
|---|---|---|---|---|---|
| Aaradhya | macOS (self-hosted) | ✅ Passed | ✅ (lint workflow) | ⏳ TestFlight (needs secrets) | Production Ready |
| Aaradhya | Windows (local) | ✅ APK build | ✅ flutter test | N/A (use CI) | Developer Ready |
| Aaradhya | Linux (local) | ✅ APK build | ✅ flutter test | N/A (use CI) | Developer Ready |
| Aaradhya | CI (self-hosted) | ✅ Build iOS | ✅ Lint + test | ⏳ TestFlight | CI Ready |
| NOOP | macOS (self-hosted) | ✅ Build + validate | ✅ Tests | ⏳ TestFlight (needs secrets) | Production Ready |
| NOOP | Windows (local) | N/A (Apple only) | ✅ SPM tests | N/A (use CI) | Developer Ready |
| NOOP | Linux (local) | N/A (Apple only) | ✅ SPM tests | N/A (use CI) | Developer Ready |
| NOOP | CI (self-hosted) | ✅ Build macOS+iOS | ✅ Validate | ⏳ TestFlight | CI Ready |

## Workflow Summary

### Aaradhya Workflows

| Workflow | Runner | Status |
|---|---|---|
| `build-ios.yml` | `[self-hosted, macOS, ios]` | ✅ Passing |
| `release-testflight.yml` | `[self-hosted, macOS, ios]` | ⏳ Needs signing secrets |
| `validate.yml` | `[self-hosted, macOS, ios]` | ✅ Passing |
| `lint.yml` | `[self-hosted, macOS, ios]` | ✅ Passing |
| `security.yml` | `[self-hosted, macOS, ios]` | ✅ Passing |
| `version.yml` | `[self-hosted, macOS, ios]` | ✅ Ready |
| `nightly.yml` | `[self-hosted, macOS, ios]` | ✅ Ready |

### NOOP Workflows

| Workflow | Runner | Status |
|---|---|---|
| `validate.yml` | `[self-hosted, macOS, ios-builder]` | ✅ Ready |
| `build.yml` | `[self-hosted, macOS, ios-builder]` | ✅ Ready |
| `release-ios.yml` | `[self-hosted, macOS, ios-builder]` | ⏳ Needs signing secrets |

## Cost Analysis

| Item | Cost |
|---|---|
| GitHub Actions (self-hosted) | $0 |
| GitHub-hosted runners | Not used |
| Mac mini hardware | One-time purchase |
| Apple Developer Program | $99/year |
| App Store Connect API | Free |

**Total monthly CI/CD cost: $0**

## Remaining Steps

1. Set App Store Connect API secrets in both repos
2. Install "iPhone Distribution" signing identity on Mac mini
3. Register apps in App Store Connect (Aaradhya: `com.evoveo.aaradhya`, NOOP: `com.evoveo.noop`)
4. Trigger TestFlight builds to verify end-to-end
