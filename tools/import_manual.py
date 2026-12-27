#!/usr/bin/env python3
"""Import boss positions recorded in-game (/dm edit) into data/manual/bosses.csv, then regenerate Data/Dungeons.lua.

Reads DungeonMapDB.manual from WTF/Account/*/SavedVariables/DungeonCrawlerForever.lua (written on /reload or logout):
  manual[instanceMapID][bossName] = { floor = <uiMapID>, x = 0..1, y = 0..1 }
Newest import wins per (instance, boss). Usage: tools/import_manual.py [--no-gen] [--file <copied DungeonCrawlerForever.lua>]
"""
import csv, glob, os, subprocess, sys
from lupa import LuaRuntime
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from floors_util import overview_floors, floor_ok
WOW_DIR = os.environ.get("WOW_DIR", "/Applications/World of Warcraft/_forever_")  # game client folder; set WOW_DIR to override

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WTF = WOW_DIR + "/WTF/Account/*/SavedVariables/DungeonCrawlerForever.lua"
OUT = os.path.join(ROOT, "data/manual/bosses.csv")

# trigger notes typed in game cannot be edited afterwards; a typo is fixed here so every import keeps the corrected text
LABEL_FIX = {"Red crystyal in the console": "Red crystal in the console", "Dwarven Heirlooms is inone of the vaults": "Dwarven Heirlooms are in one of the vaults"}

KIND_ALIAS = {"arrow_up": "up", "arrow_down": "down", "arrow_left": "left", "arrow_right": "right"}  # marker names of earlier builds

def boss_renames():
    """{(instanceMapID, lower-cased client name): display name} from data/manual/boss_names.csv. A boss recorded in game under the client's old
    name (a route stop, a marker's boss) is stored under the name players see, so a rename does not come back with every import."""
    out = {}
    p = os.path.join(ROOT, "data/manual/boss_names.csv")
    if os.path.exists(p):
        for r in csv.DictReader(open(p, encoding="utf-8")):
            out[(r["instanceMapID"], r["clientName"].strip().lower())] = r["displayName"].strip()
    return out


def import_ignore():
    """data/manual/import_ignore.csv (what,instanceMapID,name,kind,quest,x,y,reason): recordings in the maintainer's game that must not be imported (a boss
    pin moved by accident, a marker replaced by another). what = boss (instanceMapID + name: the shipped position stays) or marker (instanceMapID + kind +
    quest, and x / y when given: within 0.004). Needed because a recording stays in the saved variables until it is removed in game."""
    bosses, markers, removals = set(), [], []
    p = os.path.join(ROOT, "data/manual/import_ignore.csv")
    import_ignore.routes = set()  # (instanceMapID, wing): a saved route that is older than the shipped one (what = route)
    if os.path.exists(p):
        for r in csv.DictReader(open(p, encoding="utf-8")):
            if r["what"] == "boss":
                bosses.add((r["instanceMapID"], r["name"]))
            elif r["what"] == "marker":
                markers.append(r)
            elif r["what"] == "route":     # the shipped route was changed on purpose; this machine's saved route is the old one
                import_ignore.routes.add((r["instanceMapID"], r["name"] or "0"))
            elif r["what"] == "removal":   # a removal recorded in this game that is stale (the marker was recorded again on another machine)
                removals.append(r)
    return bosses, markers, removals


