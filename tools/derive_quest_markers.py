#!/usr/bin/env python3
"""Quest markers (start / turn-in / quest items) of the painted maps, carried onto the stitched maps through the bosses placed on both (D-108 method).

    tools/.venv/bin/python tools/derive_quest_markers.py [instanceMapID ...] [--dry]

For every painted floor that has quest markers: the bosses with a position on that floor AND on a stitched floor give a least-squares affine map painted floor ->
stitched floor (fractions of the picture, like the addon's own carry-over); the stitched floor is the one most of those bosses are on. Each quest marker that the
instance has no marker of the same kind and quest on a stitched floor yet is carried over and added to data/manual/markers.csv (stitched floor id). Needs three
bosses that are not in a line (fewer: the floor is reported, not guessed); a marker that lands outside the picture is reported, not added. Run tools/gen_dungeons.py
afterwards. The rows are first drafts: check them in game (/dm edit moves or removes them; the next import keeps what you leave)."""
import collections, csv, math, os, re, sys
from lupa import LuaRuntime
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
M = os.path.join(ROOT, "data/manual/")
KINDS = ("queststart", "questend", "questitem")
args = [a for a in sys.argv[1:] if not a.startswith("--")]
DRY = "--dry" in sys.argv
want = set(map(int, args)) or None

