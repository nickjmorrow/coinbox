#!/bin/sh
# Generates the Xcode project and builds the Mac app into App/build.noindex. Build only: to install it, run
# scripts/install-mac [Release|Debug]. Usage: scripts/build-mac.sh [Debug|Release]
set -e
cd "$(dirname "$0")/../App"
../scripts/generate-project.sh --quiet
log=$(mktemp)
trap 'rm -f "$log"' EXIT
status=0
xcodebuild -project Coinbox.xcodeproj -scheme Coinbox -configuration "${1:-Debug}" -destination 'platform=macOS' \
  -derivedDataPath build.noindex CODE_SIGNING_ALLOWED=YES build >"$log" 2>&1 || status=$?
grep -E "error:|BUILD" "$log" | head -20 || true
[ "$status" -eq 0 ] || exit "$status"
echo "app: $(pwd)/build.noindex/Build/Products/${1:-Debug}/Coinbox.app"
