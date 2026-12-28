#!/usr/bin/env python3
"""Generate addon/DungeonCrawlerForever/Data/ArtForever.lua: floor art for Forever-new dungeons from WMO minimap tiles.

The client ships per-group minimap tiles for interior WMOs (Forever DB2 WMOMinimapTexture). Each tile covers a
128x128 yard block. Layout rule (verified visually by research prototypes):
  x_yd = (ymax_all - y1_group) + BlockX*128           (image right = world -y)
  y_yd = (xmax_all - x1_group) + (nBlocksY-1-BlockY)*128   (image down  = world -x)
using the group bounding boxes (MOGI) of the WMO root file. Nothing is shipped but FileDataIDs + offsets.
Only the WMO *root* file is downloaded (small) from wago.tools' public CASC endpoint and cached in tools/cache/.
Usage: tools/gen_forever_art.py
"""
import csv, math, os, re, struct, time, urllib.error, urllib.request, collections

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD = open(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "data/BUILD")).read().strip()
CACHE = os.path.join(ROOT, "tools/cache")
TILE_YD = 128

# instanceMapID -> source. Two kinds:
#   WMO     : interior building tiles (wmoFile = root FileDataID, wmoId = WMOID)           -> yards layout, 128 yd per tile
#             optional orient = "xy": the tiles are placed by their own pixel size (2 px per yard, so a 64x256 tile is 32x128 yd, not a 128 yd square),
#             image right = world +x, image down = world -y, the tile's bottom-left at the group box's (min x, min y) corner. Checked against the in-game
#             map of the Drowned City's flooded part (the layout rule below, right = -y and down = -x, is the one verified for the Hall of Thanes).
#             optional skipGroups = WMO groups whose tile is not drawn (tiny props, ~2 yd, with 32 px textures that would be blown up to 128 yd)
#   terrain : outdoor ADT minimap tiles from the map's WDT (wdtFile = Map.WdtFileDataID); `crop` = tiles around the centre of the
#             used area, e.g. 1 -> 3x3 tiles   -> yards layout, 533.33 yd per tile (512 px)
SOURCES = {
    # box = (dx0, dx1, dy0, dy1) tile offsets from the centre tile of the used area; the city sits in the upper-left 2x2 tiles
    # the city only (the tiles round it are forest and lake): tiles 30..32 x 30..32, the city lies in x 860..1640, y 1000..1740 yards from tile (29, 29)
    # outdoor dungeons: the terrain tiles round the middle of the map (a first crop to be corrected by hand: crop = tiles each way from the centre)
    2999: {"kind": "terrain", "wdtFile": 7255103, "cropYd": (540.0, 740.0, 1100.0, 1380.0), "floors": [{"name": "Ruins of Lordaeron"}]},
    2998: {"kind": "terrain", "wdtFile": 7252920, "box": (-2, 1, -1, 1), "cropYd": (133.3, 250.0, 2133.3, 1080.0), "floors": [{"name": "Excavation Site: Wetlands"}]},
    209: {"kind": "terrain", "wdtFile": 791169, "box": (-1, 0, -2, -1), "cropYd": (80.0, 40.0, 1060.0, 1060.0), "floors": [{"name": "Zul'Farrak"}]},
    2959: {"kind": "terrain", "wdtFile": 6982267, "box": (-1, 1, -1, 1), "cropYd": (327.0, 467.0, 1107.0, 1207.0), "floors": [{"name": "City of Dalaran"}], "extraFirst": True,  # the sewers come first: that is where the dungeon is entered
           # the sewers: the pieces picked by hand (data/manual/stitched_floors.csv); the model's turn is 90 - heading (75). `recolor`: Art/<prefix>_<id>.blp copies
           # with the white water made water or transparent (tools/make_water_tiles.py)
           "extra": [{"kind": "wmo", "wmoFile": 7116370, "wmoId": 18950, "orient": "xy", "pickFrom": True, "recolor": "dal", "footprint": True, "floors": [{"name": "The Underbelly"}],
                      "stitch": {"painted": None, "origin": (0.0, 0.0), "phi": 15.0}}]},
    # 2026-11-07, build 70862: nobody has been in these dungeons yet, so there is no better map. Preview maps from the outdoor minimap tiles (all tiles of the map).
    # skip = FileDataIDs of flat grey filler tiles that would only draw a grey slab (Blackmaw Hold).
    # extra = more floors of the same dungeon, each its own source (here the flooded interior WMO placed in the terrain, WMOID 20740, 9 minimap tiles)
    2970: {"kind": "terrain", "wdtFile": 6992746, "floors": [{"name": "The Drowned City"}],
           "extra": [{"kind": "wmo", "wmoFile": 7748971, "wmoId": 20740, "orient": "xy", "skipGroups": [8, 9, 10], "floors": [{"name": "Underwater"}]}]},
    2974: {"kind": "terrain", "wdtFile": 7011642, "skip": [7011751, 7011781, 7011811, 7011817, 7011823, 7011829, 7011835, 7011841, 7011847, 7011853, 7011859, 7011865, 7011871], "floors": [{"name": "Blackmaw Hold"}]},
    3001: {"kind": "terrain", "wdtFile": 7278158, "floors": [{"name": "The Shaper's Terrace"}]},
    3039: {"kind": "terrain", "wdtFile": 7540069, "floors": [{"name": "Krol'dok Stronghold"}]},
    # 2026-12-10, build 71346: the two new raids (maps 2981 and 3052, WDT ids from Map.csv). Preview from the outdoor minimap tiles, like the dungeons above.
    # Hyjal Summit (map 2981, WDT 7096265) is not added: its 264 tiles are five separate pieces of outdoor Hyjal terrain, a top-down World Tree and strips, 33000 x 23000
    # yards in all; no single raid map comes out of it (checked 2026-12-10).
    # Barrow Deeps: 11 tiles carry the map (a 4x3 block); the rest are flat grey filler (one colour) or a stray tile at the far corner, all skipped
    3052: {"kind": "terrain", "wdtFile": 7642759, "skip": [7642963, 7642965, 7642967, 7643017, 7643019, 7642969, 7642975, 7643053, 7643091, 7643059, 7643061, 7643063, 7643093, 7643095, 7935827], "floors": [{"name": "The Barrow Deeps"}]},
}
# Second map style (D-108): a stitched map of a dungeon that ALSO has a painted map (Data/Art.lua / ArtCustom.lua). Written to Data/ArtStitched.lua, not
# ArtForever.lua, so the painted map stays the dungeon's own and every other tool is unaffected. `stitch` = how a point of the painted map is carried over:
#   painted = uiMapID of the painted floor (its UiMapAssignment bounds turn a fraction of the picture into world x, y),
#   origin  = world (x, y) of the WMO's placement (ADT MODF: x = 17066.67 - pos.z, y = 17066.67 - pos.x), phi = its heading in degrees; the stitched
#   picture is the WMO's own frame, a painted map is north-up, so the picture is turned by phi (checked by eye on Razorfen Kraul, docs/RESEARCH.md).
def picked_floors():
    """data/manual/stitched_floors.csv -> { instance: [ {name, groups, tiles, notiles}, ... ] } in floor order (see tools/stitch_picker.py)."""
    path = os.path.join(ROOT, "data/manual/stitched_floors.csv")
    out = {}
    if os.path.exists(path):
        by = {}
        for r in csv.DictReader(open(path, encoding="utf-8")):
            if r["kind"] == "wing":  # `<inst>,<order>,<floor>,wing,<n>`: the floor belongs to wing n (wings.csv), like Scarlet Monastery's floors
                by.setdefault((int(r["instanceMapID"]), int(r["order"])), {"name": r["floor"], "groups": set(), "tiles": set(), "notiles": set()})["wing"] = int(r["id"])
                continue
            if r["kind"] in ("water", "shift", "section"): continue  # rooms marked as water in the picker (their white area becomes water when the art is made); not a floor row
            f = by.setdefault((int(r["instanceMapID"]), int(r["order"])), {"name": r["floor"], "groups": set(), "tiles": set(), "notiles": set()})
            f[{"group": "groups", "tile": "tiles", "notile": "notiles"}[r["kind"]]].add(int(r["id"]))
        for (inst, order) in sorted(by):
            out.setdefault(inst, []).append(by[(inst, order)])
    return out

