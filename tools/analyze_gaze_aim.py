#!/usr/bin/env python3
"""Analyze the Gaze Test "aim" mode (A): eye-only gaze snap accuracy with a drift reset
(recenter while looking at the center) before every target.

Usage: python3 tools/analyze_gaze_aim.py [file-gazeaim.json] [--distance-cm 65 --screen-cm 70.8]
"""
import glob
import json
import math
import os
import statistics as st
import sys

tests = os.path.expanduser("~/Library/Application Support/HeadLink/tests")
args = [a for a in sys.argv[1:] if not a.startswith("--")]
opts = dict(zip(sys.argv[1::], sys.argv[2::]))
path = args[0] if args else max(glob.glob(f"{tests}/*-gazeaim.json"), key=os.path.getmtime)
d = json.load(open(path))
S = d["samples"]
w, h = d["screenWidth"], d["screenHeight"]
deg_w = 2 * math.degrees(math.atan(float(opts.get("--screen-cm", 70.8)) / 2 / float(opts.get("--distance-cm", 65))))
deg_h = deg_w * h / w

ex = [s["predictedX"] - s["targetX"] for s in S]
ey = [s["predictedY"] - s["targetY"] for s in S]
dist = [math.hypot(a * w, b * h) for a, b in zip(ex, ey)]
print(f"{os.path.basename(path)}: {len(S)} targets, screen {w:.0f}×{h:.0f} pt\n")
print(f"mean |x| {st.mean(map(abs, ex))*100:4.1f}% width (≈{st.mean(map(abs, ex))*deg_w:.1f}°)   "
      f"mean |y| {st.mean(map(abs, ey))*100:4.1f}% height (≈{st.mean(map(abs, ey))*deg_h:.1f}°)")
print(f"signed mean x {st.mean(ex)*100:+.1f}%   y {st.mean(ey)*100:+.1f}%   (systematic offset left after drift reset)")
print(f"distance to target: median {st.median(dist):.0f} pt, 80th pct {sorted(dist)[int(len(dist)*0.8)]:.0f} pt, "
      f"max {max(dist):.0f} pt  (screen width {w:.0f} pt)")
print(f"head offset during presses: yaw ±{max(abs(s['headYaw']) for s in S):.1f}°, pitch ±{max(abs(s['headPitch']) for s in S):.1f}°")

print("\nby screen region (mean signed error x / y, % of width / height):")
for name, sel in [("left third", lambda s: s["targetX"] < 1 / 3), ("middle", lambda s: 1 / 3 <= s["targetX"] <= 2 / 3),
                  ("right third", lambda s: s["targetX"] > 2 / 3), ("top half", lambda s: s["targetY"] < 0.5),
                  ("bottom half", lambda s: s["targetY"] >= 0.5)]:
    g = [(a, b) for a, b, s in zip(ex, ey, S) if sel(s)]
    if g:
        print(f"  {name:12s} n={len(g):2d}  x {st.mean(a for a, _ in g)*100:+5.1f}%  y {st.mean(b for _, b in g)*100:+5.1f}%")
