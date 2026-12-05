#!/bin/zsh
# Archives the iPhone app and uploads it to App Store Connect, where it appears in TestFlight
# after processing (about 10-30 minutes).
#
# usage: scripts/ios-release.sh [marketing version]      e.g. scripts/ios-release.sh 1.0.0
#
# Needs: Xcode signed in to your paid developer account (Xcode › Settings › Accounts), and the
# app created once in App Store Connect with the project's bundle identifier (see RELEASING.md).
# The build number is the current date and time, so every upload is unique.
set -euo pipefail
cd "${0:A:h:h}/iOS"

VERSION="${1:-}"
BUILD_NUMBER="$(date +%Y%m%d%H%M)"
OUT="build/release"
ARCHIVE="$OUT/HeadLinkPhone.xcarchive"
rm -rf "$OUT"
mkdir -p "$OUT"

echo "==> Archiving (build $BUILD_NUMBER${VERSION:+, version $VERSION})"
xcodebuild -project HeadLinkPhone.xcodeproj -scheme HeadLinkPhone -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" -allowProvisioningUpdates \
    CURRENT_PROJECT_VERSION="$BUILD_NUMBER" ${VERSION:+MARKETING_VERSION=$VERSION} \
    archive | grep -E "error:|warning: .*HeadLinkPhone/|ARCHIVE (SUCCEEDED|FAILED)" || true
[[ -d "$ARCHIVE" ]] || { echo "Archive failed (run without the grep filter to see why)." >&2; exit 1; }

cat > "$OUT/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>app-store-connect</string>
    <key>destination</key><string>upload</string>
    <key>signingStyle</key><string>automatic</string>
    <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
EOF

echo "==> Uploading to App Store Connect"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OUT/ExportOptions.plist" \
    -exportPath "$OUT/export" -allowProvisioningUpdates

echo
echo "Uploaded build $BUILD_NUMBER. In App Store Connect › TestFlight, add it to your public group"
echo "once processing finishes (the first build of a version goes through a short Beta App Review)."
