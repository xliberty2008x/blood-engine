#!/usr/bin/env python3
"""Checks finished motion against a height field: where a loaded foot or paw slides, hangs or sinks.
Reads poses, never changes them. Python 3.9 or newer, nothing to install.

  audit.py MOTION.json [--report OUT.json] [--fps 30]

Exit code: 0 measured and within limits_mm, 1 over a limit, 2 the input cannot be measured."""
import argparse
import array
import json
import math
import pathlib
import sys

FORMAT = "support-audit/1"
MEASURES = ("slip", "creep", "lift", "sink")


class Bad(Exception):
    """An input nobody should guess about: a stable code, the place and what to do."""

    def __init__(self, code, where, fix):
        super().__init__(f"{code} at {where}: {fix}")
        self.code, self.where, self.fix = code, where, fix


def number(value, where):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        raise Bad("not_a_number", where, "give a finite number")
    return float(value)


def whole(value, where, least):
    if isinstance(value, bool) or not isinstance(value, int) or value < least:
        raise Bad("not_a_whole_number", where, f"give a whole number, {least} or more")
    return value


def numbers(value, count, where):
    if not isinstance(value, list) or len(value) != count:
        raise Bad("wrong_length", where, f"give a list of {count} numbers")
    return [number(v, f"{where}[{i}]") for i, v in enumerate(value)]


def known(table, allowed, where):
    if not isinstance(table, dict):
        raise Bad("not_an_object", where, "give a JSON object")
    for key in table:
        if key not in allowed:
            raise Bad("unknown_field", f"{where}.{key}", "use one of: " + ", ".join(allowed))
    return table


def need(table, key, where):
    if key not in table:
        raise Bad("missing_field", f"{where}.{key}", "add it")
    return table[key]


class Field:
    """Heights y[t,z,x] in metres over x0 + x*pitch, z0 + z*pitch, bilinear between the nodes."""

    def __init__(self, table, folder):
        known(table, ("x0", "z0", "pitch", "nx", "nz", "ticks", "y", "y_f32"), "field")
        self.x0, self.z0, self.pitch = (number(need(table, k, "field"), f"field.{k}") for k in ("x0", "z0", "pitch"))
        if self.pitch <= 0:
            raise Bad("not_positive", "field.pitch", "give the distance between nodes in metres")
        self.nx, self.nz = (whole(need(table, k, "field"), f"field.{k}", 2) for k in ("nx", "nz"))
        ticks = table.get("ticks")
        self.layers = None  # one layer without ticks holds for the whole motion
        if ticks is not None:
            if not isinstance(ticks, list) or not ticks:
                raise Bad("wrong_length", "field.ticks", "list the tick of every layer, or leave it out for still ground")
            self.layers = {whole(t, f"field.ticks[{i}]", 0): i for i, t in enumerate(ticks)}
            if len(self.layers) != len(ticks):
                raise Bad("repeated_tick", "field.ticks", "give every layer its own tick")
        size = self.nx * self.nz * (1 if ticks is None else len(ticks))
        if ("y" in table) == ("y_f32" in table):
            raise Bad("heights", "field", "give either y, a flat list, or y_f32, a file of little-endian float32")
        self.file = None
        if "y" in table:
            if not isinstance(table["y"], list) or len(table["y"]) != size:
                raise Bad("wrong_length", "field.y", f"give {size} heights: layer after layer, rows along z, x fastest")
            self.y = table["y"]
        else:
            if not isinstance(table["y_f32"], str):
                raise Bad("heights", "field.y_f32", "give a file name next to the motion file")
            path = folder / table["y_f32"]
            try:
                self.file = open(path, "rb")
            except OSError as error:
                raise Bad("no_file", "field.y_f32", error.strerror) from None
            if path.stat().st_size != size * 4:
                raise Bad("wrong_length", "field.y_f32", f"the file must hold {size} float32, {size * 4} bytes")

    def node(self, layer, ix, iz):
        at = (layer * self.nz + iz) * self.nx + ix
        if self.file is None:
            return number(self.y[at], f"field.y[{at}]")
        self.file.seek(at * 4)
        value = array.array("f", self.file.read(4))
        if sys.byteorder == "big":
            value.byteswap()
        return number(value[0], f"field.y_f32[{at}]")

    def layer(self, tick):
        if self.layers is None:
            return 0
        if tick not in self.layers:
            raise Bad("no_ground", f"tick {tick}", "add this tick to field.ticks: ground is not guessed between layers")
        return self.layers[tick]

    def at(self, tick, x, z):
        """Height and unit normal, or None outside the field."""
        u, v = (x - self.x0) / self.pitch, (z - self.z0) / self.pitch
        if not (0 <= u <= self.nx - 1 and 0 <= v <= self.nz - 1):
            return None
        ix, iz = min(int(u), self.nx - 2), min(int(v), self.nz - 2)
        fx, fz, k = u - ix, v - iz, self.layer(tick)
        a, b = self.node(k, ix, iz), self.node(k, ix + 1, iz)
        c, d = self.node(k, ix, iz + 1), self.node(k, ix + 1, iz + 1)
        height = (a * (1 - fx) + b * fx) * (1 - fz) + (c * (1 - fx) + d * fx) * fz
        dx = ((b - a) * (1 - fz) + (d - c) * fz) / self.pitch
        dz = ((c - a) * (1 - fx) + (d - b) * fx) / self.pitch
        long = math.sqrt(dx * dx + 1 + dz * dz)
        return height, (-dx / long, 1 / long, -dz / long)


