#!/usr/bin/env python3
"""Offline check for the locator probe (D-106, docs/SPEC_LOCATOR.md M0, OQ-053).

    tools/.venv/bin/python -I tools/locate_fit.py <DungeonCrawlerForever.lua SavedVariables> [--build B]

Reads DungeonMapDB.probe.locate (written by /dm probe locate), looks up each pin's world position in data/raw/<build>/TaxiNodes.csv and
reports per round:
  - how many pins gave a reading, how many were clamped to the screen edge, after how many frames the reading settled;
  - for rounds made in the open world (UnitPosition known): fits camera yaw, pitch and a focal length to the readable pins and prints the
    pixel residual, i.e. whether the marker position follows the known world coordinates (P2/P5 of the spec);
  - for rounds inside an instance: only the reading statistics (position is unknown), plus the bearing spread of the readable pins.
World axes: x north, y west, z up. Screen: x right, y up (UI units of the marker frame). Nothing here is shipped.
"""
import csv, math, os, re, sys
import numpy as np
from lupa import LuaRuntime

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def load(path):
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(open(path, encoding="utf-8", errors="replace").read())
    db = lua.globals().DungeonMapDB
    loc = db and db.probe and db.probe.locate
    if not loc:
        sys.exit("no DungeonMapDB.probe.locate in that file (did you /reload after the rounds?)")
    rounds = []
    for r in loc.rounds.values():
        rounds.append({"when": r.when, "env": r.env, "before": r.before, "after": r.after, "summary": r.summary, "nav": r.nav, "pins": [p for p in r.pins.values()]})
    return rounds

def taxi(build):
    out = {}
    for row in csv.DictReader(open(os.path.join(ROOT, "data/raw", build, "TaxiNodes.csv"), encoding="utf-8")):
        if re.match(r"(Transport|Generic|Programmer|Quest Path)", row["Name_lang"]): continue  # boats/zeppelins move; the others are not real places
        out[int(row["ID"])] = (float(row["Pos_0"]), float(row["Pos_1"]), float(row["Pos_2"]), int(row["ContinentID"]), row["Name_lang"])
    return out

def parse_pin(s):
    m = re.match(r"(\d+) shown=(\S+) alpha=(\S+) reads\(.*?\)= (.*)$", s)
    pid = int(m.group(1)); reads = []
    for part in m.group(4).split(" | "):
        x, y, v, c = part.split(",")
        reads.append((float(x) if x not in ("nil", "SECRET") else None, float(y) if y not in ("nil", "SECRET") else None, v == "true", c == "true"))
    return pid, m.group(2) == "true", reads

def kv(text, key):
    m = re.search(key + r"=(\S+)", text)
    return m.group(1) if m else None

def project(params, pts, screen, eye, mirror):
    yaw, pitch, f = params
    cy, sy, cp, sp = math.cos(yaw), math.sin(yaw), math.cos(pitch), math.sin(pitch)
    fwd = np.array([cy * cp, sy * cp, sp]); right = np.array([sy, -cy, 0.0]) * (-1 if mirror else 1)
    up = np.cross(right, fwd) * (-1 if mirror else 1)
    d = pts - eye
    zc = d @ fwd
    with np.errstate(divide="ignore", invalid="ignore"):
        return np.stack([screen[0] / 2 + f * (d @ right) / zc, screen[1] / 2 + f * (d @ up) / zc], 1), zc

def residual(params, pts, obs, screen, eye, mirror):
    pr, zc = project(params, pts, screen, eye, mirror)
    r = np.where((zc > 0.1)[:, None], pr - obs, 5000.0)
    return float(np.sqrt(np.mean(np.sum(r * r, 1))))

def fit(pts, obs, screen, eye):
    best = None
    for mirror in (False, True):
        for yaw in np.radians(np.arange(0, 360, 10)):
            for pitch in np.radians((-20, 0, 20)):
                for f in (screen[1] * 0.8, screen[1] * 1.2, screen[1] * 1.8):
                    p = np.array([yaw, pitch, f]); step = np.array([0.2, 0.1, screen[1] * 0.2]); r0 = residual(p, pts, obs, screen, eye, mirror)
                    for _ in range(60):
                        improved = False
                        for i in range(3):
                            for s in (-1, 1):
                                q = p.copy(); q[i] += s * step[i]; r1 = residual(q, pts, obs, screen, eye, mirror)
                                if r1 < r0: p, r0, improved = q, r1, True
                        if not improved: step *= 0.5
                    if best is None or r0 < best[0]: best = (r0, p, mirror)
    return best


