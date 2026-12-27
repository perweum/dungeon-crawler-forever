#!/usr/bin/env python3
"""The wide Dungeon Crawler banner (2000 x 333 source) -> Art/dc-banner.blp: 1024 x 256 DXT1, the picture in the top 171 rows (v 0 .. 0.668).

    tools/.venv/bin/python tools/make_banner.py <image>"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_style_previews as P
from PIL import Image

im = Image.open(sys.argv[1]).convert("RGB")
h = round(1024 * im.height / im.width)
canvas = Image.new("RGB", (1024, 256), (20, 16, 40))
canvas.paste(im.resize((1024, h), Image.LANCZOS), (0, 0))
out = os.path.join(P.ART, "dc-banner.blp")
open(out, "wb").write(P.blp(canvas))
print("wrote", out, os.path.getsize(out) // 1024, "KB; picture height", h, "of 256 rows, v max %.4f" % (h / 256))
