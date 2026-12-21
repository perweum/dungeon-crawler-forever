#!/usr/bin/env python3
"""Match the maintainer's ability lists (data/manual/abilities_screenshots.csv) to spell ids using the in-game scan (`/dm probe spells all`, saved in the
SavedVariables as DungeonMapDB.probe.spells). D-103.

For every listed ability name the scan gives candidate ids (same name). The choice is made like this:
  unique    the name has exactly one id in the scan
  exact     as many candidates as the list has rows with that name: all of them
  bigwigs   several ids, and the boss's BigWigs_Forever module uses as many of them as the list has rows with that name (the module is only looked at to
            choose between the scan's candidates; nothing else is taken from it: D-103)
  cluster   several ids, and exactly as many lie within 3000 of an id already settled for the same boss (a boss's spells are made together, so their ids
            sit together): PROBABLE
  narrowed  several ids, the module uses some of them but not exactly as many as needed
  open      several ids and nothing to choose by (then the ids in the new range 1,200,000+ that have a description are listed)
  none      the scan found no spell with that name

Report mode skips bosses that already have rows in abilities_verified.csv (--all includes them). --picks / --write choose ONE spell per ability name
(choose_one: the one with a cast time and a description, ties to BigWigs, else asked) and replace the earlier rows of those bosses.
Usage: tools/match_abilities.py [--boss NAME] [--picks] [--write]   (WOW_DIR points at the game folder; it reads BigWigs_Forever from there too)
  --write   append the rows of every boss whose abilities are all unique / bigwigs to data/manual/abilities_verified.csv (PROBABLE ones are marked in the note)
Needs the `lupa` package (to read the SavedVariables file).
"""
import argparse, collections, csv, glob, io, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WOW = os.environ.get("WOW_DIR", "/Applications/World of Warcraft/_forever_")
MODULES = {  # our boss -> the BigWigs_Forever module file that covers the encounter
    (2981, "Bandalar"): "HyjalSummit/Bandalar", (2981, "Ancient of Decay"): "HyjalSummit/AncientOfDecay", (2981, "Time-Lost Battalion"): "HyjalSummit/TimeLostBattalion",
    (2981, "Sylvestris Dusksong"): "HyjalSummit/SylvestrisAndStormwraith", (2981, "Old Gloomlurker"): "HyjalSummit/OldGloomlurker",
    (2981, "Gharalis the Abyssal"): "HyjalSummit/Gharalis", (2981, "Kathris the Haunted"): "HyjalSummit/Kathris", (2981, "Elder Minderel"): "HyjalSummit/Alaro",
    (2981, "Anara Chillwind"): "HyjalSummit/PriestessOfTheEclipse", (2981, "Tracker Stillwind"): "HyjalSummit/TrackerStillwind",
    (2981, "Council of Thorns"): "HyjalSummit/CouncilOfThorns", (2981, "The Wild King"): "HyjalSummit/TheWildKing",
    (2981, "Nythus the Dreambound"): "HyjalSummit/NythusTheDreambound",
    (249, "Onyxia"): "OnyxiasLair/Onyxia",
    (3052, "Chillhowl"): "TheBarrowDeeps/Chillhowl", (3052, "Elder Tangleclaw"): "TheBarrowDeeps/ElderTangleclaw", (3052, "Khalith the Dreadspinner"): "TheBarrowDeeps/KhalithTheDreadspinner",
    (3052, "Well of Sorrow"): "TheBarrowDeeps/WellOfSorrow", (3052, "Amethrax"): "TheBarrowDeeps/Amethrax", (3052, "Del'lynar Songwood"): "TheBarrowDeeps/DellynarSongwood",
    (3052, "Umbrinoth"): "TheBarrowDeeps/Umbrinoth", (3052, "Ravus and Darlissa"): "TheBarrowDeeps/RavusAndDarlissa", (3052, "Sonya Darkhallow"): "TheBarrowDeeps/SonyaDarkhallow",
}

