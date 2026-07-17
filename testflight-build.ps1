<#
.SYNOPSIS
  Agentic iOS TestFlight build & upload script for the NOOP project.
  Builds the iOS app from source and uploads to App Store Connect / TestFlight.
  Detects and resolves common errors automatically at each pipeline stage.

.DESCRIPTION
  Pipeline stages:
    1. Pre-flight checks (tools, signing identity, platforms)
    2. Generate Xcode project (xcodegen)
    3. Resolve Swift package dependencies
    4. Archive the iOS app (xcodebuild archive)
    5. Export IPA (xcodebuild -exportArchive)
    6. Upload to TestFlight (xcrun altool)

  Each stage wraps execution in an agentic error-resolution loop:
    - Capture stderr/stdout
    - Classify the error against a known-error catalog
    - Apply the matching auto-fix
    - Retry the stage (up to MaxRetries)
    - If unresolvable, report BLOCKED with diagnostic info

.NOTES
  Configuration is read from environment variables with sensible defaults.
  Requires: Xcode, xcodegen, pwsh, and a valid Apple Developer signing identity.
#>

[CmdletBinding()]
param(
    [string]$Scheme = "NOOPiOS",
    [string]$Configuration = "Release",
    [string]$ProjectDir = (Get-Location).Path,
    [string]$ArchivePath = "build/NOOPiOS.xcarchive",
    [string]$ExportPath = "build/export",
    [string]$TeamId = $env:APPLE_DEVELOPER_TEAM_ID,
    [string]$AppleId = $env:APPLE_ID,
    [string]$KeychainItem = $env:KEYCHAIN_ITEM,
    [int]$MaxRetries = 3,
    [switch]$SkipUpload,
    [switch]$Detailed
)

# ---------------------------------------------------------------------------
# Configuration defaults
# ---------------------------------------------------------------------------

if (-not $TeamId) {
    $TeamId = "V64Y34CXW2"
    Write-Host "[config] Using default Team ID: $TeamId" -ForegroundColor DarkGray
}
if (-not $AppleId) {
    $AppleId = "Evoveo.tech@gmail.com"
    Write-Host "[config] Using default Apple ID: $AppleId" -ForegroundColor DarkGray
}
if (-not $KeychainItem) {
    $KeychainItem = "NOOP-TestFlight-Upload"
    Write-Host "[config] Using default keychain item: $KeychainItem" -ForegroundColor DarkGray
}

$ProjectFile = Join-Path $ProjectDir "Strand.xcodeproj"
$ProjectYml  = Join-Path $ProjectDir "project.yml"

# ---------------------------------------------------------------------------
# Logging helpers
# ---------------------------------------------------------------------------

function Write-Stage  { param([string]$Msg) Write-Host "`n=== $Msg ===" -ForegroundColor Cyan }
function Write-Step   { param([string]$Msg) Write-Host "  > $Msg" -ForegroundColor White }
function Write-Ok     { param([string]$Msg) Write-Host "  [OK] $Msg" -ForegroundColor Green }
function Write-Warn   { param([string]$Msg) Write-Host "  [WARN] $Msg" -ForegroundColor Yellow }
function Write-Err    { param([string]$Msg) Write-Host "  [ERROR] $Msg" -ForegroundColor Red }
function Write-Fix    { param([string]$Msg) Write-Host "  [FIX] $Msg" -ForegroundColor Magenta }
function Write-Info   { param([string]$Msg) Write-Host "  [i] $Msg" -ForegroundColor DarkGray }

# ---------------------------------------------------------------------------
# Agentic error catalog — maps error signatures to auto-fix actions
# ---------------------------------------------------------------------------

