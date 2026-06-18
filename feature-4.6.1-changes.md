# Feature 4.6.1 vs Upstream (noop.fans/NoopApp/noop.git) Changes

## Branch Information
- **Current Branch**: feature/4.6.1
- **Comparison**: upstream/main...HEAD
- **Files Changed**: 50 files, 13,325 insertions(+), 4,546 deletions(-)

## iOS Build Changes

### App Group & Bundle Identifier Changes

#### StrandiOSShared/WidgetSnapshot.swift
```diff
- ?? "group.com.noopapp.noop"
+ ?? "group.com.evoveo.noop"
```

#### project.yml
```diff
- APP_GROUP_ID: group.com.noopapp.noop
+ APP_GROUP_ID: group.com.evoveo.noop

- PRODUCT_BUNDLE_IDENTIFIER: com.noopapp.noop
+ PRODUCT_BUNDLE_IDENTIFIER: com.evoveo.noop

- PRODUCT_BUNDLE_IDENTIFIER: com.evoveo.noops
+ PRODUCT_BUNDLE_IDENTIFIER: com.evoveo.noop
```

#### macOS Target Changes
- Removed `Data/AppleDemoSeeder.swift` from macOS target

### iOS App Icon
- Updated `StrandiOS/Resources/AltIcons/AppIcon.appiconset/Contents.json`
- Added new icon: `icon_10242.png` (148 KB)

### Localization
- Massive update to `Strand/Resources/Localizable.xcstrings` (11,082 lines changed)

### iOS UI Changes
- `Strand/Screens/LiveView.swift`: Added 2,073 lines (new UI components)
- `Strand/Screens/SettingsView.swift`: Added 41 lines

### iOS Build Configuration
- Added `.github/workflows/ios-testflight.yml` (135 lines) - TestFlight CI/CD
- Added `codemagic.yaml` (80 lines) - CodeMagic CI/CD configuration
- Added `exportOptions.plist` (16 lines) - iOS export options
- Updated `.github/workflows/android.yml` - Removed 5 lines
- Updated `.github/workflows/app-build.yml` - Removed 10 lines
- Updated `.github/workflows/swift-packages.yml` - Removed 5 lines

## Commits in feature/4.6.1 (vs upstream)

The current branch includes 270+ commits ahead of upstream/main, including:
- Initial import of NOOP/Strand codebase
- iOS app target with TestFlight CI/CD workflow
- CodeMagic CI/CD configuration for iOS TestFlight builds
- Bundle identifier updates from com.noopapp to com.evoveo
- App Store Connect integration
- Upstream sync workflow automation
- Smithery AI CLI skill addition
- Linux capture tools enhancements
- Many upstream sync merges from noop.fans/NoopApp/noop

## Non-iOS Changes (Not Relevant to TestFlight Build)

### Agent Skills
- Added smithery-ai-cli skill
- Updated skills-lock.json

### NoopLocalAccess Package
- `LocalAccessCore.swift`: Changed `productionBundleID` from `com.noopapp.noop` to `com.evoveo.noop`
- `DatabasePathResolverTests.swift`: Test changes

### Strand Core Modules
- `Strand/BLE/LiveState.swift`: Added 9 lines (re-added duplicate redactPii function)
- `Strand/Collect/RawHistoryArchive.swift`: Changed directory paths from `com.noopapp.noop` to `com.evoveo.noop`
- `Strand/Collect/StorePaths.swift`: Changed `productionBundleID` from `com.noopapp.noop` to `com.evoveo.noop`
- `Strand/Screens/LiveView.swift`: Added 2,073 lines (new UI components - opposite of local main comparison)
- `Strand/Screens/SettingsView.swift`: Added 41 lines (opposite of local main comparison)

### Linux Capture Tools (Major Expansion)
- Enhanced README.md (465 lines)
- Added comprehensive test suite:
  - `test_decode_features.py` (350 lines)
  - `test_whoop_frame.py` (305 lines)
  - `test_whoop_sync.py` (238 lines)
- Added analysis tools:
  - `analyze_command_responses.py` (70 lines)
  - `analyze_v26_waveform.py` (105 lines)
  - `decode_features.py` (275 lines)
  - `pair_probe.py` (53 lines)
- Added capture utilities:
  - `whoop_capture.py` (499 lines)
  - `whoop_sync.py` (1,027 lines)
  - `whoop_frame.py` (441 lines)
- Moved existing tools from `tools/` to `Tools/` directory
- Added `.gitignore` and `requirements.txt`

### GitHub Workflows
- Added `.github/workflows/sync-upstream.yml` (109 lines) - Upstream sync automation
- Added `.github/workflows/mirror-noop-releases.yml` (79 lines) - Release mirroring
- Updated existing workflows for CI/CD integration

### Android
- Added `android/.codegraph/codegraph.db` (8.9 MB database)
- Updated `android/app/src/main/java/com/noop/ble/WhoopBleClient.kt` (+8 lines)

### Documentation
- Updated `docs/BUILD.md`
- Updated `docs/CONTRIBUTING.md`
- Updated `docs/IOS.md`
- Updated `README.md`

### Configuration
- Updated `altstore-source.json`
- Updated `project.yml`
- Added `.codegraph/.gitignore` (16 lines)

### Local Scripts
- Added `sync-upstream.ps1` (96 lines) - PowerShell script for local upstream sync
- Added `feature-4.6.1-changes.md` (this file)

## Impact on TestFlight Build

### iOS-Specific Changes
When comparing to upstream/main, feature/4.6.1 includes significant iOS changes beyond just bundle identifiers:

1. **Bundle Identifier Rebranding** (`noopapp` → `evoveo`):
   - App Store/TestFlight identity: Different bundle ID means a different app
   - Widget data sharing: App group identifier change affects data sharing
   - App installation: Users install with `com.evoveo.noop` bundle ID

2. **iOS CI/CD Infrastructure**:
   - Added TestFlight workflow (`.github/workflows/ios-testflight.yml`)
   - Added CodeMagic configuration (`codemagic.yaml`)
   - Added export options (`exportOptions.plist`)
   - These enable automated TestFlight builds

3. **iOS App Icon**:
   - Updated app icon configuration
   - Added new 1024x1024 icon asset

4. **Localization**:
   - Massive localization update (11,082 lines changed in `Localizable.xcstrings`)

5. **iOS UI Enhancements**:
   - `LiveView.swift`: Added 2,073 lines of new UI components
   - `SettingsView.swift`: Added 41 lines

### Recommendation
When building from feature/4.6.1 for TestFlight:
- You're using the `com.evoveo.noop` bundle ID (not upstream's `com.noopapp.noop`)
- You have full CI/CD infrastructure for automated TestFlight deployments
- The app includes significant UI enhancements and localization updates
- Ensure your App Store Connect configuration uses `com.evoveo.noop` bundle ID