def slide(field, start, end):
    """How far a point moved along the ground, in metres. Ground that only sinks or rises under the
    point carries it along, so a foot that presses snow down does not slide."""
    (t0, p, n0), (t1, q, n1) = start, end
    before, after = field.at(t0, p[0], p[2]), field.at(t1, p[0], p[2])
    d = [q[0] - p[0], q[1] - p[1] - (after[0] - before[0]), q[2] - p[2]]
    n = [a + b for a, b in zip(n0, n1)]
    along = sum(a * b for a, b in zip(d, n)) / sum(a * a for a in n)
    return math.sqrt(sum((a - along * b) ** 2 for a, b in zip(d, n)))


def measure(field, support, near, where):
    """One row for every pose of one foot."""
    known(support, ("id", "contact_n", "points", "poses"), where)
    name = need(support, "id", where)
    if not isinstance(name, str) or not name:
        raise Bad("no_name", f"{where}.id", "give a name")
    threshold = number(need(support, "contact_n", where), f"{where}.contact_n")
    if threshold <= 0:
        raise Bad("not_positive", f"{where}.contact_n", "give the load in newtons from which the foot stands")
    points = need(support, "points", where)
    if not isinstance(points, dict) or not points:
        raise Bad("no_points", f"{where}.points", "give points of the sole in joint space: {\"heel\": [x, y, z]}")
    points = {k: numbers(v, 3, f"{where}.points.{k}") for k, v in points.items()}
    poses = need(support, "poses", where)
    if not isinstance(poses, list) or not poses:
        raise Bad("no_poses", f"{where}.poses", "give at least one pose")

    rows, last, touch, start, stood = [], -1, {}, {}, {}
    for i, pose in enumerate(poses):
        here = f"{where}.poses[{i}]"
        known(pose, ("tick", "joint", "load_n"), here)
        tick = whole(need(pose, "tick", here), f"{here}.tick", 0)
        if tick <= last:
            raise Bad("ticks_out_of_order", f"{here}.tick", "sort poses by tick, one pose for a tick")
        last = tick
        m = numbers(need(pose, "joint", here), 12, f"{here}.joint")
        load = number(need(pose, "load_n", here), f"{here}.load_n")
        loaded, outside, gaps, now, stands = load >= threshold, [], {}, {}, {}
        for key, p in points.items():
            w = tuple(m[r] * p[0] + m[r + 1] * p[1] + m[r + 2] * p[2] + m[r + 3] for r in (0, 4, 8))
            ground = field.at(tick, w[0], w[2])
            if ground is None:
                outside.append(key)
                continue
            # The distance to the plane that touches the ground below the point.
            gaps[key] = (w[1] - ground[0]) * ground[1][1]
            if loaded:
                stands[key] = (tick, w, ground[1])
                if gaps[key] <= near:
                    now[key] = stands[key]
        row = {"tick": tick, "loaded": loaded, "slip": None, "creep": None, "lift": None, "sink": None, "at": {}}
        # A foot may roll from heel to toe, so each point answers only for the time it touches.
        start = {k: start.get(k, v) for k, v in now.items()}
        moved = {"slip": {k: slide(field, touch[k], v) for k, v in now.items() if k in touch},
                 "creep": {k: slide(field, start[k], v) for k, v in now.items() if k in touch}}
        if not moved["slip"]:
            # Loaded in both poses, yet no point touched in both: the foot hung or rolled over. At least
            # one point should have kept its place, so take the one that moved least.
            held = {k: slide(field, stood[k], v) for k, v in stands.items() if k in stood}
            if held:
                least = min(held, key=held.get)
                moved["slip"] = {least: held[least]}
        for what, each in moved.items():
            if each:
                row["at"][what] = max(each, key=each.get)
                row[what] = each[row["at"][what]] * 1000
        if gaps:
            low = min(gaps, key=gaps.get)
            row["sink"], row["at"]["sink"] = max(0.0, -gaps[low]) * 1000, low
            # With a point outside the field the lowest one is unknown, and so is the lift.
            if loaded and not outside:
                row["lift"], row["at"]["lift"] = max(0.0, gaps[low]) * 1000, low
        if outside:
            row["outside"] = outside
        rows.append(row)
        touch, stood = now, stands
    return name, rows