def picked_shifts():
    """Sections moved in the picker: data/manual/stitched_floors.csv rows `<inst>,0,sections,shift,<group>:<dx>:<dy>` -> { instance: { group: (dx, dy) } }: yards in the
    stitched picture before it is turned (x right, y down); the room is drawn there instead of at its own place (like the Atlas overviews that lay the towers out beside the keep)."""
    path = os.path.join(ROOT, "data/manual/stitched_floors.csv")
    out = {}
    if os.path.exists(path):
        for r in csv.DictReader(open(path, encoding="utf-8")):
            if r["kind"] != "shift": continue
            g, dx, dy = r["id"].split(":")
            out.setdefault(int(r["instanceMapID"]), {})[int(g)] = (float(dx), float(dy))
    return out

def banded(base, bands):
    """A stacked dungeon as several stitched floors: `bands` = [(name, zlo, zhi), ...] from the top floor down; a group belongs to the band its middle height is in."""
    first = dict(base, zRange=(bands[0][1], bands[0][2]), bandNo=1, floors=[{"name": bands[0][0]}])
    first["extra"] = [dict(base, zRange=(lo, hi), bandNo=k, floors=[{"name": n}]) for k, (n, lo, hi) in enumerate(bands[1:], 2)]
    return first

STITCHED = {
    47: {"kind": "wmo", "wmoFile": 109523, "wmoId": 1193, "orient": "xy", "skipGroups": [19], "floors": [{"name": "Razorfen Kraul"}],
         "stitch": {"painted": 301, "origin": (1952.18, 1587.9), "phi": 223.0}},  # phi = 90 - heading (227), see below
    # Ragefire Chasm: a global WMO (WDT MODF, nameId = file id), placed at world (0, 0) with heading 0 -> phi 90. Checked by eye against the painted map.
    389: {"kind": "wmo", "wmoFile": 109483, "wmoId": 3433, "orient": "xy", "floors": [{"name": "Ragefire Chasm"}],
          "stitch": {"painted": 213, "origin": (0.0, 0.0), "phi": 90.0}},
    # 2026-12-23, previews in docs/previews/stitched_<id>.png (orientation checked by eye against the painted map). `painted` = "auto": the first floor of Art.lua,
    # none when the dungeon's painted map is community art (ArtCustom: no world bounds, so nothing carries over and the positions are recorded on the stitched map).
    # A global WMO (the map's WDT MODF) sits at world (0, 0) with its heading; one placed in a terrain map has its ADT position.
    34: {"kind": "wmo", "wmoFile": 108631, "wmoId": 723, "orient": "xy", "floors": [{"name": "The Stockade"}],
         "stitch": {"painted": "auto", "origin": (0.0, 0.0), "phi": 90.0}},
    43: {"kind": "wmo", "wmoFile": 7952328, "wmoId": 21066, "orient": "xy", "floors": [{"name": "Wailing Caverns"}],
         "stitch": {"painted": "auto", "origin": (0.0, 0.0), "phi": 90.0}},
    48: {"kind": "wmo", "wmoFile": 109197, "wmoId": 1204, "orient": "xy", "floors": [{"name": "Blackfathom Deeps"}],
         "stitch": {"painted": "auto", "origin": (0.0, 0.0), "phi": 90.0}},
    70: {"kind": "wmo", "wmoFile": 109782, "wmoId": 1219, "orient": "xy", "floors": [{"name": "Uldaman"}],
         "stitch": {"painted": "auto", "origin": (0.0, 0.0), "phi": 90.0}},
    129: {"kind": "wmo", "wmoFile": 109503, "wmoId": 1356, "orient": "xy", "skipGroups": [10], "floors": [{"name": "Razorfen Downs"}],  # group 10 = the thorn shell
          "stitch": {"painted": "auto", "origin": (2402.28, 1208.32), "phi": 90.0}},
    249: {"kind": "wmo", "wmoFile": 109474, "wmoId": 2333, "orient": "xy", "floors": [{"name": "Onyxia's Lair"}],
          "stitch": {"painted": "auto", "origin": (0.0, 0.0), "phi": 90.0}},
    349: {"kind": "wmo", "wmoFile": 109415, "wmoId": 3233, "orient": "xy", "floors": [{"name": "Maraudon"}],
          "stitch": {"painted": "auto", "origin": (0.0, 0.0), "phi": 90.0}},
    # The Hall of Thanes: it used to be an ArtForever floor with the older layout rule (no turn); this one is the community layout, entrance at the bottom
    # (checked against the BlizzPlanet picture, 2026-12-24). Placed in terrain at world (0, 0), heading 0.
    3065: {"kind": "wmo", "wmoFile": 7732775, "wmoId": 20708, "orient": "xy", "floors": [{"name": "The Hall of Thanes"}],
           "stitch": {"painted": "auto", "origin": (0.0, 0.0), "phi": 90.0}},
    # Shadowfang Keep: placed in terrain at world (-234.1, 2094.5), heading 68.5; three clusters side by side, so one floor (matches a community top view)
    33: {"kind": "wmo", "wmoFile": 109971, "wmoId": 689, "orient": "xy", "floors": [{"name": "Shadowfang Keep"}], "canvasGroups": [39, 72, 73, 74],
         # the courtyard, drawn from the model at 5 px/yard where the game has no minimap picture (groups 38 and 71 are listed but their files are missing, 39 and 72-74 have none): tools/make_ground.py 33 sfk sfk 8
         "pieces": {"grid": [('sfk_0_0', 0, 0), ('sfk_0_1', 1, 0), ('sfk_0_2', 2, 0), ('sfk_0_3', 3, 0), ('sfk_0_4', 4, 0), ('sfk_0_5', 5, 0), ('sfk_0_6', 6, 0), ('sfk_0_7', 7, 0), ('sfk_1_0', 0, 1), ('sfk_1_1', 1, 1), ('sfk_1_2', 2, 1), ('sfk_1_3', 3, 1), ('sfk_1_4', 4, 1), ('sfk_1_5', 5, 1), ('sfk_1_6', 6, 1), ('sfk_1_7', 7, 1), ('sfk_2_0', 0, 2), ('sfk_2_1', 1, 2), ('sfk_2_2', 2, 2), ('sfk_2_3', 3, 2), ('sfk_2_4', 4, 2), ('sfk_2_5', 5, 2), ('sfk_2_6', 6, 2), ('sfk_3_1', 1, 3), ('sfk_3_2', 2, 3), ('sfk_3_3', 3, 3), ('sfk_3_4', 4, 3), ('sfk_3_5', 5, 3)], "tileYd": 32.0, "xmin": -192.724, "ymax": 45.671},
         "stitch": {"painted": "auto", "origin": (-234.1, 2094.5), "phi": 21.5}},
    # Gnomeregan: the sections lie side by side (a community top view of the dungeon, shown to us by the maintainer, is the same picture), so one floor holds all of it
    90: {"kind": "wmo", "wmoFile": 109621, "wmoId": 1249, "orient": "xy", "floors": [{"name": "Gnomeregan"}],
         "stitch": {"painted": "auto", "origin": (0.0, 0.0), "phi": 90.0}},
    # Blackrock Depths: one floor (community top views, shown by the maintainer, are the same picture: the sections lie side by side)
    230: {"kind": "wmo", "wmoFile": 8446058, "wmoId": 21773, "orient": "xy", "zOrder": True, "floors": [{"name": "Blackrock Depths"}],
          "stitch": {"painted": "auto", "origin": (0.0, 0.0), "phi": 90.0}},
    # Alcaz Prison: two levels (heights separate cleanly: -37..-34 below, -29..-24 above); placed in terrain at world (-8795.4, 2816.3), heading 0
    # group 0, the clover room (Blazeroar), belongs to the bottom level (maintainer, 2026-12-26)
    2994: banded({"kind": "wmo", "wmoFile": 7490002, "wmoId": 20008, "orient": "xy", "forceBand": {0: 2}, "stitch": {"painted": "auto", "origin": (-8795.4, 2816.3), "phi": 90.0}},
                 [("Top level", -32.5, 0), ("Bottom level", -40, -32.5)]),
    # 2026-12-25, first versions of the rest, one floor each, to be corrected with the pickers (docs/stitch_picker_<id>.html):
    # Dire Maul (global WMO, heading 180 so turned 90 - 180)
    429: {"kind": "wmo", "wmoFile": 109280, "wmoId": 3634, "orient": "xy", "floors": [{"name": "Dire Maul"}],
          "stitch": {"painted": "auto", "origin": (0.0, 0.0), "phi": -90.0}},
    # Scholomance (the crypt building, placed in terrain at world (141.7, 105.7), heading 1)
    # group 1 = the pillared hall of Jandice Barov (a staircase down; the bottom floor of the painted map) goes to the lower level (maintainer, 2026-12-26)
    289: banded({"kind": "wmo", "wmoFile": 111490, "wmoId": 3293, "orient": "xy", "pad": 50, "forceBand": {1: 2}, "stitch": {"painted": "auto", "origin": (141.7, 105.7), "phi": 89.0}},
                 [("Upper level", -49, 20), ("Lower level", -90, -49)]),  # DungeonNav cuts the crypt at heights -63.5, -46.6, -20 (four levels): two floors, cut at -49
    # Stratholme (the city model, placed in terrain at world (3449.7, -3379.7), heading 0)
    329: {"kind": "wmo", "wmoFile": 7956013, "wmoId": 21107, "orient": "xy", "floors": [{"name": "Stratholme"}],
          "pieces": {"grid": [('strat_0_1', 1, 0), ('strat_0_2', 2, 0), ('strat_0_3', 3, 0), ('strat_0_4', 4, 0), ('strat_1_2', 2, 1), ('strat_1_3', 3, 1), ('strat_1_4', 4, 1), ('strat_2_0', 0, 2), ('strat_2_1', 1, 2), ('strat_2_2', 2, 2), ('strat_2_3', 3, 2), ('strat_2_4', 4, 2), ('strat_2_5', 5, 2), ('strat_2_6', 6, 2), ('strat_3_0', 0, 3), ('strat_3_1', 1, 3), ('strat_3_3', 3, 3), ('strat_3_4', 4, 3), ('strat_3_5', 5, 3), ('strat_3_6', 6, 3), ('strat_4_2', 2, 4), ('strat_4_3', 3, 4), ('strat_4_4', 4, 4), ('strat_4_5', 5, 4), ('strat_5_3', 3, 5), ('strat_5_4', 4, 5), ('strat_5_5', 5, 5), ('strat_6_4', 4, 6), ('strat_6_5', 5, 6)],
                     "tileYd": 128.0, "xmin": -699.763, "ymax": 421.638, "layer": -3},  # the streets only (tools/make_ground.py 329 strat strat 2): the model from above where no minimap tile is
          "stitch": {"painted": "auto", "origin": (3449.7, -3379.7), "phi": 90.0}},
    # Deadmines: the mine part only (building b, 9 copies at one place); the lagoon and ship (a, c) are not placed in the terrain, d is a short bridge piece
    36: {"kind": "wmo", "wmoFile": 108483, "wmoId": 500, "orient": "xy", "floors": [{"name": "The Deadmines"}],
         # the lagoon outside is outdoor terrain (the map's minimap tiles), the mine a model: terrain under it, cut to the part round the mine and the lagoon
         "under": {"wdtFile": 780605, "also": [{"kind": "wmo", "wmoFile": 108538, "wmoId": 814, "orient": "xy", "stitch": {"painted": None, "origin": (-84.6, -957.6), "phi": -214.5}}], "rect": (-1100.0, 650.0, -1150.0, 350.0), "cropYd": (560.0, 200.0, 1500.0, 1100.0)},
         "stitch": {"painted": "auto", "origin": (-156.4, -651.6), "phi": -179.0}},
    # Scarlet Monastery: one building per wing (mapped from the bosses the maintainer placed): 21127 = Graveyard, 21129 = Armory (the Monastery: Herod), 21122 = Cathedral,
    # 21128 = Library. The floor ids keep the order the buildings were first made in (floorN), the list order is Graveyard, Library, Monastery, Cathedral.
    189: {"kind": "wmo", "wmoFile": 7958652, "wmoId": 21127, "orient": "xy", "floorN": 1, "wing": 1, "floors": [{"name": "Graveyard"}], "stitch": {"painted": None, "origin": (0.0, 0.0), "phi": 90.0},
          "extra": [{"kind": "wmo", "wmoFile": 7958653, "wmoId": 21128, "orient": "xy", "floorN": 4, "wing": 2, "floors": [{"name": "Library"}], "stitch": {"painted": None, "origin": (0.0, 0.0), "phi": 90.0}},
                    {"kind": "wmo", "wmoFile": 7958654, "wmoId": 21129, "orient": "xy", "floorN": 2, "wing": 3, "floors": [{"name": "Monastery"}], "stitch": {"painted": None, "origin": (0.0, 0.0), "phi": 90.0}},
                    {"kind": "wmo", "wmoFile": 7958650, "wmoId": 21122, "orient": "xy", "floorN": 3, "wing": 4, "floors": [{"name": "Cathedral"}], "stitch": {"painted": None, "origin": (0.0, 0.0), "phi": 90.0}}]},
    # Sunken Temple: four floors from the heights of the rooms (docs/previews/st_bands.png; the scattered pieces between are the ramps down to the pit).
    109: banded({"kind": "wmo", "wmoFile": 5742583, "wmoId": 16451, "orient": "xy", "stitch": {"painted": "auto", "origin": (0.0, 0.0), "phi": 90.0}},
                [("Top ring", -52, -39), ("Central hub", -58, -52), ("The sanctums", -78, -58), ("The pit", -170, -78)]),
}

