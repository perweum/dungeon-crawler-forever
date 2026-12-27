#!/usr/bin/env python3
"""A picker page for the floors of a stitched map: which pieces (WMO groups, or single minimap tiles) make up each floor.

    /tmp/scan/v/bin/python tools/stitch_picker.py <instanceMapID>            (needs Pillow)

Writes docs/stitch_picker_<inst>.html (open it in a browser; it is self-contained, local, never shipped): the whole dungeon as one north-up picture, every tile
clickable. Make floors (name, colour), pick one, click a piece to add it to / take it out of that floor ("Group" takes the whole room, "Tile" one tile of it; a
tile can belong to several floors). "Only this floor" shows what the floor will look like; the height sliders peel the stack apart; the table lists the groups with
their heights. "Copy CSV" gives the rows for data/manual/stitched_floors.csv (instanceMapID,order,floor,kind,id; kind = group | tile | notile), which
tools/gen_forever_art.py then uses for the dungeon instead of its height bands. The page keeps your work in the browser while you go on.
"""
import base64, csv, io, json, os, struct, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_forever_art as G
from PIL import Image

WATER = (46, 112, 138)
def water(im, mode="water"):
    """Water in the game's minimap tiles is plain white (the client tints it by the liquid type when it draws the minimap): painted in a water colour, so it is
    recognised as water. Only a tile with a big white area is touched."""
    import numpy as np
    a = np.asarray(im).copy()
    white = (a[..., :3] > 235).all(-1) & (a[..., 3] > 200)
    if white.mean() > 0.05:
        if mode == "water": a[white, :3] = WATER
        else: a[white, 3] = 0  # no water: the white is empty ground, left transparent
    return Image.fromarray(a)

def png(fid, mode="water"):
    im = Image.open(io.BytesIO(G.download(fid, "blp"))).convert("RGBA")
    im = water(im, mode)
    out = io.BytesIO(); im.save(out, "PNG", optimize=True)
    return "data:image/png;base64," + base64.b64encode(out.getvalue()).decode()

def current_floors(inst, src, G_):
    """The floors as they are now: from data/manual/stitched_floors.csv, else the height bands of the entry."""
    path = os.path.join(G.ROOT, "data/manual/stitched_floors.csv")
    floors = {}
    if os.path.exists(path):
        for r in csv.DictReader(open(path, encoding="utf-8")):
            if r["instanceMapID"] != str(inst): continue
            if r["kind"] == "wing":
                floors.setdefault(int(r["order"]), {"name": r["floor"], "groups": [], "tiles": [], "notiles": []})["wing"] = int(r["id"])
                continue
            if r["kind"] not in ("group", "tile", "notile"): continue  # water / section / shift rows are not floors
            f = floors.setdefault(int(r["order"]), {"name": r["floor"], "groups": [], "tiles": [], "notiles": []})
            f[{"group": "groups", "tile": "tiles", "notile": "notiles"}[r["kind"]]].append(int(r["id"]))
    if floors: return [floors[k] for k in sorted(floors)]
    if inst == 2959:
        return [{"name": "The Underbelly", "groups": [], "tiles": [], "notiles": []}]
    if inst == 33:  # Shadowfang Keep: the sections of the community overview (ground level with the entrance, then three levels climbing); empty, to be picked
        return [{"name": n, "groups": [], "tiles": [], "notiles": []} for n in ("Courtyard and ground floor", "Lower level", "Middle level", "Upper level")]
    if inst == 109:  # the floors of the community overview of the temple (Shandris, 2007): entrance, second, fourth, fifth and bottom floor; the bands are a start
        b = [[g for g, bx in G_.items() if lo <= (bx[2] + bx[5]) / 2 < hi] for lo, hi in ((-52, -39), (-58, -52), (-78, -58), (-170, -78))]
        return [{"name": "Entrance floor", "groups": [], "tiles": [], "notiles": []}, {"name": "Second floor", "groups": b[0], "tiles": [], "notiles": []},
                {"name": "Fourth floor", "groups": b[1] + b[2], "tiles": [], "notiles": []}, {"name": "Fifth floor", "groups": [], "tiles": [], "notiles": []},
                {"name": "Bottom floor", "groups": b[3], "tiles": [], "notiles": []}]
    if inst == 429:  # Dire Maul: the floors of the painted map, in the three wings of wings.csv (east 1, west 2, north 3); empty, to be picked
        return [{"name": n, "wing": w, "groups": [], "tiles": [], "notiles": []} for n, w in (
            ("Warpwood Quarter", 1), ("Shrine of Eldretharr", 1), ("Capital Gardens", 2), ("Court of the Highborne", 2), ("Prison of Immol'Thar", 2), ("Gordok Commons", 3))]
    if inst == 229:  # Blackrock Spire: wing 1 = Lower, wing 2 = Upper (wings.csv); one empty floor each to start from, add more with + floor
        return [{"name": "Lower Blackrock Spire", "wing": 1, "groups": [], "tiles": [], "notiles": []},
                {"name": "Upper Blackrock Spire", "wing": 2, "groups": [], "tiles": [], "notiles": []}]
    out = []
    bands = [(src.get("zRange"), src["floors"][0]["name"])] + [(e.get("zRange"), e["floors"][0]["name"]) for e in src.get("extra", [])]
    for z, name in bands:
        gs = [g for g, b in G_.items() if z is None or z[0] <= (b[2] + b[5]) / 2 < z[1]]
        out.append({"name": name, "groups": gs, "tiles": [], "notiles": []})
    return out

