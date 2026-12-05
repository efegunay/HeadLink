#!/usr/bin/env python3
"""Refit the gaze-snap model with head-angle terms, learned from data.

Inputs (in ~/Library/Application Support/HeadLink/tests/):
  - gaze-calibration-dots.json : detailed Gaze Test dots (eye + head offset, head still)
  - the latest pointing test JSON that has gazeSamples (button-2 presses, labeled with the
    target the user was looking at, head moving)

Reports how much of the current snap error is systematic (removed by the refit) versus
random (left after a leave-one-out refit), and with --write saves the head-aware model to
gaze-calibration.json (the menu app picks it up on "Reload Profile").

Features: 1, eyeYaw, eyePitch, eyeYaw², eyePitch², eyeYaw·eyePitch, headYaw, headPitch.
"""
import datetime
import glob
import json
import math
import os
import statistics as st
import sys

BASE = os.path.expanduser("~/Library/Application Support/HeadLink")


def solve(a, b):
    n = len(a[0])
    m = [[0.0] * (n + 1) for _ in range(n)]
    for row, t in zip(a, b):
        for i in range(n):
            for j in range(n):
                m[i][j] += row[i] * row[j]
            m[i][n] += row[i] * t
    for i in range(n):
        m[i][i] += 1e-6
    for c in range(n):
        p = max(range(c, n), key=lambda r: abs(m[r][c]))
        m[c], m[p] = m[p], m[c]
        for r in range(n):
            if r != c:
                f = m[r][c] / m[c][c]
                m[r] = [x - f * y for x, y in zip(m[r], m[c])]
    return [m[i][n] / m[i][i] for i in range(n)]


def feats(ey, ep, hy, hp):
    return [1, ey, ep, ey * ey, ep * ep, ey * ep, hy, hp]


def main():
    write = "--write" in sys.argv
    cal = json.load(open(f"{BASE}/tests/gaze-calibration-dots.json"))
    runs = sorted(glob.glob(f"{BASE}/tests/*-standard.json") + glob.glob(f"{BASE}/tests/*-fine.json"), key=os.path.getmtime)
    runs = [r for r in runs if len(json.load(open(r)).get("gazeSamples", [])) >= 10]
    if not runs:
        sys.exit("no pointing test with >= 10 gaze snap samples yet")
    run = runs[-1]
    samples = json.load(open(run))["gazeSamples"]
    w, h = cal["screenWidth"], cal["screenHeight"]
    print(f"calibration dots: {len(cal['dots'])} ({cal['source']}); snap samples: {len(samples)} ({os.path.basename(run)})")

    # Current error, as the app applied it (eye-only model + assumed head term + bias).
    ex = [s["predictedX"] - s["targetX"] for s in samples]
    ey = [s["predictedY"] - s["targetY"] for s in samples]
    print(f"\ncurrent snap error  : mean |x| {st.mean(map(abs, ex))*100:4.1f}% width, |y| {st.mean(map(abs, ey))*100:4.1f}% height"
          f"   (mean signed x {st.mean(ex)*100:+.1f}%, y {st.mean(ey)*100:+.1f}% → systematic offset)")

    rows = [(feats(d["eyeYaw"], d["eyePitch"], d["headYaw"], d["headPitch"]), d["x"], d["y"]) for d in cal["dots"]]
    srows = [(feats(s["eyeYaw"], s["eyePitch"], s["headYaw"], s["headPitch"]), s["targetX"], s["targetY"]) for s in samples]

    # Leave-one-out over snap samples: train on all calibration dots + the other samples.
    lx, ly = [], []
    for k in range(len(srows)):
        train = rows + [r for i, r in enumerate(srows) if i != k]
        wx = solve([r[0] for r in train], [r[1] for r in train])
        wy = solve([r[0] for r in train], [r[2] for r in train])
        f, tx, ty = srows[k]
        lx.append(sum(a * b for a, b in zip(wx, f)) - tx)
        ly.append(sum(a * b for a, b in zip(wy, f)) - ty)
    print(f"refit (leave-one-out): mean |x| {st.mean(map(abs, lx))*100:4.1f}% width, |y| {st.mean(map(abs, ly))*100:4.1f}% height"
          "   → what remains is the random part")

    allrows = rows + srows
    wx = solve([r[0] for r in allrows], [r[1] for r in allrows])
    wy = solve([r[0] for r in allrows], [r[2] for r in allrows])
    if wx[6] > 0:
        print(f"\nlearned head term: {1/wx[6]:.0f}° of head yaw per screen width (assumed 57°)")
    if wy[7] < 0:
        print(f"                   {-1/wy[7]:.0f}° of head pitch per screen height (assumed {57*h/w:.0f}°)")

    if write:
        model = {"wx": wx, "wy": wy, "screenWidth": w, "screenHeight": h,
                 "validationErrorX": st.mean(map(abs, lx)), "validationErrorY": st.mean(map(abs, ly)),
                 "created": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
        json.dump(model, open(f"{BASE}/gaze-calibration.json", "w"), indent=2, sort_keys=True)
        print(f"\nwrote head-aware model to {BASE}/gaze-calibration.json — press Reload Profile in the menu")
    else:
        print("\n(dry run; add --write to save the head-aware model)")


if __name__ == "__main__":
    main()