# Dungeons whose floors are still to be picked (tools/stitch_picker.py): the building and its placement are known, nothing is written to the data until floors are
# picked (data/manual/stitched_floors.csv) and the entry moves to STITCHED.
PENDING = {
    # Blackrock Spire, parked while the maintainer works on the Lower / Upper floors (docs/stitch_picker_229.html, `--bands`): not shipped. Move it back to STITCHED when the floors are picked.
    229: {"kind": "wmo", "wmoFile": 7952332, "wmoId": 21069, "orient": "xy", "floors": [{"name": "Blackrock Spire"}],
          "stitch": {"painted": "auto", "origin": (0.0, 0.0), "phi": 90.0}},
    # Dalaran's sewers: the city model (WMO 18950, 93 groups) holds many pieces (sewers, Krasus' Landing, the Violet Hold ...) piled up; heights alone mix them, so the
    # sewers are to be picked by hand (docs/stitch_picker_2959.html). Placed in terrain at world (275.1, 303.2), heading 75.
    2959: {"kind": "wmo", "wmoFile": 7116370, "wmoId": 18950, "orient": "xy", "floors": [{"name": "The Underbelly"}],
           "stitch": {"painted": None, "origin": (275.1, 303.2), "phi": 15.0}},
}

def painted_floor(inst):
    """The painted floor a stitched map is made from (its UiMapAssignment bounds carry positions over), None where the painted map is community art."""
    custom = open(os.path.join(ROOT, "addon/DungeonCrawlerForever/Data/ArtCustom.lua"), encoding="utf-8").read()
    if re.search(r"^  \[%d\] = \{" % inst, custom, re.M): return None
    art = open(os.path.join(ROOT, "addon/DungeonCrawlerForever/Data/Art.lua"), encoding="utf-8").read()
    m = re.search(r"^  \[%d\] = \{[^\n]*\n\s+\{ uiMapID = (\d+)[^\n]*bounds" % inst, art, re.M)
    return int(m.group(1)) if m else None
