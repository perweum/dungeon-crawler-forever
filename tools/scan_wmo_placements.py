#!/usr/bin/env python3
"""For every instance map with painted art: which WMOs are placed in it, with their minimap tiles and placement (feasibility and input for gen_forever_art.STITCHED).

Map.csv -> WDT -> (a) global WMO: the WDT's MODF, nameId = the WMO's FileDataID;  (b) terrain maps: every tile's `_obj0` ADT MODF + MWID.
Per WMO: root file -> MOHD WMOID, group count -> rows of WMOMinimapTexture (tiles), placement (world x = 17066.67 - pos.z, y = 17066.67 - pos.x, heading).
Usage: tools/scan_wmo_placements.py [mapID ...] ; names from a community listfile when /tmp/scan/listfile.csv exists (tooling only).
Downloads come from wago.tools and are cached in tools/cache (the server answers 429 after bursts: retries with a wait)."""
import csv, os, re, struct, sys, time, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_forever_art as G

maps = {r["ID"]: r for r in csv.DictReader(open(os.path.join(G.ROOT, "data/raw", G.BUILD, "Map.csv"), encoding="utf-8"))}
tiles = collections.defaultdict(list)
for r in csv.DictReader(open(os.path.join(G.ROOT, "data/raw", G.BUILD, "WMOMinimapTexture.csv"), encoding="utf-8")):
    tiles[r["WMOID"]].append(r)
names = {}
LF = "/tmp/scan/listfile.csv"
if os.path.exists(LF):
    for line in open(LF, encoding="utf-8", errors="replace"):
        i, _, n = line.strip().partition(";")
        if i.isdigit(): names[int(i)] = n

def dl(fid, ext):
    for i in range(8):
        try: return G.download(fid, ext)
        except Exception: time.sleep(4 + 4 * i)
    raise SystemExit("download failed %s" % fid)

def painted_ids():
    t = open(os.path.join(G.ROOT, "addon/DungeonCrawlerForever/Data/Art.lua"), encoding="utf-8").read()
    return re.findall(r"^  \[(\d+)\] = \{ -- (.*)$", t, re.M)

def wmo_info(fid):
    c = dict(G.chunks(dl(fid, "wmo")))
    n = struct.unpack("<I", c["MOHD"][4:8])[0]
    wid = struct.unpack("<I", c["MOHD"][32:36])[0]
    rows = tiles.get(str(wid), [])
    return wid, n, len(rows)

def placements(mid):
    m = maps.get(mid)
    if not m or m["WdtFileDataID"] in ("", "0"): return "no WDT", []
    c = dict(G.chunks(dl(int(m["WdtFileDataID"]), "wdt")))
    flags = struct.unpack("<I", c.get("MPHD", b"\0" * 4)[:4])[0]
    out = []
    def read(modf, mwid):
        for i in range(len(modf) // 64):
            e = modf[i * 64:(i + 1) * 64]
            nid = struct.unpack("<I", e[:4])[0]
            pos = struct.unpack("<3f", e[8:20]); rot = struct.unpack("<3f", e[20:32])
            fid = (mwid[nid] if mwid is not None and nid < len(mwid) else nid)
            out.append((fid, 17066.6667 - pos[2], 17066.6667 - pos[0], pos[1], rot[1]))
    if "MODF" in c:
        mwid = struct.unpack("<%dI" % (len(c["MWID"]) // 4), c["MWID"]) if "MWID" in c else None
        read(c["MODF"], mwid)
        return "global", out
    main, maid = c["MAIN"], c["MAID"]
    for i in range(4096):
        if struct.unpack("<I", main[i * 8:i * 8 + 4])[0] & 1:
            v = struct.unpack("<8I", maid[i * 32:i * 32 + 32])
            if not v[1]: continue
            a = dict(G.chunks(dl(v[1], "adt")))
            if "MODF" in a:  # (the nameId is the FileDataID itself here; an ADT without an MWID chunk)
                read(a["MODF"], struct.unpack("<%dI" % (len(a["MWID"]) // 4), a["MWID"]) if "MWID" in a else None)
            time.sleep(0.5)
    return "terrain", out

def main():
    todo = [(a, "") for a in sys.argv[1:]] or painted_ids()
    for mid, name in todo:
        kind, pl = placements(mid)
        seen = {}
        for fid, x, y, z, rot in pl:
            seen.setdefault(fid, []).append((x, y, z, rot))
        print(f"{mid:>5} {name:<26} {kind}: {len(pl)} placements, {len(seen)} different WMOs", flush=True)
        for fid, ps in seen.items():
            try: wid, n, t = wmo_info(fid)
            except SystemExit: continue
            if t == 0: continue  # no minimap tiles: not interesting
            x, y, z, rot = ps[0]
            print(f"        wmo {fid} {names.get(fid, '')[-40:]:<40} id {wid} groups {n} tiles {t} x{len(ps)}  at ({x:.1f}, {y:.1f}, {z:.1f}) heading {rot:.1f}", flush=True)

if __name__ == "__main__":
    main()