def scan_hits():
    from lupa import LuaRuntime
    paths = glob.glob(os.path.join(WOW, "WTF/Account/*/SavedVariables/DungeonCrawlerForever.lua"))
    if not paths:
        sys.exit("no SavedVariables file found under " + WOW)
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(open(paths[0], encoding="utf-8", errors="replace").read())
    sp = lua.eval("DungeonMapDB")["probe"]["spells"]
    hits = collections.defaultdict(list)
    for i in range(2, len(sp)):
        m = re.match(r"(\d+) \| (.+?) \| icon (\d+) \| (?:cast (-?\d+|nil) \| )?(.*)$", sp[i])
        if m:
            cast = int(m.group(4)) if m.group(4) and m.group(4) != "nil" else None  # None: an older scan that did not log it
            hits[m.group(2).strip().lower()].append({"id": int(m.group(1)), "icon": int(m.group(3)), "cast": cast, "desc": m.group(5)})
    return hits

def module_numbers(inst, boss):
    rel = MODULES.get((inst, boss))
    if not rel:
        return None
    p = os.path.join(WOW, "Interface/AddOns/BigWigs_Forever", rel + ".lua")
    if not os.path.exists(p):
        return None
    return {int(x) for x in re.findall(r"(?<![\d.])(\d{3,8})(?![\d.])", open(p, encoding="utf-8").read())}

def match(skip_done=True):
    hits = scan_hits()
    lists = collections.OrderedDict()
    with open(os.path.join(ROOT, "data/manual/abilities_screenshots.csv"), encoding="utf-8") as f:
        for r in csv.DictReader(f):
            lists.setdefault((int(r["instanceMapID"]), r["boss"]), []).append(r["name"])
    done = set()
    with open(os.path.join(ROOT, "data/manual/abilities_verified.csv"), encoding="utf-8") as f:
        for r in csv.DictReader(f):
            if (r["spellID"] or "").strip():
                done.add((int(r["instanceMapID"]), r["boss"].strip()))
    out = collections.OrderedDict()
    for (inst, boss), rows in lists.items():
        if skip_done and (inst, boss) in done:
            continue
        bw = module_numbers(inst, boss)
        need = collections.Counter(rows)
        res = []
        for name, k in need.items():
            cands = hits.get(name.lower(), [])
            ids = [c["id"] for c in cands]
            if not ids:
                res.append({"name": name, "k": k, "how": "none", "ids": [], "cands": []})
            elif len(ids) == 1:
                res.append({"name": name, "k": k, "how": "unique", "ids": ids, "cands": cands})
            elif len(ids) == k:
                res.append({"name": name, "k": k, "how": "exact", "ids": ids, "cands": cands})
            else:
                inter = [i for i in ids if bw and i in bw]
                if inter and len(inter) == k:
                    res.append({"name": name, "k": k, "how": "bigwigs", "ids": inter, "cands": cands})
                else:
                    res.append({"name": name, "k": k, "how": "narrowed" if inter else "open", "ids": inter, "cands": cands})
        settled = [i for r in res if r["how"] in ("unique", "exact", "bigwigs") for i in r["ids"] if i >= 1200000]
        for r in res:  # a boss's spells are made together: their ids sit together
            if r["how"] in ("open", "narrowed") and settled:
                near = [c["id"] for c in r["cands"] if min(abs(c["id"] - x) for x in settled) <= 3000]
                if len(near) == r["k"]:
                    r["how"], r["ids"] = "cluster", near
                elif near and not r["ids"]:
                    r["ids"] = near
        out[(inst, boss)] = res
    return out

def changes_by_name():
    """(instanceMapID, boss) -> {name: [change text of each listed row]}, in list order"""
    out = collections.OrderedDict()
    with open(os.path.join(ROOT, "data/manual/abilities_screenshots.csv"), encoding="utf-8") as f:
        for r in csv.DictReader(f):
            out.setdefault((int(r["instanceMapID"]), r["boss"]), collections.OrderedDict()).setdefault(r["name"], []).append(r["change"] or "")
    return out

NEW_RANGE = 1200000

def score(c):
    """How much a spell looks like the ability itself and not one of its triggered effects: a cast time counts most, a description next."""
    return (2 if (c.get("cast") or 0) > 0 else 0) + (1 if c["desc"].strip() else 0)