ADT_YD = 533.33333
PATHS = "Interface\\AddOns\\DungeonCrawlerForever\\Art\\"

def chunks(b):
    i = 0
    while i + 8 <= len(b):
        tag = b[i:i + 4][::-1].decode("latin1")
        n = struct.unpack("<I", b[i + 4:i + 8])[0]
        yield tag, b[i + 8:i + 8 + n]
        i += 8 + n

def download(fid, ext="wmo"):
    os.makedirs(CACHE, exist_ok=True)
    p = os.path.join(CACHE, f"{fid}.{ext}")
    if not os.path.exists(p) or os.path.getsize(p) == 0:  # (a failed download used to leave an empty file that then counted as cached)
        req = urllib.request.Request(f"https://wago.tools/api/casc/{fid}?download&version={BUILD}", headers={"User-Agent": "dungeon-map-tools/0.1"})
        for attempt in range(8):  # the server answers 429 after bursts: wait and ask again
            try:
                with urllib.request.urlopen(req, timeout=180) as r:
                    data = r.read()
                break
            except urllib.error.HTTPError as e:
                if e.code != 429 or attempt == 7: raise
                time.sleep(5 + 5 * attempt)
        if not data:  # the file is listed but the server has nothing for it
            return b""
        tmp = p + ".part"
        with open(tmp, "wb") as f:
            f.write(data)
        os.replace(tmp, p)
    return open(p, "rb").read()

