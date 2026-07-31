#!/usr/bin/env bash
set -euo pipefail

# NOOP Bootstrap Script (macOS/Linux)
# Detects OS, validates SDKs, installs missing deps where possible

echo "=== NOOP Bootstrap ==="
echo "OS: $(uname -s) $(uname -r)"
echo ""

# --- Detect OS ---
OS=$(uname -s)
case "$OS" in
  Darwin*) PLATFORM="macos" ;;
  Linux*)  PLATFORM="linux" ;;
  MINGW*|MSYS*|CYGWIN*) PLATFORM="windows" ;;
  *) echo "Unsupported OS: $OS"; exit 1 ;;
esac
echo "Platform: $PLATFORM"

# --- Check Xcode (macOS only) ---
check_xcode() {
  if [ "$PLATFORM" = "macos" ]; then
    if xcode-select -p &>/dev/null; then
      echo "Xcode: $(xcodebuild -version 2>/dev/null | head -1)"
    else
      echo "Xcode: NOT FOUND"
      echo "Install Xcode from the Mac App Store"
      exit 1
    fi
  fi
}

# --- Check XcodeGen ---
check_xcodegen() {
  if command -v xcodegen &>/dev/null; then
    echo "XcodeGen: $(xcodegen --version 2>/dev/null | head -1)"
  else
    echo "XcodeGen: NOT FOUND"
    if [ "$PLATFORM" = "macos" ] && command -v brew &>/dev/null; then
      echo "Installing XcodeGen..."
      brew install xcodegen
    else
      echo "Install XcodeGen: https://github.com/yonaskolb/XcodeGen#installing"
    fi
  fi
}

# --- Check Swift ---
check_swift() {
  if command -v swift &>/dev/null; then
    echo "Swift: $(swift --version 2>&1 | head -1)"
  else
    echo "Swift: NOT FOUND (included with Xcode on macOS)"
    if [ "$PLATFORM" = "linux" ]; then
      echo "Install Swift: https://www.swift.org/install/linux/"
    fi
  fi
}

# --- Check git ---
if ! command -v git &>/dev/null; then
  echo "ERROR: git is required"
  exit 1
fi
echo "Git: $(git --version)"

# --- Run checks ---
check_xcode
check_xcodegen
check_swift

echo ""
echo "=== Generating Xcode project ==="

if [ -f "project.yml" ]; then
  xcodegen generate
  echo "Project generated: Strand.xcodeproj"
else
  echo "WARNING: project.yml not found"
fi

echo ""
echo "=== Resolving Swift Package dependencies ==="
if [ -d "Strand.xcodeproj" ]; then
  xcodebuild -resolvePackageDependencies \
    -project Strand.xcodeproj \
    -scheme Strand \
    -destination 'generic/platform=macOS' 2>/dev/null || true
  echo "SPM dependencies resolved"
fi

echo ""
echo "=== Bootstrap Complete ==="
echo "Run ./scripts/build.sh build to build the app"
