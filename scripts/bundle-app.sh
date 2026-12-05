#!/bin/zsh
# Assembles HeadLink.app (menu bar app) from a built HeadLinkMenu binary.
# usage: scripts/bundle-app.sh <HeadLinkMenu binary> <destination .app> [version]
# Used by install.sh (developer install) and scripts/make-pkg.sh (release package).
set -euo pipefail
ROOT="${0:A:h:h}"
BIN="$1"
APP="$2"
VERSION="${3:-1.0}"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/profiles"
cp "$BIN" "$APP/Contents/MacOS/HeadLink"
# Default profiles: copied to ~/Library/Application Support/HeadLink/profiles on first launch.
cp "$ROOT"/configs/*.json "$APP/Contents/Resources/profiles/"

ICON_KEY=""
if [[ -f "$ROOT/assets/AppIcon.png" ]] && command -v iconutil > /dev/null; then
    SET="$(mktemp -d)/AppIcon.iconset"
    mkdir -p "$SET"
    for size in 16 32 128 256 512; do
        sips -z $size $size "$ROOT/assets/AppIcon.png" --out "$SET/icon_${size}x${size}.png" > /dev/null
        sips -z $((size * 2)) $((size * 2)) "$ROOT/assets/AppIcon.png" --out "$SET/icon_${size}x${size}@2x.png" > /dev/null
    done
    iconutil -c icns "$SET" -o "$APP/Contents/Resources/AppIcon.icns"
    ICON_KEY="<key>CFBundleIconFile</key><string>AppIcon</string>"
fi

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>HeadLink</string>
    <key>CFBundleDisplayName</key><string>HeadLink</string>
    <key>CFBundleIdentifier</key><string>com.headlink.menu</string>
    <key>CFBundleExecutable</key><string>HeadLink</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
    <key>LSUIElement</key><true/>
    <key>HeadLinkUpdateRepo</key><string>${HEADLINK_UPDATE_REPO:-efegunay/HeadLink}</string>
    <key>NSCameraUsageDescription</key><string>HeadLink can track your head with this camera instead of an iPhone. Frames are processed on this Mac and never stored or sent.</string>
    <key>NSCameraUseContinuityCameraDeviceType</key><true/>
    <key>NSMotionUsageDescription</key><string>HeadLink can track your head with the motion sensors of your AirPods instead of an iPhone. Motion data is processed on this Mac and never stored or sent.</string>
    $ICON_KEY
</dict>
</plist>
EOF