FOCAL_OVER_H = 1.055   # focal length / screen height seen in the open world (Gadgetzan 2026-12-23); the camera model does not depend on the map

def world_box(map_id):
    """World x/y box of an instance map from retail UiMapAssignment (data/raw/live), or None."""
    path = os.path.join(ROOT, "data/raw/live/UiMapAssignment.csv")
    if not os.path.exists(path): return None
    for row in csv.DictReader(open(path, encoding="utf-8")):
        if row["MapID"] == str(map_id):
            xs = sorted((float(row["Region_0"]), float(row["Region_3"]))); ys = sorted((float(row["Region_1"]), float(row["Region_4"])))
            return xs[0], xs[1], ys[0], ys[1]

def instance(r, env, m, navscale, pins, nodes):
    """Inside an instance the position is unknown: search the eye position (grid, then finer) that makes the markers fit a pinhole camera."""
    use = [(pid, rd) for pid, rd in pins if rd[2] and not rd[3]]
    mid = re.search(r"map=(\d+)", env); mid = mid.group(1) if mid else "?"
    if len(use) < 5:
        print(f"   instance {mid}: only {len(use)} free (unclamped) pins; need 5 for a position search. Turn the camera so more pins are in view."); return
    scale = float(navscale) if navscale else 0.64
    if not navscale: print("   (nav frame scale not recorded in this round: assuming 0.64)")
    screen = (float(m.group(1)) * float(m.group(3)) / scale, float(m.group(2)) * float(m.group(3)) / scale)
    pts = np.array([nodes[pid][:3] for pid, _ in use]); obs = np.array([[rd[0], rd[1]] for _, rd in use])
    box = world_box(mid)
    cx, cy, half = (((box[0] + box[1]) / 2, (box[2] + box[3]) / 2, max(box[1] - box[0], box[3] - box[2]) / 2 + 1500) if box else (0.0, 0.0, 6000.0))
    def quick(eye, step_f=0):
        best = None
        for yaw in np.radians(np.arange(0, 360, 30)):
            for pitch in np.radians((-25, -10, 10)):
                p = np.array([yaw, pitch, screen[1] * FOCAL_OVER_H]); step = np.array([0.1, 0.05, 0.0]); r0 = residual(p, pts, obs, screen, eye, False)
                for _ in range(40):
                    imp = False
                    for i in range(2):
                        for sg in (-1, 1):
                            q = p.copy(); q[i] += sg * step[i]; r1 = residual(q, pts, obs, screen, eye, False)
                            if r1 < r0: p, r0, imp = q, r1, True
                    if not imp: step *= 0.5
                if best is None or r0 < best[0]: best = (r0, p)
        return best
    grid = [(x, y) for x in np.arange(cx - half, cx + half + 1, half / 8) for y in np.arange(cy - half, cy + half + 1, half / 8)]
    res = sorted(((quick(np.array([x, y, 2.0]))[0], x, y) for x, y in grid))[:1]
    r0, bx, by = res[0]; fine = []
    for dx in np.arange(-half / 8, half / 8 + 1, half / 40):
        for dy in np.arange(-half / 8, half / 8 + 1, half / 40):
            rr, pp = quick(np.array([bx + dx, by + dy, 2.0])); fine.append((rr, bx + dx, by + dy, pp))
    rr, x, y, pp = min(fine, key=lambda t: t[0])
    inside = "no box known" if not box else ("inside" if box[0] <= x <= box[1] and box[2] <= y <= box[3] else f"outside by {max(box[0]-x, x-box[1], box[2]-y, y-box[3]):.0f} yd")
    print(f"   instance {mid}, {len(use)} free pins: best eye ({x:.0f}, {y:.0f}), rms {rr:.1f} px, camera yaw {math.degrees(pp[0]) % 360:.0f} pitch {math.degrees(pp[1]):.0f}; {inside} the dungeon box {tuple(round(v) for v in box) if box else ''}")
    print("   (an rms near 10 px or less with a clear minimum means the markers follow raw world coordinates inside the instance)")