# stitched floor ids per instance (900000 + inst * 10 + n)
st = "".join(open(os.path.join(ROOT, "addon/DungeonCrawlerForever/Data", f), encoding="utf-8").read() for f in ("ArtStitched.lua", "ArtForever.lua"))
sfloors = collections.defaultdict(set)
for fid in set(map(int, re.findall(r"uiMapID = (9\d{5})", st))): sfloors[(fid - 900000) // 10].add(fid)

L = LuaRuntime(unpack_returned_tuples=True)
load = L.eval("function(src) local ns = {}; load(src)('x', ns); return ns end")
dun = load(open(os.path.join(ROOT, "addon/DungeonCrawlerForever/Data/Dungeons.lua"), encoding="utf-8").read()).Dungeons
quests = load(open(os.path.join(ROOT, "addon/DungeonCrawlerForever/Data/Quests.lua"), encoding="utf-8").read()).QuestData
qname = {}
for inst in quests.keys():
    t = quests[inst]
    for i in range(1, len(t) + 1): qname[str(t[i]["id"])] = t[i]["name"]

painted = collections.defaultdict(dict)  # inst -> boss -> (floor, x, y) on the painted maps
for inst in dun.keys():
    bl = dun[inst]["bosses"]
    for i in range(1, len(bl) + 1):
        b = bl[i]
        if b["x"] is not None and b["floor"] is not None: painted[int(inst)][b["name"]] = (int(b["floor"]), float(b["x"]), float(b["y"]))
for r in csv.DictReader(open(M + "bosses.csv", encoding="utf-8")):  # recorded ones (newest knowledge) win
    painted[int(r["instanceMapID"])][r["name"]] = (int(r["uiMapID"]), float(r["x"]), float(r["y"]))
onst = collections.defaultdict(dict)
for r in csv.DictReader(open(M + "bosses_stitched.csv", encoding="utf-8")):
    onst[int(r["instanceMapID"])][r["name"]] = (int(r["uiMapID"]), float(r["x"]), float(r["y"]))

def solve(A, bv):  # 3 unknowns, least squares by the normal equations
    n = [[sum(a[i] * a[j] for a in A) for j in range(3)] + [sum(a[i] * v for a, v in zip(A, bv))] for i in range(3)]
    for i in range(3):
        p = max(range(i, 3), key=lambda k: abs(n[k][i]))
        if abs(n[p][i]) < 1e-9: return None
        n[i], n[p] = n[p], n[i]
        for k in range(i + 1, 3):
            f = n[k][i] / n[i][i]
            for j in range(i, 4): n[k][j] -= f * n[i][j]
    x = [0, 0, 0]
    for i in (2, 1, 0): x[i] = (n[i][3] - sum(n[i][j] * x[j] for j in range(i + 1, 3))) / n[i][i]
    return x

# the game's own floors of a painted dungeon have world bounds; a stitched floor with a world frame (`from`) takes a point of such a floor by its world position
art = open(os.path.join(ROOT, "addon/DungeonCrawlerForever/Data/Art.lua"), encoding="utf-8").read()
def bounds(inst, pf):
    m = re.search(r"^  \[%d\] = \{[^\n]*\n((?:    \{[^\n]*\n)+)" % inst, art, re.M)
    if m:
        for line in m.group(1).split("\n"):
            mm = re.search(r"uiMapID = (\d+).*?bounds = \{([^}]*)\}", line)
            if mm and int(mm.group(1)) == pf: return list(map(float, mm.group(2).split(",")))
def frame(fid):
    for line in st.split("\n"):
        if "uiMapID = %d," % fid in line:
            f = re.search(r"from = \{ ox = ([-\d.]+), oy = ([-\d.]+), phi = ([-\d.]+), x0 = ([-\d.]+), y0 = ([-\d.]+) \}", line)
            if not f:  # community art underneath: `world` has the placement, the picture is turned by rot
                g = re.search(r"rot = ([-\d.]+), world = \{ ox = ([-\d.]+), oy = ([-\d.]+), x0 = ([-\d.]+), y0 = ([-\d.]+) \}", line)
                f = g and re.match(r"(.*)", "")
                if g: f = type("F", (), {"groups": lambda self, g=g: (g.group(2), g.group(3), "0", g.group(4), g.group(5))})()
            w = re.search(r" w = ([\d.]+), h = ([\d.]+)", line)
            if f and w: return tuple(map(float, f.groups())) + tuple(map(float, w.groups()))
def by_bounds(b, f):  # ns.PaintedToStitched
    ox, oy, phi, x0, y0, w, h = f
    def go(x, y):
        wx = b[2] - y * (b[2] - b[0]); wy = b[3] - x * (b[3] - b[1])
        pr, pd = -(wy - oy), -(wx - ox)
        c, s_ = math.cos(math.radians(phi)), math.sin(math.radians(phi))
        return (x0 + c * pr + s_ * pd) / w, (y0 - s_ * pr + c * pd) / h
    return go

rows = list(csv.DictReader(open(M + "markers.csv", encoding="utf-8")))
fields = ["instanceMapID", "uiMapID", "kind", "x", "y", "boss", "label", "quest"]
new = []
shift = {}
for inst in sorted(sfloors):
    if want and inst not in want: continue
    sf = sfloors[inst]
    mine = [r for r in rows if int(r["instanceMapID"]) == inst]
    have = {(r["kind"], r["quest"]) for r in mine if int(r["uiMapID"]) in sf and r["kind"] in KINDS}
    pq = [r for r in mine if int(r["uiMapID"]) not in sf and r["kind"] in KINDS and r["quest"] and (r["kind"], r["quest"]) not in have]
    if not pq: continue
    print(f"== {inst}: {len(pq)} quest markers only on the painted maps")
    by_floor = collections.defaultdict(list)
    for r in pq: by_floor[int(r["uiMapID"])].append(r)
    for pf, lst in sorted(by_floor.items()):
        pairs = [(painted[inst][n], onst[inst][n], n) for n in painted[inst] if n in onst[inst] and painted[inst][n][0] == pf and onst[inst][n][0] in sf]
        mapper, target, how = None, None, ""
        if pairs:
            target = collections.Counter(p[1][0] for p in pairs).most_common(1)[0][0]
            pairs = [p for p in pairs if p[1][0] == target]
        if len(pairs) >= 3:
            A = [(p[0][1], p[0][2], 1.0) for p in pairs]
            ax, ay = solve(A, [p[1][1] for p in pairs]), solve(A, [p[1][2] for p in pairs])
            if ax and ay:
                res = max(math.hypot(ax[0] * a[0] + ax[1] * a[1] + ax[2] - p[1][1], ay[0] * a[0] + ay[1] * a[1] + ay[2] - p[1][2]) for a, p in zip(A, pairs))
                mapper = lambda x, y: (ax[0] * x + ax[1] * y + ax[2], ay[0] * x + ay[1] * y + ay[2])
                how = f"{len(pairs)} bosses, worst miss {res:.3f} of the picture"
        if not mapper:  # no three bosses on both: the game's floor has world bounds and the (only) stitched floor a world frame, like the addon's own carry-over
            b = bounds(inst, pf)
            tf = target if target else (next(iter(sf)) if len(sf) == 1 else None)
            f = frame(tf) if tf else None
            if b and f:
                base = by_bounds(b, f)
                how = "world position (the floor's bounds and the stitched frame)"
                # the painted map is stylised, so the world position is off by tens of yards: when the floor has one entrance and the stitched map one, the
                # painted entrance is put on the recorded one (a shift of the whole floor)
                pe = [r for r in mine if int(r["uiMapID"]) == pf and r["kind"] == "entrance"]
                se = [r for r in mine if int(r["uiMapID"]) == tf and r["kind"] == "entrance"]
                if len(pe) == 1 and len(se) == 1:
                    ex, ey = base(float(pe[0]["x"]), float(pe[0]["y"]))
                    dx, dy = float(se[0]["x"]) - ex, float(se[0]["y"]) - ey
                    mapper = lambda x, y, base=base, dx=dx, dy=dy: (base(x, y)[0] + dx, base(x, y)[1] + dy)
                    how += f", moved ({dx:+.3f}, {dy:+.3f}) so the painted entrance lies on the recorded one"
                elif inst in shift:  # another floor of this dungeon was set on its entrance: the same shift (one world frame, one stylisation)
                    dx, dy = shift[inst]
                    mapper = lambda x, y, base=base, dx=dx, dy=dy: (base(x, y)[0] + dx, base(x, y)[1] + dy)
                    how += f", moved ({dx:+.3f}, {dy:+.3f}) like the dungeon's other floor"
                else:
                    mapper = base
                if len(pe) == 1 and len(se) == 1: shift[inst] = (dx, dy)
                target = tf
        if not mapper:
            print(f"   painted floor {pf}: {len(pairs)} boss(es) on both maps and no world frame, {len(lst)} markers not carried"); continue
        print(f"   painted floor {pf} -> stitched {target}: {how}")
        for r in lst:
            x, y = float(r["x"]), float(r["y"])
            fx, fy = mapper(x, y)
            tag = f"{r['kind']} {r['quest']} {qname.get(r['quest'], '?')}"
            if not (0.0 <= fx <= 1.0 and 0.0 <= fy <= 1.0):
                print(f"      outside the picture ({fx:.2f}, {fy:.2f}): {tag}"); continue
            new.append({"instanceMapID": str(inst), "uiMapID": str(target), "kind": r["kind"], "x": f"{fx:.4f}", "y": f"{fy:.4f}", "boss": r["boss"], "label": r["label"], "quest": r["quest"]})
            have.add((r["kind"], r["quest"]))
            print(f"      ok {tag}: ({x:.3f},{y:.3f}) -> ({fx:.3f},{fy:.3f})")
print(f"{len(new)} markers to add" + (" (dry run)" if DRY else ""))
if new and not DRY:
    with open(M + "markers.csv", "a", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields, restval=""); [w.writerow(n) for n in new]
    # keep the file sorted like the importer writes it
    allr = list(csv.DictReader(open(M + "markers.csv", encoding="utf-8")))
    allr.sort(key=lambda r: (int(r["instanceMapID"]), int(r["uiMapID"]), r["kind"], f"{float(r['x']):.3f}", f"{float(r['y']):.3f}", r["quest"] or ""))
    with open(M + "markers.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields, restval=""); w.writeheader(); [w.writerow(r) for r in allr]
