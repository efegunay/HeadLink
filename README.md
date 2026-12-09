# HeadLink

**Use your iPhone as a head tracker for Mac games.** Turn your head, and the in-game camera turns
with you, like TrackIR, but with the Face ID camera of the phone you already own.

Made for flight and combat sims on GeForce NOW (DCS World, Microsoft Flight Simulator, …), and it
works with any game where the mouse turns the camera.

## What you need

- A Mac with macOS 13 (Ventura) or newer (macOS 14 for the AirPods source)
- An iPhone with Face ID (iPhone X or newer)
- Both on the same Wi-Fi
- About 10 minutes

---

## Setup, step by step

### 1. Install HeadLink on the Mac

1. Open the **Releases** section of this page (on the right) and download the latest
   **HeadLink-x.x.x.pkg**.
2. Double-click it and click **Continue** and **Install**. Enter your Mac password when asked.
3. When it finishes, a small **eye icon** appears in the menu bar at the top of your screen.

**The first time only:** macOS blocks the driver HeadLink uses to act as a mouse. Open
**System Settings › General › Login Items & Extensions**, scroll to **Driver Extensions**, turn on
**Karabiner-DriverKit-VirtualHIDDevice**, and restart the Mac if it asks.

### 2. Install the HeadLink app on your iPhone

1. Install **TestFlight** from the App Store. It is Apple's free app for trying apps before release.
2. On the iPhone, open the **HeadLink TestFlight link**: <https://testflight.apple.com/join/4wA8VDY5>,
   tap **Accept**, then **Install**.

### 3. Pair the phone with the Mac

1. On the Mac, click the eye icon in the menu bar and choose **Open HeadLink…**.
2. Click **iPhone** in the sidebar. A QR code appears.
3. On the iPhone, open HeadLink, tap **Scan Pairing Code**, and point the camera at the QR code.

You only do this once.

### 4. Play

1. Stand the iPhone in front of you, under or beside the screen, with the front camera facing your face.
2. In the phone app, tap **Start**.
3. On the Mac, open **HeadLink…** › **Overview** and pick the **Game profile** for your game.
4. Start the game, look straight at the screen, and press **⌃⌥C** (Control + Option + C) to recenter.
5. Turn your head. The camera follows.

Too fast or too slow? Open **HeadLink… › Tuning** and move the sliders while you play.
The changes apply immediately.

### No iPhone? Try the Mac camera (experimental)

> **Experimental.** The Mac camera source is still in development and has not been tested in
> games yet; settings and behavior may change. In our measurements it shakes more than the
> iPhone (about 0.75° vs 0.3° at rest) and lags more (about 90 ms from camera to Mac). The
> iPhone is recommended.

In **HeadLink… › Overview**, set **Source** to **Mac Camera** and pick a camera: the built-in one,
a USB webcam, or an iPhone as Continuity Camera. Allow camera access when macOS asks. Pairing is
not needed.

It works without a phone, but expect less precision than Face ID: a plain camera has no depth
sensor, so the view shakes more (each profile keeps separate, steadier settings for the camera;
raise **Smoothing** in Tuning if needed), it needs your face well lit from
the front, and big head turns can take your face out of the picture. Frames are processed on your
Mac and never stored or sent.

### No camera? Try AirPods (experimental)

> **Experimental.** The AirPods source has not been tested in games yet; settings and behavior may
> change. Needs macOS 14 (Sonoma) or newer.

AirPods Pro, AirPods (3rd generation or later), AirPods Max and Beats headphones with head
tracking have motion sensors that follow your head. In **HeadLink… › Overview**, set **Source** to
**AirPods**, connect and wear them, and allow motion access when macOS asks (System Settings ›
Privacy & Security › Motion & Fitness). The AirPods must be the Mac's sound output (Control Center ›
Sound): they only send motion while they are. No camera, light or pairing is needed. During a call
that uses the AirPods (FaceTime, voice chat), even with the Mac's microphone, they switch to call
mode and Bluetooth delivers motion in ~300 ms bursts, so the view stutters until the call ends.

They report head turn and tilt only (no lean, so no zoom), up to 50 times per second; HeadLink
smooths that into even camera motion. The turn direction slowly drifts over time and resets when
the headphones reconnect, so press **⌃⌥C** to recenter whenever straight ahead is off. Motion data
is processed on your Mac and never stored or sent.