def main():
    global REN
    REN = boss_renames()
    IGN_BOSS, IGN_MARKER, IGN_REMOVAL = import_ignore()
    ignored = 0
    files = sorted(glob.glob(WTF), key=os.path.getmtime, reverse=True)  # several accounts or clients: the file saved last has the latest recordings
    if "--file" in sys.argv:  # a SavedVariables file copied from another machine (e.g. the Mac)
        files = [sys.argv[sys.argv.index("--file") + 1]]
    if not files:
        sys.exit("no DungeonMap.lua SavedVariables found (/reload in game first)")
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(open(files[0], encoding="utf-8").read())
    db = lua.globals().DungeonMapDB
    rows = {}
    if os.path.exists(OUT):
        for r in csv.DictReader(open(OUT, encoding="utf-8")):
            rows[(r["instanceMapID"], r["name"])] = r
    new = 0
    ov = overview_floors()  # dungeons shown as one overview map: positions on their old game floors are not imported
    skipped = 0
    manual = db["manual"] if db else None
    if manual:
        for inst, bosses in manual.items():
            for name, m in bosses.items():
                if not floor_ok(ov, inst, m["floor"]):
                    skipped += 1
                    continue
                key = (str(int(inst)), name)
                if key in IGN_BOSS:
                    ignored += 1
                    continue
                row = {"instanceMapID": key[0], "uiMapID": str(int(m["floor"])), "name": name,
                       "x": f"{m['x']:.4f}", "y": f"{m['y']:.4f}"}
                if rows.get(key) != row:
                    new += 1
                rows[key] = row
    # creature display IDs recorded with /dm portrait -> data/manual/boss_display.csv
    dout = os.path.join(ROOT, "data/manual/boss_display.csv")
    drows = {}
    if os.path.exists(dout):
        for r in csv.DictReader(open(dout, encoding="utf-8")):
            drows[(r["instanceMapID"], r["name"])] = r
    pdb = db["portraits"] if db else None
    if pdb:
        for inst, bosses in pdb.items():
            for name, did in bosses.items():
                drows[(str(int(inst)), name)] = {"instanceMapID": str(int(inst)), "name": name, "displayID": str(int(did))}
    with open(dout, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=["instanceMapID", "name", "displayID"])
        w.writeheader()
        for k in sorted(drows, key=lambda k: (int(k[0]), k[1])):
            w.writerow(drows[k])
    print(f"{len(drows)} recorded portraits in {dout}")
    # floor markers recorded with /dm edit (Placing: Entrance / Exit / Stairs / Portal) -> data/manual/markers.csv
    mout = os.path.join(ROOT, "data/manual/markers.csv")
    mrows = {}
    if os.path.exists(mout):
        for r in csv.DictReader(open(mout, encoding="utf-8")):
            mrows[(r["instanceMapID"], r["uiMapID"], r["kind"], f"{float(r['x']):.3f}", f"{float(r['y']):.3f}", r.get("quest") or "")] = r
    mdb = db["markers"] if db else None
    if mdb:
        for inst, floors in mdb.items():
            for fl, lst in floors.items():
                if not floor_ok(ov, inst, fl):
                    skipped += len(lst)
                    continue
                for _, m in lst.items():
                    key = (str(int(inst)), str(int(fl)), KIND_ALIAS.get(m["kind"], m["kind"]), f"{m['x']:.3f}", f"{m['y']:.3f}", str(int(m["quest"])) if m["quest"] else "")
                    if any(g["instanceMapID"] == key[0] and g["kind"] == key[2] and (g["quest"] or "") == key[5]
                           and (not g["x"] or abs(float(g["x"]) - m["x"]) <= 0.004) and (not g["y"] or abs(float(g["y"]) - m["y"]) <= 0.004) for g in IGN_MARKER):
                        ignored += 1
                        continue
                    # an already imported marker of the same kind within 0.002 is the same marker (coordinates were rounded): replace it
                    for old in [k for k, r in mrows.items() if k[:3] == key[:3] and k[5] == key[5] and abs(float(r["x"]) - m["x"]) <= 0.002 and abs(float(r["y"]) - m["y"]) <= 0.002]:
                        del mrows[old]
                    mrows[key] = {"instanceMapID": key[0], "uiMapID": key[1], "kind": key[2], "x": f"{m['x']:.4f}", "y": f"{m['y']:.4f}",
                                  "boss": REN.get((key[0], (m["boss"] or "").strip().lower()), m["boss"] or ""), "label": LABEL_FIX.get(m["label"] or "", m["label"] or ""),
                                  "quest": str(int(m["quest"])) if m["quest"] else ""}
    # markers removed in game (DungeonMapDB.markerRemovals) are deleted from the shipped data
    removed = 0
    for r in ((db["markerRemovals"] or {}).values() if db else []):
        if any(g["instanceMapID"] == str(int(r["instance"])) and g["kind"] == r["kind"] and (g["quest"] or "") == (str(int(r["quest"])) if r["quest"] else "")
               and (not g["x"] or abs(float(g["x"]) - r["x"]) <= 0.004) and (not g["y"] or abs(float(g["y"]) - r["y"]) <= 0.004) for g in IGN_REMOVAL):
            ignored += 1
            continue
        for k in [k for k, row in mrows.items() if k[:3] == (str(int(r["instance"])), str(int(r["floor"])), r["kind"]) and k[5] == (str(int(r["quest"])) if r["quest"] else "")
                  and abs(float(row["x"]) - r["x"]) <= 0.004 and abs(float(row["y"]) - r["y"]) <= 0.004]:
            del mrows[k]
            removed += 1
    if removed:
        print(f"{removed} floor markers removed (removed in game)")
    with open(mout, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=["instanceMapID", "uiMapID", "kind", "x", "y", "boss", "label", "quest"], restval="")
        w.writeheader()
        for k in sorted(mrows, key=lambda k: (int(k[0]), int(k[1]), k[2], k[3], k[4], k[5])): w.writerow(mrows[k])
    print(f"{len(mrows)} floor markers in {mout}")
    if ignored:
        print(f"{ignored} recordings skipped (data/manual/import_ignore.csv)")
    # floor links (DungeonMapDB.markerLinks, linkRemovals) -> data/manual/marker_links.csv
    lout = os.path.join(ROOT, "data/manual/marker_links.csv")
    LF = ["instanceMapID", "floorA", "xA", "yA", "floorB", "xB", "yB"]
    lrows = []
    if os.path.exists(lout):
        lrows = [{k: r[k] for k in LF} for r in csv.DictReader(open(lout, encoding="utf-8"))]
    def same_link(r, inst, fa, xa, ya, fb, xb, yb, tol=0.006):
        def near(f1, x1, y1, f2, x2, y2): return f1 == f2 and abs(x1 - x2) <= tol and abs(y1 - y2) <= tol
        a = (r["floorA"], float(r["xA"]), float(r["yA"])); b = (r["floorB"], float(r["xB"]), float(r["yB"]))
        if r["instanceMapID"] != inst: return False
        return (near(*a, fa, xa, ya) and near(*b, fb, xb, yb)) or (near(*a, fb, xb, yb) and near(*b, fa, xa, ya))
    ldb = db["markerLinks"] if db else None
    added = 0
    if ldb:
        for inst, lst in ldb.items():
            for _, l in lst.items():
                if not (floor_ok(ov, inst, l["fa"]) and floor_ok(ov, inst, l["fb"])):
                    skipped += 1
                    continue
                args = (str(int(inst)), str(int(l["fa"])), l["xa"], l["ya"], str(int(l["fb"])), l["xb"], l["yb"])
                if not any(same_link(r, *args) for r in lrows):
                    lrows.append({"instanceMapID": args[0], "floorA": args[1], "xA": f"{args[2]:.4f}", "yA": f"{args[3]:.4f}",
                                  "floorB": args[4], "xB": f"{args[5]:.4f}", "yB": f"{args[6]:.4f}"})
                    added += 1
    lremoved = 0
    for r in ((db["linkRemovals"] or {}).values() if db else []):
        args = (str(int(r["instance"])), str(int(r["fa"])), r["xa"], r["ya"], str(int(r["fb"])), r["xb"], r["yb"])
        keep = [x for x in lrows if not same_link(x, *args)]
        lremoved += len(lrows) - len(keep)
        lrows = keep
    with open(lout, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=LF)
        w.writeheader()
        for r in lrows: w.writerow(r)  # keep the order links were made in: the link letters (A, B, C ...) follow it
    print(f"{len(lrows)} floor links in {lout} ({added} new, {lremoved} removed)")
    if skipped:
        print(f"{skipped} recorded positions / markers / links on floors that an overview map replaced were ignored")
    # routes drawn with the Route tool (DungeonMapDB.routes) -> data/manual/routes.csv; a route recorded in game replaces the shipped one of that dungeon / wing
    rout = os.path.join(ROOT, "data/manual/routes.csv")
    RF = ["instanceMapID", "wing", "route", "seq", "floor", "x", "y", "boss", "kind", "tag", "mboss", "pair"]
    rrows = []
    if os.path.exists(rout):
        rrows = [{k: r.get(k, "") for k in RF} for r in csv.DictReader(open(rout, encoding="utf-8"))]
    rdb = db["routes"] if db else None
    nroutes = 0
    ndb = db["routesNamed"] if db else None
    if rdb or ndb:
        entries = []  # (instance, wing, route name or "", points)
        for inst, byWing in (rdb.items() if rdb else []):
            for wk, pts in byWing.items():
                entries.append((inst, wk, "", pts))
        for inst, byWing in (ndb.items() if ndb else []):
            for wk, arr in byWing.items():
                for _, e in sorted(arr.items()):
                    entries.append((inst, wk, str(e["name"]).strip(), e["pts"]))
        for inst, wk, rname, pts in entries:
            if (str(int(inst)), str(int(wk))) in import_ignore.routes:
                continue
            if True:
                valid = [p for _, p in sorted(pts.items()) if floor_ok(ov, inst, p["f"])]
                # a route saved with a cut still open (grey part) or with one boss as two stops would ship as it is: say so (it shows as two numbers on one boss)
                seen_bosses, dup = {}, []
                for n_, p in enumerate(valid, 1):
                    if p["boss"]:
                        if p["boss"] in seen_bosses: dup.append(f"{p['boss']} (points {seen_bosses[p['boss']]} and {n_})")
                        seen_bosses.setdefault(p["boss"], n_)
                open_cut = next((n_ for n_, p in enumerate(valid, 1) if p["gap"]), None)
                if dup or open_cut:
                    print(f"WARNING: route of instance {int(inst)} wing {int(wk)}: "
                          + ("one boss is two stops: " + ", ".join(dup) + ". " if dup else "")
                          + (f"the route is saved with an open cut (grey part from point {open_cut}). " if open_cut else "")
                          + "Fix it in the route editor (Delete the extra point, or join the cut) and /reload before packaging.")
                rrows = [r for r in rrows if not (r["instanceMapID"] == str(int(inst)) and r["wing"] == str(int(wk)) and r.get("route", "") == rname)]
                for n, p in enumerate(valid, 1):
                    rrows.append({"instanceMapID": str(int(inst)), "wing": str(int(wk)), "route": rname, "seq": str(n), "floor": str(int(p["f"])),
                                  "x": f"{p['x']:.4f}", "y": f"{p['y']:.4f}", "boss": REN.get((str(int(inst)), (p["boss"] or "").strip().lower()), p["boss"] or ""), "kind": p["kind"] or "", "tag": p["tag"] or "",
                                  "mboss": REN.get((str(int(inst)), (p["mboss"] or "").strip().lower()), p["mboss"] or ""), "pair": "1" if p["pair"] else ""})
                nroutes += 1 if valid else 0
    with open(rout, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=RF)
        w.writeheader()
        first = {}  # named routes keep the order they were first made in (Living side before Undead side)
        for i_, r in enumerate(rrows): first.setdefault((r["instanceMapID"], r["wing"], r["route"]), i_)
        for r in sorted(rrows, key=lambda r: (int(r["instanceMapID"]), int(r["wing"]), r["route"] != "", first[(r["instanceMapID"], r["wing"], r["route"])], int(r["seq"]))): w.writerow(r)
    print(f"{len(rrows)} route points in {rout} ({nroutes} routes from the saved variables)")
    # where quest objectives were done (DungeonMapDB.questWhere, the addon's recorder) -> data/manual/quest_objectives.csv (questID,objective,where,note)
    qop = os.path.join(ROOT, "data/manual/quest_objectives.csv")
    QF = ["questID", "objective", "where", "note"]
    qrows = {}
    if os.path.exists(qop):
        for r in csv.DictReader(open(qop, encoding="utf-8")):
            qrows[(r["questID"], r["objective"])] = {k: r.get(k, "") for k in QF}
    qnew = 0
    for qid, objs in ((db["questWhere"] or {}).items() if db else []):
        for name, where in objs.items():
            key = (str(int(qid)), str(name))
            if key not in qrows or qrows[key]["where"] != where:
                qnew += 1
            qrows[key] = {"questID": key[0], "objective": key[1], "where": where, "note": "recorded in game"}
    with open(qop, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=QF)
        w.writeheader()
        for k in sorted(qrows, key=lambda k: (int(k[0]), k[1])): w.writerow(qrows[k])
    print(f"{len(qrows)} quest objectives in {qop} ({qnew} new/changed)")
    # positions recorded on a stitched map (second map style, D-108; DungeonMapDB.manualAlt) -> data/manual/bosses_stitched.csv -> Data/ArtStitched.lua
    sp = os.path.join(ROOT, "data/manual/bosses_stitched.csv")
    srows = {}
    if os.path.exists(sp):
        for r in csv.DictReader(open(sp, encoding="utf-8")):
            srows[(r["instanceMapID"], r["name"])] = r
    snew = 0
    alt = db["manualAlt"] if db else None
    if alt:
        fixed = db["frameFixed"] if db and db["frameFixed"] else {}
        for inst, bosses in alt.items():
            for name, m in bosses.items():
                if int(m["floor"]) in (929991, 900361, 903291, 900331) and not fixed[int(m["floor"])]:
                    continue  # recorded on the old, uncropped picture: the addon converts it when it loads (ns.MigrateFrames); import after a /reload
                row = {"instanceMapID": str(int(inst)), "uiMapID": str(int(m["floor"])), "name": name, "x": f"{m['x']:.4f}", "y": f"{m['y']:.4f}"}
                if srows.get((row["instanceMapID"], name)) != row:
                    snew += 1
                srows[(row["instanceMapID"], name)] = row
    with open(sp, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=["instanceMapID", "uiMapID", "name", "x", "y"])
        w.writeheader()
        for k in sorted(srows, key=lambda k: (int(k[0]), k[1])):
            w.writerow(srows[k])
    print(f"{len(srows)} recorded positions on stitched maps in {sp} ({snew} new/changed)")
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=["instanceMapID", "uiMapID", "name", "x", "y"])
        w.writeheader()
        for k in sorted(rows, key=lambda k: (int(k[0]), k[1])):
            w.writerow(rows[k])
    print(f"{len(rows)} recorded positions in {OUT} ({new} new/changed)")
    if "--no-gen" not in sys.argv:
        subprocess.run([sys.executable, os.path.join(ROOT, "tools/gen_dungeons.py")], check=True)
        if snew:
            subprocess.run([sys.executable, os.path.join(ROOT, "tools/gen_forever_art.py")], check=True)

main()
