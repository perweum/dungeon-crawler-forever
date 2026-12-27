#!/usr/bin/env python3
"""Route and markers of a stitched map, derived from the painted map and the boss positions recorded on both (D-108).

For a dungeon whose painted map has routes / markers but whose stitched map has only boss positions (data/manual/bosses_stitched.csv):
  1. fit an affine map painted picture -> stitched picture from the bosses that have a position on both (least squares, residual reported),
  2. carry the markers (entrance, triggers, stairs ...) and the stops of every route over, snapped onto the walkable ground of the stitched picture
     (the part of the picture the game's minimap tiles cover),
  3. join the stops of each route, in order, with a shortest walkable path (A* over that ground, away from walls where it can), thinned to a few points.
Limit (Wailing Caverns, 2026-12-23: the maintainer redrew the whole route): the ground is "where the minimap tile is not transparent", so the walls INSIDE a
cave system are not seen and the paths cut through rock; the stops and their order are right, the lines between them are a first draft to be redrawn in edit
mode (a corridor dungeon like the Stockade would fare better).
Rows are written into data/manual/routes.csv (wing 1000 + wing: the stitched style's routes) and data/manual/markers.csv (the stitched floor id), replacing
earlier derived rows of the same dungeon. Run tools/gen_dungeons.py afterwards.

    /tmp/scan/v/bin/python tools/derive_stitched.py <instanceMapID> [--dry]        (needs Pillow)
"""
import csv, heapq, io, math, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_forever_art as G
from PIL import Image

D = os.path.join(G.ROOT, "addon/DungeonCrawlerForever/Data/")
M = os.path.join(G.ROOT, "data/manual/")
GRID = 0.5  # cells per yard

def stitched(inst):
    t = open(D + "ArtStitched.lua", encoding="utf-8").read()
    seg = t[t.index("[%d] = {" % inst):]
    seg = seg[:seg.index("\n  },")]
    return {
        "id": int(re.search(r"uiMapID = (\d+)", seg).group(1)),
        "w": float(re.search(r" w = ([\d.]+)", seg).group(1)), "h": float(re.search(r" h = ([\d.]+)", seg).group(1)),
        "rot": float(re.search(r"rot = ([\d.]+)", seg).group(1)),
        "tiles": [tuple(map(float, m)) for m in re.findall(r"\{(\d+),([\d.]+),([\d.]+),([\d.]+),([\d.]+)\}", seg)],
    }

def walkable(st):
    """Grid of the ground: a cell is ground where a tile of the picture is not transparent."""
    gw, gh = int(st["w"] * GRID) + 1, int(st["h"] * GRID) + 1
    m = Image.new("L", (gw, gh), 0)
    for fid, x, y, tw, th in st["tiles"]:
        im = Image.open(io.BytesIO(G.download(int(fid), "blp"))).convert("RGBA")
        im = im.resize((max(1, int(tw * GRID)), max(1, int(th * GRID))))
        im = im.rotate(-st["rot"], resample=Image.BILINEAR, expand=True)
        a = im.getchannel("A").point(lambda v: 255 if v > 60 else 0)
        cx, cy = (x + tw / 2) * GRID, (y + th / 2) * GRID
        m.paste(255, (int(cx - im.width / 2), int(cy - im.height / 2)), a)
    px = m.load()
    return [[px[x, y] > 0 for x in range(gw)] for y in range(gh)], gw, gh

def wall_distance(ground, gw, gh):
    """Chamfer distance of every ground cell to the nearest non-ground cell (cells)."""
    INF = 10 ** 6
    d = [[0 if not ground[y][x] else INF for x in range(gw)] for y in range(gh)]
    for y in range(gh):
        for x in range(gw):
            v = d[y][x]
            if v:
                if x: v = min(v, d[y][x - 1] + 1)
                if y: v = min(v, d[y - 1][x] + 1)
                if x and y: v = min(v, d[y - 1][x - 1] + 1.4)
                if y and x < gw - 1: v = min(v, d[y - 1][x + 1] + 1.4)
                d[y][x] = v
    for y in range(gh - 1, -1, -1):
        for x in range(gw - 1, -1, -1):
            v = d[y][x]
            if v:
                if x < gw - 1: v = min(v, d[y][x + 1] + 1)
                if y < gh - 1: v = min(v, d[y + 1][x] + 1)
                if x < gw - 1 and y < gh - 1: v = min(v, d[y + 1][x + 1] + 1.4)
                if y < gh - 1 and x: v = min(v, d[y + 1][x - 1] + 1.4)
                d[y][x] = v
    return d

