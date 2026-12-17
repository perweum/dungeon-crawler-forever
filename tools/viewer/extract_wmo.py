#!/usr/bin/env python3
"""LOCAL DEV TOOL - not shipped, and nothing it writes is committed (tools/viewer/models/ is git-ignored: it holds Blizzard assets).

Extract a world model (WMO) from the client files into tools/viewer/models/<name>/ for the local viewer (tools/viewer/serve.py).
The root file, the group files and the textures come from wago.tools' public CASC endpoint (like the other tools) and are cached in tools/cache/.

Usage:
  tools/.venv/bin/python tools/viewer/extract_wmo.py <name> <rootFileDataID> [--groups 0,1,3,4] [--label "Text"] [--build 1.60.1.71346]

Writes models/<name>/model.json (geometry in the model's own frame: x, y, z with z up) and models/<name>/tex/<FileDataID>.png.
Only batches the game itself renders (MOBA) are exported, so collision-only faces do not show up.
"""
import argparse, base64, io, json, os, struct, sys, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
CACHE = os.path.join(ROOT, "tools", "cache")


def build_id():
    return open(os.path.join(ROOT, "data", "BUILD")).read().strip()


def fetch(fid, ext, build):
    os.makedirs(CACHE, exist_ok=True)
    p = os.path.join(CACHE, f"{fid}.{ext}")
    if os.path.exists(p) and os.path.getsize(p) > 0:
        return open(p, "rb").read()
    last = None
    for attempt in range(6):  # the endpoint rate-limits: serial requests, a pause, a few retries
        try:
            req = urllib.request.Request(f"https://wago.tools/api/casc/{fid}?download&version={build}", headers={"User-Agent": "dungeon-map-tools/0.1"})
            with urllib.request.urlopen(req, timeout=180) as r:
                d = r.read()
            open(p, "wb").write(d)
            time.sleep(0.3)
            return d
        except Exception as e:  # noqa: BLE001
            last = e
            time.sleep(2 + attempt * 2)
    raise RuntimeError(f"could not fetch file {fid}: {last}")


def chunks(b):
    i = 0
    while i + 8 <= len(b):
        tag = b[i:i + 4][::-1].decode("latin1")
        n = struct.unpack("<I", b[i + 4:i + 8])[0]
        yield tag, b[i + 8:i + 8 + n]
        i += 8 + n


def b64(raw):
    return base64.b64encode(raw).decode("ascii")


def parse_group(data):
    top = dict(chunks(data))
    body = top["MOGP"]
    flags = struct.unpack("<I", body[8:12])[0]
    bbox = struct.unpack("<6f", body[12:36])
    p = 68  # MOGP header size in this format; the sub-chunks follow
    if body[p:p + 4][::-1] not in (b"MOPY", b"MOVI", b"MOVT"):  # not where expected: look for the first known tag
        for q in range(60, 80, 4):
            if body[q:q + 4][::-1] in (b"MOPY", b"MOVI", b"MOVT"):
                p = q
                break
    sub = {}
    while p + 8 <= len(body):
        tag = body[p:p + 4][::-1].decode("latin1")
        n = struct.unpack("<I", body[p + 4:p + 8])[0]
        sub.setdefault(tag, body[p + 8:p + 8 + n])  # first one of each kind (a second MOTV / MOCV is a second layer)
        p += 8 + n
    return flags, bbox, sub


