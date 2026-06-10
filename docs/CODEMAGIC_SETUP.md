# CodeMagic Setup Guide for iOS Build

This guide explains how to set up CodeMagic to build the NOOP iOS app and upload it to TestFlight.

## Prerequisites

- CodeMagic account (free tier available for open source)
- Apple Developer account (paid, $99/year)
- App created in App Store Connect
- App Store Connect API key

## Step 1: Connect Your GitHub Repository

1. Sign up or log in to [CodeMagic](https://codemagic.io)
2. Click **Add app** > **Connect to GitHub**
3. Authorize CodeMagic to access your GitHub account
4. Select the `noop` repository
5. CodeMagic will scan and detect the `codemagic.yaml` file

## Step 2: Configure Environment Variables in CodeMagic

Go to your app in CodeMagic > **Settings** > **Environment variables** and add:

| Variable Name | Value | Group |
|---------------|-------|-------|
| `APPLE_DEVELOPER_TEAM_ID` | Your 10-char team ID (from Apple Developer portal) | All |
| `IOS_PROVISIONING_PROFILE_SPECIFIER` | Your provisioning profile name (e.g., `match AppStore com.noopapp.noop`) | All |
| `IOS_CODE_SIGN_IDENTITY` | `iPhone Distribution` | All |
| `APP_STORE_CONNECT_API_KEY_ID` | Key ID from App Store Connect (e.g., `ABC123XYZ`) | All |
| `APP_STORE_CONNECT_API_ISSUER_ID` | Issuer ID from App Store Connect (e.g., `12345678-1234-1234-1234-123456789012`) | All |
| `APP_STORE_CONNECT_API_KEY_CONTENT` | The content of your `.p8` key file (include BEGIN/END lines) | All |

**Important:** Set the group to "All" so these variables are available for all workflows.

## Step 3: Upload Code Signing Files

CodeMagic can manage your code signing certificates and provisioning profiles.

### Option A: Automatic Code Signing (Recommended)

1. In CodeMagic, go to your app > **Settings** > **Code signing**
2. Enable **Automatic code signing**
3. Enter your Apple Developer credentials
4. CodeMagic will automatically:
   - Create or fetch your distribution certificate
   - Create or fetch your App Store provisioning profile
   - Install them on the build machine

### Option B: Manual Code Signing

If you prefer manual control:

1. In CodeMagic, go to **Settings** > **Code signing** > **iOS code signing**
2. Upload your **Distribution certificate** (`.p12` file)
3. Upload your **Provisioning profile** (`.mobileprovision` file)
4. Enter the certificate password if it has one

To get these files:
- **Certificate**: Export from Keychain on a Mac (Keychain Access > Your certificate > Export)
- **Provisioning Profile**: Download from Apple Developer Portal > Profiles

## Step 4: Configure the Workflow

The `codemagic.yaml` file is already configured. It will:

1. Install XcodeGen
2. Generate the Xcode project from `project.yml`
3. Resolve Swift Package Manager dependencies
4. Build the iOS app for distribution
5. Export the IPA file
6. Upload to TestFlight

You can customize the workflow in CodeMagic UI if needed:
- Go to your app > **Workflows**
- Edit the `ios-build` workflow
- Adjust triggers, scripts, or publishing settings

## Step 5: Start Your First Build

1. In CodeMagic, go to your app
2. Click **Start new build**
3. Select the `ios-build` workflow
4. Select the branch (e.g., `main` or `develop`)
5. Click **Start build**

CodeMagic will:
- Clone your repository
- Run the scripts in `codemagic.yaml`
- Build the iOS app
- Upload to TestFlight

## Step 6: Monitor and Test

1. Watch the build progress in CodeMagic
2. Once complete, go to [App Store Connect](https://appstoreconnect.apple.com)
3. Navigate to **My Apps** > **NOOP** > **TestFlight**
4. You'll see the new build in **Internal Testing**
5. Install TestFlight on your iPhone and test the app

## Troubleshooting

### Build fails with "No suitable signing identity"

- Verify code signing is configured in CodeMagic Settings
- If using automatic signing, ensure your Apple Developer credentials are correct
- If using manual signing, verify the certificate and profile are valid

### Upload to TestFlight fails

- Check that the App Store Connect API key variables are set correctly
- Verify the API key has "App Manager" role
- Ensure the app exists in App Store Connect with bundle ID `com.noopapp.noop`

### "xcodegen: command not found"

- The workflow installs XcodeGen via Homebrew, but this can fail
- You can add a pre-built XcodeGen binary to your repository or use a different installation method

### "Package resolution failed"

- Ensure all Swift packages in `Packages/` are accessible
- Check that the package paths in `project.yml` are correct

## Comparing CodeMagic vs GitHub Actions

| Feature | CodeMagic | GitHub Actions |
|---------|-----------|----------------|
| Cost | Free tier limited, paid for more | Free for public repos |
| Setup | UI-based, easier | YAML-based, more control |
| Code signing | Built-in management | Manual setup required |
| Platform support | iOS, Android, Flutter | All platforms |
| Windows friendliness | Works from any OS | Works from any OS |

## Switching from GitHub Actions to CodeMagic

If you want to use CodeMagic instead of GitHub Actions:

1. Keep the `codemagic.yaml` file in your repository
2. Remove or disable the GitHub Actions workflow (`.github/workflows/ios-testflight.yml`)
3. Configure CodeMagic as described above
4. Push to GitHub will trigger CodeMagic builds instead

You can also use both:
- Use GitHub Actions for other CI/CD tasks (tests, linting)
- Use CodeMagic specifically for iOS/TestFlight builds

## Environment Variables Reference

Copy these values from your setup:

**From Apple Developer Portal:**
- `APPLE_DEVELOPER_TEAM_ID`: 10-character string (e.g., `ABCD123456`)

**From Code Signing Setup:**
- `IOS_PROVISIONING_PROFILE_SPECIFIER`: Profile name (e.g., `match AppStore com.noopapp.noop`)
- `IOS_CODE_SIGN_IDENTITY`: Usually `iPhone Distribution`

**From App Store Connect API Key:**
- `APP_STORE_CONNECT_API_KEY_ID`: Key ID (e.g., `ABC123XYZ`)
- `APP_STORE_CONNECT_API_ISSUER_ID`: Issuer ID (e.g., `12345678-1234-1234-1234-123456789012`)
- `APP_STORE_CONNECT_API_KEY_CONTENT`: Full `.p8` file content

## Next Steps

After successful setup:

1. **Enable auto-publishing**: Configure CodeMagic to automatically build on push to main/develop
2. **Add Android workflow**: Create a separate workflow in `codemagic.yaml` for Android builds
3. **Set up notifications**: Configure Slack/email notifications for build status
4. **Configure beta groups**: Add external testers in TestFlight for wider testing
