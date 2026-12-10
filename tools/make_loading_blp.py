#!/usr/bin/env python3
"""Convert a loading-screen screenshot into a small BLP2 (DXT1) card picture for the journal: addon/DungeonCrawlerForever/Art/loading_<instanceMapID>.blp

Usage: tools/.venv/bin/python tools/make_loading_blp.py <screenshot.png> <instanceMapID>
A loading screen is a 16:9 picture with black bands above and below; the painted band (the same 15.8 % .. 84.2 % of the height that UI/Journal.lua crops from the
game's own images) is cut out, trimmed at the sides to 2:1 (the card's shape), scaled to 512x256 and written with a full mipmap chain (~85 KB).
These are TEMPORARY stand-ins (data/manual/loading_art.csv) for instances whose own loading screen the client does not ship yet; gen_journal.py uses the client's
art as soon as there is one. The source screenshot is not kept in the repository.
"""
import os, struct, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from PIL import Image
from jpg2blp import dxt1

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
W, H = 512, 256

def blp(img):
    mips, w, h = [], W, H
    while True:
        mips.append(dxt1(img.resize((w, h), Image.LANCZOS) if (w, h) != img.size else img))
        if w == 1 and h == 1: break
        w, h = max(1, w // 2), max(1, h // 2)
    header_len = 4 + 4 + 4 + 8 + 64 + 64 + 1024
    offsets, sizes, pos = [0] * 16, [0] * 16, header_len
    for i, m in enumerate(mips):
        offsets[i], sizes[i] = pos, len(m)
        pos += len(m)
    head = b"BLP2" + struct.pack("<I", 1) + bytes([2, 0, 0, 1]) + struct.pack("<II", W, H)
    head += struct.pack("<16I", *offsets) + struct.pack("<16I", *sizes) + b"\0" * 1024
    return head + b"".join(mips)

def main():
    src, inst = sys.argv[1], int(sys.argv[2])
    im = Image.open(src).convert("RGB")
    w, h = im.size
    band = im.crop((0, round(h * 0.158), w, round(h * 0.842)))
    bw, bh = band.size
    cw = round(bh * 2)  # 2:1, centred
    left = max(0, (bw - cw) // 2)
    band = band.crop((left, 0, min(bw, left + cw), bh)).resize((W, H), Image.LANCZOS)
    out = os.path.join(ROOT, "addon/DungeonCrawlerForever/Art", f"loading_{inst}.blp")
    data = blp(band)
    open(out, "wb").write(data)
    print(f"{out}: {len(data) // 1024} KB")

if __name__ == "__main__":
    main()
