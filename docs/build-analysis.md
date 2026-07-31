# Build Analysis: NOOP

## Repository Overview

| Property | Value |
|---|---|
| Repository | `evoveotech/noop` |
| App name | NOOP (Strand) |
| Framework | Native Swift (SwiftUI) |
| Language | Swift 5.0 |
| Build system | Xcode + XcodeGen (`project.yml`) |
| Package manager | Swift Package Manager (SPM) |
| Mobile platforms | iOS (NOOPiOS), macOS (Strand) |
| Project generator | XcodeGen |
| Version | 9.2.0 (MARKETING_VERSION), build 211 (CURRENT_PROJECT_VERSION) |
| Bundle ID prefix | `com.noopapp` (default), `com.evoveo.noop` (CI) |
| Apple Team ID | `V64Y34CXW2` |
| iOS deployment target | 17.0 |
| macOS deployment target | 13.0 |
| Signing setup | Automatic signing, configurable via `Config/BundleId.xcconfig` |
| Self-hosted runner | `[self-hosted, macOS, ARM64, ios-builder]` on Mac mini |

## Build Dependencies

- Xcode 16+ (iOS 17 SDK, macOS 13 SDK)
- XcodeGen (installed via Homebrew)
- Swift Package Manager (included with Xcode/Swift)
- SwiftLint (optional, for linting)

## Project Structure

- `project.yml` — XcodeGen project definition
- `Strand/` — macOS app sources
- `StrandiOS/` — iOS app sources
- `StrandiOSShared/` — Shared iOS sources
- `Packages/` — Local Swift packages (WhoopProtocol, WhoopStore, etc.)
- `Config/BundleId.xcconfig` — Bundle ID prefix configuration
- `exportOptions.plist` — IPA export options

## Targets

| Target | Platform | Type | Scheme |
|---|---|---|---|
| Strand | macOS | Application | Strand |
| NOOPiOS | iOS | Application | NOOPiOS |
| StrandTests | macOS | Unit Test | Strand |
| NOOPWatch | watchOS | App | NOOPWatch |
| StrandiOSWidgets | iOS | Widget Extension | — |

## Environment Variables

| Variable | Purpose | Required for |
|---|---|---|
| `APPLE_DEVELOPER_TEAM_ID` | Code signing | Signed builds, TestFlight |
| `APP_STORE_CONNECT_API_KEY_ID` | TestFlight upload | TestFlight |
| `APP_STORE_CONNECT_API_ISSUER_ID` | TestFlight upload | TestFlight |
| `APP_STORE_CONNECT_API_KEY_CONTENT` | TestFlight upload | TestFlight |
| `BUNDLE_ID_PREFIX` | Bundle ID customization | Local builds |

## Version Management

- `MARKETING_VERSION` in `project.yml` (semantic version)
- `CURRENT_PROJECT_VERSION` in `project.yml` (build number)
- CI auto-increments `CURRENT_PROJECT_VERSION` on push to main
