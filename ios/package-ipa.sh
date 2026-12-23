#!/usr/bin/env bash
# Builds an UNSIGNED Release IPA. It can't be installed on an iPhone until it's signed.
set -euo pipefail
cd "$(dirname "$0")"; out="$PWD/build"; rm -rf "$out"; mkdir -p "$out/Payload"
xcodebuild build -project Forecast.xcodeproj -scheme Forecast -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath "$out/dd" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= | grep -E 'error|warning: |BUILD' || true
app="$out/dd/Build/Products/Release-iphoneos/Forecast.app"; test -f "$app/Forecast"
cp -R "$app" "$out/Payload/"; (cd "$out" && zip -qry Forecast-unsigned.ipa Payload)
unzip -l "$out/Forecast-unsigned.ipa" | grep -q 'Payload/Forecast.app/Forecast$'
file "$app/Forecast" | grep arm64
[ "$(plutil -extract UIDeviceFamily json -o - "$app/Info.plist")" = "[1]" ] || { echo "Not an iPhone-only build"; exit 1; }
# Nothing privileged and none of the test server may ship.
if grep -rqaE 'sb_secret_|service_role|sbp_[0-9a-f]{20}|sk-(proj-)?[A-Za-z0-9]{20}|ScriptedTransport|test-password|eyJhbGciOi' "$app"; then echo "Refusing to package: privileged or test content found"; exit 1; fi
echo "Unsigned IPA: $out/Forecast-unsigned.ipa"