def layout(src):
    c = dict(chunks(download(src["wmoFile"])))
    n = struct.unpack("<I", c["MOHD"][4:8])[0]
    wid = struct.unpack("<I", c["MOHD"][32:36])[0]
    assert wid == src["wmoId"], f"WMOID mismatch {wid} != {src['wmoId']}"
    G = {}
    for i in range(n):
        _fl, x0, y0, z0, x1, y1, z1, _no = struct.unpack("<I6fi", c["MOGI"][i * 32:i * 32 + 32])
        G[i] = (x0, y0, z0, x1, y1, z1)
    rows = [r for r in csv.DictReader(open(os.path.join(ROOT, "data/raw", BUILD, "WMOMinimapTexture.csv"), encoding="utf-8")) if r["WMOID"] == str(wid) and int(r["GroupNum"]) in G and int(r["GroupNum"]) not in src.get("skipGroups", ())]
    all_rows = rows  # the picture of every floor of a dungeon has the size and origin of the whole: switching floors keeps the map where it is
    sel = src.get("floorSel")
    if sel:  # one floor picked piece by piece (data/manual/stitched_floors.csv, made with tools/stitch_picker.py): its groups, its tiles, minus the tiles taken out
        rows = [r for r in rows if (int(r["GroupNum"]) in sel["groups"] or int(r["FileDataID"]) in sel["tiles"]) and int(r["FileDataID"]) not in sel["notiles"]]
    elif src.get("zRange"):  # one floor of a stacked dungeon: the groups whose middle height is in the band
        lo, hi = src["zRange"]
        force = src.get("forceBand", {})  # { group: band number (1 = the first band) }: groups whose height says one floor and the maintainer another
        def in_band(g):
            if g in force: return force[g] == src.get("bandNo")
            return lo <= (G[g][2] + G[g][5]) / 2 < hi
        rows = [r for r in rows if in_band(int(r["GroupNum"]))]
    xmax = max(g[3] for g in G.values())
    ymax = max(g[4] for g in G.values())
    nblocks = collections.defaultdict(int)
    for r in rows:
        nblocks[int(r["GroupNum"])] = max(nblocks[int(r["GroupNum"])], int(r["BlockY"]) + 1)
    shifts = src.get("shifts", {})  # { group: (dx, dy) } rooms moved in the picker (picked_shifts)
    if src.get("orient") == "xy":
        xmin = min(g[0] for g in G.values())
        ymax_ = max(g[4] for g in G.values())
        tiles = []
        # draw order: by group number, or (zOrder) from the lowest group up, so what lies higher (a bridge over lava) is drawn on top
        key = (lambda r: ((G[int(r["GroupNum"])][2] + G[int(r["GroupNum"])][5]) / 2, int(r["GroupNum"]), int(r["BlockX"]), int(r["BlockY"]))) if src.get("zOrder") else (lambda r: (int(r["GroupNum"]), int(r["BlockX"]), int(r["BlockY"])))
        for r in sorted(rows, key=key):
            g = int(r["GroupNum"])
            x0, y0, z0, x1, y1, z1 = G[g]
            blp = download(int(r["FileDataID"]), "blp")
            if blp[:4] != b"BLP2":  # a tile the game lists but the file server has no picture for: left out
                print(f"  tile {r['FileDataID']} (group {g}) has no picture: skipped")
                continue
            pw, ph = struct.unpack("<II", blp[12:20])
            # the painted part of a tile sits in its bottom-left corner (measured: it is exactly the group box at 2 px per yard, with the empty
            # padding above and to the right), so the tile's bottom-left is the group box's (min x, min y) corner
            sx, sy = shifts.get(g, (0.0, 0.0))  # a room moved in the picker
            px = (x0 - xmin) + int(r["BlockX"]) * TILE_YD + sx
            py = (ymax_ - y0) - int(r["BlockY"]) * TILE_YD - ph / 2.0 + sy
            tiles.append((int(r["FileDataID"]), px, py, g, (z0 + z1) / 2, pw / 2.0, ph / 2.0))
        # pictures made from the models (tools/render_top.py) for parts the game has no minimap tile for: `pieces` = { files, tileYd, xmin, ymax, cols }, model-frame
        # position of the picture's top-left corner; drawn first (under the tiles). The file names are Art/<name>.blp (not numbered like the community maps).
        pc = src.get("pieces")
        if pc:
            lead = []
            cells = pc["grid"] if "grid" in pc else [(name, k % pc["cols"], k // pc["cols"]) for k, name in enumerate(pc["files"])]
            for name, col, row in cells:
                lead.append((PATHS + name, (pc["xmin"] - xmin) + col * pc["tileYd"], (ymax_ - pc["ymax"]) + row * pc["tileYd"], -1, 0.0, pc["tileYd"], pc["tileYd"]) + ((0.0, pc["layer"]) if "layer" in pc else ()))
            tiles = lead + tiles
        # the floor is the painted part (the group boxes); the tiles' empty padding may stick out of it, the art frame crops it
        if src.get("wingSels"):  # the canvas of a wing: the rooms of all its floors
            all_rows = [r for r in all_rows if any((int(r["GroupNum"]) in s_["groups"] or int(r["FileDataID"]) in s_["tiles"]) and int(r["FileDataID"]) not in s_["notiles"] for s_ in src["wingSels"])]
        used = sorted({int(r["GroupNum"]) for r in all_rows} | set(src.get("canvasGroups", ())))
        pad = src.get("pad", 4)  # a small margin, so the edges of the painted part are not cut
        def sh(g): return shifts.get(g, (0.0, 0.0))
        left = min(G[g][0] - xmin + sh(g)[0] for g in used) - pad
        top = min(ymax_ - G[g][4] + sh(g)[1] for g in used) - pad
        src["_canvas"] = (max(G[g][3] - xmin + sh(g)[0] for g in used) - left + pad, max(ymax_ - G[g][1] + sh(g)[1] for g in used) - top + pad)
        src["_origin"] = (-(xmin + left), ymax_ - top)  # picture position (yards from its top-left) of the WMO's local (0, 0): X = lx - (xmin + left), Y = (ymax - top) - ly
        if src.get("footprint"):  # a dark plate under the tiles: the box of every group that has a tile (the other addons draw a "footprint" under the building the same way)
            plates = []
            for g in sorted({int(r["GroupNum"]) for r in rows}):
                x0_, y0_, z0_, x1_, y1_, z1_ = G[g]
                plates.append(("@dark", (x0_ - xmin) + shifts.get(g, (0, 0))[0], (ymax_ - y1_) + shifts.get(g, (0, 0))[1], g, 0.0, x1_ - x0_, y1_ - y0_))
            tiles = plates + tiles
        rc = src.get("recolor")
        def use(fid):  # the recoloured copy of a tile, when tools/make_water_tiles.py made one
            return (PATHS + f"{rc}_{fid}") if rc and os.path.exists(os.path.join(ROOT, "addon/DungeonCrawlerForever/Art", f"{rc}_{fid}.blp")) else fid
        return [(use(t[0]), t[1] - left, t[2] - top) + t[3:] for t in tiles]
    tiles = []
    for r in sorted(rows, key=lambda r: (int(r["GroupNum"]), int(r["BlockX"]), int(r["BlockY"]))):
        g = int(r["GroupNum"])
        x0, y0, z0, x1, y1, z1 = G[g]
        px = (ymax - y1) + int(r["BlockX"]) * TILE_YD
        py = (xmax - x1) + (nblocks[g] - 1 - int(r["BlockY"])) * TILE_YD
        tiles.append((int(r["FileDataID"]), px, py, g, (z0 + z1) / 2))
    return tiles

def terrain_layout(src):
    """Outdoor minimap tiles: MAIN flags say which ADTs exist, MAID (8 uint32 per tile) holds the minimap FileDataID as value 8."""
    c = dict(chunks(download(src["wdtFile"], "wdt")))
    main, maid = c["MAIN"], c["MAID"]
    found = []
    for i in range(4096):
        if struct.unpack("<I", main[i * 8:i * 8 + 4])[0] & 1:
            v = struct.unpack("<8I", maid[i * 32:i * 32 + 32])
            if v[7]:
                found.append((i % 64, i // 64, v[7]))
    xs, ys = [t[0] for t in found], [t[1] for t in found]
    cx, cy = (min(xs) + max(xs)) // 2, (min(ys) + max(ys)) // 2
    skip = set(src.get("skip", ()))
    found = [t for t in found if t[2] not in skip]
    k, box = src.get("crop"), src.get("box")
    if box:
        keep = [t for t in found if cx + box[0] <= t[0] <= cx + box[1] and cy + box[2] <= t[1] <= cy + box[3]]
    else:
        keep = [t for t in found if k is None or (abs(t[0] - cx) <= k and abs(t[1] - cy) <= k)]
    x0, y0 = min(t[0] for t in keep), min(t[1] for t in keep)
    out = [(fid, (x - x0) * ADT_YD, (y - y0) * ADT_YD, ADT_YD) for x, y, fid in sorted(keep, key=lambda t: (t[1], t[0]))]
    cr = src.get("cropYd")  # (x0, y0, x1, y1) yards from the top-left of the kept tiles: the map is only that part (tiles outside it are not drawn)
    if cr:
        out = [(fid, x - cr[0], y - cr[1], tw) for fid, x, y, tw in out if x + tw > cr[0] and x < cr[2] and y + tw > cr[1] and y < cr[3]]
        src["_canvas"] = (cr[2] - cr[0], cr[3] - cr[1])
    return out

def rotate_floor(tiles, w, h, origin, phi_deg, pad=4.0, by_canvas=False):
    """Turn a stitched picture clockwise by phi (so it is north-up like the painted map). Tiles keep their size and are drawn rotated about their own centre
    in game (Texture:SetRotation), so only their centres move: returns the tiles with the new top-left, the new canvas size and the new picture position of `origin`."""
    phi = math.radians(phi_deg)
    c, s = math.cos(phi), math.sin(phi)
    cx, cy = w / 2.0, h / 2.0
    def rot(x, y):  # clockwise in a y-down picture
        dx, dy = x - cx, y - cy
        return cx + c * dx - s * dy, cy + s * dx + c * dy
    placed = []
    xs, ys = [], []
    for t in tiles:
        tw, th = t[5], t[6]
        rx, ry = rot(t[1] + tw / 2.0, t[2] + th / 2.0)
        placed.append((t, rx, ry))
        for ex, ey in ((-tw / 2, -th / 2), (tw / 2, -th / 2), (tw / 2, th / 2), (-tw / 2, th / 2)):
            xs.append(rx + c * ex - s * ey)
            ys.append(ry + s * ex + c * ey)
    if by_canvas:  # the floors of one dungeon share one canvas: the turned rectangle of the whole, not the extent of this floor's tiles
        xs, ys = [], []
        for ex, ey in ((0, 0), (w, 0), (w, h), (0, h)):
            qx, qy = rot(ex, ey)
            xs.append(qx); ys.append(qy)
    sx, sy = pad - min(xs), pad - min(ys)
    out = [(t[0], rx - t[5] / 2.0 + sx, ry - t[6] / 2.0 + sy) + t[3:] for t, rx, ry in placed]
    ox, oy = rot(*origin)
    return out, max(xs) - min(xs) + 2 * pad, max(ys) - min(ys) + 2 * pad, (ox + sx, oy + sy)

def add_under(tiles, w, h, origin, st, under):
    """Outdoor terrain tiles of the map under a building picture (Deadmines: the lagoon is terrain, the mine is a model). The tiles are put into the model's own frame
    (the picture is turned afterwards, every tile about its own centre), from the building's world placement st["origin"] and turn st["phi"]. Returns tiles, w, h, origin."""
    c = dict(chunks(download(under["wdtFile"], "wdt")))
    found = []
    for i in range(4096):
        if struct.unpack("<I", c["MAIN"][i * 8:i * 8 + 4])[0] & 1:
            v = struct.unpack("<8I", c["MAID"][i * 32:i * 32 + 32])
            if v[7]: found.append((i % 64, i // 64, v[7]))
    ox, oy = st["origin"]
    ph = math.radians(st["phi"])
    cs, sn = math.cos(ph), math.sin(ph)
    wx0, wx1, wy0, wy1 = under["rect"]  # world x (north-south) and y (east-west) range wanted
    lead = []
    for tx, ty, fid in found:
        wy_top, wx_top = 17066.66667 - tx * ADT_YD, 17066.66667 - ty * ADT_YD  # the tile's north-west corner in the world
        if wx_top < wx0 or wx_top - ADT_YD > wx1 or wy_top < wy0 or wy_top - ADT_YD > wy1: continue
        cwx, cwy = wx_top - ADT_YD / 2, wy_top - ADT_YD / 2
        nx, ny = -(cwy - oy), -(cwx - ox)               # north-up picture offset from the placement (right, down)
        lx, ly = cs * nx + sn * ny, -sn * nx + cs * ny   # ... in the model's own frame (the turn undone)
        lead.append((fid, origin[0] + lx - ADT_YD / 2, origin[1] + ly - ADT_YD / 2, -1, 0.0, ADT_YD, ADT_YD, -st["phi"], -3))  # (its own turn cancels the floor's: the terrain pictures are north-up already)
    # more buildings of the same dungeon, each at its own world placement and heading (Deadmines: the mine and the piece at the lagoon)
    more = []
    for al in under.get("also", ()):
        sub = dict(al)
        tl = layout(sub)
        o2 = sub["_origin"]
        p2 = math.radians(al["stitch"]["phi"]); c2, s2 = math.cos(p2), math.sin(p2)
        for t in tl:
            px, py, pw, ph = t[1], t[2], t[5], t[6]
            dx, dy = px + pw / 2 - o2[0], py + ph / 2 - o2[1]           # centre of the tile from its building's origin, in that building's own picture frame
            nx, ny = c2 * dx - s2 * dy, s2 * dx + c2 * dy              # turned north-up
            ax, ay = al["stitch"]["origin"]
            nx, ny = nx - (ay - oy), ny - (ax - ox)                    # plus where its origin lies from this building's origin (right = -y, down = -x)
            lx, ly = cs * nx + sn * ny, -sn * nx + cs * ny             # ... into this building's frame, the turn undone
            more.append((t[0], origin[0] + lx - pw / 2, origin[1] + ly - ph / 2, -1, 0.0, pw, ph, al["stitch"]["phi"] - st["phi"], -1))
    allt = lead + more + list(tiles)
    mx, my = min(t[1] for t in allt), min(t[2] for t in allt)
    allt = [(t[0], t[1] - mx, t[2] - my) + t[3:] for t in allt]
    return allt, max(t[1] + t[5] for t in allt), max(t[2] + t[6] for t in allt), (origin[0] - mx, origin[1] - my)

def crop_world(tiles, w, h, origin, st, rect):
    """After the turn the picture is north-up: keep the part that is the world rectangle `rect` = (x0, x1, y0, y1) (x north-south, y east-west) and the tiles that touch it."""
    ox, oy = st["origin"]
    wx0, wx1, wy0, wy1 = rect
    X0, X1 = origin[0] - (wy1 - oy), origin[0] - (wy0 - oy)   # right = -world y
    Y0, Y1 = origin[1] - (wx1 - ox), origin[1] - (wx0 - ox)   # down = -world x
    keep = [(t[0], t[1] - X0, t[2] - Y0) + t[3:] for t in tiles if t[1] + t[5] > X0 and t[1] < X1 and t[2] + t[6] > Y0 and t[2] < Y1]
    return keep, X1 - X0, Y1 - Y0, (origin[0] - X0, origin[1] - Y0)

# (none now: Blackmaw Hold and the Shaper's Terrace were parked for a moment on 2026-12-27; their terrain tile maps are the in-game style of the dungeon again.)
PARKED = {2974}  # Blackmaw Hold: its terrain tile map is off until the maintainer has redone the dungeon's markers (2026-12-27); the in-game style is not offered

def emit(table, header):
    out = list(header)
    picked = picked_floors()
    shifts = picked_shifts() if table is STITCHED else {}
    for inst, src in table.items():
        if table is SOURCES and inst in PARKED: continue
        if inst in shifts: src = dict(src, shifts=shifts[inst], extra=[dict(e, shifts=shifts[inst]) for e in src.get("extra", [])])
        if table is not STITCHED and inst in picked:  # a source whose extra floor is picked by hand (Dalaran's sewers)
            src = dict(src, extra=[dict(e, floorSel=picked[inst][0]) if e.get("pickFrom") else e for e in src.get("extra", [])])
        if table is STITCHED and inst in picked:  # the floors were picked piece by piece: they replace the height bands
            base = dict(src); base.pop("extra", None); base.pop("zRange", None)
            fl = picked[inst]
            src = dict(base, floorSel=fl[0], floors=[{"name": fl[0]["name"]}])
            if fl[0].get("wing"): src["wing"] = fl[0]["wing"]
            nopieces = {k: v for k, v in base.items() if k != "pieces"}  # the ground drawn from the model belongs to the first floor only
            src["extra"] = [dict(nopieces, floorSel=f, floors=[{"name": f["name"]}], **({"wing": f["wing"]} if f.get("wing") else {})) for f in fl[1:]]
            if any(f.get("wing") for f in fl):  # a wing's floors share one picture, cropped to that wing (the wing switch shows only its floors)
                for e in [src] + src["extra"]:
                    e["wingSels"] = [f for f in fl if f.get("wing") == e.get("wing")]
        order = (list(src.get("extra", [])) + [dict(src, extra=[])]) if src.get("extraFirst") else ([src] + src.get("extra", []))  # (extraFirst: the extra floors are listed before the first one)
        for n, fsrc in enumerate(order, 1):
            terrain = fsrc.get("kind") == "terrain"
            tiles = terrain_layout(fsrc) if terrain else layout(fsrc)
            sized = (not terrain) and fsrc.get("orient") == "xy"  # tiles with their own width and height (t[5], t[6])
            tw = lambda t: t[3] if terrain else (t[5] if sized else TILE_YD)
            th = lambda t: t[3] if terrain else (t[6] if sized else TILE_YD)
            w = max(t[1] + tw(t) for t in tiles)
            h = max(t[2] + th(t) for t in tiles)
            if "_canvas" in fsrc: w, h = fsrc["_canvas"]
            name = fsrc["floors"][0]["name"]
            if fsrc.get("under") and sized:
                tiles, w, h, fsrc["_origin"] = add_under(tiles, w, h, fsrc["_origin"], fsrc["stitch"], fsrc["under"])
            if fsrc.get("stitch") and sized:  # a stitched map is turned to the painted map's orientation (D-108): tiles carry the rotation, the picture is north-up
                tiles, w, h, fsrc["_origin"] = rotate_floor(tiles, w, h, fsrc["_origin"], fsrc["stitch"]["phi"], by_canvas=bool(fsrc.get("zRange") or fsrc.get("floorSel")))
                if fsrc.get("under"):
                    tiles, w, h, fsrc["_origin"] = crop_world(tiles, w, h, fsrc["_origin"], fsrc["stitch"], fsrc["under"]["rect"])
                    cy = fsrc["under"].get("cropYd")  # a second cut in yards of the picture that is left
                    if cy:
                        tiles = [(t[0], t[1] - cy[0], t[2] - cy[1]) + t[3:] for t in tiles if t[1] + t[5] > cy[0] and t[1] < cy[2] and t[2] + t[6] > cy[1] and t[2] < cy[3]]
                        fsrc["_origin"] = (fsrc["_origin"][0] - cy[0], fsrc["_origin"][1] - cy[1])
                        w, h = cy[2] - cy[0], cy[3] - cy[1]
            for ov in fsrc.get("overlay", ()):  # pictures made from models (tools/render_top.py), placed on the finished north-up picture (x, y = centre in yards), drawn over the tiles
                for k, nm in enumerate(ov["files"]):
                    hh = ov["tile"]
                    tiles.append((PATHS + nm, ov["x"] - ov["tile"] / 2, ov["y"] - len(ov["files"]) * hh / 2 + k * hh, -1, 0.0, ov["tile"], hh, -fsrc["stitch"]["phi"]))
            fnum = fsrc.get("floorN", n)
            if n == 1:
                out.append(f'  [{inst}] = {{ -- {name}')
            def one(t):
                if terrain: return "{%d,%.1f,%.1f,%.1f}" % (t[0], t[1], t[2], t[3])
                if isinstance(t[0], str) and len(t) > 7: return '{"%s",%.1f,%.1f,%.1f,%.1f,%.1f}' % (t[0].replace("\\", "\\\\"), t[1], t[2], t[5], t[6], t[7])
                if isinstance(t[0], str): return '{"%s",%.1f,%.1f,%.1f,%.1f}' % (t[0].replace("\\", "\\\\"), t[1], t[2], t[5], t[6])
                if sized and len(t) > 8: return "{%d,%.1f,%.1f,%.1f,%.1f,%.1f,%d}" % (t[0], t[1], t[2], t[5], t[6], t[7], t[8])  # (a seventh number: its draw sublevel)
                if sized and len(t) > 7: return "{%d,%.1f,%.1f,%.1f,%.1f,%.1f}" % (t[0], t[1], t[2], t[5], t[6], t[7])  # (a sixth number: this tile's own extra turn)
                if sized: return "{%d,%.1f,%.1f,%.1f,%.1f}" % (t[0], t[1], t[2], t[5], t[6])
                return "{%d,%.1f,%.1f}" % (t[0], t[1], t[2])
            body = ",".join(one(t) for t in tiles)
            extra = ""
            if fsrc.get("stitch") and fsrc["stitch"]["painted"] == "auto":
                fsrc["stitch"] = dict(fsrc["stitch"], painted=painted_floor(inst))
            if fsrc.get("stitch") and fsrc["stitch"]["painted"] is None:  # community art underneath: turned and drawn, nothing carried over
                # (`world` = where the building stands, for the tools that carry the game's own floors over by world position: tools/derive_quest_markers.py; the addon ignores it)
                extra = ", stitched = true, rot = %.1f, world = { ox = %.2f, oy = %.2f, x0 = %.1f, y0 = %.1f }" % (fsrc["stitch"]["phi"], fsrc["stitch"]["origin"][0], fsrc["stitch"]["origin"][1], fsrc["_origin"][0], fsrc["_origin"][1])
            elif fsrc.get("stitch"):
                st = fsrc["stitch"]
                # the picture is already turned (rot degrees clockwise, drawn by SetRotation on every tile), so phi in `from` is 0
                extra = ", stitched = true, stitchOf = %d, rot = %.1f, from = { ox = %.2f, oy = %.2f, phi = 0, x0 = %.1f, y0 = %.1f }" % (
                    st["painted"], st["phi"], st["origin"][0], st["origin"][1], fsrc["_origin"][0], fsrc["_origin"][1])
            if fsrc.get("wing"): extra += f", wing = {fsrc['wing']}"  # (the floor belongs to a wing: the wing switch shows just this floor)
            out.append(f'    {{ uiMapID = {900000 + inst * 10 + fnum}, name = "{name}", yards = true, w = {w:.1f}, h = {h:.1f}{extra}, tiles = {{{body}}} }},')
            print(f"{inst} floor {n}: {len(tiles)} tiles, canvas {w}x{h} yards")
        out.append("  },")
    out.append("}")
    return out

def main():
    out = emit(SOURCES, ["-- GENERATED by tools/gen_forever_art.py from WMO minimap tiles. Do not edit.",
           "-- [instanceMapID] = floors = { uiMapID (synthetic), name, yards=true, w, h (yards), tiles = { {FileDataID, x, y}, ... } }",
           "-- x/y are yards from the top-left of the floor; a tile is 128 yd square unless it has a 4th value (its size in yards; outdoor ADT tiles = 533.33), or a 4th and 5th (width and height in yards).",
           "local _, ns = ...", "ns.ArtForever = {"])
    path = os.path.join(ROOT, "addon/DungeonCrawlerForever/Data/ArtForever.lua")
    open(path, "w").write("\n".join(out) + "\n")
    print("wrote", path)
    out = emit(STITCHED, ["-- GENERATED by tools/gen_forever_art.py from WMO minimap tiles. Do not edit.",
           "-- Second map style (D-108): stitched maps of dungeons that also have a painted map. Same shape as ArtForever.lua, plus `stitchOf` (the painted floor's",
           "-- uiMapID), `rot` (degrees clockwise the tiles are turned, north-up like the painted map) and `from` (origin = the WMO placement in world x, y; x0, y0 = where",
           "-- the WMO's local (0, 0) is on the turned picture, yards).",
           "local _, ns = ...", "ns.ArtStitched = {"])
    # boss positions recorded on the stitched floors (data/manual/bosses_stitched.csv: instanceMapID,uiMapID,name,x,y)
    out.append("ns.BossesStitched = {")
    bp = os.path.join(ROOT, "data/manual/bosses_stitched.csv")
    rows = list(csv.DictReader(open(bp, encoding="utf-8"))) if os.path.exists(bp) else []
    byinst = collections.defaultdict(list)
    for r in rows:
        byinst[int(r["instanceMapID"])].append(r)
    for inst in sorted(byinst):
        out.append(f"  [{inst}] = {{")
        for r in sorted(byinst[inst], key=lambda r: r["name"]):
            out.append('    [%s] = { floor = %d, x = %.4f, y = %.4f },' % ('"%s"' % r["name"].replace('"', '\\"'), int(r["uiMapID"]), float(r["x"]), float(r["y"])))
        out.append("  },")
    out.append("}")
    path = os.path.join(ROOT, "addon/DungeonCrawlerForever/Data/ArtStitched.lua")
    open(path, "w").write("\n".join(out) + "\n")
    print("wrote", path)

if __name__ == "__main__":
    main()
