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

Bosses that already have rows in abilities_verified.csv are skipped.
Usage: tools/match_abilities.py [--boss NAME] [--write]   (WOW_DIR points at the game folder; it reads BigWigs_Forever from there too)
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
    """(instanceMapID, boss) -> {name: [change text of each listed row]}"""
    out = collections.defaultdict(lambda: collections.defaultdict(list))
    with open(os.path.join(ROOT, "data/manual/abilities_screenshots.csv"), encoding="utf-8") as f:
        for r in csv.DictReader(f):
            out[(int(r["instanceMapID"]), r["boss"])][r["name"]].append(r["change"] or "")
    return out

def choose(out):
    """{(inst, boss): [(name, spellID, how, note), ...]} in list order. Sure ones are plain; the rest are marked PROBABLE in the note:
    an 'Unchanged' ability is an old spell (the old candidate that another boss's list settled, else the lowest old id), a new one is the candidate nearest
    to the ids already settled for the boss (else the lowest id in the new range)."""
    chg = changes_by_name()
    old_settled = collections.defaultdict(list)  # name -> old-range ids settled for an Unchanged ability (BigWigs / unique)
    for (inst, boss), res in out.items():
        for r in res:
            if r["how"] in ("unique", "exact", "bigwigs") and all("Unchanged" in c for c in chg[(inst, boss)][r["name"]]):
                old_settled[r["name"]] += [i for i in r["ids"] if i < 1200000]
    picks = collections.OrderedDict()
    for (inst, boss), res in out.items():
        settled = [i for r in res if r["how"] in ("unique", "exact", "bigwigs") for i in r["ids"] if i >= 1200000]
        med = sorted(settled)[len(settled) // 2] if settled else None
        rows = []
        for r in res:
            k, ids = r["k"], sorted(c["id"] for c in r["cands"])
            changes = chg[(inst, boss)][r["name"]]
            if r["how"] in ("unique", "exact", "bigwigs"):
                why = {"unique": "the only spell with this name", "exact": "as many spells with this name as listed: all of them",
                       "bigwigs": "chosen among same-name spells by the BigWigs_Forever module (cross-check)"}[r["how"]]
                rows += [(r["name"], i, r["how"], f"id found by the in-game scan; {why}") for i in r["ids"][:k]]
                continue
            if r["how"] == "none":
                rows += [(r["name"], 0, "none", "NOT FOUND by the in-game scan")]
                continue
            unchanged = bool(changes) and all("Unchanged" in c or "Updated" in c for c in changes)
            if r["how"] == "cluster" and not unchanged:
                rows += [(r["name"], i, "probable", f"PROBABLE: {len(ids)} spells share this name; the one next to this boss's other spell ids (alternatives {', '.join(str(x) for x in ids if x != i)[:60]})") for i in r["ids"]]
                continue
            pool = [i for i in ids if i < 1200000] if unchanged else ([i for i in ids if i >= 1200000] or ids)
            pick = [i for i in r["ids"] if i in pool]  # BigWigs-confirmed first
            if unchanged:
                pick += [i for i in old_settled.get(r["name"], []) if i in pool and i not in pick]
                if len(pick) < k:  # an old spell with nothing to choose by: not guessed, the maintainer is asked
                    rows += [(r["name"], 0, "ask", f"an existing (Unchanged) spell, {len(pool)} old spells share the name: {', '.join(map(str, pool))[:80]}")]
                    continue
            key = (lambda i: abs(i - med)) if med else (lambda i: i)
            pick += sorted([i for i in pool if i not in pick], key=key)
            pick = pick[:k]
            alts = [x for x in ids if x not in pick]
            rows += [(r["name"], i, "probable", f"PROBABLE: {len(ids)} spells share this name; picked by {'old spell (Unchanged)' if unchanged else 'nearest id to the boss other spells'} (alternatives {', '.join(map(str, alts))[:70]}{'...' if len(', '.join(map(str, alts))) > 70 else ''})") for i in pick]
        picks[(inst, boss)] = rows
    return picks

def write_verified(picks):
    path = os.path.join(ROOT, "data/manual/abilities_verified.csv")
    t = open(path, newline="", encoding="utf-8").read()
    nl = "\r\n" if "\r\n" in t else "\n"
    if not t.endswith(nl):
        t += nl
    buf = io.StringIO()
    w = csv.writer(buf, lineterminator=nl)
    names = {}
    for (inst, boss), rows in picks.items():
        if any(h == "none" for _, _, h, _ in rows):
            print(f"  skipped {boss}: some ability was not found")
            continue
        seen = set()
        for name, sid, how, note in rows:
            if sid in seen or how == "ask":
                continue
            seen.add(sid)
            w.writerow([inst, boss, sid, f"maintainer's list 2026-12-17; {note}"])
            names[sid] = name
    open(path, "w", newline="", encoding="utf-8").write(t + buf.getvalue())
    # the names the static client table lacks (the generator needs them): data/manual/spell_names_hotfix.csv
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
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--all", action="store_true", help="include bosses that already have verified rows (to redo them)")
    ap.add_argument("--picks", action="store_true", help="print the final pick of every ability")
    a = ap.parse_args()
    out = match(skip_done=not a.all)
    if a.write or a.picks:
        picks = choose(out)
        n_sure = n_prob = 0
        for (inst, boss), rows in picks.items():
            if a.boss and a.boss.lower() != boss.lower():
                continue
            print(f"\n== {boss} ({inst})")
            for name, sid, how, note in rows:
                prob = how == "probable"
                n_sure += not prob
                n_prob += prob
                if how == "ask":
                    print(f"  ASK       {name:<26} -        {note}")
                    continue
                print(f"  {'PROBABLE' if prob else 'sure':<9} {name:<26} {sid:<8} {note[note.find('PROBABLE')+10:][:100] if prob else ''}")
        print(f"\n{n_sure} sure, {n_prob} probable")
        if a.write:
            write_verified({k: v for k, v in picks.items() if not a.boss or a.boss.lower() == k[1].lower()})
            print("written to data/manual/abilities_verified.csv (and the hotfix names)")
        return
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
