#!/usr/bin/env python3
"""Add a boss's ability list, pasted from Wowhead's Abilities tab as text, to data/manual/abilities_screenshots.csv (the maintainer's lists; D-103).

Usage: tools/add_ability_list.py <instanceMapID> "<boss as in our data>" [--listed-on "<name on the page>"] [--note "..."] < paste.txt

The paste is a table of  Changes / Name / (Mode) / School  with each cell on its own line (a Mode cell such as "All" or "10-player" may share the school line), for example
    New
    Entangling Roots
    Physical
    Unchanged
    Summon Player
    Physical
    Updated
    Values changed
    Moonfire
    Rank 2
    Arcane
Changes is New / Unchanged / Updated (the line or lines after Updated say what changed), a Rank N line after the name is kept with the change.
With --page the paste is a boss page (a name, then its description): only the names are taken.
Rows already in the CSV for that boss and page name are replaced, so a list can be pasted again. Then run tools/gen_probe_names.py.
"""
import argparse, csv, io, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CSV_PATH = os.path.join(ROOT, "data/manual/abilities_screenshots.csv")
CHANGES = ("New", "Unchanged", "Updated")
SCHOOLS = {"Physical", "Holy", "Fire", "Nature", "Frost", "Shadow", "Arcane"}
FIELDS = ["instanceMapID", "boss", "listedOn", "name", "school", "change", "note"]

MODES = re.compile(r"^(All|\d+-player|Normal|Heroic|Mythic|LFR)$", re.I)

def school_of(line):
    """The school on a line ("Physical", "Shadow Fire", or "All<tab>Physical" when the table has a Mode column), else None."""
    tokens = [t for t in re.split(r"[\s/,+]+", line.strip()) if t]
    while tokens and MODES.match(tokens[0]):
        tokens.pop(0)
    return " ".join(tokens) if tokens and all(t in SCHOOLS for t in tokens) else None

def parse(text):
    lines = [l.strip() for l in text.replace("\r", "").split("\n") if l.strip()]
    rows, i = [], 0
    while i < len(lines):
        if lines[i] not in CHANGES:
            sys.exit(f"line {i + 1}: expected New / Unchanged / Updated, got {lines[i]!r}")
        change, i, cell = lines[i], i + 1, []
        while i < len(lines) and school_of(lines[i]) is None:
            if lines[i] in CHANGES:
                sys.exit(f"line {i + 1}: {change!r} row has no school before the next row")
            cell.append(lines[i])
            i += 1
        if i >= len(lines) or not cell:
            sys.exit(f"the row starting with {change!r} is incomplete")
        school, i = school_of(lines[i]), i + 1
        detail = []
        if change == "Updated":  # the lines before the name say what changed ("Renamed", "Values changed")
            while len(cell) > 1 and re.search(r"(changed|renamed|added|removed)$", cell[0], re.I):
                detail.append(cell.pop(0))
        name, extra = cell[0], cell[1:]  # extra: "Rank 2"
        bits = detail + extra
        rows.append({"name": name, "school": school, "change": change + (f" ({'; '.join(bits)})" if bits else "")})
    return rows

def parse_page(text):
    """A boss page pasted as text: an ability name on a line of its own, its description after it. Names are the short lines without a full stop;
    the descriptions (somebody else's prose) are skipped, the game supplies those. School and change are not on such a page."""
    lines = [l.strip() for l in text.replace("\r", "").split("\n") if l.strip()]
    icons = []  # a page that shows icons pastes each name twice: "Mycosis Icon Mycosis" (the icon's alt text, then the name)
    for line in lines:
        m = re.match(r"^(.+?) Icon (.+)$", line)
        if m and m.group(1).strip() == m.group(2).strip():
            icons.append({"name": m.group(2).strip(), "school": "", "change": ""})
    if icons:
        return icons
    rows = []
    for line in lines:
        if not line.endswith((".", ":", "!", "?")) and len(line.split()) <= 6 and line not in CHANGES and not line.endswith(" Abilities"):
            rows.append({"name": line, "school": "", "change": ""})
    return rows

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("instance")
    ap.add_argument("boss")
    ap.add_argument("--listed-on", default="")
    ap.add_argument("--note", default="")
    ap.add_argument("--page", action="store_true", help="the paste is a boss page (names with descriptions), not the Wowhead table")
    a = ap.parse_args()
    rows = (parse_page if a.page else parse)(sys.stdin.read())
    listed = a.listed_on or a.boss
    existing = []
    if os.path.exists(CSV_PATH):
        with open(CSV_PATH, newline="", encoding="utf-8") as f:
            existing = list(csv.DictReader(f))
    kept = [r for r in existing if not (r["instanceMapID"] == a.instance and r["boss"] == a.boss and r["listedOn"] == listed)]
    for n, r in enumerate(rows):
        kept.append({"instanceMapID": a.instance, "boss": a.boss, "listedOn": listed, "name": r["name"], "school": r["school"], "change": r["change"],
                     "note": (a.note or f"maintainer's Wowhead list (pasted as text), {__import__('datetime').date.today()} ({len(rows)} abilities)") if n == 0 else ""})
    with open(CSV_PATH, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=FIELDS, lineterminator="\n")
        w.writeheader()
        w.writerows(kept)
    print(f"{a.boss} ({listed}): {len(rows)} rows, {len({r['name'] for r in rows})} distinct names")
    for r in rows:
        print(f"  {r['name']:<26} {r['school']:<9} {r['change']}")

if __name__ == "__main__":
    main()
