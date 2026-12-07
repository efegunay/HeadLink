#!/usr/bin/env python3
"""Test tool for the HeadLink Pico joystick firmware.

Talks to the Pico over USB serial (default, needs `pip3 install pyserial`) or
over Wi-Fi UDP (--udp, no extra packages).

Examples
  python3 axis_sweep.py info
  python3 axis_sweep.py sweep                    # both axes, slow sine
  python3 axis_sweep.py sweep --axis x           # only X moves (DCS binding)
  python3 axis_sweep.py sweep --axis y --pattern steps
  python3 axis_sweep.py sweep --pattern circle --period 4
  python3 axis_sweep.py sweep --delay 5 --duration 30   # 5 s to switch windows
  python3 axis_sweep.py hold 20000 -5000         # hold a fixed position
  python3 axis_sweep.py center
  python3 axis_sweep.py wifi-setup "MyWiFi" "password"   # switch to Wi-Fi mode
  python3 axis_sweep.py --udp auto info          # find the Pico on the LAN
  python3 axis_sweep.py --udp 192.168.1.50 sweep --axis x
  python3 axis_sweep.py --udp auto usb-mode      # back to USB serial mode
  python3 axis_sweep.py bootsel                  # reboot into UF2 bootloader
  python3 axis_sweep.py identity tflight         # pretend to be a T.Flight Hotas One (044f:b68d)
  python3 axis_sweep.py identity warthog         # back to Warthog Joystick (044f:0402)
  python3 axis_sweep.py hid-mode                 # HID only, no serial port
  python3 axis_sweep.py --hid sweep              # drive it through HID reports
  python3 axis_sweep.py --hid usb-mode           # back to serial mode

Axis values are -32767..32767 (0 = center). The firmware centers the axes by
itself if nothing arrives for 500 ms, so stopping this script recenters.
"""

import argparse
import math
import os
import socket
import sys
import time

VID = 0x044F
PIDS = (0x0402, 0xB68D)  # Warthog, T.Flight Hotas One identities
DEFAULT_UDP_PORT = 4950
AXIS_MAX = 32767


class SerialLink:
    def __init__(self, port):
        try:
            import serial
            import serial.tools.list_ports
        except ImportError:
            sys.exit("pyserial missing: pip3 install pyserial   (or use --udp)")
        if not port:
            matches = [p.device for p in serial.tools.list_ports.comports() if p.vid == VID and p.pid in PIDS]
            # macOS lists both /dev/cu.* and /dev/tty.*; cu does not wait for carrier.
            matches.sort(key=lambda d: (not d.startswith("/dev/cu."), d))
            if not matches:
                sys.exit("No Pico joystick serial port found (044f:0402 / 044f:b68d). Is it plugged in and in USB mode?")
            port = matches[0]
        self.name = port
        self.ser = serial.Serial(port, 115200, timeout=0.3)
        self.ser.dtr = True
        self.ser.reset_input_buffer()

    def send(self, line):
        self.ser.write((line + "\n").encode())

    def read_reply(self, wait=1.0):
        end = time.time() + wait
        while time.time() < end:
            line = self.ser.readline().decode(errors="replace").strip()
            if line:
                return line
        return None


class HidLink:
    """HID-only mode: commands travel inside HID reports (no serial port).

    Uses machid (IOKit, non-exclusive open) so GeForce NOW keeps reading the
    joystick while this script writes to it."""

    def __init__(self):
        if sys.platform != "darwin":
            sys.exit("--hid is macOS only")
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        import machid
        self.machid = machid
        try:
            self.dev = machid.Device(VID, PIDS)
        except OSError as e:
            sys.exit(f"Pico joystick (044f:0402 / 044f:b68d) not available: {e}")
        self.pid = self.dev.pid
        self.name = f"hid://044f:{self.pid:04x} ({self.dev.serial})"

    def send(self, line):
        parts = line.split()
        if parts and parts[0] == "A" and len(parts) == 3:
            x, y = (max(-32767, min(32767, int(v))) for v in parts[1:])
            payload = b"a" + x.to_bytes(2, "little", signed=True) + y.to_bytes(2, "little", signed=True)
        else:
            payload = line.encode()
        if self.pid == 0xB68D:
            self.dev.set_report(self.machid.kIOHIDReportTypeFeature, bytes([0xF2]) + payload[:63].ljust(63, b"\0"))
        else:
            self.dev.set_report(self.machid.kIOHIDReportTypeOutput, bytes([0x01]) + payload[:11].ljust(11, b"\0"))

    def read_reply(self, wait=1.0):
        return None


