-- DEVELOPER ONLY, NOT SHIPPED: tools/package.py leaves this file (and its line in the TOC) out of the release zip (D-078).
-- View the quests as the other faction, to test Alliance quests on a Horde character (and the other way round).
-- /dm dropmarkers <questID> deletes the markers recorded in game for a quest; /dm dropboss <name> forgets a boss position recorded in game.
-- /dm devtimer [instanceID] shows the time in dungeon window outside a dungeon, with a made-up run, to work on its layout; /dm devtimer off puts everything back.
-- /dm runlist [text] lists the runs you hold (your own "o1, o2 ..." and the ones received from others "b1, b2 ..."), newest first, optionally only those that match the text
-- (a dungeon, a player); /dm rundel o1 b3 ... deletes them. A deleted run is remembered (DungeonMapDB.deletedRuns) so it does not come back when others share it again.
-- /dm borders [words] opens a browser for border and frame art (shape and tint buttons); see the block above.
-- A button in edit mode cycles: real faction -> Alliance -> Horde; /dm viewas alliance|horde|off does the same. Kept for this session only (not saved).
local _, ns = ...

local NAME = { A = "Alliance", H = "Horde" }

local function set(f)
    ns.devFaction = f
    ns.Print(f and format("DEV: quests are shown as %s now (this session only; /dm viewas off to go back). Quests you do not have are not marked as started or done.", NAME[f])
        or "DEV: quests are shown for your own faction again.")
    if ns.RefreshMap then ns.RefreshMap() end
end

local function cycle()
    local nextF = { [false] = "A", A = "H", H = false }
    set(nextF[ns.devFaction or false] or nil)
end

-- /dm devtimer: the time in dungeon window outside a dungeon. ns.GetCurrentInstance answers with the chosen dungeon while it is on (a real dungeon wins), and a made-up
-- visit (the clock at 12:34, the first bosses defeated) is put in DungeonMapDB.visit; /dm devtimer off restores what was there. Not saved: /reload ends it.
local devTimer, devTimerOff
local function devTimerOn(inst)
    if devTimer then devTimerOff() end
    if not ns.Dungeons[inst] then ns.Print("DEV: no dungeon with the map id " .. tostring(inst) .. ".") return end
    devTimer = { inst = inst, realGet = ns.GetCurrentInstance, oldVisit = DungeonMapDB.visit, oldShow = DungeonMapDB.showSplits }
    local real = ns.GetCurrentInstance
    ns.GetCurrentInstance = function(...) return real(...) or inst end
    local now = time()
    local v = { fmt = 2, instance = inst, entered = now - 800, started = now - 754, startedBy = "combat", kills = {}, refs = {}, routesDone = {}, pulls = {}, deaths = 1, level = 30, members = {}, size = 5 }
    local names = ns.SplitLineup and ns.SplitLineup(inst, nil) or {}
    local t = 0
    for i, name in ipairs(names) do
        if i > 3 then break end
        t = t + 140 + i * 40
        v.kills[ns.NormName(name)] = t
    end
    DungeonMapDB.visit = v
    DungeonMapDB.showSplits = true
    ns.Print(format("DEV: the time in dungeon window is shown for %s with a made-up run. /dm devtimer off to end it.", ns.Dungeons[inst].name))
    if ns.SplitsRefresh then ns.SplitsRefresh() end
end
function devTimerOff()
    if not devTimer then return end
    ns.GetCurrentInstance = devTimer.realGet
    DungeonMapDB.visit = devTimer.oldVisit
    DungeonMapDB.showSplits = devTimer.oldShow
    devTimer = nil
    ns.Print("DEV: the time in dungeon window is back to normal.")
    if ns.SplitsRefresh then ns.SplitsRefresh() end
end

-- Runs: list and delete (own runs and the ones received from others). Local to this game: nothing is told to anyone, and the shipped addon is not involved.
local listed = {} -- token -> { list, run }
local function runLine(tag, r)
    local d = ns.Dungeons[r.inst]
    return format("%s: %s %s%s, %s, %s, %s%s", tag, d and d.name or r.inst, r.rname or "", (r.bracket == "over") and " (over)" or "", ns.FormatTime and ns.FormatTime(r.total or 0) or tostring(r.total),
        tostring(r.by or "?"), date and date("%d.%m %H:%M", r.finished or 0) or "", r.ranked and "" or " [not ranked]")
