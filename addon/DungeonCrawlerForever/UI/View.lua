-- Dungeon view: drawn inside the regular world map frame (same size/look), with a breadcrumb entry and a
-- boss panel on the right. Floor art = client tiles by FileDataID. Boss pins are clickable.
local _, ns = ...

local PIN_SIZE = 34 -- default; the real size comes from the options (DungeonMapDB.pinSize)
local SILVER = { 0.78, 0.80, 0.88 }
local PURPLE = { 0.68, 0.45, 0.95 } -- ring of a summoned boss (Dreadsteed, 0.5 gear ...)
local SAGE = { 0.55, 0.78, 0.6 } -- ring of an optional boss (one you do not have to kill: the Grim Guzzler regulars)
local GOLD = { 0.86, 0.68, 0.22 }
local SIDE_W = 400 -- sidebar width in the full-size map
local COMPACT_SIDE_W = 300 -- narrower panel beside the map when Blizzard's quest log is visible
local PANEL_W = SIDE_W
local GLOW = "Interface\\AddOns\\DungeonCrawlerForever\\Art\\glow"
local PIN_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"

local view, art, tileHost, tiles, pins, rows, itemRows, floorButtons, dungeonList, panel, crumbs
local ghostTiles = {} -- edit-mode overlay: another floor drawn faintly on top of the art (textures in tileHost, so they are cropped to the art and sit above its tiles)
local state = { instanceID = nil, floorIndex = 1, diff = nil, selected = nil }
ns.internalNav = false

-- Sidebar mode: "side" (next to the map), "hidden" (map only) or "wide" (sidebar over the whole view, no map).
-- Default: open in the full-size world map, closed in the small one. A choice made with the arrow / tab is remembered per window
-- size (DungeonMapDB.sideChoice); opening the sidebar by clicking a boss, and the wide view, are temporary (state.tempMode).
local function windowMode()
    local ok, max = pcall(function() return WorldMapFrame and WorldMapFrame.IsMaximized and WorldMapFrame:IsMaximized() end)
    return (ok and max) and "full" or "small"
end

-- The pages (Bosses, Quests, Highscore) use their side by side layout when the window is wide enough (the full-size map); in the small map they use the narrow
-- layouts of the boss panel (one column, details under the list).
local PAGE_WIDE_MIN = 900
local function pageWide()
    return view ~= nil and (view:GetWidth() or 0) >= PAGE_WIDE_MIN
end
ns.PageWide = function() return pageWide() end