def audit(data, folder=pathlib.Path(".")):
    known(data, ("format", "hz", "near_mm", "limits_mm", "field", "supports"), "motion")
    if need(data, "format", "motion") != FORMAT:
        raise Bad("format", "motion.format", f"this version reads {FORMAT}")
    hz = whole(need(data, "hz", "motion"), "motion.hz", 1)
    near = number(data.get("near_mm", 2), "motion.near_mm")
    if near < 0:
        raise Bad("negative", "motion.near_mm", "give how close to the ground a point counts as touching")
    limits = known(data.get("limits_mm", {}), MEASURES, "limits_mm")
    limits = {k: number(v, f"limits_mm.{k}") for k, v in limits.items()}
    supports = need(data, "supports", "motion")
    if not isinstance(supports, list) or not supports:
        raise Bad("no_supports", "motion.supports", "give at least one foot")
    field = Field(need(data, "field", "motion"), folder)
    out = {"format": "support-audit-report/1", "hz": hz, "near_mm": near, "limits_mm": limits, "supports": {}}
    for i, support in enumerate(supports):
        name, rows = measure(field, support, near / 1000, f"supports[{i}]")
        if name in out["supports"]:
            raise Bad("repeated_name", f"supports[{i}].id", "give every foot its own name")
        worst = {}
        for what in MEASURES:
            seen = [r for r in rows if r[what] is not None]
            if seen:
                top = max(seen, key=lambda r: r[what])
                worst[what] = {"mm": top[what], "tick": top["tick"], "point": top["at"][what]}
        for row in rows:
            row["over"] = [k for k, limit in limits.items() if row[k] is not None and row[k] > limit]
        out["supports"][name] = {"worst": worst, "loaded": sum(r["loaded"] for r in rows),
                                 "outside": sum("outside" in r for r in rows), "poses": rows}
    return out


def show(report, fps):
    hz, over, outside = report["hz"], 0, 0

    def when(tick):
        text = f"tick {tick}  {tick / hz:.3f} s"
        return text + (f"  frame {tick * fps / hz:g}" if fps else "")

    for name, foot in report["supports"].items():
        print(f"{name}: {len(foot['poses'])} poses, {foot['loaded']} loaded")
        for what, top in foot["worst"].items():
            print(f"  {what:5} {top['mm']:8.2f} mm  {when(top['tick'])}  {top['point']}")
        if not foot["loaded"]:
            print("  never loaded: slip, creep and lift are not measured, check contact_n and load_n")
        for row in foot["poses"]:
            if row["over"]:
                over += 1
                print(f"  OVER  {when(row['tick'])}  " + "  ".join(f"{k} {row[k]:.2f} mm at {row['at'][k]}" for k in row["over"]))
        if foot["outside"]:
            outside += 1
            print(f"  outside the height field in {foot['outside']} poses, not measured there")
    if not report["limits_mm"]:
        print("no limits_mm: measured, not judged")
    else:
        print(f"{over} poses over limits_mm")
    return 2 if outside else 1 if over else 0


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("motion", type=pathlib.Path)
    parser.add_argument("--report", type=pathlib.Path, help="write every pose as JSON")
    parser.add_argument("--fps", type=float, help="also name the frame of the film")
    args = parser.parse_args(argv)
    try:
        try:
            data = json.loads(args.motion.read_text(encoding="utf-8"))
        except OSError as error:
            raise Bad("no_file", str(args.motion), error.strerror) from None
        except ValueError as error:
            raise Bad("not_json", str(args.motion), str(error)) from None
        if args.fps is not None and not (math.isfinite(args.fps) and args.fps > 0):
            raise Bad("not_positive", "--fps", "give frames per second")
        report = audit(data, args.motion.parent)
        if args.report:
            if args.report.resolve() == args.motion.resolve():
                raise Bad("same_file", "--report", "choose another name: the motion is never changed")
            args.report.write_text(json.dumps(report, indent=1, allow_nan=False) + "\n", encoding="utf-8")
    except Bad as error:
        print(error, file=sys.stderr)
        return 2
    return show(report, args.fps)


if __name__ == "__main__":
    sys.exit(main())
