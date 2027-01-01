#!/usr/bin/env python3
"""Writes an invented walk over bumpy ground that gives way under the feet, with three faults put in on
purpose: left slides 6 mm at tick 200, right hangs 8 mm at tick 420, left sinks 9 mm at tick 800.

  make.py OUT.json [--clean]     --clean leaves the faults out"""
import json
import math
import pathlib
import sys

HZ, STEP, PITCH, NX, NZ = 600, 20, 0.02, 81, 21
TICKS = range(0, 1001, STEP)
SOLE = {"heel": [-0.06, 0.0, 0.0], "ball": [0.05, 0.0, 0.03], "toe": [0.08, 0.0, -0.02]}
# foot: when it stands, and where its joint is meanwhile. Each of these places is flat.
STANDS = {"left": [(0, 300, 0.20), (600, 1000, 1.00)], "right": [(300, 700, 0.60)]}


def pressed(foot, k, tick):
    """The foot presses 10 mm of snow down during its first 100 ticks."""
    begin, _, _ = STANDS[foot][k]
    return 0.010 * min(1, max(0, (tick - begin) / 100))


def bump(x):
    return 0.03 * math.sin(math.pi * x / 0.4) ** 2


def ground(x, z, tick):
    """Bumps, and a flat place pressed into them under each step."""
    for foot, stands in STANDS.items():
        for k, (_, _, at) in enumerate(stands):
            if abs(x - at) <= 0.121:
                return 0.03 - pressed(foot, k, tick)
    return bump(x)


def pose(foot, tick, faults):
    for k, (begin, end, at) in enumerate(STANDS[foot]):
        if begin <= tick <= end:
            x, y = at, 0.03 - pressed(foot, k, tick)
            if faults and foot == "left" and begin == 0 and tick >= 200:
                x += 0.006
            if faults and foot == "right" and tick == 420:
                y += 0.008
            if faults and foot == "left" and tick == 800:
                y -= 0.009
            return x, y, 300.0
    if foot == "left":
        u = (tick - 300) / 300
        return 0.20 + 0.80 * u, 0.02 + 0.16 * math.sin(math.pi * u), 0.0
    return (0.60, 0.20, 0.0)


def motion(faults=True):
    supports = []
    for foot in STANDS:
        poses = []
        for tick in TICKS:
            x, y, load = pose(foot, tick, faults)
            poses.append({"tick": tick, "joint": [1, 0, 0, x, 0, 1, 0, y, 0, 0, 1, 0.2], "load_n": load})
        supports.append({"id": foot, "contact_n": 20, "points": SOLE, "poses": poses})
    y = [round(ground(ix * PITCH, iz * PITCH, t), 6) for t in TICKS for iz in range(NZ) for ix in range(NX)]
    return {"format": "support-audit/1", "hz": HZ, "near_mm": 2,
            "limits_mm": {"slip": 2, "creep": 4, "lift": 3, "sink": 3},
            "field": {"x0": 0, "z0": 0, "pitch": PITCH, "nx": NX, "nz": NZ, "ticks": list(TICKS), "y": y},
            "supports": supports}


if __name__ == "__main__":
    names = [a for a in sys.argv[1:] if a != "--clean"]
    if len(names) != 1:
        sys.exit(__doc__)
    pathlib.Path(names[0]).write_text(json.dumps(motion("--clean" not in sys.argv)) + "\n", encoding="utf-8")
