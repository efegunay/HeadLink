# HeadLink

Head tracking for macOS games using your iPhone's Face ID camera.

HeadLink turns the head pose from an iPhone (ARKit face tracking) into smooth mouse-look on the Mac.
It was built for flight and combat sims played through cloud gaming (GeForce NOW), where the usual
TrackIR / opentrack setups are not available, but it works with any game that turns the camera with
the mouse.

```
iPhone (ARKit, 60 Hz) --UDP 4242--> headlink daemon (root) --> Karabiner virtual HID mouse --> game
                                          ^
                                          | 127.0.0.1:4244 (token-authenticated)
                                    HeadLink menu bar app (profiles, pairing, HOTAS buttons, hotkeys)
```

## Features

- Filtering tuned for head tracking: One Euro + Accela filters, jitter buffer, prediction,
  and a 250 Hz interpolator so the camera moves evenly even over Wi-Fi.
- Output through Karabiner's virtual HID mouse, which games and cloud-gaming clients treat
  as a real mouse.
- Per-game profiles (JSON), picked from the menu; tracking only runs while the game app is in front.
- Recenter, pause and precision mode from keyboard hotkeys or joystick/HOTAS buttons.
- Pauses itself while you use your real mouse (`mouseSuspend`).
- Secure phone pairing: the Mac shows a QR code, the iPhone scans it, and every pose packet is
  signed (HMAC-SHA256) with replay protection. The phone finds the Mac by Bonjour, no IP to type.
- Also accepts the standard opentrack UDP format (e.g. SmoothTrack) when pairing is off.

## Requirements

- macOS 13 or newer, Swift 5.10+ (Xcode or Command Line Tools).
- [Karabiner-Elements](https://karabiner-elements.pqrs.org/) installed, with its
  VirtualHIDDevice driver enabled (System Settings > General > Login Items & Extensions >
  Driver Extensions). The vendored client headers match Karabiner v8.5.0 / driver 1.8.0.
- An iPhone with Face ID, and Xcode to build the phone app (a free Apple ID is enough).
- Mac and iPhone on the same local network.

## Install (Mac)

```sh
git clone <this repo> HeadLink
cd HeadLink
./install.sh
```

`install.sh` builds in release mode and asks for `sudo` only for the parts that need it. It:

- installs the engine as a root LaunchDaemon (`/Library/Application Support/HeadLink/headlink`),
  because Karabiner's virtual HID device needs root;
- creates a random control token (`/Library/Application Support/HeadLink/control-token`, readable
  only by you and root) so that only your menu bar app can command the daemon;
- copies the profiles from `configs/` to `~/Library/Application Support/HeadLink/profiles`
  (existing ones are kept; use `./install.sh --overwrite-profiles` to replace them);
- installs and opens `~/Applications/HeadLink.app` (menu bar).

Re-run `./install.sh` after changing engine code. If you have an Apple Development certificate it
is used to sign the app, so macOS keeps its Input Monitoring permission across reinstalls; set
`HEADLINK_SIGN_IDENTITY` to choose another identity. `./uninstall.sh` removes everything except
your profiles. The daemon log is `/Library/Logs/HeadLink.log`.

## Install (iPhone)

1. Open `iOS/HeadLinkPhone.xcodeproj` in Xcode.
2. In Signing & Capabilities, choose your own team and change the bundle identifier to something
   unique (e.g. `com.yourname.HeadLinkPhone`).
3. Connect the iPhone and Run.

## Pairing

1. On the Mac, choose **Pair iPhone…** in the HeadLink menu. A QR code appears.
2. In the phone app, tap **Scan Pairing Code** (or copy the code on the Mac and use **Paste Pairing Code**). Leave the Mac IP field empty: the phone finds
   the Mac by Bonjour.
3. The menu shows the pose stream once the first signed packet arrives. If packets are refused,
   the menu shows why (e.g. "Ignored: unsigned").

Once paired, the Mac accepts only packets signed with that key. **New Key** invalidates the old
phone; **Turn Off** goes back to accepting unsigned packets from your local network
(for opentrack/SmoothTrack).

## Use

- Put the phone in front of you, looking at your face, and open the app.
- Recenter with ⌃⌥C (or the `recenterButton` on your joystick), pause with ⌃⌥P.
- Pick or edit profiles from the menu. Each profile can set `targetBundleID` so it only moves the
  mouse while that app is in front (the bundled profiles target the GeForce NOW app).

## Profiles

Profiles are JSON files in `~/Library/Application Support/HeadLink/profiles`. Any key left out uses
the default; `headlink dump-config` prints every setting with its default value. The most useful ones:

| Key | Meaning |
| --- | --- |
| `yaw.gain`, `pitch.gain` | Mouse counts per degree of head turn |
| `yaw.deadzone`, `pitch.deadzone`, `exponent` | Response curve |
| `filterMinCutoff`, `filterBeta` | One Euro filter: lower = smoother, higher beta = less lag on fast moves |
| `playoutDelay`, `predictTime` | Jitter buffer and prediction (seconds) |
| `holdMouseButton` | Mouse button held while tracking (2 = right, for games with hold-to-look) |
| `mouseSuspend` | Seconds to pause after you touch the real mouse |
| `recenterButton`, `pauseButton`, `precisionButton` | Joystick buttons: `{"device": "T.Flight", "button": 3}` |
| `recenterKeys` | Keys tapped on recenter (e.g. the game's "view center" key) |
| `targetBundleID` | Only move the mouse while this app is frontmost |
| `allowedSender` | Optional: accept poses only from this IP |

Use `headlink buttons` to find your joystick's button numbers.

Bundled profiles: `msfs.json` (Microsoft Flight Simulator), `dcs.json` (DCS World),
`nuclear-option.json`, `wardogs.json`.

## Command line

```
headlink run [--config FILE] [--dry-run] [--trace]   run in the foreground (sudo, without the daemon)
headlink probe [COUNTS] [SPEED] [--hold N]           constant-speed test sweep (sudo)
headlink buttons                                     print joystick button presses
headlink mice                                        check real-mouse detection for mouseSuspend
headlink dump-config                                 print default settings
```

## Security notes

- The daemon runs as root. It accepts pose packets only from local-network addresses, and only
  signed ones once paired. Pose values are validated and mouse output is clamped.
- The control channel listens on 127.0.0.1 only and requires the token created by `install.sh`.

## Experimental

The gaze features (eye tracking calibration, gaze test window, `tools/*.py`) are experimental and
not needed for head tracking.

## Development

```sh
swift build
swift test
```

## License

MIT, see [LICENSE](LICENSE). Vendored third-party code is listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

HeadLink is not affiliated with NVIDIA, Apple, Eagle Dynamics, Microsoft or the Karabiner-Elements
project.
