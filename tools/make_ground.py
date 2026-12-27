#!/usr/bin/env python3
"""Ground picture for a stitched map from the building's MODEL, only where the game has no minimap tile (Stratholme's streets).

    tools/.venv/bin/python tools/make_ground.py <instanceMapID> <viewerModelName> <prefix> [pxPerYard=2]

tools/render_top.py draws the extracted model (tools/viewer/extract_wmo.py <name> <rootFile>) from above; every minimap tile of the stitched map (the original art) is
laid over it as a mask and the model picture is made transparent where a tile is, so the tiles keep showing untouched and the model only fills the gaps. The result is cut into
256 px pieces (DXT5, alpha), empty pieces left out; the list is printed as the `pieces` entry for gen_forever_art.STITCHED."""
import io, json, os, subprocess, sys
import numpy as np
from PIL import Image, ImageFilter
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_forever_art as G
import make_water_tiles as M

def main():
    inst, name, prefix = int(sys.argv[1]), sys.argv[2], sys.argv[3]
    S = float(sys.argv[4]) if len(sys.argv) > 4 else 2.0
    out = f"/tmp/{prefix}_render.png"
    subprocess.run([sys.executable, os.path.join(G.ROOT, "tools/render_top.py"), name, out, str(S)], check=True)
    ground = Image.open(out).convert("RGBA")
    meta = json.load(open(out + ".json"))
    src = dict(G.STITCHED[inst]); src.pop("extra", None); src.pop("pieces", None)
    pk = G.picked_floors().get(inst)
    if pk: src["floorSel"] = pk[0]  # the picked ground floor: only its tiles hide the model picture
    tiles = G.layout(src)                      # (fid, X, Y, group, z, w, h) before the turn, picture frame of the building
    ox, oy = src["_origin"]
    mask = Image.new("L", ground.size, 0)
    for t in tiles:
        fid, X, Y, g, z, tw, th = t[:7]
        raw = G.download(int(fid), "blp") if not isinstance(fid, str) else b""
        if raw[:4] != b"BLP2": continue
        a = Image.open(io.BytesIO(raw)).convert("RGBA").getchannel("A").point(lambda v: 255 if v > 40 else 0)
        lx, ly = X - ox, oy - Y                # the tile's top-left corner in model coordinates (x right, y up)
        px, py = (lx - meta["xmin"]) * S, (meta["ymax"] - ly) * S
        a = a.resize((max(1, int(tw * S)), max(1, int(th * S))), Image.NEAREST)
        mask.paste(255, (int(px), int(py)), a)
    mask = mask.filter(ImageFilter.MaxFilter(5))   # a little overlap so no hairline of ground shows round a tile
    arr = np.asarray(ground).copy()
    arr[..., 3] = np.where(np.asarray(mask) > 0, 0, arr[..., 3])
    ground = Image.fromarray(arr)
    cols, rows = -(-ground.width // 256), -(-ground.height // 256)
    canvas = Image.new("RGBA", (cols * 256, rows * 256), (0, 0, 0, 0)); canvas.paste(ground, (0, 0))
    files, grid = [], []
    for r in range(rows):
        for c in range(cols):
            piece = canvas.crop((c * 256, r * 256, c * 256 + 256, r * 256 + 256))
            if np.asarray(piece)[..., 3].max() < 8: continue
            nm = f"{prefix}_{r}_{c}"
            open(os.path.join(G.ROOT, "addon/DungeonCrawlerForever/Art", nm + ".blp"), "wb").write(M.blp_dxt5(piece))
            grid.append((nm, c, r))
    print("pieces =", {"grid": grid, "tileYd": 256 / S, "xmin": round(meta["xmin"], 3), "ymax": round(meta["ymax"], 3)})
    print(len(grid), "of", cols * rows, "pieces written")

if __name__ == "__main__":
    main()