def wing_names(inst):
    p = os.path.join(G.ROOT, "data/manual/wings.csv")
    out = {}
    if os.path.exists(p):
        for r in csv.reader(open(p, encoding="utf-8")):
            if r and r[0] == str(inst): out[int(r[1])] = r[2]
    return out

def current_sections(inst):
    """The sections (rooms that move together) from the CSV: [{name, groups, dx, dy}], dx/dy in yards of the unturned picture (from the `shift` rows)."""
    path = os.path.join(G.ROOT, "data/manual/stitched_floors.csv")
    secs, shift = {}, {}
    if os.path.exists(path):
        for r in csv.DictReader(open(path, encoding="utf-8")):
            if r["instanceMapID"] != str(inst): continue
            if r["kind"] == "section": secs.setdefault(r["floor"], []).append(int(r["id"]))
            elif r["kind"] == "shift":
                g, dx, dy = r["id"].split(":"); shift[int(g)] = (float(dx), float(dy))
    out = [{"name": n, "groups": gs, "dx": shift.get(gs[0], (0, 0))[0], "dy": shift.get(gs[0], (0, 0))[1]} for n, gs in secs.items()]
    loose = [g for g in shift if not any(g in s["groups"] for s in out)]
    for g in loose: out.append({"name": "moved %d" % g, "groups": [g], "dx": shift[g][0], "dy": shift[g][1]})
    return out

# Blackrock Spire: the seven levels DungeonNav cuts the building into (heights from docs/RESEARCH.md): a seed that pulls the overlapping halls apart by height
BRS_CUTS = [-19.1, 14.4, 27.7, 66, 75.4, 104.9]

def bands_floors(G_):
    out = []
    for k in range(len(BRS_CUTS) + 1):
        lo = BRS_CUTS[k - 1] if k else -1e9
        hi = BRS_CUTS[k] if k < len(BRS_CUTS) else 1e9
        gs = [g for g, b in G_.items() if lo <= (b[2] + b[5]) / 2 < hi]
        if gs: out.append({"name": "Level %d" % (len(out) + 1), "wing": 1, "groups": gs, "tiles": [], "notiles": []})
    return out

def main():
    inst = int(sys.argv[1])
    bands = "--bands" in sys.argv
    src = dict(G.STITCHED.get(inst) or G.PENDING[inst])
    base = dict(src); base.pop("extra", None); base.pop("zRange", None)
    base.pop("pieces", None)                     # the pictures drawn from the model are not minimap tiles: nothing to pick
    tiles = G.layout(base)                       # (fid, x, y, group, zmid, w, h) in the picture of the whole building
    w, h, origin = base["_canvas"][0], base["_canvas"][1], base["_origin"]
    phi = base["stitch"]["phi"]
    rt, W, H, _ = G.rotate_floor(tiles, w, h, origin, phi, by_canvas=True)
    c = dict(G.chunks(G.download(base["wmoFile"])))
    n = struct.unpack("<I", c["MOHD"][4:8])[0]
    boxes = {i: struct.unpack("<I6fi", c["MOGI"][i * 32:i * 32 + 32])[1:7] for i in range(n)}
    S = 1.6
    data = []
    for t in rt:
        fid, x, y, g, zmid, tw, th = t[:7]
        data.append({"fid": fid, "g": g, "x": round(x * S, 1), "y": round(y * S, 1), "w": round(tw * S, 1), "h": round(th * S, 1), "z": round(zmid, 1), "img": None})
    cache, dry = {}, {}
    for d in data:
        if d["fid"] not in cache:
            cache[d["fid"]] = png(d["fid"], "clear")  # white shown as transparent (the default)
            wet = png(d["fid"], "water")
            if wet != cache[d["fid"]]: dry[d["fid"]] = wet  # a tile with a white area also has a water-coloured version, for the groups marked as water
    groups = {}
    for d in data:
        gi = groups.setdefault(d["g"], {"g": d["g"], "z0": round(boxes[d["g"]][2], 1), "z1": round(boxes[d["g"]][5], 1), "tiles": 0})
        gi["tiles"] += 1
    floors = bands_floors(boxes) if bands else current_floors(inst, src, boxes)
    html = PAGE.replace("__DATA__", json.dumps({"inst": inst, "key": "%d%s" % (inst, "b" if bands else ""), "tiles": data, "groups": sorted(groups.values(), key=lambda g: -(g["z0"] + g["z1"])),
                                                 "imgs": cache, "wet": dry, "floors": floors, "wings": wing_names(inst), "sections": current_sections(inst), "S": S, "phi": phi, "W": round(W * S), "H": round(H * S)}))
    out = os.path.join(G.ROOT, "docs/stitch_picker_%d%s.html" % (inst, "_bands" if bands else ""))
    open(out, "w", encoding="utf-8").write(html)
    print("wrote", out, "-", len(data), "tiles,", len(groups), "groups,", len(floors), "floors")