def fit_affine(pairs):
    """(u, v) -> (a u + b v + c, d u + e v + f) by least squares; returns the two rows and the rms residual (fractions)."""
    def solve(rows, ys):
        # normal equations for [a b c]
        ata = [[sum(r[i] * r[j] for r in rows) for j in range(3)] for i in range(3)]
        atb = [sum(r[i] * y for r, y in zip(rows, ys)) for i in range(3)]
        for i in range(3):  # gauss
            p = max(range(i, 3), key=lambda k: abs(ata[k][i]))
            ata[i], ata[p], atb[i], atb[p] = ata[p], ata[i], atb[p], atb[i]
            for k in range(i + 1, 3):
                f = ata[k][i] / ata[i][i]
                for j in range(i, 3): ata[k][j] -= f * ata[i][j]
                atb[k] -= f * atb[i]
        x = [0, 0, 0]
        for i in (2, 1, 0):
            x[i] = (atb[i] - sum(ata[i][j] * x[j] for j in range(i + 1, 3))) / ata[i][i]
        return x
    rows = [(p[0], p[1], 1.0) for p, q in pairs]
    ax = solve(rows, [q[0] for p, q in pairs]); ay = solve(rows, [q[1] for p, q in pairs])
    err = [math.hypot(ax[0] * p[0] + ax[1] * p[1] + ax[2] - q[0], ay[0] * p[0] + ay[1] * p[1] + ay[2] - q[1]) for p, q in pairs]
    return ax, ay, math.sqrt(sum(e * e for e in err) / len(err))

