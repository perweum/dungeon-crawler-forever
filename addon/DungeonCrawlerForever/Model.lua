-- Data access: which dungeons exist, which floors they have, which bosses (and where) for a difficulty.
local _, ns = ...

-- Wings: one instance map shared by several dungeons the game's finder lists separately.
function ns.GetWings(instanceID) return ns.Wings and ns.Wings[instanceID] end
function ns.WingInfo(instanceID, wing)
    local w = ns.GetWings(instanceID)
    if not w then return nil end
    for _, x in ipairs(w) do
        if x.wing == wing then return x end
    end
end
-- Wing to show when the caller does not say: the one used last, else the first.
function ns.PickWing(instanceID)
    if not ns.GetWings(instanceID) then return nil end
    local last = DungeonMapDB and DungeonMapDB.lastWing and DungeonMapDB.lastWing[instanceID]
    return (last and ns.WingInfo(instanceID, last)) and last or ns.GetWings(instanceID)[1].wing
end
-- Name shown for an instance (+ wing).
function ns.DungeonTitle(instanceID, wing)
    local w = wing and ns.WingInfo(instanceID, wing)
    return w and w.name or ns.Dungeons[instanceID].name
end
-- Level data for an instance (+ wing): a table with recMin / recMax (recommended: ours) / minLevel / avail (the game's own Dungeon Finder level: "Available").
function ns.LevelData(instanceID, wing)
    local d, w = ns.Dungeons[instanceID], wing and ns.WingInfo(instanceID, wing)
    if w then return { recMin = w.recMin, recMax = w.recMax, minLevel = d.minLevel, avail = d.avail } end
    return d
end

function ns.LevelLabel(d)
    if d.recMin and d.recMax then return format("%d-%d", d.recMin, d.recMax) end
    if d.minLevel then return tostring(d.minLevel) .. "+" end
    return ""
end

-- Colour for a level range against the player's level (same grey/green/yellow/orange/red scale as quest levels).
function ns.LevelColor(d)
    local lvl = (d.recMin and d.recMax) and (d.recMin + d.recMax) / 2 or d.minLevel
    if lvl and GetQuestDifficultyColor then
        local c = GetQuestDifficultyColor(lvl)
        if type(c) == "table" and c.r then return c.r, c.g, c.b end
    end
    return 1, 0.82, 0
end

-- Level range of several instances at one entrance: { lo, hi, text, r, g, b }. The colour is the quest-difficulty colour for the player: below
-- the range the colour of its low end, above it the colour of its high end minus 2 (clearly easier, so grey / green), inside it orange.
function ns.EntranceLevelInfo(list)
    local lo, hi, plus
    for _, it in ipairs(list) do
        local d = ns.LevelData(it.instance, it.wing)
        local a, b = d.recMin or d.minLevel, d.recMax or d.minLevel
        if a and b then
            lo, hi = math.min(lo or a, a), math.max(hi or b, b)
            if not d.recMin then plus = true end
        end
    end
    if not lo then return nil end
    local text = (lo == hi) and (plus and (lo .. "+") or tostring(lo)) or (lo .. "-" .. hi)
    local level = UnitLevel and UnitLevel("player")
    if issecretvalue and issecretvalue(level) then level = nil end
    local c
    if type(level) == "number" and GetQuestDifficultyColor then
        if level < lo then c = GetQuestDifficultyColor(lo) elseif level > hi then c = GetQuestDifficultyColor(math.max(1, hi - 2)) end
    end
    if type(c) == "table" and c.r then return lo, hi, text, c.r, c.g, c.b end
    return lo, hi, text, 1, 0.5, 0.25
end

-- "20-player raid" for a raid with a known size, else "Raid" (Data/Dungeons.lua `players`: the game's Map.MaxPlayers or data/manual/raid_size.csv)
function ns.RaidLabel(d)
    return d and d.players and format("%d-player raid", d.players) or "Raid"
end

-- A raid that is not out in Forever yet: its data is the classic raid's (data/manual/dungeon_status.csv, status "classic"). The lists show it greyed out.
function ns.NotOutYet(d)
    return d ~= nil and d.status == "classic"
end

-- Grey a texture (an icon or a picture) for something that is not out yet; undone with off = false. Safe on a client or mock without SetDesaturated.
function ns.GreyOut(tex, off, dim)
    if not tex then return end
    if tex.SetDesaturated then tex:SetDesaturated(off and true or false) end
    if tex.SetVertexColor then
        local v = off and (dim or 0.6) or 1
        tex:SetVertexColor(v, v, v)
    end
end

-- All instances: dungeons ordered by level then name, followed by raids: the new ones (`top`) first, then by name.
function ns.GetDungeonList()
    local list = {}
    local db = DungeonMapDB or {}
    for id, d in pairs(ns.Dungeons) do
      local hidden = d.raid and (db.showRaids == false or (d.status == "classic" and db.showClassicRaids == false))
      if not hidden then
        local wings = ns.GetWings(id)
        if wings then
            for _, w in ipairs(wings) do
                local data = ns.LevelData(id, w.wing)
                list[#list + 1] = { id = id, wing = w.wing, name = w.name, hasArt = d.hasArt and ns.GetFloors(id, w.wing) ~= nil, raid = d.raid, top = d.top, players = d.players, status = d.status,
                    minLevel = d.minLevel, recMin = w.recMin, maxLevel = w.recMax, level = ns.LevelLabel(data), data = data }
            end
        else
            list[#list + 1] = { id = id, name = d.name, hasArt = d.hasArt, raid = d.raid, top = d.top, players = d.players, status = d.status, minLevel = d.minLevel,
                recMin = d.recMin, maxLevel = d.recMax, level = ns.LevelLabel(d), data = d }
        end
      end
    end
    table.sort(list, function(a, b)
        if a.raid ~= b.raid then return not a.raid end
        if a.raid and (a.top == true) ~= (b.top == true) then return a.top == true end
        local la, lb = a.recMin or a.minLevel or 999, b.recMin or b.minLevel or 999
        if la ~= lb and not a.raid then return la < lb end
        return a.name < b.name
    end)
    return list
end

-- Floors of an instance; for a wing with its own floor list (Scarlet Monastery's four wings, Dire Maul) only those.
-- A combined map (Data/Combined.lua) is offered as one more floor, the last one: pieces of the dungeon's own floor art on one big map.
local function withCombined(instanceID, floors)
    local c = ns.Combined and ns.Combined[instanceID]
    if not c or not floors then return floors end
    ns.CombinedFloors = ns.CombinedFloors or {}
    local cf = ns.CombinedFloors[instanceID]
    if not cf then
        cf = { uiMapID = 900000 + instanceID, name = "Combined map", combined = true, w = c.w, h = c.h, data = c, instanceID = instanceID }
        ns.CombinedFloors[instanceID] = cf
    end
    local out = {}
    for i, fl in ipairs(floors) do out[i] = fl end
    out[#out + 1] = cf
    return out
end

-- the art floor a piece of a combined map is cut from (its size is needed to convert pixels and fractions)
local function sourceFloor(instanceID, floorID)
    for _, src in ipairs({ ns.ArtCustom and ns.ArtCustom[instanceID] or {}, ns.ArtData[instanceID] or {}, ns.ArtForever and ns.ArtForever[instanceID] or {} }) do
        for _, fl in ipairs(src) do
            if fl.uiMapID == floorID then return fl end
        end
    end
end
ns.CombinedSource = sourceFloor

-- A point (x, y fractions of a floor's art) on the combined map: returns canvas fractions, or nil when the point is not in any piece.
function ns.CombinedPoint(cf, srcFloorID, x, y)
    for _, p in ipairs(cf.data.pieces) do
        if p.floor == srcFloorID then
            local sf = p.src or sourceFloor(cf.instanceID, p.floor)
            p.src = sf
            if sf then
                local px, py = x * sf.w, y * sf.h
                if px >= p.x0 and px <= p.x1 and py >= p.y0 and py <= p.y1 then
                    return (p.dx + (px - p.x0) * p.s) / cf.w, (p.dy + (py - p.y0) * p.s) / cf.h, p
                end
            end
        end
    end
end

-- The other way: a point on the combined map (canvas fractions) -> floor id and x, y fractions of that floor's art, or nil outside the pieces.
function ns.CombinedInverse(cf, cx, cy)
    local X, Y = cx * cf.w, cy * cf.h
    for i = #cf.data.pieces, 1, -1 do -- the piece drawn last is on top
        local p = cf.data.pieces[i]
        local sf = p.src or sourceFloor(cf.instanceID, p.floor)
        p.src = sf
        if sf and X >= p.dx and X <= p.dx + (p.x1 - p.x0) * p.s and Y >= p.dy and Y <= p.dy + (p.y1 - p.y0) * p.s then
            return p.floor, (p.x0 + (X - p.dx) / p.s) / sf.w, (p.y0 + (Y - p.dy) / p.s) / sf.h
        end
    end
end

function ns.GetFloors(instanceID, wing)
    return withCombined(instanceID, ns.GetArtFloors(instanceID, wing))
end

-- TEMPORARY check tool (/dm tiles, developer): floor 1 of a dungeon that has a community map AND a map made from the game's own minimap tiles
-- is drawn from the tiles instead, to compare locations. View only: the floor set the addon keeps data for (ns.ShownFloorSet) stays the community
-- one, so nothing recorded is pruned, and positions recorded on the tile floor are not kept by the importer (edit mode turns the tiles off).
local noTileSwap = false
-- tile map = the same area as community floor 1 (not Dalaran: its tiles are the city, floor 1 is the Underbelly). Blackmaw Hold and the Shaper's Terrace
-- already open on their tile map (data/manual/art_tile_first.csv), so there is nothing to swap there.
local TILE_COMPARE = { [2970] = true, [2994] = true, [3039] = true }
local function tileSwap(instanceID, list)
    if noTileSwap or not TILE_COMPARE[instanceID] or not (DungeonMapDB and DungeonMapDB.tileView) then return list end
    local custom, forever = ns.ArtCustom and ns.ArtCustom[instanceID], ns.ArtForever and ns.ArtForever[instanceID]
    if not (custom and forever and forever[1] and list == custom) or list[1].yards then return list end
    local out = { forever[1] }
    for i = 2, #list do out[i] = list[i] end
    return out
end

-- Second map style (D-108): a dungeon with a painted map can also have a stitched map made from the game's own minimap tiles (Data/ArtStitched.lua).
-- DungeonMapDB.mapStyle = "painted" (default) or "stitched". Boss positions are kept per style: the painted ones as always, the stitched ones in
-- DungeonMapDB.manualAlt / ns.BossesStitched; where none is recorded yet the painted position is carried over (approximate, see paintedToStitched).
local styleIgnored = false
-- The floors of the second style: Data/ArtStitched.lua, or for the new Forever dungeons (which have a community painted map AND a map made from the game's
-- own tiles, Data/ArtForever.lua) those tile floors. nil where there is only one style. A dungeon whose painted list already holds a tile floor (Blackmaw Hold,
-- the Shaper's Terrace: art_tile_first.csv) keeps its mixed list.
-- Dungeons whose in-game style is only the top floor (a map of the game's terrain tiles); the floors below it are the illustrated ones in both styles.
local TILE_TOP = { [3001] = true }
local tileTopCache = {}
function ns.StitchedFloors(instanceID)
    if ns.ArtStitched and ns.ArtStitched[instanceID] then return ns.ArtStitched[instanceID] end
    if TILE_TOP[instanceID] and ns.ArtForever and ns.ArtForever[instanceID] and ns.ArtCustom and ns.ArtCustom[instanceID] then
        if not tileTopCache[instanceID] then
            local top = ns.ArtForever[instanceID][1]
            top.stitched = true
            local list = { top }
            for i = 2, #ns.ArtCustom[instanceID] do list[#list + 1] = ns.ArtCustom[instanceID][i] end
            tileTopCache[instanceID] = list
        end
        return tileTopCache[instanceID]
    end
    local painted = (ns.ArtCustom and ns.ArtCustom[instanceID]) or ns.ArtData[instanceID]
    local tiles = ns.ArtForever and ns.ArtForever[instanceID]
    if not (painted and tiles) then return nil end
    for _, p in ipairs(painted) do
        for _, t in ipairs(tiles) do if p.uiMapID == t.uiMapID then return nil end end
    end
    for _, t in ipairs(tiles) do t.stitched = true end -- (positions recorded on them go to the stitched set)
    return tiles
end
function ns.HasStitched(instanceID)
    return ns.StitchedFloors(instanceID) ~= nil
end
function ns.StitchedActive(instanceID)
    return not styleIgnored and DungeonMapDB ~= nil and DungeonMapDB.mapStyle == "stitched" and ns.HasStitched(instanceID)
end
function ns.SetMapStyle(style)
    DungeonMapDB.mapStyle = (style == "stitched") and "stitched" or "painted"
    if ns.RefreshMap then ns.RefreshMap() end
end

-- the painted floor a stitched floor is made from
local function paintedFloorOf(instanceID, id)
    for _, src in ipairs({ ns.ArtCustom and ns.ArtCustom[instanceID] or {}, ns.ArtData[instanceID] or {} }) do
        for _, fl in ipairs(src) do
            if fl.uiMapID == id then return fl end
        end
    end
end

ns.PaintedFloorOf = paintedFloorOf

-- A point of a painted floor (x, y fractions of its picture) on the stitched floor `sf` (fractions of that picture), or nil. The painted floor's bounds give the
-- world position; the stitched picture is the building's own frame, turned by the placement heading `phi` against the north-up painted map (Razorfen Kraul:
-- docs/RESEARCH.md). A painted map is stylised, so this is approximate by nature: the maintainer re-places what is off (D-108).
function ns.PaintedToStitched(sf, pf, x, y)
    local b, f = pf and pf.bounds, sf and sf.from
    if not (b and f and x and y) then return nil end
    local wx = b[3] - y * (b[3] - b[1])
    local wy = b[4] - x * (b[4] - b[2])
    local pr, pd = -(wy - f.oy), -(wx - f.ox) -- yards right / down of the placement, picture north-up
    local phi = math.rad(f.phi)
    local c, s = math.cos(phi), math.sin(phi)
    local fx = (f.x0 + c * pr + s * pd) / sf.w
    local fy = (f.y0 - s * pr + c * pd) / sf.h
    if fx < -0.04 or fx > 1.04 or fy < -0.04 or fy > 1.04 then return nil end -- a little outside is the stylised map's error: pinned to the edge
    return math.min(1, math.max(0, fx)), math.min(1, math.max(0, fy))
end

function ns.GetArtFloors(instanceID, wing)
    if ns.StitchedActive(instanceID) then
        local all = ns.StitchedFloors(instanceID)
        if wing and all[1] and all[1].wing then -- floors that belong to wings (Scarlet Monastery): a wing shows its own
            local mine = {}
            for _, fl in ipairs(all) do if fl.wing == wing then mine[#mine + 1] = fl end end
            if #mine > 0 then return mine end
        end
        return all
    end
    local all = (ns.ArtCustom and ns.ArtCustom[instanceID]) or ns.ArtData[instanceID] or (ns.ArtForever and ns.ArtForever[instanceID])
    all = tileSwap(instanceID, all)
    local w = wing and ns.WingInfo(instanceID, wing)
    if w and w.floors and #w.floors == 0 then return nil end -- explicit: this wing has no map art yet
    if w and w.floors then
        -- a wing lists its own floors, which may mix bundled custom art with client art (Blackrock Spire)
        local keep, pool = {}, {}
        for _, id in ipairs(w.floors) do keep[id] = true end
        for _, src in ipairs({ ns.ArtCustom and ns.ArtCustom[instanceID] or {}, ns.ArtData[instanceID] or {}, ns.ArtForever and ns.ArtForever[instanceID] or {} }) do
            for _, fl in ipairs(src) do pool[#pool + 1] = fl end
        end
        local out = {}
        for _, id in ipairs(w.floors) do
            for _, fl in ipairs(pool) do
                if fl.uiMapID == id then out[#out + 1] = fl break end
            end
        end
        if #out > 0 then return out end
    end
    return all
end


-- Boss list for the difficulty that best matches `difficultyID`.
-- Forever stores encounters under several DifficultyIDs. 0 and 1 together form the normal 5-player list
-- (e.g. Blackfathom Deeps splits its bosses between them); other ids (198, 201, 215...) are separate modes.
-- Preference: exact match, else the normal list (0+1), else the lowest id present.
local NORMAL = { [0] = true, [1] = true }

local function baseBosses(instanceID, difficultyID, wing)
    local d = ns.Dungeons[instanceID]
    if not d then return {} end
    local present = {}
    for _, b in ipairs(d.bosses) do present[b.diff] = true end
    local want = {}
    if difficultyID and present[difficultyID] and not NORMAL[difficultyID] then
        want[difficultyID] = true
    elseif present[0] or present[1] then
        want[0], want[1] = true, true
    else
        local lowest
        for diff in pairs(present) do
            if not lowest or diff < lowest then lowest = diff end
        end
        want[lowest] = true
    end
    local manual = DungeonMapDB and DungeonMapDB.manual and DungeonMapDB.manual[instanceID]
    local displays = DungeonMapDB and DungeonMapDB.portraits and DungeonMapDB.portraits[instanceID]
    local out, seen = {}, {}
    for _, b in ipairs(d.bosses) do
        if want[b.diff] and not seen[b.name] then
            seen[b.name] = true
            local m = manual and manual[b.name]
            local disp = displays and displays[b.name]
            if m or disp then
                local c = {}
                for k, v in pairs(b) do c[k] = v end
                if m then c.floor, c.x, c.y, c.recorded, c.approx = m.floor, m.x, m.y, true, nil end
                if disp then c.display = disp end
                b = c
            end
            out[#out + 1] = b
        end
    end
    -- hand-set route numbers (data/manual/boss_order.csv) define the list order; unnumbered bosses follow in journal order
    table.sort(out, function(a, b)
        if a.num or b.num then
            if a.num and b.num then return a.num < b.num end
            return a.num ~= nil
        end
        return a.order < b.order
    end)
    local w = wing and ns.WingInfo(instanceID, wing)
    if w then -- a wing of a shared map (Lower/Upper Blackrock Spire ...): only its own bosses
        local mine = {}
        local floorSet
        if w.floors then
            floorSet = {}
            for _, id in ipairs(w.floors) do floorSet[id] = true end
        end
        for _, b in ipairs(out) do
            if w.bosses[b.name] then
                if floorSet and b.floor and not floorSet[tonumber(b.floor)] then
                    -- positioned on a map this wing does not show: list it without a pin until it is recorded on one of the wing's maps
                    local c = {}
                    for k, v in pairs(b) do c[k] = v end
                    c.floor, c.x, c.y = nil, nil, nil
                    b = c
                end
                mine[#mine + 1] = b
            end
        end
        return mine
    end
    return out
end

-- Boss list with the positions of the map style in use: the stitched floor takes the positions recorded on it (this session's DungeonMapDB.manualAlt, then the
-- shipped ns.BossesStitched), else the painted position carried over and flagged approximate (the tooltip says so).
function ns.GetBosses(instanceID, difficultyID, wing)
    local list = baseBosses(instanceID, difficultyID, wing)
    if not ns.StitchedActive(instanceID) then return list end
    local sfs = ns.StitchedFloors(instanceID)
    local sf = sfs[1]
    local onStitched = {}
    for _, f in ipairs(sfs) do onStitched[f.uiMapID] = true end
    local mine = DungeonMapDB.manualAlt and DungeonMapDB.manualAlt[instanceID]
    local shipped = ns.BossesStitched and ns.BossesStitched[instanceID]
    local out = {}
    for i, b in ipairs(list) do
        local c = {}
        for k, v in pairs(b) do c[k] = v end
        local r = (mine and mine[b.name]) or (shipped and shipped[b.name])
        if r then
            c.floor, c.x, c.y, c.recorded, c.approx = r.floor, r.x, r.y, true, nil
        elseif b.x and onStitched[tonumber(b.floor)] then
            c.recorded = true -- (recorded on a tile floor as the dungeon's own position: it stays)
        elseif b.x and sf.from and paintedFloorOf(instanceID, tonumber(b.floor)) then -- a position on any painted floor of the dungeon (all share the world frame)
            local fx, fy = ns.PaintedToStitched(sf, paintedFloorOf(instanceID, tonumber(b.floor)), b.x, b.y)
            c.floor, c.x, c.y, c.recorded, c.approx = sf.uiMapID, fx, fy, nil, fx ~= nil or nil
        else
            c.floor, c.x, c.y, c.recorded = nil, nil, nil, nil
        end
        out[i] = c
    end
    return out
end

-- The game only fills its saved-instance list when asked (the Raid Info frame asks): ask when a map opens, at most every 20 seconds.
-- The answer arrives as UPDATE_INSTANCE_INFO (Core.lua), which redraws the sidebar.
local lastAsk = 0
function ns.RequestLockouts()
    if not RequestRaidInfo then return end
    local now = GetTime and GetTime() or 0
    if now - lastAsk < 20 then return end
    lastAsk = now
    pcall(RequestRaidInfo)
end

-- The game refuses entry after 5 new instances in an hour ("You have entered too many instances lately"). It has no call that says how many you have used,
-- so they are counted here. An entry counts when it is a NEW instance: walking back into one you have not reset (and were in within the last hour) does
-- not. A reset ("<Dungeon> has been reset", Core.lua) makes the next entry a new instance, as does an hour away from it. Not for a /reload or a login
-- inside, not for a floor change. DungeonMapDB is account-wide, so every character on the account shares the log (the game's limit is account-wide too);
-- entries older than two hours are dropped. Each entry also keeps when you left (`out`), so a refusal can show whether the game counts from entry or from leaving. Needs an in-game check (OQ-028): what the game counts exactly.
local ENTRY_WINDOW, LIMIT = 3600, 5
local function nowSec() return (GetServerTime and GetServerTime()) or time() end

function ns.NoteInstanceEntry(initialLogin, reloadingUi)
    local t = nowSec()
    DungeonMapDB.entryAt = DungeonMapDB.entryAt or {} -- [mapID] = last time we were inside it: the instance is still "ours" for an hour after that (NOT `runs`: that is the list of finished runs, D-099)
    local okI, inInstance, kind = pcall(IsInInstance)
    if not okI or not inInstance or (kind ~= "party" and kind ~= "raid") then
        if ns.currentInstance then
            DungeonMapDB.entryAt[ns.currentInstance] = t -- just walked out
            local list = DungeonMapDB.entries or {}
            for i = #list, 1, -1 do
                if list[i].id == ns.currentInstance then
                    if not list[i].out then list[i].out = t end
                    break
                end
            end
        end
        ns.currentInstance = nil
        return
    end
    local okN, _, _, _, _, _, _, _, mapID = pcall(GetInstanceInfo)
    mapID = okN and tonumber(mapID) or 0
    local was = ns.currentInstance
    ns.currentInstance = mapID
    if initialLogin or reloadingUi or was == mapID then DungeonMapDB.entryAt[mapID] = t return end
    local last = DungeonMapDB.entryAt[mapID]
    DungeonMapDB.entryAt[mapID] = t
    if last and t - last < ENTRY_WINDOW then return end -- back into the same, not reset instance
    local list = DungeonMapDB.entries or {}
    DungeonMapDB.entries = list
    list[#list + 1] = { t = t, id = mapID }
    while list[1] and (t - list[1].t > 2 * ENTRY_WINDOW or #list > 40) do table.remove(list, 1) end
    if ns.ViewShown and ns.ViewShown() then C_Timer.After(0.5, function() ns.RefreshMap() end) end
end

-- "<Dungeon> has been reset": the next entry is a new instance
function ns.NoteInstanceReset(mapID)
    if DungeonMapDB and DungeonMapDB.entryAt then DungeonMapDB.entryAt[mapID] = nil end
end

local function recentEntries()
    local t, out = nowSec(), {}
    for _, e in ipairs(DungeonMapDB and DungeonMapDB.entries or {}) do
        if t - e.t < ENTRY_WINDOW then out[#out + 1] = e end
    end
    return out
end

-- The game just refused entry for "too many instances": the line says so for an hour
function ns.NoteInstanceLimitHit()
    local t = nowSec()
    if DungeonMapDB.limitHit and t - DungeonMapDB.limitHit.at < 5 then return end -- the same refusal seen by more than one event
    DungeonMapDB.limitHitAt = t
    -- evidence for OQ-028: how many instances we had counted by entry time and by leaving time (still inside counts as not left)
    local byEntry, byExit = 0, 0
    for _, e in ipairs(DungeonMapDB.entries or {}) do
        if t - e.t < ENTRY_WINDOW then byEntry = byEntry + 1 end
        if not e.out or t - e.out < ENTRY_WINDOW then byExit = byExit + 1 end
    end
    DungeonMapDB.limitHit = { at = t, byEntry = byEntry, byExit = byExit }
    ns.Print(format("The game refused entry. New instances counted in the last hour: %d by entry time, %d by leaving time (the limit is 5; please tell the maintainer both numbers).", byEntry, byExit))
    if ns.ViewShown and ns.ViewShown() then ns.RefreshMap() end
end

-- The line under the lockout line, or nil when there is nothing worth saying (no new instance in the last hour and no recent refusal)
function ns.InstanceLimitText()
    local recent, t = recentEntries(), nowSec()
    local hit = DungeonMapDB and DungeonMapDB.limitHitAt
    local refused = hit and t - hit < ENTRY_WINDOW
    if #recent == 0 and not refused then return nil end
    local frees = recent[1] and math.max(1, math.ceil((recent[1].t + ENTRY_WINDOW - t) / 60))
    if #recent >= LIMIT or refused then
        return format("|cffff4040Instance limit|r  %d of %d new instances this hour%s", #recent, LIMIT, frees and format(", next slot in %d min", frees) or ", the game refused you")
    end
    return format("|cff9a9a9a%d of %d new instances this hour|r", #recent, LIMIT)
end

-- Saved lockout of a dungeon/raid, if the game reports one: { reset = seconds, killed = n, total = n, bosses = { [name] = true } }.
-- Matched by the game's instance id (the 14th value) or by name.
function ns.GetLockout(instanceID)
    local dungeonName = ns.Dungeons[instanceID] and ns.Dungeons[instanceID].name
    local ok, res = pcall(function()
        for i = 1, (GetNumSavedInstances() or 0) do
            local name, _, reset, _, locked, extended, _, _, _, _, numEncounters, progress, _, savedID = GetSavedInstanceInfo(i)
            if (name == dungeonName or savedID == instanceID) and reset and reset > 0 and (locked or extended) ~= false then
                local lock = { reset = reset, killed = progress or 0, total = numEncounters or 0, bosses = {} }
                for e = 1, (numEncounters or 0) do
                    local bossName, _, isKilled = GetSavedInstanceEncounterInfo(i, e)
                    if bossName and isKilled then lock.bosses[bossName] = true end
                end
                return lock
            end
        end
    end)
    return ok and res or nil
end

-- Defeated in the current run (BOSS_KILL, remembered until reset) or in a saved lockout.
function ns.IsKilled(boss, instanceID)
    local rec = ns.GetRunKills and ns.GetRunKills(instanceID)
    if rec and (rec.ids[boss.id] or (ns.NormName and rec.names[ns.NormName(boss.name)])) then return true end
    local lock = ns.GetLockout(instanceID)
    if not lock then return false end
    if lock.bosses[boss.name] or (boss.client and lock.bosses[boss.client]) then return true end
    -- the client's name may differ in case or punctuation from ours ("Sylvestris Dusksong" / "Sylvestris and Stormwraith" still needs an alias: boss.client)
    local want, alt = ns.NormName(boss.name), boss.client and ns.NormName(boss.client)
    for n in pairs(lock.bosses) do
        local k = ns.NormName(n)
        if k == want or (alt and k == alt) then return true end
    end
    return false
end

-- Faction-only boss drops: only the player's own faction's version is shown (both are kept in Data/Loot.lua).
local FACTION_ITEMS = { [18422] = "Horde", [18423] = "Alliance" } -- Head of Onyxia (quests 7490 / 7495)

-- Loot for a boss: { {itemID, forever(0/1), dropPercent|nil}, ... } or nil. Data/Loot.lua is generated from AtlasLoot Forever.
function ns.GetLoot(instanceID, bossName)
    local d = ns.Loot and ns.Loot[instanceID]
    local list = d and d[bossName]
    if not list then return nil end
    local ok, faction = pcall(UnitFactionGroup, "player")
    if not ok or (faction ~= "Alliance" and faction ~= "Horde") then return list end
    local filtered
    for i, e in ipairs(list) do
        local want = FACTION_ITEMS[e[1]]
        if want and want ~= faction then
            if not filtered then
                filtered = {}
                for j = 1, i - 1 do filtered[j] = list[j] end
            end
        elseif filtered then
            filtered[#filtered + 1] = e
        end
    end
    return filtered or list
end

-- The quests tied to a boss (or "Trash"): the item one of them asks for drops from it, the item that starts one drops from it, or one asks for its kill.
-- Data/QuestSources.lua (tools/gen_quest_sources.py). Only quests this character can take and has not done. Each: { q = quest row, item, kind, mobs, active }.
function ns.BossQuestSources(instanceID, bossName)
    local d = ns.QuestSources and ns.QuestSources[instanceID]
    local list = d and d[bossName]
    local out = {}
    for _, e in ipairs(list or {}) do
        local q = ns.QuestById and ns.QuestById(instanceID, e.q)
        if q and not (ns.QuestHiddenReason and ns.QuestHiddenReason(q)) and not ns.QuestIsDone(q.id) then
            out[#out + 1] = { q = q, item = e.item, kind = e.kind, mobs = e.mobs, active = ns.QuestIsActive(q.id) }
        end
    end
    return out
end

-- "Quest: <title> (drops here)" / "(starts a quest)" / "(kill it)" for a BossQuestSources entry
function ns.QuestSourceText(s)
    local how = s.kind == "kill" and "kill it" or (s.kind == "start" and "its drop starts the quest" or "drops the quest item")
    return format("Quest: %s (%s)", ns.QuestTitle(s.q), how)
end

-- Ability spell IDs for a boss ({ spellID, ... }) or nil. Data/Abilities.lua is generated from CMaNGOS classic-db; names, icons and
-- descriptions come from the client at runtime. Forever-new bosses have none (the panel shows a fallback text).
function ns.GetAbilities(instanceID, bossName)
    local d = ns.Abilities and ns.Abilities[instanceID]
    return d and d[bossName]
end

-- A boss's level as text: "33", "19-20" (a range) or "??" (the skull: a boss far above a level 60). nil when the level is not known.
-- Data/BossLevels.lua (AtlasLoot Forever, then data/manual/boss_levels.csv).
function ns.BossLevelText(instanceID, bossName)
    local d = ns.BossLevels and ns.BossLevels[instanceID]
    local v = d and d[bossName]
    if not v then return nil end
    if type(v) == "table" then return v[1] == v[2] and tostring(v[1]) or format("%d-%d", v[1], v[2]) end
    if v >= 900 then return "??" end
    return tostring(v)
end

function ns.IsRare(instanceID, bossName)
    local r = ns.Rares and ns.Rares[instanceID]
    return r and r[bossName] or false
end

-- Floor markers (entrance, exit, stairs, portal): authored with /dm edit, shipped in Data/Markers.lua, plus the ones recorded locally.
ns.MARKER_ORDER = { "entrance", "exit", "up", "down", "left", "right", "portal", "flight", "trigger", "queststart", "questend", "questitem", "trainer", "vendor", "repair", "npc" }
-- the game's own door icons show direction: up / down are used for stairs, left / right as plain direction markers
ns.MARKER_KINDS = {
    entrance = { label = "Entrance", atlas = "Dungeon", color = { 0.55, 1, 0.55 }, scale = 1.6 }, -- the artwork has a lot of empty margin: drawn bigger
    exit = { label = "Exit", atlas = "poi-door", color = { 1, 0.5, 0.4 } },
    up = { label = "Stairs up", atlas = "poi-door-up", fallback = "poi-door-arrow-up", color = { 1, 1, 1 } },
    down = { label = "Stairs down", atlas = "poi-door-down", fallback = "poi-door-arrow-down", color = { 1, 1, 1 } },
    left = { label = "Left", atlas = "poi-door-left", fallback = "poi-door-arrow-up", fallbackRotation = math.pi / 2, color = { 1, 1, 1 } },
    right = { label = "Right", atlas = "poi-door-right", fallback = "poi-door-arrow-up", fallbackRotation = -math.pi / 2, color = { 1, 1, 1 } },
    portal = { label = "Portal", atlas = "worldquest-icon-dungeon", color = { 0.8, 0.6, 1 } },
    -- a flight master / flight path (D-102): unlike the other markers it can be linked to any number of other flight paths (the way back to the entrance after a
    -- wing, the way on to the next one). Its label is the name or destination. The game's own flight-point icon, a mount icon if this client lacks it.
    flight = { label = "Flight path", labelled = true, multiLink = true, atlases = { "TaxiNode_Neutral", "FlightMaster", "flightpath" },
        icon = "Interface\\Icons\\Ability_Mount_Gryphon_01", color = { 1, 1, 1 }, scale = 0.9 },
    -- something you have to use or kill to start a boss (a statue, a brazier, a gong, a pack of mobs): tied to a boss, with a short label
    -- quests (D-077): where a quest starts / ends / where its item or mob is inside the dungeon; tied to a quest id, drawn like the world map's quest marker
    queststart = { label = "Quest start", quest = "start", color = { 1, 1, 1 }, scale = 0.9 },
    questend = { label = "Quest hand-in", quest = "end", color = { 1, 1, 1 }, scale = 0.9 },
    questitem = { label = "Quest item", quest = "item", color = { 1, 1, 1 }, scale = 0.7 },
    -- NPCs that serve you inside the dungeon (a profession trainer, a vendor, a repair vendor, anything else useful): the label is "Name: what they do".
    -- `atlases` are tried in order (the first one this client has), then `icon`, a client icon file, so a missing atlas never leaves a blank marker.
    trainer = { label = "Trainer", npc = true, atlases = { "Class", "Profession", "poi-workorders" }, icon = "Interface\\Icons\\INV_Misc_Book_09", color = { 1, 1, 1 }, scale = 0.8 },
    vendor = { label = "Vendor", npc = true, atlases = { "Vendor", "Reagents", "Banker" }, icon = "Interface\\Icons\\INV_Misc_Coin_01", color = { 1, 1, 1 }, scale = 0.8 },
    repair = { label = "Repair", npc = true, atlases = { "Repair", "Anvil" }, icon = "Interface\\Icons\\Trade_BlackSmithing", color = { 1, 1, 1 }, scale = 0.8 },
    npc = { label = "Other NPC", npc = true, atlases = { "Innkeeper", "Mailbox", "Banker" }, icon = "Interface\\Icons\\INV_Misc_Note_01", color = { 1, 1, 1 }, scale = 0.8 },
    trigger = { label = "Trigger", texture = "Interface\\AddOns\\DungeonCrawlerForever\\Art\\trigger_gear", color = { 1, 0.85, 0.4 }, scale = 0.55 },
}
-- Can a marker of this kind have more than one link? (flight paths)
function ns.MarkerMultiLink(kind)
    local k = kind and ns.MARKER_KINDS[kind]
    return k and k.multiLink or false
end

-- names used briefly in earlier builds
ns.MARKER_ALIASES = { arrow_up = "up", arrow_down = "down", arrow_left = "left", arrow_right = "right" }

-- A quest marker is shown to the characters the quest is for, until they have done it (start: until it is in the log; hand-in and item: while it is
-- in the log). Edit mode shows all of them.
local function questMarkerShown(m, instanceID)
    local kind = ns.MARKER_KINDS[m.kind]
    if not (kind and kind.quest) then return true end
    if DungeonMapDB and DungeonMapDB.questMarkersHidden and not ns.editing then return false end -- the map's Hide quests button
    if ns.editing or (DungeonMapDB and DungeonMapDB.questMarkersAll) then return true end -- (/dm questmarkers: show them all, to check what was placed)
    local q = m.quest and ns.QuestById and ns.QuestById(instanceID, m.quest)
    if not q then return true end
    if ns.QuestHiddenReason and ns.QuestHiddenReason(q) then return false end
    if ns.QuestIsDone(q.id) then return false end
    if kind.quest == "start" then return not ns.QuestIsActive(q.id) end
    return ns.QuestIsActive(q.id)
end

-- Does the dungeon have quest markers at all (shipped or recorded)? Decides whether the map shows the Hide quests / Show quests button.
function ns.HasQuestMarkers(instanceID)
    local function any(floors)
        for _, list in pairs(floors or {}) do
            for _, m in pairs(list) do
                local kind = ns.MARKER_KINDS[m.kind]
                if kind and kind.quest then return true end
            end
        end
    end
    return any(ns.Markers and ns.Markers[instanceID]) or any(DungeonMapDB and DungeonMapDB.markers and DungeonMapDB.markers[instanceID]) or false
end

local function baseMarkers(instanceID, floorUiMapID)
    local out = {}
    local gen = ns.Markers and ns.Markers[instanceID] and ns.Markers[instanceID][floorUiMapID]
    local db = DungeonMapDB and DungeonMapDB.markers and DungeonMapDB.markers[instanceID] and DungeonMapDB.markers[instanceID][floorUiMapID]
    local removed = DungeonMapDB and DungeonMapDB.markerRemovals or {}
    for _, m in ipairs(gen or {}) do
        local gone = false
        for _, r in ipairs(removed) do -- a shipped marker the maintainer removed in game, until the next import deletes it from the data
            if r.instance == instanceID and r.floor == floorUiMapID and r.kind == m.kind and r.quest == m.quest and math.abs(r.x - m.x) < 0.004 and math.abs(r.y - m.y) < 0.004 then gone = true end
        end
        local label = m.label
        for _, d in ipairs(db or {}) do -- a label edited in game (a recorded copy on the same spot) wins until the next import puts it into the data
            if d.kind == m.kind and d.quest == m.quest and math.abs(d.x - m.x) < 0.004 and math.abs(d.y - m.y) < 0.004 and d.label then label = d.label end
        end
        if not gone and questMarkerShown(m, instanceID) then out[#out + 1] = { kind = m.kind, x = m.x, y = m.y, boss = m.boss, label = label, quest = m.quest, instance = instanceID, floor = floorUiMapID } end
    end
    for i, m in ipairs(db or {}) do
        local dup = false
        for _, g in ipairs(gen or {}) do
            if g.kind == m.kind and g.quest == m.quest and math.abs(g.x - m.x) < 0.004 and math.abs(g.y - m.y) < 0.004 then dup = true end
        end
        if not dup and questMarkerShown(m, instanceID) then out[#out + 1] = { kind = m.kind, x = m.x, y = m.y, boss = m.boss, label = m.label, quest = m.quest, db = true, idx = i, instance = instanceID, floor = floorUiMapID } end
    end
    return out
end

-- Markers of a stitched floor: the ones recorded on it; while there are none, the painted floor's markers carried over (read only, approximate).
-- Where a point of a painted floor (x, y fractions) lies on the stitched floor `sf`, as a function (nil when there is no way to tell):
--   * the painted floor has a world frame and the stitched one a placement: the exact transform (PaintedToStitched);
--   * else, with at least three bosses that have a position on both maps: a least-squares affine fit through them (community art has no world frame);
--   * else (first painted floor only) the same fractions: a starting point the maintainer moves, flagged approximate.
local function solve3(rows, ys)
    local m = {}
    for i = 1, 3 do
        m[i] = {}
        for j = 1, 3 do local t = 0; for _, r in ipairs(rows) do t = t + r[i] * r[j] end; m[i][j] = t end
        local t = 0; for k, r in ipairs(rows) do t = t + r[i] * ys[k] end; m[i][4] = t
    end
    for i = 1, 3 do
        local piv = i
        for k = i + 1, 3 do if math.abs(m[k][i]) > math.abs(m[piv][i]) then piv = k end end
        m[i], m[piv] = m[piv], m[i]
        if math.abs(m[i][i]) < 1e-9 then return nil end
        for k = i + 1, 3 do
            local f = m[k][i] / m[i][i]
            for j = i, 4 do m[k][j] = m[k][j] - f * m[i][j] end
        end
    end
    local x = {}
    for i = 3, 1, -1 do
        local t = m[i][4]
        for j = i + 1, 3 do t = t - m[i][j] * x[j] end
        x[i] = t / m[i][i]
    end
    return x
end
local function stitchedMapper(instanceID, sf, pf, first)
    if pf.bounds and sf.from then return function(x, y) return ns.PaintedToStitched(sf, pf, x, y) end end
    local rows, xs, ys = {}, {}, {}
    local mine = DungeonMapDB and DungeonMapDB.manualAlt and DungeonMapDB.manualAlt[instanceID]
    local shipped = ns.BossesStitched and ns.BossesStitched[instanceID]
    for _, b in ipairs(baseBosses(instanceID, nil, nil)) do
        local r = (mine and mine[b.name]) or (shipped and shipped[b.name])
        if r and r.floor == sf.uiMapID and b.x and tonumber(b.floor) == pf.uiMapID then
            rows[#rows + 1] = { b.x, b.y, 1 }; xs[#xs + 1] = r.x; ys[#ys + 1] = r.y
        end
    end
    if #rows >= 3 then
        local ax, ay = solve3(rows, xs), solve3(rows, ys)
        if ax and ay then
            return function(x, y)
                local fx, fy = ax[1] * x + ax[2] * y + ax[3], ay[1] * x + ay[2] * y + ay[3]
                if fx < -0.05 or fx > 1.05 or fy < -0.05 or fy > 1.05 then return nil end
                return math.min(1, math.max(0, fx)), math.min(1, math.max(0, fy))
            end
        end
    end
    if first then return function(x, y) return x, y end end
end

function ns.GetMarkers(instanceID, floorUiMapID)
    local out = baseMarkers(instanceID, floorUiMapID)
    local sf = ns.StitchedActive(instanceID) and ns.StitchedFloors(instanceID)[1]
    local adopted = DungeonMapDB and DungeonMapDB.markersAdopted and DungeonMapDB.markersAdopted[instanceID] and DungeonMapDB.markersAdopted[instanceID][floorUiMapID]
    if not sf or sf.uiMapID ~= floorUiMapID or adopted then return out end
    if #out > 0 and sf.from then return out end -- (a floor with a world frame that has markers of its own keeps just those, as before)
    local carried, firstPainted = {}, true
    local have = {}
    for _, m in ipairs(out) do have[m.kind .. "/" .. tostring(m.quest)] = true end
    for _, src in ipairs({ ns.ArtCustom and ns.ArtCustom[instanceID] or {}, ns.ArtData[instanceID] or {} }) do
        for _, pf in ipairs(src) do
            local map = stitchedMapper(instanceID, sf, pf, firstPainted)
            firstPainted = false
            if map then
                for _, m in ipairs(baseMarkers(instanceID, pf.uiMapID)) do
                    local fx, fy = map(m.x, m.y)
                    if fx and not (m.kind == "entrance" and have["entrance/nil"]) then
                        local c = {}
                        for k, v in pairs(m) do c[k] = v end
                        c.x, c.y, c.floor, c.db, c.idx, c.approx = fx, fy, sf.uiMapID, nil, nil, true
                        carried[#carried + 1] = c
                    end
                end
            end
        end
    end
    if ns.editing and #carried > 0 then
        -- in edit mode the carried-over markers become the floor's own recorded markers: they can be moved and removed like any other (otherwise a door the painted map
        -- has, and the stitched map does not need, stayed on it for good); from then on the floor keeps its own set
        DungeonMapDB.markers = DungeonMapDB.markers or {}
        DungeonMapDB.markers[instanceID] = DungeonMapDB.markers[instanceID] or {}
        local list = DungeonMapDB.markers[instanceID][floorUiMapID] or {}
        DungeonMapDB.markers[instanceID][floorUiMapID] = list
        for _, c in ipairs(carried) do list[#list + 1] = { kind = c.kind, x = c.x, y = c.y, boss = c.boss, label = c.label, quest = c.quest } end
        DungeonMapDB.markersAdopted = DungeonMapDB.markersAdopted or {}
        DungeonMapDB.markersAdopted[instanceID] = DungeonMapDB.markersAdopted[instanceID] or {}
        DungeonMapDB.markersAdopted[instanceID][floorUiMapID] = true
        return baseMarkers(instanceID, floorUiMapID)
    end
    for _, c in ipairs(carried) do out[#out + 1] = c end
    return out
end

-- Floor links: two markers (any icon) on different floors that lead to each other. Shipped in Data/Markers.lua (ns.MarkerLinks),
-- plus links recorded in game (DungeonMapDB.markerLinks) and removals (DungeonMapDB.linkRemovals) until the next import.
local LINK_TOL = 0.006
local function near(f1, x1, y1, f2, x2, y2) return f1 == f2 and math.abs(x1 - x2) < LINK_TOL and math.abs(y1 - y2) < LINK_TOL end

local function linkRemoved(instanceID, l)
    for _, r in ipairs(DungeonMapDB and DungeonMapDB.linkRemovals or {}) do
        if r.instance == instanceID and ((near(r.fa, r.xa, r.ya, l.fa, l.xa, l.ya) and near(r.fb, r.xb, r.yb, l.fb, l.xb, l.yb))
            or (near(r.fa, r.xa, r.ya, l.fb, l.xb, l.yb) and near(r.fb, r.xb, r.yb, l.fa, l.xa, l.ya))) then return true end
    end
end

-- the floors of an instance that the addon shows (all wings): links on other floors (a dungeon that now has an overview map) do not count
local function shownFloorSet(instanceID)
    local set = {}
    noTileSwap, styleIgnored = true, true -- the floors that count are the community ones, whatever the check tool shows
    for _, w in ipairs(ns.GetWings(instanceID) or { { wing = nil } }) do
        for _, fl in ipairs(ns.GetFloors(instanceID, w.wing) or {}) do set[fl.uiMapID] = true end
    end
    noTileSwap, styleIgnored = false, false
    for _, fl in ipairs(ns.StitchedFloors(instanceID) or {}) do set[fl.uiMapID] = true end -- both styles' floors count
    return set
end

ns.ShownFloorSet = shownFloorSet

-- All links of an instance as { fa, xa, ya, fb, xb, yb, db = true if recorded in game }
function ns.GetLinks(instanceID)
    local out = {}
    local shown = shownFloorSet(instanceID)
    for _, l in ipairs(ns.MarkerLinks and ns.MarkerLinks[instanceID] or {}) do
        if not linkRemoved(instanceID, l) and shown[l.fa] and shown[l.fb] then out[#out + 1] = l end
    end
    local shipped = #out
    for i, l in ipairs(DungeonMapDB and DungeonMapDB.markerLinks and DungeonMapDB.markerLinks[instanceID] or {}) do
        local dup = false
        for j = 1, shipped do -- already imported: the shipped copy wins
            local g = out[j]
            if (near(g.fa, g.xa, g.ya, l.fa, l.xa, l.ya) and near(g.fb, g.xb, g.yb, l.fb, l.xb, l.yb))
                or (near(g.fa, g.xa, g.ya, l.fb, l.xb, l.yb) and near(g.fb, g.xb, g.yb, l.fa, l.xa, l.ya)) then dup = true end
        end
        if not dup and shown[l.fa] and shown[l.fb] then out[#out + 1] = { fa = l.fa, xa = l.xa, ya = l.ya, fb = l.fb, xb = l.xb, yb = l.yb, db = true, idx = i } end
    end
    return out
end

-- The other ends of all the links that start at the marker (floor, x, y), in the order the links were made: { { floor, x, y, link }, ... }. A flight path can have
-- several; every other marker has at most one.
function ns.GetLinkTargets(instanceID, floor, x, y)
    local out = {}
    for _, l in ipairs(ns.GetLinks(instanceID)) do
        if near(l.fa, l.xa, l.ya, floor, x, y) then out[#out + 1] = { floor = l.fb, x = l.xb, y = l.yb, link = l }
        elseif near(l.fb, l.xb, l.yb, floor, x, y) then out[#out + 1] = { floor = l.fa, x = l.xa, y = l.ya, link = l } end
    end
    return out
end

-- The other end of the (first) link that starts at the marker (floor, x, y), or nil: { floor, x, y, link }
function ns.GetLinkTarget(instanceID, floor, x, y)
    return ns.GetLinkTargets(instanceID, floor, x, y)[1]
end

-- Letters for the links of an instance: A for the first link made, B for the next ... (the order they were recorded in; shipped links first, in
-- the order of data/manual/marker_links.csv, then the ones recorded in game). Both ends of a link carry the same letter.
-- Each wing counts on its own (Upper Blackrock Spire starts at A again), and so does each map style (the stitched map starts at A). Returns a list of { letter, link }.
-- the spots of the flight paths of an instance (shipped and recorded); empty when it has none
local function flightSpots(instanceID)
    local spots = {}
    local function scan(floors)
        for fl, list in pairs(floors or {}) do
            for _, m in pairs(list) do
                if ns.MarkerMultiLink(m.kind) then spots[#spots + 1] = { f = fl, x = m.x, y = m.y } end
            end
        end
    end
    scan(ns.Markers and ns.Markers[instanceID])
    scan(DungeonMapDB and DungeonMapDB.markers and DungeonMapDB.markers[instanceID])
    return spots
end

function ns.LinkLetters(instanceID)
    local spots = flightSpots(instanceID)
    local function isFlight(l) -- a link that joins flight paths has no letter: a flight path has many, and the letters pair up stairs and doors
        for _, sp in ipairs(spots) do
            if near(l.fa, l.xa, l.ya, sp.f, sp.x, sp.y) or near(l.fb, l.xb, l.yb, sp.f, sp.x, sp.y) then return true end
        end
        return false
    end
    local wingOf = {}
    for _, w in ipairs(ns.GetWings(instanceID) or { { wing = nil } }) do
        for _, fl in ipairs(ns.GetFloors(instanceID, w.wing) or {}) do wingOf[fl.uiMapID] = w.wing or 0 end
    end
    local stitchedFloor = {} -- the links on a stitched map count on their own: they start at A again, and the letters of the painted map's links stay as they were
    for _, fl in ipairs(ns.StitchedFloors(instanceID) or {}) do stitchedFloor[fl.uiMapID] = true end
    local count, list = {}, {}
    for _, l in ipairs(ns.GetLinks(instanceID)) do
        if not (#spots > 0 and isFlight(l)) then
            local key = (wingOf[l.fa] or 0) .. (stitchedFloor[l.fa] and "s" or "")
            count[key] = (count[key] or 0) + 1
            list[#list + 1] = { link = l, letter = string.char(65 + (count[key] - 1) % 26) }
        end
    end
    return list
end

-- The letter of the link that ends at the marker (floor, x, y), or nil.
function ns.LinkLetter(instanceID, floor, x, y)
    for _, e in ipairs(ns.LinkLetters(instanceID)) do
        local l = e.link
        if near(l.fa, l.xa, l.ya, floor, x, y) or near(l.fb, l.xb, l.yb, floor, x, y) then return e.letter end
    end
end


-- A stitched floor's picture was cropped to its dungeon (tools/gen_forever_art.py `cropYd`): positions recorded on the older, larger picture are fractions of that one,
-- so they are converted once, in the saved variables: x' = (x * W - x0) / w, y' = (y * H - y0) / h. FRAME_FIXES[floorUiMapID] = { instance, W, H, x0, y0, w, h }.
local FRAME_FIXES = {
    [929981] = { 2998, 1600, 1600, -400, 250, 2000, 830 }, -- Excavation Site: Wetlands: one tile more on the left, top and bottom tightened (the old picture lies 400 yd from the left and 250 yd from the top of the new one) (2026-12-28)
    [900331] = { 33, 323.6, 342.0, -19.05, -16.55, 348.4, 364.0 }, -- Shadowfang Keep: first the empty courtyard rectangle went, then four floors with Odo's room moved (2026-12-26)
    [903291] = { 329, 963.5, 879.7, -23.0, 0, 986.5, 904.0 }, -- Stratholme: the picture grew by the rendered streets (the city moved 23 yd right) (2026-12-26)
    [900361] = { 36, 348.1, 371.8, -117.4, -426.2, 940, 900 }, -- Deadmines: the mine-only picture -> the picture with the lagoon terrain (same scale, the mine moved by (117.4, 426.2) yd) (2026-12-25)
    [929991] = { 2999, 1600, 1600, 540, 740, 560, 640 }, -- Ruins of Lordaeron: the 3x3 tiles -> the walled city (2026-12-25)
}
function ns.MigrateFrames()
    local db = DungeonMapDB
    if not db then return end
    db.frameFixed = db.frameFixed or {}
    -- Stratholme was converted once to an in-between picture (streets drawn over the whole building, 1114.5 x 1032): those saves go on to the final one
    if db.frameFixed[903291] and not db.frameFixed["903291v2"] then
        local W, H, x0, y0, w, h = 1114.5, 1032.0, 128.0, 0, 986.5, 904.0
        local fid = 903291
        local function fx(x) return (x * W - x0) / w end
        local function fy(y) return (y * H - y0) / h end
        local inst = 329
        for _, r in pairs(db.manualAlt and db.manualAlt[inst] or {}) do if r.floor == fid then r.x, r.y = fx(r.x), fy(r.y) end end
        for _, m in ipairs(db.markers and db.markers[inst] and db.markers[inst][fid] or {}) do m.x, m.y = fx(m.x), fy(m.y) end
        for _, list in pairs(db.routes and db.routes[inst] or {}) do for _, p in ipairs(list) do if p.f == fid then p.x, p.y = fx(p.x), fy(p.y) end end end
        for _, arr in pairs(db.routesNamed and db.routesNamed[inst] or {}) do
            for _, e in ipairs(arr) do for _, p in ipairs(e.pts or {}) do if p.f == fid then p.x, p.y = fx(p.x), fy(p.y) end end end
        end
        for _, l in ipairs(db.markerLinks and db.markerLinks[inst] or {}) do
            if l.fa == fid then l.xa, l.ya = fx(l.xa), fy(l.ya) end
            if l.fb == fid then l.xb, l.yb = fx(l.xb), fy(l.yb) end
        end
        db.frameFixed["903291v2"] = true
    elseif not db.frameFixed[903291] then
        db.frameFixed["903291v2"] = true -- (the normal conversion below goes straight to the final picture)
    end
    -- Shadowfang Keep: saves already converted to the in-between picture (323.6 x 280) go on to the four-floor one
    if db.frameFixed[900331] and not db.frameFixed["900331v2"] then
        local fid, inst, W, H, x0, y0, w, h = 900331, 33, 323.6, 280.0, -19.05, -16.55, 348.4, 364.0
        local function fx(x) return (x * W - x0) / w end
        local function fy(y) return (y * H - y0) / h end
        for _, r in pairs(db.manualAlt and db.manualAlt[inst] or {}) do if r.floor == fid then r.x, r.y = fx(r.x), fy(r.y) end end
        for _, m in ipairs(db.markers and db.markers[inst] and db.markers[inst][fid] or {}) do m.x, m.y = fx(m.x), fy(m.y) end
        for _, list in pairs(db.routes and db.routes[inst] or {}) do for _, p in ipairs(list) do if p.f == fid then p.x, p.y = fx(p.x), fy(p.y) end end end
        for _, arr in pairs(db.routesNamed and db.routesNamed[inst] or {}) do
            for _, e in ipairs(arr) do for _, p in ipairs(e.pts or {}) do if p.f == fid then p.x, p.y = fx(p.x), fy(p.y) end end end
        end
        for _, l in ipairs(db.markerLinks and db.markerLinks[inst] or {}) do
            if l.fa == fid then l.xa, l.ya = fx(l.xa), fy(l.ya) end
            if l.fb == fid then l.xb, l.yb = fx(l.xb), fy(l.yb) end
        end
        db.frameFixed["900331v2"] = true
    elseif not db.frameFixed[900331] then
        db.frameFixed["900331v2"] = true
    end
    for fid, f in pairs(FRAME_FIXES) do
        if not db.frameFixed[fid] then
            local inst, W, H, x0, y0, w, h = unpack(f)
            local function fx(x) return (x * W - x0) / w end
            local function fy(y) return (y * H - y0) / h end
            local function pt(p, fk, xk, yk)
                if p and p[fk] == fid and type(p[xk]) == "number" then p[xk], p[yk] = fx(p[xk]), fy(p[yk]) end
            end
            for _, r in pairs(db.manualAlt and db.manualAlt[inst] or {}) do pt(r, "floor", "x", "y") end
            for _, list in pairs(db.markers and db.markers[inst] and db.markers[inst][fid] and { db.markers[inst][fid] } or {}) do
                for _, m in ipairs(list) do m.x, m.y = fx(m.x), fy(m.y) end
            end
            for _, list in pairs(db.routes and db.routes[inst] or {}) do for _, p in ipairs(list) do pt(p, "f", "x", "y") end end
            for _, arr in pairs(db.routesNamed and db.routesNamed[inst] or {}) do
                for _, e in ipairs(arr) do for _, p in ipairs(e.pts or {}) do pt(p, "f", "x", "y") end end
            end
            for _, l in ipairs(db.markerLinks and db.markerLinks[inst] or {}) do
                if l.fa == fid then l.xa, l.ya = fx(l.xa), fy(l.ya) end
                if l.fb == fid then l.xb, l.yb = fx(l.xb), fy(l.yb) end
            end
            db.frameFixed[fid] = true
        end
    end
end