PAGE = r"""<!doctype html><meta charset="utf-8"><title>Stitched floors</title>
<style>
body{margin:0;background:#101010;color:#e8e0d0;font:13px system-ui,sans-serif;display:flex;height:100vh}
#side{width:340px;overflow:auto;padding:10px;background:#181410;border-right:1px solid #4a3a20}
#view{flex:1;overflow:auto;position:relative}
h2{font:600 14px system-ui;color:#ffd100;margin:12px 0 6px}
button,input,select{font:inherit;background:#2a2218;color:#e8e0d0;border:1px solid #5a4a2a;padding:3px 8px;border-radius:3px}
button:hover{background:#3a2e1c} label{display:block;margin:3px 0}
.fl{display:flex;align-items:center;gap:6px;padding:3px 4px;border-radius:3px;cursor:pointer}.fl.on{background:#3a3014;outline:1px solid #ffd100}
.sw{width:14px;height:14px;border-radius:3px;flex:none}
#canvas{position:relative;transform-origin:0 0}
.t{position:absolute;image-rendering:auto;outline:2px solid transparent;outline-offset:-2px;pointer-events:none}
#stack div{display:flex;gap:6px;align-items:center;padding:2px 4px;border-bottom:1px solid #2a2218;cursor:pointer}#stack div:hover{background:#2a2218}#stack b{color:#ffd100;width:14px}
table{border-collapse:collapse;width:100%}td,th{padding:2px 4px;border-bottom:1px solid #2a2218;text-align:left}tr:hover td{background:#2a2218}
textarea{width:100%;height:120px;background:#0c0a08;color:#cfc6b3;border:1px solid #5a4a2a}
.chip{display:inline-block;width:12px;height:12px;border-radius:2px;margin-left:3px;vertical-align:middle;cursor:pointer;outline:1px solid #0008}.chip:hover{outline:2px solid #fff}
small{color:#948a78}
</style>
<div id="side">
 <div><b>Floors</b> <small id="inst"></small></div>
 <div id="floors"></div>
 <div id="wingrow" style="margin-top:6px;display:none">Wing of this floor: <select id="wingsel"></select></div>
 <div style="margin-top:6px"><button id="clr">empty this floor</button> <button id="clrall">empty all floors</button></div>
 <label title="a piece you pick for this floor leaves the other floors; untick it for a ramp that belongs to two floors"><input type="checkbox" id="excl"> exclusive: a piece picked here leaves the other floors (off: a piece can be on several floors)</label>
 <div style="margin-top:6px"><button id="add">+ floor</button> <button id="ren">rename</button> <button id="del">delete</button> <button id="up">up</button> <button id="dn">down</button></div>
 <h2>Sections <small>(rooms that move together)</small></h2>
 <div id="secs"></div>
 <div style="margin-top:6px"><button id="sadd">+ section</button> <button id="sren">rename</button> <button id="sdel">delete</button> <button id="szero">put back</button></div>
 <small>Pick "add a room to the section" below, click rooms; then "drag a section" and drag any of its rooms across the map (like the Atlas overviews that lay the towers out beside the keep). Floors are unaffected.</small>
 <h2>Click a piece to</h2>
 <label><input type="radio" name="mode" value="group" checked> add / remove its whole room (group)</label>
 <label><input type="radio" name="mode" value="tile"> add / remove only that tile</label>
 <label><input type="radio" name="mode" value="section"> add / remove its room to the active section</label>
 <label><input type="radio" name="mode" value="move"> drag a section (drag one of its rooms)</label>
 <label><input type="radio" name="mode" value="water"> mark a room as water (its white area shows blue; unmarked white is transparent)</label>
 <h2>Under the cursor (top piece first)</h2>
 <div id="stack"><small>move over the map</small></div>
 <small>Click the map: the top piece. Click a row, or press 1 to 9 while the pointer is over the map: that layer. The list stays when you leave the map.</small>
 <label><input type="checkbox" id="only"> show only the picked floor</label>
 <label><input type="checkbox" id="outline" checked> outline pieces in their floor's colour</label>
 <h2>Reference picture</h2>
 <small>A community map of the floor (a screenshot or a top view), shown over the pieces, never saved or sent anywhere. Line it up (size, place, turn), then let it pick.</small>
 <input type="file" id="reffile" accept="image/*" style="width:100%;margin:4px 0">
 <div id="refbox" style="display:none">
  <label>see-through <input type="range" id="refop" min="5" max="100" value="55" style="width:60%"></label>
  <label>size <input type="range" id="refsc" min="10" max="300" value="100" style="width:70%"></label>
  <label>left / right <input type="range" id="refx" min="-600" max="1400" value="0" style="width:60%"></label>
  <label>up / down <input type="range" id="refy" min="-600" max="1400" value="0" style="width:60%"></label>
  <label>turn <input type="range" id="refrot" min="-180" max="180" value="0" style="width:70%"></label>
  <button id="refadd">add the pieces under the picture to this floor</button>
  <div><small id="refmsg"></small></div>
 </div>
 <h2>Heights (peel the stack)</h2>
 <div>from <span id="zlo"></span> to <span id="zhi"></span></div>
 <input type="range" id="zmin" style="width:100%"><input type="range" id="zmax" style="width:100%">
 <h2>Zoom</h2><input type="range" id="zoom" min="30" max="200" value="80" style="width:100%">
 <h2>Groups (top to bottom)</h2><table id="groups"></table>
 <h2>Result</h2><button id="copy">Copy CSV</button> <button id="reset">Start over</button><textarea id="csv" readonly></textarea>
 <small>data/manual/stitched_floors.csv: instanceMapID,order,floor,kind,id</small>
</div>
<div id="view"><div id="canvas"></div></div>
<script>
const D=__DATA__;
const COLORS=["#ff6b4a","#4ac1ff","#7dff5a","#ffd100","#c77dff","#ff8fd0","#4affd9","#ffa64a","#9aa0ff"];
let floors=JSON.parse(localStorage.getItem("floors"+D.key)||"null")||D.floors.map(f=>({...f}));
floors.forEach((f,i)=>{f.color=f.color||COLORS[i%COLORS.length];f.groups=new Set(f.groups);f.tiles=new Set(f.tiles);f.notiles=new Set(f.notiles)});
let active=0,zmin=-1e9,zmax=1e9;
// sections: rooms that move together; dx/dy in canvas pixels of the turned (north-up) picture
const PH=D.phi*Math.PI/180,CO=Math.cos(PH),SI=Math.sin(PH);
// the browser's copy is only used while the CSV's sections are the ones it was made from (else the CSV, e.g. a new shift, wins)
const SECSIG=JSON.stringify(D.sections);
let saved=JSON.parse(localStorage.getItem("sections"+D.key)||"null");if(localStorage.getItem("secsig"+D.key)!==SECSIG)saved=null;
let sections=saved||D.sections.map(s=>({name:s.name,groups:s.groups,dx:(s.dx*CO-s.dy*SI)*D.S,dy:(s.dx*SI+s.dy*CO)*D.S}));
sections.forEach((s,i)=>{s.color=s.color||COLORS[(i+3)%COLORS.length];s.groups=new Set(s.groups)});
let sactive=0;
function secOf(g){return sections.find(s=>s.groups.has(g))}
function off(t){const s=secOf(t.g);return s?[s.dx,s.dy]:[0,0]}
function place(i){const t=D.tiles[i],o=off(t);els[i].style.left=(t.x+o[0])+"px";els[i].style.top=(t.y+o[1])+"px"}
const $=id=>document.getElementById(id);
$("inst").textContent="instance "+D.inst+", north-up (turned "+D.phi+" deg)";
const cv=$("canvas");cv.style.width=D.W+"px";cv.style.height=D.H+"px";
const zs=D.groups.flatMap(g=>[g.z0,g.z1]);const ZL=Math.floor(Math.min(...zs)),ZH=Math.ceil(Math.max(...zs));
for(const id of ["zmin","zmax"]){const e=$(id);e.min=ZL;e.max=ZH;e.value=id=="zmin"?ZL:ZH}
const els=D.tiles.map((t,i)=>{const e=document.createElement("img");e.className="t";e.src=D.imgs[t.fid];e.style.cssText=`left:${t.x}px;top:${t.y}px;width:${t.w}px;height:${t.h}px;transform:rotate(${D.phi}deg)`;cv.appendChild(e);return e});
// the pieces take no clicks themselves: a click is tested against the picture's own opaque pixels of every piece under the pointer, so the pieces below show too
const alpha={};let loaded=0;const uniq=Object.keys(D.imgs);
uniq.forEach(fid=>{const im=new Image();im.onload=()=>{const c=document.createElement("canvas");c.width=im.width;c.height=im.height;const x=c.getContext("2d");x.drawImage(im,0,0);alpha[fid]={w:im.width,h:im.height,d:x.getImageData(0,0,im.width,im.height).data};loaded++};im.src=D.imgs[fid]});
let zoom=0.8,stack=[],lastPt=null;
// the reference picture: placed over the pieces; "add the pieces under it" keeps the pieces whose own pixels lie on something that is not the picture's background
const ref=document.createElement("img");ref.style.cssText="position:absolute;left:0;top:0;transform-origin:0 0;pointer-events:none;z-index:5;display:none";cv.appendChild(ref);
let refFit=1;
function refPlace(){const s=refFit*$("refsc").value/100;ref.style.opacity=$("refop").value/100;ref.style.transform=`translate(${$("refx").value}px,${$("refy").value}px) rotate(${$("refrot").value}deg) scale(${s})`}
$("reffile").onchange=ev=>{const f=ev.target.files[0];if(!f)return;ref.onload=()=>{refFit=D.W*0.9/ref.naturalWidth;ref.style.display="";$("refbox").style.display="";refPlace()};ref.src=URL.createObjectURL(f)};
["refop","refsc","refx","refy","refrot"].forEach(id=>$(id).oninput=refPlace);
$("refadd").onclick=()=>{const f=floors[active];if(!f||!ref.naturalWidth)return;
 const c=document.createElement("canvas");c.width=D.W;c.height=D.H;const x=c.getContext("2d");
 x.translate(+$("refx").value,+$("refy").value);x.rotate($("refrot").value*Math.PI/180);const sc=refFit*$("refsc").value/100;x.scale(sc,sc);x.drawImage(ref,0,0);
 const px=x.getImageData(0,0,D.W,D.H).data;
 const b=document.createElement("canvas");b.width=ref.naturalWidth;b.height=ref.naturalHeight;const bx=b.getContext("2d");bx.drawImage(ref,0,0);const bg=bx.getImageData(0,0,1,1).data; // the corner is the background
 const a=D.phi*Math.PI/180,co=Math.cos(a),si=Math.sin(a);let added=0,seen=0;
 D.tiles.forEach(t=>{if(t.z<zmin||t.z>zmax)return;const A=alpha[t.fid];let hit=0,tot=0;
  for(let i=0;i<8;i++)for(let j=0;j<8;j++){const lx=(i+.5)/8*t.w,ly=(j+.5)/8*t.h;
   if(A){const u=Math.floor(lx/t.w*A.w),v=Math.floor(ly/t.h*A.h);if(A.d[(v*A.w+u)*4+3]<24)continue}
   const dx=lx-t.w/2,dy=ly-t.h/2,X=Math.round(t.x+t.w/2+dx*co-dy*si),Y=Math.round(t.y+t.h/2+dx*si+dy*co);
   if(X<0||Y<0||X>=D.W||Y>=D.H)continue;tot++;const k=(Y*D.W+X)*4;if(px[k+3]<10)continue;
   const d=Math.abs(px[k]-bg[0])+Math.abs(px[k+1]-bg[1])+Math.abs(px[k+2]-bg[2]);if(d>60)hit++}
  if(tot&&hit/tot>=0.5){seen++;if(!inFloor(f,t)){f.tiles.add(t.fid);f.notiles.delete(t.fid);added++;if($("excl").checked)floors.forEach(o=>{if(o!==f)leave(o,t,"tile")})}}});
 $("refmsg").textContent=seen+" pieces lie under the picture, "+added+" new for "+f.name;draw()};
function hitsAt(ev){const r=cv.getBoundingClientRect(),px=(ev.clientX-r.left)/zoom,py=(ev.clientY-r.top)/zoom,a=D.phi*Math.PI/180,co=Math.cos(-a),si=Math.sin(-a);const out=[];
 for(let i=D.tiles.length-1;i>=0;i--){const t=D.tiles[i];if(t.z<zmin||t.z>zmax)continue;const o=off(t),cx=t.x+o[0]+t.w/2,cy=t.y+o[1]+t.h/2,dx=px-cx,dy=py-cy;
  const lx=dx*co-dy*si+t.w/2,ly=dx*si+dy*co+t.h/2;if(lx<0||ly<0||lx>=t.w||ly>=t.h)continue;
  const A=alpha[t.fid];if(A){const u=Math.floor(lx/t.w*A.w),v=Math.floor(ly/t.h*A.h);if(A.d[(v*A.w+u)*4+3]<24)continue}out.push(i)}
 return out}
cv.onmousemove=ev=>{stack=hitsAt(ev);drawStack()};
const modeOf=()=>document.querySelector("input[name=mode]:checked").value;
let drag=null;
cv.onclick=ev=>{if(modeOf()=="move")return;stack=hitsAt(ev);if(stack.length)pick(D.tiles[stack[0]]);else drawStack()};
cv.onmousedown=ev=>{if(modeOf()!="move")return;const h=hitsAt(ev);if(!h.length)return;const s=secOf(D.tiles[h[0]].g);
 if(!s){alert("That room is in no section yet: pick \"add a room to the section\" and click it first.");return}
 sactive=sections.indexOf(s);drag={s,x:ev.clientX,y:ev.clientY,dx:s.dx,dy:s.dy};ev.preventDefault()};
window.onmousemove=ev=>{if(!drag)return;drag.s.dx=drag.dx+(ev.clientX-drag.x)/zoom;drag.s.dy=drag.dy+(ev.clientY-drag.y)/zoom;D.tiles.forEach((t,i)=>{if(drag.s.groups.has(t.g))place(i)})};
window.onmouseup=()=>{if(drag){drag=null;draw()}};
document.onkeydown=ev=>{if(/^[1-9]$/.test(ev.key)&&stack[+ev.key-1]!==undefined&&!/INPUT|TEXTAREA/.test(ev.target.tagName)){pick(D.tiles[stack[+ev.key-1]])}};
function drawStack(){const S=$("stack"),f=floors[active];S.innerHTML="";if(!stack.length){S.innerHTML="<small>nothing here</small>";return}
 stack.slice(0,9).forEach((i,n)=>{const t=D.tiles[i],d=document.createElement("div");d.innerHTML=`<b>${n+1}</b><span>group ${t.g} · z ${t.z} · ${t.fid}</span><span style="margin-left:auto" class="chips"></span>`;
  const box=d.querySelector(".chips");floors.forEach(x=>{if(inFloor(x,t)){const c=document.createElement("span");c.className="chip";c.style.background=x.color;c.title="take it out of "+x.name;c.onclick=ev=>{ev.stopPropagation();chipClick(x,t)};box.appendChild(c)}});
  d.onclick=()=>pick(t);d.onmouseenter=()=>{els[i].style.filter="brightness(2)"};d.onmouseleave=()=>{els[i].style.filter=""};S.appendChild(d)});
 if(stack.length>9){const m=document.createElement("small");m.textContent="+ "+(stack.length-9)+" more";S.appendChild(m)}}
function inFloor(f,t){return (f.groups.has(t.g)||f.tiles.has(t.fid))&&!f.notiles.has(t.fid)}
function leave(x,t,mode){ // take a piece out of floor x (its whole room, or the one tile)
 if(mode=="group"){x.groups.delete(t.g)}else{x.tiles.delete(t.fid);if(inFloor(x,t))x.notiles.add(t.fid)}}
const water=new Set(JSON.parse(localStorage.getItem("water"+D.key)||"[]"));
function setImg(t,i){els[i].src=(water.has(t.g)&&D.wet[t.fid])?D.wet[t.fid]:D.imgs[t.fid]}
function pick(t){const f=floors[active];
 if(modeOf()=="section"){const s=sections[sactive];if(!s){alert("Make a section first (+ section).");return}
  if(s.groups.has(t.g)){s.groups.delete(t.g)}else{sections.forEach(o=>o.groups.delete(t.g));s.groups.add(t.g)}D.tiles.forEach((u,i)=>place(i));draw();return}
 if(!f)return;
 if(document.querySelector("input[name=mode]:checked").value=="water"){water.has(t.g)?water.delete(t.g):water.add(t.g);D.tiles.forEach((u,i)=>{if(u.g==t.g)setImg(u,i)});draw();return}const mode=document.querySelector("input[name=mode]:checked").value;
 const excl=$("excl").checked;
 if(mode=="group"){if(f.groups.has(t.g)){f.groups.delete(t.g)}else{f.groups.add(t.g);if(excl)floors.forEach(x=>{if(x!==f){x.groups.delete(t.g);D.tiles.forEach(u=>{if(u.g==t.g)x.tiles.delete(u.fid)})}})}}
 else{if(inFloor(f,t)){f.tiles.has(t.fid)?f.tiles.delete(t.fid):f.notiles.add(t.fid)}else{f.notiles.has(t.fid)?f.notiles.delete(t.fid):f.tiles.add(t.fid);if(excl)floors.forEach(x=>{if(x!==f)leave(x,t,"tile")})}}
 draw()}
function chipClick(fl,t){leave(fl,t,fl.groups.has(t.g)?"group":"tile");draw()}
function draw(){
 $("floors").innerHTML="";floors.forEach((f,i)=>{const d=document.createElement("div");d.className="fl"+(i==active?" on":"");d.innerHTML=`<span class="sw" style="background:${f.color}"></span><span>${i+1}. ${f.name}${f.wing?` <small>[${D.wings[f.wing]||"wing "+f.wing}]</small>`:""}</span><small style="margin-left:auto">${D.tiles.filter(t=>inFloor(f,t)).length} tiles</small>`;d.onclick=()=>{active=i;draw()};$("floors").appendChild(d)});
 $("secs").innerHTML="";sections.forEach((s,i)=>{const d=document.createElement("div");d.className="fl"+(i==sactive?" on":"");
  d.innerHTML=`<span class="sw" style="background:${s.color}"></span><span>${s.name}</span><small style="margin-left:auto">${s.groups.size} rooms, ${Math.round(s.dx/D.S)},${Math.round(s.dy/D.S)} yd</small>`;
  d.onclick=()=>{sactive=i;draw()};d.onmouseenter=()=>D.tiles.forEach((t,k)=>{els[k].style.filter=s.groups.has(t.g)?"brightness(1.8)":""});d.onmouseleave=()=>els.forEach(e=>e.style.filter="");$("secs").appendChild(d)});
 if(!sections.length)$("secs").innerHTML="<small>none yet</small>";
 if($("wingsel")&&floors[active])$("wingsel").value=String(floors[active].wing||0);
 const only=$("only").checked,out=$("outline").checked,f=floors[active];
 D.tiles.forEach((t,i)=>{const e=els[i];const inZ=t.z>=zmin&&t.z<=zmax;e.style.display=inZ?"":"none";
  const mine=f&&inFloor(f,t);const any=floors.findIndex(x=>inFloor(x,t));
  e.style.opacity=(only&&!mine)?0.1:1;
  e.style.outlineColor=out&&any>=0?(mine?f.color:floors[any].color):"transparent";e.style.outlineWidth=mine?"3px":"2px"});
 const T=$("groups");T.innerHTML="<tr><th>group</th><th>z</th><th>tiles</th><th>floors</th></tr>";
 D.groups.forEach(g=>{const r=document.createElement("tr");const ch=floors.map(x=>x.groups.has(g.g)?`<span class="chip" style="background:${x.color}"></span>`:"").join("");
  r.innerHTML=`<td>${g.g}</td><td>${g.z0}..${g.z1}</td><td>${g.tiles}</td><td>${ch}</td>`;
  r.onclick=()=>{const f=floors[active];if(!f)return;f.groups.has(g.g)?f.groups.delete(g.g):f.groups.add(g.g);draw()};
  r.onmouseenter=()=>D.tiles.forEach((t,i)=>{els[i].style.filter=t.g==g.g?"brightness(1.8)":""});r.onmouseleave=()=>els.forEach(e=>e.style.filter="");T.appendChild(r)});
 const rows=["instanceMapID,order,floor,kind,id"];[...water].sort((a,b)=>a-b).forEach(g=>rows.push(`${D.inst},0,water,water,${g}`));sections.forEach(s=>{[...s.groups].sort((a,b)=>a-b).forEach(g=>{rows.push(`${D.inst},0,${s.name},section,${g}`);
   const mx=(s.dx*CO+s.dy*SI)/D.S,my=(-s.dx*SI+s.dy*CO)/D.S; // back to the unturned picture, in yards
   if(Math.abs(mx)>0.05||Math.abs(my)>0.05)rows.push(`${D.inst},0,sections,shift,${g}:${mx.toFixed(2)}:${my.toFixed(2)}`)})});
 floors.forEach((f,i)=>{if(f.wing)rows.push(`${D.inst},${i+1},${f.name},wing,${f.wing}`);[["group",f.groups],["tile",f.tiles],["notile",f.notiles]].forEach(([k,s])=>[...s].sort((a,b)=>a-b).forEach(id=>rows.push(`${D.inst},${i+1},${f.name},${k},${id}`)))});
 $("csv").value=rows.join("\n");
 localStorage.setItem("secsig"+D.key,SECSIG);localStorage.setItem("sections"+D.key,JSON.stringify(sections.map(s=>({...s,groups:[...s.groups]}))));localStorage.setItem("water"+D.key,JSON.stringify([...water]));localStorage.setItem("floors"+D.key,JSON.stringify(floors.map(f=>({...f,groups:[...f.groups],tiles:[...f.tiles],notiles:[...f.notiles]}))));
 $("zlo").textContent=zmin<=ZL?"bottom":zmin;$("zhi").textContent=zmax>=ZH?"top":zmax;if(typeof drawStack=="function"&&stack.length)drawStack()}
$("add").onclick=()=>{floors.push({name:"Floor "+(floors.length+1),color:COLORS[floors.length%COLORS.length],groups:new Set(),tiles:new Set(),notiles:new Set()});active=floors.length-1;draw()};
$("ren").onclick=()=>{const n=prompt("Name",floors[active].name);if(n){floors[active].name=n.replace(/,/g," ");draw()}};
$("del").onclick=()=>{if(floors.length&&confirm("Delete "+floors[active].name+"?")){floors.splice(active,1);active=Math.max(0,active-1);draw()}};
$("up").onclick=()=>{if(active>0){[floors[active-1],floors[active]]=[floors[active],floors[active-1]];active--;draw()}};
$("dn").onclick=()=>{if(active<floors.length-1){[floors[active+1],floors[active]]=[floors[active],floors[active+1]];active++;draw()}};
$("sadd").onclick=()=>{sections.push({name:"Section "+(sections.length+1),color:COLORS[(sections.length+3)%COLORS.length],groups:new Set(),dx:0,dy:0});sactive=sections.length-1;draw()};
$("sren").onclick=()=>{const s=sections[sactive];if(!s)return;const n=prompt("Name",s.name);if(n){s.name=n.replace(/,/g," ");draw()}};
$("sdel").onclick=()=>{const s=sections[sactive];if(s&&confirm("Delete "+s.name+" (its rooms go back to their own place)?")){sections.splice(sactive,1);sactive=Math.max(0,sactive-1);D.tiles.forEach((t,i)=>place(i));draw()}};
$("szero").onclick=()=>{const s=sections[sactive];if(s){s.dx=s.dy=0;D.tiles.forEach((t,i)=>place(i));draw()}};
const WN=Object.keys(D.wings||{});
if(WN.length){$("wingrow").style.display="";$("wingsel").innerHTML='<option value="0">none</option>'+WN.map(n=>`<option value="${n}">${n}. ${D.wings[n]}</option>`).join("")}
$("wingsel").onchange=e=>{const f=floors[active];if(f){f.wing=+e.target.value||0;draw()}};
$("only").onchange=$("outline").onchange=draw;
$("clr").onclick=()=>{const f=floors[active];if(f&&confirm("Take every piece out of "+f.name+"?")){f.groups.clear();f.tiles.clear();f.notiles.clear();draw()}};
$("clrall").onclick=()=>{if(confirm("Take every piece out of every floor? (the floors stay, empty)")){floors.forEach(f=>{f.groups.clear();f.tiles.clear();f.notiles.clear()});draw()}};
$("zmin").oninput=e=>{zmin=+e.target.value;draw()};$("zmax").oninput=e=>{zmax=+e.target.value;draw()};
$("zoom").oninput=e=>{zoom=e.target.value/100;cv.style.transform="scale("+zoom+")"};cv.style.transform="scale(.8)";
$("copy").onclick=()=>{$("csv").select();navigator.clipboard?navigator.clipboard.writeText($("csv").value):document.execCommand("copy")};
$("reset").onclick=()=>{if(confirm("Forget your work on this dungeon in this browser?")){localStorage.removeItem("floors"+D.key);localStorage.removeItem("sections"+D.key);location.reload()}};
D.tiles.forEach((t,i)=>setImg(t,i));
D.tiles.forEach((t,i)=>place(i));
draw();
</script>
"""

if __name__ == "__main__":
    main()
