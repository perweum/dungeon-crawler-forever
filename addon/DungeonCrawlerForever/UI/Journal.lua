-- The journal: a landing page for every dungeon and raid (a grid of cards with the dungeon's loading screen), a second way into the maps.
-- It is a frame of its own over the world map's canvas, never part of the dungeon view: opening a card hides it and shows the dungeon in the normal view,
-- the "Journal" button in that view brings it back (search text and scroll position kept). Opens with /dm list, the options, the dungeon picker.
-- Data: ns.Dungeons (what exists), ns.Journal (Data/Journal.lua: loading screen FileDataID + the version that added it), ns.GetDungeonList (hidden rules).
local _, ns = ...

local GAP, MIN_CARD = 10, 230
local HEADER_H = 46
local BAND_H = 26

-- The loading screens are cropped to the painted band (texture coordinates l, r, t, b), so every card shows a clean 2:1 picture. "classic": a 2048x2048
-- texture with the WoW logo on top and a bronze frame; "new": 2992x1684 with transparent bands above and below. Measured on build 1.60.1.70862.
local CROP = { classic = { 0, 1, 0.30, 0.80 }, new = { 0.115, 0.885, 0.158, 0.842 } }

local frame, cards, heads = nil, {}, {}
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

local function bossNamed(it, key)
    for _, b in ipairs(it.bosses or it.d.bosses or {}) do
        if ns.NormName(b.name) == key then return b.name end
    end
end

local function newCard(parent)
    local c = CreateFrame("Button", nil, parent)
    c.art = c:CreateTexture(nil, "ARTWORK")
    c.art:SetAllPoints()
    c.shade = c:CreateTexture(nil, "OVERLAY", nil, 1)
    c.shade:SetPoint("BOTTOMLEFT")
    c.shade:SetPoint("BOTTOMRIGHT")
    c.shade:SetColorTexture(0, 0, 0, 0.72)
    c.name = c:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    c.name:SetPoint("LEFT", c.shade, "LEFT", 8, 0)
    c.name:SetJustifyH("LEFT")
    c.name:SetWordWrap(false)
    c.level = c:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    c.level:SetPoint("RIGHT", c.shade, "RIGHT", -8, 0)
    c.level:SetJustifyH("RIGHT")
    c.name:SetPoint("RIGHT", c.level, "LEFT", -6, 0)
    c.tagBg = c:CreateTexture(nil, "OVERLAY", nil, 1)
    c.tagBg:SetColorTexture(0, 0, 0, 0.7)
    c.tag = c:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    c.tag:SetPoint("TOPLEFT", 8, -6)
    c.tagBg:SetPoint("TOPLEFT", c.tag, "TOPLEFT", -4, 3)
    c.tagBg:SetPoint("BOTTOMRIGHT", c.tag, "BOTTOMRIGHT", 4, -3)
    c.note = c:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    c.note:SetPoint("TOPRIGHT", -8, -6)
    c.noteBg = c:CreateTexture(nil, "OVERLAY", nil, 1)
    c.noteBg:SetColorTexture(0, 0, 0, 0.7)
    c.noteBg:SetPoint("TOPLEFT", c.note, "TOPLEFT", -4, 3)
    c.noteBg:SetPoint("BOTTOMRIGHT", c.note, "BOTTOMRIGHT", 4, -3)
    c.edge = {}
    for i = 1, 4 do
        local t = c:CreateTexture(nil, "OVERLAY", nil, 2)
        t:SetColorTexture(1, 0.82, 0, 1)
        t:Hide()
        c.edge[i] = t
    end
    c.edge[1]:SetPoint("TOPLEFT"); c.edge[1]:SetPoint("TOPRIGHT"); c.edge[1]:SetHeight(2)
    c.edge[2]:SetPoint("BOTTOMLEFT"); c.edge[2]:SetPoint("BOTTOMRIGHT"); c.edge[2]:SetHeight(2)
    c.edge[3]:SetPoint("TOPLEFT"); c.edge[3]:SetPoint("BOTTOMLEFT"); c.edge[3]:SetWidth(2)
    c.edge[4]:SetPoint("TOPRIGHT"); c.edge[4]:SetPoint("BOTTOMRIGHT"); c.edge[4]:SetWidth(2)
    c:SetScript("OnEnter", function(self)
        for _, t in ipairs(self.edge) do t:Show() end
        local it = self.it
        if not it then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(it.name)
        if it.label ~= "" then
            GameTooltip:AddLine(it.raid and "Raid" or ((it.d and it.d.avail and "Recommended: level " or "Level ") .. it.label), ns.LevelColor(it.color))
            if not it.raid and it.d and it.d.avail then GameTooltip:AddLine("Available: level " .. it.d.avail, 0.8, 0.8, 0.8) end
        end
        if it.bossCount > 0 then GameTooltip:AddLine(format("%d bosses", it.bossCount), 0.8, 0.8, 0.8) end
        if self.hit then GameTooltip:AddLine("Boss: " .. self.hit, 0.5, 0.8, 1) end
        if it.preview then GameTooltip:AddLine("Preview map: boss positions are not known yet", 0.75, 0.75, 0.75, true) end
        GameTooltip:AddLine("Click to open the map", 0.5, 0.8, 1)
        GameTooltip:Show()
    end)
    c:SetScript("OnLeave", function(self)
        for _, t in ipairs(self.edge) do t:Hide() end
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
    frame = CreateFrame("Frame", "DungeonMapJournal", WorldMapFrame)
    local c = WorldMapFrame.ScrollContainer or WorldMapFrame
    frame:SetPoint("TOPLEFT", c, "TOPLEFT")
    frame:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT")
    frame:SetFrameStrata(WorldMapFrame:GetFrameStrata())
    frame:SetFrameLevel(_G.OpenMapAPI and ns.OPENMAP_LEVEL or (WorldMapFrame:GetFrameLevel() + 3000)) -- (over OpenMap's frames when it is loaded)
    frame:SetClipsChildren(true)
    frame:EnableMouse(true)
    frame.bg = frame:CreateTexture(nil, "BACKGROUND")
    frame.bg:SetAllPoints()
    frame.bg:SetColorTexture(0.06, 0.05, 0.03, 1)

    frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    frame.title:SetPoint("TOPLEFT", 56, -12) -- (the world map's own pin button sits in this corner, over the canvas)
    frame.title:SetText("Dungeons and Raids")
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
    frame.hint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    frame.hint:SetPoint("LEFT", box, "LEFT", 26, 0)
    frame.hint:SetText("Search dungeons and bosses")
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
        if frame:IsShown() then ns.RefreshJournal() end
    end)
    box:SetScript("OnEditFocusGained", function() frame.hint:Hide() end)
    box:SetScript("OnEditFocusLost", function(self) frame.hint:SetShown(self:GetText() == "") end)

    frame.scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
    ns.Kit.ScrollFade(frame.scroll, { 0.02, 0.02, 0.02 })
    frame.scroll:SetPoint("TOPLEFT", 14, -HEADER_H - 8)
    frame.scroll:SetPoint("BOTTOMRIGHT", -30, 10)
    frame.content = CreateFrame("Frame", nil, frame.scroll)
    frame.content:SetSize(10, 10)
    frame.scroll:SetScrollChild(frame.content)
    frame.empty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    frame.empty:SetPoint("TOP", frame.scroll, "TOP", 0, -40)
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
    frame:Hide()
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
    local q = ns.NormName(frame.search:GetText())
    local searching = q ~= ""
    for _, b in ipairs(frame.tabs) do b:SetEnabled(searching or b.key ~= tab) end

    local entries, shown = buildEntries(), {}
    for _, it in ipairs(entries) do
        local ok, hit = matches(it, q)
        local want = searching or ((tab == "raids") == (it.raid == true))
        if ok and want then shown[#shown + 1] = { it = it, hit = hit and bossNamed(it, hit) or nil } end
    end

    local W = math.max(120, frame.scroll:GetWidth() - 4)
    local cols = math.max(1, math.floor((W + GAP) / (MIN_CARD + GAP)))
    local cw = math.floor((W - (cols - 1) * GAP) / cols)
    local ch = math.floor(cw / 2)
    local strip = math.max(26, math.floor(ch * 0.2))
    frame.content:SetWidth(W)

    local y, col, ci, hi = 0, 0, 0, 0
    local function endRow()
        if col > 0 then y = y + ch + GAP; col = 0 end
    end
    local function header(text)
        endRow()
        hi = hi + 1
        local h = head(hi, frame.content)
        h:ClearAllPoints()
        h:SetPoint("TOPLEFT", frame.content, "TOPLEFT", 2, -(y + 4))
        h:SetText(text)
        h:Show()
        y = y + BAND_H + 4
    end

    local lastBand
    for _, s in ipairs(shown) do
        local it = s.it
        local band
        if searching then
            band = it.raid and "Raids" or "Dungeons"
        elseif it.raid then
            band = nil
        elseif it.lo then
            local b = math.floor(it.lo / 10) * 10
            band = b >= 60 and "Level 60" or format("Levels %d-%d", b, b + 9)
        else
            band = "Level unknown"
        end
        if band and band ~= lastBand then header(band) end
        lastBand = band
        ci = ci + 1
        local card = cards[ci]
        if not card then card = newCard(frame.content); cards[ci] = card end
        card.it, card.hit = it, s.hit
        card:SetSize(cw, ch)
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", frame.content, "TOPLEFT", col * (cw + GAP), -y)
        local j = ns.Journal and ns.Journal[it.id]
        if j and j.art then
            local crop = CROP[j.kind] or CROP.new
            card.art:SetTexture(j.art)
            card.art:SetTexCoord(crop[1], crop[2], crop[3], crop[4])
        else
            card.art:SetColorTexture(0.15, 0.12, 0.08, 1) -- no loading screen known: a plain card
        end
        card.shade:SetHeight(strip)
        card.name:SetText(it.name)
        card.name:SetTextColor(1, 1, 1)
        card.level:SetText(it.label)
        if it.raid then card.level:SetTextColor(0.9, 0.55, 0.2) else card.level:SetTextColor(ns.LevelColor(it.color)) end
        card.tag:SetText(it.isNew and "|cffffd100New|r" or "")
        card.tag:SetShown(it.isNew)
        card.tagBg:SetShown(it.isNew)
        local note = it.status == "classic" and "Classic data" or (it.preview and "Preview map" or nil)
        card.note:SetText(note or "")
        card.note:SetTextColor(0.8, 0.8, 0.8)
        card.note:SetShown(note ~= nil)
        card.noteBg:SetShown(note ~= nil)
        card:Show()
        col = col + 1
        if col >= cols then endRow() end
    end
    endRow()
    for i = ci + 1, #cards do cards[i]:Hide() end
    for i = hi + 1, #heads do heads[i]:Hide() end
    frame.content:SetHeight(math.max(y, 10))
    frame.empty:SetShown(#shown == 0)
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
        self:SetWidth(24 + (self.text:GetStringWidth() or 70))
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
    if onBar then
        sharing:SetPoint("RIGHT", ns.journalButton, "LEFT", -12, 0)
    else
        sharing:SetPoint("LEFT", ns.journalButton, "RIGHT", 12, 0)
    end
    sharing:SetFrameLevel(ns.journalButton:GetFrameLevel())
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