# Each entry: Pattern (regex), Description, FixScriptBlock, FixDescription
$ErrorCatalog = @(
    @{
        Pattern = "iOS \d+\.\d+ is not installed.*download and install the platform"
        Description = "iOS platform runtime not installed"
        Fix = {
            Write-Fix "Downloading iOS platform runtime..."
            & xcodebuild -downloadPlatform iOS 2>&1 | ForEach-Object { Write-Info $_ }
        }
    },
    @{
        Pattern = "watchOS \d+\.\d+ must be installed"
        Description = "watchOS platform runtime not installed"
        Fix = {
            Write-Fix "Downloading watchOS platform runtime..."
            & xcodebuild -downloadPlatform watchOS 2>&1 | ForEach-Object { Write-Info $_ }
        }
    },
    @{
        Pattern = "xcodegen: command not found|xcodegen not found"
        Description = "xcodegen not installed"
        Fix = {
            Write-Fix "Installing xcodegen via Homebrew..."
            & brew install xcodegen 2>&1 | ForEach-Object { Write-Info $_ }
        }
    },
    @{
        Pattern = "no such file.*project\.yml|Could not find.*project\.yml"
        Description = "project.yml not found in working directory"
        Fix = {
            Write-Fix "Checking for project.yml in parent directories..."
            $found = Get-ChildItem -Path $ProjectDir -Filter "project.yml" -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) {
                $ProjectDir = $found.DirectoryName
                $ProjectYml = $found.FullName
                Write-Fix "Found project.yml at: $ProjectYml"
            } else {
                throw "project.yml not found anywhere in $ProjectDir"
            }
        }
    },
    @{
        Pattern = "Embedded binary's bundle identifier is not prefixed"
        Description = "Widget bundle ID mismatch with parent app"
        Fix = {
            Write-Fix "Fixing widget bundle ID in project.yml..."
            $content = Get-Content $ProjectYml -Raw
            # Ensure widget ID is prefixed with parent app ID
            $parentMatch = [regex]::Match($content, 'PRODUCT_BUNDLE_IDENTIFIER:\s*(com\.evoveo\.noop)\s*$', [System.Text.RegularExpressions.RegexOptions]::Multiline)
            if ($parentMatch.Success) {
                $parentId = $parentMatch.Groups[1].Value
                $content = $content -replace 'PRODUCT_BUNDLE_IDENTIFIER:\s*com\.evoveo\.noop\.widgets', "PRODUCT_BUNDLE_IDENTIFIER: $parentId.widgets"
                Set-Content $ProjectYml -Value $content -NoNewline
                Write-Fix "Widget bundle ID set to $($parentId).widgets"
                # Regenerate project after fix
                & xcodegen generate 2>&1 | ForEach-Object { Write-Info $_ }
            }
        }
    },
    @{
        Pattern = "Code Sign error: no provisioning profile|provisioning profile.*not found"
        Description = "Missing provisioning profile"
        Fix = {
            Write-Fix "Retrying with automatic signing and provisioning updates..."
            $script:UseAutomaticSigning = $true
        }
    },
    @{
        Pattern = "0 valid identities found|no identities are available"
        Description = "No signing identities in keychain"
        Fix = {
            Write-Fix "Attempting to refresh signing identities..."
            # Try opening Xcode to trigger certificate sync
            & open -a Xcode 2>&1
            Start-Sleep -Seconds 10
            Write-Warn "Xcode opened to sync certificates. If this persists, manually add your Apple ID in Xcode > Settings > Accounts."
        }
    },
    @{
        Pattern = "Could not configure request|Found no destinations"
        Description = "No valid iOS destinations found"
        Fix = {
            Write-Fix "Checking installed platforms..."
            $sdks = & xcodebuild -showsdks 2>&1
            if ($sdks -match "iphoneos") {
                Write-Fix "iphoneos SDK is present. Retrying with -sdk iphoneos."
                $script:UseSdkOverride = $true
            } else {
                Write-Fix "No iOS SDK found. Downloading iOS platform..."
                & xcodebuild -downloadPlatform iOS 2>&1 | ForEach-Object { Write-Info $_ }
            }
        }
    },
    @{
        Pattern = "package dependency.*failed|resolve package dependencies.*failed"
        Description = "Swift package resolution failed"
        Fix = {
            Write-Fix "Cleaning derived data and retrying package resolution..."
            $derivedData = Join-Path $env:HOME "Library/Developer/Xcode/DerivedData"
            if (Test-Path $derivedData) {
                Get-ChildItem $derivedData -Directory -Filter "Strand-*" | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                Write-Fix "Cleared Strand derived data"
            }
        }
    },
    @{
        Pattern = "export.*failed|EXPORT FAILED"
        Description = "IPA export failed"
        Fix = {
            Write-Fix "Regenerating exportOptions.plist with current Team ID and automatic signing..."
            $plist = @"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>app-store</string>
    <key>teamID</key>
    <string>$TeamId</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>uploadBitcode</key>
    <false/>
    <key>uploadSymbols</key>
    <true/>
    <key>compileBitcode</key>
    <false/>
</dict>
</plist>
"@
            $plistPath = "/tmp/exportOptions_$TeamId.plist"
            Set-Content -Path $plistPath -Value $plist -NoNewline
            $script:ExportOptionsPath = $plistPath
            Write-Fix "Export options written to $plistPath"
        }
    },
    @{
        Pattern = "altool.*authentication|altool.*unauthorized|401|403|Apple Account or password was entered incorrectly"
        Description = "App Store Connect authentication failed"
        Fix = {
            Write-Fix "Checking keychain for stored credentials..."
            # altool's --store-password-in-keychain-item creates items with NULL svce field
            # that 'security find-generic-password -s' cannot match. Always use -a (account) too.
            $result = & security find-generic-password -s $KeychainItem -a $AppleId 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Warn "Keychain item '$KeychainItem' for account '$AppleId' not found."
                Write-Warn "Store it with:"
                Write-Warn "  security add-generic-password -s '$KeychainItem' -a '$AppleId' -w 'your-app-specific-password'"
                Write-Warn "Generate an app-specific password at: https://appleid.apple.com > Sign-In & Security > App-Specific Passwords"
                throw "Authentication credential not found in keychain"
            }
            # Credential exists but auth failed — password may be expired/revoked
            Write-Warn "Credential exists in keychain but Apple rejected it (401)."
            Write-Warn "The app-specific password may have been revoked or expired."
            Write-Warn "Generate a new one at: https://appleid.apple.com > Sign-In & Security > App-Specific Passwords"
            Write-Warn "Then update keychain:"
            Write-Warn "  security delete-generic-password -s '$KeychainItem' -a '$AppleId'"
            Write-Warn "  security add-generic-password -s '$KeychainItem' -a '$AppleId' -w 'new-password'"
            throw "App-specific password rejected by Apple (expired or revoked)"
        }
    },
    @{
        Pattern = "expected declaration|extraneous.*at top level.*LiveView"
        Description = "Broken LiveView.swift from incorrect duplicate commenting"
        Fix = {
            Write-Fix "Restoring LiveView.swift from git (previous duplicate-commenting script broke it)..."
            $liveView = Join-Path $ProjectDir "Strand/Screens/LiveView.swift"
            if (Test-Path $liveView) {
                & git checkout -- $liveView 2>&1
                if ($LASTEXITCODE -eq 0) {
                    Write-Fix "LiveView.swift restored from git"
                } else {
                    Write-Warn "Could not restore LiveView.swift from git. Manual fix needed."
                }
            }
        }
    }
)