class UdpLink:
    def __init__(self, host, port):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        self.sock.settimeout(0.3)
        if host == "auto":
            host = self.discover(port)
        self.addr = (host, port)
        self.name = f"udp://{host}:{port}"

    def discover(self, port):
        print(f"Searching for the Pico (broadcast on UDP {port})...")
        for _ in range(10):
            self.sock.sendto(b"I\n", ("255.255.255.255", port))
            try:
                data, addr = self.sock.recvfrom(512)
            except socket.timeout:
                continue
            if data.startswith(b"HLJOY"):
                print(f"Found {addr[0]}: {data.decode().strip()}")
                return addr[0]
        sys.exit("No Pico answered. Is it in Wi-Fi mode and on the same network? (LED blinking fast = still connecting)")

    def send(self, line):
        self.sock.sendto((line + "\n").encode(), self.addr)

    def read_reply(self, wait=1.0):
        end = time.time() + wait
        while time.time() < end:
            try:
                data, _ = self.sock.recvfrom(512)
                return data.decode(errors="replace").strip()
            except socket.timeout:
                pass
        return None


def command(link, line, expect_reply=True):
    link.send(line)
    if expect_reply:
        reply = link.read_reply()
        print(reply if reply else "(no reply)")


def pattern_value(pattern, t, period):
    """Returns (u, v) in -1..1 for time t."""
    phase = (t % period) / period
    if pattern == "sine":
        u = math.sin(2 * math.pi * phase)
        return u, u
    if pattern == "circle":
        a = 2 * math.pi * phase
        return math.cos(a), math.sin(a)
    if pattern == "steps":
        # center -> full + -> center -> full - , each a quarter period
        u = [0.0, 1.0, 0.0, -1.0][int(phase * 4) % 4]
        return u, u
    if pattern == "triangle":
        u = 4 * phase - 1 if phase < 0.5 else 3 - 4 * phase
        return u, u
    raise ValueError(pattern)


def countdown(seconds):
    for left in range(int(seconds), 0, -1):
        print(f"\rStarting in {left}... switch to the game window", end="", flush=True)
        time.sleep(1)
    if seconds:
        print()


def ease_to_center(link, x, y, seconds=0.6, rate=100.0):
    """Glide back to center instead of snapping."""
    steps = max(1, int(seconds * rate))
    for i in range(1, steps + 1):
        k = 1 - i / steps
        k = k * k * (3 - 2 * k)  # smoothstep
        link.send(f"A {int(x * k)} {int(y * k)}")
        time.sleep(1.0 / rate)
    link.send("C")


def run_sweep(link, args):
    if args.smooth is not None:
        command(link, f"M {args.smooth}")
    if args.stream is not None:
        command(link, f"S {args.stream}")
    countdown(args.delay)
    amp = int(AXIS_MAX * max(0.0, min(1.0, args.amplitude)))
    interval = 1.0 / args.rate
    print(f"Sweeping axis={args.axis} pattern={args.pattern} period={args.period}s rate={args.rate}Hz "
          f"amplitude={args.amplitude:.2f} via {link.name}. Ctrl+C to stop.")
    start = time.time()
    next_t = start
    last_print = 0.0
    x = y = 0
    try:
        while args.duration <= 0 or time.time() - start < args.duration:
            t = time.time() - start
            u, v = pattern_value(args.pattern, t, args.period)
            x = int(u * amp) if args.axis in ("both", "x") else 0
            y = int(v * amp) if args.axis in ("both", "y") else 0
            if args.invert_y:
                y = -y
            link.send(f"A {x} {y}")
            if t - last_print >= 0.25:
                bar = lambda val: ("#" * int(10 * (val + AXIS_MAX) / AXIS_MAX)).ljust(20)
                print(f"\r  X {x:+6d} [{bar(x)}]  Y {y:+6d} [{bar(y)}]", end="", flush=True)
                last_print = t
            next_t += interval
            time.sleep(max(0.0, next_t - time.time()))
    except KeyboardInterrupt:
        pass
    ease_to_center(link, x, y, rate=args.rate)
    print("\nCentered.")


