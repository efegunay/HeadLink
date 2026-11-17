#!/usr/bin/env python3
"""Gaze accuracy analysis for the menu's "Gaze Test".

Pairs the dot schedule (~/Library/Application Support/HeadLink/tests/*-gaze.json, latest by
default) with the daemon trace (/Library/Logs/HeadLink-trace.txt). For each of the 9 dots it
takes the samples after a 0.8 s settle time, then fits linear maps from head and/or ARKit eye
angles to the screen position. Accuracy is leave-one-out: each dot is predicted by a model fit
on the other 8, so the error is not flattered by overfitting. Pure Python (no numpy).

Usage: python3 tools/analyze_gaze.py [gaze.json] [trace.txt] [--screen-cm 70.8] [--distance-cm 65]
"""
import glob
import json
import math
import os
import re
import statistics as st
import sys

SETTLE = 0.8  # seconds after a dot appears before samples count (saccade + settling)


def solve(a, b):
    """Least squares via normal equations with Gauss-Jordan elimination."""
    n = len(a[0])
    ata = [[sum(r[i] * r[j] for r in a) for j in range(n)] for i in range(n)]
    atb = [sum(r[i] * y for r, y in zip(a, b)) for i in range(n)]
    for i in range(n):
        ata[i][i] += 1e-9  # tiny ridge for stability
    m = [row + [v] for row, v in zip(ata, atb)]
    for c in range(n):
        p = max(range(c, n), key=lambda r: abs(m[r][c]))
        m[c], m[p] = m[p], m[c]
        for r in range(n):
            if r != c and m[c][c] != 0:
                f = m[r][c] / m[c][c]
                m[r] = [x - f * y for x, y in zip(m[r], m[c])]
    return [m[i][n] / m[i][i] if m[i][i] else 0 for i in range(n)]


def loo_error(features, targets):
    """Leave-one-out mean absolute error of a linear model (with intercept)."""
    errs = []
    for k in range(len(features)):
        a = [[1.0] + f for i, f in enumerate(features) if i != k]
        b = [t for i, t in enumerate(targets) if i != k]
        w = solve(a, b)
        pred = w[0] + sum(wi * fi for wi, fi in zip(w[1:], features[k]))
        errs.append(abs(pred - targets[k]))
    return st.mean(errs), max(errs)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opts = dict(zip(sys.argv[1::], sys.argv[2::]))
    screen_cm = float(opts.get("--screen-cm", 70.8))     # 32" 16:9 width
    distance_cm = float(opts.get("--distance-cm", 65))
    tests = os.path.expanduser("~/Library/Application Support/HeadLink/tests")
    gaze_file = args[0] if args else max(glob.glob(f"{tests}/*-gaze.json"), key=os.path.getmtime)
    trace_file = args[1] if len(args) > 1 else "/Library/Logs/HeadLink-trace.txt"

    schedule = json.load(open(gaze_file))
    rows = [tuple(map(float, m)) for m in re.findall(
        r"trace t ([\d.]+) raw ([-+\d.]+) ([-+\d.]+) .*? eye ([-+\d.]+) ([-+\d.]+)", open(trace_file).read())]
    print(f"schedule: {gaze_file}\ntrace: {trace_file} ({len(rows)} samples)\n")

    per_point = []
    for p in schedule["points"]:
        s = [r for r in rows if p["start"] + SETTLE <= r[0] <= p["end"]]
        if len(s) < 10:
            print(f"dot {p['index']}: only {len(s)} samples — tracking lost?"); continue
        per_point.append({
            "x": p["x"], "y": p["y"], "set": p.get("set", "calibration"),
            "head": (st.median(r[1] for r in s), st.median(r[2] for r in s)),
            "eye": (st.median(r[3] for r in s), st.median(r[4] for r in s)),
            "eye_sd": (st.pstdev(r[3] for r in s), st.pstdev(r[4] for r in s)),
            "head_range": (max(r[1] for r in s) - min(r[1] for r in s), max(r[2] for r in s) - min(r[2] for r in s)),
        })

    print("dot  pos(x,y)     head yaw/pitch      eye yaw/pitch (±sd)")
    for d in per_point:
        print(f"     ({d['x']:.1f},{d['y']:.1f})   {d['head'][0]:+6.2f} {d['head'][1]:+6.2f}    "
              f"{d['eye'][0]:+6.2f} {d['eye'][1]:+6.2f}  (±{d['eye_sd'][0]:.2f} ±{d['eye_sd'][1]:.2f})")
    hy = [d["head"][0] for d in per_point]; ey = [d["eye"][0] for d in per_point]
    print(f"\nhead moved: yaw span {max(hy)-min(hy):.1f}°, eye yaw span {max(ey)-min(ey):.1f}°")

    deg_per_width = 2 * math.degrees(math.atan(screen_cm / 2 / distance_cm))
    height_ratio = schedule["screenHeight"] / schedule["screenWidth"]

    def lin_eye(d): return [d["eye"][0], d["eye"][1]]
    def quad_eye(d):
        a, b = d["eye"]
        return [a, b, a * a, b * b, a * b]
    def lin_head_eye(d): return [d["head"][0], d["head"][1], d["eye"][0], d["eye"][1]]
    models = [("eye, linear", lin_eye), ("eye, quadratic", quad_eye), ("head+eye, linear", lin_head_eye)]

    def fmt(ex, ey_):
        return f"x {ex:.3f} ≈ {ex*deg_per_width:4.1f}°   y {ey_:.3f} ≈ {ey_*deg_per_width*height_ratio:4.1f}°"

    cal = [d for d in per_point if d["set"] == "calibration"]
    val = [d for d in per_point if d["set"] == "validation"]
    print(f"\n{len(cal)} calibration dots, {len(val)} validation dots; "
          f"≈ degrees at {distance_cm:.0f} cm ({deg_per_width:.0f}° per screen width)")

    print("\nleave-one-out on calibration dots (mean abs error):")
    for name, f in models:
        if len(cal) <= len(f(cal[0])) + 2:
            print(f"  {name:17s} (too few dots)"); continue
        ex, _ = loo_error([f(d) for d in cal], [d["x"] for d in cal])
        ey_, _ = loo_error([f(d) for d in cal], [d["y"] for d in cal])
        print(f"  {name:17s} {fmt(ex, ey_)}")

    if val:
        print("\nheld-out validation dots (model fit on calibration only):")
        for name, f in models:
            a = [[1.0] + f(d) for d in cal]
            wx = solve(a, [d["x"] for d in cal]); wy = solve(a, [d["y"] for d in cal])
            px = [wx[0] + sum(w * v for w, v in zip(wx[1:], f(d))) for d in val]
            py = [wy[0] + sum(w * v for w, v in zip(wy[1:], f(d))) for d in val]
            ex = st.mean(abs(p - d["x"]) for p, d in zip(px, val))
            ey_ = st.mean(abs(p - d["y"]) for p, d in zip(py, val))
            worst = max(math.hypot(p - d["x"], (q - d["y"]) * height_ratio) for p, q, d in zip(px, py, val))
            print(f"  {name:17s} {fmt(ex, ey_)}   worst dot {worst:.3f} of width ≈ {worst*deg_per_width:.1f}°")


if __name__ == "__main__":
    main()