def joint(rounds, idxs, truth=None):
    """Several rounds taken at ONE spot with different camera directions: one shared player position, own yaw/pitch per round.
    The camera sits `zoom` yards behind the character along its own view direction (third person)."""
    nodes = taxi(open(os.path.join(ROOT, "data/BUILD")).read().strip())
    sets = []
    for i in idxs:
        r = rounds[i - 1]; env = r["env"]
        m = re.search(r"screen=(\d+)x(\d+) worldscale=([\d.]+)", env); scale = float(kv(r["nav"] or "", "scale") or 0.64)
        screen = (float(m.group(1)) * float(m.group(3)) / scale, float(m.group(2)) * float(m.group(3)) / scale)
        use = []
        for ps in r["pins"]:
            pid, _, reads = parse_pin(ps); x, y, v, c = reads[-1]
            if v and not c and pid in nodes: use.append((pid, x, y))
        if len(use) >= 3:
            sets.append({"round": i, "screen": screen, "zoom": float(kv(env, "zoom") or 0), "pts": np.array([nodes[p][:3] for p, _, _ in use]), "obs": np.array([[x, y] for _, x, y in use])})
    mid = re.search(r"map=(\d+)", rounds[idxs[0] - 1]["env"]).group(1); box = world_box(mid)
    def cam(P, yaw, pitch, zoom):
        fwd = np.array([math.cos(yaw) * math.cos(pitch), math.sin(yaw) * math.cos(pitch), math.sin(pitch)])
        return P + np.array([0, 0, 2.0]) - fwd * zoom
    def fit_round(P, st):
        best = None
        for yaw in np.radians(np.arange(0, 360, 45)):
            p = np.array([yaw, np.radians(-10), st["screen"][1] * FOCAL_OVER_H]); step = np.array([0.15, 0.08, 0.0])
            r0 = residual(p, st["pts"], st["obs"], st["screen"], cam(P, p[0], p[1], st["zoom"]), False)
            for _ in range(30):
                imp = False
                for k in range(2):
                    for sg in (-1, 1):
                        q = p.copy(); q[k] += sg * step[k]; r1 = residual(q, st["pts"], st["obs"], st["screen"], cam(P, q[0], q[1], st["zoom"]), False)
                        if r1 < r0: p, r0, imp = q, r1, True
                if not imp: step *= 0.5
            if best is None or r0 < best[0]: best = (r0, p)
        return best
    def total(P):
        sq = n = 0; ps = []
        for st in sets:
            r0, p = fit_round(P, st); sq += r0 * r0 * len(st["pts"]); n += len(st["pts"]); ps.append(p)
        return math.sqrt(sq / n), ps
    x0, x1, y0, y1 = box if box else (-3000, 3000, -3000, 3000)
    best = None
    for x in np.arange(x0 - 300, x1 + 301, 60):
        for y in np.arange(y0 - 300, y1 + 301, 60):
            rr, _ = total(np.array([x, y, 0.0]))
            if best is None or rr < best[0]: best = (rr, x, y)
    for step in (30, 10, 3):
        c = best
        for dx in (-2, -1, 0, 1, 2):
            for dy in (-2, -1, 0, 1, 2):
                rr, _ = total(np.array([c[1] + dx * step, c[2] + dy * step, 0.0]))
                if rr < best[0]: best = (rr, c[1] + dx * step, c[2] + dy * step)
    rr, ps = total(np.array([best[1], best[2], 0.0]))
    print(f"joint fit of rounds {[st['round'] for st in sets]} ({sum(len(st['pts']) for st in sets)} pins): player at ({best[1]:.0f}, {best[2]:.0f}), rms {rr:.1f} px")
    for st, p in zip(sets, ps): print(f"   round {st['round']}: {len(st['pts'])} pins, camera yaw {math.degrees(p[0]) % 360:.0f} pitch {math.degrees(p[1]):.0f}")
    if truth: print(f"   known spot ({truth[0]:.0f}, {truth[1]:.0f}): off by {math.hypot(best[1] - truth[0], best[2] - truth[1]):.0f} yd (dx {best[1]-truth[0]:+.0f}, dy {best[2]-truth[1]:+.0f})")

