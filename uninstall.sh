#!/bin/zsh
# Removes the HeadLink daemon and menu bar app. Profiles in
# ~/Library/Application Support/HeadLink are kept.
set -euo pipefail

LABEL="com.headlink.daemon"

pkill -x HeadLink 2>/dev/null || true
rm -rf "$HOME/Applications/HeadLink.app"

sudo launchctl bootout "system/$LABEL" 2>/dev/null || true
sudo rm -f "/Library/LaunchDaemons/$LABEL.plist"
sudo rm -rf "/Library/Application Support/HeadLink"

echo "HeadLink removed (profiles kept in ~/Library/Application Support/HeadLink)."
