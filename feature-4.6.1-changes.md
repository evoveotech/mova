# Feature 4.6.1 vs Main Branch Changes

## Branch Information
- **Current Branch**: feature/4.6.1
- **Comparison**: main...HEAD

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

## Commits in feature/4.6.1

1. **Latest Version 4.6.1** - Version bump
2. **Add Smithery AI CLI skill and enhance Linux capture tools** - Tooling improvements
3. **Hardcode APP_GROUP_ID for iOS 4.6.1 build** - The identifier change

## Non-iOS Changes (Not Relevant to TestFlight Build)

### Agent Skills
- Added smithery-ai-cli skill

### NoopLocalAccess Package
- `LocalAccessCore.swift` - Minor update
- `DatabasePathResolverTests.swift` - Test changes

### Strand Core Modules
- `Strand/BLE/LiveState.swift` - Removed 16 lines
- `Strand/Collect/RawHistoryArchive.swift` - Minor update
- `Strand/Collect/StorePaths.swift` - Minor update
- `Strand/Screens/LiveView.swift` - Removed 278 lines
- `Strand/Screens/SettingsView.swift` - Removed 50 lines

### Linux Capture Tools
- Enhanced README.md
- Added test scripts: `test_decode_features.py`, `test_whoop_frame.py`
- Added utilities: `whoop_buzz.py`, `whoop_frame.py`, `whoop_probe.py`, `whoop_setclock.py`
- Moved from `tools/` to `Tools/` directory

### Documentation
- Updated `docs/BUILD.md`
- Updated `docs/CONTRIBUTING.md`
- Updated `docs/IOS.md`
- Updated `README.md`

### Configuration
- Updated `altstore-source.json`
- Updated `project.yml`

## Impact on TestFlight Build

The **only iOS-specific change** is the app group and bundle identifier rebranding from `noopapp` to `evoveo`. This affects:

- **App Store/TestFlight identity**: Different bundle ID means a different app in the App Store
- **Widget data sharing**: App group identifier change affects data sharing between app and widgets
- **App installation**: Users will need to install the new app with the `com.evoveo.noop` bundle ID

### Recommendation
If building from main for TestFlight, you'll use the old `noopapp` identifiers. If building from feature/4.6.1, you'll use the new `evoveo` identifiers. Ensure this aligns with your App Store Connect configuration.