def run_hold(link, args):
    countdown(args.delay)
    print(f"Holding X={args.x} Y={args.y} via {link.name}. Ctrl+C to stop.")
    try:
        while True:
            link.send(f"A {args.x} {args.y}")
            time.sleep(0.05)
    except KeyboardInterrupt:
        pass
    link.send("C")
    print("\nCentered.")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", help="serial port (default: auto-detect 044f:0402)")
    ap.add_argument("--udp", metavar="HOST", help="use Wi-Fi UDP instead of serial; HOST or 'auto'")
    ap.add_argument("--udp-port", type=int, default=DEFAULT_UDP_PORT)
    ap.add_argument("--hid", action="store_true", help="HID-only mode: send through HID reports (macOS)")
    sub = ap.add_subparsers(dest="cmd", required=True)

    sub.add_parser("info", help="print firmware info")
    sub.add_parser("center", help="center axes and release buttons")

    sw = sub.add_parser("sweep", help="move the axes")
    sw.add_argument("--axis", choices=["both", "x", "y"], default="both")
    sw.add_argument("--pattern", choices=["sine", "triangle", "steps", "circle"], default="sine")
    sw.add_argument("--period", type=float, default=4.0, help="seconds per cycle (default 4)")
    sw.add_argument("--rate", type=float, default=100.0, help="updates per second (default 100)")
    sw.add_argument("--amplitude", type=float, default=1.0, help="0..1 of full range (default 1)")
    sw.add_argument("--duration", type=float, default=0, help="seconds, 0 = until Ctrl+C")
    sw.add_argument("--invert-y", action="store_true")
    sw.add_argument("--delay", type=int, default=0, help="countdown seconds before starting")
    sw.add_argument("--smooth", type=int, default=None, metavar="MS",
                    help="Pico output smoothing: -1 auto (default in firmware 1.5+), 0 off, or a fixed window")
    sw.add_argument("--stream", type=int, default=None, metavar="HZ",
                    help="make the Pico repeat reports at HZ (0 = only on change); stays until replug")

    hd = sub.add_parser("hold", help="hold a fixed position")
    hd.add_argument("x", type=int)
    hd.add_argument("y", type=int)
    hd.add_argument("--delay", type=int, default=0, help="countdown seconds before starting")

    bt = sub.add_parser("button", help="hold buttons for 1 s (mask, e.g. 1 = button 1)")
    bt.add_argument("mask", type=lambda s: int(s, 0))

    tm = sub.add_parser("timeout", help="set the auto-center timeout in ms (0 = never, not saved)")
    tm.add_argument("ms", type=int)

    wf = sub.add_parser("wifi-setup", help="save Wi-Fi and switch the Pico to Wi-Fi mode (serial only)")
    wf.add_argument("ssid")
    wf.add_argument("password")
    wf.add_argument("--listen-port", type=int, default=DEFAULT_UDP_PORT)

    idp = sub.add_parser("identity", help="which device the Pico pretends to be (saved, reboots)")
    idp.add_argument("name", choices=["warthog", "tflight"])

    gt = sub.add_parser("gen-test", help="Pico draws the demo circle while the Mac sends no-op traffic")
    gt.add_argument("--traffic", type=float, default=0, help="no-op messages per second from the Mac (0 = none)")
    gt.add_argument("--duration", type=float, default=15)
    gt.add_argument("--delay", type=int, default=5)

    sub.add_parser("hid-mode", help="switch the Pico to HID-only mode (no serial; then use --hid)")
    sub.add_parser("demo", help="HID-only demo: the Pico draws circles itself (hold BOOTSEL 3 s to leave)")
    sub.add_parser("usb-mode", help="switch the Pico back to USB serial mode")
    sub.add_parser("bootsel", help="reboot into the UF2 bootloader (for reflashing)")

    args = ap.parse_args()
    if args.hid:
        link = HidLink()
    elif args.udp:
        link = UdpLink(args.udp, args.udp_port)
    else:
        link = SerialLink(args.port)

    if args.cmd == "info":
        command(link, "I")
    elif args.cmd == "center":
        command(link, "C", expect_reply=False)
        print("Centered.")
    elif args.cmd == "sweep":
        run_sweep(link, args)
    elif args.cmd == "hold":
        run_hold(link, args)
    elif args.cmd == "button":
        end = time.time() + 1.0
        while time.time() < end:
            link.send(f"B {args.mask}")
            time.sleep(0.05)
        link.send("C")
        print("Done.")
    elif args.cmd == "timeout":
        command(link, f"T {args.ms}")
    elif args.cmd == "wifi-setup":
        if args.udp:
            sys.exit("wifi-setup only works over USB serial")
        if "\t" in args.ssid or "\t" in args.password:
            sys.exit("SSID/password must not contain tabs")
        command(link, f"W\t{args.ssid}\t{args.password}\t{args.listen_port}")
    elif args.cmd == "identity":
        command(link, "!P " + ("1" if args.name == "tflight" else "0"))
    elif args.cmd == "gen-test":
        countdown(args.delay)
        link.send("G 1")
        print(f"Pico circle on, Mac traffic {args.traffic:g}/s for {args.duration:g} s")
        end = time.time() + args.duration
        try:
            while time.time() < end:
                if args.traffic > 0:
                    link.send("N")
                    time.sleep(1.0 / args.traffic)
                else:
                    time.sleep(0.1)
        except KeyboardInterrupt:
            pass
        link.send("G 0")
        print("Done.")
    elif args.cmd == "hid-mode":
        command(link, "!H")
    elif args.cmd == "demo":
        command(link, "!D")
    elif args.cmd == "usb-mode":
        command(link, "!U")
    elif args.cmd == "bootsel":
        command(link, "!R")


if __name__ == "__main__":
    main()