end
local function runList(filter)
    listed = {}
    filter = filter and filter:lower() or ""
    local shown = 0
    for _, def in ipairs({ { "o", DungeonMapDB.runs or {} }, { "b", DungeonMapDB.board or {} } }) do
        local rows = {}
        for _, r in ipairs(def[2]) do rows[#rows + 1] = r end
        table.sort(rows, function(a, b) return (a.finished or 0) > (b.finished or 0) end)
        for i, r in ipairs(rows) do
            local tag = def[1] .. i
            local line = runLine(tag, r)
            if filter == "" or line:lower():find(filter, 1, true) then
                listed[tag] = { def[2], r }
                if shown < 40 then ns.Print(line) end
                shown = shown + 1
            end
        end
    end
    ns.Print(format("DEV: %d run(s)%s. /dm rundel o1 b3 ... deletes the ones you name (the first 40 are listed; give some text to narrow it down).", shown, filter ~= "" and (" matching '" .. filter .. "'") or ""))
end
local function runDelete(tokens)
    DungeonMapDB.deletedRuns = DungeonMapDB.deletedRuns or {}
    local n = 0
    for tok in tokens:gmatch("%S+") do
        local e = listed[tok:lower()]
        if not e then ns.Print("DEV: " .. tok .. " is not in the last list (/dm runlist first).")
        else
            for i = #e[1], 1, -1 do
                if e[1][i] == e[2] then
                    if e[2].id then DungeonMapDB.deletedRuns[e[2].id] = time() end
                    table.remove(e[1], i)
                    listed[tok:lower()] = nil
                    n = n + 1
                    break
                end
            end
        end
    end
    ns.Print(format("DEV: %d run(s) deleted. The numbers changed: /dm runlist again before the next delete.", n))
    if ns.RefreshMap then ns.RefreshMap() end
end
local function purgeDeleted()
    local gone = DungeonMapDB and DungeonMapDB.deletedRuns
    if not gone or not next(gone) then return end
    for _, list in ipairs({ DungeonMapDB.board or {}, DungeonMapDB.runs or {} }) do
        for i = #list, 1, -1 do if list[i].id and gone[list[i].id] then table.remove(list, i) end end
    end
end
if ns.CommsReceive then -- what others share is checked against the deleted ones, so a run you removed does not come back
    local origReceive = ns.CommsReceive
    ns.CommsReceive = function(...)
        local r = origReceive(...)
        purgeDeleted()
        return r
    end
end

-- /dm borders [words]: a browser for border and frame art, built like /dm icons but made for borders (bigger cells, a few rules). With no words it lists every atlas whose
-- name has border, frame, ring, rim, edge, bevel, outline or plate in it; words narrow it (all must be in the name). Buttons: Shape (all / square: a thumbnail frame /
-- wide: a row frame) and Tint (none / iron / bronze / silver / gold: how the art looks with a vertex colour, to see which frames can be recoloured). Hover for the name and
-- size, click to put the name in the box at the bottom. Needs C_Texture.GetAtlasElements (the client's atlas list).
local B_KEYS = { "border", "frame", "ring", "rim", "edge", "bevel", "outline", "plate" }
local B_COLS, B_CELL, B_MAX = 8, 88, 400
local TINTS = { { "none", 1, 1, 1 }, { "iron", 0.55, 0.57, 0.6 }, { "bronze", 0.8, 0.5, 0.2 }, { "silver", 0.85, 0.87, 0.9 }, { "gold", 1, 0.82, 0.1 } }
local SHAPES = { "all", "square", "wide" }
local bWin, bCells, bNames = nil, {}, nil
local bTint, bShape = 1, 1
local function bAll()
    if bNames then return bNames end
    if not (C_Texture and C_Texture.GetAtlasElements) then return nil end
    local ok, list = pcall(C_Texture.GetAtlasElements)
    if not (ok and type(list) == "table") then return nil end
    bNames = {}
    for _, n in ipairs(list) do if type(n) == "string" then bNames[#bNames + 1] = n end end
    table.sort(bNames)
    return bNames
end
local function bSize(n)
    local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(n)
    return info and info.width or 0, info and info.height or 0
end
local function bMatch(filter)
    local words = {}
    for w in (filter or ""):lower():gmatch("%S+") do words[#words + 1] = w end
    local all, out, total = bAll(), {}, 0
    if not all then return out, 0 end
    for _, n in ipairs(all) do
        local low, ok = n:lower(), true
        if #words == 0 then
            ok = false
            for _, k in ipairs(B_KEYS) do if low:find(k, 1, true) then ok = true break end end
        else
            for _, w in ipairs(words) do if not low:find(w, 1, true) then ok = false break end end
        end
        if ok and bShape > 1 then
            local w, h = bSize(n)
            if w == 0 or h == 0 then ok = false
            else
                local a = w / h
                if bShape == 2 then ok = a >= 0.75 and a <= 1.35 else ok = a > 1.8 end
            end
        end
        if ok then
            total = total + 1
            if #out < B_MAX then out[#out + 1] = n end
        end
    end
    return out, total
end
local function bCell(i)
    local c = bCells[i]
    if c then return c end
    c = CreateFrame("Button", nil, bWin.content)
    c:SetSize(B_CELL, B_CELL)
    c.bg = c:CreateTexture(nil, "BACKGROUND")
    c.bg:SetAllPoints()
    c.bg:SetColorTexture(0.1, 0.1, 0.1, 0.9)
    c.tex = c:CreateTexture(nil, "ARTWORK")
    c.tex:SetPoint("CENTER")
    c:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    c:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.atlas or "")
        local w, h = bSize(self.atlas)
        if w > 0 then GameTooltip:AddLine(format("%d x %d", w, h), 0.8, 0.8, 0.8) end
        GameTooltip:Show()
    end)
    c:SetScript("OnLeave", function() GameTooltip:Hide() end)
    c:SetScript("OnClick", function(self)
        bWin.pick:SetText(self.atlas or "")
        bWin.pick:HighlightText()
        bWin.pick:SetFocus()
    end)
    bCells[i] = c
    return c
end
local function bRefresh()
    local list, total = bMatch(bWin.filter:GetText())
    local t = TINTS[bTint]
    for i, n in ipairs(list) do
        local c = bCell(i)
        c.atlas = n
        local ok = pcall(c.tex.SetAtlas, c.tex, n)
        local w, h = bSize(n)
        if w == 0 then w, h = B_CELL, B_CELL end
        local k = math.min(1, (B_CELL - 6) / math.max(w, h))
        c.tex:SetSize(math.max(4, w * k), math.max(4, h * k))
        c.tex:SetVertexColor(t[2], t[3], t[4])
        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", bWin.content, "TOPLEFT", ((i - 1) % B_COLS) * (B_CELL + 3), -math.floor((i - 1) / B_COLS) * (B_CELL + 3))
        c:Show()
        if not ok then c.tex:SetColorTexture(1, 0, 0, 0.4) end
    end
    for i = #list + 1, #bCells do bCells[i]:Hide() end
    bWin.content:SetHeight(math.max(10, math.ceil(#list / B_COLS) * (B_CELL + 3)))
    bWin.shape:SetText("Shape: " .. SHAPES[bShape])
    bWin.tint:SetText("Tint: " .. t[1])
    if not bAll() then bWin.count:SetText("This client has no atlas list: use /dm icons with exact names.")
    else bWin.count:SetText(format("%d found%s", total, total > #list and format(" (first %d: add a word)", #list) or "")) end
end
-- /dm borders dump [words]: writes the matching atlas names with their sizes to DungeonMapDB.probe.atlases (after /reload they are in the saved variables, where
-- the maintainer's tools can read them). No words = all of them (several thousand names).
local function bordersDump(filter)
    local words = {}
    for w in (filter or ""):lower():gmatch("%S+") do words[#words + 1] = w end
    local all = bAll()
    if not all then ns.Print("This client has no atlas list.") return end
    local out = {}
    for _, n in ipairs(all) do
        local low, ok = n:lower(), true
        for _, w in ipairs(words) do if not low:find(w, 1, true) then ok = false break end end
        if ok then
            local w, h = bSize(n)
            out[#out + 1] = n .. " " .. w .. "x" .. h
        end
    end
    DungeonMapDB.probe = DungeonMapDB.probe or {}
    DungeonMapDB.probe.atlases = { filter = filter or "", when = time and time() or 0, list = out }
    ns.Print(format("Saved %d atlas names. /reload to write them to the saved variables file.", #out))
end
local function bordersShow(filter)
    if not CreateFrame then return end
    if not bWin then
        local f = ns.NewWindow and ns.NewWindow("DungeonMapBorders") or CreateFrame("Frame", "DungeonMapBorders", UIParent, "BasicFrameTemplateWithInset")
        f:SetSize(B_CELL * B_COLS + B_COLS * 3 + 60, 600)
        f:SetPoint("CENTER")
        f:SetFrameStrata("DIALOG")
        f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
        if f.SetTitle then f:SetTitle("Borders in the game (developer)") end
        f.filter = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
        f.filter:SetSize(180, 22); f.filter:SetPoint("TOPLEFT", 22, -34); f.filter:SetAutoFocus(false); f.filter:SetMaxLetters(60)
        f.filter:SetScript("OnTextChanged", function(_, user) if user and bWin then bRefresh() end end)
        f.filter:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        f.shape = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        f.shape:SetSize(110, 22); f.shape:SetPoint("LEFT", f.filter, "RIGHT", 12, 0)
        f.shape:SetScript("OnClick", function() bShape = bShape % #SHAPES + 1; bRefresh() end)
        f.tint = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        f.tint:SetSize(110, 22); f.tint:SetPoint("LEFT", f.shape, "RIGHT", 6, 0)
        f.tint:SetScript("OnClick", function() bTint = bTint % #TINTS + 1; bRefresh() end)
        f.count = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        f.count:SetPoint("LEFT", f.tint, "RIGHT", 12, 0)
        f.scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
        f.scroll:SetPoint("TOPLEFT", 18, -64); f.scroll:SetPoint("BOTTOMRIGHT", -34, 44)
        f.content = CreateFrame("Frame", nil, f.scroll)
        f.content:SetSize(B_CELL * B_COLS + B_COLS * 3, 10)
        f.scroll:SetScrollChild(f.content)
        f.pick = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
        f.pick:SetSize(B_CELL * B_COLS - 40, 22); f.pick:SetPoint("BOTTOMLEFT", 22, 14); f.pick:SetAutoFocus(false)
        f.pick:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        bWin = f
    end
    bWin:Show()
    if filter and filter ~= "" then bWin.filter:SetText(filter) end
    bRefresh()
end

-- /dm viewas: wrap the slash handler so Commands.lua (shipped) does not know about it
-- /dm fakeloot [roll|loot|dropped|all] [itemID]: fakes the alert for one of your favourites (a random one, or the item id given) to test the toast, sound and chat line
-- without a dungeon. It calls ns.FavouriteAlert directly, so the event parsing itself is not exercised. Temporary test tool, not shipped.
local function fakeLoot(args)
    local kind, id = "all", nil
    for w in (args or ""):gmatch("%S+") do
        if tonumber(w) then id = tonumber(w)
        elseif w == "roll" or w == "loot" or w == "dropped" or w == "all" then kind = w end
    end
    if not id then
        local list = {}
        for k in pairs(DungeonMapDB.favItems or {}) do list[#list + 1] = k end
        if #list == 0 then ns.Print("DEV: you have no favourite items. Click a star in the journal's loot list first (or give an item id: /dm fakeloot 1520).") return end
        id = list[math.random(#list)]
    elseif not ns.IsFavourite(id) then
        ns.Print("DEV: item " .. id .. " is not a favourite, so the alert would not show. Star it first.")
        return
    end
    local steps = { roll = { "up for roll" }, loot = { "in the loot" }, dropped = { "dropped" }, all = { "up for roll", "in the loot", "dropped" } }
    local link = select(2, pcall(function() return select(2, C_Item.GetItemInfo(id)) end))
    for i, what in ipairs(steps[kind]) do
        C_Timer.After((i - 1) * 4, function()
            if not ns.FavouriteAlert(id, what, type(link) == "string" and link or nil) then
                ns.Print("DEV: no alert (the alerts option is off, or the item is not a favourite).")
            end
        end)
    end
    ns.Print(format("DEV: fake alert for item %d (%s).", id, kind))
end

local orig = SlashCmdList.DUNGEONMAP
SlashCmdList.DUNGEONMAP = function(msg)
    local fl = type(msg) == "string" and msg:match("^%s*fakeloot%s*(.-)%s*$")
    if fl then fakeLoot(fl) return end
    local arg = type(msg) == "string" and msg:match("^%s*viewas%s*(%S*)%s*$")
    if arg then
        arg = arg:lower()
        if arg == "alliance" or arg == "a" then set("A")
        elseif arg == "horde" or arg == "h" then set("H")
        elseif arg == "off" then set(nil)
        else cycle() end
        return
    end
    if type(msg) == "string" and msg:match("^%s*borders") then
        local rest = msg:match("^%s*borders%s*(.-)%s*$")
        local dumpArg = rest:match("^dump%s*(.-)$")
        if dumpArg then bordersDump(dumpArg) else bordersShow(rest) end
        return
    end
    if type(msg) == "string" and (msg:match("^%s*runlist") ) then
        runList(msg:match("^%s*runlist%s*(.-)%s*$"))
        return
    end
    local del = type(msg) == "string" and msg:match("^%s*rundel%s+(.-)%s*$")
    if del then runDelete(del) return end
    local dt = type(msg) == "string" and msg:match("^%s*devtimer%s*(%S*)%s*$")
    if dt then
        if dt == "off" then devTimerOff()
        else devTimerOn(tonumber(dt) or 36) end -- (Deadmines unless you give a dungeon's map id)
        return
    end
    local dropBoss = type(msg) == "string" and msg:match("^%s*dropboss%s+(.-)%s*$")
    if dropBoss and dropBoss ~= "" then -- /dm dropboss <name>: forget the position recorded in game for that boss (the shipped one comes back)
        local n = 0
        for _, bosses in pairs(DungeonMapDB.manual or {}) do
            if bosses[dropBoss] then bosses[dropBoss] = nil; n = n + 1 end
        end
        ns.Print(format("DEV: %d recorded position(s) of %s removed (the shipped position is used again after /reload).", n, dropBoss))
        if ns.RefreshMap then ns.RefreshMap() end
        return
    end
    local drop = type(msg) == "string" and msg:match("^%s*dropmarkers%s+(%d+)%s*$")
    if drop then -- /dm dropmarkers <questID>: delete the quest markers recorded in game for that quest (a wrong pick that cannot be shift-clicked away)
        local id, n = tonumber(drop), 0
        for _, floors in pairs(DungeonMapDB.markers or {}) do
            for _, list in pairs(floors) do
                for i = #list, 1, -1 do
                    if list[i].quest == id then table.remove(list, i); n = n + 1 end
                end
            end
        end
        ns.Print(format("DEV: %d recorded marker(s) of quest %d removed (shipped markers are not touched).", n, id))
        if ns.RefreshMap then ns.RefreshMap() end
        return
    end
    return orig(msg)
end

-- the edit-mode button, made when the map view exists and shown only in edit mode
local btn
local function update()
    local view = _G.DungeonMapView
    if not view then return end
    if not btn then
        btn = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
        btn:SetFrameLevel(view:GetFrameLevel() + 100)
        btn:SetSize(170, 22)
        btn:SetPoint("TOPLEFT", view, "TOPLEFT", 8, -8)
        btn:SetScript("OnClick", cycle)
        btn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText("Developer: view quests as")
            GameTooltip:AddLine("Cycles your own faction, Alliance and Horde, to test the quests of the other side. Not saved, not in the release.", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", GameTooltip_Hide)
    end
    btn:SetText("View as: " .. (ns.devFaction and NAME[ns.devFaction] or "my faction"))
    btn:SetShown(ns.editing and true or false)
end
hooksecurefunc(ns, "RefreshMap", update)
