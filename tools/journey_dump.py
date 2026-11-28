#!/usr/bin/env python3
"""Print the quest journey (ns.GetQuestJourney) of every dungeon, for both factions, from the addon code and data (no game needed).

    tools/.venv/bin/python tools/journey_dump.py [instanceMapID ...] [--faction H|A] [--level N]
Used to review the order of the steps (zones visited, back-and-forth trips)."""
import os, sys
from lupa import LuaRuntime
os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
args = sys.argv[1:]
faction = args[args.index("--faction") + 1] if "--faction" in args else None
level = int(args[args.index("--level") + 1]) if "--level" in args else 60
ids = [int(a) for a in args if a.isdigit() and not (args.index(a) > 0 and args[args.index(a) - 1] in ("--level",))]
L = LuaRuntime(unpack_returned_tuples=True)
L.execute(open("tools/journey_harness.lua").read())
for f in ([faction] if faction else ["H", "A"]):
    L.globals().dump_journeys(f, level, L.table_from(ids) if ids else None)
