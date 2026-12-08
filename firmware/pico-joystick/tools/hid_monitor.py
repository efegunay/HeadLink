#!/usr/bin/env python3
"""Watch the Pico joystick's HID reports on the Mac and measure how smooth they are.

macOS only, no extra packages (IOKit via ctypes, non-exclusive: GeForce NOW and
axis_sweep.py --hid keep working while this runs).

Every second it prints the report rate, the largest gap between reports and X/Y.
"""

import os
import struct
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import machid  # noqa: E402

VID = 0x044F
PIDS = (0x0402, 0xB68D)


def main():
    try:
        dev = machid.Device(VID, PIDS)
    except OSError as e:
        sys.exit(f"Pico joystick not available: {e}")
    print(f"Opened {dev.product} 044f:{dev.pid:04x} serial {dev.serial}. Ctrl+C to stop.")

    st = {"count": 0, "last": None, "max_gap": 0.0, "gaps": 0, "x": 32768, "y": 32768}

    def on_report(data):
        now = time.perf_counter()
        if not data or data[0] != 1 or len(data) < 8:
            return
        if dev.pid == 0xB68D:
            st["x"], st["y"] = (v * 65535 // 1023 for v in struct.unpack_from("<HH", data, 1))
        else:
            st["x"], st["y"] = struct.unpack_from("<HH", data, 4)
        if st["last"] is not None:
            gap = now - st["last"]
            st["max_gap"] = max(st["max_gap"], gap)
            if gap > 0.025:
                st["gaps"] += 1
        st["last"] = now
        st["count"] += 1

    dev.on_input(on_report)
    try:
        while True:
            t0 = time.perf_counter()
            dev.run(1.0)
            dt = time.perf_counter() - t0
            print(f"{st['count'] / dt:6.1f} reports/s  max gap {st['max_gap'] * 1000:6.1f} ms  "
                  f"gaps>25ms {st['gaps']:3d}  X {st['x'] - 32768:+6d}  Y {st['y'] - 32768:+6d}")
            st.update(count=0, max_gap=0.0, gaps=0)
    except KeyboardInterrupt:
        pass
    finally:
        dev.close()


if __name__ == "__main__":
    main()