def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if not args: sys.exit(__doc__)
    build = open(os.path.join(ROOT, "data/BUILD")).read().strip()
    if "--build" in sys.argv: build = sys.argv[sys.argv.index("--build") + 1]
    nodes = taxi(build)
    if "--joint" in sys.argv:  # --joint 6,7,8 [--truth x,y]
        idxs = [int(v) for v in sys.argv[sys.argv.index("--joint") + 1].split(",")]
        truth = [float(v) for v in sys.argv[sys.argv.index("--truth") + 1].split(",")] if "--truth" in sys.argv else None
        joint(load(args[0]), idxs, truth); return
    for n, r in enumerate(load(args[0]), 1):
        env = r["env"]
        print(f"\n== round {n}  {r['when']}  {r['summary']}\n   {env}\n   before: {r['before']}\n   after:  {r['after']}")
        pins, settle, clamped = [], [], 0
        for s in r["pins"]:
            pid, shown, reads = parse_pin(s)
            first = next((i + 1 for i, rd in enumerate(reads) if rd[2]), None)
            if first: settle.append(first)
            last = reads[-1]
            if last[3]: clamped += 1
            if last[0] is not None and pid in nodes: pins.append((pid, last))
        print(f"   readable {len(pins)}, clamped {clamped}, frames until valid: " + (f"min {min(settle)} median {sorted(settle)[len(settle)//2]} max {max(settle)}" if settle else "never valid"))
        m = re.search(r"screen=(\d+)x(\d+) worldscale=([\d.]+)", env)
        navscale = kv(r["nav"] or "", "scale") or kv(env, "scale")
        up = re.search(r"unitpos=(\S+),(\S+),(\S+) map=(\S+)", r["before"])
        if not (m and up and up.group(1) not in ("nil", "SECRET")):
            instance(r, env, m, navscale, pins, nodes)
            continue
        screen = (float(m.group(1)) * float(m.group(3)) / float(navscale or 1), float(m.group(2)) * float(m.group(3)) / float(navscale or 1))
        zoom = float(kv(env, "zoom") or 0)
        pos = np.array([float(up.group(1)), float(up.group(2)), float(up.group(3))])
        use = [(pid, rd) for pid, rd in pins if not rd[3] and rd[2]]  # any continent: the game draws pins at their raw coordinates (seen 2026-12-23 in Gadgetzan)
        if len(use) < 4: print(f"   open world but only {len(use)} unclamped valid pins on this continent: need 4"); continue
        pts = np.array([nodes[pid][:3] for pid, _ in use]); obs = np.array([[rd[0], rd[1]] for _, rd in use])
        # the camera sits 'zoom' yards behind the character; its direction is unknown, so the eye is part of the search through yaw: try with zoom 0 and zoom
        for label, back in (("camera at the character", 0.0), (f"camera {zoom} yd behind", zoom)):
            res = None
            for _ in range(2):
                eye = pos + np.array([0, 0, 2.0])
                r1, p, mirror = fit(pts, obs, screen, eye)
                if back:
                    fwd = np.array([math.cos(p[0]) * math.cos(p[1]), math.sin(p[0]) * math.cos(p[1]), math.sin(p[1])]); eye = eye - fwd * back
                    r1, p, mirror = fit(pts, obs, screen, eye)
                res = (r1, p, mirror); break
            r1, p, mirror = res
            print(f"   {label}: rms {r1:.1f} px over {len(use)} pins (screen {screen[0]:.0f}x{screen[1]:.0f}), yaw {math.degrees(p[0]) % 360:.0f} deg, pitch {math.degrees(p[1]):.0f} deg, focal {p[2]:.0f}, mirror {mirror}")
    print("\nA small rms (a few px) in the open world means the marker follows world coordinates and the camera model is right.")

if __name__ == "__main__":
    main()