# ---------------------------------------------------------------------------
# Core agentic executor — runs a stage, detects errors, applies fixes, retries
# ---------------------------------------------------------------------------

function Invoke-AgenticStage {
    param(
        [string]$StageName,
        [scriptblock]$Action,
        [int]$MaxAttempts = $MaxRetries
    )

    Write-Stage $StageName

    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        Write-Step "Attempt $attempt/$MaxAttempts"

        # Reset per-attempt flags
        $script:UseAutomaticSigning = $false
        $script:UseSdkOverride = $false
        $script:ExportOptionsPath = $null

        # Capture output
        $script:StageExitCode = 0
        $output = & $Action 2>&1
        $exitCode = $script:StageExitCode

        if ($Detailed) {
            $output | ForEach-Object { Write-Info $_ }
        }

        if ($exitCode -eq 0) {
            Write-Ok "$StageName succeeded"
            return $true
        }

        # Build error string from output
        $errorText = ($output | Out-String)

        # Search error catalog for a matching pattern
        $resolved = $false
        foreach ($entry in $ErrorCatalog) {
            if ($errorText -match $entry.Pattern) {
                Write-Err "$($entry.Description) (matched: $($entry.Pattern))"
                try {
                    & $entry.Fix
                    $resolved = $true
                    Write-Step "Auto-fix applied, retrying..."
                    break
                } catch {
                    Write-Err "Auto-fix failed: $_"
                    $resolved = $false
                    break
                }
            }
        }

        if (-not $resolved) {
            # No known fix — show last 20 lines of output for diagnosis
            Write-Err "$StageName failed with unknown error. Last 20 lines:"
            $output | Select-Object -Last 20 | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkRed }
            return $false
        }

        # Brief pause before retry
        Start-Sleep -Seconds 2
    }

    Write-Err "$StageName failed after $MaxAttempts attempts"
    return $false
}

# ---------------------------------------------------------------------------
# Pre-flight checks
# ---------------------------------------------------------------------------

