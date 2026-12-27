#!/usr/bin/env python3
"""Preview of a stitched map next to the painted floors of the dungeon, to judge orientation, skipped groups and floors before it goes into gen_forever_art.STITCHED.

    tools/.venv/bin/python tools/preview_stitched.py <instanceMapID> <wmoFileID> <wmoID> [skipGroup,...] [heading] [zmin,zmax]
Needs Pillow (the venv). Writes docs/previews/stitched_<inst>.png (stitched, turned by 90 - heading, left; the painted floors, right).
heading: the placement heading in degrees (0 for a global WMO); zmin,zmax: only groups whose height range reaches into it (one floor of a multi-floor dungeon)."""
import csv, io, math, os, re, struct, sys, time, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_forever_art as G
from PIL import Image

def dl(fid, ext):
    for i in range(8):
        try: return G.download(fid, ext)
        except Exception: time.sleep(4 + 4 * i)
    raise SystemExit("download failed %s" % fid)

def blp(fid): return Image.open(io.BytesIO(dl(fid, "blp"))).convert("RGBA")

def painted(inst):
    t = open(os.path.join(G.ROOT, "addon/DungeonCrawlerForever/Data/Art.lua"), encoding="utf-8").read()
    seg = re.search(r"^  \[%d\] = \{[^\n]*\n((?:    \{[^\n]*\n)+)" % inst, t, re.M).group(1)
    out = []
    for line in seg.strip().split("\n"):
        grid = re.search(r"tiles = (\{\{.*\}\})", line).group(1)
        rows = [[int(x) for x in re.findall(r"\d+", r)] for r in re.findall(r"\{([^{}]*)\}", grid[1:-1])]
        ts = int(re.search(r"tile = (\d+)", line).group(1))
        w, h = int(re.search(r" w = (\d+)", line).group(1)), int(re.search(r" h = (\d+)", line).group(1))
        im = Image.new("RGBA", (len(rows[0]) * ts, len(rows) * ts))
        for ri, row in enumerate(rows):
            for ci, f in enumerate(row): im.alpha_composite(blp(f), (ci * ts, ri * ts))
        out.append(im.crop((0, 0, w, h)).convert("RGB"))
    return out

def main():
    inst, wmo, wid = int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3])
    skip = [int(x) for x in sys.argv[4].split(",")] if len(sys.argv) > 4 and sys.argv[4] not in ("", "-") else []
    heading = float(sys.argv[5]) if len(sys.argv) > 5 else 0.0
    zr = [float(x) for x in sys.argv[6].split(",")] if len(sys.argv) > 6 else None
    c = dict(G.chunks(dl(wmo, "wmo")))
    n = struct.unpack("<I", c["MOHD"][4:8])[0]
    boxes = {i: struct.unpack("<I6fi", c["MOGI"][i * 32:i * 32 + 32])[1:7] for i in range(n)}
    rows = [r for r in csv.DictReader(open(os.path.join(G.ROOT, "data/raw", G.BUILD, "WMOMinimapTexture.csv"), encoding="utf-8")) if r["WMOID"] == str(wid)]
    keep = lambda g: g in boxes and g not in skip and (zr is None or (boxes[g][5] >= zr[0] and boxes[g][2] <= zr[1]))
    rows = [r for r in rows if keep(int(r["GroupNum"]))]
    xmin = min(boxes[g][0] for g in boxes); ymax = max(boxes[g][4] for g in boxes); S = 2
    W = int((max(b[3] for b in boxes.values()) - xmin + 700) * S); H = int((ymax - min(b[1] for b in boxes.values()) + 700) * S)
    img = Image.new("RGB", (W, H), (20, 20, 20))
    for r in sorted(rows, key=lambda r: int(r["GroupNum"])):
        g = int(r["GroupNum"]); x0, y0 = boxes[g][0], boxes[g][1]
        raw = dl(int(r["FileDataID"]), "blp")
        if raw[:4] != b"BLP2": print("  tile", r["FileDataID"], "has no picture: skipped"); continue
        t = Image.open(io.BytesIO(raw)).convert("RGBA"); pw, ph = t.size
        px = (x0 - xmin) + int(r["BlockX"]) * 128; py = (ymax - y0) - int(r["BlockY"]) * 128 - ph / 2.0
        t = t.resize((max(1, int(pw / 2 * S)), max(1, int(ph / 2 * S))))
        img.paste(t, (int(px * S) + 40, int(py * S) + 40), t)
    bb = img.point(lambda v: 255 if v > 22 else 0).getbbox()
    img = img.crop(bb)
    phi = 90 - heading
    rot = img.rotate(-phi, expand=True, resample=Image.BICUBIC, fillcolor=(20, 20, 20))
    bb = rot.point(lambda v: 255 if v > 22 else 0).getbbox()
    rot = rot.crop(bb)
    try: pf = painted(inst)
    except Exception: pf = []  # a dungeon without a retail painted map
    hh = 640
    parts = [rot.resize((max(1, int(rot.width * hh / rot.height)), hh))] + [p.resize((max(1, int(p.width * hh / p.height)), hh)) for p in pf[:3]]
    sheet = Image.new("RGB", (sum(p.width for p in parts) + 10 * len(parts), hh), (0, 0, 0))
    x = 0
    for p in parts: sheet.paste(p, (x, 0)); x += p.width + 10
    if os.environ.get("ONLY"): sheet = parts[0].convert("RGB"); out = os.environ["ONLY"]
    else: out = os.path.join(G.ROOT, "docs/previews/stitched_%d.png" % inst)
    sheet.save(out)
    print("groups", n, "tiles", len(rows), "skipped", skip, "size", sheet.size, "->", out)
    for g in sorted({int(r["GroupNum"]) for r in rows}): print("  group %2d z %.0f..%.0f box x %.0f..%.0f y %.0f..%.0f" % ((g, boxes[g][2], boxes[g][5], boxes[g][0], boxes[g][3], boxes[g][1], boxes[g][4])))

if __name__ == "__main__":
    main()
