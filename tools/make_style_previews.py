#!/usr/bin/env python3
"""The two pictures of the map-style choice window (UI/MapStyle.lua): the same dungeon (Razorfen Kraul) as the illustrated map and as the in-game (stitched) map.

    tools/.venv/bin/python tools/make_style_previews.py

Writes Art/style-illustrated.blp and Art/style-ingame.blp (512x512 DXT1, the picture in the top 512x342 = v 0..0.668). Needs etcpak, Pillow, numpy; the tiles come from tools/cache."""
import io, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_forever_art as G
import struct
import jpg2blp
from PIL import Image

ART = os.path.join(G.ROOT, "addon/DungeonCrawlerForever/Art")
W, H = 512, 342
BG = (20, 17, 12)

def illustrated():
    t = open(os.path.join(G.ROOT, "addon/DungeonCrawlerForever/Data/Art.lua"), encoding="utf-8").read()
    seg = t[t.index("[47] = {"):]
    seg = seg[:seg.index("\n  },")]
    rows = re.search(r"tiles = \{(\{.*\})\}", seg).group(1)
    grid = [list(map(int, r.split(","))) for r in re.findall(r"\{([\d,]+)\}", rows)]
    full = Image.new("RGB", (len(grid[0]) * 256, len(grid) * 256))
    for r, line in enumerate(grid):
        for c, fid in enumerate(line):
            full.paste(Image.open(io.BytesIO(G.download(fid, "blp"))).convert("RGB"), (c * 256, r * 256))
    return full.crop((0, 0, 1002, 668))

def ingame():
    t = open(os.path.join(G.ROOT, "addon/DungeonCrawlerForever/Data/ArtStitched.lua"), encoding="utf-8").read()
    line = [l for l in t.split("\n") if "uiMapID = 900471," in l][0]
    w, h = map(float, re.search(r" w = ([\d.]+), h = ([\d.]+)", line).groups())
    rot = float(re.search(r"rot = (-?[\d.]+)", line).group(1))
    S = 2
    img = Image.new("RGB", (int(w * S), int(h * S)), BG)
    for m in re.finditer(r"\{(\d+),(-?[\d.]+),(-?[\d.]+),([\d.]+),([\d.]+)\}", line):
        fid, x, y, tw, th = int(m.group(1)), *map(float, m.groups()[1:])
        raw = G.download(fid, "blp")
        if raw[:4] != b"BLP2": continue
        im = Image.open(io.BytesIO(raw)).convert("RGBA").resize((max(1, int(tw * S)), max(1, int(th * S)))).rotate(-rot, resample=Image.BICUBIC, expand=True)
        img.paste(im, (int((x + tw / 2) * S - im.width / 2), int((y + th / 2) * S - im.height / 2)), im)
    return img

def blp(img):
    """BLP2, DXT1, full mip chain, any power-of-two size."""
    mips, (w, h) = [], img.size
    while True:
        mips.append(jpg2blp.dxt1(img.resize((w, h), Image.LANCZOS) if (w, h) != img.size else img))
        if w == 1 and h == 1: break
        w, h = max(1, w // 2), max(1, h // 2)
    header_len = 4 + 4 + 4 + 8 + 64 + 64 + 1024
    offsets, sizes, pos = [0] * 16, [0] * 16, header_len
    for i, m in enumerate(mips):
        offsets[i], sizes[i] = pos, len(m)
        pos += len(m)
    head = b"BLP2" + struct.pack("<I", 1) + bytes([2, 0, 0, 1]) + struct.pack("<II", *img.size)
    head += struct.pack("<16I", *offsets) + struct.pack("<16I", *sizes) + b"\0" * 1024
    return head + b"".join(mips)

def fit(im, name):
    s = min((W - 16) / im.width, (H - 16) / im.height)
    im = im.resize((int(im.width * s), int(im.height * s)), Image.LANCZOS)
    c = Image.new("RGB", (512, 512), BG)
    c.paste(im, ((W - im.width) // 2, (H - im.height) // 2))
    out = os.path.join(ART, name + ".blp")
    open(out, "wb").write(blp(c))
    c.crop((0, 0, W, H)).save("/tmp/%s.png" % name)
    print("wrote", out)

if __name__ == "__main__":
    fit(illustrated(), "style-illustrated")
    fit(ingame(), "style-ingame")
