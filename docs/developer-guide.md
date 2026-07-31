# Developer Guide: NOOP

## Quick Start

### macOS / Linux

```bash
git clone https://github.com/evoveotech/noop.git
cd noop
./scripts/bootstrap.sh
./scripts/build.sh build
```

### Windows

```powershell
git clone https://github.com/evoveotech/noop.git
cd noop
.\scripts\bootstrap.ps1
```

## Setup by Platform

### macOS Setup

1. Install Xcode 16+ from Mac App Store
2. Install Homebrew: https://brew.sh
3. Install XcodeGen: `brew install xcodegen`
4. Install SwiftLint (optional): `brew install swiftlint`
5. Run: `./scripts/bootstrap.sh`
6. Build: `./scripts/build.sh build`

### Linux Setup

1. Install Swift: https://www.swift.org/install/linux/
2. Clone the repo and browse source code
3. Swift Package tests can run locally for `Packages/*`
4. Full app builds require macOS — use CI/CD

### Windows Setup

1. Install Swift (optional): https://www.swift.org/install/windows/
2. Clone the repo and browse source code
3. Swift Package tests can run if Swift is installed
4. Full app builds require macOS — use CI/CD

## Commands

| Command | macOS/Linux | Windows | Description |
|---|---|---|---|
| Bootstrap | `./scripts/bootstrap.sh` | `.\scripts\bootstrap.ps1` | Install deps, generate project |
| Build | `./scripts/build.sh build` | N/A (use CI) | Build macOS app |
| Test | `./scripts/build.sh test` | `.\scripts\build.ps1 test` | Run unit tests |
| Lint | `./scripts/build.sh lint` | N/A | Run SwiftLint |
| Package | `./scripts/build.sh package` | N/A (use CI) | Archive macOS app |
| Release | `./scripts/build.sh release` | N/A (use CI) | Signed iOS release |

## CI/CD

All CI/CD runs on the self-hosted Mac mini runner. No GitHub billing required.

| Workflow | Trigger | Purpose |
|---|---|---|
| `validate.yml` | Push, PR | Build + test macOS and iOS targets |
| `build.yml` | Push, PR | Release build of macOS + iOS |
| `release-ios.yml` | Push to main, manual | Build, sign, upload to TestFlight |

## CI Troubleshooting

### XcodeGen not found

```bash
brew install xcodegen
```

### SPM resolve fails

Ensure Xcode is selected:
```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
```

### Runner offline

```bash
cd ~/actions-runner-noop
./svc.sh stop && ./svc.sh start
```

## Apple Platform Requirement

NOOP is a native Apple platform app (SwiftUI). Full builds require:
- Xcode 16+ (macOS only)
- iOS 17+ SDK (for NOOPiOS target)
- macOS 13+ SDK (for Strand target)

Windows and Linux developers can:
- Browse and edit Swift source code
- Run Swift Package tests locally (if Swift is installed)
- Push changes to trigger builds via CI/CD on the Mac mini
- No Mac hardware required for development
