-- /dm probe meter: does this client have the game's own damage meter (C_DamageMeter), can an addon read it, and are the numbers readable
-- (OQ-024). Run it once after a dungeon fight (or a whole dungeon), then /reload and send DungeonMapDB.probe.meter (or the chat lines) back.
-- Everything is wrapped in pcall; secret values are reported as "secret" and never printed or compared.
local _, ns = ...

local function safe(f, ...)
    if type(f) ~= "function" then return false, "missing" end
    return pcall(f, ...)
end

local function show(v)
    if issecretvalue and issecretvalue(v) then return "secret" end
    local t = type(v)
    if t == "number" or t == "string" or t == "boolean" or t == "nil" then return tostring(v) end
    return t
end

local function keys(t)
    local out = {}
    if type(t) ~= "table" then return out end
    for k in pairs(t) do out[#out + 1] = tostring(k) end
    table.sort(out)
    return out
end

function ns.ProbeMeter()
    local out = {}
    local function say(s) out[#out + 1] = s; ns.Print("meter: " .. s) end
    local inCombat = InCombatLockdown and InCombatLockdown() or false
    say("In combat: " .. show(inCombat))
    local dm = _G.C_DamageMeter
    say("C_DamageMeter is " .. type(dm))
    if type(dm) ~= "table" then DungeonMapDB.probe = DungeonMapDB.probe or {}; DungeonMapDB.probe.meter = out return end
    say("functions: " .. table.concat(keys(dm), ", "))
    local ok, avail = safe(dm.IsDamageMeterAvailable)
    say("IsDamageMeterAvailable: " .. (ok and show(avail) or ("error " .. tostring(avail))))
    say("Enum.DamageMeterType: " .. table.concat(keys(Enum and Enum.DamageMeterType), ", "))
    say("Enum.DamageMeterSessionType: " .. table.concat(keys(Enum and Enum.DamageMeterSessionType), ", "))
    local typ, sess = Enum and Enum.DamageMeterType, Enum and Enum.DamageMeterSessionType
    local ok2, list = safe(dm.GetAvailableCombatSessions)
    say("GetAvailableCombatSessions: " .. (ok2 and (type(list) == "table" and (#list .. " sessions") or show(list)) or ("error " .. tostring(list))))
    local function read(label, f, ...)
        local ok3, s = safe(f, ...)
        if not ok3 then say(label .. ": error " .. tostring(s)) return end
        if type(s) ~= "table" then say(label .. ": " .. show(s)) return end
        say(format("%s: fields %s; duration %s; sources %s", label, table.concat(keys(s), ","), show(s.durationSeconds or s.duration), type(s.combatSources) == "table" and #s.combatSources or "none"))
        for i, src in ipairs(s.combatSources or {}) do
            if i > 6 then break end
            say(format("  %s total %s per second %s (fields: %s)", show(src.name), show(src.totalAmount), show(src.amountPerSecond), table.concat(keys(src), ",")))
            if src.sourceGUID == nil then -- a source that is not a player (a pet? an NPC?): its own values, to see what it is
                say(format("    not a player: creature %s, classification %s, display type %s", show(src.sourceCreatureID), show(src.classification), show(src.sourceDisplayType)))
            end
        end
    end
    for _, kind in ipairs({ "Damage", "Healing" }) do
        local t = typ and typ[kind .. "Done"] or typ and typ[kind]
        if t == nil and typ then say("no Enum.DamageMeterType." .. kind .. "Done / " .. kind) end
        for _, name in ipairs({ "Overall", "Current" }) do
            local st = sess and sess[name]
            if st ~= nil and t ~= nil then read(kind .. " " .. name .. " (FromType)", dm.GetCombatSessionFromType, st, t) end
        end
        if ok2 and type(list) == "table" then
            for i, info in ipairs(list) do
                if i > 3 then break end
                local id = type(info) == "table" and (info.sessionID or info.id) or info
                if t ~= nil then read(format("%s session %s (FromID)", kind, show(id)), dm.GetCombatSessionFromID, id, t) end
            end
        end
    end
    -- the pets of the group, by name: is a creature source in the meter somebody's pet (then the meter does not roll pet damage into the owner)
    local pets = {}
    local function pet(unit)
        local ok, n = pcall(UnitName, unit)
        if ok and type(n) == "string" and n ~= "" and not (issecretvalue and issecretvalue(n)) then pets[#pets + 1] = unit .. "=" .. n end
    end
    pet("pet")
    for i = 1, 4 do pet("party" .. i .. "pet") end
    for i = 1, 40 do pet("raid" .. i .. "pet") end
    say("group pets by name now: " .. (#pets > 0 and table.concat(pets, ", ") or "none seen (a pet must be out when you run this)"))
    DungeonMapDB.probe = DungeonMapDB.probe or {}
    local readOK, reading = safe(ns.MeterRead)
    if readOK and type(reading) == "table" then
        local count = 0
        for _ in pairs(reading) do count = count + 1 end
        say("Highscore reader: " .. count .. " readable players")
    else
        say("Highscore reader: " .. (readOK and show(reading) or ("error " .. tostring(reading))))
    end
    DungeonMapDB.probe.meter = out
    DungeonMapDB.probe[inCombat and "meterCombat" or "meterOutOfCombat"] = out
    ns.Print("meter: done. /reload saves the lines to DungeonMapDB.probe.meter in the SavedVariables file.")
end

-- /dm probe lockouts: what does this client report as saved instances (OQ-028)? Run it where the lockout line says "Not locked" but the game refuses you
-- entry, with that dungeon's map open. Lists every saved instance with all the values the game gives, asks again for them, and says what we make of the open dungeon.
function ns.ProbeLockouts()
    local out = {}
    local function say(s) out[#out + 1] = s; ns.Print("lockouts: " .. s) end
    say("RequestRaidInfo is " .. type(_G.RequestRaidInfo) .. ", GetNumSavedInstances " .. type(_G.GetNumSavedInstances) .. ", GetSavedInstanceInfo " .. type(_G.GetSavedInstanceInfo))
    if type(_G.RequestRaidInfo) == "function" then pcall(_G.RequestRaidInfo) end
    C_Timer.After(1.5, function()
        local ok, n = safe(_G.GetNumSavedInstances)
        say("GetNumSavedInstances: " .. (ok and show(n) or ("error " .. tostring(n))))
        for i = 1, (ok and tonumber(n) or 0) do
            local r = { pcall(_G.GetSavedInstanceInfo, i) }
            local vals = {}
            for k = 2, #r do vals[#vals + 1] = show(r[k]) end
            say(format("#%d: %s", i, table.concat(vals, " | ")))
        end
        local id = ns.GetState and ns.GetState().instanceID
        if id then
            local d = ns.Dungeons[id]
            local lock = ns.GetLockout(id)
            say(format("open dungeon: %s (%s); our lockout reading: %s", d and d.name or "?", tostring(id), lock and format("locked, %d/%d, resets in %ds", lock.killed, lock.total, lock.reset) or "none"))
        else
            say("no dungeon map is open (open the dungeon's map first to see what we make of it)")
        end
        say("order of the values: name | id | reset | difficulty | locked | extended | instanceIDMostSig | isRaid | maxPlayers | difficultyName | numEncounters | encounterProgress | extendDisabled | instanceID")
        DungeonMapDB.probe = DungeonMapDB.probe or {}
        DungeonMapDB.probe.lockouts = out
        ns.Print("lockouts: done. The 'game refused me' message, word for word, helps too. /reload saves these lines to DungeonMapDB.probe.lockouts.")
    end)
end

-- /dm probe lfg: the level ranges the game itself lists for every dungeon (the Dungeon Finder's own numbers, GetLFGDungeonInfo). Run it once, then /reload and
-- send DungeonMapDB.probe.lfg (or the chat lines): our level ranges are compared with these. Columns: id | name | map | minLevel | maxLevel | recLevel | minRec | maxRec
function ns.ProbeLfg()
    local out = {}
    local function say(s) out[#out + 1] = s end
    if type(_G.GetLFGDungeonInfo) ~= "function" then
        ns.Print("lfg: GetLFGDungeonInfo is missing on this client.")
        DungeonMapDB.probe = DungeonMapDB.probe or {}; DungeonMapDB.probe.lfg = { "GetLFGDungeonInfo missing" }
        return
    end
    if type(_G.RequestLFDPlayerLockInfo) == "function" then pcall(_G.RequestLFDPlayerLockInfo) end
    C_Timer.After(1, function()
        local n = 0
        for id = 1, 4000 do
            local r = { pcall(_G.GetLFGDungeonInfo, id) }
            if r[1] and type(r[2]) == "string" and r[2] ~= "" and not (issecretvalue and issecretvalue(r[2])) then
                local typeID = r[3]
                if typeID == 1 or typeID == 2 or typeID == 0 or typeID == nil then -- dungeons and raids (not battlegrounds or zones)
                    local minL, maxL, recL, minR, maxR, mapID = r[5], r[6], r[7], r[8], r[9], r[23]
                    if type(minL) == "number" and (minR ~= 0 or maxR ~= 0 or minL ~= 0) then
                        say(format("%d | %s | map %s | %s | %s | %s | %s | %s", id, r[2], show(mapID), show(minL), show(maxL), show(recL), show(minR), show(maxR)))
                        n = n + 1
                    end
                end
            end
        end
        for _, l in ipairs(out) do ns.Print("lfg: " .. l) end
        ns.Print(format("lfg: %d dungeons. /reload saves the lines to DungeonMapDB.probe.lfg in the SavedVariables file.", n))
        DungeonMapDB.probe = DungeonMapDB.probe or {}
        DungeonMapDB.probe.lfg = out
    end)
end

-- /dm probe loot on|off|status (OQ-037..040): what loot signals does Forever give an addon, and are they readable (not secret)?
-- Run "/dm probe loot on", play one dungeon (group loot, ideally with ElvUI / Leatrix Plus / Gargul on), "/dm probe loot off", /reload, then send
-- DungeonMapDB.probe.loot. Item links are only logged as ids when readable; secret values are logged as "secret" and never compared.
local LOOT_EVENTS = {
    "START_LOOT_ROLL", "CONFIRM_LOOT_ROLL", "LOOT_HISTORY_FULL_UPDATE", "LOOT_HISTORY_ROLL_CHANGED", "LOOT_OPENED", "LOOT_CLOSED",
    "ENCOUNTER_END", "CHAT_MSG_LOOT", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER",
    "CHAT_MSG_RAID_WARNING", "CHAT_MSG_WHISPER",
}
local lootFrame, lootOn, tooltipHits
local LOOT_LOG_MAX = 400

local function lootLog(s)
    DungeonMapDB.probe = DungeonMapDB.probe or {}
    local log = DungeonMapDB.probe.loot
    if type(log) ~= "table" then log = {}; DungeonMapDB.probe.loot = log end
    if #log < LOOT_LOG_MAX then log[#log + 1] = format("%s  %s", date("%H:%M:%S"), s) end
end

local function itemIdOf(link)
    if link == nil then return "nil" end
    if issecretvalue and issecretvalue(link) then return "secret" end
    if type(link) ~= "string" then return type(link) end
    return tostring(link:match("item:(%d+)") or "no item id")
end

local function lootSnapshot()
    local out = {}
    local function say(s) out[#out + 1] = s end
    local C_PI = _G.C_PartyInfo
    local method = C_PI and C_PI.GetLootMethod and select(2, pcall(C_PI.GetLootMethod)) or (_G.GetLootMethod and select(2, pcall(_G.GetLootMethod)))
    say("loot method: " .. show(method))
    local thr = _G.GetLootThreshold and select(2, pcall(_G.GetLootThreshold))
    say("loot threshold: " .. show(thr))
    for _, n in ipairs({ "START_LOOT_ROLL" }) do say("event name known: " .. n) end
    say("GetLootRollItemLink: " .. type(_G.GetLootRollItemLink) .. ", GetLootRollItemInfo: " .. type(_G.GetLootRollItemInfo) .. ", C_LootHistory: " .. type(_G.C_LootHistory))
    say("NUM_GROUP_LOOT_FRAMES: " .. show(_G.NUM_GROUP_LOOT_FRAMES) .. ", GroupLootContainer: " .. type(_G.GroupLootContainer))
    for i = 1, 4 do
        local f = _G["GroupLootFrame" .. i]
        say(format("GroupLootFrame%d: %s", i, f and ("exists, shown=" .. tostring(f:IsShown())) or "missing"))
    end
    say(format("addons: ElvUI=%s LeatrixPlus=%s Gargul=%s", tostring(_G.ElvUI ~= nil), tostring(_G.LeaPlusDB ~= nil or _G.LeaPlusLC ~= nil), tostring(_G.Gargul ~= nil)))
    for i = 1, 4 do
        local f = _G["ElvUI_LootRollFrame" .. i] or _G["ElvLootRollFrame" .. i]
        if f then say("ElvUI roll frame " .. i .. " exists") end
    end
    say("TooltipDataProcessor: " .. type(_G.TooltipDataProcessor) .. ", Enum.TooltipDataType.Item: " .. show(Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item))
    say("Alerts: AlertFrame=" .. type(_G.AlertFrame) .. " LootAlertSystem=" .. type(_G.LootAlertSystem) .. " LootWonAlertFrameTemplate=" .. type(_G.LootWonAlertFrame_ShowAlert))
    return out
end

local function onLootEvent(_, event, ...)
    local a1, a2 = ...
    if event == "START_LOOT_ROLL" then
        local link = _G.GetLootRollItemLink and select(2, pcall(_G.GetLootRollItemLink, a1))
        local info = _G.GetLootRollItemInfo and { pcall(_G.GetLootRollItemInfo, a1) }
        lootLog(format("START_LOOT_ROLL roll=%s time=%s link id=%s; info name=%s quality=%s", show(a1), show(a2), itemIdOf(link),
            info and show(info[3]) or "n/a", info and show(info[6]) or "n/a"))
        -- which frames carry this roll right now (a roll-frame addon may use other names)
        for i = 1, 4 do
            local f = _G["GroupLootFrame" .. i]
            if f and f:IsShown() then lootLog(format("  GroupLootFrame%d shown, rollID=%s", i, show(f.rollID))) end
        end
    elseif event == "LOOT_OPENED" then
        local n = _G.GetNumLootItems and select(2, pcall(_G.GetNumLootItems)) or 0
        lootLog(format("LOOT_OPENED slots=%s auto=%s", show(n), show(a1)))
        if type(n) == "number" then
            for i = 1, math.min(n, 12) do
                local link = _G.GetLootSlotLink and select(2, pcall(_G.GetLootSlotLink, i))
                lootLog(format("  slot %d id=%s", i, itemIdOf(link)))
            end
        end
    elseif event == "ENCOUNTER_END" then
        lootLog(format("ENCOUNTER_END id=%s name=%s difficulty=%s success=%s", show(a1), show(a2), show(select(3, ...)), show(select(5, ...))))
    elseif event:find("^CHAT_MSG_") then
        -- only the shape of the message: does it carry an item link and is it readable (the text itself is not stored)
        local readable = not (issecretvalue and issecretvalue(a1))
        local hasItem = readable and type(a1) == "string" and a1:find("|Hitem:", 1, true) ~= nil
        if event == "CHAT_MSG_LOOT" or hasItem or not readable then
            lootLog(format("%s readable=%s itemLink=%s id=%s", event, tostring(readable), tostring(hasItem), hasItem and itemIdOf(a1) or "-"))
        end
    else
        lootLog(event .. " " .. show(a1) .. " " .. show(a2))
    end
end

function ns.ProbeLoot(arg)
    arg = arg or ""
    if arg == "on" then
        if not lootFrame then lootFrame = CreateFrame("Frame"); lootFrame:SetScript("OnEvent", onLootEvent) end
        local failed = {}
        for _, e in ipairs(LOOT_EVENTS) do
            if not pcall(lootFrame.RegisterEvent, lootFrame, e) then failed[#failed + 1] = e end
        end
        DungeonMapDB.probe = DungeonMapDB.probe or {}
        DungeonMapDB.probe.loot = {}
        lootLog("--- probe on, build " .. show(select(4, GetBuildInfo())))
        for _, l in ipairs(lootSnapshot()) do lootLog(l) end
        if #failed > 0 then lootLog("events the client refused: " .. table.concat(failed, ", ")) end
        -- does the tooltip hook run for items, and is the item id readable there?
        tooltipHits = 0
        if not lootOn and _G.TooltipDataProcessor and _G.TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
            local ok, err = pcall(_G.TooltipDataProcessor.AddTooltipPostCall, Enum.TooltipDataType.Item, function(_, data)
                if not lootOn then return end
                tooltipHits = tooltipHits + 1
                if tooltipHits <= 5 then lootLog("tooltip post-call: data.id=" .. show(data and data.id)) end
            end)
            lootLog("tooltip hook registered: " .. tostring(ok) .. (ok and "" or (" " .. tostring(err))))
        end
        lootOn = true
        ns.Print("loot probe ON (" .. (#failed > 0 and (#failed .. " events refused") or "all events registered") .. "). Hover a few items too. '/dm probe loot off', then /reload.")
    elseif arg == "off" then
        if lootFrame then lootFrame:UnregisterAllEvents() end
        if lootOn then lootLog("--- probe off, tooltip post-calls seen: " .. tostring(tooltipHits)) end
        lootOn = false
        ns.Print("loot probe OFF. /reload saves the log to DungeonMapDB.probe.loot.")
    else
        local log = DungeonMapDB.probe and DungeonMapDB.probe.loot
        ns.Print(format("loot probe is %s, %d log lines. Use '/dm probe loot on' or 'off'.", lootOn and "ON" or "off", type(log) == "table" and #log or 0))
        for _, l in ipairs(lootSnapshot()) do ns.Print("  " .. l) end
    end
end