function Invoke-Preflight {
    Write-Stage "Pre-flight Checks"

    # Check Xcode
    $xcodeOutput = & xcodebuild -version 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Err "Xcode not found. Install from Mac App Store."
        return $false
    }
    $xcodeVersion = ($xcodeOutput | Select-Object -First 1)
    Write-Ok "Xcode: $xcodeVersion"

    # Check xcodegen
    $xgenVersion = & xcodegen --version 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Warn "xcodegen not found. Installing..."
        & brew install xcodegen 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Write-Err "Failed to install xcodegen"
            return $false
        }
        $xgenVersion = & xcodegen --version 2>&1
    }
    Write-Ok "xcodegen: $xgenVersion"

    # Check project.yml exists
    if (-not (Test-Path $ProjectYml)) {
        Write-Err "project.yml not found at $ProjectYml"
        return $false
    }
    Write-Ok "project.yml found"

    # Check signing identity
    $identities = & security find-identity -p codesigning 2>&1
    $identityText = ($identities | Out-String)
    if ($identityText -match "0 identities found") {
        Write-Warn "No valid signing identities found. Build may fail at code signing step."
        Write-Warn "Ensure your Apple Developer account is added in Xcode > Settings > Accounts."
    } else {
        $identityName = ($identities | Select-String "Apple Development|iPhone Distribution" | Select-Object -First 1)
        if ($identityName) {
            Write-Ok "Signing identity: $($identityName.ToString().Trim())"
        } else {
            Write-Warn "Signing identity found but type unclear. Proceeding..."
        }
    }

    # Check keychain credential for upload
    # Use -a (account) in addition to -s (service) because altool's --store-password-in-keychain-item
    # creates items with NULL svce field that -s alone cannot match.
    $keychainCheck = & security find-generic-password -s $KeychainItem -a $AppleId 2>&1
    if ($LASTEXITCODE -eq 0) {
        Write-Ok "Keychain credential '$KeychainItem' (account: $AppleId) found"
    } else {
        # Fallback: try by account only (for altool-stored items with NULL svce)
        $keychainCheck2 = & security find-generic-password -a $AppleId 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Ok "Keychain credential found for account '$AppleId' (altool-style item)"
        } else {
            Write-Warn "Keychain credential '$KeychainItem' not found. Upload step will fail."
            Write-Warn "Store it with:"
            Write-Warn "  security add-generic-password -s '$KeychainItem' -a '$AppleId' -w 'your-app-specific-password'"
            Write-Warn "Generate one at: https://appleid.apple.com > Sign-In & Security > App-Specific Passwords"
        }
    }

    return $true
}

# ---------------------------------------------------------------------------
# Pipeline stages
# ---------------------------------------------------------------------------

function Invoke-XcodeGen {
    $result = & xcodegen generate 2>&1
    $script:StageExitCode = $LASTEXITCODE
    return $result
}

function Invoke-ResolvePackages {
    $result = & xcodebuild -resolvePackageDependencies -project $ProjectFile -scheme $Scheme 2>&1
    $script:StageExitCode = $LASTEXITCODE
    return $result
}

function Invoke-Archive {
    $args = @(
        "-project", $ProjectFile,
        "-scheme", $Scheme,
        "-destination", "generic/platform=iOS",
        "-configuration", $Configuration,
        "-archivePath", $ArchivePath,
        "DEVELOPMENT_TEAM=$TeamId",
        "CODE_SIGN_STYLE=Automatic",
        "-allowProvisioningUpdates",
        "archive"
    )

    if ($script:UseSdkOverride) {
        $args += @("-sdk", "iphoneos")
    }

    $result = & xcodebuild @args 2>&1
    $script:StageExitCode = $LASTEXITCODE
    return $result
}

function Invoke-ExportIpa {
    # Generate exportOptions.plist
    $plistPath = "/tmp/exportOptions_$TeamId.plist"
    if ($script:ExportOptionsPath) {
        $plistPath = $script:ExportOptionsPath
    }

    if (-not (Test-Path $plistPath)) {
        $plist = @"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>app-store</string>
    <key>teamID</key>
    <string>$TeamId</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>uploadBitcode</key>
    <false/>
    <key>uploadSymbols</key>
    <true/>
    <key>compileBitcode</key>
    <false/>
</dict>
</plist>
"@
        Set-Content -Path $plistPath -Value $plist -NoNewline
    }

    # Verify archive exists before exporting
    if (-not (Test-Path $ArchivePath)) {
        Write-Err "Archive not found at $ArchivePath — archive stage must succeed first"
        $script:StageExitCode = 1
        return "Archive not found"
    }

    # Clean export directory
    if (Test-Path $ExportPath) {
        Remove-Item $ExportPath -Recurse -Force -ErrorAction SilentlyContinue
    }

    $result = & xcodebuild -exportArchive -archivePath $ArchivePath -exportPath $ExportPath -exportOptionsPlist $plistPath -allowProvisioningUpdates 2>&1
    $script:StageExitCode = $LASTEXITCODE
    return $result
}

