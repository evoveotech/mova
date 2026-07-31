#!/usr/bin/env bash
set -euo pipefail

# NOOP Build Script (macOS/Linux)
# Usage: ./scripts/build.sh [build|test|lint|package|release]

COMMAND="${1:-build}"

case "$COMMAND" in
  build)
    echo "=== Building NOOP ==="
    if [ ! -f "Strand.xcodeproj" ]; then
      echo "==> Generating Xcode project"
      xcodegen generate
    fi
    echo "==> Building macOS app (Strand)"
    xcodebuild -scheme Strand \
      -configuration Debug \
      -destination 'generic/platform=macOS' \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
      build
    echo "=== Build Complete ==="
    ;;

  test)
    echo "=== Running Tests ==="
    if [ ! -f "Strand.xcodeproj" ]; then
      xcodegen generate
    fi
    xcodebuild -scheme Strand \
      -configuration Debug \
      -destination 'platform=macOS' \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
      test
    ;;

  lint)
    echo "=== Linting (Swift) ==="
    if command -v swiftlint &>/dev/null; then
      swiftlint lint --strict
    else
      echo "SwiftLint not installed. Install: brew install swiftlint"
    fi
    ;;

  package)
    echo "=== Packaging NOOP (unsigned) ==="
    if [ ! -f "Strand.xcodeproj" ]; then
      xcodegen generate
    fi
    xcodebuild -scheme Strand \
      -configuration Release \
      -destination 'generic/platform=macOS' \
      -archivePath build/Strand.xcarchive \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
      archive
    echo "Archive: build/Strand.xcarchive"
    ;;

  release)
    echo "=== Release Build (signed, requires macOS + signing) ==="
    if [ -z "${APPLE_DEVELOPER_TEAM_ID:-}" ]; then
      echo "ERROR: APPLE_DEVELOPER_TEAM_ID environment variable required"
      exit 1
    fi
    if [ ! -f "Strand.xcodeproj" ]; then
      xcodegen generate
    fi
    # iOS archive
    xcodebuild -scheme NOOPiOS \
      -configuration Release \
      -destination 'generic/platform=iOS' \
      -archivePath build/NOOPiOS.xcarchive \
      DEVELOPMENT_TEAM="$APPLE_DEVELOPER_TEAM_ID" \
      CODE_SIGN_STYLE=Automatic \
      archive
    # Export IPA
    xcodebuild -exportArchive \
      -archivePath build/NOOPiOS.xcarchive \
      -exportPath build/export \
      -exportOptionsPlist exportOptions.plist
    echo "IPA: build/export/*.ipa"
    ;;

  *)
    echo "Usage: $0 [build|test|lint|package|release]"
    exit 1
    ;;
esac
