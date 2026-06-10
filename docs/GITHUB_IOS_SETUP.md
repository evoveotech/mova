# GitHub Actions iOS TestFlight Setup

This document explains how to configure GitHub Actions to build the iOS app and upload it to TestFlight.

## Prerequisites

1. **Apple Developer Account** - You must have a paid Apple Developer account
2. **GitHub Repository** - Your NOOP repository on GitHub
3. **App in App Store Connect** - Create an app record in App Store Connect for NOOP

## Step 1: Create App Store Connect API Key

You need to create an App Store Connect API key to allow GitHub Actions to upload builds to TestFlight.

1. Go to [App Store Connect > Users and Access > Keys](https://appstoreconnect.apple.com/access/api)
2. Click "Create API Key"
3. Select "App Manager" role
4. Give it a name (e.g., "GitHub Actions")
5. Click "Generate"
6. **Important**: Download the `.p8` key file immediately - you won't be able to download it again
7. Note down:
   - **Key ID** (shown in the list, e.g., `ABC123XYZ`)
   - **Issuer ID** (shown at the top of the Keys page, e.g., `12345678-1234-1234-1234-123456789012`)

## Step 2: Configure GitHub Secrets

Go to your GitHub repository: **Settings > Secrets and variables > Actions > New repository secret**

Add the following secrets:

| Secret Name | Value |
|-------------|-------|
| `APPLE_DEVELOPER_TEAM_ID` | Your Apple Developer Team ID (10-character alphanumeric string, found in Apple Developer portal under Membership) |
| `IOS_PROVISIONING_PROFILE_SPECIFIER` | Your iOS provisioning profile name (e.g., `match AppStore com.noopapp.noop`) |
| `IOS_CODE_SIGN_IDENTITY` | Usually `iPhone Distribution` or your specific signing identity |
| `APP_STORE_CONNECT_API_KEY_ID` | The Key ID from Step 1 (e.g., `ABC123XYZ`) |
| `APP_STORE_CONNECT_API_ISSUER_ID` | The Issuer ID from Step 1 (e.g., `12345678-1234-1234-1234-123456789012`) |
| `APP_STORE_CONNECT_API_KEY_CONTENT` | The content of your `.p8` key file (open it in a text editor and paste the entire content including `-----BEGIN PRIVATE KEY-----` and `-----END PRIVATE KEY-----`) |

## Step 3: Create App in App Store Connect

1. Go to [App Store Connect](https://appstoreconnect.apple.com)
2. Click "My Apps" > "+"
3. Fill in the app information:
   - **Platform**: iOS
   - **Name**: NOOP
   - **Bundle ID**: com.noopapp.noop
   - **SKU**: noop-ios
4. Complete the app setup (pricing, availability, etc.)
5. Add your Apple Developer account as a tester in TestFlight

## Step 4: Create Provisioning Profile

You need a distribution provisioning profile for the app.

### Option A: Using Xcode (Recommended for initial setup)

1. Open Xcode on your Mac
2. Open the generated `Strand.xcodeproj` (run `xcodegen generate` first)
3. Select the `StrandiOS` target
4. Go to "Signing & Capabilities"
5. Enable "Automatically manage signing"
6. Select your Apple Developer team
7. Xcode will create the necessary provisioning profile and certificate

### Option B: Using fastlane match (For team collaboration)

If you're using fastlane match for certificate management:

```bash
cd ios
fastlane match appstore com.noopapp.noop
```

Then set `IOS_PROVISIONING_PROFILE_SPECIFIER` to the profile name (e.g., `match AppStore com.noopapp.noop`).

## Step 5: Trigger the Workflow

Once all secrets are configured:

1. Push your changes to GitHub
2. Go to the "Actions" tab in your repository
3. Select "Build and Upload iOS to TestFlight"
4. Click "Run workflow" to trigger it manually, or push to `main`/`develop` branch

The workflow will:
1. Install XcodeGen and generate the Xcode project
2. Resolve Swift Package Manager dependencies
3. Build the iOS app for distribution
4. Export the IPA file
5. Upload to TestFlight using the App Store Connect API

## Troubleshooting

### Build fails with code signing errors

- Verify your `APPLE_DEVELOPER_TEAM_ID` is correct
- Ensure the provisioning profile exists and matches the bundle ID `com.noopapp.noop`
- Check that the certificate is valid and not expired

### Upload to TestFlight fails

- Verify the App Store Connect API key has "App Manager" role
- Ensure the app exists in App Store Connect with the correct bundle ID
- Check that the API key content is correctly formatted (include the BEGIN/END lines)

### "No suitable application records were found"

- Make sure you've created the app in App Store Connect before uploading
- Verify the bundle ID in `project.yml` matches the one in App Store Connect

## Local Testing

To test the build locally before pushing to GitHub:

```bash
# Generate the Xcode project
xcodegen generate

# Build for iOS
xcodebuild \
  -project Strand.xcodeproj \
  -scheme StrandiOS \
  -destination 'generic/platform=iOS' \
  -configuration Release \
  -archivePath build/StrandiOS.xcarchive \
  DEVELOPMENT_TEAM="YOUR_TEAM_ID" \
  PROVISIONING_PROFILE_SPECIFIER="YOUR_PROFILE_NAME" \
  CODE_SIGN_IDENTITY="iPhone Distribution" \
  archive

# Export IPA
xcodebuild \
  -exportArchive \
  -archivePath build/StrandiOS.xcarchive \
  -exportPath build/export \
  -exportOptionsPlist exportOptions.plist
```

The resulting IPA will be at `build/export/StrandiOS.ipa`.