def choose_one():
    """One spell per ability NAME (Wowhead lists the effects of an ability too: three Snowlder Toss, two Out With a Bang ...; the maintainer wants one).
    {(inst, boss): [(name, spellID or 0, how, note), ...]} in list order. how: sure / probable / ask.
      1. a new ability: among the same-name spells of the new id range that belong to this boss (those its BigWigs module uses, plus those next to
         ids already settled for it: within 3000) the one with a cast time and a description, else the one with either;
      2. a tie goes to the one the BigWigs module also uses (cross-check, D-103); a tie that is left is asked, not guessed;
      3. an 'Unchanged' / 'Updated' ability is an old spell: the old one the module uses, or the one another boss's list settled, else asked."""
    hits = scan_hits()
    chg = changes_by_name()
    picked = {}  # data/manual/abilities_pick.csv: the maintainer's (or a reasoned) explicit choice for one ability of one boss
    pp = os.path.join(ROOT, "data/manual/abilities_pick.csv")
    if os.path.exists(pp):
        with open(pp, encoding="utf-8") as f:
            for r in csv.DictReader(f):
                picked[(int(r["instanceMapID"]), r["boss"], r["name"])] = r
    bws = {k: module_numbers(*k) or set() for k in chg}
    def pools(k):
        res = {}
        for name, changes in chg[k].items():
            cands = hits.get(name.lower(), [])
            unchanged = bool(changes) and all("Unchanged" in c or "Updated" in c for c in changes)
            if unchanged:
                pool = [c for c in cands if c["id"] < NEW_RANGE]
            else:
                pool = [c for c in cands if c["id"] >= NEW_RANGE] or cands
            res[name] = (cands, pool, unchanged)
        return res
    allpools = {k: pools(k) for k in chg}
    old_settled = collections.defaultdict(set)  # name -> old ids settled for an Unchanged ability (module or a single candidate)
    for k, res in allpools.items():
        for name, (cands, pool, unchanged) in res.items():
            if unchanged:
                inter = [c["id"] for c in pool if c["id"] in bws[k]]
                if len(inter) == 1:
                    old_settled[name].add(inter[0])
                elif len(pool) == 1:
                    old_settled[name].add(pool[0]["id"])
    picks = collections.OrderedDict()
    for k, res in allpools.items():
        bw = bws[k]
        settled = [pool[0]["id"] for name, (cands, pool, unchanged) in res.items() if len(pool) == 1 and not unchanged and pool[0]["id"] >= NEW_RANGE]
        rows = []
        for name, (cands, pool, unchanged) in res.items():
            if (k[0], k[1], name) in picked:
                r = picked[(k[0], k[1], name)]
                if (r["confidence"] or "").strip() == "ignore" or not (r["spellID"] or "").strip():  # the maintainer does not want this ability listed
                    rows.append((name, 0, "skip", r["note"]))
                    continue
                sure = (r["confidence"] or "sure") == "sure"
                rows.append((name, int(r["spellID"]), "sure" if sure else "probable", ("" if sure else "PROBABLE: ") + "chosen by hand: " + r["note"]))
                continue
            if not cands:
                rows.append((name, 0, "none", "NOT FOUND by the in-game scan"))
                continue
            if unchanged:
                inter = [c["id"] for c in pool if c["id"] in bw]
                known = [i for i in old_settled.get(name, ()) if i in {c["id"] for c in pool}]
                if len(pool) == 1:
                    rows.append((name, pool[0]["id"], "sure", "an existing spell; the only one with this name"))
                elif len(inter) == 1:
                    rows.append((name, inter[0], "sure", "an existing (Unchanged) spell; the one the BigWigs_Forever module uses (cross-check)"))
                elif len(known) == 1:
                    rows.append((name, known[0], "probable", "PROBABLE: an existing (Unchanged) spell; the same one another boss's list settled"))
                else:
                    rows.append((name, 0, "ask", f"an existing (Unchanged) spell; {len(pool)} old spells share the name: {', '.join(str(c['id']) for c in pool)[:90]}"))
                continue
            if len(pool) == 1:
                rows.append((name, pool[0]["id"], "sure", "the only spell with this name"))
                continue
            rel = [c for c in pool if c["id"] in bw or (settled and min(abs(c["id"] - x) for x in settled) <= 3000)] or pool
            top = max(score(c) for c in rel)
            best = [c for c in rel if score(c) == top]
            how_txt = {3: "has a cast time and a description", 2: "has a cast time", 1: "has a description", 0: "has neither a cast time nor a description"}[top]
            if len(best) == 1:
                c = best[0]
                alts = [x["id"] for x in pool if x["id"] != c["id"]]
                how = "sure" if top >= 1 and len(rel) < len(pool) + 1 and (top >= 2 or c["id"] in bw) else "probable"
                rows.append((name, c["id"], how, f"{'' if how == 'sure' else 'PROBABLE: '}{len(pool)} spells share this name; this one {how_txt} (the others have less)" + (f"; {', '.join(map(str, alts))[:60]}" if False else "")))
                continue
            tie = [c for c in best if c["id"] in bw]
            if len({(c["icon"], c["desc"].strip(), c.get("cast") or 0) for c in best}) == 1:  # the same icon, text and cast time: the tooltip is the same whichever
                c = sorted(best, key=lambda c: (c["id"] not in bw, c["id"]))[0]
                rows.append((name, c["id"], "sure", f"{len(pool)} spells share this name; {len(best)} of them look exactly the same (same icon, text and cast time): this one"))
            elif len(tie) == 1:
                rows.append((name, tie[0]["id"], "sure", f"{len(pool)} spells share this name; {len(best)} {how_txt}; the one the BigWigs_Forever module uses (cross-check)"))
            else:
                rows.append((name, 0, "ask", f"{len(best)} spells {how_txt} and look the same: " + ", ".join(f"{c['id']}(cast {c.get('cast')})" for c in best)[:110]))
        picks[k] = rows
    return picks