The AirPods idea came from [trackir-macos](https://github.com/dmucli/trackir-macos) by dmucli,
thanks!

---

## Everyday use

| To… | Do this |
| --- | --- |
| Recenter the view | **⌃⌥C**, or the menu bar icon › Recenter |
| Pause / resume | **⌃⌥P** |
| Switch game | Menu bar icon › Profile |
| Change sensitivity | In the game: recenter, turn your head as far as is comfortable, then press **⌃⌥↑** (faster) or **⌃⌥↓** (slower) until the view reaches where you want it. Saved in the profile. Or HeadLink… › Tuning |
| Use joystick buttons | HeadLink… › Controls: **Set…**, then press the button for Recenter, Pause or Precision (hold for finer aiming) |
| Add a game | HeadLink… › Overview › **New Profile…** (open the game first, then pick it as **Game app**) |
| Update | When a new version is out, the menu shows **Update Available…**: download the new package and install it over the old one. Your profiles and pairing are kept. |

Head tracking only runs while the profile's game app is in front, so it never moves your mouse
in other apps. HeadLink also pauses for a moment whenever you touch your real mouse.

## Something is not working?

- **The camera does not move.**
  Check that the phone app shows **Face: visible** and the menu bar menu says "Tracking".
  If it says **Waiting for game**, the profile is set to a different app: in HeadLink… › Overview,
  set **Game app** to the app you are playing in (for GeForce NOW, pick GeForce NOW).
- **"No data from iPhone".** Make sure both devices are on the same Wi-Fi, and the phone app is
  open and started. Some public or office networks block devices from seeing each other.
- **"Ignored: unsigned" or "Ignored: forged".** The phone is not paired with this Mac. Pair again (step 3).
- **"Mouse pause is off".** Open **System Settings › Privacy & Security › Input Monitoring**, turn on
  **HeadLink**, then quit HeadLink from the menu and open it again (it is in your Applications folder).
- **"Service not running".** Restart the Mac. If it stays, install the package again (step 1).
- **The view drifts or shakes.** Recenter (⌃⌥C). Then raise **Smoothing** or **Dead zone** in Tuning.
- **The phone app stopped opening.** TestFlight builds last 90 days: open TestFlight and install
  the latest build.

## Uninstall

Open **Terminal** (⌘ Space, type `Terminal`, Return), paste this line and press Return:

```
zsh "/Library/Application Support/HeadLink/uninstall.sh" --remove-driver
```

Your profiles stay in `~/Library/Application Support/HeadLink`; delete that folder too if you want
nothing left. Delete the iPhone app like any other app.

---

# For tinkerers

How it works:

```
iPhone (ARKit, 60 Hz) --UDP 4242--> headlink daemon (root) --> virtual HID mouse --> game
                                          ^
                                          | 127.0.0.1:4244 (token-authenticated)
                                    HeadLink menu bar app (profiles, pairing, HOTAS buttons, hotkeys)
```

- Filtering tuned for head tracking: One Euro + Accela filters, an adaptive jitter buffer,
  prediction, and a 250 Hz interpolator so the camera moves evenly over Wi-Fi.
- Output through a virtual HID mouse
  ([Karabiner-DriverKit-VirtualHIDDevice](https://github.com/pqrs-org/Karabiner-DriverKit-VirtualHIDDevice),
  public domain, about 2 MB, installed by `install.sh`), which games and cloud-gaming clients treat
  as a real mouse. If [Karabiner-Elements](https://karabiner-elements.pqrs.org/) is installed, its
  copy of the driver is used instead.
- Phone pairing: every pose packet is signed (HMAC-SHA256) with replay protection; the phone finds
  the Mac by Bonjour. With pairing turned off, any opentrack UDP sender (e.g. SmoothTrack) on the
  local network is accepted.

## Build from source

Instead of the installer package, you can build everything yourself (needs Xcode):

```sh
git clone <this repository> HeadLink
cd HeadLink
zsh install.sh
```

For the iPhone app, open `iOS/HeadLinkPhone.xcodeproj`, pick your team and a unique bundle
identifier under Signing & Capabilities, and run it on your phone. With a free Apple ID the app
expires after 7 days; run it again from Xcode. Releases are made with `scripts/make-pkg.sh` and
`scripts/ios-release.sh` (see [RELEASING.md](RELEASING.md)).

## What install.sh does

It builds in release mode and asks for `sudo` only for the parts that need it:

- installs the virtual HID driver if needed, and a LaunchDaemon that runs the driver's daemon;
- installs the engine as a root LaunchDaemon (`/Library/Application Support/HeadLink/headlink`),
  because the virtual HID device only accepts root clients;
- creates a random control token (`/Library/Application Support/HeadLink/control-token`, readable
  only by you and root) so that only your menu bar app can command the daemon;
- copies the profiles from `configs/` to `~/Library/Application Support/HeadLink/profiles`
  (existing ones are kept; `--overwrite-profiles` replaces them);
- installs and opens `~/Applications/HeadLink.app`.

Re-run it after changing engine code. With an Apple Development certificate the app is signed with
it, so macOS keeps its Input Monitoring permission across reinstalls (`HEADLINK_SIGN_IDENTITY`
picks another identity). The daemon log is `/Library/Logs/HeadLink.log`.

## Network timing

HeadLink measures how unevenly packets arrive over your Wi-Fi and sizes its jitter buffer to match
(`autoPlayout`, on by default). The menu shows the result, e.g. "Network: jitter 12 ms, buffer 17 ms
(auto)". A wired Mac and a good 5 GHz network give the smallest buffer, so the least delay.

## Profiles

The bundled **DCS** profile is tuned in play. **MSFS** and **War Dogs** (`wardogs`) are
starting points: open the game, then **HeadLink… › Tuning** and adjust speed, dead zone,
curve and smoothing while you play.

Profiles are JSON files in `~/Library/Application Support/HeadLink/profiles`. Any key left out uses
the default; `headlink dump-config` prints every setting with its default value. The most useful ones:

| Key | Meaning |
| --- | --- |
| `yaw.gain`, `pitch.gain` | Mouse counts per degree of head turn |
| `yaw.deadzone`, `pitch.deadzone` | Degrees around center that are ignored |
| `yaw.curve`, `pitch.curve` | Response curve per axis: `power` (default), `linear`, `scurve` or `custom`. Edit it with the graph in HeadLink… › Tuning › Curve |
| `yaw.exponent`, `pitch.exponent` | Curve strength for `power` and `scurve` (1 = straight line) |
| `yaw.range`, `pitch.range` | Head turn (degrees past the dead zone) where the curve ends; an `scurve` holds the camera there |
| `yaw.curvePoints`, `pitch.curvePoints` | Points of a `custom` curve, `[[x, y], ...]` from 0 to 1 (fraction of `range`, fraction of the output at `range`) |
| `filterMinCutoff`, `filterBeta` | One Euro filter: lower = smoother, higher beta = less lag on fast moves |
| `autoPlayout` | Size the jitter buffer from measured network jitter (default `true`) |
| `playoutDelay`, `predictTime` | Starting / fixed jitter buffer and late-packet prediction (seconds); `playoutDelay: 0` turns the buffer off |
| `holdMouseButton` | Mouse button held while tracking (2 = right, for games with hold-to-look) |
| `mouseSuspend` | Seconds to pause after you touch the real mouse |
| `recenterButton`, `pauseButton`, `precisionButton` | Joystick buttons: `{"device": "T.Flight", "button": 3}`. The bundled profiles use a Thrustmaster T.Flight HOTAS; set yours in HeadLink… › Controls, or change `device` (part of the name) and `button` here |
| `recenterKeys` | Keys tapped on recenter (e.g. the game's "view center" key) |
| `targetBundleID` | Only move the mouse while this app is frontmost |
| `allowedSender` | Optional: accept poses only from this IP |
| `output` | `"mouse"` (default) or `"joystick"`: absolute camera axes through the HeadLink Pico |
| `joystick.rangeX`, `joystick.rangeY` | Joystick output: head turn (degrees) for full deflection sideways / up and down |
| `joystick.downRangeFactor` | Joystick output: looking down reaches full deflection at `rangeY` × this (default 1; e.g. 0.7 = looking down is easier, looking up unchanged) |
| `joystick.invertX`, `joystick.invertY` | Joystick output: reverse an axis |
| `camera` | Settings used instead when the source is the Mac camera, e.g. `"camera": {"filterMinCutoff": 0.3, "yaw": {"deadzone": 0.5}}`. Overrides only the keys it lists (axes key by key). Without it the camera gets a steadier filter and a little more dead zone and smoothing. Tuning edits this section while the source is Mac Camera |
| `airpods` | Same as `camera`, for the AirPods source. Without it AirPods use the iPhone settings, plus `"gapThreshold": 0.35` (AirPods skip a few samples now and then; shorter holes are not treated as lost tracking), `"maxPlayoutDelay": 0.06` and `"predictTime": 0.06` (Bluetooth stalls are bridged by prediction instead of a long buffer) |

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
not needed for head tracking. They live in the HeadLink window under **Developer**, next to the pointing
test and the 10 s trace recorder used for latency measurements.

## Development

```sh
swift build
swift test
```

## License

MIT, see [LICENSE](LICENSE). Vendored third-party code is listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Privacy: [PRIVACY.md](PRIVACY.md) (no data is collected).

HeadLink is not affiliated with NVIDIA, Apple, Eagle Dynamics, Microsoft or the Karabiner-Elements
project.