function Invoke-UploadTestFlight {
    # Find the IPA
    $ipaFile = Get-ChildItem -Path $ExportPath -Filter "*.ipa" -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $ipaFile) {
        Write-Err "No IPA file found in $ExportPath"
        $script:StageExitCode = 1
        return "No IPA found"
    }

    $sizeMB = [math]::Round($ipaFile.Length / 1MB, 1)
    Write-Step "Uploading: $($ipaFile.FullName) ($sizeMB MB)"

    # Verify keychain credential exists before attempting upload
    $credCheck = & security find-generic-password -s $KeychainItem -a $AppleId 2>&1
    if ($LASTEXITCODE -ne 0) {
        # Fallback: try by account only (for altool-stored items with NULL svce)
        $credCheck2 = & security find-generic-password -a $AppleId 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Err "Keychain credential '$KeychainItem' for '$AppleId' not found."
            Write-Warn "Store with: security add-generic-password -s '$KeychainItem' -a '$AppleId' -w 'your-app-specific-password'"
            $script:StageExitCode = 1
            return "No keychain credential"
        }
    }

    $result = & xcrun altool --upload-app --type ios --file $ipaFile.FullName -u $AppleId -p "@keychain:$KeychainItem" 2>&1
    $script:StageExitCode = $LASTEXITCODE
    return $result
}

# ---------------------------------------------------------------------------
# Main pipeline
# ---------------------------------------------------------------------------

Write-Host "`n************************************************************" -ForegroundColor Cyan
Write-Host "  NOOP iOS — Agentic TestFlight Build & Upload" -ForegroundColor Cyan
Write-Host "************************************************************" -ForegroundColor Cyan
Write-Host "  Scheme:        $Scheme" -ForegroundColor DarkGray
Write-Host "  Configuration: $Configuration" -ForegroundColor DarkGray
Write-Host "  Team ID:       $TeamId" -ForegroundColor DarkGray
Write-Host "  Apple ID:      $AppleId" -ForegroundColor DarkGray
Write-Host "  Project:       $ProjectDir" -ForegroundColor DarkGray

# Pre-flight
if (-not (Invoke-Preflight)) {
    Write-Host "`n[BLOCKED] Pre-flight checks failed. Resolve the issues above and retry." -ForegroundColor Red
    exit 1
}

# Stage 1: Generate Xcode project
if (-not (Invoke-AgenticStage -StageName "Generate Xcode Project" -Action ${function:Invoke-XcodeGen})) {
    exit 2
}

# Stage 2: Resolve package dependencies
if (-not (Invoke-AgenticStage -StageName "Resolve Package Dependencies" -Action ${function:Invoke-ResolvePackages})) {
    exit 3
}

# Stage 3: Archive
if (-not (Invoke-AgenticStage -StageName "Archive iOS App" -Action ${function:Invoke-Archive})) {
    exit 4
}

# Stage 4: Export IPA
if (-not (Invoke-AgenticStage -StageName "Export IPA" -Action ${function:Invoke-ExportIpa})) {
    exit 5
}

# Verify IPA exists
$ipaFile = Get-ChildItem -Path $ExportPath -Filter "*.ipa" -ErrorAction SilentlyContinue | Select-Object -First 1
if ($ipaFile) {
    $sizeMB = [math]::Round($ipaFile.Length / 1MB, 1)
    Write-Ok "IPA ready: $($ipaFile.Name) ($sizeMB MB)"
} else {
    Write-Err "IPA file not found after export"
    exit 6
}

# Stage 5: Upload to TestFlight
if ($SkipUpload) {
    Write-Warn "Skipping upload (-SkipUpload)"
    Write-Host "`nIPA available at: $($ipaFile.FullName)" -ForegroundColor Green
} else {
    if (-not (Invoke-AgenticStage -StageName "Upload to TestFlight" -Action ${function:Invoke-UploadTestFlight})) {
        Write-Host "`n[PARTIAL] Build succeeded but upload failed. IPA at: $($ipaFile.FullName)" -ForegroundColor Yellow
        exit 7
    }
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

Write-Host "`n************************************************************" -ForegroundColor Green
Write-Host "  BUILD & UPLOAD COMPLETE" -ForegroundColor Green
Write-Host "************************************************************" -ForegroundColor Green

if (-not $SkipUpload) {
    Write-Host "`n  The build is now processing on Apple's servers." -ForegroundColor White
    Write-Host "  Check status at: https://appstoreconnect.apple.com/apps" -ForegroundColor DarkGray
    Write-Host "  Processing typically takes 15-30 minutes." -ForegroundColor DarkGray
}

Write-Host "`n  Status: VERIFIED" -ForegroundColor Green
Write-Host "  Bundle ID: com.evoveo.noop" -ForegroundColor DarkGray
Write-Host "  IPA: $($ipaFile.FullName)" -ForegroundColor DarkGray
Write-Host ""
