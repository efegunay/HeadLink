#!/bin/zsh
# Builds the HeadLink installer package for release: a signed, notarized HeadLink-<version>.pkg
# that installs the menu bar app, the daemon and (unless Karabiner-Elements is present) the
# virtual HID driver. Double-click to install; no Xcode or Terminal needed by the user.
#
# usage: scripts/make-pkg.sh <version>            e.g. scripts/make-pkg.sh 1.0.0
#
# One-time setup (see RELEASING.md):
#   - "Developer ID Application" and "Developer ID Installer" certificates in your keychain
#   - xcrun notarytool store-credentials headlink-notary --apple-id <id> --team-id <team>
# Environment overrides: HEADLINK_APP_IDENTITY, HEADLINK_INSTALLER_IDENTITY,
#   HEADLINK_NOTARY_PROFILE (default headlink-notary), HEADLINK_ARCHS (default "arm64 x86_64"),
#   HEADLINK_SKIP_NOTARIZE=1 (local test build), HEADLINK_TESTFLIGHT_URL (shown at the end).
set -euo pipefail
cd "${0:A:h:h}"
source scripts/vhid.env

VERSION="${1:?usage: scripts/make-pkg.sh <version>}"
OUT="build/release"
# Staged outside the project: Documents may be synced by iCloud, whose extended attributes end up
# in the package as "._" files or make codesign refuse the bundle.
STAGE="$(mktemp -d -t headlink-pkg)/stage"
ROOT="$STAGE/root"
APP_ID="${HEADLINK_APP_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')}"
INST_ID="${HEADLINK_INSTALLER_IDENTITY:-$(security find-identity -v | awk -F'"' '/Developer ID Installer/ {print $2; exit}')}"
NOTARY="${HEADLINK_NOTARY_PROFILE:-headlink-notary}"
ARCH_FLAGS=()
for a in ${=HEADLINK_ARCHS:-arm64 x86_64}; do ARCH_FLAGS+=(--arch "$a"); done

if [[ "${HEADLINK_SKIP_NOTARIZE:-0}" == 1 ]]; then
    # Local test build: ad-hoc signatures and an unsigned package are fine on this Mac.
    APP_ID="${APP_ID:--}"
else
    [[ -n "$APP_ID" ]] || { echo "No 'Developer ID Application' certificate found (see RELEASING.md)." >&2; exit 1; }
    [[ -n "$INST_ID" ]] || { echo "No 'Developer ID Installer' certificate found (see RELEASING.md)." >&2; exit 1; }
fi
echo "==> Signing as: $APP_ID / ${INST_ID:-unsigned package}"

echo "==> Building $VERSION (${HEADLINK_ARCHS:-arm64 x86_64})"
swift build -c release $ARCH_FLAGS --product headlink
swift build -c release $ARCH_FLAGS --product HeadLinkMenu
BIN="$(swift build -c release $ARCH_FLAGS --show-bin-path)"

echo "==> Staging"
rm -rf "$STAGE"
mkdir -p "$ROOT/Applications" "$ROOT/Library/Application Support/HeadLink"
scripts/bundle-app.sh "$BIN/HeadLinkMenu" "$ROOT/Applications/HeadLink.app" "$VERSION"
install -m 755 "$BIN/headlink" "$ROOT/Library/Application Support/HeadLink/headlink"
install -m 755 uninstall.sh "$ROOT/Library/Application Support/HeadLink/uninstall.sh"

echo "==> Code signing (hardened runtime)"
xattr -cr "$ROOT"   # iCloud/Finder xattrs (FinderInfo, fileprovider) make codesign refuse the bundle
TIMESTAMP=(--timestamp)
[[ "$APP_ID" == "-" ]] && TIMESTAMP=()
codesign --force --options runtime $TIMESTAMP --sign "$APP_ID" "$ROOT/Library/Application Support/HeadLink/headlink"
codesign --force --options runtime $TIMESTAMP --entitlements scripts/HeadLink.entitlements \
    --sign "$APP_ID" "$ROOT/Applications/HeadLink.app"
