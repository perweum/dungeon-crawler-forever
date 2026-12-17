# Local model viewer (dev tool - NOT shipped)

Looks at the game's own world models (WMO) from the client files, with a free camera, so floor pictures can be taken from the right place.
Nothing in this folder goes into the addon package (`tools/package.py` only zips `addon/DungeonCrawlerForever`), and the extracted models and textures
are Blizzard assets: `tools/viewer/models/` and `tools/viewer/lib/` are git-ignored.

## Use
```
python3 tools/viewer/serve.py          # opens http://127.0.0.1:8765/ (this machine only); first run downloads three.js (MIT) into lib/
tools/.venv/bin/python tools/viewer/extract_wmo.py <name> <rootFileDataID> [--groups 0,1,3,4] [--label "Text"]
```
Already extracted here (re-run to refresh): `barrow_deeps` (7556031), `hyjal_undergrove` (7377922, groups 0,1,3,4), `hyjal_rootspire` (7385605, groups 0,2).
`https://wago.tools/api/casc/<id>` is the source (cached in `tools/cache/`), the same as the other tools.

## Camera (never stopped by geometry; faces show from both sides)
- **Drag** rotate, **right-drag / Shift-drag** pan, **wheel** zoom towards the cursor and on through walls, **double-click** orbit around that point
- **W A S D** fly, **Q E** down / up, **Shift** faster
- **R / Home / "Reset view"** back to the default view of everything that is visible, **T** top view (orthographic), **P** projection, **F** frame what is visible

## Pictures
"Save PNG" writes exactly what the dashed frame shows, at the chosen size, with a transparent background if ticked, plus a `.json` with the camera and
(for an exact top view) the model coordinates of the picture's edges, so pixels can be turned into model x / y. Turn parts off in the list first (for the
Undergrove: the plateau-level group `ritual` is not even extracted). Cut the picture into floor tiles with `tools/jpg2blp.py` as usual.

## Roofs and levels
- **Faces: front only** (panel, under Look): roofs and ceilings face downward, so from above they disappear and you see into the rooms. Both sides is the default.
- **Cut by height (z)**: "Hide above" and "Hide below" sliders slice out one level (Barrow Deeps: the arena and brick halls lie below z -12, the caves above 0). "No cut" resets them. The saved .json records the cut.
- URL: `?faces=front&zmax=-20&zmin=-80`.

## Look
"Flat" is the default: the baked vertex light of these models is almost black. Frames: x right, y up on screen in a top view with yaw 0 (the model's own frame).
Deep links for scripting: `?model=<name>&groups=0,1,3&view=top&vcol=0|1|2&bright=1.2&bg=black`.