def groups_for(inst, boss, names):
    """({name: group title}, [titles in display order]) for a boss whose abilities belong to several creatures, else ({}, []).
    1. data/manual/ability_groups.csv (instanceMapID,boss,name,group) wins: the maintainer names the creature of each ability; a name it leaves out goes to "Other".
    2. else the `listedOn` column of abilities_screenshots.csv: one list per creature (Ravus and Darlissa, Khalith and Arrax); a name on every list is
       "Both" (two lists) or "All", shown first."""
    manual, order = {}, []
    gp = os.path.join(ROOT, "data/manual/ability_groups.csv")
    if os.path.exists(gp):
        with open(gp, encoding="utf-8") as f:
            for r in csv.DictReader(f):
                if int(r["instanceMapID"]) == inst and r["boss"] == boss and (r["group"] or "").strip():
                    manual[r["name"]] = r["group"].strip()
                    if r["group"].strip() not in order:
                        order.append(r["group"].strip())
    if manual:
        out = {n: manual.get(n, "Other") for n in names}
        if any(g == "Other" for g in out.values()) and "Other" not in order:
            order.append("Other")
        return out, order
    lists = collections.OrderedDict()
    with open(os.path.join(ROOT, "data/manual/abilities_screenshots.csv"), encoding="utf-8") as f:
        for r in csv.DictReader(f):
            if int(r["instanceMapID"]) == inst and r["boss"] == boss and (r["listedOn"] or "").strip():
                lists.setdefault(r["listedOn"].strip(), set()).add(r["name"])
    if len(lists) < 2:
        return {}, []
    shared = "Both" if len(lists) == 2 else "All"
    out = {}
    for name in names:
        on = [t for t, ns_ in lists.items() if name in ns_]
        out[name] = shared if len(on) == len(lists) else (on[0] if on else "")
    return out, [shared] + list(lists)

LIST_DATE = {i: "2026-12-20" for i in (3065, 2999, 2998, 2959, 2970, 3039, 2994, 2974, 3001)}  # the nine small dungeons: the list of 2026-12-20

