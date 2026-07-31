# NOOP Build Script (Windows PowerShell)
# NOOP is a native Apple platform app. Windows can't build Xcode targets.
# This script helps prepare and validate the repo on Windows.

$ErrorActionPreference = "Stop"
$Command = if ($args[0]) { $args[0] } else { "build" }

switch ($Command) {
    "build" {
        Write-Host "=== NOOP Build ===" -ForegroundColor Cyan
        Write-Host "NOTE: NOOP is a native Apple platform app (Swift/Xcode)." -ForegroundColor Yellow
        Write-Host "Xcode builds require macOS. Use CI/CD for builds." -ForegroundColor White
        Write-Host ""
        Write-Host "Push to main to trigger automatic build on the Mac mini runner." -ForegroundColor Green
        Write-Host "Or trigger manually: GitHub -> Actions -> Build (macOS + iOS) -> Run workflow" -ForegroundColor White
    }
    "test" {
        Write-Host "=== Running Swift Package Tests ===" -ForegroundColor Cyan
        if (Test-Path "Packages") {
            Get-ChildItem -Path "Packages" -Directory | ForEach-Object {
                $pkgPath = $_.FullName
                if (Test-Path "$pkgPath\Package.swift") {
                    Write-Host "Testing: $($_.Name)"
                    Push-Location $pkgPath
                    swift test 2>&1 | Write-Host
                    Pop-Location
                }
            }
        } else {
            Write-Host "No Packages directory found." -ForegroundColor Yellow
        }
    }
    "lint" {
        Write-Host "=== Linting ===" -ForegroundColor Cyan
        Write-Host "SwiftLint requires macOS. Use CI/CD for linting." -ForegroundColor Yellow
    }
    "package" {
        Write-Host "=== Package ===" -ForegroundColor Cyan
        Write-Host "Packaging requires macOS. Use CI/CD." -ForegroundColor Yellow
    }
    "release" {
        Write-Host "=== Release ===" -ForegroundColor Cyan
        Write-Host "Release builds require macOS + signing. Use CI/CD." -ForegroundColor Yellow
        Write-Host "Push to main or trigger: GitHub -> Actions -> Release iOS -> Run workflow" -ForegroundColor White
    }
    default {
        Write-Host "Usage: .\scripts\build.ps1 [build|test|lint|package|release]"
        exit 1
    }
}
