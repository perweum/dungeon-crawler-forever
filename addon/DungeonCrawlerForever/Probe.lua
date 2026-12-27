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
            -- the encounters of this lockout, as the client names them (our boss names are matched against these)
            -- (the count itself may be a secret value, so it is not used: ask for encounters until the game has no more)
            if _G.GetSavedInstanceEncounterInfo then
                for e = 1, 30 do
                    local okE, bossName, _, isKilled = pcall(_G.GetSavedInstanceEncounterInfo, i, e)
                    if not okE or bossName == nil then break end
                    say(format("   encounter %d: %s, killed=%s", e, show(bossName), show(isKilled)))
                end
            end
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
    "CHAT_MSG_RAID_WARNING", "CHAT_MSG_WHISPER", "CURRENCY_DISPLAY_UPDATE", "BOSS_KILL", "ENCOUNTER_START",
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
    elseif event == "CURRENCY_DISPLAY_UPDATE" then
        local info = type(a1) == "number" and not (issecretvalue and issecretvalue(a1)) and C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and select(2, pcall(C_CurrencyInfo.GetCurrencyInfo, a1))
        lootLog(format("CURRENCY_DISPLAY_UPDATE id=%s qty=%s change=%s name=%s info.quantity=%s", show(a1), show(a2), show(select(3, ...)),
            type(info) == "table" and show(info.name) or "n/a", type(info) == "table" and show(info.quantity) or "n/a"))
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

