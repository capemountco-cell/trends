#!/usr/bin/env bash
# test-simulator.sh <device> <iOS version> <name>: runs the built tests and exports screenshots to shots/<name>.
set -uo pipefail
cd "$(dirname "$0")"
id=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
want, os = sys.argv[1:]
found = [([int(n) for n in r.split("iOS-")[1].split("-")], d["udid"]) for r, ds in json.load(sys.stdin)["devices"].items() if "iOS-" in r for d in ds if d["name"] == want and (r.split("iOS-")[1].replace("-", ".") + ".").startswith(os + ".")]
print(sorted(found)[-1][1])' "$1" "$2") || { xcrun simctl list runtimes; exit 1; }
xcodebuild test-without-building -project Forecast.xcodeproj -scheme Forecast -destination "id=$id" -derivedDataPath dd -resultBundlePath "$3.xcresult" > "test-$3.log" 2>&1; code=$?
grep -E "Test Case.*(passed|failed)|error:|Executed|crash" "test-$3.log" | head -120
mkdir -p shots; xcrun xcresulttool export attachments --path "$3.xcresult" --output-path "shots/$3" || true
xcrun simctl shutdown "$id" || true
exit $code