def main():
    inst = int(sys.argv[1]); dry = "--dry" in sys.argv
    st = stitched(inst)
    # bosses on both maps
    dg = open(D + "Dungeons.lua", encoding="utf-8").read()
    d = dg[dg.index("  [%d] = { name" % inst):]; d = d[:d.index("\n  [", 5)]
    painted = {m.group(1): (float(m.group(3)), float(m.group(4)), int(m.group(2))) for m in re.finditer(r'name = "([^"]+)"[^\n]*?floor = (\d+), x = ([\d.]+), y = ([\d.]+)', d)}
    onst = {r["name"]: (float(r["x"]), float(r["y"])) for r in csv.DictReader(open(M + "bosses_stitched.csv", encoding="utf-8")) if r["instanceMapID"] == str(inst)}
    pairs = [((painted[n][0], painted[n][1]), onst[n]) for n in painted if n in onst]
    if len(pairs) < 3: sys.exit("need 3 bosses with a position on both maps, have %d" % len(pairs))
    ax, ay, rms = fit_affine(pairs)
    print("fit from %d bosses, rms residual %.3f of the picture (%.0f yards)" % (len(pairs), rms, rms * (st["w"] + st["h"]) / 2))
    tf = lambda u, v: (ax[0] * u + ax[1] * v + ax[2], ay[0] * u + ay[1] * v + ay[2])
    ground, gw, gh = walkable(st)
    dist = wall_distance(ground, gw, gh)
    def cell(u, v): return (min(gw - 1, max(0, int(u * st["w"] * GRID))), min(gh - 1, max(0, int(v * st["h"] * GRID))))
    def frac(c): return ((c[0] + 0.5) / GRID / st["w"], (c[1] + 0.5) / GRID / st["h"])
    def snap(c, radius=60):
        if ground[c[1]][c[0]]: return c
        best = None
        for r in range(1, radius):
            for dy in range(-r, r + 1):
                for dx in range(-r, r + 1):
                    if max(abs(dx), abs(dy)) != r: continue
                    x, y = c[0] + dx, c[1] + dy
                    if 0 <= x < gw and 0 <= y < gh and ground[y][x]:
                        dd = dx * dx + dy * dy
                        if not best or dd < best[0]: best = (dd, (x, y))
            if best: return best[1]
        return c
    def astar(a, b):
        # cost: a step, dearer close to a wall (so the path keeps to the middle of a passage)
        openq = [(0, a)]; came = {a: None}; g = {a: 0}
        while openq:
            _, cur = heapq.heappop(openq)
            if cur == b: break
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)):
                n = (cur[0] + dx, cur[1] + dy)
                if not (0 <= n[0] < gw and 0 <= n[1] < gh): continue
                if ground[n[1]][n[0]]:
                    step = (1.4 if dx and dy else 1.0) * (1 + 6.0 / (1 + dist[n[1]][n[0]]))
                else:  # a gap between two pieces of the picture (a tile the game has no minimap for): crossed, but dear, so the path keeps to the ground where it can
                    step = (1.4 if dx and dy else 1.0) * 9.0
                ng = g[cur] + step
                if ng < g.get(n, 1e18):
                    g[n] = ng; came[n] = cur
                    heapq.heappush(openq, (ng + math.hypot(b[0] - n[0], b[1] - n[1]), n))
        if b not in came: return [a, b]
        path, c = [], b
        while c: path.append(c); c = came[c]
        return path[::-1]
    def rdp(pts, eps):
        if len(pts) < 3: return pts
        (x1, y1), (x2, y2) = pts[0], pts[-1]
        L = math.hypot(x2 - x1, y2 - y1) or 1
        idx, dmax = 0, 0
        for i in range(1, len(pts) - 1):
            dd = abs((y2 - y1) * pts[i][0] - (x2 - x1) * pts[i][1] + x2 * y1 - y2 * x1) / L
            if dd > dmax: idx, dmax = i, dd
        if dmax > eps: return rdp(pts[:idx + 1], eps)[:-1] + rdp(pts[idx:], eps)
        return [pts[0], pts[-1]]

    painted_ids = {str(v[2]) for v in painted.values()}
    # routes
    rows = list(csv.DictReader(open(M + "routes.csv", encoding="utf-8")))
    fields = list(rows[0].keys())
    keep = [r for r in rows if not (r["instanceMapID"] == str(inst) and int(r["wing"]) >= 1000)]
    groups = {}
    for r in rows:
        if r["instanceMapID"] == str(inst) and int(r["wing"]) < 1000 and r["floor"] in painted_ids:
            groups.setdefault((int(r["wing"]), r["route"]), []).append(r)
    new = []
    for (wing, name), pts in groups.items():
        pts.sort(key=lambda r: int(r["seq"]))
        stops = [r for r in pts if r["boss"] or r["kind"]]
        seq, prev = 0, None
        for r in stops:
            if r["boss"] in onst: u, v = onst[r["boss"]]
            else: u, v = tf(float(r["x"]), float(r["y"]))
            c = snap(cell(u, v))
            if prev is not None:
                path = astar(prev, c)
                for p in rdp(path, 2.0)[1:-1]:
                    seq += 1
                    px, py = frac(p)
                    new.append(dict(r, wing=str(1000 + wing), seq=str(seq), floor=str(st["id"]), x="%.4f" % px, y="%.4f" % py, boss="", kind="", tag="", mboss="", pair=""))
            seq += 1
            px, py = frac(c)
            new.append(dict(r, wing=str(1000 + wing), seq=str(seq), floor=str(st["id"]), x="%.4f" % px, y="%.4f" % py))
            prev = c
        print("route %r wing %d: %d stops -> %d points" % (name, wing, len(stops), sum(1 for n in new if n["wing"] == str(1000 + wing) and n["route"] == name)))
    # markers
    mrows = list(csv.DictReader(open(M + "markers.csv", encoding="utf-8")))
    mfields = list(mrows[0].keys())
    mkeep = [r for r in mrows if not (r["instanceMapID"] == str(inst) and r["uiMapID"] == str(st["id"]))]
    mnew = []
    for r in mrows:
        if r["instanceMapID"] == str(inst) and r["uiMapID"] in painted_ids:
            u, v = tf(float(r["x"]), float(r["y"]))
            c = snap(cell(u, v)); px, py = frac(c)
            mnew.append(dict(r, uiMapID=str(st["id"]), x="%.4f" % px, y="%.4f" % py))
    print("markers: %d carried over" % len(mnew))
    if dry: return
    with open(M + "routes.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields); w.writeheader()
        for r in keep + new: w.writerow(r)
    with open(M + "markers.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=mfields); w.writeheader()
        for r in mkeep + mnew: w.writerow(r)
    print("written; run tools/gen_dungeons.py")

if __name__ == "__main__":
    main()