def write_verified(picks):
    path = os.path.join(ROOT, "data/manual/abilities_verified.csv")
    with open(path, newline="", encoding="utf-8") as f:
        lines = list(csv.reader(f))
    header, body = lines[0], lines[1:]
    if "group" not in header:  # a column for the small title above a creature's abilities (D-104)
        header = header + ["group"]
    body = [(r + [""] * (len(header) - len(r))) for r in body]
    redo = {(str(i), b) for (i, b) in picks}
    body = [r for r in body if (r[0], r[1]) not in redo]  # the lists made here replace the earlier ones of these bosses
    names = {}
    for (inst, boss), rows in picks.items():
        grp, gorder = groups_for(inst, boss, [n for n, _, _, _ in rows])
        if gorder:  # the creatures in their order (stable inside each)
            rows = sorted(rows, key=lambda r: gorder.index(grp.get(r[0])) if grp.get(r[0]) in gorder else len(gorder))
        for name, sid, how, note in rows:
            if how in ("ask", "none", "skip") or not sid:
                continue
            body.append([str(inst), boss, str(sid), f"maintainer's list {LIST_DATE.get(inst, '2026-12-17')}; one spell per name; {note}", grp.get(name, "")])
            names[sid] = name
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(header)
        w.writerows(body)
    static = {int(r["ID"]) for r in csv.DictReader(open(os.path.join(ROOT, "data/raw", open(os.path.join(ROOT, "data/BUILD")).read().strip(), "SpellName.csv"), encoding="utf-8"))}
    hp = os.path.join(ROOT, "data/manual/spell_names_hotfix.csv")
    have = {int(r["spellID"]) for r in csv.DictReader(open(hp, encoding="utf-8"))}
    with open(hp, "a", newline="", encoding="utf-8") as f:
        w2 = csv.writer(f, lineterminator="\n")
        for sid in sorted(names):
            if sid not in static and sid not in have:
                w2.writerow([sid, names[sid], "in-game scan 2026-12-17 (C_Spell.GetSpellInfo, build 16001): not in the static SpellName table"])

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--boss")
    ap.add_argument("--inst", help="comma separated instanceMapIDs: only these dungeons (always use it with --write when the scan holds only some of the names: bosses missing from the scan would lose their rows)")
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--all", action="store_true", help="include bosses that already have verified rows (to redo them)")
    ap.add_argument("--picks", action="store_true", help="print the final pick of every ability")
    a = ap.parse_args()
    if a.write or a.picks:
        picks = choose_one()
        if a.inst:
            only = {int(x) for x in a.inst.split(",")}
            picks = {k: v for k, v in picks.items() if k[0] in only}
        tally = collections.Counter()
        for (inst, boss), rows in picks.items():
            if a.boss and a.boss.lower() != boss.lower():
                continue
            print(f"\n== {boss} ({inst})")
            for name, sid, how, note in rows:
                tally[how] += 1
                print(f"  {how.upper():<9} {name:<26} {sid or '-':<8} {note[:105] if how != 'sure' else ''}")
        print("\n", dict(tally))
        if a.write:
            write_verified({k: v for k, v in picks.items() if not a.boss or a.boss.lower() == k[1].lower()})
            print("written to data/manual/abilities_verified.csv (the earlier rows of these bosses are replaced) and the hotfix names")
        return
    out = match(skip_done=not a.all)
    tally = collections.Counter()
    for (inst, boss), res in out.items():
        if a.boss and a.boss.lower() != boss.lower():
            continue
        print(f"\n== {boss} ({inst})")
        for r in res:
            tally[r["how"]] += 1
            ids = ",".join(map(str, r["ids"])) or "-"
            print(f"  {r['how']:<9} {r['name']:<26} x{r['k']}  {ids}" + ("" if r["how"] in ("unique", "exact", "bigwigs", "cluster") else f"   ({len(r['cands'])} candidates)"))
            if r["how"] in ("open", "narrowed"):
                for c in sorted(r["cands"], key=lambda c: (c["id"] < 1200000, c["id"]))[:8]:
                    print(f"              {c['id']:<8} icon {c['icon']:<8} {c['desc'][:90]}")
    print("\nsummary:", dict(tally))

if __name__ == "__main__":
    main()
