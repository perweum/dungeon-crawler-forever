-- Loot reminder (D-105): after a boss falls in a high level dungeon (Blackrock Depths and up, no raids) a message (no sound) reminds you to loot it, because the
-- Tarnished Undermine Real is only given when you open the corpse. Nothing here reads combat data: the kill comes from Core.lua (ENCOUNTER_END), "looted" from
-- LOOT_OPENED or a rise of the currency. Every game call is guarded; values may be secret (issecretvalue) and are never compared then.
-- Unverified in game (OQ-052): which loot/currency signals Forever really gives. /dm probe loot and /dm probe currency find out.
local _, ns = ...

local MIN_LEVEL = 50          -- recMin of Sunken Temple (known to drop the Real); Blackrock Depths is 54. The lowest dungeon that counts
local FIRST_DELAY = 5         -- seconds after the kill before the first reminder (and only once combat is over)
local REPEAT_EVERY = 40       -- seconds between reminders
local MAX_REMINDERS = 3
local REAL_NAME = "Tarnished Undermine Real" -- the currency is found by name: its id is not known (OQ-052)

local pending -- { boss = name, token = n, count = reminders shown }
local token = 0

-- A dungeon that takes part: known to us, not a raid, recommended level at or above MIN_LEVEL.
function ns.LootReminderApplies(instanceID)
    local d = instanceID and ns.Dungeons and ns.Dungeons[instanceID]
    return d ~= nil and not d.raid and (d.recMin or 0) >= MIN_LEVEL
end

local frame
local function banner()
    if frame then return frame end
    frame = CreateFrame("Frame", "DungeonMapLootReminder", UIParent)
    frame:SetSize(520, 40)
    frame:SetPoint("TOP", UIParent, "TOP", 0, -180)
    frame:SetFrameStrata("HIGH")
    frame.text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightHuge")
    frame.text:SetPoint("CENTER")
    frame:Hide()
    return frame
end

local function hideBanner() if frame then frame:Hide() end end

local function showBanner(boss)
    local b = banner()
    b.text:SetText(format("|cffffd100Loot %s|r  -  Tarnished Undermine Real", boss or "the boss"))
    b:SetAlpha(1)
    b:Show()
    local mine = token
    C_Timer.After(8, function() if token == mine and frame then frame:Hide() end end)
end

local function clear()
    pending = nil
    token = token + 1
    hideBanner()
end

local remind
function remind(mine)
    if not pending or pending.token ~= mine or not DungeonMapDB or DungeonMapDB.lootReminder == false then return end
    -- still fighting (the rest of the pack, an add): wait for the fight to end, the message would only be in the way
    if InCombatLockdown and InCombatLockdown() then
        C_Timer.After(1, function() remind(mine) end)
        return
    end
    pending.count = pending.count + 1
    showBanner(pending.boss)
    if pending.count < MAX_REMINDERS then
        C_Timer.After(REPEAT_EVERY, function() remind(mine) end)
    end
end

-- The recorder (no command needed): inside the dungeons that count, kills, loot windows and currency changes are written to DungeonMapDB.realLog
-- (newest last, 300 lines), and a rise of the Real within 3 minutes of a kill is counted per boss in DungeonMapDB.realDrops[instance][boss]. That
-- answers OQ-052 (what the game tells us, and which bosses drop the Real) from normal play. The first time in such a dungeon per session the currency
-- list is scanned too (DungeonMapDB.probe.currency).
local scope, scopeName, scanned, lastKill = nil, nil, false, nil

local function show(v)
    if issecretvalue and issecretvalue(v) then return "secret" end
    local t = type(v)
    if t == "number" or t == "string" or t == "boolean" or t == "nil" then return tostring(v) end
    return t
end