codesign --verify --strict "$ROOT/Applications/HeadLink.app"

echo "==> HeadLink component package"
COMPONENTS="$STAGE/components.plist"
pkgbuild --analyze --root "$ROOT" "$COMPONENTS"
# Always install to /Applications, even if an older copy was moved elsewhere.
plutil -replace 0.BundleIsRelocatable -bool NO "$COMPONENTS"   # key may be absent
mkdir -p "$STAGE/pkgs"
pkgbuild --root "$ROOT" --component-plist "$COMPONENTS" --scripts scripts/pkg \
    --identifier com.headlink.pkg --version "$VERSION" --install-location / \
    "$STAGE/pkgs/HeadLink-component.pkg"

echo "==> Driver package $VHID_VERSION"
vhid_download "$STAGE/pkgs/Karabiner-DriverKit-VirtualHIDDevice-$VHID_VERSION.pkg"

echo "==> Product package"
mkdir -p "$STAGE/resources"
TESTFLIGHT="${HEADLINK_TESTFLIGHT_URL:-https://testflight.apple.com/join/4wA8VDY5}"
sed "s|@TESTFLIGHT@|${TESTFLIGHT:-the TestFlight link on the HeadLink download page}|" \
    scripts/pkg/resources/conclusion.html > "$STAGE/resources/conclusion.html"
cp scripts/pkg/resources/welcome.html "$STAGE/resources/"
cat > "$STAGE/Distribution.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>HeadLink</title>
    <welcome file="welcome.html" mime-type="text/html"/>
    <conclusion file="conclusion.html" mime-type="text/html"/>
    <options customize="never" require-scripts="true" hostArchitectures="arm64,x86_64"/>
    <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
    <allowed-os-versions><os-version min="13.0"/></allowed-os-versions>
    <script>
    function needsDriver() {
        // Karabiner-Elements brings its own copy of the driver.
        return !system.files.fileExistsAtPath('/Applications/Karabiner-Elements.app');
    }
    </script>
    <choices-outline>
        <line choice="driver"/>
        <line choice="headlink"/>
    </choices-outline>
    <choice id="driver" visible="false" selected="needsDriver()" enabled="needsDriver()">
        <pkg-ref id="org.pqrs.Karabiner-DriverKit-VirtualHIDDevice"/>
    </choice>
    <choice id="headlink" visible="false">
        <pkg-ref id="com.headlink.pkg"/>
    </choice>
    <pkg-ref id="org.pqrs.Karabiner-DriverKit-VirtualHIDDevice" version="$VHID_VERSION">Karabiner-DriverKit-VirtualHIDDevice-$VHID_VERSION.pkg</pkg-ref>
    <pkg-ref id="com.headlink.pkg" version="$VERSION">HeadLink-component.pkg</pkg-ref>
</installer-gui-script>
EOF
mkdir -p "$OUT"
PKG="$OUT/HeadLink-$VERSION.pkg"
SIGN_PKG=()
[[ -n "$INST_ID" ]] && SIGN_PKG=(--sign "$INST_ID")
productbuild --distribution "$STAGE/Distribution.xml" --package-path "$STAGE/pkgs" \
    --resources "$STAGE/resources" $SIGN_PKG "$PKG"

if [[ "${HEADLINK_SKIP_NOTARIZE:-0}" == 1 ]]; then
    echo "==> Skipping notarization (HEADLINK_SKIP_NOTARIZE=1): other Macs will refuse this package."
else
    echo "==> Notarizing (a few minutes)"
    xcrun notarytool submit "$PKG" --keychain-profile "$NOTARY" --wait
    xcrun stapler staple "$PKG"
fi

echo
echo "Done: $PKG"
shasum -a 256 "$PKG"
