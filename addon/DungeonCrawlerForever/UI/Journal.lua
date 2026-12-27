-- The journal: a landing page for every dungeon and raid (wide rows with the dungeon's loading screen in a border that shows your best: D-095; two columns when wide, two tabs when narrow), a second way into the maps.
-- It is a frame of its own over the world map's canvas, never part of the dungeon view: opening a card hides it and shows the dungeon in the normal view,
-- the "Journal" button in that view brings it back (search text and scroll position kept). Opens with /dm list, the options, the dungeon picker.
-- Data: ns.Dungeons (what exists), ns.Journal (Data/Journal.lua: loading screen FileDataID + the version that added it), ns.GetDungeonList (hidden rules).
local _, ns = ...

local GAP = 14 -- (room for the borders of two rows, which are drawn a little outside the cards)
ns.JournalWideMin = 760 -- the journal is two columns (dungeons | raids) from this width, else one list with two tabs
-- The search box is off for now (D-110): search is to become a tab of its own, over everything (dungeons, bosses, loot, quests ...) with relevant results,
-- not a filter inside the journal. The code below stays until that tab is built; nothing shows it.
local SEARCH = false
local HEADER_H = SEARCH and 46 or 10 -- the title row; a narrow journal has a second row (tabs and search): HEADER2_H
local HEADER2_H = 36
local LANE_TITLE_H = 44 -- the big "Dungeons" / "Raids" headings of the two columns
local BORDER = 20 -- thickness of the tier border (the tooltip border art, drawn so its line is on the card edge)
local BORDER_PAD = 6
local INSET = 2 -- the picture sits this far inside the card edge: under the border, so it fills the card
local BAND_H = 26

-- The loading screens are cropped to the painted band (texture coordinates l, r, t, b), so every card shows a clean 2:1 picture. "classic": a 2048x2048
-- texture with the WoW logo on top and a bronze frame; "new": 2992x1684 with transparent bands above and below. Measured on build 1.60.1.70862.
local CROP = { classic = { 0, 1, 0.30, 0.80 }, new = { 0.115, 0.885, 0.158, 0.842 } }

local frame, cards, heads, lanes = nil, {}, {}, {}
local tab = "dungeons" -- "dungeons" | "raids" (ignored while something is typed in the search box)

-- "0.1.19" -> 19 (the patch number; the addon is 0.1.x)
local function patchOf(v)
    local n = tostring(v or ""):match("^%d+%.%d+%.(%d+)")
    return n and tonumber(n) or nil
end

local function isNew(id)
    local j = ns.Journal and ns.Journal[id]
    local added = j and patchOf(j.added)
    local ver = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata("DungeonCrawlerForever", "Version")
    local cur = patchOf(ver)
    return added and cur and cur - added <= 3 or false -- "New" for the release that added it and the next three
end

local function hasBossPositions(list)
    for _, b in ipairs(list or {}) do
        if b.x and not b.trash then return true end
    end
    return false
end

-- Dungeons whose wings are separate journal entries (the same dungeon, but players look for "Lower" or "Upper" Blackrock Spire, or one of the Dire Maul
-- wings): { [instanceMapID] = true }. Other dungeons with wings (Scarlet Monastery) stay one entry. Short names people type in the search box:
local SPLIT_WINGS = { [229] = true, [429] = true }
local WING_ALIASES = {
    [229] = { [1] = { "lbrs", "lower brs" }, [2] = { "ubrs", "upper brs" } },
    [429] = { [1] = { "dme", "dm east", "diremaul east" }, [2] = { "dmw", "dm west", "diremaul west" }, [3] = { "dmn", "dm north", "diremaul north" } },
}

-- One entry per dungeon / raid (the dungeon list has one per wing; a dungeon in SPLIT_WINGS keeps one entry per wing here): { id, wing, name, raid, lo, hi,
-- label, color data, bosses = {boss tables}, names = {search keys}, ... }, sorted.
local function buildEntries()
    local byKey, out = {}, {}
    for _, e in ipairs(ns.GetDungeonList()) do
        local split = SPLIT_WINGS[e.id] and e.wing
        local key = e.id .. "/" .. (split and e.wing or 0)
        local it = byKey[key]
        if not it then
            local d = ns.Dungeons[e.id]
            it = { id = e.id, wing = split and e.wing or nil, name = split and e.name or d.name, raid = d.raid, status = d.status, d = d, names = {}, wings = {} }
            it.bosses = split and ns.GetBosses(e.id, nil, e.wing) or d.bosses or {}
            for _, a in ipairs(split and WING_ALIASES[e.id] and WING_ALIASES[e.id][e.wing] or {}) do it.names[#it.names + 1] = ns.NormName(a) end
            byKey[key] = it
            out[#out + 1] = it
        end
        if e.wing and not split then it.wings[#it.wings + 1] = e.name end
        local lo, hi = e.recMin, e.maxLevel
        if lo and hi then
            it.lo, it.hi = math.min(it.lo or lo, lo), math.max(it.hi or hi, hi)
        elseif e.minLevel and not it.lo then
            it.plus = e.minLevel
        end
    end
    for _, it in ipairs(out) do
        local d = it.d
        if not it.lo and d.recMin and d.recMax then it.lo, it.hi = d.recMin, d.recMax end
        if it.raid then
            it.label = "Raid"
        elseif it.lo then
            it.label = (it.lo == it.hi) and tostring(it.lo) or format("%d-%d", it.lo, it.hi)
        elseif it.plus then
            it.label = it.plus .. "+"
        else
            it.label = ""
        end
        it.sortLevel = it.lo or it.plus or 999
        it.color = { recMin = it.lo, recMax = it.hi, minLevel = it.plus or d.minLevel }
        it.preview = not hasBossPositions(it.bosses)
        it.isNew = isNew(it.id)
        it.bossCount = 0
        for _, b in ipairs(it.bosses) do
            if not b.trash then
                it.bossCount = it.bossCount + 1
                it.names[#it.names + 1] = ns.NormName(b.name)
            end
        end
        it.nameKey = ns.NormName(it.name)
        for _, w in ipairs(it.wings) do it.names[#it.names + 1] = ns.NormName(w) end
    end
    table.sort(out, function(a, b)
        if a.raid ~= b.raid then return not a.raid end
        if a.raid and ((a.d and a.d.top) == true) ~= ((b.d and b.d.top) == true) then return (a.d and a.d.top) == true end -- the new raids first
        if a.sortLevel ~= b.sortLevel then return a.sortLevel < b.sortLevel end
        return a.name < b.name
    end)
    return out
end

-- Does the search text match the dungeon, a wing or one of its bosses? Returns true, and the boss that matched (when it was a boss).
local function matches(it, q)
    if q == "" then return true end
    if it.nameKey:find(q, 1, true) then return true end
    for _, n in ipairs(it.names) do
        if n:find(q, 1, true) then return true, n end
    end
    return false
end

-- Loot: the item names are in the game's cache (the addon ships ids), so the first searches ask the client for the names it does not have yet; they arrive
-- as events and the list is searched again. A hit says which item and from which boss.
local lootIds, lootNorm, lootAsked = nil, {}, {}
local function lootList()
    if lootIds then return lootIds end
    lootIds = {}
    for inst, bosses in pairs(ns.Loot or {}) do
        for bossName, list in pairs(bosses) do
            for _, e in ipairs(list) do lootIds[#lootIds + 1] = { inst = inst, boss = bossName, id = e[1] } end
        end
    end
    return lootIds
end
local function itemKey(id)
    local k = lootNorm[id]
    if k then return k end
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
    if name and name ~= "" then
        lootNorm[id] = { ns.NormName(name), name }
        return lootNorm[id]
    end
    if not lootAsked[id] and C_Item and C_Item.RequestLoadItemDataByID and (ns.lootRequests or 0) < 400 then -- (a few hundred per search; the answers bring the next ones)
        lootAsked[id] = true
        ns.lootRequests = (ns.lootRequests or 0) + 1
        pcall(C_Item.RequestLoadItemDataByID, id)
    end
end
local lootByInst
local function lootHit(it, q)
    if #q < 3 then return nil end
    if not lootByInst then
        lootByInst = {}
        for _, e in ipairs(lootList()) do
            lootByInst[e.inst] = lootByInst[e.inst] or {}
            table.insert(lootByInst[e.inst], e)
        end
    end
    for _, e in ipairs(lootByInst[it.id] or {}) do
        local k = itemKey(e.id)
        if k and k[1]:find(q, 1, true) then return k[2] .. " (" .. e.boss .. ")" end
    end
end

local function bossNamed(it, key)
    for _, b in ipairs(it.bosses or it.d.bosses or {}) do
        if ns.NormName(b.name) == key then return b.name end
    end
end

local ROW_H = 72
local THUMB_H = ROW_H - 2 * INSET
local THUMB_W = THUMB_H * 2 -- the picture fills the card inside the border (the loading screens are 2:1)

-- a wide row: the loading screen as a small picture in a tier border, the name, what it is, and your best on the right
local function newCard(parent)
    local c = CreateFrame("Button", nil, parent)
    c.bg = c:CreateTexture(nil, "BACKGROUND")
    c.bg:SetAllPoints()
    c.bg:SetColorTexture(0, 0, 0, 0.25)
    c.grain = c:CreateTexture(nil, "BACKGROUND", nil, 0) -- the sidebar's grainy brown, at its own scale, a different piece for every row, faded
    c.grain:SetAllPoints()
    c.grain:SetAlpha(0.45)
    -- (states as in the boss rows: a warm tint and a bar when selected, the quest-title glow on hover)
    c.hl = c:CreateTexture(nil, "BACKGROUND", nil, 1)
    c.hl:SetAllPoints()
    c.hl:SetColorTexture(1, 0.78, 0.3, 0.07)
    c.hl:Hide()
    c.bar = c:CreateTexture(nil, "BORDER")
    c.bar:SetPoint("TOPLEFT", INSET, -INSET)
    c.bar:SetPoint("BOTTOMLEFT", INSET, INSET)
    c.bar:SetWidth(3)
    c.bar:SetColorTexture(0.86, 0.68, 0.22, 1)
    c.bar:Hide()
    c:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    local hover = c:GetHighlightTexture()
    if hover then hover:SetAlpha(0.28) end -- (the boss rows' glow, softer: it was very yellow on a wide card)
    c.thumb = CreateFrame("Frame", nil, c)
    c.thumb:SetWidth(THUMB_W)
    c.thumb:SetPoint("TOPLEFT", INSET, -INSET)
    c.thumb:SetPoint("BOTTOMLEFT", INSET, INSET)
    c.art = c.thumb:CreateTexture(nil, "ARTWORK")
    c.art:SetAllPoints()
    c.border = ns.Kit.TierBorder(c, BORDER, BORDER_PAD) -- around the whole card, on its edge
    c.name = c:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    c.name:SetPoint("TOPLEFT", c.thumb, "TOPRIGHT", 14, -9)
    c.name:SetJustifyH("LEFT")
    c.name:SetWordWrap(false)
    c.sub = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    c.sub:SetPoint("BOTTOMLEFT", c.thumb, "BOTTOMRIGHT", 14, 10)
    c.sub:SetJustifyH("LEFT")
    c.sub:SetWordWrap(false)
    c.best = c:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    c.best:SetPoint("TOPRIGHT", -18, -13)
    c.best:SetJustifyH("RIGHT")
    c.tier = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    c.tier:SetPoint("BOTTOMRIGHT", -18, 13)
    c.tier:SetJustifyH("RIGHT")
    -- "NEW": a gold badge on the corner of the picture (a dark label on gold, like a ribbon)
    c.badge = c.thumb:CreateTexture(nil, "OVERLAY", nil, 3)
    c.badge:SetColorTexture(0.95, 0.76, 0.18, 1)
    c.badgeText = c.thumb:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    c.badgeText:SetDrawLayer("OVERLAY", 4)
    c.badgeText:SetPoint("TOPLEFT", c.thumb, "TOPLEFT", 6, -4)
    c.badgeText:SetTextColor(0.1, 0.06, 0.02)
    c.badgeText:SetText("NEW")
    c.badge:SetPoint("TOPLEFT", c.thumb, "TOPLEFT", 0, 0)
    c.badge:SetPoint("BOTTOMRIGHT", c.badgeText, "BOTTOMRIGHT", 6, -3)
    c.badge:Hide(); c.badgeText:Hide()
    c:SetScript("OnEnter", function(self)
        local it = self.it
        if not it then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(it.name)
        if it.label ~= "" then
            GameTooltip:AddLine(it.raid and ns.RaidLabel(it.d) or ((it.d and it.d.avail and "Recommended: level " or "Level ") .. it.label), ns.LevelColor(it.color))
            if not it.raid and it.d and it.d.avail then GameTooltip:AddLine("Available: level " .. it.d.avail, 0.8, 0.8, 0.8) end
        end
        if it.bossCount > 0 then GameTooltip:AddLine(format("%d bosses", it.bossCount), 0.8, 0.8, 0.8) end
        if self.hit then GameTooltip:AddLine("Boss: " .. self.hit, 0.5, 0.8, 1) end
        if self.tierName then
            GameTooltip:AddLine(self.tierName .. (self.bestTime and (" - best " .. self.bestTime) or ""), 1, 1, 1)
        end
        if it.preview then GameTooltip:AddLine("Preview map: boss positions are not known yet", 0.75, 0.75, 0.75, true) end
        GameTooltip:AddLine("Click to open the map", 0.5, 0.8, 1)
        GameTooltip:Show()
    end)
    c:SetScript("OnLeave", function(self)
        GameTooltip:Hide()
    end)
    c:SetScript("OnClick", function(self)
        if self.it then ns.JournalOpen(self.it.id, self.it.wing) end
    end)
    return c
end

local function setTab(key)
    tab = key
    if frame then ns.RefreshJournal() end
end

local function build()
    if ns.EnsureView then ns.EnsureView() end -- the header (UI/Shell.lua) is built with the dungeon view
    frame = CreateFrame("Frame", "DungeonMapJournal", WorldMapFrame)
    local c = WorldMapFrame.ScrollContainer or WorldMapFrame
    frame:SetPoint("TOPLEFT", c, "TOPLEFT", 0, ns.Shell and -ns.Shell.HEAD_H or 0) -- under the header, whose first tab it is (UI/Shell.lua)
    frame:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT")
    frame:SetFrameStrata(WorldMapFrame:GetFrameStrata())
    frame:SetFrameLevel(_G.OpenMapAPI and ns.OPENMAP_LEVEL or (WorldMapFrame:GetFrameLevel() + 3000)) -- (over OpenMap's frames when it is loaded)
    frame:SetClipsChildren(true)
    frame:EnableMouse(true)
    frame.bg = frame:CreateTexture(nil, "BACKGROUND")
    frame.bg:SetAllPoints()
    frame.bg:SetColorTexture(0.08, 0.06, 0.04, 1) -- one flat dark brown: tiles of the grainy texture left seams, a stretched one smeared

    frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    frame.title:SetPoint("TOPLEFT", ns.Shell and 16 or 56, -12) -- (without the header the world map's own pin button sits in this corner, over the canvas)
    frame.title:SetText(ns.Shell and "" or "Dungeons and Raids") -- (the header says it)
    frame.tabs = {}
    for i, def in ipairs({ { "dungeons", "Dungeons" }, { "raids", "Raids" } }) do
        local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        b:SetSize(96, 24)
        b.controllerFocusAnchor = true
        b.key = def[1]
        b:SetText(def[2])
        b:SetScript("OnClick", function(self) setTab(self.key) end)
        frame.tabs[i] = b
    end
    frame.tabs[1]:SetPoint("LEFT", frame.title, "RIGHT", 24, 0)
    frame.tabs[2]:SetPoint("LEFT", frame.tabs[1], "RIGHT", 4, 0)

    local box = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    box:SetSize(250, 24)
    box:SetPoint("TOPRIGHT", -22, -11)
    box:SetAutoFocus(false)
    -- readable: our own dark field with a thin edge, white text in the normal font (the template's field was dark text on dark)
    for _, k in ipairs({ "Left", "Middle", "Right" }) do local t = box[k]; if type(t) == "table" and t.Hide then t:Hide() end end
    box:SetFontObject("GameFontHighlight")
    box:SetTextColor(1, 1, 1)
    box:SetHeight(26)
    box.back = box:CreateTexture(nil, "BACKGROUND")
    box.back:SetPoint("TOPLEFT", -2, 0); box.back:SetPoint("BOTTOMRIGHT", 2, 0)
    box.back:SetColorTexture(0.03, 0.026, 0.02, 1)
    box.edge = box:CreateTexture(nil, "BORDER")
    box.edge:SetPoint("TOPLEFT", box.back, "TOPLEFT", -1, 1); box.edge:SetPoint("BOTTOMRIGHT", box.back, "BOTTOMRIGHT", 1, -1)
    box.edge:SetColorTexture(0.45, 0.34, 0.17, 1)
    box:SetMaxLetters(40)
    box:SetTextInsets(24, 22, 0, 0) -- room for the magnifier on the left and the clear button on the right
    box:SetScript("OnEscapePressed", function(self)
        if self:GetText() ~= "" then self:SetText("") else self:ClearFocus() end
    end)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    frame.search = box
    -- a magnifying glass, so the box reads as a search box (the game's own atlas when this client has it, else the classic texture)
    local icon = box:CreateTexture(nil, "OVERLAY")
    icon:SetSize(16, 16)
    icon:SetPoint("LEFT", box, "LEFT", 5, -1)
    local atlas = "common-search-magnifyingglass"
    if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) then
        icon:SetAtlas(atlas)
    else
        icon:SetTexture("Interface\\Common\\UI-Searchbox-Icon")
    end
    icon:SetVertexColor(1, 0.82, 0)
    frame.searchIcon = icon
    if not SEARCH then box:Hide(); box:EnableKeyboard(false); icon:Hide() end
    frame.hint = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    frame.hint:SetTextColor(0.72, 0.66, 0.54)
    frame.hint:SetPoint("LEFT", box, "LEFT", 26, 0)
    frame.hint:SetText("Search dungeons, bosses and loot")
    local clear = CreateFrame("Button", nil, box)
    clear:SetSize(16, 16)
    clear:SetPoint("RIGHT", box, "RIGHT", -4, 0)
    clear:SetNormalTexture("Interface\\FriendsFrame\\ClearBroadcastIcon")
    clear:SetAlpha(0.7)
    clear:SetScript("OnEnter", function(self) self:SetAlpha(1) end)
    clear:SetScript("OnLeave", function(self) self:SetAlpha(0.7) end)
    clear:SetScript("OnClick", function() box:SetText(""); box:ClearFocus() end)
    clear:Hide()
    box:SetScript("OnTextChanged", function(self)
        local has = self:GetText() ~= ""
        clear:SetShown(has)
        frame.hint:SetShown(not has and not self:HasFocus())
        frame.scrollTop = true -- a new search starts at the top of the list
        if frame:IsShown() then ns.RefreshJournal() end
    end)
    if not SEARCH then frame.hint:Hide(); clear:Hide() end
    box:SetScript("OnEditFocusGained", function() frame.hint:Hide() end)
    box:SetScript("OnEditFocusLost", function(self) frame.hint:SetShown(self:GetText() == "") end)

    for i = 1, 2 do -- two lists: dungeons | raids side by side; on a narrow journal only the first is used (with the tabs)
        local lane = {}
        lane.scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
        ns.Kit.ScrollBar(lane.scroll)
        ns.Kit.ScrollFade(lane.scroll, { 0.08, 0.06, 0.04 })
        lane.content = CreateFrame("Frame", nil, lane.scroll)
        lane.content:SetSize(10, 10)
        lane.scroll:SetScrollChild(lane.content)
        lane.title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
        lane.title:SetTextColor(1, 0.82, 0)
        lanes[i] = lane
    end
    frame.scroll, frame.content = lanes[1].scroll, lanes[1].content
    frame.empty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    frame.empty:SetPoint("TOP", frame, "TOP", 0, -HEADER_H - 90)
    frame.empty:SetText("Nothing matches.")
    frame.empty:Hide()

    -- (no OnSizeChanged script: it would run inside the map's own resize chain; the size is compared here, a few times a second while shown)
    local jw, jh, since = nil, nil, 0
    frame:SetScript("OnUpdate", function(_, dt)
        since = since + dt
        if since < 0.1 then return end
        since = 0
        local w, h = frame:GetWidth(), frame:GetHeight()
        if w ~= jw or h ~= jh then jw, jh = w, h; ns.RefreshJournal() end
    end)
    frame:SetScript("OnHide", function()
        GameTooltip:Hide()
        if not (ns.ViewShown and ns.ViewShown()) and ns.HideCrumbs then ns.HideCrumbs() end -- (a dungeon view that takes over draws its own bar)
        if frame.keepButtons then frame.keepButtons = nil return end -- (a dungeon view takes over: OpenMap's buttons stay off)
        if not (ns.ViewShown and ns.ViewShown()) and ns.OpenMapRestoreButtons then ns.OpenMapRestoreButtons() end
    end)
    -- the names of the items arrive from the game a while after they were asked for: search again
    local ev = CreateFrame("Frame")
    for _, name in ipairs({ "ITEM_DATA_LOAD_RESULT", "GET_ITEM_INFO_RECEIVED" }) do pcall(ev.RegisterEvent, ev, name) end
    ev:SetScript("OnEvent", function()
        if frame and frame:IsShown() and frame.search:GetText() ~= "" and not frame.itemRefresh and C_Timer then
            frame.itemRefresh = true
            C_Timer.After(0.5, function()
                frame.itemRefresh = nil
                if frame:IsShown() then ns.RefreshJournal() end
            end)
        end
    end)
    frame:Hide()
    if ns.Shell then ns.Shell.AttachJournal(frame) end
end

local function head(i, parent)
    local h = heads[i]
    if not h then
        h = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        h:SetTextColor(1, 0.82, 0)
        heads[i] = h
    end
    return h
end

function ns.RefreshJournal()
    if not frame then return end
    ns.lootRequests = 0
    local q = ns.NormName(frame.search:GetText())
    local searching = q ~= ""
    local W = frame:GetWidth()
    local wide = W >= ns.JournalWideMin
    for _, b in ipairs(frame.tabs) do
        b:SetShown(not wide)
        b:SetEnabled(searching or b.key ~= tab)
    end
    -- the header: one row when wide (title, search at the right); a narrow journal has the tabs and the search on a second row of their own
    local top = wide and HEADER_H or (HEADER_H + HEADER2_H)
    local box = frame.search
    box:ClearAllPoints()
    frame.tabs[1]:ClearAllPoints(); frame.tabs[2]:ClearAllPoints()
    if wide then
        box:SetWidth(250)
        box:SetPoint("TOPRIGHT", -22, -11)
        frame.tabs[1]:SetPoint("LEFT", frame.title, "RIGHT", 24, 0)
    else
        frame.tabs[1]:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -(HEADER_H + 2))
        box:SetWidth(math.max(110, math.min(250, W - 16 - 2 * 100 - 16 - 26)))
        box:SetPoint("TOPRIGHT", -22, -(HEADER_H + 2))
    end
    frame.tabs[2]:SetPoint("LEFT", frame.tabs[1], "RIGHT", 4, 0)

    local entries = buildEntries()
    local dun, rai = {}, {}
    for _, it in ipairs(entries) do
        local ok, hit = matches(it, q)
        local item = searching and not ok and lootHit(it, q) or nil
        if ok or item then
            local s = { it = it, hit = hit and bossNamed(it, hit) or nil, item = item }
            if it.raid then rai[#rai + 1] = s else dun[#dun + 1] = s end
        end
    end
    -- where each list goes: wide = dungeons left, raids right; narrow = one list (the tab, or both while searching)
    local l1, l2 = lanes[1], lanes[2]
    local plan
    if wide then
        local half = math.floor(W / 2)
        l1.scroll:ClearAllPoints()
        l1.scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -top - LANE_TITLE_H)
        l1.scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT", half - 22, 10)
        l2.scroll:ClearAllPoints()
        l2.scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", half + 8, -top - LANE_TITLE_H)
        l2.scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -30, 10)
        l1.title:ClearAllPoints(); l1.title:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -top - 6)
        l2.title:ClearAllPoints(); l2.title:SetPoint("TOPLEFT", frame, "TOPLEFT", half + 10, -top - 6)
        l1.title:SetText(format("Dungeons  |cff9a9a9a%d|r", #dun)); l2.title:SetText(format("Raids  |cff9a9a9a%d|r", #rai))
        l1.title:Show(); l2.title:Show(); l2.scroll:Show()
        l1.w, l2.w = math.max(120, half - 22 - 14 - 4), math.max(120, W - half - 8 - 30 - 4)
        plan = { { l1, dun, true }, { l2, rai, false } }
    else
        l1.scroll:ClearAllPoints()
        l1.scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -top - 6)
        l1.scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -30, 10)
        l1.title:Hide(); l2.title:Hide(); l2.scroll:Hide()
        l1.w = math.max(120, W - 14 - 30 - 4)
        local list = {}
        if searching then
            for _, s in ipairs(dun) do list[#list + 1] = s end
            for _, s in ipairs(rai) do list[#list + 1] = s end
        else
            list = tab == "raids" and rai or dun
        end
        plan = { { l1, list, true } }
    end

    local ci, hi = 0, 0
    local shownCount = 0
    for _, p in ipairs(plan) do
        local lane, list, banded = p[1], p[2], p[3]
        local y, lastBand = 0, nil
        if wide and not banded and #dun > 0 then y = BAND_H + 4 end -- the raids line up with the first dungeon, which sits under a band heading
        lane.bandY = {}
        lane.content:SetWidth(lane.w)
        for _, s in ipairs(list) do
            local it = s.it
            local band
            if not banded or it.raid then
                band = (searching and not wide) and (it.raid and "Raids" or "Dungeons") or nil
            elseif it.lo then
                local b = math.floor(it.lo / 10) * 10
                band = b >= 60 and "Level 60" or format("Levels %d-%d", b, b + 9)
            else
                band = "Level unknown"
            end
            if band and band ~= lastBand then
                hi = hi + 1
                local h = head(hi, lane.content)
                h:SetParent(lane.content)
                h:ClearAllPoints()
                h:SetPoint("TOPLEFT", lane.content, "TOPLEFT", 2, -(y + 4))
                h:SetText(band)
                h:Show()
                lane.bandY[#lane.bandY + 1] = { floor = it.lo and (it.lo >= 60 and 60 or math.floor(it.lo / 10) * 10) or 999, y = y }
                y = y + BAND_H + 4
            end
            lastBand = band
            ci = ci + 1
            local card = cards[ci]
            if not card then card = newCard(lane.content); cards[ci] = card end
            card:SetParent(lane.content)
            card.it, card.hit = it, s.hit
            card:SetSize(lane.w - 2 * BORDER_PAD, ROW_H)
            card:ClearAllPoints()
            card:SetPoint("TOPLEFT", lane.content, "TOPLEFT", BORDER_PAD, -(y + BORDER_PAD))
            local j = ns.Journal and ns.Journal[it.id]
            if j and j.art then
                local crop = CROP[j.kind] or CROP.new
                card.art:SetTexture(j.art)
                card.art:SetTexCoord(crop[1], crop[2], crop[3], crop[4])
            elseif j and j.file then -- a picture shipped with the addon (2:1, already cropped), until the client has a loading screen of its own
                card.art:SetTexture(j.file)
                card.art:SetTexCoord(0, 1, 0, 1)
            else
                card.art:SetColorTexture(0.15, 0.12, 0.08, 1) -- no loading screen known: a plain picture
            end
            if not ns.Kit.Grain(card.grain, lane.w - 2 * BORDER_PAD, ROW_H, it.id * 7 + (it.wing or 0), nil) then card.grain:SetColorTexture(0.2, 0.14, 0.08, 0.3) end
            local off = it.status == "classic" -- a raid that is not out yet: the card is greyed out (still clickable)
            ns.GreyOut(card.art, off, 0.5)
            card.name:SetText(it.name)
            if off then card.name:SetTextColor(0.65, 0.65, 0.65) else card.name:SetTextColor(1, 1, 1) end
            local bits = {}
            if it.raid then bits[#bits + 1] = ns.RaidLabel(it.d) elseif it.label ~= "" then bits[#bits + 1] = "Level " .. it.label end
            if it.bossCount > 0 then bits[#bits + 1] = format("%d boss%s", it.bossCount, it.bossCount == 1 and "" or "es") end
            if off then bits[#bits + 1] = "Not out yet" elseif it.preview then bits[#bits + 1] = "Preview map" end
            if searching and s.hit then bits[#bits + 1] = "|cff80ccffBoss: " .. s.hit .. "|r" end
            if searching and s.item then bits[#bits + 1] = "|cff80ccffLoot: " .. s.item .. "|r" end
            card.sub:SetText(table.concat(bits, "  -  "))
            card.badge:SetShown(it.isNew == true)
            card.badgeText:SetShown(it.isNew == true)
            if off then card.sub:SetTextColor(0.55, 0.55, 0.55)
            elseif it.raid then card.sub:SetTextColor(0.9, 0.55, 0.2) else card.sub:SetTextColor(ns.LevelColor(it.color)) end
            local tier, best = ns.DungeonTier(it.id, it.wing)
            card.border:SetTier(tier)
            card.tierName = tier and ns.Kit.TIER_NAME[tier] or nil
            card.bestTime = best and ns.FormatTime(best) or nil
            if tier then
                local c = ns.Kit.TIER[tier]
                card.best:SetText(best and ns.FormatTime(best) or "Cleared")
                card.best:SetTextColor(c[1], c[2], c[3])
                card.tier:SetText(card.tierName)
                card.tier:SetTextColor(c[1], c[2], c[3])
            else
                card.best:SetText("")
                card.tier:SetText("Not cleared")
                card.tier:SetTextColor(0.5, 0.5, 0.5)
            end
            card.name:SetPoint("RIGHT", card, "RIGHT", -108, 0)
            card.sub:SetPoint("RIGHT", card, "RIGHT", -108, 0)
            local st = ns.GetState and ns.GetState()
            local active = st and st.instanceID == it.id and (it.wing == nil or it.wing == st.wing)
            card.hl:SetShown(active == true)
            card.bar:SetShown(active == true)
            card:Show()
            shownCount = shownCount + 1
            y = y + ROW_H + GAP
        end
        lane.content:SetHeight(math.max(y + BORDER_PAD, 10))
    end
    for i = ci + 1, #cards do cards[i]:Hide() end
    for i = hi + 1, #heads do heads[i]:Hide() end
    frame.empty:SetShown(shownCount == 0)
    -- on opening, the dungeon list is scrolled to the band of the player's level (once the list has its size)
    if frame.toLevel and not searching and plan[1][1].scroll:GetHeight() > 60 then
        frame.toLevel = nil
        local lvl = tonumber(UnitLevel and UnitLevel("player")) or 0
        local want, pick = lvl >= 60 and 60 or math.floor(lvl / 10) * 10, nil
        for _, bnd in ipairs(plan[1][1].bandY) do
            if bnd.floor <= want and bnd.floor ~= 999 then pick = bnd end
        end
        local lane = plan[1][1]
        local range = math.max(0, (lane.content:GetHeight() or 0) - lane.scroll:GetHeight())
        lane.scroll:SetVerticalScroll(pick and math.min(pick.y, range) or 0)
    end
    for _, lane in ipairs(lanes) do
        if frame.scrollTop then lane.scroll:SetVerticalScroll(0) end
        if lane.scroll.dcBar then lane.scroll.dcBar:Update() end -- the position stays inside the (shorter or longer) list
    end
    frame.scrollTop = nil
    if ns.Shell then ns.Shell.RefreshJournal() end
end

function ns.JournalShown() return frame and frame:IsShown() or false end
function ns.ControllerJournalRoot() return frame end

function ns.HideJournal(keepButtons)
    if not frame then return end
    if keepButtons and frame:IsShown() then frame.keepButtons = true end
    frame:Hide()
end

-- Show the journal over the world map (opening the map if needed). The dungeon view, if it was up, is closed; it comes back through a card.
function ns.ShowJournal()
    if not WorldMapFrame then return end
    if ns.EndRouteDrawing then ns.EndRouteDrawing() end
    if ns.editing and ns.ToggleEdit then ns.ToggleEdit() end
    if not frame then build() end
    ns.HideView()
    ns.OpenMapThen(function()
        if ns.OpenDungeonFullscreen then ns.OpenDungeonFullscreen() end
        ns.journalMapID = WorldMapFrame:GetMapID()
        if frame.fromDungeon then frame.fromDungeon = nil else frame.toLevel = true end -- (coming back from a dungeon keeps the place; a fresh open goes to your level)
        frame:Show()
        if ns.ShowJournalCrumbs then ns.ShowJournalCrumbs() end
        if ns.OpenMapHideButtons then ns.OpenMapHideButtons() end
        ns.RefreshJournal()
        -- (layout settles a frame later: the scroll area has its size then)
        C_Timer.After(0.05, function() if frame:IsShown() then ns.RefreshJournal() end end)
    end)
end

function ns.ToggleJournal()
    if ns.JournalShown() then
        ns.CloseMap()
    else
        ns.ShowJournal()
    end
end

-- A card was chosen: close the journal, open that dungeon's map (the dungeon picker and entrance pins use the same call).
function ns.JournalOpen(instanceID, wing)
    if frame then frame.fromDungeon = true end
    ns.HideJournal(true)
    ns.ShowInstance(instanceID, nil, true, wing)
end

-- The "Journal" button at the right end of the world map's navigation bar: there on every map (zones, continents, dungeons), so the journal is one click
-- away. A plain child of the map frame, nothing hooked. `showJournalButton` in the options turns it off.
local function keyText()
    local k1 = GetBindingKey and GetBindingKey("DUNGEONMAP_JOURNAL")
    return k1 and GetBindingText and GetBindingText(k1) or nil
end
ns.JournalKeyText = keyText

-- Where the button sits: at the right end of the navigation bar when that bar is on screen; when it is not (the controller layout of the map hides
-- it), in the top left corner of the map canvas, where the pad cursor reaches it like any other button. Placed again every time the map opens.
function ns.PlaceJournalButton()
    local b = ns.journalButton
    if not (b and WorldMapFrame) then return end
    local nav = WorldMapFrame.NavBar
    b:ClearAllPoints()
    local onBar = nav and nav.IsVisible and nav:IsVisible() and (nav:GetWidth() or 0) > 200
    if onBar then
        b:SetSize(ns.NAV_RESERVE - 8, 22)
        b:SetPoint("RIGHT", nav, "RIGHT", -6, 0)
        b:SetFrameLevel(nav:GetFrameLevel() + 60) -- (above our own crumb bar, which sits on the nav bar)
    else
        local canvas = WorldMapFrame.ScrollContainer or WorldMapFrame
        b:SetSize(96, 24)
        b:SetPoint("TOPLEFT", canvas, "TOPLEFT", 10, -10)
        b:SetFrameLevel(canvas:GetFrameLevel() + 120)
    end
    if ns.PlaceSharingIndicator then ns.PlaceSharingIndicator(onBar) end
end

-- The sharing status next to the Journal button: a dot and a word, so you can see at a glance whether your highscore runs go out (like a "Hosting On" light).
--   green  "Sharing On"       you chose Everyone or Guild and friends
--   grey   "Sharing Off"      you chose Don't share mine (your runs stay on this computer)
--   yellow "Sharing not set"  the sharing question is still open (until it is answered your runs stay private)
-- Click: the sharing window. Placed beside the Journal button (left of it on the navigation bar, right of it in the corner layout). `showSharingStatus` turns it off.
local DOT = "Interface\\COMMON\\Indicator-"
local sharing
function ns.SharingState()
    if not DungeonMapDB or not DungeonMapDB.shareAsked then return "unset" end
    if DungeonMapDB.shareScope == "none" then return "off" end
    return DungeonMapDB.shareScope == "guild" and "guild" or "everyone"
end

-- One indicator: a dot and a word. Made for the map (next to the Journal button) and for the time in dungeon window; ns.UpdateSharingIndicator refreshes all of them.
local indicators = {}
function ns.NewSharingStatus(parent, name)
    local f = CreateFrame("Button", name, parent)
    f:SetSize(110, 18)
    f.dot = f:CreateTexture(nil, "OVERLAY")
    f.dot:SetSize(14, 14)
    f.dot:SetPoint("LEFT", 0, 0)
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.text:SetPoint("LEFT", f.dot, "RIGHT", 4, 0)
    f.text:SetJustifyH("LEFT")
    f:SetScript("OnClick", function() if ns.ShowSharing then ns.ShowSharing() end end)
    f:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        local st = ns.SharingState()
        if st == "everyone" then
            GameTooltip:SetText("Sharing On")
            GameTooltip:AddLine("Your finished highscore runs go to your group, your guild and friends, and everyone with the addon you meet.", 1, 1, 1, true)
        elseif st == "guild" then
            GameTooltip:SetText("Sharing On: guild and friends")
            GameTooltip:AddLine("Your finished highscore runs go to your group, your guild and your friends who have the addon.", 1, 1, 1, true)
        elseif st == "off" then
            GameTooltip:SetText("Sharing Off")
            GameTooltip:AddLine("Your runs stay on this computer. You still pass on the runs other people shared with you.", 1, 1, 1, true)
        else
            GameTooltip:SetText("Sharing not set")
            GameTooltip:AddLine("You have not answered the sharing question yet, so your runs are not sent to anyone.", 1, 0.82, 0, true)
        end
        GameTooltip:AddLine("Click to change.", 0.6, 0.8, 1)
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)
    function f:Refresh()
        local st = ns.SharingState()
        local color, word, r, g, b
        if st == "everyone" or st == "guild" then color, word, r, g, b = "Green", "Sharing On", 0.4, 1, 0.5
        elseif st == "off" then color, word, r, g, b = "Gray", "Sharing Off", 0.65, 0.65, 0.65
        else color, word, r, g, b = "Yellow", "Sharing not set", 1, 0.82, 0.2 end
        self.dot:SetTexture(DOT .. color)
        self.text:SetText(word)
        self.text:SetTextColor(r, g, b)
        self.text:SetShown(not self.compact)
        self:SetWidth(self.compact and 16 or (24 + (self.text:GetStringWidth() or 70)))
    end
    f:Refresh()
    indicators[#indicators + 1] = f
    return f
end

function ns.EnsureSharingIndicator()
    if sharing or not WorldMapFrame then return end
    sharing = ns.NewSharingStatus(WorldMapFrame, "DungeonMapSharingStatus")
    sharing:SetHeight(22)
end

function ns.UpdateSharingIndicator()
    if not (DungeonMapDB and ns.isForever) then return end
    ns.EnsureSharingIndicator()
    for _, f in ipairs(indicators) do f:Refresh() end
    if sharing then
        sharing:SetShown(DungeonMapDB.showSharingStatus ~= false and ns.journalButton ~= nil and ns.journalButton:IsShown())
    end
end

function ns.PlaceSharingIndicator(onBar)
    if not (sharing and ns.journalButton) then return end
    sharing:ClearAllPoints()
    -- a small map has no room beside the Journal button (the crumbs of the navigation bar run up to it): then only the dot, inside the button's left end
    local nav = WorldMapFrame and WorldMapFrame.NavBar
    local compact = onBar and nav and (nav:GetWidth() or 0) < 820 or false
    if sharing.compact ~= compact then sharing.compact = compact; sharing:Refresh() end
    if compact then
        sharing:SetPoint("LEFT", ns.journalButton, "LEFT", 6, 0)
        sharing:SetFrameLevel(ns.journalButton:GetFrameLevel() + 5)
    elseif onBar then
        sharing:SetPoint("RIGHT", ns.journalButton, "LEFT", -12, 0)
        sharing:SetFrameLevel(ns.journalButton:GetFrameLevel())
    else
        sharing:SetPoint("LEFT", ns.journalButton, "RIGHT", 12, 0)
        sharing:SetFrameLevel(ns.journalButton:GetFrameLevel())
    end
end

function ns.UpdateJournalButton()
    if ns.journalButton then
        ns.EnsureSharingIndicator()
        ns.PlaceJournalButton()
        ns.journalButton:SetShown(DungeonMapDB and DungeonMapDB.showJournalButton ~= false)
        ns.UpdateSharingIndicator()
    end
end

function ns.EnsureJournalButton()
    if ns.journalButton or not WorldMapFrame then return end
    local b = CreateFrame("Button", "DungeonMapJournalButton", WorldMapFrame, "UIPanelButtonTemplate")
    b:SetSize(ns.NAV_RESERVE - 8, 22)
    b:SetText("Journal")
    b:SetScript("OnClick", function()
        if ns.JournalShown() then ns.HideJournal() else ns.ShowJournal() end
    end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:SetText("Dungeon Journal")
        GameTooltip:AddLine("Every dungeon and raid, with search.", 1, 1, 1, true)
        local k = keyText()
        GameTooltip:AddLine(k and ("Key: " .. k) or "No key set: Esc > Options > Keybindings > AddOns, or /dm keys", 0.6, 0.8, 1, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    ns.journalButton = b
    ns.UpdateJournalButton()
end