local function rec(text)
    if not DungeonMapDB then return end
    local log = DungeonMapDB.realLog
    if type(log) ~= "table" then log = {}; DungeonMapDB.realLog = log end
    log[#log + 1] = format("%s [%s] %s", date("%d.%m %H:%M:%S"), tostring(scopeName or "?"), text)
    while #log > 300 do table.remove(log, 1) end
end

local function updateScope()
    scope, scopeName = nil, nil
    if not IsInInstance() then return end
    local name, _, _, _, _, _, _, instanceID = GetInstanceInfo()
    if issecretvalue and issecretvalue(instanceID) then return end
    if ns.LootReminderApplies(instanceID) then scope, scopeName = instanceID, name end
end

-- Called by Core.lua when a boss is defeated (ENCOUNTER_END, success).
function ns.LootReminderKill(bossName)
    if not DungeonMapDB then return end
    updateScope()
    if not scope then return end
    -- the kill can be reported twice (ENCOUNTER_END and the death message in the combat text): the second report must not start a new reminder
    if lastKill and lastKill.boss == bossName and lastKill.instance == scope and GetTime() - lastKill.at < 90 then return end
    rec("kill: " .. show(bossName))
    lastKill = { boss = bossName, at = GetTime(), instance = scope }
    if DungeonMapDB.lootReminder == false then return end
    clear()
    pending = { boss = bossName, token = token, count = 0 }
    local mine = token
    C_Timer.After(FIRST_DELAY, function() remind(mine) end)
end

function ns.LootReminderTest()
    showBanner("Test Boss")
end

local function npcOf(guid)
    if type(guid) ~= "string" or (issecretvalue and issecretvalue(guid)) then return show(guid) end
    return tostring(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)") or guid:sub(1, 12))
end

local function onLoot()
    local n = _G.GetNumLootItems and select(2, pcall(_G.GetNumLootItems)) or 0
    local parts = {}
    if type(n) == "number" and not (issecretvalue and issecretvalue(n)) then
        for i = 1, math.min(n, 8) do
            local link = _G.GetLootSlotLink and select(2, pcall(_G.GetLootSlotLink, i))
            local id = type(link) == "string" and not (issecretvalue and issecretvalue(link)) and link:match("item:(%d+)") or show(link)
            local src = _G.GetLootSourceInfo and select(2, pcall(_G.GetLootSourceInfo, i))
            parts[#parts + 1] = format("%s<-%s", tostring(id), npcOf(src))
        end
    end
    rec(format("loot window: %s slots: %s", show(n), table.concat(parts, " ")))
end

local function onCurrency(...)
    local id, qty, change = ...
    local okId = type(id) == "number" and not (issecretvalue and issecretvalue(id))
    local okI, info = false, nil
    if okId then okI, info = pcall(C_CurrencyInfo.GetCurrencyInfo, id) end
    local name = okI and type(info) == "table" and info.name or nil
    local isReal = name == REAL_NAME and not (issecretvalue and issecretvalue(name))
    -- only the Real is logged (the other currencies change all the time)
    if not isReal then return false end
    rec(format("currency %s id=%s qty=%s change=%s info.quantity=%s", tostring(name), show(id), show(qty), show(change), show(info.quantity)))
    if type(change) == "number" and not (issecretvalue and issecretvalue(change)) and change > 0 then
        local boss = (lastKill and lastKill.instance == scope and GetTime() - lastKill.at <= 180) and lastKill.boss or "(no boss just killed)"
        DungeonMapDB.realDrops = DungeonMapDB.realDrops or {}
        local d = DungeonMapDB.realDrops[scope] or {}
        DungeonMapDB.realDrops[scope] = d
        d[boss] = (d[boss] or 0) + change
        return true
    end
    return false
end

local f = CreateFrame("Frame")
pcall(f.RegisterEvent, f, "LOOT_OPENED")
pcall(f.RegisterEvent, f, "CURRENCY_DISPLAY_UPDATE")
pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
f:SetScript("OnEvent", function(_, event, ...)
    if not DungeonMapDB then return end
    if event == "PLAYER_ENTERING_WORLD" then
        clear() -- a new zone, a reload or leaving the dungeon: nothing to remind of
        updateScope()
        if not scope and IsInInstance() then
            -- say in the log why a dungeon does not count (name, id, recommended level), so "no reminder" can be traced
            local name, _, _, _, _, _, _, iid = GetInstanceInfo()
            local d = type(iid) == "number" and ns.Dungeons and ns.Dungeons[iid]
            scopeName = name
            rec(format("entered, not counted: id=%s known=%s raid=%s recMin=%s", show(iid), tostring(d and true or false), tostring(d and d.raid), tostring(d and d.recMin)))
            scopeName = nil
        end
        if scope then
            rec("entered")
            if not scanned and ns.ProbeCurrency then
                scanned = true
                C_Timer.After(8, function() pcall(ns.ProbeCurrency, true) end)
            end
        end
    elseif not scope then
        return
    elseif event == "LOOT_OPENED" then
        pcall(onLoot)
        if pending then clear() end -- a loot window after the kill counts as looted (OQ-052: it cannot tell the boss from a trash corpse yet)
    elseif event == "CURRENCY_DISPLAY_UPDATE" then
        local ok, rose = pcall(onCurrency, ...)
        if ok and rose and pending then clear() end
    end
end)
