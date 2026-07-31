# NOOP Bootstrap Script (Windows PowerShell)
# NOOP is a native Apple platform app (Swift/XcodeGen).
# Windows developers can prepare everything except the final Xcode build.

$ErrorActionPreference = "Stop"

Write-Host "=== NOOP Bootstrap ===" -ForegroundColor Cyan
Write-Host "OS: Windows $([System.Environment]::OSVersion.Version)"
Write-Host ""

function Test-Command($cmd) {
    return [bool](Get-Command $cmd -ErrorAction SilentlyContinue)
}

# --- Check git ---
if (Test-Command "git") {
    Write-Host "Git: $(git --version)"
} else {
    Write-Host "ERROR: git is required" -ForegroundColor Red
    exit 1
}

# --- Check Swift (optional on Windows for SPM packages) ---
if (Test-Command "swift") {
    Write-Host "Swift: $(swift --version 2>&1 | Select-Object -First 1)"
} else {
    Write-Host "Swift: NOT FOUND" -ForegroundColor Yellow
    Write-Host "Install Swift: https://www.swift.org/install/windows/"
    Write-Host "(Optional: needed only for local Swift Package compilation)"
}

# --- XcodeGen ---
Write-Host "XcodeGen: Requires macOS (not available on Windows)" -ForegroundColor Yellow

# --- Info ---
Write-Host ""
Write-Host "NOTE: NOOP is a native Apple platform app (macOS + iOS)." -ForegroundColor Yellow
Write-Host "Windows developers can:" -ForegroundColor White
Write-Host "  - Clone and browse the Swift source code"
Write-Host "  - Run Swift Package tests (if Swift is installed)"
Write-Host "  - Submit changes via pull requests"
Write-Host "  - CI/CD builds on the Mac mini runner automatically"
Write-Host ""
Write-Host "iOS/macOS builds are handled by GitHub Actions on the self-hosted Mac mini." -ForegroundColor Green
Write-Host "No Mac hardware required for development." -ForegroundColor Green

Write-Host ""
Write-Host "=== Bootstrap Complete ===" -ForegroundColor Green
