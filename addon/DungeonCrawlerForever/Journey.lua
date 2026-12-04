-- The quest journey: the open quests of a dungeon as an ordered list of steps, so a player knows what to do and where.
--   { kind = "pickup" | "handin" | "dungeon", place = zone name or ns.JOURNEY_DUNGEON, e = quest entry } in the order to walk them.
--
-- What decides the order (docs/DECISIONS.md D-084):
--   * availability: a quest can be picked up when its prerequisite is done; a quest that starts inside the dungeon (item drop, NPC inside, or a giver
--     with no outside place in the data) is never a pickup before the dungeon; pre-quests are handed in before the quests they unlock (rounds);
--   * place: every stop has a position in the world (Data/ZoneWorld.lua: the zone's world bounds), the dungeon entrance included. Inside a round the stops
--     are walked as the shortest path, and the walk before the dungeon ends near the entrance, the walk after it starts there. So the giver standing
--     next to the entrance is visited last, not first, and a capital far away is not visited twice.
-- Distances are straight lines in the continent's world coordinates (yards) and a fixed cost for changing continent: no flight paths or portals are known.
local _, ns = ...

ns.JOURNEY_DUNGEON = "\1dungeon"
local DUNGEON = ns.JOURNEY_DUNGEON
local CROSS = 9000 -- yards: what changing continent is worth (a boat or zeppelin and the walk to it)
local SAME_SPOT = 40 -- yards: stops this close are one stop
local AT_ENTRANCE = 250 -- yards: a giver this close to the dungeon entrance is the last stop before going in

local function zoneOf(s)
    if type(s) ~= "string" or s == "" then return "Unknown place" end
    return (s:match("([^,]+)$"):gsub("^%s+", ""))
end
ns.JourneyZone = zoneOf

-- ---- positions ----
-- a map point (percent on a zone map) in world coordinates, or nil
local function worldPoint(map, x, y)
    local z = ns.ZoneWorld and map and ns.ZoneWorld[map]
    if not (z and type(x) == "number" and type(y) == "number") then return nil end
    return { c = z.c, x = z.x1 - (y / 100) * (z.x1 - z.x0), y = z.y1 - (x / 100) * (z.y1 - z.y0) }
end

-- the middle of the zone named in the text ("Silverpine Forest, The Sepulcher": the first part that is a zone map), and that zone's name
local function zoneCenter(text)
    if type(text) ~= "string" then return nil end
    for part in text:gmatch("[^,]+") do
        local name = part:gsub("%b()", ""):gsub("^%s+", ""):gsub("%s+$", "")
        local id = ns.ZoneByName and ns.ZoneByName[name]
        if id then return worldPoint(id, 50, 50), ns.ZoneWorld[id].n end
    end
end

local function dist(a, b)
    if not a or not b then return 0 end -- an unknown place costs nothing: it stays where the order of the data puts it
    if a.c ~= b.c then return CROSS end
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end

-- where the dungeon is entered: its entrance on a zone map (the continent maps in Data/Entrances.lua are skipped)
function ns.JourneyEntrance(instanceID)
    for map, list in pairs(ns.Entrances or {}) do
        if ns.ZoneWorld and ns.ZoneWorld[map] then
            for _, en in ipairs(list) do
                if en.instance == instanceID then return worldPoint(map, en.x * 100, en.y * 100) end
            end
        end
    end
end

-- the name of the zone the entrance is in ("Desolace"), for stops described as "by the entrance"
local function entranceZoneName(instanceID)
    for map, list in pairs(ns.Entrances or {}) do
        local z = ns.ZoneWorld and ns.ZoneWorld[map]
        if z then
            for _, en in ipairs(list) do if en.instance == instanceID then return z.n end end
        end
    end
end

-- ---- the shortest walk through a set of stops ----
-- items: { loc = point or nil, ... } in the order of the data. start: where you are (nil = anywhere). ends: where you go next (a list of points, nearest counts;
-- nil = anywhere). Returns the items in walking order; stops at the same spot stay together, equal walks keep the order of the data.
local function tour(items, start, ends)
    if #items <= 1 then return items end
    local nodes = {}
    for _, it in ipairs(items) do
        local node
        for _, n in ipairs(nodes) do
            if (not it.loc and not n.loc) or (it.loc and n.loc and dist(it.loc, n.loc) < SAME_SPOT) then node = n break end
        end
        if not node then node = { loc = it.loc, items = {} }; nodes[#nodes + 1] = node end
        node.items[#node.items + 1] = it
    end
    local k = #nodes
    local d, first, last = {}, {}, {}
    for i = 1, k do
        d[i] = {}
        for j = 1, k do d[i][j] = i == j and 0 or dist(nodes[i].loc, nodes[j].loc) end
        first[i] = dist(start, nodes[i].loc)
        local best = 0
        if ends and #ends > 0 then
            best = math.huge
            for _, e in ipairs(ends) do best = math.min(best, dist(nodes[i].loc, e)) end
        end
        last[i] = best
    end
    local order
    if k <= 9 then
        -- exact: depth first with a cut when the walk so far is already longer than the best one
        local bestCost, bestOrder = math.huge, nil
        local used, path = {}, {}
        local function walk(depth, cost)
            if cost >= bestCost then return end
            if depth > k then
                local total = cost + last[path[k]]
                if total < bestCost - 1e-9 then bestCost = total; bestOrder = { unpack(path) } end
                return
            end
            for i = 1, k do
                if not used[i] then
                    used[i] = true; path[depth] = i
                    walk(depth + 1, cost + (depth == 1 and first[i] or d[path[depth - 1]][i]))
                    used[i] = false
                end
            end
        end
        walk(1, 0)
        order = bestOrder
    else
        -- many stops: nearest next from the best start, then 2-opt on the open path until it stops improving
        local used = {}
        order = {}
        local cur
        for step = 1, k do
            local pick, pc = nil, math.huge
            for i = 1, k do
                if not used[i] then
                    local c = step == 1 and first[i] + last[i] * 0.01 or d[cur][i]
                    if c < pc - 1e-9 then pick, pc = i, c end
                end
            end
            used[pick] = true; order[step] = pick; cur = pick
        end
        local function cost(o)
            local c = first[o[1]]
            for i = 2, k do c = c + d[o[i - 1]][o[i]] end
            return c + last[o[k]]
        end
        local best, improved = cost(order), true
        local rounds = 0
        while improved and rounds < 50 do
            improved = false; rounds = rounds + 1
            for i = 1, k - 1 do
                for j = i + 1, k do
                    local cand = { unpack(order) }
                    local a, b = i, j
                    while a < b do cand[a], cand[b] = cand[b], cand[a]; a = a + 1; b = b - 1 end
                    local c = cost(cand)
                    if c < best - 1e-9 then order, best, improved = cand, c, true end
                end
            end
        end
    end
    local out = {}
    for _, i in ipairs(order) do for _, it in ipairs(nodes[i].items) do out[#out + 1] = it end end
    return out
end

-- Improve a feasible walk: move one stop, or a block of two or three, to a better place in the walk while every stop still comes after the ones it needs
-- (acts[i].needs = list of acts that must come before it; hand-ins never directly follow their own pickup at the same spot: the quest needs doing in between).
-- start: where the walk begins (nil = anywhere), finish: where it must end up near (nil = anywhere).
local function improve(acts, start, finish)
    local n = #acts
    do -- (stops at the entrance go last to begin with)
        local front, back = {}, {}
        for _, a in ipairs(acts) do if a.late then back[#back + 1] = a else front[#front + 1] = a end end
        acts = {}
        for _, a in ipairs(front) do acts[#acts + 1] = a end
        for _, a in ipairs(back) do acts[#acts + 1] = a end
    end
    if n < 3 then return acts end
    local function cost(seq)
        local c, prev = 0, start
        for i = 1, n do
            local p = seq[i].loc
            if p then c = c + dist(prev, p); prev = p end
        end
        if finish then c = c + dist(prev, finish) end
        return c
    end
    local function lag(seq)
        local bad = 0
        for i = 2, n do
            local a, b = seq[i - 1], seq[i]
            if b.after == a and dist(a.loc, b.loc) < SAME_SPOT then bad = bad + 1 end
        end
        return bad
    end
    local function valid(seq)
        local sawLate = false
        for _, a in ipairs(seq) do -- a stop at the entrance itself comes last: after everything that is somewhere else
            if a.late then sawLate = true elseif sawLate then return false end
        end
        local pos = {}
        for i, a in ipairs(seq) do pos[a] = i end
        for i, a in ipairs(seq) do
            for _, need in ipairs(a.needs) do
                if pos[need] and pos[need] > i then return false end
            end
        end
        return true
    end
    local best, bestCost, bestLag = acts, cost(acts), lag(acts)
    for _ = 1, 8 do
        local improved = false
        for len = 1, 3 do
            local i = 1
            while i <= n - len + 1 do
                local seg, rest = {}, {}
                for k = 1, n do
                    if k >= i and k < i + len then seg[#seg + 1] = best[k] else rest[#rest + 1] = best[k] end
                end
                local pickCand, pickCost
                for at = 0, #rest do
                    if at ~= i - 1 then
                        local cand = {}
                        for k = 1, at do cand[#cand + 1] = rest[k] end
                        for _, a in ipairs(seg) do cand[#cand + 1] = a end
                        for k = at + 1, #rest do cand[#cand + 1] = rest[k] end
                        local c = cost(cand)
                        if c < bestCost - 1e-6 and (not pickCost or c < pickCost) and valid(cand) and lag(cand) <= bestLag then pickCand, pickCost = cand, c end
                    end
                end
                if pickCand then best, bestCost, bestLag, improved = pickCand, pickCost, lag(pickCand), true end
                i = i + 1
            end
        end
        if not improved then break end
    end
    return best
end

-- Is the part of the quest that is done inside the dungeon finished? The quest is ready to hand in, or (a quest with a part outside too) every log objective the
-- data names as a part inside (insideKey: "Vial of Earth Song Water") is done. Only for a quest in your log.
local function insideKeys(q)
    local k = q.insideKey
    if type(k) == "string" then return { k } end
    return k
end
function ns.QuestInsideDone(q, progress)
    progress = progress or ns.QuestProgress(q.id)
    if progress.ready then return true end
    local keys = insideKeys(q)
    if not keys then return false end
    for _, key in ipairs(keys) do
        local ok = false
        for _, o in ipairs(progress.objectives) do
            if o.done and o.text:find(key, 1, true) then ok = true break end
        end
        if not ok then return false end
    end
    return true
end
-- the objectives still open inside the dungeon, as text ("0/1 Vial of Earth Song Water"), or nil when the data does not say which are inside
function ns.QuestInsideLeft(q, progress)
    local keys = insideKeys(q)
    if not keys then return nil end
    local out = {}
    for _, o in ipairs((progress or ns.QuestProgress(q.id)).objectives) do
        if not o.done then
            for _, key in ipairs(keys) do
                if o.text:find(key, 1, true) then out[#out + 1] = o.text break end
            end
        end
    end
    return #out > 0 and table.concat(out, ", ") or nil
end

function ns.GetQuestJourney(instanceID)
    local list = ns.GetQuestEntries(instanceID)
    if not list then return nil end
    local flat, inSet, simDone, picked, todo = {}, {}, {}, {}, {}
    for _, e in ipairs(list) do
        if e.kind == "chain" then for _, st in ipairs(e.steps) do flat[#flat + 1] = st end else flat[#flat + 1] = e end
    end
    for _, e in ipairs(flat) do
        if not e.levelBlocked then -- a quest above your level is not asked for (D-094); it is in the Quests list with "Requires level N"
            inSet[e.q.id] = e
            if e.status == "done" then simDone[e.q.id] = true else todo[#todo + 1] = e end
            if e.status == "active" then picked[e.q.id] = true end
        end
    end
    local entrance = ns.JourneyEntrance(instanceID)

    -- where a quest is picked up / handed in: a point (nil = not known), the place name shown, and whether that is inside the dungeon
    local dname = ns.Dungeons[instanceID] and ns.Dungeons[instanceID].name or ""
    local ename = entranceZoneName(instanceID)
    local known = {} -- zone text -> a position of a quest in the same zone, for the quests of that zone that have none of their own
    for _, e in ipairs(flat) do
        local q = e.q
        local p = worldPoint(q.gmap, q.gx, q.gy)
        if p and q.giverZone then known[q.giverZone] = known[q.giverZone] or p end
        p = worldPoint(q.tmap, q.tx, q.ty)
        if p and q.turninZone then known[q.turninZone] = known[q.turninZone] or p end
    end
    local function describe(text, map, x, y)
        local p = worldPoint(map, x, y)
        if p then return p, ns.ZoneWorld[map].n, false end -- (the zone, not the part of it: "Rog'mar" and "Sunnyglade" are one stop in Riverglades)
        local first = (text:match("^%s*([^,]+)") or ""):gsub("%s+$", "")
        if first == dname or "The " .. first == dname or first == "The " .. dname then return entrance, DUNGEON, true end -- "Blackrock Depths, hidden ledge ..."
        if text:lower():find("entrance", 1, true) then return entrance, ename or zoneOf(text), false end -- "hiding in the hills by the entrance area"
        local c, zname = zoneCenter(text)
        return c or known[text], zname or zoneOf(text), false
    end
    local function startsInside(q) -- dropped by a mob in the dungeon, given by a NPC in it, or with no place outside in the data
        if q.where == "inside" or q.where == "item" or type(q.giverZone) ~= "string" or q.giverZone == "" then return true end
        local _, _, inside = describe(q.giverZone, q.gmap, q.gx, q.gy)
        return inside
    end
    local function pickWhere(q)
        if startsInside(q) then return entrance, DUNGEON, true end
        return describe(q.giverZone, q.gmap, q.gx, q.gy)
    end
    -- a hand-in with no zone of its own is at the giver, or inside the dungeon when it is another NPC or an object there
    local function endWhere(q)
        if q.turninZone and q.turninZone ~= "" then return describe(q.turninZone, q.tmap, q.tx, q.ty) end
        if q.turnin ~= nil and q.turnin ~= "" and q.turnin ~= q.giver and not q.pre then return entrance, DUNGEON, true end
        return pickWhere(q)
    end
    local function pickLoc(q) return (pickWhere(q)) end
    local function endLoc(q) return (endWhere(q)) end
    local function pickPlace(q) local _, place = pickWhere(q); return place end
    local function endPlace(q) local _, place = endWhere(q); return place end
    local function endsInside(q) local _, _, inside = endWhere(q); return inside end

    local steps, here = {}, nil
    local phase = {} -- the stops of the walk being planned: { kind, e, loc, place, needs = { stops that come before }, after = the pickup of the same quest }
    local function ready(e) local p = e.q.prereq; return not p or not inSet[p] or simDone[p] == true end
    local function emit(kind, group, placeOf, locOf, ends)
        local items = {}
        for _, e in ipairs(group) do items[#items + 1] = { e = e, loc = locOf(e.q) } end
        for _, it in ipairs(tour(items, here, ends)) do
            phase[#phase + 1] = { kind = kind, e = it.e, loc = it.loc, place = placeOf(it.e.q), needs = {} }
            if it.loc then here = it.loc end
        end
    end
    -- the planned walk becomes steps: each stop after the stops it needs, then the order is improved overall (improve above)
    local function flush(start, finish, entranceLast)
        local pickAt, handAt = {}, {}
        for _, a in ipairs(phase) do
            if a.kind == "pickup" then pickAt[a.e.q.id] = a elseif a.kind == "handin" then handAt[a.e.q.id] = a end
        end
        for _, a in ipairs(phase) do
            local q = a.e.q
            if a.kind == "handin" and pickAt[q.id] then a.needs[#a.needs + 1] = pickAt[q.id]; a.after = pickAt[q.id] end
            if a.kind == "pickup" and q.prereq and handAt[q.prereq] then a.needs[#a.needs + 1] = handAt[q.prereq] end
            -- (a pickup right at the entrance, of a quest nothing waits for, is the last stop before going in)
            if entranceLast and entrance and a.kind == "pickup" and a.loc and not q.pre and dist(a.loc, entrance) < AT_ENTRANCE then a.late = true end
        end
        for _, a in ipairs(improve(phase, start, finish)) do steps[#steps + 1] = { kind = a.kind, place = a.place, e = a.e } end
        phase = {}
    end
    local function locsOf(group, locOf)
        local out = {}
        for _, e in ipairs(group) do local p = locOf(e.q); if p then out[#out + 1] = p end end
        return out
    end
    local toEntrance = entrance and { entrance } or nil

    -- before the dungeon: rounds of pickups then hand-ins of the pre-quests, each unlocking the next round
    local rounds = {}
    for _ = 1, 30 do
        local pickups, hand = {}, {}
        for _, e in ipairs(todo) do
            local q = e.q
            if not simDone[q.id] and ready(e) then
                if not picked[q.id] and not startsInside(q) then
                    pickups[#pickups + 1] = e
                    picked[q.id] = true
                end
                if q.pre then hand[#hand + 1] = e end
            end
        end
        rounds[#rounds + 1] = { pickups = pickups, hand = hand }
        for _, e in ipairs(hand) do simDone[e.q.id] = true end
        if #hand == 0 then break end
    end
    for r, round in ipairs(rounds) do
        local nxt = rounds[r + 1]
        -- the walk ends where the next part starts: the hand-ins, then the next round's pickups, and after the last round the dungeon
        local afterPickups = #round.hand > 0 and locsOf(round.hand, endLoc) or toEntrance
        local afterHand = nxt and #nxt.pickups > 0 and locsOf(nxt.pickups, pickLoc) or toEntrance
        emit("pickup", round.pickups, pickPlace, pickLoc, afterPickups)
        emit("handin", round.hand, endPlace, endLoc, afterHand)
    end
    flush(nil, entrance, true)

    -- the dungeon: what is left and ready, in the order of the bosses that start or finish them
    local inDungeon, inSet2 = {}, {}
    local grew = true
    while grew do -- a quest picked up inside follows one done inside, so it stays in the same stop
        grew = false
        for _, e in ipairs(todo) do
            local q = e.q
            if not simDone[q.id] and not inSet2[q.id] and (ready(e) or (startsInside(q) and q.prereq and inSet2[q.prereq])) then
                inSet2[q.id] = true
                inDungeon[#inDungeon + 1] = e
                grew = true
            end
        end
    end
    do
        local bossAt = {}
        local d = ns.Dungeons[instanceID]
        local rank = {}
        for i, b in ipairs(d and d.bosses or {}) do if not b.trash then rank[b.name] = b.order or i end end
        for boss, srcs in pairs(ns.QuestSources and ns.QuestSources[instanceID] or {}) do
            for _, s in ipairs(srcs) do
                if rank[boss] and (not bossAt[s.q] or rank[boss] < bossAt[s.q]) then bossAt[s.q] = rank[boss] end
            end
        end
        local function at(e)
            if bossAt[e.q.id] then return bossAt[e.q.id] end
            local best, bestLen = nil, 0 -- a boss named in the objective text ("Kill Lord Cobrahn"): the longest name wins
            local obj = e.q.objective
            if type(obj) == "string" then
                for name, o in pairs(rank) do
                    if #name > bestLen and obj:find(name, 1, true) then best, bestLen = o, #name end
                end
            end
            return best or math.huge
        end
        local idx = {}
        for i, e in ipairs(inDungeon) do idx[e] = i end
        table.sort(inDungeon, function(a, b)
            local x, y = at(a), at(b)
            if x ~= y then return x < y end
            return idx[a] < idx[b]
        end)
        -- a quest never comes before the quest it needs
        local ordered, placed = {}, {}
        local pending = inDungeon
        while #pending > 0 do
            local rest, moved = {}, false
            for _, e in ipairs(pending) do
                local p = e.q.prereq
                if not p or not inSet2[p] or placed[p] then ordered[#ordered + 1] = e; placed[e.q.id] = true; moved = true
                else rest[#rest + 1] = e end
            end
            if not moved then for _, e in ipairs(rest) do ordered[#ordered + 1] = e end break end
            pending = rest
        end
        inDungeon = ordered
    end
    for _, e in ipairs(inDungeon) do
        -- a quest you have finished (ready to hand in) that is handed in outside has nothing left to do inside: only its hand-in is a step
        local finished = e.status == "active" and not endsInside(e.q) and ns.QuestInsideDone(e.q)
        if not finished then steps[#steps + 1] = { kind = "dungeon", place = DUNGEON, e = e } end
    end
    here = entrance

    -- after it: hand in what is handed in outside (a hand-in with no zone is done inside the dungeon: no trip afterwards), then what that unlocks
    local handOut = {}
    for _, e in ipairs(inDungeon) do
        if not endsInside(e.q) then handOut[#handOut + 1] = e end
    end
    for _, e in ipairs(inDungeon) do simDone[e.q.id] = true end
    local function readyGroup()
        local group = {}
        for _, e in ipairs(todo) do
            if not simDone[e.q.id] and ready(e) then group[#group + 1] = e end
        end
        return group
    end
    local nextGroup = readyGroup()
    emit("handin", handOut, endPlace, endLoc, #nextGroup > 0 and locsOf(nextGroup, pickLoc) or nil)
    for _ = 1, 30 do
        local group = nextGroup
        if #group == 0 then break end
        local pk = {}
        for _, e in ipairs(group) do
            if not picked[e.q.id] then pk[#pk + 1] = e; picked[e.q.id] = true end
        end
        emit("pickup", pk, pickPlace, pickLoc, locsOf(group, endLoc))
        for _, e in ipairs(group) do simDone[e.q.id] = true end
        emit("handin", group, endPlace, endLoc, nil)
        nextGroup = readyGroup()
    end
    -- anything still left (a prerequisite that never comes): listed last so no quest is missing
    local left = {}
    for _, e in ipairs(todo) do if not simDone[e.q.id] then left[#left + 1] = e end end
    emit("pickup", left, pickPlace, pickLoc, nil)
    flush(entrance, nil)
    -- (a debugging aid for tools/journey_dump.py and the tests: where each step is)
    ns._journeyLocs = { pickLoc = pickLoc, endLoc = endLoc, entrance = entrance }
    return steps
end

-- the straight-line walk of a journey, in yards (a continent change counts CROSS): to compare orders
function ns.JourneyTravel(instanceID, steps)
    ns.GetQuestJourney(instanceID) -- (sets the position functions for this instance)
    local L = ns._journeyLocs
    local total, here = 0, nil
    for _, s in ipairs(steps or {}) do
        local p
        if s.kind == "pickup" then p = L.pickLoc(s.e.q) elseif s.kind == "handin" then p = L.endLoc(s.e.q) else p = L.entrance end
        if p then total = total + dist(here, p); here = p end
    end
    return total
end

-- ---- steps you left out ("Skip step" in the tracker; per character) ----
-- The tracker leaves them out of what is next; the journey view keeps them, dimmed, with a Restore button, so both agree on the step you are on.
local function skipSet()
    DungeonMapDB.questSkip = DungeonMapDB.questSkip or {}
    local k = ((UnitName and UnitName("player")) or "?") .. "-" .. (GetRealmName and GetRealmName() or "?")
    DungeonMapDB.questSkip[k] = DungeonMapDB.questSkip[k] or {}
    return DungeonMapDB.questSkip[k]
end
function ns.StepSkipped(kind, id) return DungeonMapDB ~= nil and skipSet()[kind .. id] == true end
function ns.SkipStep(kind, id) skipSet()[kind .. id] = true end
function ns.UnskipStep(kind, id) skipSet()[kind .. id] = nil end
function ns.ClearSkippedSteps() -- every skipped step of this character
    local n = 0
    local set = skipSet()
    for k in pairs(set) do set[k] = nil; n = n + 1 end
    return n
end
