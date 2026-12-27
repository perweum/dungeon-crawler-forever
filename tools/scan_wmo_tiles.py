#!/usr/bin/env python3
"""Scan: which instance maps can get a stitched map from WMO minimap tiles?  (feasibility report for D-107 / "stitched maps for every dungeon")

For each instance map id: Map.csv -> WDT (wago.tools CASC, cached in tools/cache) -> global WMO (MWID + MODF) -> WMO root MOHD (WMOID)
-> rows in data/raw/<build>/WMOMinimapTexture.csv.  Maps whose WDT has terrain tiles but no global WMO are reported as 'terrain'
(their interiors are placed in the ADTs and need the MODF scan of the _obj0 files, not done here).
Usage: tools/scan_wmo_tiles.py [mapID ...]     (default: every instance id in Data/Art.lua and ArtForever.lua)
"""
import csv, os, re, struct, sys, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_forever_art as G

maps = {r["ID"]: r for r in csv.DictReader(open(os.path.join(G.ROOT, "data/raw", G.BUILD, "Map.csv"), encoding="utf-8"))}
rows = collections.defaultdict(list)
for r in csv.DictReader(open(os.path.join(G.ROOT, "data/raw", G.BUILD, "WMOMinimapTexture.csv"), encoding="utf-8")):
    rows[r["WMOID"]].append(r)

def ids():
    out = []
    for f in ("Art.lua", "ArtForever.lua"):
        t = open(os.path.join(G.ROOT, "addon/DungeonCrawlerForever/Data", f), encoding="utf-8").read()
        out += re.findall(r"^  \[(\d+)\] = \{ -- (.*)$", t, re.M)
    return out

def scan(mid):
    m = maps.get(mid)
    if not m or not m["WdtFileDataID"] or m["WdtFileDataID"] == "0":
        return "no WDT", []
    try:
        c = dict(G.chunks(G.download(int(m["WdtFileDataID"]), "wdt")))
    except Exception as e:
        return f"WDT download failed: {e}", []
    mphd = c.get("MPHD", b"\0" * 4)
    flags = struct.unpack("<I", mphd[:4])[0]
    wmos = []
    if "MODF" in c and "MWID" in c:
        mwid = struct.unpack("<%dI" % (len(c["MWID"]) // 4), c["MWID"])
        for i in range(len(c["MODF"]) // 64):
            e = c["MODF"][i * 64:(i + 1) * 64]
            nid = struct.unpack("<I", e[:4])[0]
            if nid < len(mwid):
                wmos.append(mwid[nid])
    elif "MODF" in c:
        return "MODF without MWID (old WDT: filename list)", []
    out = []
    for fid in wmos:
        try:
            r = dict(G.chunks(G.download(fid, "wmo")))
        except Exception as e:
            out.append((fid, None, 0, 0)); continue
        n = struct.unpack("<I", r["MOHD"][4:8])[0]
        wid = struct.unpack("<I", r["MOHD"][32:36])[0]
        out.append((fid, wid, n, len(rows.get(str(wid), []))))
    kind = "global-WMO" if flags & 1 else "terrain"
    return kind, out

def main():
    todo = [(a, "") for a in sys.argv[1:]] or ids()
    for mid, name in todo:
        kind, wmos = scan(mid)
        print(f"{mid:>5} {name:<28} {kind}", end="")
        for fid, wid, groups, tiles in wmos:
            print(f"  [wmo {fid} id {wid}: {groups} groups, {tiles} tiles]", end="")
        print(flush=True)

if __name__ == "__main__":
    main()
