#!/usr/bin/env python3
"""Compare the quest markers and quest items on the stitched maps with the painted maps (data/manual/markers.csv, dungeon_quests.csv).

    tools/.venv/bin/python tools/audit_stitched_markers.py [instanceMapID ...]

Per dungeon with a stitched map: for every quest start / turn-in / item marker on the painted floors, is there the same kind of marker for that quest on a stitched
floor (the stitched floors' ids come from Data/ArtStitched.lua)? And which inside-dungeon quests (dungeon_quests.csv, where = inside) have no start or turn-in marker at all."""
import collections, csv, os, re, sys
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
st = "".join(open(os.path.join(ROOT, "addon/DungeonCrawlerForever/Data", f), encoding="utf-8").read() for f in ("ArtStitched.lua", "ArtForever.lua"))
stitched = collections.defaultdict(set)  # instance -> floor ids: 900000 + instance * 10 + floor number (Dalaran's two floors are 929591 / 929592)
for fid in set(map(int, re.findall(r"uiMapID = (9\d{5})", st))): stitched[(fid - 900000) // 10].add(fid)
rows = list(csv.DictReader(open(os.path.join(ROOT, "data/manual/markers.csv"), encoding="utf-8")))
from lupa import LuaRuntime
L = LuaRuntime(unpack_returned_tuples=True)
src = open(os.path.join(ROOT, "addon/DungeonCrawlerForever/Data/Quests.lua"), encoding="utf-8").read()
chunk = L.eval("function(src) local ns = {}; load(src)('x', ns); return ns.QuestData end")
QD = chunk(src)
def quests_of(inst):
    t = QD[inst]
    return [t[i] for i in range(1, len(t) + 1)] if t else []
want = set(map(int, sys.argv[1:])) or None
KINDS = ("queststart", "questend", "questitem")
for inst in sorted(stitched):
    if want and inst not in want: continue
    sf = stitched[inst]
    mine = [r for r in rows if int(r["instanceMapID"]) == inst]
    qs = quests_of(inst)
    nm = {str(q["id"]): q["name"] for q in qs}
    painted = [r for r in mine if int(r["uiMapID"]) not in sf and r["kind"] in KINDS and r["quest"]]
    onst = [r for r in mine if int(r["uiMapID"]) in sf and r["kind"] in KINDS and r["quest"]]
    have = {(r["kind"], r["quest"]) for r in onst}
    anywhere = {(r["kind"], r["quest"]) for r in mine if r["kind"] in KINDS}
    others = collections.Counter(r["kind"] for r in mine if int(r["uiMapID"]) in sf)
    print(f"\n== {inst}: stitched floors {sorted(sf)}; markers on them {dict(others) or 'none'}; quest markers painted {len(painted)} / stitched {len(onst)}")
    for k, q in sorted({(r["kind"], r["quest"]) for r in painted} - have):
        print(f"   on the painted map only: {k:10} {q:>6} {nm.get(q, '?')}")
    # quests whose NPC is inside the dungeon (no position on a zone map) but which have no marker anywhere
    for q in qs:
        if q["pre"]: continue
        sid = str(q["id"])
        if not q["gx"] and q["giver"] and ("queststart", sid) not in anywhere and q["where"] != "item":
            print(f"   never marked, starts inside: queststart {sid:>6} {q['name']} ({q['giver']})")
        if not q["tx"] and q["turnin"] and ("questend", sid) not in anywhere:
            print(f"   never marked, ends inside:   questend   {sid:>6} {q['name']} ({q['turnin']})")
