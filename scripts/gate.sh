#!/bin/sh
# The full gate: format lint, package build and tests, app build.
set -eu
cd "$(dirname "$0")/.."
echo "== format"
swift format lint --strict --recursive Package.swift Sources Tests App/Sources
echo "== package build and tests"
swift build
swift test
echo "== app build"
xcodegen generate --quiet
xcodebuild -project CrabMon.xcodeproj -scheme CrabMon -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData build -quiet
echo "gate: green"
