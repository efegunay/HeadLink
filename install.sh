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

echo "==> Virtual HID driver"
# HeadLink moves the camera through a virtual HID mouse (pqrs' Karabiner-DriverKit-VirtualHIDDevice,
# public domain). Karabiner-Elements ships it; without Karabiner-Elements we install the standalone
# driver package and run its daemon ourselves. Pinned to the version our client headers match.
source scripts/vhid.env
VHID_PLIST="/Library/LaunchDaemons/$VHID_LABEL.plist"

if [[ -d "/Applications/Karabiner-Elements.app" ]]; then
    echo "    Karabiner-Elements is installed: using its driver."
    # Two driver daemons would fight over the device: drop ours if an earlier install added it.
    if [[ -e "$VHID_PLIST" ]]; then
        sudo launchctl bootout "system/$VHID_LABEL" 2>/dev/null || true
        sudo rm -f "$VHID_PLIST"
    fi
else
    if [[ ! -x "$VHID_DAEMON" ]]; then
        echo "    downloading driver $VHID_VERSION"
        PKG="$(mktemp -d)/vhid.pkg"
        vhid_download "$PKG"
        sudo installer -pkg "$PKG" -target /
    fi
    # Asks macOS to load the driver extension; the first time, macOS asks you to allow it.
    "$VHID_MANAGER" activate || true
    sudo tee "$VHID_PLIST" > /dev/null <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$VHID_LABEL</string>
    <key>ProgramArguments</key>
    <array><string>$VHID_DAEMON</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
PLIST
    sudo chown root:wheel "$VHID_PLIST"
    sudo chmod 644 "$VHID_PLIST"
    sudo launchctl bootout "system/$VHID_LABEL" 2>/dev/null || true
    sudo launchctl bootstrap system "$VHID_PLIST"
    DRIVER_NOTE="First install: if macOS showed \"System Extension Blocked\", open System Settings >
General > Login Items & Extensions > Driver Extensions, turn on Karabiner-DriverKit-VirtualHIDDevice,
and restart the Mac if asked."
fi

echo "==> Installing daemon (sudo)"
# Root-owned location: a root daemon must not run a binary the user can modify.
sudo mkdir -p "$DAEMON_DIR"
sudo install -m 755 -o root -g wheel "$BIN/headlink" "$DAEMON_DIR/headlink"
# Control channel secret: readable only by you (the menu app) and root (the daemon), so
# other users and processes running as someone else cannot command the root daemon.
# Kept across reinstalls.
TOKEN="$DAEMON_DIR/control-token"
if ! sudo test -s "$TOKEN"; then
    sudo sh -c "umask 077; head -c 32 /dev/urandom | base64 > '$TOKEN'"
fi
sudo chown "$USER" "$TOKEN"
sudo chmod 600 "$TOKEN"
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
scripts/bundle-app.sh "$BIN/HeadLinkMenu" "$APP"
# A real signing identity keeps macOS privacy grants (Input Monitoring for mouseSuspend) across
# reinstalls; ad-hoc signatures change with every build and lose them.
IDENTITY="${HEADLINK_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
codesign --force --entitlements scripts/HeadLink.entitlements --sign "${IDENTITY:--}" "$APP"
open "$APP"

echo
echo "Done. HeadLink is in the menu bar. Daemon log: /Library/Logs/HeadLink.log"
if [[ -n "${DRIVER_NOTE:-}" ]]; then
    echo
    echo "$DRIVER_NOTE"
fi