-- /dm probe currency (OQ-052): finds the Tarnished Undermine Real in the currency list (id and amount) and checks that the amount is readable (not secret).
function ns.ProbeCurrency(quiet)
    local api = _G.C_CurrencyInfo
    if not api then ns.Print("currency: no C_CurrencyInfo") return end
    local out = {}
    local function say(s) out[#out + 1] = s; if not quiet then ns.Print("currency: " .. s) end end
    local size = api.GetCurrencyListSize and select(2, pcall(api.GetCurrencyListSize))
    say("list size " .. show(size))
    if type(size) == "number" then
        for i = size, 1, -1 do -- expand collapsed headers from the bottom so the indexes stay valid
            local ok, li = pcall(api.GetCurrencyListInfo, i)
            if ok and type(li) == "table" and li.isHeader and not li.isHeaderExpanded and api.ExpandCurrencyList then pcall(api.ExpandCurrencyList, i, true) end
        end
        local hits = 0
        for i = 1, api.GetCurrencyListSize() do
            local ok, li = pcall(api.GetCurrencyListInfo, i)
            if ok and type(li) == "table" and not li.isHeader and tostring(show(li.name)):find("Undermine") then
                local link = api.GetCurrencyListLink and select(2, pcall(api.GetCurrencyListLink, i))
                local cid = api.GetCurrencyIDFromLink and select(2, pcall(api.GetCurrencyIDFromLink, link))
                say(format("%s: id=%s quantity=%s link=%s", show(li.name), show(cid), show(li.quantity), show(link)))
                hits = hits + 1
            end
        end
        say("hits for 'Undermine': " .. hits)
    end
    -- the item id (226404) tried as a currency id, and the item's own data
    local ok, info = pcall(api.GetCurrencyInfo, 226404)
    say("GetCurrencyInfo(226404): " .. (ok and type(info) == "table" and (show(info.name) .. " quantity=" .. show(info.quantity)) or "nothing"))
    local name = C_Item and C_Item.GetItemInfo and select(2, pcall(C_Item.GetItemInfo, 226404))
    say("item 226404: " .. show(name) .. ", in bags/bank: " .. show(C_Item and C_Item.GetItemCount and select(2, pcall(C_Item.GetItemCount, 226404, true))))
    DungeonMapDB.probe = DungeonMapDB.probe or {}
    DungeonMapDB.probe.currency = out
end

-- /dm probe real: the whole Tarnished Undermine Real probe in one command (OQ-052). First call: scans the currency and starts the loot/currency log.
-- Second call: stops it. Then /reload and send DungeonMapDB.probe.currency and DungeonMapDB.probe.loot.
function ns.ProbeReal()
    if lootOn then
        ns.ProbeLoot("off")
        ns.Print("real probe stopped. Now /reload, then send DungeonMapDB.probe.currency and DungeonMapDB.probe.loot from the SavedVariables file.")
    else
        ns.ProbeLoot("on")
        ns.ProbeCurrency()
        ns.Print("real probe running: kill and loot a boss, leave another one for a minute and then loot it. Type /dm probe real again when done.")
    end
end

-- /dm probe model <FileDataID> | list | off (OQ-050): can this client draw a world model (WMO) or any other model file in a model frame, can the camera be
-- controlled, and is there a 3D-to-2D projection (for pins)? Opens a small window with three viewers (PlayerModel, Model, ModelScene) that all get the same
-- file id; the lines it logs go to chat and to DungeonMapDB.probe.model (/reload saves them). Mouse wheel zooms, dragging turns. A dev tool: nothing else
-- uses it. Every call is wrapped, so a missing API shows up as a line, not an error.
local MODEL_IDS = {
    { 329601, "M2 doodad (control: a model file that must work)" },
    { 326873, "M2 doodad (second control)" },
}
-- World models (WMO) CRASHED the game client when given to any of the three viewers (maintainer, 2026-12-17, OQ-050): refused unless "force" is added.
local WMO_IDS = { [7385605] = true, [7748971] = true, [7732775] = true, [7377922] = true, [7556031] = true }
local MODEL_METHODS = {
    PlayerModel = { "SetModel", "SetModelByFileID", "GetModelFileID", "SetCamDistanceScale", "SetFacing", "SetPosition", "SetCamera", "ClearModel" },
    Model = { "SetModel", "GetModelFileID", "SetCamDistanceScale", "SetFacing", "SetPosition", "SetCamera", "ClearModel" },
    ModelScene = { "CreateActor", "ClearScene", "SetCameraPosition", "SetCameraOrientationByYawPitchRoll", "SetCameraFieldOfView", "SetCameraNearClip",
        "SetCameraFarClip", "Project3DPointTo2D", "Transform3DPointTo2D", "SetFromModelSceneID", "GetActiveCamera" },
}
local modelWin

local function mlog(s)
    DungeonMapDB.probe = DungeonMapDB.probe or {}
    local log = DungeonMapDB.probe.model
    if type(log) ~= "table" then log = {}; DungeonMapDB.probe.model = log end
    log[#log + 1] = s
    while #log > 300 do table.remove(log, 1) end
    ns.Print("model: " .. s)
end

local function methodsLine(frame, kind)
    local have, missing = {}, {}
    for _, n in ipairs(MODEL_METHODS[kind] or {}) do
        if frame and type(frame[n]) == "function" then have[#have + 1] = n else missing[#missing + 1] = n end
    end
    return "has: " .. (#have > 0 and table.concat(have, " ") or "-") .. " | missing: " .. (#missing > 0 and table.concat(missing, " ") or "-")
end

local function packed(ok, ...)
    if not ok then return "error " .. show((...)) end
    local t = {}
    for i = 1, select("#", ...) do t[#t + 1] = show((select(i, ...))) end
    return #t > 0 and table.concat(t, ", ") or "(nothing)"
end

local function applyView(p)
    local f = p.frame
    if not f then return end
    if p.kind == "ModelScene" then
        local d = p.base * p.dist
        local c, s = math.cos(p.yaw), math.sin(p.yaw)
        safe(f.SetCameraPosition, f, -d * c, -d * s, d * 0.45)
        safe(f.SetCameraOrientationByYawPitchRoll, f, p.yaw, 0.4, 0)
    else
        safe(f.SetCamDistanceScale, f, p.dist)
        safe(f.SetFacing, f, p.yaw)
    end
end

local function makePanel(win, kind, x, id)
    local p = { kind = kind, dist = 1, yaw = 0, base = 100 }
    local holder = CreateFrame("Frame", nil, win)
    holder:SetSize(300, 300)
    holder:SetPoint("TOPLEFT", win, "TOPLEFT", 12 + x, -56)
    local bg = holder:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.05, 0.08, 0.14, 0.9)
    local label = holder:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("BOTTOMLEFT", 4, 4)
    p.holder = holder
    local ok, f = pcall(CreateFrame, kind, nil, holder)
    if ok and kind == "ModelScene" and f and type(f.CreateActor) ~= "function" then ok, f = pcall(CreateFrame, "ModelScene", nil, holder, "ModelSceneMixinTemplate") end
    if not ok or type(f) ~= "table" then
        label:SetText(kind .. ": cannot create")
        mlog(kind .. ": CreateFrame failed: " .. show(f))
        return p
    end
    p.frame = f
    f:SetAllPoints(holder)
    mlog(kind .. ": created. " .. methodsLine(f, kind))
    if kind == "ModelScene" then
        local aok, actor = safe(f.CreateActor, f)
        if aok and type(actor) == "table" then
            p.actor = actor
            mlog("ModelScene actor: SetModelByFileID -> " .. packed(safe(actor.SetModelByFileID, actor, id)))
            safe(actor.SetPosition, actor, 0, 0, 0)
        else
            mlog("ModelScene: CreateActor -> " .. show(actor))
        end
        safe(f.SetCameraFieldOfView, f, 0.9)
        safe(f.SetCameraNearClip, f, 0.1)
        safe(f.SetCameraFarClip, f, 20000)
    else
        safe(f.SetScript, f, "OnModelLoaded", function() mlog(kind .. ": OnModelLoaded fired") end)
        if type(f.ClearModel) == "function" then safe(f.ClearModel, f) end
        local sok, serr = safe(f.SetModel, f, id)
        mlog(kind .. ": SetModel(" .. id .. ") -> " .. (sok and "ok" or ("error " .. show(serr))))
        if not sok and type(f.SetModelByFileID) == "function" then
            mlog(kind .. ": SetModelByFileID(" .. id .. ") -> " .. packed(safe(f.SetModelByFileID, f, id)))
        end
    end
    applyView(p)
    label:SetText(kind)
    -- a mouse layer on top: wheel zooms, dragging turns
    local mouse = CreateFrame("Frame", nil, holder)
    mouse:SetAllPoints()
    mouse:EnableMouse(true)
    mouse:EnableMouseWheel(true)
    mouse:SetScript("OnMouseWheel", function(_, delta)
        p.dist = math.max(0.02, math.min(500, p.dist * (delta > 0 and 0.8 or 1.25)))
        applyView(p)
        label:SetText(format("%s  zoom %.2f", kind, p.dist))
    end)
    mouse:SetScript("OnMouseDown", function()
        p.dragX = GetCursorPosition()
        mouse:SetScript("OnUpdate", function() -- only while the button is down
            if not p.dragX then return end
            local cx = GetCursorPosition()
            p.yaw = p.yaw + (cx - p.dragX) * 0.01
            p.dragX = cx
            applyView(p)
        end)
    end)
    mouse:SetScript("OnMouseUp", function() p.dragX = nil; mouse:SetScript("OnUpdate", nil) end)
    -- what did the engine make of it? read after a moment (a model loads asynchronously)
    C_Timer.After(2, function()
        if kind == "ModelScene" then
            if p.actor then
                mlog("ModelScene actor: IsLoaded -> " .. packed(safe(p.actor.IsLoaded, p.actor)))
                local bb = { safe(p.actor.GetActiveBoundingBox, p.actor) }
                mlog("ModelScene actor: GetActiveBoundingBox -> " .. packed(unpack(bb)))
                local t = {}
                for i = 2, #bb do if type(bb[i]) == "number" and not (issecretvalue and issecretvalue(bb[i])) then t[#t + 1] = math.abs(bb[i]) end end
                if #t > 0 then p.base = math.max(10, math.max(unpack(t)) * 2.2); applyView(p) end
            end
            mlog("ModelScene: Project3DPointTo2D(0,0,0) -> " .. packed(safe(f.Project3DPointTo2D, f, 0, 0, 0)))
        else
            local got = { safe(f.GetModelFileID, f) }
            mlog(kind .. ": GetModelFileID -> " .. packed(unpack(got)) .. (got[2] == id and " (the file we asked for)" or ""))
        end
    end)
    return p
end

function ns.ProbeModel(arg)
    arg = arg or "list"
    if arg == "list" then
        ns.Print("/dm probe model <FileDataID> opens three viewers with that model; '/dm probe model off' closes them. Model files (M2) that work:")
        for _, e in ipairs(MODEL_IDS) do ns.Print(format("  %d  %s", e[1], e[2])) end
        ns.Print("World models (WMO) crashed the game client when tried (2026-12-17), so they are refused unless you add 'force': '/dm probe model <id> force'.")
        return
    end
    if arg == "off" then
        if modelWin then modelWin:Hide() end
        return
    end
    local word, force = arg:match("^(%S+)%s*(%S*)")
    local id = tonumber(word)
    if not id or id < 1 then ns.Print("model: give a FileDataID, 'list' or 'off'"); return end
    if WMO_IDS[id] and force ~= "force" then
        ns.Print(format("model: %d is a world model (WMO). That crashed the game client when tried, so it is refused. '/dm probe model %d force' tries it anyway.", id, id))
        return
    end
    DungeonMapDB.probe = DungeonMapDB.probe or {}
    DungeonMapDB.probe.model = DungeonMapDB.probe.model or {}
    mlog(format("--- file %d, build %s, project %s", id, show(select(4, GetBuildInfo())), show(_G.WOW_PROJECT_ID)))
    if not modelWin then
        local ok, w = pcall(CreateFrame, "Frame", "DCFModelProbe", UIParent, "BasicFrameTemplateWithInset")
        if not ok or type(w) ~= "table" then w = CreateFrame("Frame", "DCFModelProbe", UIParent) end
        w:SetSize(950, 380)
        w:SetPoint("CENTER")
        w:SetFrameStrata("DIALOG")
        w:SetMovable(true)
        w:EnableMouse(true)
        w:RegisterForDrag("LeftButton")
        w:SetScript("OnDragStart", w.StartMoving)
        w:SetScript("OnDragStop", w.StopMovingOrSizing)
        w.title = w:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        w.title:SetPoint("TOP", 0, -6)
        w.hint = w:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        w.hint:SetPoint("TOPLEFT", 14, -30)
        w.hint:SetText("Wheel = zoom, drag = turn. Left: PlayerModel, middle: Model, right: ModelScene.")
        modelWin = w
    end
    for _, p in ipairs(modelWin.panels or {}) do if p.holder then p.holder:Hide() end end
    modelWin.panels = {}
    modelWin.title:SetText("Model probe: file " .. id)
    modelWin:Show()
    modelWin.panels[1] = makePanel(modelWin, "PlayerModel", 0, id)
    modelWin.panels[2] = makePanel(modelWin, "Model", 310, id)
    modelWin.panels[3] = makePanel(modelWin, "ModelScene", 620, id)
end

-- /dm probe spells [from to] name, name, ...  (OQ-051): which spell ids carry these names in THIS client? The boss spells of the new raids are not in the
-- static client tables (they arrive as hotfixes), but the running game knows them. Scans C_Spell.GetSpellInfo over an id range (default 1 - 1,700,000, in
-- small steps so the game does not stall) and logs every id whose name is one of the given names, with its icon, cast time (ms) and description, to chat and to
-- DungeonMapDB.probe.spells (/reload saves it). '/dm probe spells all [from to]' scans for the names in ProbeNames.lua (developer file), '/dm probe spells stop' ends a scan. Only names are compared; nothing is changed.
local spellScan
function ns.ProbeSpells(arg)
    arg = arg or ""
    if arg == "stop" then
        if spellScan then spellScan.stop = true; spellScan = nil; ns.Print("spells: scan stopped") end
        return
    end
    if arg:match("^all") then -- the names of the maintainer's ability lists (ProbeNames.lua, a developer file): nothing long to type into the chat
        local list = ns.ProbeNames
        if type(list) ~= "table" or #list == 0 then ns.Print("spells: no name list here (ProbeNames.lua is a developer file)"); return end
        local f, t2 = arg:match("^all%s+(%d+)%s+(%d+)$")
        arg = (f and (f .. " " .. t2 .. " ") or "") .. table.concat(list, ", ")
    end
    local a, b, r = arg:match("^(%d+)%s+(%d+)%s+(.+)$")
    local from, to, rest
    if a then from, to, rest = tonumber(a), tonumber(b), r else from, to, rest = 1, 1700000, arg end
    local wanted, count = {}, 0
    for piece in rest:gmatch("[^,]+") do
        local name = strtrim(piece):lower()
        if name ~= "" and not wanted[name] then wanted[name] = true; count = count + 1 end
    end
    if count == 0 then ns.Print("spells: usage /dm probe spells [from to] Name, Another Name, ... ('stop' ends a scan)"); return end
    if type(C_Spell) ~= "table" or type(C_Spell.GetSpellInfo) ~= "function" then ns.Print("spells: C_Spell.GetSpellInfo is missing on this client"); return end
    if spellScan then ns.Print("spells: a scan is running already ('/dm probe spells stop' ends it)"); return end
    DungeonMapDB.probe = DungeonMapDB.probe or {}
    local out = { format("--- build %s, ids %d-%d, %d names: %s", show(select(4, GetBuildInfo())), from, to, count, rest) }
    DungeonMapDB.probe.spells = out
    local scan = { stop = false }
    spellScan = scan
    local hits, id, STEP = {}, from, 6000
    local function finish()
        spellScan = nil
        if C_Spell.RequestLoadSpellData then for _, h in ipairs(hits) do pcall(C_Spell.RequestLoadSpellData, h.id) end end
        C_Timer.After(1.5, function() -- descriptions arrive a moment after they are asked for
            for _, h in ipairs(hits) do
                local d = ""
                if C_Spell.GetSpellDescription then
                    local ok, v = pcall(C_Spell.GetSpellDescription, h.id)
                    if ok and type(v) == "string" and not (issecretvalue and issecretvalue(v)) then d = v end
                end
                out[#out + 1] = format("%d | %s | icon %s | cast %s | %s", h.id, h.name, show(h.icon), show(h.cast), (d:gsub("[\r\n|]+", " ")):sub(1, 160))
            end
            out[#out + 1] = format("--- done: %d hit(s) in ids %d-%d", #hits, from, to)
            ns.Print(format("spells: done, %d hit(s). /reload saves them to DungeonMapDB.probe.spells in the SavedVariables file.", #hits))
        end)
    end
    local function step()
        if scan.stop or spellScan ~= scan then return end
        local last = math.min(to, id + STEP - 1)
        for i = id, last do
            local ok, info = pcall(C_Spell.GetSpellInfo, i)
            if ok and type(info) == "table" then
                local nm = info.name
                if type(nm) == "string" and not (issecretvalue and issecretvalue(nm)) and wanted[nm:lower()] then
                    hits[#hits + 1] = { id = i, name = nm, icon = info.iconID, cast = info.castTime }
                end
            end
        end
        id = last + 1
        if id > to then finish() else C_Timer.After(0.02, step) end
    end
    ns.Print(format("spells: looking for %d name(s) in ids %d-%d ...", count, from, to))
    step()
end

-- /dm probe items [instanceID] [boss name]: what does the running game say about the loot rows we list? For every item id of the instance (default 249,
-- Onyxia's Lair) it asks the game to load the item, the way the loot rows do (Item:CreateFromItemID(id):ContinueOnItemLoad), waits a few seconds and logs
-- boss | id | LOADED or MISSING | name | quality | item level | required level | type / subtype | slot | binding | icon to chat (a summary) and to
-- DungeonMapDB.probe.items (/reload saves it). A row that is MISSING is the one the journal shows as "Item 12345" with a question mark.
function ns.ProbeItems(arg)
    arg = arg or ""
    local inst = tonumber(arg:match("^(%d+)")) or 249
    local only = strtrim(arg:gsub("^%d+%s*", "")):lower()
    local data = ns.Loot and ns.Loot[inst]
    if type(data) ~= "table" then ns.Print("items: no loot data for instance " .. inst); return end
    if not (Item and Item.CreateFromItemID) then ns.Print("items: Item.CreateFromItemID is missing on this client"); return end
    local bosses = {}
    for boss in pairs(data) do if only == "" or boss:lower() == only then bosses[#bosses + 1] = boss end end
    table.sort(bosses)
    local rows, byId = {}, {}
    for _, boss in ipairs(bosses) do
        for _, e in ipairs(data[boss]) do
            local id = e[1]
            if not byId[boss .. id] then
                byId[boss .. id] = true
                local r = { boss = boss, id = id, loaded = false }
                rows[#rows + 1] = r
                local ok, item = pcall(Item.CreateFromItemID, Item, id)
                if ok and item then
                    pcall(item.ContinueOnItemLoad, item, function() r.loaded = true end)
                end
                if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
            end
        end
    end
    ns.Print(format("items: asking the game for %d item rows of instance %d, a moment ...", #rows, inst))
    C_Timer.After(4, function()
        DungeonMapDB.probe = DungeonMapDB.probe or {}
        local out = { format("--- build %s, instance %d, %d rows", show(select(4, GetBuildInfo())), inst, #rows) }
        DungeonMapDB.probe.items = out
        local missing = 0
        for _, r in ipairs(rows) do
            local name, quality, ilvl, minLvl, itype, subtype, equip, icon, bind
            if C_Item and C_Item.GetItemInfo then
                local ok, a, b, c, d2, e, f, g, h, i, j, k, l, m, n = pcall(C_Item.GetItemInfo, r.id)
                if ok then
                    if type(a) == "table" then
                        name, quality, ilvl, minLvl = a.itemName or a.name, a.itemQuality or a.quality, a.itemLevel, a.itemMinLevel or a.minLevel
                        itype, subtype, equip, icon, bind = a.itemType, a.itemSubType, a.itemEquipLoc, a.itemTexture or a.icon, a.bindType
                    else
                        name, quality, ilvl, minLvl, itype, subtype, equip, icon, bind = a, c, d2, e, f, g, i, j, n
                    end
                end
            end
            if type(name) == "string" and issecretvalue and issecretvalue(name) then name = "secret" end
            if not r.loaded and not name then missing = missing + 1 end
            out[#out + 1] = format("%s | %d | %s | %s | q%s | ilvl %s | req %s | %s / %s | %s | bind %s | icon %s", r.boss, r.id, (r.loaded or name) and "LOADED" or "MISSING",
                show(name), show(quality), show(ilvl), show(minLvl), show(itype), show(subtype), show(equip), show(bind), show(icon))
        end
        out[#out + 1] = format("--- done: %d of %d rows did not load", missing, #rows)
        ns.Print(format("items: done, %d of %d rows did not load. /reload saves the list to DungeonMapDB.probe.items in the SavedVariables file.", missing, #rows))
    end)
end

-- /dm probe locate [full|clear] (D-106, docs/SPEC_LOCATOR.md M0, OQ-053): can the screen position of the game's 3D waypoint marker be read inside an instance, and does it
-- follow world coordinates we know? One call = one "round": it super-tracks taxi node pins (TAXI_IDS) one after the other (the first round tries them all and remembers
-- the ones that give a reading, later rounds only those; "full" tries them all again), reads the marker frame for a few frames each, and logs every readable pin together
-- with the player's own data (UnitPosition and facing work in the open world and are the ground truth there), the camera zoom and field of view and the screen size.
-- Stand still and leave the camera alone while it runs (about 10 s the first time). Do rounds with different camera directions, in the open world first, then in a
-- dungeon. Your own tracked quest/waypoint is put back afterwards. Results: DungeonMapDB.probe.locate (saved on /reload), solved offline (tools/locate_fit.py).
-- No fix is calculated here. Every call is wrapped, so a missing API shows up as a line, not an error.
-- every TaxiNodes row of build 1.60.2.71567 (wago.tools DB2; the pin id of a flight master is its TaxiNodes ID)
local TAXI_IDS = { 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,52,53,54,55,56,57,58,59,60,61,62,63,64,65,66,67,68,69,70,71,72,73,74,75,76,77,78,79,80,84,85,86,87,559,2913,2914,2930,3203,3205,3206,3207,3208,3242,3260,3261,3262,3274,3275,3276,3361 }
local READS = 4
local locateBusy, locateIds

local function lnum(v, f)
    if v == nil then return "nil" end
    if issecretvalue and issecretvalue(v) then return "SECRET" end
    if type(v) == "number" then return format(f or "%.2f", v) end
    return tostring(v)
end

local function locateSave()
    local CS = C_SuperTrack
    local s = {}
    local function get(k, f, ...) if f then local ok, a, b = pcall(f, ...); if ok then s[k] = a; s[k .. "2"] = b end end end
    get("quest", CS.GetSuperTrackedQuestID)
    get("wp", CS.IsSuperTrackingUserWaypoint)
    get("pin", CS.GetSuperTrackedMapPin)
    get("content", CS.GetSuperTrackedContent)
    get("vig", CS.GetSuperTrackedVignette)
    return s
end

local function locateRestore(s)
    local CS = C_SuperTrack
    local function try(f, ...) if f then pcall(f, ...) end end
    if s.pin and s.pin2 then try(CS.SetSuperTrackedMapPin, s.pin, s.pin2)
    elseif s.quest and s.quest ~= 0 then try(CS.SetSuperTrackedQuestID, s.quest)
    elseif s.wp then try(CS.SetSuperTrackedUserWaypoint, true)
    elseif s.content and s.content2 then try(CS.SetSuperTrackedContent, s.content, s.content2)
    elseif s.vig then try(CS.SetSuperTrackedVignette, s.vig)
    else try(CS.ClearAllSuperTracked or CS.ClearSuperTrackedMapPin) end
end

function ns.ProbeLocate(arg)
    DungeonMapDB.probe = DungeonMapDB.probe or {}
    if arg == "clear" then
        DungeonMapDB.probe.locate, locateIds = nil, nil
        ns.Print("locate: log cleared.")
        return
    end
    if locateBusy then ns.Print("locate: a round is already running.") return end
    local CN, CS, TAXI = C_Navigation, C_SuperTrack, Enum and Enum.SuperTrackingMapPinType and Enum.SuperTrackingMapPinType.TaxiNode
    local missing = {}
    for name, v in pairs({ ["C_Navigation.GetFrame"] = CN and CN.GetFrame, ["C_Navigation.HasValidScreenPosition"] = CN and CN.HasValidScreenPosition,
        ["C_Navigation.WasClampedToScreen"] = CN and CN.WasClampedToScreen, ["C_SuperTrack.SetSuperTrackedMapPin"] = CS and CS.SetSuperTrackedMapPin,
        ["C_SuperTrack.GetSuperTrackedMapPin"] = CS and CS.GetSuperTrackedMapPin, ["Enum.SuperTrackingMapPinType.TaxiNode"] = TAXI }) do
        if not v then missing[#missing + 1] = name end
    end
    if #missing > 0 then
        ns.Print("locate: not available here: " .. table.concat(missing, ", "))
        local L = DungeonMapDB.probe.locate or { rounds = {} }
        DungeonMapDB.probe.locate = L
        L.missing = missing
        return
    end
    if arg == "full" then locateIds = nil end

    local L = DungeonMapDB.probe.locate or {}
    DungeonMapDB.probe.locate = L
    L.rounds = L.rounds or {}
    L.missing = nil

    local function player()
        local ok, x, y, z, map = pcall(UnitPosition, "player")
        local f = GetPlayerFacing and select(2, pcall(GetPlayerFacing))
        return format("unitpos=%s,%s,%s map=%s facing=%s", lnum(ok and x), lnum(ok and y), lnum(ok and z), lnum(ok and map, "%d"), lnum(f, "%.3f"))
    end
    local function env()
        local name, itype, _, _, _, _, _, instMap = GetInstanceInfo()
        local fov = C_CVar and C_CVar.GetCVar and C_CVar.GetCVar("cameraFov")
        local frame = CN.GetFrame()
        local fs
        if frame then
            local ok, w = pcall(frame.GetSize, frame)
            fs = format("navframe size=%s scale=%s restricted=%s", lnum(ok and w), lnum(frame:GetEffectiveScale(), "%.3f"), tostring(frame:IsAnchoringRestricted()))
        else
            fs = "navframe=nil"
        end
        return format("instance=%s type=%s map=%s zoom=%s fov=%s screen=%dx%d worldscale=%.3f %s subzone=%s",
            tostring(name), tostring(itype), tostring(instMap), lnum(GetCameraZoom and GetCameraZoom(), "%.2f"), tostring(fov),
            WorldFrame:GetWidth(), WorldFrame:GetHeight(), WorldFrame:GetEffectiveScale(), fs, tostring(GetSubZoneText()))
    end

    local round = { when = date("%Y-%m-%d %H:%M:%S"), build = select(4, GetBuildInfo()), env = env(), before = player(), pins = {} }
    local saved = locateSave()
    local ids = locateIds
    if not ids then ids = TAXI_IDS end
    local first = locateIds == nil
    local kept, tried, accepted, clamped = {}, 0, 0, 0
    local idx, frames, reads = 0, 0, nil
    locateBusy = true
    ns.Print(format("locate: round %d running over %d pins%s, stand still and leave the camera alone.", #L.rounds + 1, #ids, first and " (first round: takes about 7 s)" or ""))

    local driver = CreateFrame("Frame")
    local function finish()
        driver:SetScript("OnUpdate", nil)
        pcall(locateRestore, saved)
        round.after = player()
        round.summary = format("tried=%d accepted=%d readable=%d clamped=%d", tried, accepted, #round.pins, clamped)
        if first then locateIds = kept end
        L.rounds[#L.rounds + 1] = round
        while #L.rounds > 40 do table.remove(L.rounds, 1) end
        locateBusy = false
        ns.Print("locate: " .. round.summary .. ". Turn the camera and run it again; /reload saves it. " .. round.env)
    end
    driver:SetScript("OnUpdate", function()
        if idx > 0 and idx <= #ids then
            frames = frames + 1
            local frame = CN.GetFrame()
            if frame and not round.nav then -- the frame only exists once a pin is tracked: measure it now (its scale turns screen units into marker units)
                local okw, w, h = pcall(frame.GetSize, frame)
                round.nav = format("size=%s,%s scale=%s restricted=%s", lnum(okw and w), lnum(okw and h), lnum(frame:GetEffectiveScale(), "%.4f"), tostring(frame:IsAnchoringRestricted()))
            end
            local ok, x, y = false
            if frame then ok, x, y = pcall(frame.GetCenter, frame) end
            local okv, valid = pcall(CN.HasValidScreenPosition)
            local okc, clamp = pcall(CN.WasClampedToScreen)
            reads[#reads + 1] = format("%s,%s,%s,%s", lnum(ok and x, "%.1f"), lnum(ok and y, "%.1f"), okv and tostring(valid) or "err", okc and tostring(clamp) or "err")
            if frames < READS then return end
            tried = tried + 1
            local kind, pid = CS.GetSuperTrackedMapPin()
            local acc = kind == TAXI and pid == ids[idx]
            if acc then
                accepted = accepted + 1
                local frameShown = frame and frame:IsShown()
                local alpha = frame and frame:GetAlpha()
                local last = reads[#reads]
                local isOk = last:find("true", 1, true) ~= nil
                if last:match(",true,true$") then clamped = clamped + 1 end
                if isOk or (x and not (issecretvalue and issecretvalue(x))) then
                    round.pins[#round.pins + 1] = format("%d shown=%s alpha=%s reads(frame1..%d: x,y,valid,clamped)= %s", ids[idx], tostring(frameShown), lnum(alpha, "%.2f"), READS, table.concat(reads, " | "))
                    kept[#kept + 1] = ids[idx]
                end
            end
        end
        idx = idx + 1
        if idx > #ids then finish() return end
        frames, reads = 0, {}
        pcall(CS.SetSuperTrackedMapPin, TAXI, ids[idx])
    end)
end
