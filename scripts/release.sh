#!/usr/bin/env bash
# Builds a Developer ID signed, notarized release and its Sparkle appcast (brief §4, Distribution).
# The release workflow runs it on a version tag; it runs the same way on a Mac with the identity.
#
# Required:
#   VERSION                 marketing version, e.g. 0.1.0
#   BUILD                   build number, increasing with every release (Sparkle compares it)
#   TEAM_ID                 the Developer ID team; fixed for the app's life (brief §4, Platform)
# Optional, each step is skipped without its inputs:
#   FEED_URL, SPARKLE_PUBLIC_KEY      turn the updater on in this build; both or neither
#   NOTARY_PROFILE                    a `notarytool store-credentials` keychain profile, or
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER   an App Store Connect API key
#   SPARKLE_PRIVATE_KEY_FILE, DOWNLOAD_PREFIX       sign the update and write appcast.xml
#   KEYCHAIN                          the keychain holding the identity (CI uses a temporary one)
# Output: build/release/crab-mon-$VERSION.zip and, with a Sparkle key, build/release/appcast.xml.
set -euo pipefail
cd "$(dirname "$0")/.."

: "${VERSION:?}" "${BUILD:?}" "${TEAM_ID:?}"
SPARKLE_VERSION=2.11.0
out=build/release
rm -rf "$out"
mkdir -p "$out"

if [[ -n "${FEED_URL:-}${SPARKLE_PUBLIC_KEY:-}" && ( -z "${FEED_URL:-}" || -z "${SPARKLE_PUBLIC_KEY:-}" ) ]]; then
  echo "FEED_URL and SPARKLE_PUBLIC_KEY go together" >&2
  exit 1
fi

xcodegen generate --quiet
sign_flags=(--timestamp)
[[ -n "${KEYCHAIN:-}" ]] && sign_flags+=(--keychain "$KEYCHAIN")
xcodebuild archive -project CrabMon.xcodeproj -scheme CrabMon -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$out/CrabMon.xcarchive" \
  -derivedDataPath build/DerivedData-release -quiet \
  DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
  ENABLE_HARDENED_RUNTIME=YES \
  OTHER_CODE_SIGN_FLAGS="${sign_flags[*]}" \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
  CRABMON_FEED_URL="${FEED_URL:-}" CRABMON_SPARKLE_KEY="${SPARKLE_PUBLIC_KEY:-}"

cat > "$out/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Developer ID Application</string>
</dict></plist>
EOF
xcodebuild -exportArchive -archivePath "$out/CrabMon.xcarchive" -exportPath "$out/export" \
  -exportOptionsPlist "$out/ExportOptions.plist" -quiet
app="$out/export/CrabMon.app"

codesign --verify --deep --strict "$app"
signature=$(codesign -dv "$app" 2>&1)
[[ "$signature" == *"(runtime)"* ]] || { echo "no hardened runtime" >&2; exit 1; }
archs=$(lipo -archs "$app/Contents/MacOS/CrabMon")
[[ "$archs" == *x86_64* && "$archs" == *arm64* ]] || { echo "not universal: $archs" >&2; exit 1; }
echo "signed: $(grep -E '^(TeamIdentifier|Runtime Version|Timestamp)' <<< "$signature" | tr '\n' ' ')"

zip="$out/crab-mon-$VERSION.zip"
notary=()
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  notary=(--keychain-profile "$NOTARY_PROFILE")
elif [[ -n "${NOTARY_KEY_PATH:-}" ]]; then
  notary=(--key "$NOTARY_KEY_PATH" --key-id "${NOTARY_KEY_ID:?}" --issuer "${NOTARY_ISSUER:?}")
fi
if ((${#notary[@]})); then
  ditto -c -k --keepParent "$app" "$out/notarize.zip"
  xcrun notarytool submit "$out/notarize.zip" "${notary[@]}" --wait
  xcrun stapler staple "$app"
  spctl --assess --type execute -vv "$app"
  rm "$out/notarize.zip"
else
  echo "no notary credentials: the build is signed but not notarized" >&2
fi
ditto -c -k --keepParent "$app" "$zip"

if [[ -n "${SPARKLE_PRIVATE_KEY_FILE:-}" ]]; then
  : "${DOWNLOAD_PREFIX:?a signed update needs DOWNLOAD_PREFIX}"
  tools=build/sparkle-$SPARKLE_VERSION
  if [[ ! -x "$tools/bin/generate_appcast" ]]; then
    mkdir -p "$tools"
    curl -fsSL "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz" |
      tar -xJ -C "$tools"
  fi
  mkdir -p "$out/updates"
  cp "$zip" "$out/updates/"
  "$tools/bin/generate_appcast" --ed-key-file "$SPARKLE_PRIVATE_KEY_FILE" \
    --download-url-prefix "$DOWNLOAD_PREFIX" -o "$out/appcast.xml" "$out/updates"
fi
echo "release: $zip"
