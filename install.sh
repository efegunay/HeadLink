#!/bin/zsh
# Installs HeadLink:
#   - the engine as a root LaunchDaemon (needed for Karabiner's virtual HID mouse)
#   - the menu bar app into ~/Applications
#   - profiles from configs/ into ~/Library/Application Support/HeadLink/profiles
# Run as your normal user; it asks for sudo only for the daemon parts.
# Re-run after changing engine code. Use --overwrite-profiles to replace existing profiles.
set -euo pipefail
cd "${0:A:h}"

LABEL="com.headlink.daemon"
DAEMON_DIR="/Library/Application Support/HeadLink"
PLIST="/Library/LaunchDaemons/$LABEL.plist"
APP="$HOME/Applications/HeadLink.app"
PROFILES="$HOME/Library/Application Support/HeadLink/profiles"

echo "==> Building (release)"
swift build -c release --product headlink
swift build -c release --product HeadLinkMenu
BIN="$(swift build -c release --show-bin-path)"

echo "==> Installing daemon (sudo)"
# Root-owned location: a root daemon must not run a binary the user can modify.
sudo mkdir -p "$DAEMON_DIR"
sudo install -m 755 -o root -g wheel "$BIN/headlink" "$DAEMON_DIR/headlink"
sudo tee "$PLIST" > /dev/null <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$DAEMON_DIR/headlink</string>
        <string>daemon</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ProcessType</key><string>Interactive</string>
    <key>SoftResourceLimits</key>
    <dict><key>NumberOfFiles</key><integer>1024</integer></dict>
    <key>StandardOutPath</key><string>/Library/Logs/HeadLink.log</string>
    <key>StandardErrorPath</key><string>/Library/Logs/HeadLink.log</string>
</dict>
</plist>
EOF
sudo chown root:wheel "$PLIST"
sudo chmod 644 "$PLIST"
sudo launchctl bootout "system/$LABEL" 2>/dev/null || true
sudo launchctl bootstrap system "$PLIST"

echo "==> Installing profiles"
mkdir -p "$PROFILES"
for f in configs/*.json; do
    dest="$PROFILES/${f:t}"
    if [[ -e "$dest" && "${1:-}" != "--overwrite-profiles" ]]; then
        echo "    keeping existing ${f:t} (use --overwrite-profiles to replace)"
    else
        cp "$f" "$dest"
        echo "    ${f:t}"
    fi
done

echo "==> Installing menu bar app"
pkill -x HeadLink 2>/dev/null || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/HeadLinkMenu" "$APP/Contents/MacOS/HeadLink"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>HeadLink</string>
    <key>CFBundleIdentifier</key><string>com.headlink.menu</string>
    <key>CFBundleExecutable</key><string>HeadLink</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
EOF
codesign --force --sign - "$APP"
open "$APP"

echo
echo "Done. HeadLink is in the menu bar. Daemon log: /Library/Logs/HeadLink.log"
