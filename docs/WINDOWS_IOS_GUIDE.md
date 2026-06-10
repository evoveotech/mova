# Windows Guide: Build iOS App and Upload to TestFlight

Since iOS development requires macOS, you'll use GitHub Actions to build your app on Apple's infrastructure and upload to TestFlight. This guide is specifically for Windows users.

## Prerequisites

- Windows PC with Git installed
- Apple Developer account (paid, $99/year)
- GitHub account with repository access
- NOOP repository cloned locally

## Step 1: Create App Store Connect API Key (on any device)

You can do this from any web browser (Windows, Mac, or mobile).

1. Go to [App Store Connect](https://appstoreconnect.apple.com) and sign in
2. Navigate to **Users and Access** > **Keys** (in the sidebar)
3. Click **Create API Key**
4. Fill in:
   - **Name**: `GitHub Actions` (or any name you prefer)
   - **Access**: Select **App Manager** role
5. Click **Generate**
6. **CRITICAL**: Download the `.p8` key file immediately - you won't see it again
7. Note down these values (you'll need them later):
   - **Key ID**: Displayed in the list (e.g., `ABC123XYZ`)
   - **Issuer ID**: Displayed at the top of the Keys page (e.g., `12345678-1234-1234-1234-123456789012`)

## Step 2: Create the App in App Store Connect

1. In App Store Connect, go to **My Apps** > **+**
2. Fill in the app details:
   - **Platform**: iOS
   - **Name**: `NOOP`
   - **Bundle ID**: `com.noopapp.noop`
   - **SKU**: `noop-ios`
3. Click **Create**
4. Complete the required information:
   - Pricing and availability
   - App information (age rating, etc.)
5. Add yourself as an internal tester in **TestFlight** > **Internal Testing**

## Step 3: Get Your Apple Developer Team ID

1. Go to [Apple Developer Portal](https://developer.apple.com/account)
2. Sign in with your Apple Developer account
3. Click **Membership** in the sidebar
4. Look for **Team ID** - it's a 10-character alphanumeric string (e.g., `ABCD123456`)
5. Copy this - you'll need it for GitHub secrets

## Step 4: Set Up Code Signing (Requires Access to a Mac)

Since you're on Windows, you have two options:

### Option A: Use a Mac (Recommended for initial setup)

You'll need one-time access to a Mac (friend's Mac, work Mac, or Mac in the Cloud):

1. Clone your repository on the Mac
2. Install XcodeGen: `brew install xcodegen`
3. Generate the Xcode project: `xcodegen generate`
4. Open `Strand.xcodeproj` in Xcode
5. Select the `StrandiOS` target
6. Go to **Signing & Capabilities** tab
7. Check **Automatically manage signing**
8. Select your Apple Developer team
9. Xcode will create:
   - iOS Distribution certificate
   - App Store provisioning profile
10. Note the **Provisioning Profile name** (shown in Xcode, e.g., `iOS Team Provisioning Profile: com.noopapp.noop`)

### Option B: Use fastlane match (For teams without Mac access)

If you have team members with Macs, they can set up fastlane match to share certificates:

```bash
# On a Mac with fastlane installed
cd /path/to/noop
fastlane match appstore com.noopapp.noop
```

This will create a shared provisioning profile that GitHub Actions can use.

## Step 5: Configure GitHub Secrets

On your Windows machine:

1. Open your repository on GitHub
2. Go to **Settings** > **Secrets and variables** > **Actions**
3. Click **New repository secret** and add each:

| Secret Name | Value |
|-------------|-------|
| `APPLE_DEVELOPER_TEAM_ID` | Your Team ID from Step 3 (e.g., `ABCD123456`) |
| `IOS_PROVISIONING_PROFILE_SPECIFIER` | Profile name from Step 4 (e.g., `match AppStore com.noopapp.noop` or `iOS Team Provisioning Profile: com.noopapp.noop`) |
| `IOS_CODE_SIGN_IDENTITY` | `iPhone Distribution` (or your specific identity) |
| `APP_STORE_CONNECT_API_KEY_ID` | Key ID from Step 1 (e.g., `ABC123XYZ`) |
| `APP_STORE_CONNECT_API_ISSUER_ID` | Issuer ID from Step 1 (e.g., `12345678-1234-1234-1234-123456789012`) |
| `APP_STORE_CONNECT_API_KEY_CONTENT` | Open the `.p8` file in Notepad and paste the entire content including `-----BEGIN PRIVATE KEY-----` and `-----END PRIVATE KEY-----` |

## Step 6: Push Your Changes to GitHub

On your Windows machine:

1. Open Git Bash or Command Prompt
2. Navigate to your repository:
   ```bash
   cd c:\Users\hardi\IdeaProjects\noop
   ```
3. Commit the new files:
   ```bash
   git add .
   git commit -m "Add iOS app target and GitHub Actions workflow"
   ```
4. Push to GitHub:
   ```bash
   git push origin main
   ```

## Step 7: Trigger the Build

Once pushed:

1. Go to your repository on GitHub
2. Click the **Actions** tab
3. Select **Build and Upload iOS to TestFlight** workflow
4. Click **Run workflow** > **Run workflow** (or it will auto-trigger on push to main/develop)
5. Watch the build progress in real-time

The workflow will:
- Run on a macOS runner (GitHub provides this)
- Install XcodeGen and generate the Xcode project
- Resolve Swift Package Manager dependencies
- Build the iOS app with your code signing
- Export the IPA file
- Upload to TestFlight using your API key

## Step 8: Test in TestFlight

1. After the workflow completes, go to [App Store Connect](https://appstoreconnect.apple.com)
2. Navigate to **My Apps** > **NOOP** > **TestFlight**
3. You'll see your new build in **Internal Testing**
4. Install TestFlight on your iPhone (from App Store)
5. Accept the test invitation in TestFlight
6. Install and test the app

## Troubleshooting from Windows

### Workflow fails with "No suitable signing identity"

- Ensure you completed Step 4 (code signing setup on a Mac)
- Verify `APPLE_DEVELOPER_TEAM_ID` is correct
- Check that the provisioning profile exists in Apple Developer Portal

### Upload fails with "Invalid API key"

- Verify the API key ID and Issuer ID are correct
- Ensure the API key content includes the BEGIN/END lines
- Check that the API key has "App Manager" role

### "App not found in App Store Connect"

- Make sure you created the app in App Store Connect (Step 2)
- Verify the bundle ID matches exactly: `com.noopapp.noop`

## Local Testing (Requires Mac)

If you have access to a Mac and want to test the build locally before pushing:

```bash
# On the Mac
cd /path/to/noop
brew install xcodegen
xcodegen generate

# Build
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

# Export
xcodebuild \
  -exportArchive \
  -archivePath build/StrandiOS.xcarchive \
  -exportPath build/export \
  -exportOptionsPlist exportOptions.plist
```

## Summary

As a Windows user, your workflow is:
1. Make code changes on Windows
2. Push to GitHub
3. GitHub Actions builds on macOS automatically
4. Download and test from TestFlight on your iPhone

You only need Mac access once for initial code signing setup. After that, everything works from Windows via GitHub Actions.
