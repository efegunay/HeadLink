import AppKit
import Carbon.HIToolbox
import HeadLinkCore

// MARK: - Usage

let usage = """
usage:
  headlink probe [COUNTS] [SPEED] [--hold N]
                                       Even sweep right then left: COUNTS (default 300) at SPEED counts/s
                                       (default 100); --hold 2 keeps the right button down (MSFS).
  headlink run [--config FILE] [--dry-run] [--trace]
                                       Receive opentrack UDP and move the camera.
  headlink daemon                      Root LaunchDaemon mode, controlled by the menu bar app (see install.sh).
  headlink buttons                     Print joystick/HOTAS button presses (to pick precisionButton).
  headlink mice                        Print which physical mice/trackpads report use (checks mouseSuspend detection).
  headlink dump-config                 Print default settings as JSON.

hotkeys while running:  ⌃⌥C recenter   ⌃⌥P pause/resume   ⌃C quit
controller buttons: "precisionButton" (hold), "recenterButton", "pauseButton" in the config.
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

// MARK: - probe

let rootHint = "Needs root for the Karabiner virtual HID device: run with sudo."

/// Sends a constant-speed sweep right, then back left, through the virtual HID mouse.
/// Steps are emitted at 250 Hz from wall-clock time, so the motion is perfectly even:
/// if it still looks stepped in the game, the steps come from the stream, not from us.
/// - Parameters:
///   - total: counts per direction. If the camera does not return to center, try a
///     smaller value: the game probably clamped the view at its limit.
///   - speed: counts per second.
///   - holdButton: mouse button held during the sweep (2 = right, for MSFS free-look).
func runProbe(total: Int, speed: Double, holdButton: Int?) {
    guard MouseOutput.isRoot else { fail(rootHint) }
    let mouse = MouseOutput()
    print("connecting to Karabiner virtual HID device...")
    guard mouse.start() else { fail("not ready: \(mouse.status)") }
    print("virtual HID mouse ready.")

    print("Switch to GeForce Now, click into the game so the cursor is captured. Starting in 5 seconds...")
    for i in (1...5).reversed() {
        print("  \(i)")
        Thread.sleep(forTimeInterval: 1)
    }
    let app = NSWorkspace.shared.frontmostApplication
    print("frontmost app: \(app?.localizedName ?? "?")  bundleID: \(app?.bundleIdentifier ?? "?")")

    func sweep(direction: Int) {
        let start = Date()
        var sent = 0
        while sent < total {
            let due = min(total, Int(Date().timeIntervalSince(start) * speed))
            if due > sent {
                mouse.move(dx: direction * (due - sent), dy: 0)
                sent = due
            }
            Thread.sleep(forTimeInterval: 0.004) // 250 Hz
        }
    }
    if let button = holdButton, (1...3).contains(button) {
        print("holding mouse button \(button)")
        mouse.setButtons(1 << UInt32(button - 1))
        Thread.sleep(forTimeInterval: 0.2)
    }
    let seconds = Double(total) / speed
    print(String(format: "sweeping right %d counts at %.0f counts/s (%.1f s)...", total, speed, seconds))
    sweep(direction: 1)
    Thread.sleep(forTimeInterval: 1)
    print("sweeping left...")
    sweep(direction: -1)
    Thread.sleep(forTimeInterval: 0.3) // let queued reports flush
    if holdButton != nil {
        mouse.setButtons(0)
        Thread.sleep(forTimeInterval: 0.2)
    }
    mouse.stop()
    print("done. Did the camera turn right and then back?")
}

// MARK: - run

func runEngine(arguments: [String]) {
    var settings = Settings()
    var dryRun = false
    var trace = false
    var index = 0
    while index < arguments.count {
        switch arguments[index] {
        case "--dry-run":
            dryRun = true
        case "--trace":
            trace = true
        case "--config":
            index += 1
            guard index < arguments.count else { fail("--config needs a file path") }
            do { settings = try Settings.load(from: URL(fileURLWithPath: arguments[index])) }
            catch { fail("could not read config: \(error)") }
        default:
            fail(usage)
        }
        index += 1
    }

    if !dryRun && !MouseOutput.isRoot { fail(rootHint) }

    let engine = Engine(settings: settings, dryRun: dryRun)
    engine.log = { print($0) }
    engine.trace = trace
    do { try engine.start() } catch { fail("could not start: \(error)") }

    let hotkeys = Hotkeys()
    hotkeys.register(keyCode: kVK_ANSI_C, modifiers: controlKey | optionKey) { engine.recenter() }
    hotkeys.register(keyCode: kVK_ANSI_P, modifiers: controlKey | optionKey) { engine.togglePause() }

    let buttons = HIDButtonMonitor()
    if settings.precisionButton != nil || settings.recenterButton != nil || settings.pauseButton != nil {
        buttons.onDevice = { print("controller: \($0)") }
        buttons.onButton = { device, button, pressed in
            if settings.precisionButton?.matches(device: device, button: button) == true {
                engine.setPrecise(pressed)
            }
            if pressed, settings.recenterButton?.matches(device: device, button: button) == true {
                engine.recenter()
            }
            if pressed, settings.pauseButton?.matches(device: device, button: button) == true {
                engine.togglePause()
            }
        }
        buttons.start()
        if let b = settings.precisionButton {
            print("precision mode: hold button \(b.button) (x\(settings.precisionFactor))")
        }
        if let b = settings.recenterButton {
            print("recenter: button \(b.button)")
        }
        if let b = settings.pauseButton {
            print("pause/resume: button \(b.button)")
        }
    }

    print("listening on UDP \(settings.port)\(dryRun ? " (dry run)" : ""). ⌃⌥C recenter, ⌃⌥P pause.")

    // Carbon hotkeys need an app event loop; .accessory = no Dock icon.
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    withExtendedLifetime((engine, hotkeys, buttons)) { app.run() }
}

// MARK: - buttons

/// Prints controller button presses so the user can pick a precision button.
func runButtons() {
    let monitor = HIDButtonMonitor()
    monitor.onDevice = { print("found controller: \($0)") }
    monitor.onButton = { device, button, pressed in
        print("\(device): button \(button) \(pressed ? "pressed" : "released")")
    }
    monitor.start()
    print("Press buttons on your HOTAS / joystick (⌃C to quit)...")
    withExtendedLifetime(monitor) { RunLoop.main.run() }
}

// MARK: - main

setvbuf(stdout, nil, _IOLBF, 0) // flush each line, also when piped to a file

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "probe":
    var rest = Array(args.dropFirst())
    var hold: Int?
    if let i = rest.firstIndex(of: "--hold"), i + 1 < rest.count {
        hold = Int(rest[i + 1])
        rest.removeSubrange(i...(i + 1))
    }
    runProbe(total: rest.first.flatMap(Int.init) ?? 300,
             speed: rest.dropFirst().first.flatMap(Double.init) ?? 100,
             holdButton: hold)
case "run": runEngine(arguments: Array(args.dropFirst()))
case "buttons": runButtons()
case "daemon":
    let dry = args.contains("--dry-run")
    guard dry || MouseOutput.isRoot else { fail(rootHint) }
    Daemon(dryRun: dry).run()
case "mice":
    let mice = MouseActivityMonitor()
    mice.onActivity = { print("mouse activity: \($0)") }
    let ok = mice.start()
    for device in mice.devices() { print("\(device.usable ? "watching" : "CANNOT READ"): \(device.name)") }
    guard ok else { fail("no readable mouse (Input Monitoring permission?)") }
    print("move or click a mouse; the Karabiner virtual mouse must NOT show up. ⌃C quits.")
    withExtendedLifetime(mice) { RunLoop.main.run() }
case "dump-config": print(Settings().jsonString())
default: print(usage)
}
