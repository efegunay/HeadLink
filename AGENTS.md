# HeadLink – Agent Guide

## Tech stack
- **macOS:** Swift Package (swift-tools-version 5.10, macOS 13+). Targets: `HeadLinkCore` (library), `headlink` (CLI/daemon), `HeadLinkMenu` (SwiftUI menu bar app), `VirtualHIDBridge` (C API over Karabiner C++ client, C++23), `HeadLinkCoreTests` (XCTest). No external SPM dependencies.
- **Frameworks:** AppKit, SwiftUI, Network, AVFoundation, Vision, CoreMotion (AirPods), GameController, IOKit.hid, Carbon, CryptoKit, ServiceManagement.
- **Vendor/karabiner:** header-only C++ (Karabiner VirtualHIDDevice 8.5.0, driver 1.8.0, protocol 7).
- **iPhone app** (`iOS/HeadLinkPhone`): Swift 5, iOS 17+, ARKit, Bonjour, HMAC-SHA256 signed pose packets.
- **Firmware** (`firmware/pico-joystick`): Raspberry Pi Pico W (RP2040), C/C++, pico-sdk 2.2.0, TinyUSB, CMake + Ninja + arm-none-eabi-gcc.
- **Python helpers** in `tools/` (stdlib; optional `pyserial`).

## Build and test
- `swift build` ; `swift test`
- `swift build -c release --product headlink` ; `swift build -c release --product HeadLinkMenu`
- `./install.sh` (`--overwrite-profiles`) ; `./uninstall.sh` (`--remove-driver`)
- `scripts/make-pkg.sh <version>` (`HEADLINK_SKIP_NOTARIZE=1` for a local test build) ; `scripts/ios-release.sh [version]`
- **Firmware** (run inside `firmware/pico-joystick`): `export PICO_SDK_PATH=...` then `cmake -S . -B build -G Ninja && cmake --build build`

## Working rules
- Talk to the user in Turkish; code, identifiers and comments in English.
- Prefer simple structure: few files, few dependencies.
- Discuss big architectural changes with the user first (options with pros/cons).
- Never run `sudo`, `./install.sh`, `./uninstall.sh` or anything that touches the installed daemon without asking.
- Local daemon tests: set `HEADLINK_CONTROL_PORT` so they don't clash with the installed daemon; also test with a low fd limit (`ulimit -n 64`).
- Decisions, measurements and history live in `CLAUDE.md`; read the relevant part before changing the mapping/filter pipeline.

## Expert-only areas
Delegate these to the `expert` agent as one whole task (no splitting across explorer/worker/reviewer):
- Pose -> output pipeline in `Sources/HeadLinkCore/`: `Mapper`, `ZoomMapper`, `OneEuroFilter`, `AccelaFilter`, `Interpolator`, `PlayoutEstimator`, `Engine`, `UDPReceiver`, `CameraPose`, `HeadphonePose`, `MouseOutput`, `JoystickOutput`, `JoystickTuning`.
- Daemon, control channel, pairing and virtual HID: `Sources/headlink/Daemon.swift`, `Control.swift`, `Pairing.swift`, `Sources/VirtualHIDBridge/`, `Vendor/karabiner/`.
- iPhone tracking (`iOS/HeadLinkPhone/FaceTracker.swift`, `PhonePairing.swift`) and firmware (`firmware/pico-joystick/`).
- `install.sh`, `uninstall.sh`, `scripts/`, signing/entitlements.
- Trace or measurement analysis, tuning values in `configs/`, and any architectural change.
Everything else (menu app UI, tests, tools/, docs, small refactors) can go to the team.

## Do not touch / handle with care
- `Vendor/karabiner/`: pinned to the installed driver version; update only together with `scripts/vhid.env` (URL + SHA-256).
- Generated dirs and prebuilt artifacts — never hand-edit: `firmware/pico-joystick/prebuilt/*.uf2`, `.build/`, `build/`, `iOS/build/`, `.swiftpm/`, `xcuserdata/`.
- System paths managed by install.sh/pkg: `/Library/Application Support/HeadLink/`, `/Library/LaunchDaemons/com.headlink.daemon.plist`, `/Library/Logs/HeadLink*`.
- Secrets: control-token, pairing-key, pairing QR content — never commit or log.
- `iOS/HeadLinkPhone.xcodeproj/project.pbxproj`: hand-written (objectVersion 77, synchronized folders); do not regenerate in Xcode. Contains team ID / bundle ID.
- Firmware USB IDs / HID descriptors intentionally mimic a real HOTAS (GFN allow-list); changing them breaks GFN and DCS bindings.
- Bonjour name `_headlink._udp` and ports 4242/4244/4950 must match across Mac, iPhone and firmware.
- `configs/*.json` are per-game defaults copied to the user folder on first install; edits need `--overwrite-profiles` to take effect.
- `scripts/HeadLink.entitlements` and signing setup (ad-hoc signing resets TCC permissions).
