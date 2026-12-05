#!/bin/zsh
# Removes the HeadLink daemon and menu bar app. Profiles in
# ~/Library/Application Support/HeadLink are kept.
set -euo pipefail

LABEL="com.headlink.daemon"

pkill -x HeadLink 2>/dev/null || true
rm -rf "$HOME/Applications/HeadLink.app"
# Installed by the HeadLink installer package.
sudo rm -rf "/Applications/HeadLink.app"
sudo pkgutil --forget com.headlink.pkg > /dev/null 2>&1 || true

sudo launchctl bootout "system/$LABEL" 2>/dev/null || true
sudo rm -f "/Library/LaunchDaemons/$LABEL.plist"
sudo rm -rf "/Library/Application Support/HeadLink"

# Virtual HID driver daemon started by install.sh (only when Karabiner-Elements is absent).
VHID_LABEL="com.headlink.virtualhid-daemon"
if [[ -e "/Library/LaunchDaemons/$VHID_LABEL.plist" ]]; then
    sudo launchctl bootout "system/$VHID_LABEL" 2>/dev/null || true
    sudo rm -f "/Library/LaunchDaemons/$VHID_LABEL.plist"
    # The driver itself: --remove-driver removes it too (skip if another app uses it).
    if [[ "${1:-}" == "--remove-driver" ]]; then
        VHID_ROOT="/Library/Application Support/org.pqrs/Karabiner-DriverKit-VirtualHIDDevice"
        bash "$VHID_ROOT/scripts/uninstall/deactivate_driver.sh" || true
        sudo bash "$VHID_ROOT/scripts/uninstall/remove_files.sh" || true
        sudo killall -KILL Karabiner-VirtualHIDDevice-Daemon 2>/dev/null || true
    else
        echo "Virtual HID driver kept (./uninstall.sh --remove-driver removes it)."
    fi
fi

echo "HeadLink removed (profiles kept in ~/Library/Application Support/HeadLink)."