-- the header, tool row and footer (UI/Shell.lua) must never break the map: an error there is kept and said once in chat
local function shellCall(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        ns.shellError = tostring(err)
        if not ns.shellErrorSaid then
            ns.shellErrorSaid = true
            ns.Print("Header problem (please report): " .. ns.shellError)
        end
    end
end

local function sideMode()
    local pg = state.page -- the header's tabs (UI/Shell.lua, D-109): Bosses, Quests and Highscore are the sidebar over the whole view, Settings has its own page over the map
    if pg == "bosses" or pg == "quests" or pg == "records" then return "wide" end
    if pg == "settings" then return "hidden" end
    if ns.editing then return "side" end -- edit mode picks bosses, quests and markers in the sidebar
    local m = state.tempMode
    if m == "wide" then return "side" end -- (a temporary "wide" from before the tabs: the panel beside the map)
    if m == "side" or m == "hidden" then return m end
    return (DungeonMapDB and DungeonMapDB.bossRail) and "side" or "hidden" -- the boss panel opens when a boss is clicked on the map (or stays open: option); Bosses tab = the whole view
end
-- The compact world map has less canvas because Blizzard keeps the quest log beside it. Keep the panel narrower
-- there, and let the dungeon art use the width this returns; do not resize or move Blizzard's own frames.
local function sideWidth()
    return windowMode() == "full" and SIDE_W or COMPACT_SIDE_W
end

-- Width taken from the map area by the sidebar (the map is centred in what is left).
local function reserved()
    return sideMode() == "side" and (sideWidth() + 12) or 0
end

local function container()
    return WorldMapFrame and (WorldMapFrame.ScrollContainer or WorldMapFrame)
end

-- Pins ----------------------------------------------------------------------------------------

local function setPortrait(tex, boss)
    if boss.trash then -- the "Trash" entry of a dungeon: no creature, a bag icon
        tex:SetTexture("Interface\\Icons\\INV_Misc_Bag_10")
        tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    elseif boss.display and SetPortraitTextureFromCreatureDisplayID then
        SetPortraitTextureFromCreatureDisplayID(tex, boss.display)
        tex:SetTexCoord(0.1, 0.9, 0.1, 0.9) -- model renders are small on a transparent square: crop in
    elseif boss.portrait then
        -- the Encounter Journal's creature pictures are 128 x 64 (twice as wide as high) with the creature in the middle: the middle square, so
        -- the picture is not squeezed into the round icon
        tex:SetTexture(boss.portrait)
        tex:SetTexCoord(0.25, 0.75, 0, 1)
    else
        tex:SetAtlas("DungeonSkull")
        tex:SetTexCoord(0, 1, 0, 1)
    end
end

local function addMask(owner, tex)
    local mask = owner:CreateMaskTexture()
    mask:SetTexture(PIN_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(tex)
    tex:AddMaskTexture(mask)
end

-- a boss picked anywhere (its picture on the map, a route step) is shown in the Bosses tab, whichever tab was open
local function showBossTab()
    if not ns.editing and (state.tab == "quests" or state.tab == "records") then state.tab = nil end
end

local function selectBoss(b, jumpToFloor)
    state.selected = b and b.id or nil
    if b then showBossTab() end
    local onCombined = state.floor and state.floor.combined and ns.CombinedPoint(state.floor, tonumber(b and b.floor), b and b.x or 0, b and b.y or 0)
    if jumpToFloor and b and b.floor and not onCombined then
        local floors = ns.GetFloors(state.instanceID, state.wing)
        for idx, fl in ipairs(floors or {}) do
            if fl.uiMapID == tonumber(b.floor) then state.floorIndex = idx end
        end
    end
    ns.RefreshMap()
    if b and ns.EnsureBossVisible then ns.EnsureBossVisible(b) end
end

-- "Locked: 3/5 defeated, resets in 2 h 15 min" under the clear time, or "Not locked"
local function timeLeft(sec)
    sec = math.max(0, math.floor(sec or 0))
    local d, h, m = math.floor(sec / 86400), math.floor(sec % 86400 / 3600), math.floor(sec % 3600 / 60)
    if d > 0 then return format("%d d %d h", d, h) end
    if h > 0 then return format("%d h %d min", h, m) end
    return format("%d min", math.max(m, 1))
end
function ns.LockoutText(id)
    local lock = ns.GetLockout(id)
    if lock then
        return format("|cffff8040Locked|r  %d/%d defeated, resets in %s", lock.killed, lock.total, timeLeft(lock.reset))
    end
    return "|cff9a9a9aNot locked|r"
end

local function onPinEnter(self)
    local b = self.boss
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(b.name)
    local lvl = not b.trash and ns.BossLevelText(state.instanceID, b.name)
    if lvl then GameTooltip:AddLine("Level " .. lvl, 1, 0.82, 0) end
    GameTooltip:AddLine(ns.IsKilled(b, state.instanceID) and "|cff00ff00Defeated|r" or "Not defeated", 1, 1, 1)
    if b.approx then GameTooltip:AddLine("Approximate position", 1, 0.6, 0.2) end
    if not b.trash then
        for _, s in ipairs(ns.BossQuestSources(state.instanceID, b.name)) do GameTooltip:AddLine(ns.QuestSourceText(s), 0.55, 0.85, 1, true) end
    end
    if not ns.editing then GameTooltip:AddLine("Double-click: open in the Bosses tab", 0.7, 0.7, 0.7) end
    if ns.editing then GameTooltip:AddLine("Edit mode: click the map to move this boss", 1, 0.82, 0) end
    GameTooltip:Show()
end

local function sizePin(p, size)
    p:SetSize(size, size)
    p.glow:SetSize((size + 12) * 2.1, (size + 12) * 2.1)
    p.rimDark:SetSize(size + 12, size + 12)
    p.rimGold:SetSize(size + 8, size + 8)
    p.hover:SetSize((size + 12) * 2.3, (size + 12) * 2.3)
    p.check:SetSize(math.max(12, size * 0.47), math.max(12, size * 0.47))
end

local function createPin(parent)
    local p = CreateFrame("Button", nil, parent or art)
    p:SetSize(PIN_SIZE, PIN_SIZE)
    p.glow = p:CreateTexture(nil, "BACKGROUND", nil, -1)
    p.glow:SetSize((PIN_SIZE + 12) * 2.1, (PIN_SIZE + 12) * 2.1)
    p.glow:SetPoint("CENTER")
    p.glow:SetTexture(GLOW) -- soft round halo for the selected boss
    p.glow:SetBlendMode("ADD")
    p.glow:SetVertexColor(1, 0.8, 0.2)
    p.back = p:CreateTexture(nil, "BACKGROUND", nil, 3) -- dark disc: transparent model renders sit on this, not on the gold rim
    p.back:SetAllPoints()
    p.back:SetColorTexture(0.08, 0.07, 0.06, 1)
    addMask(p, p.back)
    p.icon = p:CreateTexture(nil, "ARTWORK")
    p.icon:SetAllPoints()
    addMask(p, p.icon)
    -- border sits outside the portrait: a gold disc and a dark disc behind it, both cut round with the same mask
    p.rimDark = p:CreateTexture(nil, "BACKGROUND", nil, 1)
    p.rimDark:SetSize(PIN_SIZE + 12, PIN_SIZE + 12)
    p.rimDark:SetPoint("CENTER")
    p.rimDark:SetColorTexture(0.08, 0.05, 0.02, 1)
    addMask(p, p.rimDark)
    p.rimGold = p:CreateTexture(nil, "BACKGROUND", nil, 2)
    p.rimGold:SetSize(PIN_SIZE + 8, PIN_SIZE + 8)
    p.rimGold:SetPoint("CENTER")
    p.rimGold:SetColorTexture(0.86, 0.68, 0.22, 1)
    addMask(p, p.rimGold)
    p.check = p:CreateTexture(nil, "OVERLAY", nil, 2)
    p.check:SetSize(16, 16)
    p.check:SetPoint("BOTTOMRIGHT", 2, -2)
    p.check:SetAtlas("common-icon-checkmark")
    p.qbadge = p:CreateTexture(nil, "OVERLAY", nil, 3) -- a quest is tied to this boss (its item drops here, or it has to be killed)
    p.qbadge:SetSize(20, 20)
    p.qbadge:SetPoint("CENTER", p, "TOPRIGHT", -2, -2)
    p.qbadge:Hide()
    -- kill-order number on the pin (Atlas style)
    p.num = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.num:SetPoint("BOTTOMLEFT", -3, -3)
    local nf, nsz, nfl = p.num:GetFont()
    if nf then p.num:SetFont(nf, nsz, "OUTLINE") end
    -- hover glow like the game's own map icons (soft yellow-white halo around the whole pin)
    p.hover = p:CreateTexture(nil, "BACKGROUND", nil, -2) -- behind the portrait so only the halo outside it glows
    p.hover:SetTexture(GLOW)
    p.hover:SetBlendMode("ADD")
    p.hover:SetSize((PIN_SIZE + 12) * 2.3, (PIN_SIZE + 12) * 2.3)
    p.hover:SetPoint("CENTER")
    p.hover:SetVertexColor(1, 0.92, 0.6)
    p.hover:Hide()
    p:SetScript("OnEnter", function(self)
        self.hover:Show()
        onPinEnter(self)
    end)
    p:SetScript("OnLeave", function(self)
        self.hover:Hide()
        GameTooltip:Hide()
    end)
    p:SetScript("OnHide", function(self) self.hover:Hide() end)
    p:SetScript("OnClick", function(self) -- click: select the boss and open the sidebar if it is closed
        if ns.RouteTool() then ns.EditRouteStop(self.boss) return end -- route tool: a click on a boss adds it as a stop
        state.scrollTo = self.boss.id
        if state.groupKids and state.groupKids[self.boss.id] then -- an encounter with several opponents: show them
            state.expandedGroups = state.expandedGroups or {}
            state.expandedGroups[self.boss.id] = true
        end
        if sideMode() == "hidden" and not ns.editing then
            state.selected = self.boss.id
            showBossTab()
            ns.SetSideMode("side", true) -- the boss panel opens beside the map: you stay on the map
        else
            selectBoss(self.boss, false)
        end
    end)
    p:SetScript("OnDoubleClick", function(self) -- double click on the map: same, the wide view
        if ns.editing then return end
        state.scrollTo = self.boss.id
        selectBoss(self.boss, false)
        if state.page ~= "bosses" then ns.SetPage("bosses") end
    end)
    return p
end

-- Fill a pin from a boss (shared by the big map and the overview). idx = kill-order number.
local function fillPin(p, b, idx)
    local id = state.instanceID
    p.boss = b
    setPortrait(p.icon, b)
    local killed = ns.IsKilled(b, id)
    local rare = DungeonMapDB.markRares ~= false and ns.IsRare(id, b.name)
    local c = b.summoned and PURPLE or (b.optional and SAGE or (rare and SILVER or GOLD))
    p.rimGold:SetColorTexture(c[1], c[2], c[3], 1)
    p.check:SetShown(killed)
    local qs = not b.trash and ns.BossQuestSources(id, b.name) or {}
    p.qbadge:SetShown(#qs > 0)
    if #qs > 0 then ns.SetQuestMarker(p.qbadge) end
    p.icon:SetDesaturated(killed and DungeonMapDB.greyDefeated ~= false)
    p.glow:SetShown(state.selected == b.id)
    p.num:SetText(b.num and tostring(b.num) or "")
end

-- Floor markers: small icons for entrance / exit / stairs / portal.
local markerFrames = {}
local function createMarker(parent)
    local m = CreateFrame("Button", nil, parent)
    m.ring = m:CreateTexture(nil, "BACKGROUND") -- gold halo: the marker picked for linking, or the one you arrive at after travelling
    m.ring:SetPoint("CENTER")
    m.ring:SetTexture(GLOW)
    m.ring:SetBlendMode("ADD")
    m.ring:SetVertexColor(1, 0.85, 0.3)
    m.ring:Hide()
    m.icon = m:CreateTexture(nil, "ARTWORK")
    m.icon:SetAllPoints()
    m.letter = m:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge") -- link letter: both ends of a link carry the same one
    m.letter:SetPoint("LEFT", m, "RIGHT", 1, 0)
    m.letter:SetTextColor(0.55, 0.75, 1)
    local lf, ls = m.letter:GetFont()
    if lf then m.letter:SetFont(lf, ls, "OUTLINE") end
    m:SetScript("OnEnter", function(self)
        local kind = ns.MARKER_KINDS[self.mk.kind] or ns.MARKER_KINDS[ns.MARKER_ALIASES[self.mk.kind] or ""]
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(kind and kind.label or self.mk.kind)
        local qk = ns.MARKER_KINDS[self.mk.kind]
        if qk and qk.quest then
            local q = self.mk.quest and ns.QuestById(self.mk.instance, self.mk.quest)
            GameTooltip:AddLine((q and ns.QuestTitle(q) or (self.mk.quest and ("quest " .. self.mk.quest) or "no quest set")) .. (self.mk.quest and (" (" .. self.mk.quest .. ")") or ""), 1, 0.82, 0)
            if self.mk.label and self.mk.label ~= "" then GameTooltip:AddLine(self.mk.label, 0.9, 0.9, 0.9, true) end
        end
        -- other markers on the very same spot (a hand-in on a pick-up, two quests): one line each, so none is hidden behind the one on top
        for _, o in ipairs(ns.GetMarkers(self.mk.instance, self.mk.floor)) do
            local ok = ns.MARKER_KINDS[o.kind]
            if o ~= self.mk and ok and math.abs(o.x - self.mk.x) < 0.003 and math.abs(o.y - self.mk.y) < 0.003 and not (o.kind == self.mk.kind and o.quest == self.mk.quest) then
                local oq = o.quest and ns.QuestById(self.mk.instance, o.quest)
                GameTooltip:AddLine("Also here: " .. ok.label .. (oq and (": " .. ns.QuestTitle(oq) .. " (" .. o.quest .. ")") or ""), 0.6, 0.85, 1, true)
            end
        end
        if kind and (kind.npc or kind.labelled) and self.mk.label and self.mk.label ~= "" then GameTooltip:AddLine(self.mk.label, 1, 0.82, 0, true) end -- who it is and what they do
        if self.mk.kind == "trigger" then
            if self.mk.boss then GameTooltip:AddLine("Starts " .. self.mk.boss, 0.7, 0.9, 1) end
            if self.mk.label and self.mk.label ~= "" then GameTooltip:AddLine(self.mk.label, 1, 1, 1, true) end
        end
        local targets = ns.GetLinkTargets(self.mk.instance, self.mk.floor, self.mk.x, self.mk.y)
        local to = targets[1]
        local multi = kind and kind.multiLink
        if multi then -- a flight path: where it goes (any number of places)
            if #targets > 0 then
                GameTooltip:AddLine(#targets == 1 and "Takes you to:" or format("Takes you to (%d):", #targets), 1, 1, 1)
                for _, d in ipairs(ns.FlightDestinations(self.mk)) do GameTooltip:AddLine("  " .. d.text, 0.85, 0.93, 1, true) end
                if ns.RouteTool() then
                    GameTooltip:AddLine("Click to add a step to the route", 1, 0.82, 0)
                elseif not ns.editing then
                    GameTooltip:AddLine(#targets == 1 and "Click to go there" or "Click to choose where to go", 0.7, 0.9, 0.7)
                end
            elseif ns.editing then
                GameTooltip:AddLine("Not connected to another flight path yet", 0.7, 0.7, 0.7)
            end
        elseif to then
            local letter = ns.LinkLetter(self.mk.instance, self.mk.floor, self.mk.x, self.mk.y)
            if to.floor == self.mk.floor then
                GameTooltip:AddLine("Linked to the matching " .. (letter or "") .. " marker", 1, 1, 1)
            else
                GameTooltip:AddLine("Leads to: " .. ns.FloorName(self.mk.instance, to.floor), 1, 1, 1)
            end
            if ns.RouteTool() then
                GameTooltip:AddLine("Click to add a step to the route", 1, 0.82, 0)
            elseif not ns.editing then
                GameTooltip:AddLine("Click to go there", 0.7, 0.9, 0.7)
            end
        end
        if ns.editing then
            if ns.editKind == "__link" then
                GameTooltip:AddLine(multi and (to and "Click to add a link (shift-click removes one)" or "Click to link markers")
                    or (to and "Shift-click to remove the link" or "Click to link markers"), 1, 0.82, 0)
            else
                if ns.MarkerLabelKind(self.mk.kind) then GameTooltip:AddLine("Click to edit the label", 1, 0.82, 0) end
                GameTooltip:AddLine("Shift-click to remove", 1, 0.82, 0)
            end
        end
        GameTooltip:Show()
    end)
    m:SetScript("OnLeave", GameTooltip_Hide)
    m:SetScript("OnClick", function(self)
        if ns.RouteTool() then
            ns.EditRouteMarker(self.mk) -- route tool: a click on a marker adds a step there
        elseif ns.editing and ns.editKind == "__link" then
            ns.EditLinkClick(self.mk, IsShiftKeyDown())
        elseif ns.editing and IsShiftKeyDown() then
            ns.RemoveMarker(self.mk)
        elseif ns.editing and ns.MarkerLabelKind(self.mk.kind) and (IsControlKeyDown() or not (ns.MARKER_KINDS[ns.editKind] and ns.MARKER_KINDS[ns.editKind].quest)) then
            ns.EditMarkerLabel(self.mk) -- a click on a trigger, quest item or NPC marker changes its label
        elseif ns.editing and ns.MARKER_KINDS[ns.editKind] and ns.MARKER_KINDS[ns.editKind].quest then
            -- a quest marker chosen: a click on a marker that is already there puts the new one exactly on top of it (hand-in on the pick-up spot)
            ns.EditPlaceMarker(nil, state, { floor = self.mk.floor, x = self.mk.x, y = self.mk.y })
        elseif not ns.editing then
            local ts = ns.GetLinkTargets(self.mk.instance, self.mk.floor, self.mk.x, self.mk.y)
            if #ts == 1 then ns.TravelToFloor(ts[1].floor, ts[1].x, ts[1].y)
            elseif #ts > 1 then ns.ShowFlightMenu(self, ns.FlightDestinations(self.mk)) end -- a flight path with several destinations: pick one
        end
    end)
    return m
end

local MARKER_SIZE = 1.5 -- all floor markers (entrance, exit, stairs, left / right, portal) are drawn 50 % larger than their base size

local function fillMarker(m, mk, size)
    local kind = ns.MARKER_KINDS[mk.kind] or ns.MARKER_KINDS[ns.MARKER_ALIASES[mk.kind] or ""] or ns.MARKER_KINDS.entrance
    m.mk = mk
    local box = size * MARKER_SIZE * (kind.scale or 1)
    m:SetSize(box, box)
    local atlas, rotation = kind.atlas, 0
    if kind.fallback and not (C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(kind.atlas)) then
        atlas, rotation = kind.fallback, kind.fallbackRotation or 0 -- an atlas this client does not have: the older arrow, turned if needed
    end
    if kind.quest then -- the world map's blue "!" (a yellow "?" for a hand-in)
        m.icon:SetTexCoord(0, 1, 0, 1)
        if kind.quest == "end" then m.icon:SetAtlas("QuestTurnin"); m.icon:SetDesaturated(false) else ns.SetQuestMarker(m.icon) end
    elseif kind.atlases then -- an NPC marker: the first atlas this client has, else a client icon file
        local use
        for _, a in ipairs(kind.atlases) do
            if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(a) then use = a break end
        end
        if use then
            m.icon:SetTexCoord(0, 1, 0, 1)
            m.icon:SetAtlas(use)
        else
            m.icon:SetTexture(kind.icon)
            m.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        end
    elseif kind.texture then
        m.icon:SetTexture(kind.texture)
        m.icon:SetTexCoord(0, 1, 0, 1)
    else
        m.icon:SetTexCoord(0, 1, 0, 1)
        m.icon:SetAtlas(atlas)
    end
    m.icon:SetRotation(rotation)
    if not kind.quest then m.icon:SetDesaturated(false); m.icon:SetVertexColor(kind.color[1], kind.color[2], kind.color[3]) end
    -- a trigger of the selected boss is drawn bigger and with a gold halo; the others stay small and dim
    local mine = mk.kind == "trigger" and mk.boss and state.selectedName == mk.boss
    if mk.kind == "trigger" then
        m:SetSize(box * (mine and 1.35 or 0.85), box * (mine and 1.35 or 0.85))
        m.icon:SetAlpha(mine and 1 or 0.75)
    else
        m.icon:SetAlpha(1)
    end
    local function same(p) return p and p.floor == mk.floor and math.abs(p.x - mk.x) < 0.006 and math.abs(p.y - mk.y) < 0.006 end
    local lit = same(ns.linkFrom) or (state.pulse and GetTime() < state.pulse.untilTime and same(state.pulse)) or mine
    m.ring:SetSize(box * 2.4, box * 2.4)
    local linkedHere = not lit and ns.editing and ns.editKind == "__link" and ns.GetLinkTarget(mk.instance, mk.floor, mk.x, mk.y)
    if linkedHere then
        m.ring:SetVertexColor(0.4, 1, 0.5) -- green: already linked (link tool)
    else
        m.ring:SetVertexColor(1, 0.85, 0.3) -- gold: picked for linking / arrival
    end
    m.ring:SetShown((lit or linkedHere) and true or false)
    local tag = ns.LinkLetter(mk.instance, mk.floor, mk.x, mk.y)
    if not tag and mk.kind == "trigger" and mk.label and #mk.label <= 3 then tag = mk.label end -- short labels (1, 2, A) show next to the icon; longer ones are in the tooltip
    m.letter:SetText(tag or "")
end

-- A short confirmation on the map banner (edit mode): "Linked ..." etc.
function ns.LinkNotice(text)
    state.linkMsg = { text = text, untilTime = GetTime() + 4 }
    C_Timer.After(4.1, function() if ns.ViewShown and ns.ViewShown() then ns.RefreshMap() end end)
end

-- Floor name for the tooltip ("Leads to: ...")
function ns.FloorName(instanceID, floorID)
    for _, w in ipairs(ns.GetWings(instanceID) or { { wing = nil } }) do
        for _, fl in ipairs(ns.GetFloors(instanceID, w.wing) or {}) do
            if fl.uiMapID == floorID then return fl.name or ("floor " .. fl.uiMapID) end
        end
    end
    return "another floor"
end

-- Open the floor a link leads to and highlight the marker you arrive at for a few seconds.
-- Where a flight path goes: one entry per link, { text, floor, x, y }. The text is the label of the marker at the other end if it has one ("Entrance"), with the
-- floor name, else just the floor name. Destinations that would read the same get a number (#1, #2) in the order the links were made.
function ns.FlightDestinations(mk)
    local out = {}
    for _, t in ipairs(ns.GetLinkTargets(mk.instance, mk.floor, mk.x, mk.y)) do
        local label
        for _, o in ipairs(ns.GetMarkers(mk.instance, t.floor)) do
            if math.abs(o.x - t.x) < 0.006 and math.abs(o.y - t.y) < 0.006 and o.label and o.label ~= "" then label = o.label end
        end
        local fname = ns.FloorName(mk.instance, t.floor)
        out[#out + 1] = { text = label and (label .. " (" .. fname .. ")") or fname, floor = t.floor, x = t.x, y = t.y }
    end
    local count, seen = {}, {}
    for _, d in ipairs(out) do count[d.text] = (count[d.text] or 0) + 1 end
    for _, d in ipairs(out) do
        if count[d.text] > 1 then seen[d.text] = (seen[d.text] or 0) + 1; d.text = d.text .. " #" .. seen[d.text] end
    end
    return out
end

-- The list of places a flight path flies to (more than one): a small box next to the marker, one button each. Clicking anywhere else on the map closes it.
-- Its buttons are children of the map frame, so the controller reaches them like the other buttons on the map.
local flightMenu
function ns.HideFlightMenu() if flightMenu then flightMenu:Hide() end end
function ns.ShowFlightMenu(owner, dests)
    if not view or not dests or #dests == 0 then return end
    if not flightMenu then
        local f = CreateFrame("Frame", nil, view)
        f:SetFrameLevel(view:GetFrameLevel() + 300)
        f:SetClampedToScreen(true)
        local bg = f:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.05, 0.07, 0.12, 0.96)
        for _, e in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true }, { "TOPLEFT", "BOTTOMLEFT", false }, { "TOPRIGHT", "BOTTOMRIGHT", false } }) do
            local line = f:CreateTexture(nil, "BORDER") -- a thin gold outline
            line:SetColorTexture(0.75, 0.6, 0.2, 1)
            line:SetPoint(e[1]); line:SetPoint(e[2])
            if e[3] then line:SetHeight(1) else line:SetWidth(1) end
        end
        f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        f.title:SetPoint("TOPLEFT", 10, -8)
        f.title:SetText("Go to")
        f.buttons = {}
        local catcher = CreateFrame("Button", nil, view) -- a click on the map anywhere else closes the list
        catcher:SetAllPoints(view)
        catcher:SetFrameLevel(f:GetFrameLevel() - 1)
        catcher.controllerSkip = true
        catcher:SetScript("OnClick", function() f:Hide() end)
        f.catcher = catcher
        f:SetScript("OnShow", function() catcher:Show() end)
        f:SetScript("OnHide", function() catcher:Hide() end)
        view:HookScript("OnHide", function() f:Hide() end)
        flightMenu = f
    end
    local f = flightMenu
    local width = f.title:GetStringWidth() + 20
    for i, d in ipairs(dests) do
        local b = f.buttons[i]
        if not b then
            b = CreateFrame("Button", nil, f)
            b:SetHeight(22)
            b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            b.text:SetPoint("LEFT", 8, 0)
            local hl = b:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetColorTexture(1, 1, 1, 0.14)
            b:SetScript("OnClick", function(self)
                f:Hide()
                local dd = self.dest
                if dd then ns.TravelToFloor(dd.floor, dd.x, dd.y) end
            end)
            f.buttons[i] = b
        end
        b.dest = d
        b.text:SetText(d.text)
        width = math.max(width, b.text:GetStringWidth() + 24)
    end
    for i, b in ipairs(f.buttons) do
        b:SetShown(i <= #dests)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -28 - (i - 1) * 22)
        b:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -28 - (i - 1) * 22)
    end
    f:SetSize(width, 34 + #dests * 22)
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", owner, "BOTTOMRIGHT", 4, 0)
    f:Show()
end

function ns.TravelToFloor(floorID, x, y)
    if state.floor and (state.floor.combined or state.floor.uiMapID == floorID) then -- the other end is on this very map: show it
        state.pulse = { floor = floorID, x = x, y = y, untilTime = GetTime() + 4 }
        C_Timer.After(4.1, function() if ns.ViewShown and ns.ViewShown() then ns.RefreshMap() end end)
        ns.RefreshMap()
        if not state.floor.combined and ns.CenterOn then
            ns.CenterOn(x, y, 2.4) -- pan there (and zoom in if the whole map is shown)
            ns.RefreshMap()
        end
        return
    end
    local function find(wing)
        for i, fl in ipairs(ns.GetFloors(state.instanceID, wing) or {}) do
            if fl.uiMapID == floorID then return i end
        end
    end
    local idx = find(state.wing)
    if not idx then -- a floor of another wing (Lower / Upper Blackrock Spire)
        for _, w in ipairs(ns.GetWings(state.instanceID) or {}) do
            idx = find(w.wing)
            if idx then state.wing = w.wing break end
        end
    end
    if not idx then return end
    state.pulse = { floor = floorID, x = x, y = y, untilTime = GetTime() + 4 }
    C_Timer.After(4.1, function() if ns.ViewShown and ns.ViewShown() then ns.RefreshMap() end end)
    ns.OpenFloor(idx)
end

-- Floor art -----------------------------------------------------------------------------------

-- Zoom / pan --------------------------------------------------------------------------------------
-- The art frame is resized (not scaled) so boss pins keep their size; the view clips whatever overflows.

local MAX_ZOOM = 6
local zoomAt, relayout, positionPins -- defined below, used by the view's event handlers
local zoom = { k = 1, x = 0, y = 0 }

-- A map made from the game's own minimap tiles (a floor with `yards`, shown whole) starts a little closer: 130 % of the fitted size, on the Entrance
-- marker once one is placed on that floor (else the middle). Zooming out still goes down to the whole map.
local TILE_START_ZOOM = 1.3
-- Blackmaw Hold and The Shaper's Terrace are big maps: each opens on a view of its own { k = zoom, x, y = the map point in the middle of the window },
-- taken from the maintainer's screenshots of the view he wants (2026-11-18; he got there from 200 % with two and three wheel clicks, 1.25 each).
local TILE_START_VIEW = {
    [929741] = { k = 3.125, x = 0.3314, y = 0.5299 }, -- Blackmaw Hold
    [930011] = { k = 3.906, x = 0.5136, y = 0.4682 }, -- The Shaper's Terrace
    [900361] = { k = 2.6, x = 0.207, y = 0.516 }, -- Deadmines (the entrance of the painted map carried onto the stitched picture)
    [929591] = { k = 4.5, x = 0.45, y = 0.33 }, -- Dalaran, The Underbelly: the view centre lies right of and below the recorded entrance (0.361, 0.304), so the entrance sits at the left of the window
    [929701] = { k = 3.5, x = 0.585, y = 0.475 }, -- The Drowned City: centred left of the recorded entrance (0.642, 0.475), so the entrance is at the right of the window
    [902091] = { k = 2.2, x = 0.62, y = 0.74 }, -- Zul'Farrak (the entrance of the painted map carried onto the terrain picture: 0.693, 0.855)
    [929981] = { k = 3, x = 0.475, y = 0.307 }, -- Excavation Site: Wetlands: centred left of the recorded entrance (0.591, 0.307), so the entrance is at the right of the window
    [929991] = { k = 2.2, x = 0.51, y = 0.24 }, -- Ruins of Lordaeron (the walled city, north gate = entrance)
}

local function resetZoom(floor)
    floor = floor or state.floor
    local sv = floor and TILE_START_VIEW[floor.uiMapID]
    zoom.k, zoom.x, zoom.y = (floor and floor.yards) and ((sv and sv.k) or TILE_START_ZOOM) or 1, 0, 0
end

-- the view a floor opens with: its start zoom, and on the entrance for an overview map or a tile map (handled in RefreshMap by state.pendingFocus)
local function startView(floor)
    resetZoom(floor)
    state.pendingFocus = (floor and (floor.overview or floor.yards)) and floor or nil
end
function ns.GetZoom() return zoom.k, zoom.x, zoom.y end -- for the smoke test

-- How far the art may be moved: until its edge meets the edge of the map area. Zero when it fits inside (no panning needed).
local function panLimits()
    local aw, ah = art:GetWidth(), art:GetHeight()
    local rw, rh = view:GetWidth() - reserved(), view:GetHeight()
    return math.max(0, (aw - rw) / 2), math.max(0, (ah - rh) / 2)
end

local function canPan()
    local lx, ly = panLimits()
    return lx > 1 or ly > 1
end

local function clampPan()
    local lx, ly = panLimits()
    zoom.x = math.max(-lx, math.min(lx, zoom.x))
    zoom.y = math.max(-ly, math.min(ly, zoom.y))
end

-- Edit mode: draw another floor (state.ghostID) faintly over this one, placed by the floors' world bounds, so the places where two floors
-- connect (stairs, ramps) can be seen: a corridor that ends on one floor continues at the same spot on the other.
local function layoutGhost(floor)
    local gf
    if ns.editing and state.ghostID and floor and floor.bounds and not state.overview then
        for _, fl in ipairs(ns.GetFloors(state.instanceID, state.wing) or {}) do
            if fl.uiMapID == state.ghostID and fl.bounds and not fl.yards and fl.uiMapID ~= floor.uiMapID then gf = fl end
        end
    end
    if not gf then
        for i = 1, #ghostTiles do ghostTiles[i]:Hide() end
        return
    end
    local a, b = floor.bounds, gf.bounds -- { x0, y0, x1, y1 } = Region_0, Region_1, Region_3, Region_4; u runs along world y (right to left), v along world x
    local W, H = art:GetWidth(), art:GetHeight()
    local uL, uR = (a[4] - b[4]) / (a[4] - a[2]), (a[4] - b[2]) / (a[4] - a[2])
    local vT, vB = (a[3] - b[3]) / (a[3] - a[1]), (a[3] - b[1]) / (a[3] - a[1])
    local gw, gh = (uR - uL) * W, (vB - vT) * H
    local used = 0
    local tw, th = gf.tile / gf.w * gw, gf.tile / gf.h * gh
    for r, row in ipairs(gf.tiles) do
        for c, fileID in ipairs(row) do
            used = used + 1
            local t = ghostTiles[used]
            if not t then
                t = tileHost:CreateTexture(nil, "ARTWORK", nil, 7)
                ghostTiles[used] = t
            end
            t:ClearAllPoints()
            t:SetSize(tw + 0.5, th + 0.5)
            t:SetPoint("TOPLEFT", tileHost, "TOPLEFT", uL * W + (c - 1) * tw, -(vT * H + (r - 1) * th))
            t:SetTexture(fileID)
            t:SetDesaturated(true)
            t:SetVertexColor(0.45, 0.75, 1)
            t:SetAlpha(0.5)
            t:Show()
        end
    end
    for i = used + 1, #ghostTiles do ghostTiles[i]:Hide() end
end

function ns.GhostState() return ghostTiles end -- for the smoke test

local function layoutArt(floor)
    local used = 0
    if not floor then
        for i = 1, #tiles do tiles[i]:Hide() end
        for i = 1, #ghostTiles do ghostTiles[i]:Hide() end
        return
    end
    -- the map is fitted (aspect kept) into the area left of the sidebar and centred there
    local vw, vh = view:GetWidth() - reserved() - (floor.yards and 12 or 0), view:GetHeight() - (floor.yards and 16 or 0)
    -- "fill" scales the map to cover the whole map area (centred; the edges are cropped), otherwise it is fitted with bars
    -- (a floor made of the game's map tiles is shown whole: it has no painted frame, and cropping a narrow floor hid most of it)
    local pick = (floor.overview or (DungeonMapDB.fillMap ~= false and not floor.yards)) and math.max or math.min -- an overview map always fills the window
    local s = pick(vw / floor.w, vh / floor.h) * zoom.k
    art.baseX = -reserved() / 2
    art:ClearAllPoints()
    art:SetSize(floor.w * s, floor.h * s)
    art:SetPoint("CENTER", view, "CENTER", art.baseX + zoom.x, zoom.y)
    local function tileTex()
        used = used + 1
        local t = tiles[used]
        if not t then
            t = tileHost:CreateTexture(nil, "ARTWORK")
            tiles[used] = t
        end
        if t.mask then -- left over from a combined map
            t:RemoveMaskTexture(t.mask)
            t.mask = nil
        end
        t:SetTexCoord(0, 1, 0, 1)
        t:SetRotation(0)
        t:SetDrawLayer("ARTWORK", 0)
        t:ClearAllPoints()
        t:Show()
        return t
    end
    if floor.combined then
        -- one big map made of cropped pieces of the dungeon's own floor art; the pieces have soft edges (mask) so they blend into the parchment
        local c = floor.data
        local FEATHER = "Interface\\AddOns\\DungeonCrawlerForever\\Art\\feather"
        if c.bg then
            local sf = ns.CombinedSource(floor.instanceID, c.bg.floor)
            if sf then
                local col, row = math.floor(c.bg.x0 / sf.tile) + 1, math.floor(c.bg.y0 / sf.tile) + 1
                local t = tileTex()
                local fid = sf.tiles[row] and sf.tiles[row][col]
                local tx0, ty0 = (col - 1) * sf.tile, (row - 1) * sf.tile
                t:SetPoint("TOPLEFT", art, "TOPLEFT", 0, 0)
                t:SetSize(floor.w * s, floor.h * s)
                t:SetTexture(fid)
                t:SetTexCoord((c.bg.x0 - tx0) / sf.tile, (c.bg.x1 - tx0) / sf.tile, (c.bg.y0 - ty0) / sf.tile, (c.bg.y1 - ty0) / sf.tile)
            end
        end
        floor.masks = floor.masks or {}
        for pi, p in ipairs(c.pieces) do
            local sf = ns.CombinedSource(floor.instanceID, p.floor)
            if sf then
                local mask = floor.masks[pi]
                if not mask then
                    mask = tileHost:CreateMaskTexture()
                    mask:SetTexture(FEATHER, "CLAMPTOWHITE", "CLAMPTOWHITE")
                    floor.masks[pi] = mask
                end
                mask:ClearAllPoints()
                mask:SetPoint("TOPLEFT", tileHost, "TOPLEFT", p.dx * s, -p.dy * s)
                mask:SetSize((p.x1 - p.x0) * p.s * s, (p.y1 - p.y0) * p.s * s)
                for r, rowTiles in ipairs(sf.tiles) do
                    for col, fid in ipairs(rowTiles) do
                        local tx0, ty0 = (col - 1) * sf.tile, (r - 1) * sf.tile
                        local ix0, ix1 = math.max(tx0, p.x0), math.min(tx0 + sf.tile, p.x1, sf.w)
                        local iy0, iy1 = math.max(ty0, p.y0), math.min(ty0 + sf.tile, p.y1, sf.h)
                        if ix1 > ix0 and iy1 > iy0 then
                            local t = tileTex()
                            t:SetTexture(fid)
                            t:SetTexCoord((ix0 - tx0) / sf.tile, (ix1 - tx0) / sf.tile, (iy0 - ty0) / sf.tile, (iy1 - ty0) / sf.tile)
                            t:SetSize((ix1 - ix0) * p.s * s + 0.5, (iy1 - iy0) * p.s * s + 0.5)
                            t:SetPoint("TOPLEFT", art, "TOPLEFT", (p.dx + (ix0 - p.x0) * p.s) * s, -(p.dy + (iy0 - p.y0) * p.s) * s)
                            t:AddMaskTexture(mask)
                            t.mask = mask
                        end
                    end
                end
            end
        end
    elseif floor.yards then
        -- Forever-new dungeons: tiles positioned in yards (128 yd per tile)
        for _, tl in ipairs(floor.tiles) do
            local tw = (tl[4] or 128) * s
            local th = (tl[5] or tl[4] or 128) * s -- (a tile may have its own height: {fileID, x, y, width, height})
            local t = tileTex()
            t:SetSize(tw + 0.6, th + 0.6) -- tiny overlap hides hairline seams between large outdoor tiles
            t:SetPoint("TOPLEFT", art, "TOPLEFT", tl[2] * s, -tl[3] * s)
            t:SetDrawLayer("ARTWORK", tl[1] == "@dark" and -2 or (tl[7] or 0)) -- (the dark plates always under the tiles: the pool of textures is reused, creation order says nothing)
            if tl[1] == "@dark" then t:SetColorTexture(0.045, 0.04, 0.035, 1) else t:SetTexture(tl[1]) end -- (@dark: a plain dark plate under the tiles, the footprint of the building)
            if floor.rot then t:SetRotation(math.rad(-(floor.rot + (tl[6] or 0)))) end -- a stitched map turned to the painted map's orientation: every tile about its own centre (D-108)
        end
    else
        local tw = floor.tile * s
        for r, row in ipairs(floor.tiles) do
            for c, fileID in ipairs(row) do
                local t = tileTex()
                t:SetSize(tw + 0.5, tw + 0.5) -- tiny overlap hides hairline seams
                t:SetPoint("TOPLEFT", art, "TOPLEFT", (c - 1) * tw, -(r - 1) * tw)
                t:SetTexture(fileID)
            end
        end
    end
    for i = used + 1, #tiles do tiles[i]:Hide() end
    layoutGhost(floor)
end

-- Breadcrumb ------------------------------------------------------------------------------------
-- Preferred: append our dungeon button to the world map's own navigation bar (World > Kalimdor > Orgrimmar > Dungeon),
-- with a floor dropdown when the dungeon has several floors. Fallback: an overlay bar that imitates it.

local function floorMenu()
    local list = {}
    for i, fl in ipairs(ns.GetFloors(state.instanceID, state.wing) or {}) do
        list[#list + 1] = {
            text = fl.name or ("Floor " .. i),
            func = function() state.floorIndex = i; ns.RefreshMap() end,
        }
    end
    return list
end

local nativeCrumb

-- Size the crumb to its text. Blizzard sizes a nav button once, when it is added; changing the text later (switching wings, e.g.
-- Lower -> Upper Blackrock Spire) leaves the old width, and a dropdown arrow squeezed onto the text does not respond. The arrow
-- is shown only when there is a floor list, and the button gets room for it.
local function fitCrumb(btn, hasList)
    if not btn then return end
    local fs = (type(btn.text) == "table" and btn.text) or (btn.GetFontString and btn:GetFontString())
    if type(fs) == "table" and fs.GetStringWidth then
        btn:SetWidth(fs:GetStringWidth() + (hasList and 53 or 30))
    end
    local arrow = btn.MenuArrowButton
    if type(arrow) == "table" and arrow.SetShown then arrow:SetShown(hasList and true or false) end
end

local function addNativeCrumb()
    local nav = WorldMapFrame and WorldMapFrame.NavBar
    if not (nav and NavBar_AddButton) then return false end
    local dungeon = ns.Dungeons[state.instanceID]
    local floors = ns.GetFloors(state.instanceID, state.wing)
    local title = ns.DungeonTitle(state.instanceID, state.wing)
    local data = { name = title, id = -state.instanceID, OnClick = function() end }
    if floors and #floors > 1 then data.listFunc = floorMenu end
    local list = nav.navList
    if nativeCrumb and list and list[#list] == nativeCrumb then
        -- already our button: update it in place
        nativeCrumb.data = data
        nativeCrumb:SetText(title)
        fitCrumb(nativeCrumb, data.listFunc ~= nil)
        if NavBar_CheckLength then pcall(NavBar_CheckLength, nav) end
        return true
    end
    local ok = pcall(NavBar_AddButton, nav, data)
    if not ok then return false end
    list = nav.navList
    nativeCrumb = list and list[#list]
    if nativeCrumb then
        fitCrumb(nativeCrumb, data.listFunc ~= nil)
        if NavBar_CheckLength then pcall(NavBar_CheckLength, nav) end
    end
    return nativeCrumb ~= nil
end

-- The buttons copy Blizzard's nav bar exactly (NavigationBar.xml/.lua): width = text + 30, text 20 from the left, each button starts where the
-- previous one ends (the home button overlaps by 15), later buttons sit above earlier ones, the last one (where you are) is red and disabled.
-- NavButtonTemplate sets up a dropdown menu from the button's listFunc whenever it is shown, so ours get an empty one.
local HOME_TEX = "Interface\\HelpFrame\\CS_HelpTextures"

local function crumbButton(i)
    local b = crumbs.buttons[i]
    if b then return b end
    local btn
    if i == 1 then
        -- the home button is not a template in Blizzard's XML either: a plain button with the home textures
        btn = CreateFrame("Button", nil, crumbs)
        btn:SetHeight(30)
        btn:SetNormalTexture(HOME_TEX)
        btn:SetPushedTexture(HOME_TEX)
        btn:SetHighlightTexture(HOME_TEX, "ADD")
        btn.text = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        btn.text:SetJustifyH("LEFT")
        btn.text:SetPoint("LEFT", 10, 0)
        btn.text:SetPoint("RIGHT", -30, 0)
        btn.SetText = function(self, t) self.text:SetText(t) end
        local shade = btn:CreateTexture(nil, "OVERLAY")
        shade:SetTexture("Interface\\Common\\ShadowOverlay-Left")
        shade:SetSize(30, 30)
        shade:SetPoint("LEFT")
    else
        local ok, made = pcall(CreateFrame, "Button", nil, crumbs, "NavButtonTemplate")
        if ok and made then
            btn = made
            btn:Hide()
            btn.listFunc = function() return nil end
            if type(btn.MenuArrowButton) == "table" then btn.MenuArrowButton:Hide() end
        else
            btn = CreateFrame("Button", nil, crumbs)
            btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            btn.label:SetPoint("CENTER")
            btn.SetText = function(self, t) self.label:SetText(t) end
        end
    end
    btn.fit = function(self, text, home)
        self:SetText(text)
        local w = (self.GetTextWidth and self:GetTextWidth()) or (self.label and self.label:GetStringWidth()) or 80
        if type(self.text) == "table" and self.text.GetStringWidth then w = self.text:GetStringWidth() end
        if home then
            local width = math.min(128, w + 50)
            self:SetWidth(width)
            self.xoffset = -15
            local off = (width / 128) * 0.25
            local n, pu, h = self:GetNormalTexture(), self:GetPushedTexture(), self:GetHighlightTexture()
            if n then n:SetTexCoord(0.703125 - off, 0.703125, 0.0078125, 0.2421875) end
            if pu then pu:SetTexCoord(0.703125 - off, 0.703125, 0.2578125, 0.4921875) end
            if h then h:SetTexCoord(0.703125 - off, 0.713125, 0.5078125, 0.7421875) end
        else
            self:SetWidth(w + 30)
            self.xoffset = 0
        end
    end
    crumbs.buttons[i] = btn
    return btn
end

ns.NAV_RESERVE = 88 -- pixels at the right end of the navigation bar kept for the Journal button
local JOURNAL_CRUMB = "Dungeon Journal"

-- World > continent > zone, for a map id (the chain of parents, the world map first)
local function zoneChain(id)
    local chain, guard = {}, 0
    while id and id ~= 0 and guard < 6 do
        local info = C_Map.GetMapInfo(id)
        if not info then break end
        table.insert(chain, 1, { name = info.name, mapID = id })
        id = info.parentMapID
        guard = guard + 1
    end
    return chain
end

-- `journalMode`: the journal is up (World > ... > zone > Dungeon Journal); else a dungeon is shown (... > zone > Dungeon Journal > Dungeon)
local function overlayBreadcrumb(journalMode)
    local nav = WorldMapFrame and WorldMapFrame.NavBar
    if not nav then return end
    if not crumbs then
        crumbs = CreateFrame("Frame", nil, WorldMapFrame)
        -- the right end of the bar is left to the "Journal" button (UI/Journal.lua); Blizzard's own (black) bar shows there
        crumbs:SetPoint("TOPLEFT", nav, "TOPLEFT")
        crumbs:SetPoint("BOTTOMRIGHT", nav, "BOTTOMRIGHT", -ns.NAV_RESERVE, 0)
        crumbs:SetFrameLevel(nav:GetFrameLevel() + 20)
        crumbs.bg = crumbs:CreateTexture(nil, "BACKGROUND")
        crumbs.bg:SetAllPoints()
        crumbs.bg:SetColorTexture(0.03, 0.03, 0.03, 1)
        crumbs.buttons = {}
        crumbs:EnableMouse(true)
    end
    local zone = journalMode and ns.journalMapID or (ns.EntranceZoneFor and ns.EntranceZoneFor(state.instanceID))
    local items = { { name = "World", mapID = 947 } }
    for _, c in ipairs(zoneChain(zone)) do
        if c.mapID ~= 947 then items[#items + 1] = c end
    end
    items[#items + 1] = { name = JOURNAL_CRUMB, journal = true, current = journalMode == true }
    if not journalMode then
        items[#items + 1] = { name = ns.DungeonTitle(state.instanceID, state.wing), current = true }
    end
    for i, it in ipairs(items) do
        local b = crumbButton(i)
        b:fit(it.name, i == 1)
        b:ClearAllPoints()
        -- like Blizzard's bar: each button starts where the previous one ends, and EARLIER buttons sit above later ones
        -- (the arrow at a button's right edge is drawn over the start of the next one)
        b:SetFrameLevel(crumbs:GetFrameLevel() + 1 + (#items - i))
        if i == 1 then
            b:SetPoint("LEFT", crumbs, "LEFT", 0, 0)
        else
            local prev = crumbs.buttons[i - 1]
            b:SetPoint("LEFT", prev, "RIGHT", prev.xoffset or 0, 0)
        end
        if type(b.selected) == "table" then b.selected:SetShown(it.current == true) end
        if it.current then
            if b.SetButtonState then b:SetButtonState("NORMAL") end
            if b.Disable then b:Disable() end
        elseif b.Enable then
            b:Enable()
        end
        b.controllerSkip = it.mapID ~= nil -- native map navigation stays with Blizzard's controller section
        b:SetScript("OnClick", function()
            if it.current then return end
            if it.journal then ns.ShowJournal() return end
            ns.HideView()
            if ns.HideJournal then ns.HideJournal() end
            if it.mapID then ns.Secure(WorldMapFrame.SetMapID, WorldMapFrame, it.mapID) end
        end)
        b:Show()
    end
    for i = #items + 1, #crumbs.buttons do crumbs.buttons[i]:Hide() end
    crumbs:Show()
end

-- Blizzard rebuilds its nav bar for the new zone a moment after SetMapID. Adding our button before that lands it
-- on the old chain (e.g. World > Eastern Kingdoms > Stratholme), so wait until the bar's last button is the zone.
local crumbToken = 0

local function barShowsZone(zone)
    local nav = WorldMapFrame and WorldMapFrame.NavBar
    local list = nav and nav.navList
    if not list then return true end
    local last = list[#list]
    if nativeCrumb and last == nativeCrumb then return true end
    if zone == 947 then return #list == 0 end
    local info = C_Map.GetMapInfo(zone)
    return last ~= nil and info ~= nil and last.GetText and last:GetText() == info.name
end

local function updateBreadcrumb()
    -- Our own bar over the world map's navigation bar. (Adding a button to Blizzard's bar with NavBar_AddButton made a click on the zone
    -- crumb do nothing and crashed the client once Blizzard rebuilt the bar's dropdowns, so Blizzard's bar is left alone.)
    crumbToken = crumbToken + 1
    if view and view:IsShown() then overlayBreadcrumb(false) end
end

-- the journal shows the same bar (World > ... > zone > Dungeon Journal); it is hidden again with the journal
function ns.ShowJournalCrumbs() overlayBreadcrumb(true) end
function ns.HideCrumbs() if crumbs then crumbs:Hide() end end

-- Side panel (title, dungeon picker, floors, boss list) ---------------------------------------------

-- Boss cards (top) and the selected boss's loot (below); on a wide sidebar they sit side by side.
local CARD_H, ITEM_H, GAP = 40, 40, 3
local BRONZE = { 0.55, 0.41, 0.21 }
local TY -- the type scale of the page being laid out (Kit.Type; set in layoutPanel)
local function ty() return TY or ns.Kit.Type(false) end
local S = 1 -- interface scale of the sidebar: 1.6 in wide mode (bigger rows, buttons and text)

local function styleCard(r)
    local big = S > 1
    r:SetHeight(CARD_H * S)
    r.rim:SetSize(34 * S, 34 * S)
    r.back:SetSize(30 * S, 30 * S)
    r.icon:SetSize(30 * S, 30 * S)
    r.check:SetSize(16 * S, 16 * S)
    r.bar:SetWidth(3 * S)
    r.text:SetFontObject(ty().body)
end

local function styleItem(r)
    local big = S > 1
    r:SetHeight(ITEM_H * S)
    r.iconBack:SetSize(34 * S, 34 * S)
    r.icon:SetSize(30 * S, 30 * S)
    r.pct:SetFontObject(ty().name)
    r.text:SetFontObject(ty().body)
    r.sub:SetFontObject(ty().small)
    r.sub:SetTextColor(0.7, 0.7, 0.7)
end

local function createRow(i)
    local r = CreateFrame("Button", nil, panel.bossContent)
    r:SetHeight(CARD_H)
    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints()
    r.bg:SetColorTexture(1, 1, 1, 0.05)
    r.hl = r:CreateTexture(nil, "BACKGROUND", nil, 1) -- selected card: warm tint and a bronze bar on the left edge
    r.hl:SetAllPoints()
    r.hl:SetColorTexture(1, 0.78, 0.3, 0.16)
    r.bar = r:CreateTexture(nil, "BORDER")
    r.bar:SetPoint("TOPLEFT")
    r.bar:SetPoint("BOTTOMLEFT")
    r.bar:SetWidth(3)
    r.bar:SetColorTexture(0.86, 0.68, 0.22, 1)
    r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    r.rim = r:CreateTexture(nil, "BORDER")
    r.rim:SetSize(34, 34)
    r.rim:SetPoint("LEFT", 8, 0)
    r.rim:SetColorTexture(0.86, 0.68, 0.22, 1)
    addMask(r, r.rim)
    r.back = r:CreateTexture(nil, "BORDER", nil, 1)
    r.back:SetSize(30, 30)
    r.back:SetPoint("CENTER", r.rim)
    r.back:SetColorTexture(0.08, 0.07, 0.06, 1)
    addMask(r, r.back)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(30, 30)
    r.icon:SetPoint("CENTER", r.rim)
    addMask(r, r.icon)
    r.check = r:CreateTexture(nil, "OVERLAY")
    r.check:SetSize(16, 16)
    r.check:SetPoint("RIGHT", -8, 0)
    r.check:SetAtlas("common-icon-checkmark")
    r.qbadge = r:CreateTexture(nil, "OVERLAY", nil, 3) -- a quest is tied to this boss
    r.qbadge:SetSize(18, 18)
    r.qbadge:SetPoint("CENTER", r.rim, "TOPRIGHT", -3, -3)
    r.qbadge:Hide()
    r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.text:SetPoint("LEFT", r.rim, "RIGHT", 10, 0)
    r.text:SetPoint("RIGHT", r.check, "LEFT", -4, 0)
    r.text:SetJustifyH("LEFT")
    r.text:SetWordWrap(false)
    -- + / - for encounters that contain several opponents (Ring of Law): shows or hides the indented entries below
    r.expand = CreateFrame("Button", nil, r)
    r.expand:SetSize(18, 18)
    r.expand:SetPoint("RIGHT", -6, 0)
    r.expand:SetScript("OnClick", function(self)
        local b = self:GetParent().boss
        state.expandedGroups = state.expandedGroups or {}
        state.expandedGroups[b.id] = not state.expandedGroups[b.id]
        if not state.expandedGroups[b.id] and state.selectedParent == b.id then state.selected = b.id end -- a hidden entry cannot stay selected
        ns.RefreshMap()
    end)
    r.expand:Hide()
    r:SetScript("OnClick", function(self)
        -- clicking an encounter with several opponents (Ring of Law) selects it, jumps to its marker, and opens / closes its list
        if self.hasKids then
            state.expandedGroups = state.expandedGroups or {}
            state.expandedGroups[self.boss.id] = not state.expandedGroups[self.boss.id]
        end
        selectBoss(self.boss, true)
    end)
    r:SetScript("OnDoubleClick", function(self) -- double click: open this boss in the wide view
        selectBoss(self.boss, true)
        if state.page ~= "bosses" and not ns.editing then ns.SetPage("bosses") end
    end)
    return r
end

-- second line of a loot row: "Chest, Leather" / "One-Hand, Swords"
local function itemSubText(id)
    if not (C_Item and C_Item.GetItemInfo) then return "" end
    local ok, a, _, _, _, _, _, subType, _, equipLoc = pcall(C_Item.GetItemInfo, id)
    if not ok then return "" end
    if type(a) == "table" then subType, equipLoc = a.itemSubType or a.subType, a.itemEquipLoc or a.equipLoc end
    local slot = type(equipLoc) == "string" and equipLoc ~= "" and _G[equipLoc] or nil
    if slot and subType and subType ~= "" and subType ~= slot then return slot .. ", " .. subType end
    return slot or (type(subType) == "string" and subType) or ""
end

local function showItem(row, entry)
    local id = entry[1]
    row.itemID = id
    row:UpdateStar()
    row.questLines = entry.questLines
    row.qmark:SetShown(entry.questLines ~= nil)
    if entry.questLines then ns.SetQuestMarker(row.qmark) end
    row.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
    row.iconBack:SetColorTexture(BRONZE[1], BRONZE[2], BRONZE[3], 1)
    row.text:SetText("Item " .. id)
    row.text:SetTextColor(0.6, 0.6, 0.6)
    row.sub:SetText(entry.questSub or "")
    row.pct:SetText((entry[3] and DungeonMapDB.showDropRates ~= false) and format("%g%%", entry[3]) or "")
    if Item and Item.CreateFromItemID then
        local item = Item:CreateFromItemID(id)
        item:ContinueOnItemLoad(function()
            if row.itemID ~= id then return end -- the row was reused for another item meanwhile
            row.icon:SetTexture(item:GetItemIcon())
            row.text:SetText(item:GetItemName())
            -- Forever returns a colour table here (r, g, b, hex, color); older clients return r, g, b
            local c1, c2, c3 = item:GetItemQualityColor()
            local r, g, b
            if type(c1) == "table" then
                r, g, b = c1.r, c1.g, c1.b
                if not r and c1.color and c1.color.GetRGB then r, g, b = c1.color:GetRGB() end
            else
                r, g, b = c1, c2, c3
            end
            if type(r) == "number" then
                row.text:SetTextColor(r, g, b)
                row.iconBack:SetColorTexture(r, g, b, 1)
            end
            row.sub:SetText(entry.questSub or itemSubText(id))
            row.link = item:GetItemLink()
        end)
    end
end

-- Favourite items (D-092): the player's list of wanted items, saved by item id
function ns.IsFavourite(id) return id ~= nil and DungeonMapDB.favItems ~= nil and DungeonMapDB.favItems[id] == true end
function ns.ToggleFavourite(id)
    DungeonMapDB.favItems = DungeonMapDB.favItems or {}
    DungeonMapDB.favItems[id] = (not DungeonMapDB.favItems[id]) or nil
    ns.RefreshMap()
end

local function createItemRow()
    local r = CreateFrame("Button", nil, panel.lootContent)
    r:SetHeight(ITEM_H)
    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints()
    r.bg:SetColorTexture(1, 1, 1, 0.045)
    r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    r.iconBack = r:CreateTexture(nil, "BORDER") -- thin frame in the item's quality colour
    r.iconBack:SetSize(34, 34)
    r.iconBack:SetPoint("LEFT", 4, 0)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(30, 30)
    r.icon:SetPoint("CENTER", r.iconBack)
    r.qmark = r:CreateTexture(nil, "OVERLAY", nil, 3) -- the quest marker on the icon of an item a quest needs
    r.qmark:SetSize(18, 18)
    r.qmark:SetPoint("CENTER", r.iconBack, "TOPRIGHT", -1, -1)
    r.qmark:Hide()
    -- the favourite star at the right end of the row (inside it, never cut off): dim until it is a favourite, the drop chance sits left of it
    r.star = CreateFrame("Button", nil, r)
    r.star:SetSize(22, 22)
    r.star:SetFrameLevel(r:GetFrameLevel() + 3)
    r.star:SetPoint("RIGHT", -8, 0)
    r.star:SetHitRectInsets(-6, -6, -8, -8)
    r.pct = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    r.pct:SetPoint("RIGHT", r.star, "LEFT", -6, 0)
    r.star.tex = r.star:CreateTexture(nil, "OVERLAY")
    r.star.tex:SetAllPoints()
    r.star:SetScript("OnClick", function(self)
        local row = self:GetParent()
        if row.itemID then ns.ToggleFavourite(row.itemID) end
    end)
    r.star:SetScript("OnEnter", function(self)
        local row = self:GetParent()
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(ns.IsFavourite(row.itemID) and "Favourite" or "Mark as favourite")
        GameTooltip:AddLine(ns.IsFavourite(row.itemID) and "Click to remove it from your favourites." or "Favourites are marked in the loot lists.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    r.star:SetScript("OnLeave", GameTooltip_Hide)
    function r:UpdateStar()
        local fav = self.itemID and ns.IsFavourite(self.itemID)
        local tex = self.star.tex
        self.star:Show() -- always there, so it can be found: dim until it is a favourite
        -- the game's own favourite star (picked in game with /dm probe stars, 2026-12-06): gold when set, the "disabled" art when not.
        -- If this client lacks them, the older candidates, then a gold chip.
        local on, off = "friends-icon-favorites", "friends-icon-favorites-dis"
        local has = C_Texture and C_Texture.GetAtlasInfo
        if has and has(on) and has(off) then
            tex:SetAtlas(fav and on or off)
            tex:SetDesaturated(false)
            tex:SetVertexColor(1, 1, 1)
        else
            local atlas
            for _, name in ipairs({ "auctionhouse-icon-favorite", "PetJournal-FavoritesIcon", "Professions_Specialization_Star", "common-icon-favorite" }) do
                if has and has(name) then atlas = name break end
            end
            if atlas then
                tex:SetAtlas(atlas)
                tex:SetDesaturated(not fav)
                tex:SetVertexColor(1, 1, 1)
            else -- no star art on this client: a gold chip
                tex:SetColorTexture(1, 0.82, 0, 1)
                tex:SetDesaturated(false)
            end
        end
        local hover = self:IsMouseOver() or self.star:IsMouseOver()
        tex:SetAlpha(fav and 1 or (hover and 1 or 0.55))
    end
    r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.text:SetPoint("TOPLEFT", r.iconBack, "TOPRIGHT", 8, -1)
    r.text:SetPoint("RIGHT", r.pct, "LEFT", -6, 0)
    r.text:SetJustifyH("LEFT")
    r.text:SetWordWrap(false)
    r.sub = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.sub:SetPoint("BOTTOMLEFT", r.iconBack, "BOTTOMRIGHT", 8, 1)
    r.sub:SetPoint("RIGHT", r.pct, "LEFT", -6, 0)
    r.sub:SetJustifyH("LEFT")
    r.sub:SetWordWrap(false)
    r.sub:SetTextColor(0.7, 0.7, 0.7)
    r:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        if self.itemID then GameTooltip:SetItemByID(self.itemID) end
        for _, l in ipairs(self.questLines or {}) do GameTooltip:AddLine(l, 0.55, 0.85, 1, true) end
        if self.itemID then GameTooltip:AddLine(ns.IsFavourite(self.itemID) and "|cff9a9a9aRight-click: remove favourite|r" or "|cff9a9a9aRight-click: mark as favourite|r") end
        GameTooltip:Show()
        self:UpdateStar()
    end)
    r:SetScript("OnLeave", function(self) GameTooltip:Hide(); self:UpdateStar() end)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r:SetScript("OnClick", function(self, button)
        if button == "RightButton" then if self.itemID then ns.ToggleFavourite(self.itemID) end return end
        if self.link and IsModifiedClick and IsModifiedClick() and HandleModifiedItemClick then
            HandleModifiedItemClick(self.link) -- shift: link in chat, ctrl: dressing room
        end
    end)
    return r
end

-- Abilities (wide mode, middle panel): one block per spell: icon, name, cast time, description. Everything is read from the client.
local ABIL_ICON = 40
local ABIL_COMPACT_H = 34 -- narrow sidebar: one line per ability, the description is in the tooltip
local abilRows = {}
local abilHeads = {} -- the small titles of a fight with several creatures ("Vaelorian", "Basaltus")
local abilOrder = {} -- what is shown, in order: the titles and the ability rows
local ABIL_HEAD_H = 22
local ABIL_ROWS = 8 -- the abilities box of the page grows up to this many one-line rows, then it scrolls inside (the loot below it is not pushed far down)

local function layoutAbilities()
    local y, w = 0, panel.abilContent:GetWidth()
    for _, r in ipairs(abilOrder) do
        if r:IsShown() then
            if r.isHead then
                r:SetHeight(ABIL_HEAD_H)
            elseif r.compact then
                r:SetHeight(ABIL_COMPACT_H)
            else
                r.desc:SetWidth(math.max(60, w - ABIL_ICON * S - 22))
                local textH = r.name:GetStringHeight() + 4 + r.desc:GetStringHeight()
                r:SetHeight(math.max(ABIL_ICON * S + 8, textH + 12))
            end
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", panel.abilContent, "TOPLEFT", 0, -y)
            r:SetPoint("TOPRIGHT", panel.abilContent, "TOPRIGHT", 0, -y)
            y = y + r:GetHeight() + (r.isHead and 2 or GAP)
        end
    end
    panel.abilContent:SetHeight(math.max(y, 10))
end

local function createAbilityHead()
    local h = CreateFrame("Frame", nil, panel.abilContent)
    h.isHead = true
    h.text = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    h.text:SetPoint("BOTTOMLEFT", 6, 4)
    h.text:SetTextColor(1, 0.82, 0)
    h.line = h:CreateTexture(nil, "ARTWORK")
    h.line:SetColorTexture(0.75, 0.6, 0.2, 0.5)
    h.line:SetPoint("BOTTOMLEFT", 4, 1)
    h.line:SetPoint("BOTTOMRIGHT", -4, 1)
    h.line:SetHeight(1)
    return h
end

local function createAbilityRow()
    local r = CreateFrame("Button", nil, panel.abilContent)
    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints()
    r.bg:SetColorTexture(1, 1, 1, 0.045)
    r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    r.iconBack = r:CreateTexture(nil, "BORDER")
    r.iconBack:SetPoint("TOPLEFT", 6, -6)
    r.iconBack:SetColorTexture(BRONZE[1], BRONZE[2], BRONZE[3], 1)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetPoint("CENTER", r.iconBack)
    r.meta = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.meta:SetPoint("TOPRIGHT", -8, -8)
    r.meta:SetTextColor(0.7, 0.7, 0.7)
    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    r.name:SetPoint("TOPLEFT", r.iconBack, "TOPRIGHT", 8, 0)
    r.name:SetPoint("RIGHT", r.meta, "LEFT", -6, 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    r.desc = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.desc:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -4)
    r.desc:SetJustifyH("LEFT")
    r.desc:SetJustifyV("TOP")
    r.desc:SetWordWrap(true)
    r:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        if self.spellID then pcall(GameTooltip.SetSpellByID, GameTooltip, self.spellID) end
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", GameTooltip_Hide)
    return r
end

local function showAbility(row, id, compact)
    local big = S > 1
    row.spellID = id
    row.compact = compact
    local isz = compact and 26 or ABIL_ICON * S
    row.iconBack:SetSize(isz + 4, isz + 4)
    row.icon:SetSize(isz, isz)
    row.desc:SetShown(not compact)
    row.iconBack:ClearAllPoints()
    row.iconBack:SetPoint(compact and "LEFT" or "TOPLEFT", 6, compact and 0 or -6)
    row.name:ClearAllPoints()
    row.name:SetPoint(compact and "LEFT" or "TOPLEFT", row.iconBack, compact and "RIGHT" or "TOPRIGHT", 8, 0)
    row.name:SetPoint("RIGHT", row.meta, "LEFT", -6, 0)
    row.meta:ClearAllPoints()
    row.meta:SetPoint(compact and "RIGHT" or "TOPRIGHT", -8, compact and 0 or -8)
    row.name:SetFontObject(ty().name)
    row.desc:SetFontObject(ty().small)
    row.meta:SetFontObject(ty().small)
    row.meta:SetTextColor(0.7, 0.7, 0.7)
    row.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
    row.name:SetText("Spell " .. id)
    row.desc:SetText("")
    row.meta:SetText("")
    if not (Spell and Spell.CreateFromSpellID) then return end
    local ok, spell = pcall(Spell.CreateFromSpellID, Spell, id)
    if not (ok and spell) then return end
    spell:ContinueOnSpellLoad(function() -- spell data loads asynchronously, like items
        if row.spellID ~= id then return end
        local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(id)
        local name = (type(info) == "table" and info.name) or spell:GetSpellName()
        if type(name) == "string" then row.name:SetText(name) end
        local icon = (type(info) == "table" and info.iconID) or (C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(id))
        if icon then row.icon:SetTexture(icon) end
        local desc = spell:GetSpellDescription()
        row.desc:SetText(type(desc) == "string" and desc or "")
        local ct = type(info) == "table" and info.castTime
        row.meta:SetText(type(ct) == "number" and (ct > 0 and format("%.1f sec cast", ct / 1000) or "Instant") or "")
        layoutAbilities()
        if ns.UpdateScrollbars then ns.UpdateScrollbars() end
    end)
end

local function createFloorButton(i)
    local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    b:SetSize(28, 22)
    b:SetText(i)
    b:SetScript("OnClick", function() state.floorIndex = i; ns.RefreshMap() end)
    return b
end

local levelLabel = function(d) return ns.LevelLabel(d) end

local function buildDungeonList()
    local p = CreateFrame("Frame", nil, (ns.Shell and ns.Shell.frame) or panel, "BackdropTemplate")
    p:SetSize(sideWidth() - 2 * ns.Kit.PAD, 430) -- as wide as the panel's inside and under the title: it never reaches over the map or the tabs of the map
    p:SetFrameStrata("DIALOG")
    p:SetFrameLevel(((ns.Shell and ns.Shell.frame) or panel):GetFrameLevel() + 50)
    p:SetPoint("TOPLEFT", (ns.Shell and ns.Shell.dungeonButton) or panel.dungeonButton, "BOTTOMLEFT", -4, -2)
    p:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    p:SetBackdropColor(0, 0, 0, 0.94)
    p:EnableMouse(true)
    local scroll = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
    ns.Kit.ScrollBar(scroll)
    scroll:SetPoint("TOPLEFT", 6, -6)
    scroll:SetPoint("BOTTOMRIGHT", -26, 6)
    ns.Kit.ScrollFade(scroll, { 0, 0, 0 })
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(sideWidth() - 2 * ns.Kit.PAD - 32, 10)
    scroll:SetScrollChild(content)
    p:SetScript("OnShow", function(self) -- the panel can have another width than when the list was built
        self:SetWidth(sideWidth() - 2 * ns.Kit.PAD)
        content:SetWidth(sideWidth() - 2 * ns.Kit.PAD - 32)
    end)
    local list = ns.GetDungeonList()
    local y, group = 0, nil
    do -- first row: the journal (every dungeon and raid as cards, with search)
        local jb = CreateFrame("Button", nil, content)
        jb:SetHeight(24)
        jb:SetPoint("TOPLEFT", 0, 0)
        jb:SetPoint("TOPRIGHT", 0, 0)
        jb:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        local fs = jb:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        fs:SetPoint("LEFT", 6, 0)
        fs:SetText("Browse all dungeons and raids...")
        jb:SetScript("OnClick", function()
            p:Hide()
            ns.ShowJournal()
        end)
        y = 28
    end
    for _, d in ipairs(list) do
        if d.raid ~= group then -- section header: Dungeons / Raids
            group = d.raid
            local h = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            h:SetPoint("TOPLEFT", 4, -(y + 4))
            h:SetText(group and "Raids" or "Dungeons")
            h:SetTextColor(1, 0.82, 0)
            y = y + 24
        end
        local b = CreateFrame("Button", nil, content)
        b:SetHeight(22)
        b:SetPoint("TOPLEFT", 0, -y)
        b:SetPoint("TOPRIGHT", 0, -y)
        b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        local lv = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        lv:SetPoint("LEFT", 6, 0)
        lv:SetWidth(46)
        lv:SetJustifyH("LEFT")
        lv:SetText(d.raid and "Raid" or (d.level or ""))
        if ns.NotOutYet(d) then lv:SetTextColor(0.5, 0.5, 0.5) -- a raid that is not out yet: greyed out (still clickable)
        elseif d.raid then lv:SetTextColor(0.9, 0.55, 0.2) else lv:SetTextColor(ns.LevelColor(d.data)) end
        local fs = b:CreateFontString(nil, "OVERLAY", (d.hasArt and not ns.NotOutYet(d)) and "GameFontHighlight" or "GameFontDisable")
        fs:SetPoint("LEFT", lv, "RIGHT", 2, 0)
        fs:SetPoint("RIGHT", b, "RIGHT", d.status == "classic" and -84 or -6, 0) -- (the name is cut with "..." before the tag)
        fs:SetWordWrap(false)
        fs:SetJustifyH("LEFT")
        fs:SetText(d.name)
        if ns.NotOutYet(d) then -- not out in Forever yet (classic data)
            local tag = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            tag:SetPoint("RIGHT", -6, 0)
            tag:SetText("not out yet")
            tag:SetTextColor(0.5, 0.5, 0.5)
        end
        b:SetScript("OnClick", function()
            p:Hide()
            ns.ShowInstance(d.id, nil, true, d.wing)
        end)
        y = y + 22
    end
    content:SetHeight(y + 4)
    p:Hide()
    return p
end

-- A framed, inset section of the sidebar: thin bronze outline with tapered (45 degree cut) corners on a dark fill, gold title
-- (like Blizzard's own frames). b:SetCut(size) sets how deep the corners are cut.
local function createBox(parent)
    local b = CreateFrame("Frame", nil, parent)
    b:SetFrameLevel(parent:GetFrameLevel() + 5)
    b.fill, b.edges, b.cuts = {}, {}, {}
    for i = 1, 3 do -- the fill is a cross of three bands, so the cut corners stay empty
        b.fill[i] = b:CreateTexture(nil, "BACKGROUND")
        b.fill[i]:SetColorTexture(0.10, 0.088, 0.068, 1)
    end
    for i = 1, 4 do
        b.edges[i] = b:CreateTexture(nil, "BORDER")
        b.edges[i]:SetColorTexture(0.26, 0.21, 0.14, 1)
        b.cuts[i] = b:CreateLine(nil, "BORDER")
        b.cuts[i]:SetThickness(1)
        b.cuts[i]:SetColorTexture(0.26, 0.21, 0.14, 0)
    end
    function b:SetCut(c)
        c = 0 -- square corners in the new look
        local f, e, l = self.fill, self.edges, self.cuts
        f[1]:ClearAllPoints(); f[1]:SetPoint("TOPLEFT", 0, -c); f[1]:SetPoint("BOTTOMRIGHT", 0, c)
        f[2]:ClearAllPoints(); f[2]:SetPoint("TOPLEFT", c, 0); f[2]:SetPoint("TOPRIGHT", -c, 0); f[2]:SetHeight(c)
        f[3]:ClearAllPoints(); f[3]:SetPoint("BOTTOMLEFT", c, 0); f[3]:SetPoint("BOTTOMRIGHT", -c, 0); f[3]:SetHeight(c)
        e[1]:ClearAllPoints(); e[1]:SetPoint("TOPLEFT", c, 0); e[1]:SetPoint("TOPRIGHT", -c, 0); e[1]:SetHeight(1)
        e[2]:ClearAllPoints(); e[2]:SetPoint("BOTTOMLEFT", c, 0); e[2]:SetPoint("BOTTOMRIGHT", -c, 0); e[2]:SetHeight(1)
        e[3]:ClearAllPoints(); e[3]:SetPoint("TOPLEFT", 0, -c); e[3]:SetPoint("BOTTOMLEFT", 0, c); e[3]:SetWidth(1)
        e[4]:ClearAllPoints(); e[4]:SetPoint("TOPRIGHT", 0, -c); e[4]:SetPoint("BOTTOMRIGHT", 0, c); e[4]:SetWidth(1)
        l[1]:SetStartPoint("TOPLEFT", self, 0, -c); l[1]:SetEndPoint("TOPLEFT", self, c, 0)
        l[2]:SetStartPoint("TOPRIGHT", self, -c, 0); l[2]:SetEndPoint("TOPRIGHT", self, 0, -c)
        l[3]:SetStartPoint("BOTTOMLEFT", self, 0, c); l[3]:SetEndPoint("BOTTOMLEFT", self, c, 0)
        l[4]:SetStartPoint("BOTTOMRIGHT", self, -c, 0); l[4]:SetEndPoint("BOTTOMRIGHT", self, 0, c)
    end
    b:SetCut(7)
    b.title = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.title:SetPoint("TOPLEFT", 12, -8)
    b.title:SetTextColor(1, 0.82, 0)
    b.rule = b:CreateTexture(nil, "ARTWORK") -- the line under the gold title
    b.rule:SetColorTexture(0.55, 0.41, 0.21, 0.8)
    b.rule:SetHeight(1)
    b.rule:SetPoint("TOPLEFT", b.title, "BOTTOMLEFT", -2, -5)
    b.rule:SetPoint("RIGHT", b, "RIGHT", -10, 0)
    return b
end
ns.CreateBox = createBox

local ARROW = "Interface\\Buttons\\UI-SpellbookIcon-"

local function buildPanel()
    local base = view:GetFrameLevel() + 100 -- above the art and its pins
    panel = CreateFrame("Frame", nil, view)
    panel:SetFrameLevel(base)
    panel:SetWidth(sideWidth())
    panel:SetPoint("TOPRIGHT", view, "TOPRIGHT", -6, -6)
    panel:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -6, 6)
    panel:EnableMouse(true)
    panel.bg = panel:CreateTexture(nil, "BACKGROUND")
    panel.bg:SetColorTexture(0.078, 0.067, 0.05, 1) -- the dark content of the new look (D-109)
    panel.bg:SetPoint("TOPLEFT", 1, -1)
    panel.bg:SetPoint("BOTTOMRIGHT", -1, 1)
    -- a thin bronze line round the whole panel
    panel.edges = {}
    for i = 1, 4 do
        local t = panel:CreateTexture(nil, "BORDER")
        t:SetColorTexture(0.45, 0.34, 0.17, 1)
        panel.edges[i] = t
    end
    panel.edges[1]:SetPoint("TOPLEFT"); panel.edges[1]:SetPoint("TOPRIGHT"); panel.edges[1]:SetHeight(1)
    panel.edges[2]:SetPoint("BOTTOMLEFT"); panel.edges[2]:SetPoint("BOTTOMRIGHT"); panel.edges[2]:SetHeight(1)
    panel.edges[3]:SetPoint("TOPLEFT"); panel.edges[3]:SetPoint("BOTTOMLEFT"); panel.edges[3]:SetWidth(1)
    panel.edges[4]:SetPoint("TOPRIGHT"); panel.edges[4]:SetPoint("BOTTOMRIGHT"); panel.edges[4]:SetWidth(1)

    -- the header's buttons (D-090): minimize (the panel shrinks to its "Bosses & loot" tab; it does not close anything) and the options gear, the same size,
    -- always at the right end of the title row
    panel.minimizeButton = ns.Kit.StateButton(panel, "collapse", "Minimize the panel", "Back to the map only. \"Bosses & loot +\" at the top right brings it back.",
        function() ns.SetSideMode("hidden") end)
    panel.minimizeButton:SetFrameLevel(base + 6)
    panel.minimizeButton:SetPoint("TOPRIGHT", -ns.Kit.PAD, -ns.Kit.PAD)

    panel.dungeonButton = CreateFrame("Button", nil, panel)
    panel.dungeonButton:SetFrameLevel(base + 5)
    panel.dungeonButton:SetHeight(26)
    panel.dungeonButton:SetPoint("TOPLEFT", 14, -12)
    panel.dungeonButton:SetPoint("TOPRIGHT", -(ns.Kit.PAD + 2 * ns.Kit.ICON + ns.Kit.GAP + 8), -12) -- leaves room for the gear and minimize buttons
    panel.dungeonButton.label = panel.dungeonButton:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    panel.dungeonButton.label:SetPoint("LEFT")
    panel.dungeonButton.label:SetJustifyH("LEFT")
    panel.dungeonButton.arrow = panel.dungeonButton:CreateTexture(nil, "OVERLAY")
    panel.dungeonButton.arrow:SetSize(16, 16)
    panel.dungeonButton.arrow:SetPoint("LEFT", panel.dungeonButton.label, "RIGHT", 4, -1)
    panel.dungeonButton.arrow:SetTexture("Interface\\Buttons\\Arrow-Down-Up")
    panel.dungeonButton:SetScript("OnEnter", function(self) self.label:SetTextColor(1, 1, 1) end)
    panel.dungeonButton:SetScript("OnLeave", function(self) self.label:SetTextColor(1, 0.82, 0) end)
    panel.dungeonButton:SetScript("OnClick", function()
        dungeonList = dungeonList or buildDungeonList()
        dungeonList:SetShown(not dungeonList:IsShown())
    end)

    -- Options: opens this addon's page in the game's settings without leaving the dungeon map first
    panel.optionsButton = ns.Kit.IconButton(panel, "gear", "Dungeon Crawler Forever options", "Opens the options page in the game's settings.", function() ns.OpenOptions() end)
    panel.optionsButton:SetFrameLevel(base + 6)
    panel.optionsButton:SetPoint("RIGHT", panel.minimizeButton, "LEFT", -ns.Kit.GAP, 0)

    panel.level = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    panel.level:SetPoint("TOPLEFT", panel, "TOPLEFT", 18, -44)
    panel.wingButtons = {}
    -- the clear time under the level: "Full clear: usually 35-55 min", every kind of run in its tooltip (ClearTimes.lua)
    panel.clearTime = CreateFrame("Button", nil, panel)
    panel.clearTime:SetFrameLevel(panel:GetFrameLevel() + 5)
    panel.clearTime.icon = panel.clearTime:CreateTexture(nil, "OVERLAY")
    panel.clearTime.icon:SetTexture("Interface\\Icons\\INV_Misc_PocketWatch_01")
    panel.clearTime.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    panel.clearTime.icon:SetPoint("LEFT")
    panel.clearTime.text = panel.clearTime:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.clearTime.text:SetPoint("LEFT", panel.clearTime.icon, "RIGHT", 4, 0)
    panel.clearTime.text:SetTextColor(0.85, 0.85, 0.85)
    panel.clearTime:SetScript("OnEnter", function(self)
        if not self.list or #self.list == 0 then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        GameTooltip:SetText("Typical clear time")
        ns.ClearTimeTooltip(GameTooltip, self.list)
        GameTooltip:Show()
    end)
    panel.clearTime:SetScript("OnLeave", GameTooltip_Hide)
    panel.clearTime:Hide()
    panel.lock = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    panel.lock:SetPoint("TOPLEFT", panel.level, "BOTTOMLEFT", 0, -4)
    panel.lock:SetTextColor(0.55, 0.8, 1)
    panel.limit = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall") -- instances entered this hour, under the lockout line
    panel.limit:SetTextColor(0.6, 0.6, 0.6)
    panel.limit:Hide()
    panel.floorLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    panel.floorLabel:SetPoint("TOPLEFT", panel.lock, "BOTTOMLEFT", 0, -8)
    panel.listTop = 100

    -- boss cards
    panel.bossBox = createBox(panel)
    panel.bossScroll = CreateFrame("ScrollFrame", nil, panel.bossBox, "UIPanelScrollFrameTemplate")
    ns.Kit.ScrollBar(panel.bossScroll)
    ns.Kit.ScrollFade(panel.bossScroll, nil, 24)
    panel.bossScroll:SetPoint("TOPLEFT", 6, -26)
    panel.bossScroll:SetPoint("BOTTOMRIGHT", -26, 6)
    panel.bossContent = CreateFrame("Frame", nil, panel.bossScroll)
    panel.bossContent:SetSize(10, 10)
    panel.bossScroll:SetScrollChild(panel.bossContent)

    -- loot of the selected boss: header (portrait, name, status) and a scrolling list
    panel.lootBox = createBox(panel)
    local lb = panel.lootBox
    local hf = CreateFrame("Frame", nil, lb) -- boss header (portrait, name, status): in the loot box, or the abilities box in wide mode
    hf:SetHeight(72)
    panel.hf = hf
    lb.rim = hf:CreateTexture(nil, "BORDER")
    lb.rim:SetSize(52, 52)
    lb.rim:SetPoint("TOPLEFT", 10, -10)
    lb.rim:SetColorTexture(0.86, 0.68, 0.22, 1)
    addMask(hf, lb.rim)
    lb.back = hf:CreateTexture(nil, "BORDER", nil, 1)
    lb.back:SetSize(46, 46)
    lb.back:SetPoint("CENTER", lb.rim)
    lb.back:SetColorTexture(0.08, 0.07, 0.06, 1)
    addMask(hf, lb.back)
    lb.portrait = hf:CreateTexture(nil, "ARTWORK")
    lb.portrait:SetSize(46, 46)
    lb.portrait:SetPoint("CENTER", lb.rim)
    addMask(hf, lb.portrait)
    lb.name = hf:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    lb.name:SetPoint("TOPLEFT", lb.rim, "TOPRIGHT", 12, -4)
    lb.name:SetPoint("RIGHT", hf, "RIGHT", -10, 0)
    lb.name:SetJustifyH("LEFT")
    lb.name:SetWordWrap(false)
    lb.status = hf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lb.status:SetPoint("TOPLEFT", lb.name, "BOTTOMLEFT", 0, -4)
    lb.status:SetPoint("RIGHT", hf, "RIGHT", -10, 0)
    lb.status:SetJustifyH("LEFT")
    panel.lootScroll = CreateFrame("ScrollFrame", nil, lb, "UIPanelScrollFrameTemplate")
    ns.Kit.ScrollBar(panel.lootScroll)
    panel.lootScroll:SetPoint("TOPLEFT", 6, -76)
    panel.lootScroll:SetPoint("BOTTOMRIGHT", -26, 6)
    panel.lootContent = CreateFrame("Frame", nil, panel.lootScroll)
    panel.lootContent:SetSize(10, 10)
    panel.lootScroll:SetScrollChild(panel.lootContent)

    -- abilities (wide mode only): the data comes in a later update (D-032), the panel and its title are ready
    panel.abilBox = createBox(panel)
    panel.abilBox.title:SetText("Abilities")
    panel.abilBox.note = panel.abilBox:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    panel.abilBox.note:SetText("Boss abilities will be added in a later update.")
    panel.abilBox.note:SetJustifyH("LEFT")
    panel.abilBox.note:SetWordWrap(true)
    panel.abilScroll = CreateFrame("ScrollFrame", nil, panel.abilBox, "UIPanelScrollFrameTemplate")
    ns.Kit.ScrollBar(panel.abilScroll)
    panel.abilScroll:SetPoint("TOPLEFT", 6, -100)
    panel.abilScroll:SetPoint("BOTTOMRIGHT", -26, 6)
    panel.abilContent = CreateFrame("Frame", nil, panel.abilScroll)
    panel.abilContent:SetSize(10, 10)
    panel.abilScroll:SetScrollChild(panel.abilContent)
    panel.abilBox:Hide()

    panel.noLoot = panel.lootContent:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    panel.noLoot:SetText("No loot data for this boss yet.")
    panel.noLoot:Hide()

    -- the whole Bosses tab scrolls as one page: the boss list, the abilities and the loot are three boxes of their own size, one under the other, in one scroll
    -- (D-090). Only a very long boss list (Blackrock Depths) keeps a scroll of its own inside its box.
    panel.bossTab = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    ns.Kit.ScrollBar(panel.bossTab)
    panel.bossTab:SetFrameLevel(panel:GetFrameLevel() + 4)
    panel.bossTabContent = CreateFrame("Frame", nil, panel.bossTab)
    panel.bossTabContent:SetSize(10, 10)
    panel.bossTab:SetScrollChild(panel.bossTabContent)
    panel.bossTabFade = ns.Kit.ScrollFade(panel.bossTab)
    for _, b in ipairs({ panel.bossBox, panel.abilBox, panel.lootBox }) do
        b:SetParent(panel.bossTabContent)
        b:SetFrameLevel(panel.bossTabContent:GetFrameLevel() + 2)
    end
    local function wheelTo(tab, delta) -- the mouse wheel over a box scrolls the page
        local cur, range = tab:GetVerticalScroll() or 0, tab:GetVerticalScrollRange() or 0
        tab:SetVerticalScroll(math.max(0, math.min(range, cur - delta * 48)))
    end
    panel.lootScroll:SetScript("OnMouseWheel", function(_, delta) wheelTo(panel.bossTab, delta) end)
    -- the boss list and the abilities list (which is capped in height, D-104) scroll themselves while they can, then the page
    for _, sc in ipairs({ panel.bossScroll, panel.abilScroll }) do
        sc:SetScript("OnMouseWheel", function(self, delta)
            local cur, range = self:GetVerticalScroll() or 0, self:GetVerticalScrollRange() or 0
            if (delta > 0 and cur > 0) or (delta < 0 and cur < range) then self:SetVerticalScroll(math.max(0, math.min(range, cur - delta * 48)))
            else wheelTo(panel.bossTab, delta) end
        end)
    end

    panel.footer = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.footer:SetPoint("BOTTOMLEFT", 16, 14)
    panel.footer:SetPoint("BOTTOMRIGHT", -16, 14)
    panel.footer:SetJustifyH("LEFT")
    panel.footer:SetTextColor(0.75, 0.75, 0.75)
    panel.footer:SetWordWrap(true)
end

-- Sidebar geometry for the current mode; returns the widths available for boss cards and for loot rows.
-- Scrollbars only where the list is longer than its box; without a bar the rows use the freed gutter.
local scrollPending
local function updateScrollbars()
    if scrollPending then return end
    scrollPending = true
    C_Timer.After(0.03, function()
        scrollPending = false
        if not (panel and panel:IsShown()) then return end
        for _, e in ipairs({ { panel.bossScroll, panel.bossContent, panel.bossBox }, { panel.abilScroll, panel.abilContent, panel.abilBox },
                             { panel.lootScroll, panel.lootContent, panel.lootBox }, { panel.questScroll, panel.questContent, panel.questBox } }) do
            local sc, content, box = e[1], e[2], e[3]
            if sc and box:IsShown() then
                local need = (sc:GetVerticalScrollRange() or 0) > 1
                local bar = sc.ScrollBar
                if type(bar) == "table" and bar.SetShown then bar:SetShown(need) end
                local right = need and -26 or -8
                sc:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", right, 6)
                content:SetWidth(math.max(40, box:GetWidth() - 6 + right))
            end
        end
        layoutAbilities()
    end)
end

ns.UpdateScrollbars = updateScrollbars

local function layoutPanel(nBosses, nAbil)
    local mode = sideMode()
    local wide = mode == "wide" and pageWide()
    local pw = (mode == "wide") and (view:GetWidth() - 12) or sideWidth()
    local ph = view:GetHeight() - 12
    panel:SetWidth(pw)
    panel:SetShown(mode ~= "hidden")
    view.sideTab:SetShown(mode == "hidden" and not state.page) -- the way back to the boss panel while it is hidden (Map tab only)
    TY = ns.Kit.Type(wide)
    local top = panel.listTop
    local bodyH = ph - top - 42
    local titleH = wide and 38 or 26
    local hfH = 72 * S
    local bossBox, abilBox, lootBox, hf = panel.bossBox, panel.abilBox, panel.lootBox, panel.hf
    for _, b in ipairs({ bossBox, abilBox, lootBox }) do
        b:ClearAllPoints()
        b:SetCut(wide and 11 or 7)
        b.title:SetFontObject(wide and "GameFontNormalLarge" or "GameFontNormal")
    end
    panel.bossScroll:ClearAllPoints()
    panel.bossScroll:SetPoint("TOPLEFT", 6, -titleH)
    panel.bossScroll:SetPoint("BOTTOMRIGHT", -26, 6)
    abilBox:Show()
    hf:ClearAllPoints()
    -- boss header sizes
    lootBox.rim:SetSize(52 * S, 52 * S)
    lootBox.back:SetSize(46 * S, 46 * S)
    lootBox.portrait:SetSize(46 * S, 46 * S)
    lootBox.name:SetFontObject(TY.display)
    lootBox.status:SetFontObject(TY.small)
    hf:SetHeight(hfH)
    panel.lootScroll:ClearAllPoints()
    local bossW, lootW
    if wide then
        -- the Bosses page of the header's tabs: three columns, bosses | abilities | loot, in the page's scroll, which is as tall as the view so nothing scrolls
        local PG = ns.Kit.PAGE
        local W = pw - 2 * PG.margin
        local H = math.max(200, ph - top - PG.bottom)
        panel.bossTab:ClearAllPoints()
        panel.bossTab:SetPoint("TOPLEFT", panel, "TOPLEFT", PG.margin, -top)
        panel.bossTab:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -PG.margin, PG.bottom)
        panel.bossTabContent:SetSize(W, H)
        local avail = W - 2 * PG.gap
        local bw = math.floor(avail * 0.27)
        local aw = math.floor(avail * 0.31)
        local lw = avail - bw - aw
        bossBox:SetPoint("TOPLEFT", panel.bossTabContent, "TOPLEFT", 0, 0)
        bossBox:SetSize(bw, H)
        abilBox:SetPoint("TOPLEFT", bossBox, "TOPRIGHT", PG.gap, 0)
        abilBox:SetSize(aw, H)
        lootBox:SetPoint("TOPLEFT", abilBox, "TOPRIGHT", PG.gap, 0)
        lootBox:SetSize(lw, H)
        hf:SetParent(abilBox)
        hf:SetPoint("TOPLEFT", abilBox, "TOPLEFT", 0, -titleH)
        hf:SetPoint("TOPRIGHT", abilBox, "TOPRIGHT", 0, -titleH)
        abilBox.note:ClearAllPoints()
        abilBox.note:SetPoint("TOPLEFT", abilBox, "TOPLEFT", 14, -(titleH + hfH + 12))
        abilBox.note:SetWidth(aw - 28)
        panel.abilScroll:ClearAllPoints()
        panel.abilScroll:SetPoint("TOPLEFT", 6, -(titleH + hfH + 4))
        panel.abilScroll:SetPoint("BOTTOMRIGHT", -26, 6)
        panel.abilContent:SetWidth(aw - 34)
        lootBox.title:SetText("Loot")
        panel.lootScroll:SetPoint("TOPLEFT", 6, -titleH)
        bossW, lootW = bw - 34, lw - 34
    else
        -- the page: the three boxes one under the other in one scroll; their heights are set once the content is known (finishBossTab)
        local W = pw - 8 - 26
        panel.bossTab:ClearAllPoints()
        panel.bossTab:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -top)
        panel.bossTab:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -26, mode == "wide" and ns.Kit.PAGE.bottom or 42)
        panel.bossTabContent:SetWidth(W)
        bossBox:SetPoint("TOPLEFT", panel.bossTabContent, "TOPLEFT", 0, 0)
        bossBox:SetPoint("TOPRIGHT", panel.bossTabContent, "TOPRIGHT", 0, 0)
        abilBox:SetPoint("TOPLEFT", bossBox, "BOTTOMLEFT", 0, -8)
        abilBox:SetPoint("TOPRIGHT", bossBox, "BOTTOMRIGHT", 0, -8)
        lootBox:SetPoint("TOPLEFT", abilBox, "BOTTOMLEFT", 0, -8)
        lootBox:SetPoint("TOPRIGHT", abilBox, "BOTTOMRIGHT", 0, -8)
        hf:SetParent(abilBox)
        hf:SetPoint("TOPLEFT", abilBox, "TOPLEFT", 0, -titleH)
        hf:SetPoint("TOPRIGHT", abilBox, "TOPRIGHT", 0, -titleH)
        abilBox.note:ClearAllPoints()
        abilBox.note:SetPoint("TOPLEFT", abilBox, "TOPLEFT", 14, -(titleH + hfH + 8))
        ns.Kit.Wrap(abilBox.note, W - 28)
        panel.abilScroll:ClearAllPoints()
        panel.abilScroll:SetPoint("TOPLEFT", 6, -(titleH + hfH + 4))
        panel.abilScroll:SetPoint("BOTTOMRIGHT", -8, 6)
        panel.abilContent:SetWidth(W - 14)
        lootBox.title:SetText("Loot")
        panel.lootScroll:SetPoint("TOPLEFT", 6, -titleH)
        bossW, lootW = W - 34, W - 14
    end
    panel.lootScroll:SetPoint("BOTTOMRIGHT", wide and -26 or -8, 6)
    hf:SetFrameLevel(hf:GetParent():GetFrameLevel() + 3)
    panel.bossContent:SetWidth(bossW)
    panel.lootContent:SetWidth(lootW)
    return bossW, lootW
end

-- The heights of the three boxes of the Bosses tab, once their content is known: the boss list up to BOSS_ROWS rows (then it scrolls inside its box), the
-- abilities and the loot as tall as they are. The page (panel.bossTab) scrolls through all of it.
local BOSS_ROWS = 8
function ns.FinishBossTab(nBosses, nAbil, lootRows)
    if not (panel and panel.bossTab and panel.bossTab:IsShown()) or (sideMode() == "wide" and pageWide()) then return end -- (the Bosses page has its own three columns)
    local titleH = 26
    local hfH = 72 * S
    local bh = titleH + math.min(math.max(nBosses, 1), BOSS_ROWS) * (CARD_H * S + GAP) + 12
    local abilH = nAbil > 0 and panel.abilContent:GetHeight() or ((panel.abilBox.note:GetStringHeight() or 30) + 8)
    abilH = math.min(abilH, ABIL_ROWS * (ABIL_COMPACT_H + GAP) + 6) -- a long list scrolls inside its box
    local ah = titleH + hfH + abilH + 18
    local lh = titleH + math.max(panel.lootContent:GetHeight(), 40) + 14
    panel.bossBox:SetHeight(bh)
    panel.abilBox:SetHeight(ah)
    panel.lootBox:SetHeight(lh)
    panel.bossTabContent:SetHeight(bh + ah + lh + 16)
end

-- The header's tabs: "map" (nil), "bosses", "quests", "records" or "settings". The sidebar's own content (boss cards, loot, abilities, quests, highscore) is the
-- page, so the page decides which of its tabs is open.
function ns.SetPage(page)
    if page == "map" then page = nil end
    if page and ns.editing then ns.ToggleEdit() end -- edit mode works on the map
    state.page = page
    state.tempMode = nil
    state.tab = (page == "quests" or page == "records") and page or nil
    if ns.EndRouteDrawing then ns.EndRouteDrawing() end
    startView(state.floor)
    ns.RefreshMap()
end

-- mode: "side" | "hidden" | "wide". temporary = only for this opening of the map (boss click, wide view); otherwise the choice is
-- remembered for the current window size.
function ns.SetSideMode(mode, temporary)
    if mode == "wide" then mode = "side" end -- (the pages of the header's tabs are the wide view now: ns.SetPage)
    state.page = nil -- a sidebar mode is a way of showing the Map tab
    if temporary then
        state.tempMode = mode
    else
        state.tempMode = nil
        DungeonMapDB.bossRail = (mode == "side") -- (the old per-window-size choice is the option "Boss list beside the map" now)
    end
    startView(state.floor)
    ns.RefreshMap()
end

-- back from the wide view to whatever the sidebar was before (the remembered choice or the default)
function ns.LeaveWide()
    state.tempMode = nil
    startView(state.floor)
    ns.RefreshMap()
end

-- View ------------------------------------------------------------------------------------------

local function buildView()
    local c = container()
    view = CreateFrame("Frame", "DungeonMapView", WorldMapFrame)
    view:SetPoint("TOPLEFT", c, "TOPLEFT")
    view:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT")
    view:SetFrameStrata(WorldMapFrame:GetFrameStrata())
    view:SetFrameLevel(_G.OpenMapAPI and ns.OPENMAP_LEVEL or (WorldMapFrame:GetFrameLevel() + 3000)) -- (over OpenMap's frames when it is loaded)
    view:SetClipsChildren(true)
    view:EnableMouse(true)
    view:EnableMouseWheel(true)
    view:SetScript("OnMouseWheel", function(_, delta) zoomAt(delta > 0 and 1.25 or 0.8) end)
    view.bg = view:CreateTexture(nil, "BACKGROUND")
    view.bg:SetAllPoints()
    view.bg:SetColorTexture(0.06, 0.05, 0.03, 1)
    art = CreateFrame("Frame", nil, view)
    art:SetFrameLevel(view:GetFrameLevel() + 1)
    tileHost = CreateFrame("Frame", nil, art) -- map tiles live here so the art is cropped to its own edges, pins stay unclipped
    tileHost:SetAllPoints(art)
    tileHost:SetFrameLevel(art:GetFrameLevel())
    tileHost:SetClipsChildren(true)
    art:EnableMouse(true)
    art:EnableMouseWheel(true)
    art:SetScript("OnMouseWheel", function(_, delta) zoomAt(delta > 0 and 1.25 or 0.8) end)
    local drag
    art:SetScript("OnMouseDown", function(self, button)
        if button == "LeftButton" and ns.RouteTool() and not IsShiftKeyDown() and not IsControlKeyDown() then
            -- a point of the route under the mouse: click selects it, dragging moves it
            local idx = ns.RouteHitPoint(self, state)
            if idx then
                local cx, cy = GetCursorPosition()
                drag = { point = idx, cx = cx, cy = cy, moved = false, snap = ns.RouteSnapshot(state.instanceID, state.wing), last = 0 }
                return
            end
        end
        if button == "LeftButton" and canPan() then
            local cx, cy = GetCursorPosition()
            drag = { cx = cx, cy = cy, x = zoom.x, y = zoom.y, moved = false }
        end
    end)
    art:SetScript("OnUpdate", function(self)
        if not drag then return end
        if not IsMouseButtonDown("LeftButton") then drag = nil return end
        if drag.point then
            local cx, cy = GetCursorPosition()
            local scale = view:GetEffectiveScale()
            if not drag.moved and math.abs(cx - drag.cx) / scale + math.abs(cy - drag.cy) / scale < 4 then return end
            local route = ns.GetRoute(state.instanceID, state.wing)
            local p = route and route[drag.point]
            if not p or p.boss or p.kind then return end -- stops and steps sit on their boss / marker: they are not moved
            drag.moved = true
            local now = GetTime()
            if now - drag.last >= 0.03 and ns.RouteMoveTo(self, state, drag.point) then
                drag.last = now
                ns.RefreshMap()
            end
            return
        end
        local scale = view:GetEffectiveScale()
        local cx, cy = GetCursorPosition()
        local dx, dy = (cx - drag.cx) / scale, (cy - drag.cy) / scale
        if not drag.moved and math.abs(dx) + math.abs(dy) < 4 then return end
        drag.moved = true
        zoom.x, zoom.y = drag.x + dx, drag.y + dy
        relayout()
    end)
    art:SetScript("OnMouseUp", function(self, button)
        local d = drag
        if d and d.point then
            drag = nil
            if button ~= "LeftButton" then return end
            if d.moved then
                ns.RouteMoveTo(self, state, d.point)
                ns.RouteCommit(state.instanceID, state.wing, d.snap)
                ns.routeAt = d.point
            else
                local g = ns.RouteGap(state.instanceID, state.wing)
                if g and d.point >= g then
                    local dropped = ns.RouteConnect(state.instanceID, state.wing, d.point)
                    if dropped and #dropped > 0 then ns.Print("Joined up. Removed the stops: " .. table.concat(dropped, ", ") .. " (Undo brings them back).") end
                else
                    ns.routeAt = (ns.routeAt == d.point) and nil or d.point
                end
            end
            ns.RefreshMap()
            return
        end
        local moved = d and d.moved
        drag = nil
        if button == "RightButton" then
            ns.GoUp()
        elseif (ns.editing or ns.routeDraw) and button == "LeftButton" and not moved then
            if ns.RouteTool() then
                ns.EditRouteClick(self, state, IsShiftKeyDown())
            elseif ns.editKind == "__link" then
                return -- the link tool works on markers, a click on empty map does nothing
            elseif ns.editKind ~= "boss" then
                ns.EditPlaceMarker(self, state)
            else
                ns.EditPlaceAtCursor(self, state)
            end
        end
    end)
    tiles, pins, rows, floorButtons, itemRows = {}, {}, {}, {}, {}

    view.credit = CreateFrame("Button", nil, view)
    view.credit:SetFrameLevel(view:GetFrameLevel() + 100)
    view.credit:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 184, 8)
    view.credit.text = view.credit:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    view.credit.text:SetPoint("LEFT")
    view.credit.text:SetTextColor(0.95, 0.85, 0.55)
    view.credit:SetScript("OnClick", function(self) if self.url and self.url ~= "" then ns.ShowLink(self.url) end end)
    view.credit:SetScript("OnEnter", function(self)
        if self.url and self.url ~= "" then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(self.url)
            GameTooltip:AddLine("Click to copy the link", 1, 1, 1)
            GameTooltip:Show()
        end
    end)
    view.credit:SetScript("OnLeave", GameTooltip_Hide)
    view.credit:Hide()

    view.editBanner = view:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    view.editBanner:SetPoint("TOP", view, "TOP", -(sideWidth() + 24) / 2, -12)
    view.editBanner:SetText("EDIT MODE: pick what to place (button below), then click the map")
    view.editBanner:SetTextColor(1, 0.82, 0)
    view.editBanner:Hide()
    view.routeInfo = CreateFrame("Button", nil, view) -- one line at the top of the map while a route is shown: the next boss; click to go there
    view.routeInfo:SetFrameLevel(view:GetFrameLevel() + 250)
    view.routeInfo:SetHeight(26)
    view.routeInfo.bg = view.routeInfo:CreateTexture(nil, "BACKGROUND")
    view.routeInfo.bg:SetAllPoints()
    view.routeInfo.bg:SetColorTexture(0, 0, 0, 0.7)
    view.routeInfo.text = view.routeInfo:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    view.routeInfo.text:SetPoint("CENTER")
    view.routeInfo:SetScript("OnClick", function(self)
        local p = self.target
        if p then ns.TravelToFloor(p.f, p.x, p.y) end
    end)
    view.routeInfo:Hide()
    view.toast = CreateFrame("Frame", nil, view) -- the link tool's prompt and confirmation: big, on a dark strip, above everything on the map
    view.toast:SetFrameLevel(view:GetFrameLevel() + 300)
    view.toast:SetHeight(36)
    view.toast.bg = view.toast:CreateTexture(nil, "BACKGROUND")
    view.toast.bg:SetAllPoints()
    view.toast.bg:SetColorTexture(0, 0, 0, 0.78)
    view.toast.text = view.toast:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    view.toast.text:SetPoint("CENTER")
    view.toast:Hide()

    view.empty = view:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    view.empty:SetPoint("CENTER", -sideWidth() / 2, 0)
    view.empty:SetText("No map art for this dungeon yet")
    view.empty:SetTextColor(0.8, 0.7, 0.5)

    local function zoomButton(label, x, onClick)
        local b = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
        b:SetFrameLevel(view:GetFrameLevel() + 100)
        b:SetSize(26, 22)
        b:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", x, 10)
        b:SetText(label)
        b:SetScript("OnClick", onClick)
        return b
    end
    view.zoomButtons = {
        zoomButton("+", 10, function() zoomAt(1.5) end),
        zoomButton("-", 38, function() zoomAt(1 / 1.5) end),
        zoomButton("0", 66, function()
            if state.floor and state.floor.yards then startView(state.floor); ns.RefreshMap() else resetZoom(); relayout() end
        end),
    }
    view.allButton = zoomButton("All floors", 94, function() ns.SetOverview(not state.overview) end)
    view.allButton:SetSize(80, 22)
    view.allButton:Hide()
    -- edit mode: what a click on the map places (boss / entrance / exit / stairs / portal)
    view.modeButton = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
    view.modeButton:SetFrameLevel(view:GetFrameLevel() + 100)
    view.modeButton:SetSize(150, 22)
    view.modeButton:SetPoint("TOP", view, "TOP", -(sideWidth() + 24) / 2, -40)
    view.modeButton:SetScript("OnClick", function()
        local order = { "boss", unpack(ns.MARKER_ORDER) }
        for i, k in ipairs(order) do
            if k == ns.editKind then ns.editKind = order[i % #order + 1] break end
        end
        ns.RefreshMap()
    end)
    view.modeButton:Hide()
    -- edit mode: one button per thing a click on the map places (replaces cycling through "Placing: ...")
    view.kindButtons = {}
    local order = { "boss", unpack(ns.MARKER_ORDER) }
    order[#order + 1] = "__ref" -- toggles the developer reference layer (landmarks from the game data)
    order[#order + 1] = "__route" -- draw the route (developer tool)
    order[#order + 1] = "__link" -- link two markers on different floors (any icon)
    order[#order + 1] = "__ghost" -- cycles the floor overlay
    for i, kind in ipairs(order) do
        local b = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
        b:SetFrameLevel(view:GetFrameLevel() + 100)
        b:SetSize(96, 22)
        b:SetText(kind == "boss" and "Boss" or kind == "__ref" and "Landmarks" or kind == "__route" and "Route" or kind == "__link" and "Link markers" or kind == "__ghost" and "Overlay: off" or ns.MARKER_KINDS[kind].label)
        b.kind = kind
        b:SetScript("OnClick", function(self)
            if self.kind == "__ref" then
                ns.showReference = not ns.showReference
            elseif self.kind == "__route" then
                ns.routeAt = nil
                ns.editKind = "__route"
            elseif self.kind == "__link" then
                ns.editKind = "__link"
                ns.linkFrom = nil
            elseif self.kind == "__ghost" then
                -- off -> each other floor with world bounds in turn -> off
                local list = {}
                for _, fl in ipairs(ns.GetFloors(state.instanceID, state.wing) or {}) do
                    if fl.bounds and not fl.yards and state.floor and fl.uiMapID ~= state.floor.uiMapID then list[#list + 1] = fl end
                end
                local nextFloor
                if not state.ghostID then
                    nextFloor = list[1]
                else
                    for i, fl in ipairs(list) do if fl.uiMapID == state.ghostID then nextFloor = list[i + 1] end end
                end
                state.ghostID = nextFloor and nextFloor.uiMapID or nil
                state.ghostName = nextFloor and (nextFloor.name or ("floor " .. nextFloor.uiMapID)) or nil
            else
                if ns.editKind == "__route" and ns.EndRouteDrawing then ns.EndRouteDrawing() end -- leaving the route tool: a cut left open is joined up
                ns.editKind = self.kind
                -- a quest marker is for a quest picked in the Quests tab; the others (boss, trigger) need the boss list
                local qk = ns.MARKER_KINDS[self.kind] and ns.MARKER_KINDS[self.kind].quest
                if qk then
                    -- a quest already highlighted in the Quests tab is the one the marker is for (no need to click it again)
                    local sel = ns.QuestsUI.SelectedQuest(state.instanceID, state.questSel)
                    if sel then ns.editQuest = sel.id end
                end
                if qk and ns.HasQuests(state.instanceID) then state.tab = "quests"
                elseif (self.kind == "boss" or self.kind == "trigger") and state.tab == "quests" then state.tab = nil end
            end
            ns.RefreshMap()
        end)
        b:Hide()
        view.kindButtons[i] = b
    end

    buildPanel()
    -- the closed panel's way back: one labelled tab in the top right corner (the panel's own X closes it)
    view.sideTab = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
    view.sideTab:SetFrameLevel(view:GetFrameLevel() + 110)
    -- the minimize button turned around: where the "-" was there is the game's "+" with "Bosses & loot" in front of it, in the same place on the screen (the panel
    -- sits 6 from the corner, its buttons Kit.PAD further in). The label and the "+" both bring the panel back.
    view.sideTab:SetText("Bosses & loot")
    view.sideTab:SetSize(ns.Kit.Measure("GameFontNormal", "Bosses & loot") + 28, ns.Kit.ICON)
    view.sideTab:SetPoint("TOPRIGHT", view, "TOPRIGHT", -(6 + ns.Kit.PAD + ns.Kit.ICON + 4), -(6 + ns.Kit.PAD))
    local function showPanel() ns.SetSideMode("side") end
    view.sideTab:SetScript("OnClick", showPanel)
    view.sideTab:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:SetText("Show the panel")
        GameTooltip:AddLine("Bosses, loot, abilities and quests of this dungeon.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    view.sideTab:SetScript("OnLeave", GameTooltip_Hide)
    view.sideTab.plus = ns.Kit.StateButton(view.sideTab, "expand", "Show the panel", "Bosses, loot, abilities and quests of this dungeon.", showPanel)
    view.sideTab.plus:SetPoint("LEFT", view.sideTab, "RIGHT", 4, 0)
    view.sideTab:Hide()
    local vw, vh -- (no OnSizeChanged script: it would run inside the map's own resize chain; the size is compared in the update below)
    -- Leaving the dungeon view when the player navigates the world map elsewhere: compare the map id a few times a second
    -- (only while the view is shown).
    local sinceCheck = 0
    view:SetScript("OnUpdate", function(_, dt)
        sinceCheck = sinceCheck + dt
        if sinceCheck < 0.1 then return end
        sinceCheck = 0
        local w, h = view:GetWidth(), view:GetHeight()
        if w ~= vw or h ~= vh then vw, vh = w, h; ns.RefreshMap() end
        if ns.viewMapID and not ns.internalNav and not ns.OpenMapAPI() and WorldMapFrame:GetMapID() ~= ns.viewMapID then ns.HideView() end
    end)
    view:SetScript("OnHide", function()
        if ns.OpenMapRestoreButtons then ns.OpenMapRestoreButtons() end
        if ns.EndRouteDrawing then ns.EndRouteDrawing() end
        state.tempMode = nil
        if dungeonList then dungeonList:Hide() end
        if crumbs then crumbs:Hide() end
    end)
    if ns.Shell then shellCall(ns.Shell.Build, view, c) end
    view:Hide()
end

-- Where a point of a floor's art (srcFloorID, x, y) is drawn on the shown floor: x, y fractions of the art frame, or nil if it is not on it.
-- On a combined map the point is looked up in the pieces.
local function toDisplay(floor, srcFloorID, x, y)
    if floor.combined then return ns.CombinedPoint(floor, srcFloorID, x, y) end
    if srcFloorID == floor.uiMapID then return x, y end
    if floor.stitched and floor.from then -- a route or marker recorded on a painted floor, carried over (approximate, D-108)
        local pf = ns.PaintedFloorOf(state.instanceID, srcFloorID)
        if pf then return ns.PaintedToStitched(floor, pf, x, y) end
    end
end

local linkLines = {}
local function positionMarkers()
    local floor = state.floor
    local list = {} -- { mk, x, y }: the marker and where it is drawn
    if floor and not state.overview then
        local srcFloors = { floor.uiMapID }
        if floor.combined then
            srcFloors = {}
            local seen = {}
            for _, p in ipairs(floor.data.pieces) do
                if not seen[p.floor] then seen[p.floor] = true; srcFloors[#srcFloors + 1] = p.floor end
            end
        end
        for _, fid in ipairs(srcFloors) do
            for _, mk in ipairs(ns.GetMarkers(state.instanceID, fid)) do
                local dx, dy = toDisplay(floor, fid, mk.x, mk.y)
                if dx then list[#list + 1] = { mk = mk, x = dx, y = dy } end
            end
        end
    end
    local size = math.max(18, (DungeonMapDB.pinSize or PIN_SIZE) * 0.65)
    for i, e in ipairs(list) do
        local m = markerFrames[i] or createMarker(art)
        markerFrames[i] = m
        fillMarker(m, e.mk, size)
        m:ClearAllPoints()
        m:SetPoint("CENTER", art, "TOPLEFT", e.x * art:GetWidth(), -e.y * art:GetHeight())
        m:Show()
    end
    for i = #list + 1, #markerFrames do markerFrames[i]:Hide() end
    -- combined map: a thin line joins the two ends of every floor link
    local nl = 0
    if floor and floor.combined and not state.overview then
        for _, l in ipairs(ns.GetLinks(state.instanceID)) do
            local ax, ay = toDisplay(floor, l.fa, l.xa, l.ya)
            local bx, by = toDisplay(floor, l.fb, l.xb, l.yb)
            if ax and bx then
                nl = nl + 1
                local line = linkLines[nl]
                if not line then
                    line = tileHost:CreateLine(nil, "ARTWORK", nil, 7)
                    line:SetThickness(2)
                    linkLines[nl] = line
                end
                local W, H = art:GetWidth(), art:GetHeight()
                line:SetColorTexture(0.55, 0.85, 1, 0.75)
                line:SetStartPoint("TOPLEFT", tileHost, ax * W, -ay * H)
                line:SetEndPoint("TOPLEFT", tileHost, bx * W, -by * H)
                line:Show()
            end
        end
    end
    for i = nl + 1, #linkLines do linkLines[i]:Hide() end
    ns.RenderRoute(tileHost, art, state.instanceID, state.wing, floor, toDisplay, floor and ns.GetBosses(state.instanceID, state.diff, state.wing) or {},
        floor ~= nil and not state.overview)
    ns.RenderReference(art, state.instanceID, floor and not floor.combined and floor.uiMapID, ns.editing and ns.showReference and not state.overview and floor ~= nil and not floor.combined)
    if ns.RenderQuestTest then ns.RenderQuestTest(art, state.instanceID, floor, ns.questTest and not state.overview and floor ~= nil) end
end

function positionPins()
    positionMarkers()
    for _, p in ipairs(pins) do
        if p:IsShown() and p.boss then
            p:ClearAllPoints()
            p:SetPoint("CENTER", art, "TOPLEFT", (p.dx or p.boss.x) * art:GetWidth(), -(p.dy or p.boss.y) * art:GetHeight())
        end
    end
end

function relayout()
    if state.floor then layoutArt(state.floor) end
    clampPan()
    if state.floor then layoutArt(state.floor) end -- second pass after the pan was clamped to the new size
    positionPins()
end

function zoomAt(factor, cursorX, cursorY)
    local old = zoom.k
    local nk = math.max(1, math.min(MAX_ZOOM, old * factor))
    if nk == old or not state.floor then return end
    local scale = view:GetEffectiveScale()
    local cx, cy = cursorX, cursorY
    if not cx then cx,cy = GetCursorPosition() end
    cx, cy = cx / scale, cy / scale
    local left, top, w, h = art:GetLeft(), art:GetTop(), art:GetWidth(), art:GetHeight()
    local vl, vt, vr, vb = view:GetLeft(), view:GetTop(), view:GetRight(), view:GetBottom()
    if not (left and vl and w > 0 and h > 0) then return end
    if cx < vl or cx > vr or cy > vt or cy < vb then cx, cy = (vl + vr) / 2, (vt + vb) / 2 end -- not over the map: zoom to centre
    local u = math.max(0, math.min(1, (cx - left) / w))
    local v = math.max(0, math.min(1, (top - cy) / h))
    local k = nk / old
    local nw, nh = w * k, h * k
    local nleft, ntop = cx - u * nw, cy + v * nh
    zoom.k = nk
    zoom.x = (nleft + nw / 2) - (vl + vr) / 2 - (art.baseX or 0)
    zoom.y = (ntop - nh / 2) - (vt + vb) / 2
    relayout()
end

-- Zoom in on the entrance of an overview map (a tall map of the whole dungeon is small when shown whole). Needs an Entrance marker on that floor.
-- Pan (and zoom in if needed) so that the point (fx, fy) of the map is in the middle of the map area.
local function centerOn(floor, fx, fy, minZoom)
    if zoom.k < minZoom then zoom.k = minZoom end
    layoutArt(floor)
    local W, H = art:GetWidth(), art:GetHeight()
    zoom.x = -(fx - 0.5) * W
    zoom.y = (fy - 0.5) * H
    clampPan()
    layoutArt(floor)
end
ns.CenterOn = function(fx, fy, minZoom) if state.floor then centerOn(state.floor, fx, fy, minZoom or 2.4) end end

-- An overview map fills the window, so most of it is off screen: start on the entrance (or at the top until an Entrance marker exists).
-- Selecting a boss in the list: if its pin is not in view (zoomed in, or an overview map that fills the window), pan the map to it.
-- Nothing happens when the boss is already visible, so the map only moves when it has to.
function ns.EnsureBossVisible(b)
    local floor = state.floor
    if not (floor and b and b.x and art and not state.overview and sideMode() ~= "wide") then return end
    local dx, dy = toDisplay(floor, tonumber(b.floor), b.x, b.y)
    local left, top = art:GetLeft(), art:GetTop()
    if not (dx and left and top) then return end
    local px, py = left + dx * art:GetWidth(), top - dy * art:GetHeight()
    local m = 70 -- keep the pin this far from the edges
    local vl, vr, vt, vb = view:GetLeft(), view:GetRight() - reserved(), view:GetTop(), view:GetBottom()
    if px >= vl + m and px <= vr - m and py <= vt - m and py >= vb + m then return end
    centerOn(floor, dx, dy, zoom.k)
    ns.RefreshMap()
end

local function focusEntrance(floor)
    local sv = TILE_START_VIEW[floor.uiMapID]
    if sv and floor.yards then -- a map with a start view of its own opens there, not on the entrance
        centerOn(floor, sv.x, sv.y, 1)
        return
    end
    local ent
    for _, mk in ipairs(ns.GetMarkers(state.instanceID, floor.uiMapID)) do
        if mk.kind == "entrance" then ent = mk break end
    end
    if ent then
        centerOn(floor, ent.x, ent.y, 1)
    elseif floor.yards then
        layoutArt(floor) -- a tile map without an Entrance marker yet: the middle, at the start zoom
    else
        local _, ly = panLimits()
        zoom.y = -ly
        clampPan()
        layoutArt(floor)
    end
end

-- Blizzard's quest panel (its side panel to the right of the map; OpenMap also shows it over the full-screen map's right edge) is left alone: our view ends where
-- the map's own canvas ends, so the quest log stays visible next to the dungeon map. (Until 0.1.19 the view was drawn over the panel; the quest log key and the
-- Quests tab's "All quests" button now cover what that was for.)
local function coverQuestLog()
    if not view then return end
    local c = container()
    view.baseStrata = view.baseStrata or view:GetFrameStrata()
    if view:GetFrameStrata() ~= view.baseStrata then view:SetFrameStrata(view.baseStrata) end
    if view.coverRight ~= c then
        view.coverRight = c
        view:ClearAllPoints()
        view:SetPoint("TOPLEFT", c, "TOPLEFT")
        view:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT")
    end
end
ns.CoverQuestLog = coverQuestLog

function ns.RefreshMap()
    if not view or not view:IsShown() or not state.instanceID then return end
    coverQuestLog()
    local id = state.instanceID
    local dungeon = ns.Dungeons[id]
    -- the header's pages (UI/Shell.lua, D-109): a page the dungeon has no content for falls back to the Bosses page; the map gets what the header, tool row and footer leave
    -- state.tab (the sidebar's own tab, also set from code) and state.page (the header's tab) are kept in step: a tab set from code opens its page
    if not ns.editing then
        local pg, tb = state.page, state.tab
        if tb == "quests" or tb == "records" then
            if pg ~= "settings" then state.page = tb end
        elseif pg == "quests" or pg == "records" then
            state.page = "bosses"
        end
    end
    if state.page == "quests" and not (ns.HasQuests and ns.HasQuests(id)) then state.page, state.tab = "bosses", nil end
    if state.page == "records" then
        local okP, routeIDs = pcall(ns.OfficialRoutes, id, state.wing)
        if not (okP and not (dungeon and dungeon.raid) and #routeIDs > 0) then state.page, state.tab = "bosses", nil end
    end
    if ns.Shell then shellCall(ns.Shell.Layout, container()) end
    local floors = ns.GetFloors(id, state.wing)
    local artFloors = floors -- the floors that have their own art (not the combined map): overview and strip show these
    if floors and floors[#floors].combined then
        artFloors = {}
        for i = 1, #floors - 1 do artFloors[i] = floors[i] end
    end
    if floors and state.floorIndex > #floors then state.floorIndex = 1 end
    local floor = floors and floors[state.floorIndex]
    if state.floor ~= floor then
        startView(floor) -- an overview map opens zoomed in on the entrance; so does a tile map, a little closer than the whole map
    end
    state.floor = floor
    local mode = sideMode()
    local showMap = mode ~= "wide"
    S = 1 -- the pages (Bosses, Quests, Highscore) use the same text sizes as the boss panel beside the map

    -- header: title (opens the dungeon list), wing row, level, saved line, floor row; rows without content take no space
    -- one header row: title (opens the dungeon list) on the left; gear and minimize together on the right (Kit sizes, not scaled)
    -- the header (UI/Shell.lua) carries the dungeon and the options; the boss panel beside the map keeps its hide button (the plus tab at the top right brings it back)
    panel.minimizeButton:SetShown(mode == "side")
    panel.optionsButton:Hide()
    panel.dungeonButton:Hide()
    local pw = (mode == "wide") and (view:GetWidth() - 12) or sideWidth()
    local y = 8
    local pageT = ns.Kit.Type(mode == "wide")
    local infoW = mode == "wide" and (pw - 36) or (sideWidth() - 2 * ns.Kit.PAD - 12 - (mode == "side" and 30 or 0)) -- (the lines of a full-size page have the whole width)
    local lineH = mode == "wide" and 22 or 18 * S
    panel.level:SetFontObject(mode == "wide" and pageT.small or "GameFontNormalSmall")
    panel.lock:SetFontObject(mode == "wide" and pageT.small or "GameFontNormalSmall")
    panel.lock:SetTextColor(0.55, 0.8, 1)
    panel.floorLabel:SetFontObject(S > 1 and "GameFontNormalLarge" or "GameFontNormal")
    for _, b in ipairs(panel.wingButtons) do b:Hide() end
    local wings = ns.GetWings(id)
    local multiWing = wings and #wings > 1
    -- the wing and floor switches live on the map (top left) whenever the map is shown; the panel only carries them where the map is not
    local mapTop = ns.UpdateWingBar(view, state, id, nil, 12) -- the wing switch is a drop-down in the tool row (UI/Shell.lua)
    if multiWing and not showMap then -- wing switch (Lower / Upper Blackrock Spire, Dire Maul wings, Scarlet Monastery wings): sub-tabs like the other pages'
        if not panel.wingRule then
            panel.wingRule = panel:CreateTexture(nil, "ARTWORK")
            panel.wingRule:SetColorTexture(0.26, 0.21, 0.14, 1)
            panel.wingRule:SetHeight(1)
        end
        local x = 14
        for i, w in ipairs(wings) do
            local b = panel.wingButtons[i]
            if not b then
                b = ns.Kit.SubTab(panel, "", function(self)
                    state.wing, state.selected, state.floorIndex = self.wingId, nil, 1
                    DungeonMapDB.lastWing = DungeonMapDB.lastWing or {}
                    DungeonMapDB.lastWing[id] = self.wingId
                    ns.RefreshMap()
                end)
                b:SetFrameLevel(panel:GetFrameLevel() + 5)
                panel.wingButtons[i] = b
            end
            local label = ns.Shell and ns.Shell.WingName and ns.Shell.WingName(w) or w.name
            b.wingId = w.wing
            b.text:SetText(label)
            b:SetWidth(ns.Kit.Measure("GameFontNormal", label) + 28)
            b:SetSelected(w.wing == state.wing)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", panel, "TOPLEFT", x, -y)
            b:Show()
            x = x + b:GetWidth() + 2
        end
        panel.wingRule:ClearAllPoints()
        panel.wingRule:SetPoint("TOPLEFT", panel, "TOPLEFT", 12, -(y + 26))
        panel.wingRule:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -12, -(y + 26))
        panel.wingRule:Show()
        y = y + 34
    elseif panel.wingRule then
        panel.wingRule:Hide()
    end
    local levelLines = 1
    if ns.NotOutYet(dungeon) then
        panel.level:SetText("Not out in Forever yet - classic data")
        panel.level:SetTextColor(0.6, 0.6, 0.6)
    else
        local ldata = ns.LevelData(id, state.wing)
        local lv = levelLabel(ldata)
        if dungeon.raid then
            panel.level:SetText(lv ~= "" and (ns.RaidLabel(dungeon) .. ", level " .. lv) or ns.RaidLabel(dungeon))
        elseif lv ~= "" and ldata.avail then -- two lines: what the game lets you in at, and what we recommend (our range keeps the top boss within reach and the lowest one not grey)
            if mode == "wide" then
                panel.level:SetText(format("Available: level %d   -   Recommended: level %s", ldata.avail, lv))
            else
                panel.level:SetText(format("Available: level %d\nRecommended: level %s", ldata.avail, lv))
                levelLines = 2
            end
        else
            panel.level:SetText(lv ~= "" and ("Level " .. lv) or "")
        end
        panel.level:SetTextColor(ns.LevelColor(ldata))
    end
    ns.Kit.Fit(panel.level, infoW)
    panel.level:ClearAllPoints()
    panel.level:SetPoint("TOPLEFT", panel, "TOPLEFT", 18, -y)
    y = y + lineH + (levelLines - 1) * 14 * S
    local ctLine, ctList = nil, nil
    if not dungeon.raid and ns.ClearTimeLine then ctLine, ctList = ns.ClearTimeLine(id, state.wing) end
    if ctLine then
        local ct = panel.clearTime
        ct.list = ctList
        ct.text:SetFontObject(pageT.small)
        ct.text:SetText(ctLine)
        local ctH = mode == "wide" and 16 or 12 * S
        ct.icon:SetSize(ctH, ctH)
        ct:SetSize(ctH + 4 + ct.text:GetStringWidth(), ctH + 2)
        ct:ClearAllPoints()
        ct:SetPoint("TOPLEFT", panel, "TOPLEFT", 17, -(y - 2 * S))
        ct:Show()
        y = y + lineH
    else
        panel.clearTime:Hide()
    end
    if ns.RequestLockouts then ns.RequestLockouts() end
    panel.lock:SetFontObject(mode == "wide" and pageT.small or "GameFontNormalSmall")
    ns.Kit.Fit(panel.lock, infoW)
    panel.lock:SetText(ns.LockoutText(id))
    panel.lock:ClearAllPoints()
    panel.lock:SetPoint("TOPLEFT", panel, "TOPLEFT", 18, -y)
    y = y + lineH
    local limitText = ns.InstanceLimitText and ns.InstanceLimitText()
    if limitText then
        panel.limit:SetFontObject(mode == "wide" and pageT.small or "GameFontNormalSmall")
        panel.limit:SetWidth(math.max(120, pw - 36)) -- the narrower panel of the compact map: the line wraps instead of running out of the panel
        panel.limit:SetJustifyH("LEFT")
        panel.limit:SetWordWrap(true)
        panel.limit:SetText(limitText)
        panel.limit:ClearAllPoints()
        panel.limit:SetPoint("TOPLEFT", panel, "TOPLEFT", 18, -(y - 2 * S))
        panel.limit:Show()
        y = y + math.max(16 * S, (panel.limit:GetStringHeight() or 0) + 4 * S)
    else
        panel.limit:Hide()
    end
    if not ns.lockTicker and C_Timer and C_Timer.NewTicker then
        ns.lockTicker = C_Timer.NewTicker(30, function() -- the time left counts down while the map is open
            if panel and panel.lock and ns.ViewShown and ns.ViewShown() and state.instanceID then
                panel.lock:SetText(ns.LockoutText(state.instanceID))
                local lt = ns.InstanceLimitText and ns.InstanceLimitText()
                if lt and panel.limit:IsShown() then panel.limit:SetText(lt) end
            end
        end)
    end
    for _, b in ipairs(floorButtons) do b:Hide() end
    local stripOn = showMap and ns.StripWanted(artFloors, DungeonMapDB.showFloorStrip == false)
    if false and floors and #floors > 1 and not stripOn then -- (the floor drop-down of the tool row replaces these buttons)
        panel.floorLabel:SetText("Floor")
        panel.floorLabel:ClearAllPoints()
        panel.floorLabel:SetPoint("TOPLEFT", panel, "TOPLEFT", 18, -(y + 3 * S))
        for i = 1, #floors do
            local b = floorButtons[i] or createFloorButton(i)
            floorButtons[i] = b
            b:ClearAllPoints()
            b:SetSize((floors[i].combined and 38 or 28) * S, 22 * S)
            b:SetText(floors[i].combined and "All" or i)
            b:SetNormalFontObject(S > 1 and "GameFontNormalLarge" or "GameFontNormal")
            b:SetHighlightFontObject(S > 1 and "GameFontHighlightLarge" or "GameFontHighlight")
            b:SetPoint("LEFT", panel.floorLabel, "RIGHT", 8 * S + (i - 1) * 30 * S, 0)
            b:SetEnabled(i ~= state.floorIndex)
            b:Show()
        end
        y = y + 28 * S
    else
        panel.floorLabel:SetText("")
    end
    local hasQuests = ns.HasQuests and ns.HasQuests(id)
    if state.questInstance ~= id then
        state.questInstance = id
        state.questSel = nil
        if panel.questScroll then panel.questScroll:SetVerticalScroll(0) end
    end
    local _, qcounts = ns.GetQuestEntries(id)
    -- the tabs: Bosses and Quests (where the dungeon has quests); the Quests tab is also where edit mode picks the quest for a quest marker
    local tabs = { { key = "bosses", label = "Bosses" } }
    if hasQuests then tabs[#tabs + 1] = { key = "quests", label = format("Quests (%d)", qcounts and qcounts.open or 0) } end
    -- no Highscore tab in raids (a raid run is never ranked) or when the route data cannot be read
    local okRoutes, routeList = pcall(ns.OfficialRoutes, id, state.wing)
    local hasRecords = not ns.editing and okRoutes and not (ns.Dungeons[id] and ns.Dungeons[id].raid) and #routeList > 0
    if hasRecords then
        local rn = ns.RecordsCount(id, state.wing)
        tabs[#tabs + 1] = { key = "records", label = rn > 0 and format("Highscore (%d)", rn) or "Highscore" }
    end
    local known = false
    for _, t in ipairs(tabs) do if t.key == state.tab then known = true end end
    if not known then state.tab = nil end
    for _, tb in ipairs(panel.tabBtns or {}) do tb:Hide() end -- the header's tabs are the page switch now
    if ns.Shell then
        local labels = {}
        for _, t in ipairs(tabs) do if t.key ~= "bosses" then labels[t.key] = t.label end end
        shellCall(ns.Shell.Refresh, { id = id, tabs = labels, floors = floors, floorIndex = state.floorIndex })
    end
    panel.listTop = y + 6

    local bosses = ns.GetBosses(id, state.diff, state.wing)
    local found -- the boss shown in the loot area: the selected one, else the first
    for _, b in ipairs(bosses) do if b.id == state.selected then found = b end end
    if not found then
        found = bosses[1]
        state.selected = found and found.id or nil
    end
    state.selectedName = found and found.name or nil
    local abilList = found and ns.GetAbilities and ns.GetAbilities(id, found.name) or nil
    -- encounters that contain several opponents (Ring of Law champions) are one collapsible entry: the opponents show only when open
    state.expandedGroups = state.expandedGroups or {}
    local kids, topCount = {}, 0
    for _, b in ipairs(bosses) do
        if b.sub then kids[b.parent] = (kids[b.parent] or 0) + 1 elseif not b.trash then topCount = topCount + 1 end
    end
    if found and found.sub then
        state.expandedGroups[found.parent] = true -- the selected opponent is always visible
        state.selectedParent = found.parent
    else
        state.selectedParent = nil
    end
    state.groupKids = kids
    local visible = {}
    for _, b in ipairs(bosses) do
        if not b.sub or state.expandedGroups[b.parent] then visible[#visible + 1] = b end
    end
    layoutPanel(#visible, abilList and #abilList or 0)
    local qmode = hasQuests and state.tab == "quests"
    local rmode = hasRecords and state.tab == "records"
    panel.bossBox:SetShown(not qmode and not rmode)
    panel.abilBox:SetShown(not qmode and not rmode)
    panel.lootBox:SetShown(not qmode and not rmode)
    panel.bossTab:SetShown(not qmode and not rmode)
    local layoutWide = mode == "wide" and pageWide()
    ns.QuestsUI.Update(panel, id, qmode and true or false, layoutWide, S, panel.listTop)
    local okRec, errRec = pcall(ns.RecordsUI.Update, panel, id, state.wing, rmode and true or false, layoutWide, S, panel.listTop) -- an error here must never break the map
    if not okRec then
        ns.recordsError = tostring(errRec)
        if not ns.recordsErrorSaid then
            ns.recordsErrorSaid = true
            ns.Print("Highscore problem (please report): " .. ns.recordsError)
        end
    end

    -- map
    local reserve = reserved()
    view.editBanner:ClearAllPoints()
    view.editBanner:SetPoint("TOP", view, "TOP", -reserve / 2, -12)
    view.modeButton:ClearAllPoints()
    view.modeButton:SetPoint("TOP", view, "TOP", -reserve / 2, -40)
    view.empty:ClearAllPoints()
    view.empty:SetPoint("CENTER", view, "CENTER", -reserve / 2, 0)
    layoutArt(floor)
    if floor and state.pendingFocus == floor and showMap then
        state.pendingFocus = nil
        focusEntrance(floor)
    end
    view.empty:SetShown(floor == nil and showMap)
    art:SetShown(floor ~= nil and showMap)

    local used = 0
    for idx, b in ipairs(bosses) do
        local dx, dy
        if showMap and floor and b.x then dx, dy = toDisplay(floor, tonumber(b.floor), b.x, b.y) end
        if dx then
            used = used + 1
            local p = pins[used] or createPin()
            pins[used] = p
            sizePin(p, DungeonMapDB.pinSize or PIN_SIZE)
            fillPin(p, b, idx)
            p.dx, p.dy = dx, dy
            p:Show()
        end
    end
    for i = used + 1, #pins do pins[i]:Hide() end
    positionPins()

    -- boss cards
    local placed, y = 0, 0
    panel.bossBox.title:SetText(format("Bosses (%d)", topCount))
    for i, b in ipairs(visible) do
        local r = rows[i] or createRow(i)
        rows[i] = r
        styleCard(r)
        r.boss = b
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", panel.bossContent, "TOPLEFT", b.sub and 22 or 0, -y) -- opponents inside an encounter are indented
        r:SetPoint("TOPRIGHT", panel.bossContent, "TOPRIGHT", 0, -y)
        r.y = y
        local hasKids = kids[b.id] ~= nil
        r.hasKids = hasKids
        r.expand:SetShown(hasKids)
        if hasKids then
            local open = state.expandedGroups[b.id]
            r.expand:SetNormalTexture(open and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up")
            r.expand:SetPushedTexture(open and "Interface\\Buttons\\UI-MinusButton-Down" or "Interface\\Buttons\\UI-PlusButton-Down")
            r.expand:SetSize(18 * S, 18 * S)
        end
        r.check:ClearAllPoints()
        r.check:SetPoint("RIGHT", hasKids and -(30 * S) or -8, 0)
        local rare = DungeonMapDB.markRares ~= false and ns.IsRare(id, b.name)
        local label = b.num and format("|cff9a9a9a%d.|r ", b.num) or "" -- numbers only where set by hand (data/manual/boss_order.csv)
        local tag = b.summoned and " |cffc79bff(summoned)|r" or (b.optional and " |cff8cc799(optional)|r" or (rare and " |cffc7cde0(rare)|r" or ""))
        local blv = not (b.trash or b.sub) and ns.BossLevelText(id, b.name)
        r.text:SetText(label .. (blv and ("|cff9a9a9a[" .. blv .. "]|r ") or "") .. b.name .. tag .. (kids[b.id] and format(" |cff9a9a9a(%d)|r", kids[b.id]) or ""))
        local rc = b.summoned and PURPLE or (b.optional and SAGE or (rare and SILVER or GOLD)) -- rares get the same silver ring here as on the map pins
        r.rim:SetColorTexture(rc[1], rc[2], rc[3], 1)
        setPortrait(r.icon, b)
        local sel = found and found.id == b.id
        r.hl:SetShown(sel)
        r.bar:SetShown(sel)
        local killed = ns.IsKilled(b, id)
        r.check:SetShown(killed)
        local qsrc = ns.BossQuestSources(id, b.name)
        r.qbadge:SetShown(#qsrc > 0)
        if #qsrc > 0 then ns.SetQuestMarker(r.qbadge) end
        local grey = killed and DungeonMapDB.greyDefeated ~= false
        r.icon:SetDesaturated(grey)
        local on = b.x ~= nil or b.sub -- an opponent inside an encounter has no pin of its own, it is not "unplaced"
        if b.x and not b.trash then placed = placed + 1 end
        if grey then
            r.text:SetTextColor(0.5, 0.5, 0.5) -- defeated: greyed out
        else
            r.text:SetTextColor(on and 1 or 0.65, on and 1 or 0.65, on and 1 or 0.65)
        end
        r:Show()
        y = y + CARD_H * S + GAP
    end
    for i = #visible + 1, #rows do rows[i]:Hide() end
    panel.bossContent:SetHeight(math.max(y, 10))

    -- loot of the selected boss
    local ly, usedItems = 0, 0
    panel.noLoot:Hide()
    local lb = panel.lootBox
    if found then
        local rare = DungeonMapDB.markRares ~= false and ns.IsRare(id, found.name)
        setPortrait(lb.portrait, found)
        local killed = ns.IsKilled(found, id)
        lb.portrait:SetDesaturated(killed and DungeonMapDB.greyDefeated ~= false)
        lb.name:SetText(found.name)
        local where = ""
        if found.floor and floors then
            for _, fl in ipairs(floors) do
                if fl.uiMapID == tonumber(found.floor) and #floors > 1 then where = "  |cff9a9a9a" .. (fl.name or "") .. "|r" end
            end
        end
        local fc = found.summoned and PURPLE or (found.optional and SAGE or (rare and SILVER or GOLD))
        lb.rim:SetColorTexture(fc[1], fc[2], fc[3], 1)
        if found.trash then
            lb.status:SetText("Dropped by the regular monsters here")
        elseif found.summoned then
            lb.status:SetText((killed and "|cff00ff00Defeated|r" or "Not defeated") .. " |cffc79bff- summoned" .. (found.how and (": " .. found.how) or " boss") .. "|r" .. where)
        elseif found.sub then -- an opponent inside another encounter (Ring of Law): kills are tracked on the parent
            local parentName
            for _, pb in ipairs(bosses) do if pb.id == found.parent then parentName = pb.name end end
            lb.status:SetText("Appears in: " .. (parentName or "another encounter"))
        else
            local best = ns.GetBestTime and ns.GetBestTime(id, found.name)
            local flv = ns.BossLevelText(id, found.name)
            lb.status:SetText((flv and ("|cffffd100Level " .. flv .. "|r  ") or "") .. (killed and "|cff00ff00Defeated|r" or "Not defeated") .. where .. (best and ("|cff9a9a9a - best kill " .. ns.FormatTime(best) .. "|r") or "") .. (found.how and ("|cff9a9a9a - " .. (ns.IsRare(id, found.name) and "" or "how to start: ") .. found.how .. "|r") or ""))
        end
        local loot = ns.GetLoot and ns.GetLoot(id, found.name)
        -- items a quest needs (or that start one) from this boss: the game's loot list lacks them, so they follow the list with the quest marker on the icon
        local qitems, qorder = {}, {}
        for _, s in ipairs(ns.BossQuestSources(id, found.name)) do
            if s.item then
                local e = qitems[s.item]
                if not e then
                    e = { s.item, 0, nil, questLines = {}, titles = {} }
                    qitems[s.item] = e
                    qorder[#qorder + 1] = e
                end
                e.questLines[#e.questLines + 1] = ns.QuestSourceText(s) .. (s.mobs and (" - " .. s.mobs) or "")
                e.titles[#e.titles + 1] = ns.QuestTitle(s.q)
            end
        end
        for _, e in ipairs(qorder) do e.questSub = "|cff8cd9ffQuest: " .. table.concat(e.titles, ", ") .. "|r" end
        if #qorder > 0 then
            local merged = {}
            for _, entry in ipairs(loot or {}) do
                local q = qitems[entry[1]]
                if q then -- the game's own list has it: the same row gets the marker
                    merged[#merged + 1] = { entry[1], entry[2], entry[3], questLines = q.questLines, questSub = q.questSub }
                    q.listed = true
                else
                    merged[#merged + 1] = entry
                end
            end
            for _, e in ipairs(qorder) do if not e.listed then merged[#merged + 1] = e end end
            loot = merged
        end
        if loot and #loot > 0 then
            for _, entry in ipairs(loot) do
                usedItems = usedItems + 1
                local it = itemRows[usedItems] or createItemRow()
                itemRows[usedItems] = it
                styleItem(it)
                it:ClearAllPoints()
                it:SetPoint("TOPLEFT", panel.lootContent, "TOPLEFT", 0, -ly)
                it:SetPoint("TOPRIGHT", panel.lootContent, "TOPRIGHT", 0, -ly)
                showItem(it, entry)
                it:Show()
                ly = ly + ITEM_H * S + GAP
            end
        else
            panel.noLoot:ClearAllPoints()
            panel.noLoot:SetPoint("TOPLEFT", panel.lootContent, "TOPLEFT", 4, -(ly + 4))
            panel.noLoot:Show()
            ly = ly + 24
        end
        if state.lootShown ~= found.id then
            state.lootShown = found.id
            panel.lootScroll:SetVerticalScroll(0)
        end
    else
        lb.name:SetText("")
        lb.status:SetText("")
    end
    for i = usedItems + 1, #itemRows do itemRows[i]:Hide() end
    panel.lootContent:SetHeight(math.max(ly, 10))

    -- abilities of the selected boss (wide mode); fallback text when none are known. A fight with several creatures (Data/AbilityGroups.lua) has a small
    -- title above each creature's abilities.
    local list = abilList
    local nAbil, nHead = 0, 0
    for i = #abilOrder, 1, -1 do abilOrder[i] = nil end
    if list then
        local groups = found and ns.AbilityGroups and ns.AbilityGroups[id] and ns.AbilityGroups[id][found.name]
        local plan, seen = {}, {}
        if groups then
            for _, g in ipairs(groups) do
                plan[#plan + 1] = { title = g[1] }
                for _, sp in ipairs(g[2]) do plan[#plan + 1] = { spell = sp }; seen[sp] = true end
            end
            for _, sp in ipairs(list) do if not seen[sp] then plan[#plan + 1] = { spell = sp } end end -- anything the groups do not name follows
        else
            for _, sp in ipairs(list) do plan[#plan + 1] = { spell = sp } end
        end
        for _, e in ipairs(plan) do
            if e.title then
                nHead = nHead + 1
                local h = abilHeads[nHead] or createAbilityHead()
                abilHeads[nHead] = h
                h.text:SetText(e.title)
                h:Show()
                abilOrder[#abilOrder + 1] = h
            else
                nAbil = nAbil + 1
                local ar = abilRows[nAbil] or createAbilityRow()
                abilRows[nAbil] = ar
                showAbility(ar, e.spell, showMap)
                ar:Show()
                abilOrder[#abilOrder + 1] = ar
            end
        end
    end
    for i = nHead + 1, #abilHeads do abilHeads[i]:Hide() end
    for i = nAbil + 1, #abilRows do abilRows[i]:Hide() end
    panel.abilBox.title:SetText(nAbil > 0 and format("Abilities (%d)", nAbil) or "Abilities")
    if nAbil > 0 then
        panel.abilBox.note:Hide()
        layoutAbilities()
    else
        panel.abilContent:SetHeight(10)
        panel.abilBox.note:SetText(found and (dungeon.status == "classic" and "No ability information for this boss." or
            "No ability information for this boss yet. Abilities of new Forever fights are added as they are documented.") or "")
        panel.abilBox.note:SetShown(true)
    end
    if found and state.abilShown ~= found.id then
        state.abilShown = found.id
        panel.abilScroll:SetVerticalScroll(0)
    end
    ns.FinishBossTab(#visible, nAbil, 0) -- the three boxes take the height of their content; the page scrolls
    if state.scrollTo then -- a pin on the map was clicked: bring its card into view in the list
        local target = state.scrollTo
        state.scrollTo = nil
        C_Timer.After(0, function()
            for _, r in ipairs(rows) do
                if r:IsShown() and r.boss and r.boss.id == target then
                    local range = panel.bossScroll:GetVerticalScrollRange() or 0
                    panel.bossScroll:SetVerticalScroll(math.max(0, math.min(range, r.y - 4)))
                end
            end
        end)
    end

    local msg = ""
    if placed < topCount and not qmode then
        msg = format("%d of %d boss locations known.", placed, topCount)
    end
    if ns.editing then msg = "|cffffd100EDIT MODE|r select a boss, click the map. " .. msg end
    panel.footer:SetText(msg)
    local banner, bc = "EDIT MODE: pick what to place (button below), then click the map", { 1, 0.82, 0 }
    if ns.editKind == "__link" then -- the link tool tells you what to do next, right on the map (chat is hidden behind the map)
        if ns.linkFrom then
            banner = "LINK: now click the matching marker"
        else
            banner = "LINK: click a marker, then its match (shift-click a linked marker to unlink it; a flight path takes several links, shift-click removes one)"
        end
        if state.linkMsg and GetTime() < state.linkMsg.untilTime then banner, bc = state.linkMsg.text, { 0.5, 1, 0.5 } end
    end
    local ek = ns.MARKER_KINDS[ns.editKind]
    if ns.editing and ek and ek.quest then -- a quest marker: say which quest it is for, on the map (chat is hidden behind it)
        local q = ns.editQuest and ns.QuestById(id, ns.editQuest)
        if q then banner, bc = format("%s for \"%s\": click the map  (click another quest in the Quests tab to change)", ek.label:upper(), ns.QuestTitle(q)), { 0.55, 0.85, 1 }
        else banner, bc = ek.label:upper() .. ": click the quest it is for in the Quests tab first", { 1, 0.6, 0.4 } end
    end
    if state.editNote and GetTime() < state.editNote.untilTime then banner, bc = state.editNote.text, { 0.5, 1, 0.5 } end -- what was just done
    view.editBanner:SetText(banner)
    view.editBanner:SetTextColor(bc[1], bc[2], bc[3])
    view.editBanner:SetShown(ns.editing and showMap and ns.editKind ~= "__link" and ns.editKind ~= "__route")
    if ns.RouteTool() then
        local r = ns.GetRoute(state.instanceID, state.wing) or {}
        local stops = 0
        for _, p in ipairs(r) do if p.boss then stops = stops + 1 end end
        banner, bc = format("ROUTE: click the map for a point, a boss for a stop, a marker for a step; click a dot to select it, drag to move it  (%d points, %d stops)", #r, stops), { 1, 0.82, 0 }
    end
    -- route: the editor bar while one is drawn, and the next boss on top of the map
    ns.RouteUI.UpdateBar(view, showMap and ns.RouteTool() and not state.overview and true or false, reserve)
    ns.RouteUI.UpdateCorner(view, showMap and not state.overview and true or false)
    local ri = view.routeInfo
    local rprog = ns.RouteVisible() and ns.GetRoute(id, state.wing) and ns.RouteProgress(id, state.wing, bosses) or nil
    if rprog and rprog.total > 0 and showMap and not state.overview and not ns.editing and not ns.routeDraw then
        local route = ns.GetRoute(id, state.wing)
        if rprog.nextStop then
            local st = rprog.stops[rprog.nextStop]
            ri.text:SetText(format("Route: next boss |cffffd100%d/%d %s|r", rprog.nextStop, rprog.total, st.boss))
            ri.target = route[st.index]
        else
            ri.text:SetText("|cff66ff66Route complete|r" .. (rprog.skipped > 0 and format(" |cff9a9a9a(%d skipped)|r", rprog.skipped) or ""))
            ri.target = nil
        end
        ri:SetWidth(ri.text:GetStringWidth() + 30)
        ri:ClearAllPoints()
        -- under the wing row when there is one (the label used to run over the last wing button), else at the top
        local wingRow = view.wingButtons and view.wingButtons[1] and view.wingButtons[1]:IsShown()
        ri:SetPoint("TOP", view, "TOP", -reserved() / 2, wingRow and -(12 + ns.Kit.ICON + 8) or -12)
        ri:Show()
    else
        ri:Hide()
    end
    local tShow = ns.editing and showMap and ns.editKind == "__link"
    view.toast:SetShown(tShow and true or false)
    if tShow then
        view.toast.text:SetText(banner)
        view.toast.text:SetTextColor(bc[1], bc[2], bc[3])
        view.toast:SetWidth(math.min(view:GetWidth() - reserve - 20, view.toast.text:GetStringWidth() + 48))
        view.toast:ClearAllPoints()
        view.toast:SetPoint("TOP", view, "TOP", -reserve / 2, -76)
    end
    view.modeButton:Hide()
    local nk = #view.kindButtons
    local inStrip = ns.Shell and ns.Shell.frame and ns.Shell.PlaceDev -- the developer strip under the tool row carries the buttons and the banner (UI/Shell.lua)
    if inStrip then
        view.editBanner:Hide()
        shellCall(ns.Shell.PlaceDev, view.kindButtons, view.editBanner:GetText(), bc, ns.editing and showMap and ns.editKind ~= "__link")
    end
    -- the buttons wrap onto more rows when they do not fit in one above the map (each row centred)
    local bw = 100
    local perRow = math.max(1, math.floor((view:GetWidth() - reserve - 24) / (bw + 2)))
    for i, b in ipairs(view.kindButtons) do
        local row = math.floor((i - 1) / perRow)
        local inRow = math.min(perRow, nk - row * perRow)
        local col = (i - 1) % perRow
        if not inStrip then
            b:ClearAllPoints()
            b:SetSize(bw, 22)
            b:SetPoint("TOP", view, "TOP", -reserve / 2 + (col - (inRow - 1) / 2) * (bw + 2), -40 - row * 24)
        end
        b:SetEnabled(b.kind ~= ns.editKind) -- the active type is greyed
        if b.kind == "__ref" then b:SetText(ns.showReference and "Landmarks: on" or "Landmarks") end
        if b.kind == "__ghost" then b:SetText(state.ghostName and ("Overlay: " .. state.ghostName) or "Overlay: off") end
        b:SetShown(ns.editing and showMap and true or false)
    end
    -- overview (all floors at once) / floor strip; none of it while the map is hidden (wide sidebar)
    local multi = floors and #floors > 1
    if state.overview and not multi then state.overview = false end
    local hasOverview = floors and floors[1] and floors[1].overview -- such a dungeon has its overview map as a floor: no "All floors" grid
    if hasOverview and state.overview then state.overview = false end
    view.allButton:SetShown(multi and showMap and not hasOverview and true or false)
    view.allButton:SetText(state.overview and "Back" or "All floors")
    for _, b in ipairs(view.zoomButtons) do b:SetShown(showMap and not state.overview) end
    if not showMap then
        art:Hide()
        for _, p in ipairs(pins) do p:Hide() end
        for _, m in ipairs(markerFrames) do m:Hide() end
        ns.HideOverview()
        ns.HideStrip()
    elseif state.overview then
        art:Hide()
        for _, p in ipairs(pins) do p:Hide() end
        for _, m in ipairs(markerFrames) do m:Hide() end
        view.empty:Hide()
        ns.HideStrip()
        ns.RenderOverview({ view = view, instanceID = id, panelW = reserve - 24, floors = artFloors, bosses = bosses, pinFactory = createPin, sizePin = sizePin,
            fillPin = fillPin, markerFactory = createMarker, fillMarker = fillMarker, markers = function(fid) return ns.GetMarkers(id, fid) end })
    else
        ns.HideOverview()
        positionMarkers()
        ns.RenderStrip({ view = view, floors = artFloors or {}, bosses = bosses, floorIndex = state.floorIndex, hidden = DungeonMapDB.showFloorStrip == false, top = mapTop })
    end
    local credit = showMap and floor and floor.custom and ns.ArtCredits and ns.ArtCredits[id]
    if credit then
        view.credit.text:SetText(credit.text)
        view.credit.url = credit.url
        view.credit:SetSize(view.credit.text:GetStringWidth() + 4, 16)
        view.credit:Show()
    else
        view.credit:Hide()
    end
    updateScrollbars()
    updateBreadcrumb()
end


-- Show a dungeon inside the world map. `browsing` = chosen from the list/entrance, not the current instance.
-- The small map is narrow: with the game's quest panel beside it the dungeon map and its sidebar are cramped. When our view opens on the small map,
-- the quest panel is closed, and it is opened again once the map is open without our view (only if we closed it). The full-size map has room for
-- both and is left alone, and a panel the player opens later while the view is up is left alone too.
-- These are calls from this addon into the map's own side panel code (also used by OpenMap), so they are kept to the quiet moments:
--   * never with a controller (Gamepad UI): its map handles the side panel and its focus itself;
--   * never in combat, and never while the map is closing: a controller user reported the map bugging out when opened and closed, and our hide handler
--     used to open the panel from inside the map's own hide, which the map's hide code does not expect. A panel we closed stays "ours to restore"
--     (view.closedQuestLog) until the map is open without our view.
local function questPanelShown()
    local ql = WorldMapFrame and WorldMapFrame.QuestLog
    return type(ql) == "table" and ql.IsShown and ql:IsShown() or false
end

local function gamepadUI()
    return _G.InputUtil and _G.InputUtil.IsGamepadUIEnabled and _G.InputUtil.IsGamepadUIEnabled() and true or false
end

local function stepAsideQuestLog()
    if windowMode() ~= "small" or gamepadUI() or InCombatLockdown() or not questPanelShown() then return end
    if WorldMapFrame.HandleUserActionCloseSidePanel and ns.Secure(WorldMapFrame.HandleUserActionCloseSidePanel, WorldMapFrame) then
        view.closedQuestLog = true
    end
end

local function restoreQuestLog()
    if not (view and view.closedQuestLog) then return end
    if not (WorldMapFrame and WorldMapFrame:IsShown()) or InCombatLockdown() then return end -- not now: kept for the next time the map is open
    view.closedQuestLog = false
    if gamepadUI() or questPanelShown() then return end
    if WorldMapFrame.HandleUserActionOpenSidePanel then ns.Secure(WorldMapFrame.HandleUserActionOpenSidePanel, WorldMapFrame) end
end
ns.RestoreQuestLog = restoreQuestLog

-- Pick a boss of the open dungeon by name (the list does it with a click). Returns true when there is such a boss.
function ns.SelectBossByName(instanceID, bossName)
    local d = ns.Dungeons[instanceID]
    for _, b in ipairs(d and d.bosses or {}) do
        if b.name == bossName then
            state.selected = b.id
            if view and view:IsShown() then ns.RefreshMap() end
            return true
        end
    end
    return false
end

-- The creature titles shown above the abilities right now (a fight with several creatures), in order.
function ns.AbilityTitles()
    local out = {}
    for _, h in ipairs(abilOrder) do
        if h.isHead and h:IsShown() then out[#out + 1] = h.text:GetText() end
    end
    return out
end

function ns.ShowInstance(instanceID, difficultyID, browsing, wing)
    if not instanceID or not ns.Dungeons[instanceID] or not WorldMapFrame then return end
    if not view then buildView() end
    -- Back (right click / B) returns to where the dungeon was opened from: the journal, or the map. A dungeon picked from inside the open view keeps
    -- the origin it had.
    if not view:IsShown() then
        ns.viewOrigin = (ns.JournalShown and ns.JournalShown()) and "journal" or "map"
        state.page = state.pendingPage -- a dungeon opened from outside starts on the Map tab (or on the tab that was clicked in the journal)
        state.tab = (state.page == "quests" or state.page == "records") and state.page or nil
    end
    state.pendingPage = nil
    if ns.HideJournal then ns.HideJournal(true) end
    local fresh = state.instanceID ~= instanceID
    if fresh then state.floorIndex, state.selected = 1, nil; if ns.EndRouteDrawing then ns.EndRouteDrawing() end end
    local newWing = wing or ns.PickWing(instanceID)
    if newWing ~= state.wing then fresh, state.selected, state.floorIndex = true, nil, 1 end
    state.wing = newWing
    if fresh then -- a dungeon with a combined map opens on it
        local fl = ns.GetFloors(instanceID, newWing)
        if fl and fl[#fl].combined then state.floorIndex = #fl end
    end
    if newWing then
        DungeonMapDB.lastWing = DungeonMapDB.lastWing or {}
        DungeonMapDB.lastWing[instanceID] = newWing
    end
    state.instanceID = instanceID
    if browsing then
        state.diff = difficultyID
    else
        local _, diff = ns.GetCurrentInstance()
        state.diff = difficultyID or diff
    end
    ns.OpenMapThen(function()
        if ns.OpenDungeonFullscreen then ns.OpenDungeonFullscreen() end
        local zone = (ns.EntranceZoneFor and ns.EntranceZoneFor(instanceID)) or 947
        -- Changing Blizzard's map refreshes its controller footer/binding groups in
        -- our execution context. Keep the underlying map intact in gamepad mode.
        if WorldMapFrame:GetMapID() ~= zone and not ns.OpenMapAPI() and not (ns.ControllerEnabled and ns.ControllerEnabled()) then
            ns.internalNav = true
            ns.Secure(WorldMapFrame.SetMapID, WorldMapFrame, zone)
            ns.internalNav = false
        end
        ns.viewMapID = WorldMapFrame:GetMapID()
        local wasShown = view:IsShown()
        view:Show()
        if not wasShown then stepAsideQuestLog() end
        if ns.OpenMapHideButtons then ns.OpenMapHideButtons() end -- (OpenMap's buttons and tabs would sit around our map)
        ns.RefreshMap()
    end)
end

-- Right click: leave the dungeon and return to the zone it belongs to (like leaving a zone on the regular map).
function ns.GoUp()
    local zone = state.instanceID and ns.EntranceZoneFor and ns.EntranceZoneFor(state.instanceID)
    local id, wing = state.instanceID, state.wing
    local origin = ns.viewOrigin
    ns.HideView()
    ns.viewOrigin = nil
    if origin == "journal" and ns.ShowJournal then ns.ShowJournal() return end -- came from the journal: back to the journal
    if ns.ControllerEnabled and ns.ControllerEnabled() then return end
    local api = ns.OpenMapAPI()
    if api then
        -- OpenMap's stitched map: glide to the entrance of the dungeon we left, keeping the zoom
        local z, x, y = ns.EntrancePosition(id, wing)
        local u, v = z and api.WorldFromMap(z, x, y)
        if u then api.ShowWorld(u, v) end
        return
    end
    if zone and WorldMapFrame then ns.Secure(WorldMapFrame.SetMapID, WorldMapFrame, zone) end
end

-- The game's own quest log (every quest, not only this dungeon's): leave our view and open the map's quest panel.
function ns.ShowGameQuestLog()
    ns.questKeyAt = GetTime()
    ns.HideView()
    ns.OpenMapThen(function()
        local ql = WorldMapFrame and WorldMapFrame.QuestLog
        if not (type(ql) == "table" and ql.IsShown and ql:IsShown()) then
            if QuestMapFrame_Open then ns.Secure(QuestMapFrame_Open, true)
            elseif WorldMapFrame and WorldMapFrame.SetDisplayState then ns.Secure(WorldMapFrame.SetDisplayState, WorldMapFrame, 1) end -- (needs an in-game check)
        end
    end)
end

function ns.HideView()
    if ns.EndRouteDrawing then ns.EndRouteDrawing() end
    if view then view:Hide() end
    restoreQuestLog()
    if ns.OpenMapRestoreButtons then ns.OpenMapRestoreButtons() end
    if crumbs then crumbs:Hide() end
end

function ns.RouteDrawStart()
    if not state.instanceID or ns.editing then return end
    ns.routeAt = nil
    ns.routeDraw = true
    ns.routeShow = true
    ns.RefreshMap()
end

-- Drawing ends (Save route, closing the map, another dungeon): a cut that was left open is joined up (the new section to the first grey point).
local function endDrawing()
    if state.instanceID and ns.RouteCloseGap(state.instanceID, state.wing) then
        ns.Print("The new section was joined to the rest of the route.")
    end
    ns.routeDraw = false
    ns.routeAt, ns.routePick = nil, nil
end

ns.EndRouteDrawing = endDrawing

function ns.RouteDrawStop()
    endDrawing()
    ns.RefreshMap()
end

function ns.ViewShown()
    return view and view:IsShown()
end

function ns.Toggle()
    if view and view:IsShown() and WorldMapFrame:IsShown() then
        ns.CloseMap()
        return
    end
    ns.ShowDungeonMap()
end

-- The dungeon you are in, else the last (or first) one of the list.
function ns.ShowDungeonMap()
    local id, diff = ns.GetCurrentInstance()
    if id then
        ns.ShowInstance(id, diff)
    else
        local list = ns.GetDungeonList()
        ns.ShowInstance(state.instanceID or (list[1] and list[1].id), nil, true)
    end
end

function ns.GetState() return state end

-- All-floors overview on/off, and opening one floor from the overview or the floor strip.
function ns.SetOverview(flag)
    state.overview = flag and true or false
    ns.RefreshMap()
end

function ns.OpenFloor(index)
    state.floorIndex = index
    state.overview = false
    ns.RefreshMap()
end

-- Following the world map. Nothing is hooked on Blizzard's map: hooks on WorldMapFrame methods and scripts (SetMapID, OnShow, ...) broke the map's own
-- OnShow on this client ("attempt to call a nil value" from the second open). Instead a small frame of ours sits on the map: it shows and hides with it,
-- reports size changes, and while the map is open it compares the map id, zoom and maximised state a few times a second.
local function hookMap()
    if not WorldMapFrame or ns.mapHooked then return end
    ns.mapHooked = true
    if ns.SetupController then ns.SetupController() end
    if ns.EnsureJournalButton then pcall(ns.EnsureJournalButton) end
    local watch = CreateFrame("Frame", nil, WorldMapFrame)
    watch:SetAllPoints(WorldMapFrame)
    -- Size/scale changes (maximize/minimize, scale addons): Blizzard rebuilds its nav bar and re-lays out the canvas, so
    -- re-apply our layout and breadcrumb shortly afterwards (twice: layout settles over a couple of frames).
    local function resynced()
        if not (view and view:IsShown()) then return end
        for _, delay in ipairs({ 0.05, 0.4 }) do
            C_Timer.After(delay, function()
                if view and view:IsShown() then ns.RefreshMap() end
            end)
        end
    end
    local lastMap, lastZoom, lastMax, lastScale, lastQL
    local function snapshot()
        lastMap = WorldMapFrame:GetMapID()
        lastZoom = WorldMapFrame.GetCanvasScale and WorldMapFrame:GetCanvasScale() or nil
        lastMax = WorldMapFrame.IsMaximized and WorldMapFrame:IsMaximized() or false
        lastScale = WorldMapFrame:GetScale()
    end
    watch:SetScript("OnShow", function()
        if ns.RefreshOpenerTarget then ns.RefreshOpenerTarget() end
        if ns.UpdateJournalButton then pcall(ns.UpdateJournalButton) end -- the bar it sits on may or may not be there this time
        snapshot()
        C_Timer.After(0, function()
            if ns.RefreshEntrances then ns.RefreshEntrances() end
            if not DungeonMapDB.hookWorldMap then
                if not ns.ViewShown() then restoreQuestLog() end
                return
            end
            local id, diff = ns.GetCurrentInstance()
            -- the quest log key opens this same map: then the player wants the game's quest log, not our view
            local questKey = ns.questKeyAt and GetTime() - ns.questKeyAt < 1
            local journal = ns.JournalShown and ns.JournalShown()
            if id and not ns.ViewShown() and not ns.internalNav and not questKey and not journal then ns.ShowInstance(id, diff) end
            if not ns.ViewShown() then restoreQuestLog() end -- the map is open and our view is not: the quest panel we closed comes back
        end)
    end)
    -- the quest log key (ToggleQuestLog): the map opens on the quest log, so our view steps aside
    if hooksecurefunc and _G.ToggleQuestLog then
        pcall(hooksecurefunc, "ToggleQuestLog", function()
            ns.questKeyAt = GetTime()
            C_Timer.After(0.05, function()
                local ql = WorldMapFrame and WorldMapFrame.QuestLog
                if WorldMapFrame:IsShown() and ns.ViewShown() and type(ql) == "table" and ql.IsShown and ql:IsShown() then ns.HideView() end
            end)
        end)
    end
    watch:SetScript("OnHide", function()
        if ns.RefreshOpenerTarget then ns.RefreshOpenerTarget() end
        ns.HideView()
        if ns.HideJournal then ns.HideJournal() end
    end)
    local since = 0
    watch:SetScript("OnUpdate", function(_, dt)
        since = since + dt
        if since < 0.2 then return end
        since = 0
        local map = WorldMapFrame:GetMapID()
        local zoom = WorldMapFrame.GetCanvasScale and WorldMapFrame:GetCanvasScale() or nil
        local maxed = WorldMapFrame.IsMaximized and WorldMapFrame:IsMaximized() or false
        local scale = WorldMapFrame:GetScale()
        -- the journal covers the map: when the map underneath goes somewhere else (the world map's own navigation), it steps aside
        if ns.JournalShown and ns.JournalShown() and ns.journalMapID and map ~= ns.journalMapID and not ns.internalNav and not ns.OpenMapAPI() then ns.HideJournal() end
        local ql = WorldMapFrame.QuestLog and WorldMapFrame.QuestLog.IsShown and WorldMapFrame.QuestLog:IsShown() or false
        if ql ~= lastQL then
            lastQL = ql
            if view and view:IsShown() then ns.RefreshMap() end -- the quest panel opened or closed: the view covers it or goes back to the map's width
        end
        if map ~= lastMap or zoom ~= lastZoom then
            lastMap, lastZoom = map, zoom
            if ns.RefreshEntrances then ns.RefreshEntrances() end
        elseif ns.QuestPinsStale and ns.QuestPinsStale() and ns.RefreshEntrances then
            ns.RefreshEntrances() -- the blue quest markers vanished while the map stayed open (with OpenMap): draw them again
        end
        if maxed ~= lastMax or scale ~= lastScale then
            lastMax, lastScale = maxed, scale
            resynced()
        end
    end)
    if WorldMapFrame:IsShown() then snapshot() end
end
ns.HookMap = hookMap

-- Only our own frame trees may participate in controller navigation.
function ns.EnsureView() -- (the journal needs the header, which is built with the dungeon view)
    if not view then buildView() end
end
function ns.ToggleDungeonList()
    dungeonList = dungeonList or buildDungeonList()
    dungeonList:SetShown(not dungeonList:IsShown())
end
function ns.ControllerViewRoots() return { view, crumbs, dungeonList, ns.Shell and ns.Shell.frame } end
function ns.ControllerToggleSide() ns.SetSideMode(sideMode() == "hidden" and "side" or "hidden") end

function ns.ControllerSidebarRoot() return panel end
function ns.ControllerMapRoot() return view end
function ns.ControllerSetSection(section)
    if section == "sidebar" and sideMode() == "hidden" then ns.SetSideMode("side", true)
    elseif section == "map" and sideMode() == "wide" then ns.SetSideMode("side", true) end
end

function ns.ControllerModal() return dungeonList end
function ns.ControllerZoom(factor,x,y) zoomAt(factor,x,y) end
-- Scroll the map by (dx, dy) view units (positive: the view moves right / down), kept inside the art. No-op while the whole map fits.
function ns.ControllerPan(dx,dy)
    if not (state.floor and canPan()) then return end
    zoom.x, zoom.y = zoom.x - dx, zoom.y + dy
    clampPan()
    relayout()
end
function ns.ControllerMapRect()
    local s=view:GetEffectiveScale()
    return view:GetLeft()*s,view:GetBottom()*s,(view:GetWidth()-reserved())*s,view:GetHeight()*s
end
