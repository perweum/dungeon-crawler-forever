#!/usr/bin/env python3
"""Recoloured copies of the minimap tiles of a picked floor, for tiles whose water is plain white (docs/RESEARCH.md, Dalaran's sewers).

    tools/.venv/bin/python tools/make_water_tiles.py <instanceMapID> <prefix>

In the game's tiles water is pure white (the client tints it by the liquid when it draws the minimap). For every tile of the floor that has a white area:
  * rooms (WMO groups) marked as water (data/manual/stitched_floors.csv, rows `<inst>,0,water,water,<group>`): the white becomes a water blue,
  * every other white area is empty ground: it becomes transparent,
and the edge of the white area is feathered (a blurred mask), so the stepped outline of the minimap's liquid grid is smooth. The copies are DXT5 BLP files (with
alpha) in addon/.../Art/<prefix>_<FileDataID>.blp; gen_forever_art.py uses a copy instead of the game's tile when one exists (`recolor` prefix of the source).
Tiles without white are left as they are (the game's own file is used). Needs Pillow, numpy and etcpak (tools/.venv)."""
import csv, io, os, struct, sys
import numpy as np
import etcpak
from PIL import Image, ImageFilter

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_forever_art as G

OUT = os.path.join(G.ROOT, "addon/DungeonCrawlerForever/Art")
WATER = np.array([46, 112, 138], dtype=np.float32)
FLOOR = np.array([70, 74, 60], dtype=np.float32)
BLUR = 6.0  # the steps of the liquid grid are about 8 px wide in a 256 px tile

def blp_dxt5(img):
    """RGBA PIL image (sides powers of two) -> BLP2 bytes: DXT5, alpha, full mip chain."""
    w, h = img.size
    mips, cw, ch = [], w, h
    while True:
        level = img if (cw, ch) == (w, h) else img.resize((cw, ch), Image.LANCZOS)
        pw, ph = max(4, cw), max(4, ch)
        if (pw, ph) != (cw, ch): level = level.resize((pw, ph))
        mips.append(bytes(etcpak.compress_bc3(level.convert("RGBA").tobytes(), pw, ph)))
        if cw == 1 and ch == 1: break
        cw, ch = max(1, cw // 2), max(1, ch // 2)
    header = 4 + 4 + 4 + 8 + 64 + 64 + 1024
    offsets, sizes, pos = [0] * 16, [0] * 16, header
    for i, m in enumerate(mips):
        offsets[i], sizes[i] = pos, len(m); pos += len(m)
    # magic, type 1, encoding 2 (DXT), alphaDepth 8, alphaEncoding 7 (DXT5), hasMips 1
    head = b"BLP2" + struct.pack("<I", 1) + bytes([2, 8, 7, 1]) + struct.pack("<II", w, h)
    head += struct.pack("<16I", *offsets) + struct.pack("<16I", *sizes) + b"\0" * 1024
    return head + b"".join(mips)

def recolor(im, is_water):
    a = np.asarray(im.convert("RGBA")).astype(np.float32)
    white = ((a[..., :3] > 235).all(-1) & (a[..., 3] > 200)).astype(np.float32)
    if white.mean() < 0.02: return None
    mask = Image.fromarray((white * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(BLUR))
    m = np.asarray(mask).astype(np.float32) / 255.0
    m = np.clip((m - 0.3) / 0.4, 0, 1)  # a soft edge, centred where the blurred mask is a half
    m = m * m * (3 - 2 * m)
    if is_water:
        # the water spreads a little over the transparent ground round it, with a soft alpha: the stepped outline becomes a smooth one
        rgb = a[..., :3].copy()
        solid = a[..., 3] > 200
        rgb[~solid] = WATER
        rgb[white > 0.5] = WATER
        alpha = np.where(solid & (white < 0.5), a[..., 3], np.maximum(m * 255.0, np.where(white > 0.5, 0, 0)))
        alpha = np.where(white > 0.5, np.maximum(alpha, m * 255.0), alpha)
    else:
        # not water: empty ground, transparent (a stone-slab fill was tried and looked wrong, 2026-12-25)
        rgb = a[..., :3]
        alpha = a[..., 3] * (1 - m)
        alpha[white > 0.5] = 0
    out = np.dstack([rgb, alpha]).clip(0, 255).astype(np.uint8)
    return Image.fromarray(out)

def main():
    inst, prefix = int(sys.argv[1]), sys.argv[2]
    path = os.path.join(G.ROOT, "data/manual/stitched_floors.csv")
    groups, tiles, notiles, water = set(), set(), set(), set()
    for r in csv.DictReader(open(path, encoding="utf-8")):
        if r["instanceMapID"] != str(inst): continue
        if r["kind"] in ("shift", "section", "wing"): continue  # sections of the picker (moved rooms), not a floor row
        k, i = r["kind"], int(r["id"])
        {"group": groups, "tile": tiles, "notile": notiles, "water": water}[k].add(i)
    src = [s for s in G.SOURCES[inst].get("extra", []) if s.get("pickFrom")][0]
    c = dict(G.chunks(G.download(src["wmoFile"])))
    wid = struct.unpack("<I", c["MOHD"][32:36])[0]
    rows = [r for r in csv.DictReader(open(os.path.join(G.ROOT, "data/raw", G.BUILD, "WMOMinimapTexture.csv"), encoding="utf-8")) if r["WMOID"] == str(wid)]
    made = 0
    for r in rows:
        fid, g = int(r["FileDataID"]), int(r["GroupNum"])
        if not ((g in groups or fid in tiles) and fid not in notiles): continue
        raw = G.download(fid, "blp")
        if raw[:4] != b"BLP2": continue
        out = recolor(Image.open(io.BytesIO(raw)), g in water)
        if out is None: continue
        open(os.path.join(OUT, f"{prefix}_{fid}.blp"), "wb").write(blp_dxt5(out))
        made += 1
    print(f"{made} tiles recoloured ({len(water)} rooms are water) -> {OUT}")

if __name__ == "__main__":
    main()
