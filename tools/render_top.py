#!/usr/bin/env python3
"""Top-down picture of extracted world-model groups (tools/viewer/extract_wmo.py output), for parts the game has no minimap tile for.

    /tmp/scan/v/bin/python tools/render_top.py <modelName> <out.png> [pxPerYard=2] [zmin zmax]

Orthographic view from above in the model's own frame, drawn the way the stitched maps are laid out (picture right = model +x, picture down = model -y, like the
'xy' layout of gen_forever_art), triangles painted from the lowest up with their texture (nearest sample, flat light), transparent where nothing is.
Writes <out>.json with the model coordinates of the picture's top-left corner and the scale. Needs Pillow and numpy. Local dev tool, the output is art we ship, so keep it small."""
import base64, json, os, sys
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))

def f32(s): return np.frombuffer(base64.b64decode(s), dtype="<f4")
def u16(s): return np.frombuffer(base64.b64decode(s), dtype="<u2")

def main():
    name, out = sys.argv[1], sys.argv[2]
    S = float(sys.argv[3]) if len(sys.argv) > 3 else 2.0
    zr = (float(sys.argv[4]), float(sys.argv[5])) if len(sys.argv) > 5 else (-1e9, 1e9)
    base = os.path.join(HERE, "viewer", "models", name)
    m = json.load(open(os.path.join(base, "model.json")))
    tex = {}
    def texture(fid):
        if fid not in tex:
            p = os.path.join(base, "tex", f"{fid}.png")
            tex[fid] = np.asarray(Image.open(p).convert("RGBA")) if os.path.exists(p) else None
        return tex[fid]
    tris = []  # (zmid, group, a, b, c, material)
    P = {}
    for g in m["groups"]:
        pos = f32(g["pos"]).reshape(-1, 3); uv = f32(g["uv"]).reshape(-1, 2)
        P[g["i"]] = (pos, uv)
        for b in g["batches"]:
            idx = u16(b["i"]).reshape(-1, 3)
            for t in idx:
                z = pos[t, 2].mean()
                if zr[0] <= z <= zr[1]: tris.append((z, g["i"], t, b["m"]))
    allp = np.concatenate([P[g][0] for g in P])
    xmin, xmax, ymin, ymax = allp[:, 0].min(), allp[:, 0].max(), allp[:, 1].min(), allp[:, 1].max()
    W, H = int((xmax - xmin) * S) + 2, int((ymax - ymin) * S) + 2
    img = np.zeros((H, W, 4), dtype=np.uint8)
    tris.sort(key=lambda t: t[0])
    for z, gi, t, mi in tris:
        pos, uv = P[gi]
        tx = texture(m["materials"][mi]["tex"])
        px = (pos[t, 0] - xmin) * S; py = (ymax - pos[t, 1]) * S
        u = uv[t, 0]; v = uv[t, 1]
        x0, x1 = int(max(0, np.floor(px.min()))), int(min(W - 1, np.ceil(px.max())))
        y0, y1 = int(max(0, np.floor(py.min()))), int(min(H - 1, np.ceil(py.max())))
        if x1 < x0 or y1 < y0: continue
        gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
        d = (py[1] - py[2]) * (px[0] - px[2]) + (px[2] - px[1]) * (py[0] - py[2])
        if abs(d) < 1e-9: continue
        l0 = ((py[1] - py[2]) * (gx - px[2]) + (px[2] - px[1]) * (gy - py[2])) / d
        l1 = ((py[2] - py[0]) * (gx - px[2]) + (px[0] - px[2]) * (gy - py[2])) / d
        l2 = 1 - l0 - l1
        inside = (l0 >= -0.001) & (l1 >= -0.001) & (l2 >= -0.001)
        if not inside.any(): continue
        if tx is None:
            col = np.array([120, 110, 95, 255], dtype=np.uint8); img[y0:y1 + 1, x0:x1 + 1][inside] = col; continue
        uu = (l0 * u[0] + l1 * u[1] + l2 * u[2]) % 1.0; vv = (l0 * v[0] + l1 * v[1] + l2 * v[2]) % 1.0
        th, tw = tx.shape[:2]
        fx, fy = uu * tw - 0.5, vv * th - 0.5  # bilinear sample, wrapping
        ix0, iy0 = np.floor(fx).astype(int), np.floor(fy).astype(int)
        ax, ay = (fx - ix0)[..., None], (fy - iy0)[..., None]
        def px_(yy, xx): return tx[yy % th, xx % tw].astype(np.float32)
        c = ((px_(iy0, ix0) * (1 - ax) + px_(iy0, ix0 + 1) * ax) * (1 - ay) + (px_(iy0 + 1, ix0) * (1 - ax) + px_(iy0 + 1, ix0 + 1) * ax) * ay).astype(np.uint8)
        sub = img[y0:y1 + 1, x0:x1 + 1]
        sub[inside] = c[inside]
        sub[inside, 3] = 255
    Image.fromarray(img, "RGBA").save(out)
    json.dump({"xmin": float(xmin), "ymax": float(ymax), "scale": S}, open(out + ".json", "w"))
    print("wrote", out, (W, H))

if __name__ == "__main__":
    main()