def load_blp_png(blp, path):
    from PIL import Image
    img = Image.open(io.BytesIO(blp)).convert("RGBA")
    img.save(path, optimize=False)
    return img.size


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("name")
    ap.add_argument("root", type=int, help="FileDataID of the WMO root file")
    ap.add_argument("--groups", default="", help="comma list of group numbers (default: all)")
    ap.add_argument("--label", default="")
    ap.add_argument("--build", default=build_id())
    a = ap.parse_args()

    out = os.path.join(HERE, "models", a.name)
    os.makedirs(os.path.join(out, "tex"), exist_ok=True)

    root = dict(chunks(fetch(a.root, "wmo", a.build)))
    n_groups = struct.unpack("<I", root["MOHD"][4:8])[0]
    wmo_id = struct.unpack("<I", root["MOHD"][32:36])[0]
    mom = root["MOMT"]
    n_mat = len(mom) // 64
    names = root.get("MOGN", b"")
    gfid = struct.unpack("<%dI" % (len(root["GFID"]) // 4), root["GFID"])[:n_groups]
    want = {int(x) for x in a.groups.split(",") if x != ""} or set(range(n_groups))
    print(f"WMO {a.root}: WMOID {wmo_id}, {n_groups} groups, {n_mat} materials; extracting groups {sorted(want)}")

    materials = []
    for i in range(n_mat):
        flags, shader, blend, tex1 = struct.unpack("<4I", mom[i * 64:i * 64 + 16])
        materials.append({"flags": flags, "shader": shader, "blend": blend, "tex": tex1})

    groups, used_mats = [], set()
    for gi in range(n_groups):
        if gi not in want:
            continue
        fid = gfid[gi]
        if not fid:
            print(f"  group {gi}: no file id, skipped")
            continue
        flags, bbox, sub = parse_group(fetch(fid, "wmo", a.build))
        mogi = root["MOGI"][gi * 32:gi * 32 + 32]
        name_idx = struct.unpack("<i", mogi[28:32])[0]
        name = ""
        if 0 <= name_idx < len(names):
            name = names[name_idx:names.index(b"\0", name_idx)].decode("latin1")
        verts = sub.get("MOVT", b"")
        nv = len(verts) // 12
        idx = sub.get("MOVI", b"")
        uv = sub.get("MOTV")
        col = sub.get("MOCV")
        nrm = sub.get("MONR")
        if nrm is not None and len(nrm) != nv * 12:
            nrm = None
        if uv is not None and len(uv) != nv * 8:
            uv = None
        if col is not None and len(col) != nv * 4:
            col = None
        batches = []
        moba = sub.get("MOBA", b"")
        for k in range(len(moba) // 24):
            e = moba[k * 24:k * 24 + 24]
            start, count, _mn, _mx, bflags, mat = struct.unpack("<IHHHBB", e[12:24])
            if bflags & 2:  # "large material id": the real id is the 16-bit value at offset 10 (the 8-bit one is 0)
                mat = struct.unpack("<H", e[10:12])[0]
            if count == 0 or mat >= n_mat:
                continue
            used_mats.add(mat)
            batches.append({"m": mat, "i": b64(idx[start * 2:(start + count) * 2])})
        if not batches or nv == 0:
            print(f"  group {gi} ({name}): nothing to draw, skipped")
            continue
        g = {"i": gi, "name": name, "flags": flags, "bbox": list(bbox), "n": nv, "pos": b64(verts), "batches": batches,
             "tris": sum(len(base64.b64decode(b["i"])) // 6 for b in batches)}
        if uv is not None:
            g["uv"] = b64(uv)
        if nrm is not None:
            g["nrm"] = b64(nrm)
        if col is not None:  # BGRA in the file -> RGBA
            rgba = bytearray(col)
            for q in range(0, len(rgba), 4):
                rgba[q], rgba[q + 2] = rgba[q + 2], rgba[q]
            g["col"] = b64(bytes(rgba))
        groups.append(g)
        print(f"  group {gi} ({name or '-'}): {nv} vertices, {g['tris']} triangles, {len(batches)} batches, z {bbox[2]:.0f}..{bbox[5]:.0f}")

    tex_ids = sorted({materials[m]["tex"] for m in used_mats if materials[m]["tex"]})
    print(f"{len(used_mats)} materials in use, {len(tex_ids)} textures")
    for t in tex_ids:
        path = os.path.join(out, "tex", f"{t}.png")
        if os.path.exists(path):
            continue
        try:
            size = load_blp_png(fetch(t, "blp", a.build), path)
            print(f"  texture {t} {size[0]}x{size[1]}")
        except Exception as e:  # noqa: BLE001
            print(f"  texture {t} FAILED: {e}")

    model = {"name": a.name, "label": a.label or a.name, "wmoFile": a.root, "wmoId": wmo_id, "build": a.build, "materials": materials, "groups": groups}
    json.dump(model, open(os.path.join(out, "model.json"), "w"), separators=(",", ":"))

    index = []
    mdir = os.path.join(HERE, "models")
    for d in sorted(os.listdir(mdir)):
        mp = os.path.join(mdir, d, "model.json")
        if os.path.exists(mp):
            try:
                m = json.load(open(mp))
                index.append({"name": d, "label": m.get("label", d)})
            except Exception:  # noqa: BLE001
                pass
    json.dump(index, open(os.path.join(mdir, "index.json"), "w"), indent=1)
    print(f"wrote {out}/model.json ({os.path.getsize(os.path.join(out, 'model.json')) // 1024} KB); {len(index)} model(s) in the viewer")


if __name__ == "__main__":
    main()
