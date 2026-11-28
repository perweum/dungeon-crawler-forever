-- loads the quest code and data against the WoW mock, for tools/journey_dump.py
local mock = dofile("tools/test/mock_wow.lua")
mock.install(_G)
local ns = {}
local function load(path)
  local f = assert(io.open("addon/DungeonCrawlerForever/" .. path)); local src = f:read("a"); f:close()
  local chunk, err = _G.load(src, "@" .. path); assert(chunk, err)
  return chunk("DungeonCrawlerForever", ns)
end
for _, p in ipairs({ "Data/Dungeons.lua", "Data/Entrances.lua", "Data/QuestSources.lua", "Data/Quests.lua", "Data/QuestDetails.lua", "Data/ZoneWorld.lua", "Core.lua", "Quests.lua", "Journey.lua" }) do
  local ok, err = pcall(load, p); if not ok then print("load", p, err) end
end
DungeonMapDB = DungeonMapDB or {}
function dump_journeys(faction, level, ids)
  ns.devFaction = faction
  UnitLevel = function() return level end
  local list = {}
  if ids then for _, i in ipairs(ids) do list[#list + 1] = i end
  else for id in pairs(ns.QuestData) do list[#list + 1] = id end; table.sort(list) end
  for _, id in ipairs(list) do
    local steps = ns.GetQuestJourney(id)
    if steps and #steps > 0 then
      print(string.format("=== %s (%d) as %s, level %d: %d steps", ns.Dungeons[id] and ns.Dungeons[id].name or "?", id, faction, level, #steps))
      for i, s in ipairs(steps) do
        local q = s.e.q
        local place = s.place == ns.JOURNEY_DUNGEON and "DUNGEON" or s.place
        print(string.format("  %2d %-7s %-22s %-34s q%d (min %s)", i, s.kind, place, q.name, q.id, tostring(q.min)))
      end
    end
  end
end
function audit()
  local ids = {}; for id in pairs(ns.QuestData) do ids[#ids + 1] = id end; table.sort(ids)
  local stats = {}
  for _, id in ipairs(ids) do
    for _, q in ipairs(ns.QuestData[id]) do
      local w = q.where or "?"
      local key = w .. (q.giverZone and q.gx and q.gmap and " +pos" or (q.giverZone and " zone-only" or " NOZONE")) .. (q.turninZone and (q.tx and q.tmap and " /turn+pos" or " /turn zone-only") or " /noturnzone")
      stats[key] = (stats[key] or 0) + 1
      if not q.giverZone and w ~= "inside" and w ~= "item" then
        print(string.format("NOZONE %-26s %-8s %-36s giver=%s turnin=%s turnZone=%s", ns.Dungeons[id] and ns.Dungeons[id].name or id, w, q.name, tostring(q.giver), tostring(q.turnin), tostring(q.turninZone)))
      end
    end
  end
  local keys = {}; for k in pairs(stats) do keys[#keys + 1] = k end; table.sort(keys)
  for _, k in ipairs(keys) do print(string.format("%4d  %s", stats[k], k)) end
end
function audit2()
  local ids = {}; for id in pairs(ns.QuestData) do ids[#ids + 1] = id end; table.sort(ids)
  for _, id in ipairs(ids) do
    for _, q in ipairs(ns.QuestData[id]) do
      if q.where == "outside" and q.giverZone and not q.turninZone then
        print(string.format("%-24s %-34s giver=%s | turnin=%s | pre=%s chain=%s", ns.Dungeons[id].name, q.name, tostring(q.giver), tostring(q.turnin), tostring(q.pre), tostring(q.chain)))
      end
    end
  end
end

-- the journey of the previous version (git HEAD before Journey.lua existed, saved by hand as /tmp/Quests_old.lua), for the comparison
function compare(faction, level)
  local old = {}
  local function loadOld(path, src)
    local f = assert(io.open(src or path)); local text = f:read("a"); f:close()
    local chunk, err = _G.load(text, "@" .. path); assert(chunk, err)
    return chunk("DungeonCrawlerForever", old)
  end
  for _, p in ipairs({ "Data/Dungeons.lua", "Data/Entrances.lua", "Data/QuestSources.lua", "Data/Quests.lua", "Data/QuestDetails.lua", "Core.lua" }) do
    loadOld(p, "addon/DungeonCrawlerForever/" .. p)
  end
  loadOld("Quests.lua", "/tmp/Quests_old.lua")
  old.devFaction = faction
  ns.devFaction = faction
  UnitLevel = function() return level end
  local ids = {}; for id in pairs(ns.QuestData) do ids[#ids + 1] = id end; table.sort(ids)
  local tOld, tNew = 0, 0
  for _, id in ipairs(ids) do
    local a, b = old.GetQuestJourney(id), ns.GetQuestJourney(id)
    if a and #a > 0 then
      local ta, tb = ns.JourneyTravel(id, a), ns.JourneyTravel(id, b)
      tOld, tNew = tOld + ta, tNew + tb
      print(string.format("%-28s %3d steps  old %6.0f yd   new %6.0f yd   %s", ns.Dungeons[id].name, #b, ta, tb, tb < ta - 1 and "better" or (tb > ta + 1 and "WORSE" or "same")))
    end
  end
  print(string.format("TOTAL (%s) old %.0f  new %.0f", faction, tOld, tNew))
end
function audit3()
  local seen = {}
  for _, faction in ipairs({ "H", "A" }) do
    ns.devFaction = faction
    local ids = {}; for id in pairs(ns.QuestData) do ids[#ids + 1] = id end; table.sort(ids)
    for _, id in ipairs(ids) do
      local steps = ns.GetQuestJourney(id)
      local L = ns._journeyLocs
      for _, s in ipairs(steps or {}) do
        local q = s.e.q
        if s.kind ~= "dungeon" then
          local p = (s.kind == "pickup") and L.pickLoc(q) or L.endLoc(q)
          local txt = (s.kind == "pickup") and q.giverZone or (q.turninZone or q.giverZone)
          local k = id .. s.kind .. q.id
          if not p and not seen[k] then seen[k] = true; print(string.format("%-22s %-7s %-36s zone=%q", ns.Dungeons[id].name, s.kind, q.name, tostring(txt))) end
        end
      end
    end
  end
end

-- one line per dungeon: the places in the order they are visited ([D] = inside the dungeon)
function places(faction)
  ns.devFaction = faction
  local ids = {}; for id in pairs(ns.QuestData) do ids[#ids + 1] = id end; table.sort(ids)
  for _, id in ipairs(ids) do
    local steps = ns.GetQuestJourney(id)
    if steps and #steps > 0 then
      local seq, last = {}, nil
      for _, s in ipairs(steps) do
        local p = s.place == ns.JOURNEY_DUNGEON and "[D]" or s.place
        if p ~= last then seq[#seq + 1] = p; last = p end
      end
      print(ns.Dungeons[id].name .. " (" .. faction .. "): " .. table.concat(seq, " > "))
    end
  end
end
