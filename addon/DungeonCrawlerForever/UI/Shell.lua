-- The frame of the dungeon window (D-109): a bronze header with the dungeon picker and the tabs (Map | Bosses | Quests | Highscore | Settings), the tool row and the
-- footer of the Map tab, and the Settings page. It sits around the map (View.lua gives the map what is left), and reads the page from the view's state
-- (state.page: nil = Map, "bosses", "quests", "records", "settings"), so the tabs can never disagree with what is shown.
-- Blizzard's own textures and fonts only; where an atlas is missing a plain colour takes its place.
local _, ns = ...
local Shell = {}
ns.Shell = Shell

local HEAD_H, TOOLS_H, FOOT_H = 44, 34, 30
local DEV_BW = 104 -- width of a button in the developer strip
Shell.HEAD_H, Shell.TOOLS_H, Shell.FOOT_H = HEAD_H, TOOLS_H, FOOT_H

local DARK = { 0.078, 0.067, 0.05, 1 }
local DARK2 = { 0.098, 0.086, 0.066, 1 }
local LINE = { 0.26, 0.21, 0.14, 1 }
local BRONZE = { 0.66, 0.51, 0.25, 1 }
local GOLD = { 1, 0.82, 0, 1 }
local DIM = { 0.58, 0.54, 0.46, 1 }
local TEXT = { 0.91, 0.88, 0.82, 1 }

local frame, header, tools, foot, pane, menu, state, view, journalFrame, dev
local journalSettings = false -- the Settings tab while the journal is the page behind the header
local tabButtons, chips = {}, {}
local PAGES = { { key = "journal", label = "Journal" }, { key = "map", label = "Map" }, { key = "bosses", label = "Bosses" }, { key = "quests", label = "Quests" },
    { key = "records", label = "Highscore" }, { key = "settings", label = "Settings" } }

local function hasAtlas(name) return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil end

local function color(tex, c) tex:SetColorTexture(c[1], c[2], c[3], c[4] or 1) end

-- a flat rectangle with a one pixel edge
local function box(parent, fill, edge, level)
    local f = CreateFrame("Frame", nil, parent)
    if level then f:SetFrameLevel(level) end
    f.fill = f:CreateTexture(nil, "BACKGROUND")
    f.fill:SetAllPoints()
    color(f.fill, fill)
    f.edges = {}
    for i = 1, 4 do
        local t = f:CreateTexture(nil, "BORDER")
        color(t, edge)
        f.edges[i] = t
    end
    f.edges[1]:SetPoint("TOPLEFT"); f.edges[1]:SetPoint("TOPRIGHT"); f.edges[1]:SetHeight(1)
    f.edges[2]:SetPoint("BOTTOMLEFT"); f.edges[2]:SetPoint("BOTTOMRIGHT"); f.edges[2]:SetHeight(1)
    f.edges[3]:SetPoint("TOPLEFT"); f.edges[3]:SetPoint("BOTTOMLEFT"); f.edges[3]:SetWidth(1)
    f.edges[4]:SetPoint("TOPRIGHT"); f.edges[4]:SetPoint("BOTTOMRIGHT"); f.edges[4]:SetWidth(1)
    return f
end

local function tip(owner, title, text, anchor)
    owner:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, anchor or "ANCHOR_BOTTOM")
        GameTooltip:SetText(type(title) == "function" and title() or title)
        local t = type(text) == "function" and text() or text
        if t and t ~= "" then GameTooltip:AddLine(t, 1, 1, 1, true) end
        GameTooltip:Show()
    end)
    owner:HookScript("OnLeave", GameTooltip_Hide)
end

-- A tick box with a label: one control for the chips of the tool row and the options of the Settings page. `get` says whether it is ticked.
local function check(parent, label, size)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(size or 22)
    b.box = b:CreateTexture(nil, "ARTWORK")
    b.box:SetSize(16, 16)
    b.box:SetPoint("LEFT", 0, 0)
    if hasAtlas("checkbox-minimal") then b.box:SetAtlas("checkbox-minimal") else b.box:SetColorTexture(0.05, 0.04, 0.03, 1) end
    b.tick = b:CreateTexture(nil, "OVERLAY")
    b.tick:SetSize(16, 16)
    b.tick:SetPoint("CENTER", b.box)
    if hasAtlas("checkmark-minimal") then b.tick:SetAtlas("checkmark-minimal") else b.tick:SetColorTexture(1, 0.82, 0, 1); b.tick:SetSize(8, 8) end
    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.label:SetPoint("LEFT", b.box, "RIGHT", 7, 0)
    b.label:SetText(label)
    b.glow = b:CreateTexture(nil, "BACKGROUND")
    b.glow:SetPoint("TOPLEFT", b.box, "TOPLEFT", -3, 3)
    b.glow:SetPoint("BOTTOMRIGHT", b.box, "BOTTOMRIGHT", 3, -3)
    b.glow:SetColorTexture(1, 0.82, 0, 0.18)
    b.glow:Hide()
    -- states: normal, hover (white label, glow round the box), pressed (box darker, label one pixel down), ticked (gold tick, bright label)
    b.Paint = function(self)
        local c = self.checked and TEXT or DIM
        if self.over then c = { 1, 1, 1 } end
        self.label:SetTextColor(c[1], c[2], c[3])
        self.glow:SetShown(self.over and true or false)
        self.box:SetVertexColor(self.down and 0.6 or 1, self.down and 0.6 or 1, self.down and 0.6 or 1)
        self.label:ClearAllPoints()
        self.label:SetPoint("LEFT", self.box, "RIGHT", 7, self.down and -1 or 0)
    end
    b.SetChecked = function(self, on)
        self.checked = on and true or false
        self.tick:SetShown(self.checked)
        self:Paint()
    end
    b:SetScript("OnEnter", function(self) self.over = true; self:Paint() end)
    b:SetScript("OnLeave", function(self) self.over, self.down = false, false; self:Paint() end)
    b:SetScript("OnMouseDown", function(self) self.down = true; self:Paint() end)
    b:SetScript("OnMouseUp", function(self) self.down = false; self:Paint() end)
    b:SetChecked(false)
    return b
end

-- Drop-down menu --------------------------------------------------------------------------------------------------------------------
-- entries = { { text, checked, onClick }, ... }; one menu at a time, closed by a click anywhere else or by choosing.
function Shell.CloseMenu()
    if menu then menu:Hide(); menu.catcher:Hide() end
end

function Shell.OpenMenu(owner, entries, width)
    if not frame then return end
    if not menu then
        menu = box(frame, { 0.07, 0.06, 0.045, 0.98 }, BRONZE, frame:GetFrameLevel() + 40)
        menu:EnableMouse(true)
        menu.rows = {}
        menu.catcher = CreateFrame("Button", nil, frame)
        menu.catcher:SetAllPoints(frame)
        menu.catcher:SetFrameLevel(frame:GetFrameLevel() + 30)
        menu.catcher:SetScript("OnClick", Shell.CloseMenu)
        menu.catcher.controllerSkip = true
        menu:Hide()
        menu.catcher:Hide()
    end
    local W = math.max(width or 160, 120)
    for _, e in ipairs(entries) do W = math.max(W, ns.Kit.Measure("GameFontHighlight", e.text or "") + 40) end
    for i, e in ipairs(entries) do
        local r = menu.rows[i]
        if not r then
            r = CreateFrame("Button", nil, menu)
            r:SetHeight(22)
            r.hl = r:CreateTexture(nil, "BACKGROUND")
            r.hl:SetAllPoints()
            r.hl:SetColorTexture(1, 0.82, 0, 0.14)
            r.hl:Hide()
            r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            r.text:SetPoint("LEFT", 22, 0)
            r.text:SetPoint("RIGHT", -8, 0)
            r.text:SetJustifyH("LEFT")
            r.dot = r:CreateTexture(nil, "OVERLAY")
            r.dot:SetSize(8, 8)
            r.dot:SetPoint("LEFT", 8, 0)
            r.dot:SetColorTexture(1, 0.82, 0, 1)
            r:SetScript("OnEnter", function(self) self.hl:Show() end)
            r:SetScript("OnLeave", function(self) self.hl:Hide() end)
            r:SetScript("OnClick", function(self)
                Shell.CloseMenu()
                if self.onClick then self.onClick() end
            end)
            menu.rows[i] = r
        end
        r.onClick = e.onClick
        r.text:SetText(e.text)
        r.text:SetTextColor(e.checked and 1 or 0.91, e.checked and 0.82 or 0.88, e.checked and 0 or 0.82)
        r.dot:SetShown(e.checked and true or false)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", menu, "TOPLEFT", 2, -2 - (i - 1) * 22)
        r:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -2, -2 - (i - 1) * 22)
        r:Show()
    end
    for i = #entries + 1, #menu.rows do menu.rows[i]:Hide() end
    menu:SetSize(W, #entries * 22 + 4)
    menu:ClearAllPoints()
    menu:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2)
    menu.catcher:Show()
    menu:Show()
end

-- the width a drop-down needs for its text (and the arrow), between a minimum and a maximum
function Shell.FitDropdown(b, text, minW, maxW)
    local w = ns.Kit.Measure("GameFontHighlight", text or "") + 38
    b:SetWidth(math.max(minW or 130, math.min(maxW or 420, w)))
end

local function dropdown(parent, w)
    local b = box(parent, { 0.04, 0.035, 0.025, 1 }, { 0.38, 0.30, 0.18, 1 }, parent:GetFrameLevel() + 1)
    b:SetSize(w, 24)
    b.click = CreateFrame("Button", nil, b)
    b.click:SetAllPoints()
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    b.text:SetPoint("LEFT", 8, 0)
    b.text:SetPoint("RIGHT", -22, 0)
    b.text:SetJustifyH("LEFT")
    b.text:SetWordWrap(false) -- one line: the drop-down is as wide as its text (Shell.FitDropdown), never two lines in a box that does not grow
    b.arrow = b:CreateTexture(nil, "OVERLAY")
    b.arrow:SetSize(14, 14)
    b.arrow:SetPoint("RIGHT", -4, -1)
    b.arrow:SetTexture("Interface\\Buttons\\Arrow-Down-Up")
    b.Paint = function(self)
        local over, down = self.over, self.down
        self.text:SetTextColor(over and 1 or 0.91, over and 1 or 0.88, over and 1 or 0.82)
        for _, e in ipairs(self.edges) do
            if over then e:SetColorTexture(1, 0.82, 0, 0.9) else e:SetColorTexture(0.38, 0.30, 0.18, 1) end
        end
        if down then self.fill:SetColorTexture(0.02, 0.018, 0.012, 1) else self.fill:SetColorTexture(0.04, 0.035, 0.025, 1) end
    end
    b.click:SetScript("OnEnter", function() b.over = true; b:Paint() end)
    b.click:SetScript("OnLeave", function() b.over, b.down = false, false; b:Paint() end)
    b.click:SetScript("OnMouseDown", function() b.down = true; b:Paint() end)
    b.click:SetScript("OnMouseUp", function() b.down = false; b:Paint() end)
    return b
end

-- A red button from the game's own button pieces (atlas 128-RedButton): normal, hover, pressed, disabled. A client without the atlas gets the stock template.
local RED = "128-RedButton"
local function redButton(parent, w, h, label)
    if not (hasAtlas(RED .. "-Left") and hasAtlas("_" .. RED .. "-Center") and hasAtlas(RED .. "-Right")) then
        local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
        b:SetSize(w, h)
        b:SetText(label)
        return b
    end
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    b.left = b:CreateTexture(nil, "BACKGROUND")
    b.mid = b:CreateTexture(nil, "BACKGROUND")
    b.right = b:CreateTexture(nil, "BACKGROUND")
    local li, ri = C_Texture.GetAtlasInfo(RED .. "-Left"), C_Texture.GetAtlasInfo(RED .. "-Right")
    local lw = li and li.width and li.height and (li.width * h / li.height) or 24
    local rw = ri and ri.width and ri.height and (ri.width * h / ri.height) or 24
    b.left:SetPoint("TOPLEFT"); b.left:SetPoint("BOTTOMLEFT"); b.left:SetWidth(lw)
    b.right:SetPoint("TOPRIGHT"); b.right:SetPoint("BOTTOMRIGHT"); b.right:SetWidth(rw)
    b.mid:SetPoint("TOPLEFT", b.left, "TOPRIGHT"); b.mid:SetPoint("BOTTOMRIGHT", b.right, "BOTTOMLEFT")
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.text:SetPoint("CENTER", 0, 0)
    b.text:SetText(label)
    if hasAtlas(RED .. "-Highlight") then b:SetHighlightAtlas(RED .. "-Highlight", "ADD") end
    function b:Paint()
        local suffix = ""
        if not self:IsEnabled() then suffix = "-Disabled" elseif self.down then suffix = "-Pressed" end
        local function pick(name) return hasAtlas(name .. suffix) and (name .. suffix) or name end
        self.left:SetAtlas(pick(RED .. "-Left"))
        self.mid:SetAtlas(pick("_" .. RED .. "-Center"))
        self.right:SetAtlas(pick(RED .. "-Right"))
        self.text:ClearAllPoints()
        self.text:SetPoint("CENTER", 0, self.down and -1 or 0)
        local g = self:IsEnabled() and 1 or 0.5
        self.text:SetTextColor(g, 0.82 * g, 0)
    end
    b.SetText = function(self, t) self.text:SetText(t) end
    b:SetScript("OnMouseDown", function(self) self.down = true; self:Paint() end)
    b:SetScript("OnMouseUp", function(self) self.down = false; self:Paint() end)
    b:SetScript("OnLeave", function(self) self.down = false; self:Paint() end)
    b:SetScript("OnEnable", b.Paint)
    b:SetScript("OnDisable", b.Paint)
    b:Paint()
    return b
end
Shell.RedButton = redButton

-- Build -------------------------------------------------------------------------------------------------------------------------------

local function stub(what)
    ns.Print(what .. " is not available yet: the locator that finds where you are inside a dungeon is still being researched.")
end

local function buildHeader()
    header = CreateFrame("Frame", nil, frame)
    header:SetPoint("TOPLEFT"); header:SetPoint("TOPRIGHT")
    header:SetHeight(HEAD_H)
    header:SetFrameLevel(frame:GetFrameLevel() + 1)
    header:EnableMouse(true)
    header.bg = header:CreateTexture(nil, "BACKGROUND")
    header.bg:SetAllPoints()
    header.bg:SetColorTexture(0.30, 0.21, 0.11, 1)
    if header.bg.SetGradient and CreateColor then
        pcall(header.bg.SetGradient, header.bg, "VERTICAL", CreateColor(0.17, 0.115, 0.06, 1), CreateColor(0.40, 0.29, 0.15, 1)) -- bottom darker, top lighter
    end
    header.shine = header:CreateTexture(nil, "BORDER")
    header.shine:SetPoint("TOPLEFT"); header.shine:SetPoint("TOPRIGHT"); header.shine:SetHeight(1)
    header.shine:SetColorTexture(1, 0.9, 0.6, 0.28)
    header.line = header:CreateTexture(nil, "ARTWORK")
    header.line:SetPoint("BOTTOMLEFT"); header.line:SetPoint("BOTTOMRIGHT"); header.line:SetHeight(2)
    color(header.line, BRONZE)

    local d = CreateFrame("Button", nil, header)
    d:SetPoint("LEFT", 14, 0)
    d:SetHeight(HEAD_H - 6)
    d.label = d:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    d.label:SetPoint("LEFT")
    d.label:SetWordWrap(false)
    d.label:SetTextColor(1, 0.82, 0)
    d.arrow = d:CreateTexture(nil, "OVERLAY")
    d.arrow:SetSize(16, 16)
    d.arrow:SetPoint("LEFT", d.label, "RIGHT", 4, -1)
    d.arrow:SetTexture("Interface\\Buttons\\Arrow-Down-Up")
    d:SetScript("OnEnter", function(self) self.label:SetTextColor(1, 1, 1) end)
    d:SetScript("OnLeave", function(self) self.label:SetTextColor(1, 0.82, 0); self.label:SetPoint("LEFT") end)
    d:SetScript("OnMouseDown", function(self) self.label:SetPoint("LEFT", 0, -1) end)
    d:SetScript("OnMouseUp", function(self) self.label:SetPoint("LEFT", 0, 0) end)
    d:SetScript("OnClick", function() if ns.ToggleDungeonList then ns.ToggleDungeonList() end end)
    tip(d, "Choose a dungeon", "Another dungeon or raid, or the list of all of them.", "ANCHOR_BOTTOMRIGHT")
    header.dungeon = d

    for _, p in ipairs(PAGES) do
        local b = CreateFrame("Button", nil, header)
        b:SetHeight(HEAD_H - 8)
        b.key = p.key
        b.controllerFocusAnchor = true
        b.back = b:CreateTexture(nil, "BACKGROUND")
        b.back:SetAllPoints()
        color(b.back, DARK)
        b.back:Hide()
        b.under = b:CreateTexture(nil, "ARTWORK")
        b.under:SetPoint("BOTTOMLEFT", 4, 0); b.under:SetPoint("BOTTOMRIGHT", -4, 0); b.under:SetHeight(2)
        color(b.under, GOLD)
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        b.text:SetPoint("CENTER", 0, 1)
        b.hover = b:CreateTexture(nil, "BORDER")
        b.hover:SetPoint("TOPLEFT", 2, -2); b.hover:SetPoint("BOTTOMRIGHT", -2, 0)
        b.hover:SetColorTexture(1, 0.9, 0.6, 0.10)
        b.hover:Hide()
        -- states: normal (muted gold), hover (white, light patch), pressed (one pixel down, darker patch), selected (gold on the dark of the page, gold line below)
        b.Paint = function(self)
            if self.on then
                self.text:SetTextColor(1, 0.82, 0)
            elseif self.over then
                self.text:SetTextColor(1, 1, 1)
            else
                self.text:SetTextColor(0.85, 0.78, 0.6)
            end
            self.hover:SetShown(self.over and not self.on and true or false)
            if self.down then self.hover:SetColorTexture(0, 0, 0, 0.28); self.hover:Show() else self.hover:SetColorTexture(1, 0.9, 0.6, 0.10) end
            self.text:ClearAllPoints()
            self.text:SetPoint("CENTER", 0, self.down and 0 or 1)
        end
        b:SetScript("OnEnter", function(self) self.over = true; self:Paint() end)
        b:SetScript("OnLeave", function(self) self.over, self.down = false, false; self:Paint() end)
        b:SetScript("OnMouseDown", function(self) self.down = true; self:Paint() end)
        b:SetScript("OnMouseUp", function(self) self.down = false; self:Paint() end)
        b.SetSelected = function(self, on)
            self.on = on and true or false
            self.back:SetShown(self.on)
            self.under:SetShown(self.on)
            self:Paint()
        end
        b:SetScript("OnClick", function(self)
            Shell.CloseMenu()
            if self.key == "journal" then
                journalSettings = false
                if not (journalFrame and journalFrame:IsShown()) then ns.ShowJournal() else Shell.RefreshJournal() end
            elseif journalFrame and journalFrame:IsShown() and self.key == "settings" then -- the options page over the journal
                journalSettings = true
                Shell.RefreshJournal()
            elseif journalFrame and journalFrame:IsShown() then -- from the journal back to the dungeon you had open, on that tab
                state.pendingPage = self.key ~= "map" and self.key or nil
                ns.ShowInstance(state.instanceID, state.diff, true, state.wing)
            else
                ns.SetPage(self.key)
            end
        end)
        tabButtons[p.key] = b
    end
end

function Shell.WingName(w) return w.name:match("%- (.+)$") or w.name:match("^(%a+)") or w.name end

local function buildTools()
    tools = CreateFrame("Frame", nil, frame)
    tools:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -HEAD_H)
    tools:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -HEAD_H)
    tools:SetHeight(TOOLS_H)
    tools:SetFrameLevel(frame:GetFrameLevel() + 1)
    tools:EnableMouse(true)
    tools.bg = tools:CreateTexture(nil, "BACKGROUND")
    tools.bg:SetAllPoints()
    color(tools.bg, DARK2)
    tools.line = tools:CreateTexture(nil, "ARTWORK")
    tools.line:SetPoint("BOTTOMLEFT"); tools.line:SetPoint("BOTTOMRIGHT"); tools.line:SetHeight(1)
    color(tools.line, LINE)

    -- map style: ticked = the painted ("illustrated") map; only where the dungeon also has a stitched one (D-108)
    chips.style = check(tools, "In-game map")
    chips.style:SetScript("OnClick", function()
        local id = state.instanceID
        if not id then return end
        ns.SetMapStyle(ns.StitchedActive(id) and "painted" or "stitched")
        if ns.editing then
            ns.Print(ns.StitchedActive(id) and "Editing the stitched map: positions are recorded on it, separate from the painted map's." or "Editing the painted map.")
        end
    end)
    tip(chips.style, "In-game map", function()
        return ns.StitchedActive(state.instanceID) and "On: the map built from the game's own minimap tiles. Boss and marker positions carried over from the illustrated map are approximate; edit mode records positions of its own for this style. Untick it for the illustrated map."
            or "Off: the illustrated map. Tick it for the map built from the game's own minimap tiles."
    end)

    chips.route = check(tools, "Suggested route")
    chips.route:SetScript("OnClick", function()
        if ns.SetRouteShown then ns.SetRouteShown(not ns.RouteVisible()) end
        ns.RefreshMap()
    end)
    tip(chips.route, "Suggested route", "The route through the bosses, in the order most groups take them.")

    -- the quest markers on the map (the blue ! and yellow ?)
    chips.quests = check(tools, "Quest markers")
    chips.quests:SetScript("OnClick", function()
        DungeonMapDB.questMarkersHidden = not DungeonMapDB.questMarkersHidden
        ns.RefreshMap()
    end)
    tip(chips.quests, "Quest markers", "The blue ! where a quest starts and the yellow ? where you hand it in.")

    -- a dungeon with more than one route (the living and the undead side ...): which one the map shows
    tools.variant = dropdown(tools, 170)
    tools.variant.click:SetScript("OnClick", function()
        local inst, wing = state.instanceID, state.wing
        local list, active = ns.RouteVariants(inst, wing), ns.RouteActive(inst, wing)
        local entries = {}
        for _, v in ipairs(list) do
            entries[#entries + 1] = { text = v.label, checked = v.name == active, onClick = function()
                if v.name == ns.ROUTE_FULL and ns.RouteTool() then ns.Print("The Full run shows all the routes together and cannot be drawn: pick one route to draw.") return end
                ns.RouteSelect(inst, wing, v.name, true)
                ns.RefreshMap()
            end }
        end
        Shell.OpenMenu(tools.variant, entries, tools.variant:GetWidth())
    end)
    tip(tools.variant.click, "Choose the route", "This dungeon has more than one route. The map switches by itself when you kill a boss that belongs to one of them.")

    -- your own route
    tools.edit = redButton(tools, 118, 22, "Edit route")
    tools.edit:SetScript("OnClick", function() if ns.RouteDrawStart then ns.RouteDrawStart() end end)
    tip(tools.edit, "Edit route", "Draw your own route: click the map to add points, a boss for a stop, a stairs or door marker for a step. Your route replaces the one that comes with the addon.")

    tools.floorLabel = tools:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    tools.floorLabel:SetTextColor(DIM[1], DIM[2], DIM[3])
    tools.floor = dropdown(tools, 190)
    tools.floor:SetPoint("RIGHT", tools, "RIGHT", -10, 0)
    tools.floorLabel:SetPoint("RIGHT", tools.floor, "LEFT", -8, 0)
    -- wing of a multi-wing dungeon (Scarlet Monastery, Dire Maul, Blackrock Spire): a drop-down beside the floor one, left of it
    tools.wingLabel = tools:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    tools.wingLabel:SetTextColor(DIM[1], DIM[2], DIM[3])
    tools.wing = dropdown(tools, 120)
    tools.wing.click:SetScript("OnClick", function()
        local wings = ns.GetWings(state.instanceID)
        if not wings or #wings < 2 then return end
        local entries = {}
        for _, w in ipairs(wings) do
            entries[#entries + 1] = { text = Shell.WingName(w), checked = (w.wing == state.wing), onClick = function()
                state.wing, state.selected, state.floorIndex = w.wing, nil, 1
                DungeonMapDB.lastWing = DungeonMapDB.lastWing or {}
                DungeonMapDB.lastWing[state.instanceID] = w.wing
                ns.RefreshMap()
            end }
        end
        Shell.OpenMenu(tools.wing, entries, tools.wing:GetWidth())
    end)
    tip(tools.wing.click, "Wing", "This dungeon is made of several wings. Pick the one to show; the floors below belong to it.")
    tools.floor.click:SetScript("OnClick", function()
        local floors = ns.GetFloors(state.instanceID, state.wing) or {}
        if #floors < 2 then return end
        local entries = {}
        for i, fl in ipairs(floors) do
            entries[#entries + 1] = { text = fl.name or ("Floor " .. i), checked = (i == state.floorIndex and not state.overview), onClick = function()
                if state.overview then ns.SetOverview(false) end
                state.floorIndex = i
                ns.RefreshMap()
            end }
        end
        Shell.OpenMenu(tools.floor, entries, tools.floor:GetWidth())
    end)
end

local function buildDev()
    dev = CreateFrame("Frame", nil, frame)
    dev:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -(HEAD_H + TOOLS_H))
    dev:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -(HEAD_H + TOOLS_H))
    dev:SetHeight(60)
    dev:SetFrameLevel(frame:GetFrameLevel() + 1)
    dev:EnableMouse(true)
    dev.bg = dev:CreateTexture(nil, "BACKGROUND")
    dev.bg:SetAllPoints()
    dev.bg:SetColorTexture(0.145, 0.085, 0.165, 1)
    dev.line = dev:CreateTexture(nil, "ARTWORK")
    dev.line:SetPoint("BOTTOMLEFT"); dev.line:SetPoint("BOTTOMRIGHT"); dev.line:SetHeight(1)
    dev.line:SetColorTexture(0.42, 0.27, 0.48, 1)
    dev.tag = dev:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    dev.tag:SetPoint("TOPLEFT", 12, -8)
    dev.tag:SetText("DEVELOPER")
    dev.tag:SetTextColor(0.85, 0.6, 1)
    dev.banner = dev:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    dev.banner:SetPoint("LEFT", dev.tag, "RIGHT", 14, 0)
    dev.banner:SetPoint("RIGHT", dev, "RIGHT", -12, 0)
    dev.banner:SetJustifyH("LEFT")
    dev.banner:SetWordWrap(false)
    dev:Hide()
end

-- Called by the map on every refresh while it is in edit mode: the buttons that choose what a click places live in the strip, the banner above them.
function Shell.PlaceDev(buttons, text, c, showBanner)
    if not dev then return end
    local on = ns.editing and (state.page == nil)
    dev:SetShown(on and true or false)
    if not on then return end
    dev:SetHeight(Shell.DevHeight())
    dev.banner:SetText(showBanner and text or "")
    if c then dev.banner:SetTextColor(c[1], c[2], c[3]) end
    local W = math.max(frame:GetWidth() or 0, 600)
    local perRow = math.max(1, math.floor((W - 28) / (DEV_BW + 3)))
    for i, b in ipairs(buttons) do
        if b:GetParent() ~= dev then b:SetParent(dev) end
        b:ClearAllPoints()
        b:SetSize(DEV_BW, 22)
        local row, col = math.floor((i - 1) / perRow), (i - 1) % perRow
        b:SetPoint("TOPLEFT", dev, "TOPLEFT", 12 + col * (DEV_BW + 3), -(30 + row * 26))
    end
end

local function buildFooter()
    foot = CreateFrame("Frame", nil, frame)
    foot:SetPoint("BOTTOMLEFT"); foot:SetPoint("BOTTOMRIGHT")
    foot:SetHeight(FOOT_H)
    foot:SetFrameLevel(frame:GetFrameLevel() + 1)
    foot:EnableMouse(true)
    foot.bg = foot:CreateTexture(nil, "BACKGROUND")
    foot.bg:SetAllPoints()
    color(foot.bg, DARK2)
    foot.line = foot:CreateTexture(nil, "ARTWORK")
    foot.line:SetPoint("TOPLEFT"); foot.line:SetPoint("TOPRIGHT"); foot.line:SetHeight(1)
    color(foot.line, LINE)
    foot.dot = foot:CreateTexture(nil, "OVERLAY")
    foot.dot:SetSize(9, 9)
    foot.dot:SetPoint("LEFT", 12, 0)
    foot.dot:SetTexture("Interface\\Buttons\\WHITE8x8")
    foot.text = foot:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    foot.text:SetPoint("LEFT", foot.dot, "RIGHT", 8, 0)
    foot.text:SetJustifyH("LEFT")

    -- "where am I": the buttons are here ahead of the locator (D-106); they say so when pressed
    local function red(label, tipText, what)
        local b = redButton(foot, 112, 22, label)
        b:SetScript("OnClick", function() stub(what) end)
        tip(b, label, tipText, "ANCHOR_TOP")
        return b
    end
    foot.find = red("Find me", "Centre the map on where you are.", "Find me")
    foot.find:SetPoint("RIGHT", foot, "RIGHT", -10, 0)
    foot.where = red("Show location", "Mark where you are on the map.", "Show location")
    foot.where:SetPoint("RIGHT", foot.find, "LEFT", -6, 0)
end

-- Settings page -----------------------------------------------------------------------------------------------------------------------
-- The options that matter while the map is open. Every row reads and writes the same DungeonMapDB key as the game's own options page (Esc > Options > AddOns),
-- which stays the place for the rest (More options...).
local SECTIONS = {
    { title = "Opening the window", items = {
        { "autoOpen", "Open the map when I enter a dungeon", "Otherwise press the map key (or /dm) inside the dungeon.", false },
        { "hookWorldMap", "Map key shows the dungeon map inside a dungeon", "Inside an instance the normal map key opens the dungeon map instead of the world map.", true },
        { "openFullscreen", "Open dungeon maps in the full-size map", "Off: the map keeps the size it has, small or full.", false },
        { "showMinimapButton", "Show a minimap button for the journal", "Left click opens the dungeon journal, right click the options.", true, "UpdateMinimapButton" },
    } },
    { title = "Window", items = {
        { "bossRail", "Keep the boss panel open beside the map", "Off: the panel with the boss, its abilities and loot opens when you click a boss on the map. The Bosses tab shows it full size.", false },
        { "showFloorStrip", "Show the floor strip", "Small pictures of every floor on the left edge of the map of a multi-floor dungeon.", true },
        { "greyDefeated", "Grey out defeated bosses", "Defeated bosses get a checkmark either way.", true },
        { "markRares", "Mark rare bosses", "A silver border on the map and a (rare) tag in the list.", true },
        { "showDropRates", "Show loot drop chances", "The percentage next to each item, where known.", true },
    } },
    { title = "Map", items = {
        { "style", "Use the in-game maps", "Off: the illustrated maps. On: the maps built from the game's own minimap tiles, in the dungeons that have both.", false },
        { "routesDefault", "Show the dungeon route by default", "The route through the bosses, shown when the map opens.", true },
    } },
    { title = "Runs", items = {
        { "showSplits", "Show the time in dungeon window", "The run clock, with the time at each boss compared with your best run.", true },
        { "lootReminder", "Remind me to loot bosses", "A message when you have not opened a boss after it died, in the higher level dungeons.", true },
        { "announceKills", "Print boss kill times in chat", "How long the fight took and your best time.", true },
        { "showClearTimes", "Show typical clear times", "How long a full clear usually takes, under the dungeon's level.", true },
    } },
}

local function optionOn(it)
    if it[1] == "style" then return DungeonMapDB.mapStyle == "stitched" end
    local v = DungeonMapDB[it[1]]
    if v == nil then return it[4] end
    return v and true or false
end

local function applyChange(it)
    if it[5] and ns[it[5]] then pcall(ns[it[5]]) end
    if ns.RefreshEntrances then pcall(ns.RefreshEntrances) end
    if ns.UpdateJournalButton then pcall(ns.UpdateJournalButton) end
    ns.RefreshMap()
end

local function buildSettings()
    pane = CreateFrame("Frame", nil, frame)
    pane:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -HEAD_H)
    pane:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    pane:SetFrameLevel(frame:GetFrameLevel() + 2)
    pane:EnableMouse(true)
    pane.bg = pane:CreateTexture(nil, "BACKGROUND")
    pane.bg:SetAllPoints()
    color(pane.bg, DARK)
    pane.scroll = CreateFrame("ScrollFrame", nil, pane, "UIPanelScrollFrameTemplate")
    ns.Kit.ScrollBar(pane.scroll)
    pane.scroll:SetPoint("TOPLEFT", 0, -6)
    pane.scroll:SetPoint("BOTTOMRIGHT", -26, 6)
    pane.content = CreateFrame("Frame", nil, pane.scroll)
    pane.content:SetSize(10, 10)
    pane.scroll:SetScrollChild(pane.content)
    local c = pane.content
    c.note = c:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    c.note:SetPoint("TOPLEFT", 28, -14)
    c.note:SetText("A change applies at once and is remembered.")
    c.note:SetTextColor(DIM[1], DIM[2], DIM[3])
    c.more = redButton(c, 150, 24, "More options...")
    c.more:SetScript("OnClick", function() ns.OpenOptions() end)
    tip(c.more, "More options", "Opens the full options page in the game's settings: highscore sharing, entrance pins on the world map, keys.", "ANCHOR_TOP")
    c.heads, c.rows = {}, {}
    for si, sec in ipairs(SECTIONS) do
        local h = c:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        h:SetText(sec.title)
        h:SetTextColor(1, 0.82, 0)
        local rule = c:CreateTexture(nil, "ARTWORK")
        rule:SetHeight(1)
        color(rule, BRONZE)
        c.heads[si] = { text = h, rule = rule }
        c.rows[si] = {}
        for ii, it in ipairs(sec.items) do
            local r = check(c, it[2], 22)
            r.label:SetFontObject("GameFontHighlight")
            r.desc = c:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            r.desc:SetText(it[3])
            r.desc:SetTextColor(DIM[1], DIM[2], DIM[3])
            r.desc:SetJustifyH("LEFT")
            r.desc:SetWordWrap(true)
            r.item = it
            r:SetScript("OnClick", function(self)
                local on = not optionOn(self.item)
                if self.item[1] == "style" then
                    DungeonMapDB.mapStyle = on and "stitched" or "painted"
                else
                    DungeonMapDB[self.item[1]] = on
                end
                applyChange(self.item)
                Shell.RefreshSettings()
            end)
            c.rows[si][ii] = r
        end
    end
end

-- two columns when the window is wide, one when it is narrow
function Shell.RefreshSettings()
    if not (pane and pane:IsShown()) then return end
    local c = pane.content
    local W = math.max(pane:GetWidth(), frame:GetWidth()) - 26
    local cols = W >= 760 and 2 or 1
    local colW = math.floor((W - 56 - (cols - 1) * 36) / cols)
    c:SetWidth(W)
    local ys, x = {}, {}
    for i = 1, cols do ys[i] = 44; x[i] = 28 + (i - 1) * (colW + 36) end
    for si, sec in ipairs(SECTIONS) do
        local col = 1
        for i = 2, cols do if ys[i] < ys[col] then col = i end end
        local h = c.heads[si]
        h.text:ClearAllPoints()
        h.text:SetPoint("TOPLEFT", c, "TOPLEFT", x[col], -ys[col])
        h.rule:ClearAllPoints()
        h.rule:SetPoint("TOPLEFT", c, "TOPLEFT", x[col], -(ys[col] + 24))
        h.rule:SetWidth(colW)
        ys[col] = ys[col] + 32
        for ii, it in ipairs(sec.items) do
            local r = c.rows[si][ii]
            r:SetChecked(optionOn(it))
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", c, "TOPLEFT", x[col], -ys[col])
            r:SetWidth(colW)
            r.desc:ClearAllPoints()
            r.desc:SetPoint("TOPLEFT", c, "TOPLEFT", x[col] + 23, -(ys[col] + 22))
            r.desc:SetWidth(colW - 24)
            local dh = math.max(12, r.desc:GetStringHeight() or 12)
            ys[col] = ys[col] + 26 + dh + 8
        end
        ys[col] = ys[col] + 14
    end
    local bottom = math.max(ys[1], ys[2] or 0)
    c.more:ClearAllPoints()
    c.more:SetPoint("TOPLEFT", c, "TOPLEFT", 28, -bottom)
    c:SetHeight(bottom + 44)
end

function Shell.Build(v, container)
    if frame then return end
    view = v
    state = ns.GetState()
    frame = CreateFrame("Frame", nil, WorldMapFrame)
    frame:SetAllPoints(container)
    local order = { "BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "FULLSCREEN", "FULLSCREEN_DIALOG", "TOOLTIP" }
    local up = 5
    for i, name in ipairs(order) do if name == v:GetFrameStrata() then up = math.min(i + 1, 7) end end
    frame:SetFrameStrata(order[up]) -- one strata above the map: small frame levels, nothing of the map (or OpenMap) can be above it
    frame:SetFrameLevel(10)
    frame:SetShown(v:IsShown())
    v:HookScript("OnShow", function() frame:Show() end)
    v:HookScript("OnHide", function() frame:Hide(); Shell.CloseMenu() end)
    Shell.frame = frame
    buildHeader()
    buildTools()
    buildDev()
    buildFooter()
    buildSettings()
    pane:Hide()
    pane:SetScript("OnShow", Shell.RefreshSettings)
    Shell.dungeonButton = header.dungeon
end

-- The journal (every dungeon and raid as cards, UI/Journal.lua) is the first tab: its page opens under the same header.
function Shell.AttachJournal(jf)
    if journalFrame == jf then return end
    journalFrame = jf
    jf:HookScript("OnShow", function() if frame then frame:Show(); Shell.RefreshJournal() end end)
    jf:HookScript("OnHide", function()
        journalSettings = false
        if frame and not (view and view:IsShown()) then frame:Hide(); Shell.CloseMenu(); if pane then pane:Hide() end end
    end)
end

-- Layout and content -----------------------------------------------------------------------------------------------------------------

-- the map gets what is left: below the header (and the tool row on the Map tab), above the footer
-- the developer strip under the tool row (edit mode): what to place, and the banner that says what a click does
function Shell.DevHeight()
    if not (ns.editing and view and view.kindButtons and frame) then return 0 end
    local W = math.max(frame:GetWidth() or 0, 600)
    local perRow = math.max(1, math.floor((W - 28) / (DEV_BW + 3)))
    return 30 + math.ceil(#view.kindButtons / perRow) * 26 + 4
end

function Shell.Insets()
    local page = state and state.page
    local mapTab = page == nil
    return HEAD_H + (mapTab and (TOOLS_H + Shell.DevHeight()) or 0), mapTab and FOOT_H or 0
end

local lastTop, lastBottom
function Shell.Layout(container)
    if not (frame and view) then return end
    local top, bottom = Shell.Insets()
    local changed = lastTop and (top ~= lastTop or bottom ~= lastBottom)
    lastTop, lastBottom = top, bottom
    if changed and C_Timer and C_Timer.After then
        C_Timer.After(0, function() if view:IsShown() then ns.RefreshMap() end end) -- the map's new size is known a moment later: lay it out once more
    end
    view:ClearAllPoints()
    view:SetPoint("TOPLEFT", container, "TOPLEFT", 0, -top)
    view:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", 0, bottom)
end

local function place(widgets, owner, gap)
    local x = 12
    for _, w in ipairs(widgets) do
        if w:IsShown() then
            w:ClearAllPoints()
            w:SetPoint("LEFT", owner, "LEFT", x, 0)
            x = x + w:GetWidth() + (gap or 22)
        end
    end
end

-- The header: the dungeon (or "Dungeon Journal") and the tabs. `labels` = text per tab key (a tab without text is not shown), `selected` = the key shown.
function Shell.PlaceHeader(title, labels, selected, hasDungeon)
    -- small window (the small map): shorter tab labels, tighter tabs, a smaller title; the full-size map has room for everything
    local W = math.max(header:GetWidth() or 0, frame:GetWidth() or 0)
    local level = (W >= 1000 or W == 0) and 0 or (W >= 800 and 1 or 2)
    header.dungeon.label:SetFontObject(level == 2 and "GameFontNormalLarge" or "GameFontNormalHuge")
    header.dungeon.label:SetText(title)
    header.dungeon.arrow:SetShown(hasDungeon and true or false)
    header.dungeon:EnableMouse(hasDungeon and true or false)
    if level >= 1 then
        for k, v in pairs(labels) do labels[k] = v:gsub("%s*%(%d+%)$", "") end -- no counts
    end
    local tabPad = level == 0 and 34 or (level == 1 and 26 or 18)
    local tabsWidth, last = 0, nil
    for i = #PAGES, 1, -1 do
        local p = PAGES[i]
        local b = tabButtons[p.key]
        local label = labels[p.key]
        if label then
            b:Show()
            b.text:SetText(label)
            b:SetWidth(ns.Kit.Measure("GameFontNormal", label) + tabPad)
            b:ClearAllPoints()
            if last then b:SetPoint("BOTTOMRIGHT", last, "BOTTOMLEFT", -2, 0)
            else b:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", -12, 0) end
            b:SetSelected(selected == p.key)
            last = b
            tabsWidth = tabsWidth + b:GetWidth() + 2
        else
            b:Hide()
        end
    end
    local room = math.max(90, W - tabsWidth - 14 - 12 - 40 - 24)
    local tw = ns.Kit.Measure(level == 2 and "GameFontNormalLarge" or "GameFontNormalHuge", title or "")
    header.dungeon.label:SetWidth(math.min(tw + 2, room))
    header.dungeon:SetWidth(math.min(tw + 2, room) + (hasDungeon and 24 or 2))
end

-- the journal is up: the header names the dungeon you had open (its tabs take you back), the page under it is the journal's own
function Shell.RefreshJournal()
    if not (frame and journalFrame and journalFrame:IsShown()) then return end
    local id = state.instanceID
    local has = id and ns.Dungeons[id] and true or false
    local labels = { journal = "Journal", settings = "Settings" }
    if has then
        labels.map, labels.bosses = "Map", "Bosses"
        if ns.HasQuests and ns.HasQuests(id) then labels.quests = "Quests" end
        local okR, routes = pcall(ns.OfficialRoutes, id, state.wing)
        if okR and not ns.Dungeons[id].raid and #routes > 0 then labels.records = "Highscore" end
    end
    Shell.PlaceHeader("Dungeons and Raids", labels, journalSettings and "settings" or "journal", false)
    pane:SetShown(journalSettings)
    tools:Hide(); foot:Hide()
    if dev then dev:Hide() end
end

-- ctx = { id, tabs = { quests = label, records = label } (a tab is shown when it has an entry), floors, floorIndex }
function Shell.Refresh(ctx)
    if not frame then return end
    local id = ctx.id
    local page = state.page
    local dungeon = ns.Dungeons[id]
    local labels

    -- header: the dungeon, the tabs
    labels = { journal = "Journal", map = "Map", bosses = "Bosses", quests = ctx.tabs.quests, records = ctx.tabs.records, settings = "Settings" }
    Shell.PlaceHeader(ns.DungeonTitle(id, state.wing), labels, page or "map", true)

    -- tool row (Map tab)
    local mapTab = page == nil
    tools:SetShown(mapTab)
    foot:SetShown(mapTab)
    pane:SetShown(page == "settings")
    if mapTab then
        chips.style:SetShown(ns.HasStitched(id) and true or false)
        chips.style:SetChecked(ns.StitchedActive(id) and true or false)
        local ts = ns.RouteUI and ns.RouteUI.ToolState and ns.RouteUI.ToolState() or { idle = false, has = false, many = false, quests = false }
        chips.route:SetShown(ts.idle and ts.has and true or false)
        chips.route:SetChecked(ns.RouteVisible and ns.RouteVisible() or false)
        chips.quests:SetShown(ts.quests and true or false)
        chips.quests:SetChecked(not DungeonMapDB.questMarkersHidden)
        tools.variant:SetShown(ts.many and true or false)
        tools.edit:SetShown(ts.idle and DungeonMapDB.dev and true or false) -- drawing a route is a developer tool
        local floors = ctx.floors or {}
        local n = #floors
        local plain = (n > 0 and floors[n].combined) and n - 1 or n
        local fl = floors[ctx.floorIndex]
        local floorText = (fl and (fl.name or ("Floor " .. ctx.floorIndex))) or ""
        tools.floor.text:SetText(floorText)
        tools.floor.arrow:SetShown(n > 1)
        tools.floor:SetShown(n > 1) -- one floor: nothing to pick
        local wings = ns.GetWings(id)
        local wingInfo = wings and #wings > 1 and ns.WingInfo(id, state.wing)
        tools.wing:SetShown(wingInfo and true or false)
        local wingText = wingInfo and Shell.WingName(wingInfo) or ""
        tools.wing.text:SetText(wingText)
        local roomW = math.max(tools:GetWidth() or 0, frame:GetWidth() or 0)
        if roomW == 0 then roomW = 1200 end
        -- the row is laid out in steps, each one shorter, until the two groups fit: the floor count goes first, then the long labels, then the widths
        local STEPS = {
            { style = "In-game map", route = "Suggested route", quests = "Quest markers", floorLabel = true, floorMax = 0.45, variantMax = 260, editW = 118 },
            { style = "In-game map", route = "Suggested route", quests = "Quest markers", floorLabel = false, floorMax = 0.35, variantMax = 200, editW = 100 },
            { style = "In-game", route = "Route", quests = "Quests", floorLabel = false, floorMax = 0.3, variantMax = 160, editW = 88 },
            { style = "In-game", route = "Route", quests = "Quests", floorLabel = false, floorMax = 0.22, variantMax = 120, editW = 70 },
        }
        for si, step in ipairs(STEPS) do
            chips.style.label:SetText(step.style)
            chips.route.label:SetText(step.route)
            chips.quests.label:SetText(step.quests)
            chips.style:SetWidth(ns.Kit.Measure("GameFontNormal", step.style) + 30)
            chips.route:SetWidth(ns.Kit.Measure("GameFontNormal", step.route) + 30)
            chips.quests:SetWidth(ns.Kit.Measure("GameFontNormal", step.quests) + 30)
            if ts.many then
                tools.variant.text:SetText(ts.label or "Route")
                Shell.FitDropdown(tools.variant, ts.label or "Route", 100, step.variantMax)
            end
            tools.edit:SetWidth(step.editW)
            tools.edit:SetText(si >= 3 and "Edit" or (ts.editText or "Edit route"))
            Shell.FitDropdown(tools.floor, floorText, 100, math.max(100, roomW * step.floorMax))
            if wingInfo then Shell.FitDropdown(tools.wing, wingText, 90, math.max(90, roomW * step.floorMax)) end
            tools.floorLabel:SetText((step.floorLabel and n > 1) and "Floor" or "")
            tools.wingLabel:SetText((step.floorLabel and wingInfo) and "Wing" or "")
            local left, right = 12, 10 + tools.floor:GetWidth() + 24 + (tools.edit:IsShown() and tools.edit:GetWidth() or 0)
            for _, w in ipairs({ chips.style, chips.route, tools.variant, chips.quests }) do
                if w:IsShown() then left = left + w:GetWidth() + 22 end
            end
            if n <= 1 then right = right - tools.floor:GetWidth() - 24 end
            if tools.floorLabel:GetText() ~= "" then right = right + (tools.floorLabel:GetStringWidth() or 40) + 8 end
            if wingInfo then right = right + tools.wing:GetWidth() + 16 end
            if tools.wingLabel:GetText() ~= "" then right = right + (tools.wingLabel:GetStringWidth() or 40) + 8 end
            if left + right <= roomW or si == #STEPS then break end
        end
        -- right to left: floor, its label, wing, its label, then the edit button
        local prev, gap = nil, 10
        local function chain(w)
            if not w:IsShown() then return end
            w:ClearAllPoints()
            if prev then w:SetPoint("RIGHT", prev, "LEFT", -gap, 0) else w:SetPoint("RIGHT", tools, "RIGHT", -10, 0) end
            prev = w
        end
        tools.floorLabel:SetShown(tools.floorLabel:GetText() ~= "")
        tools.wingLabel:SetShown(tools.wingLabel:GetText() ~= "")
        chain(tools.floor); gap = 8; chain(tools.floorLabel); gap = 18; chain(tools.wing); gap = 8; chain(tools.wingLabel); gap = 24; chain(tools.edit)
        place({ chips.style, chips.route, tools.variant, chips.quests }, tools, 22)

        local here = ns.GetCurrentInstance and ns.GetCurrentInstance()
        if here and here == id then
            foot.dot:SetVertexColor(0.4, 1, 0.5)
            foot.text:SetText("You are in: |cffffd100" .. ns.DungeonTitle(id, state.wing) .. "|r")
        else
            foot.dot:SetVertexColor(0.45, 0.43, 0.39)
            foot.text:SetText("You are not in this dungeon.")
        end
        foot.text:SetTextColor(DIM[1] + 0.2, DIM[2] + 0.2, DIM[3] + 0.2)
    end
    if page == "settings" then Shell.RefreshSettings() end
end

-- for the smoke test
function Shell.Parts() return { frame = frame, header = header, tabs = tabButtons, tools = tools, foot = foot, pane = pane, chips = chips, menu = menu, dev = dev } end

-- /dm shell: what is where (for a report when the header does not answer)
function Shell.Diag()
    if not frame then ns.Print("The header was not built" .. (ns.shellError and (": " .. ns.shellError) or ".")) return end
    local function d(f) return f and format("%s L%d", f:GetFrameStrata(), f:GetFrameLevel()) or "nil" end
    ns.Print(format("shell %s, header %s, map view %s, page %s, error %s", d(frame), d(header), d(view), tostring(state.page), tostring(ns.shellError)))
    local foci = GetMouseFoci and GetMouseFoci() or { GetMouseFocus and GetMouseFocus() or nil }
    local names = {}
    for _, f in ipairs(foci) do names[#names + 1] = (f.GetName and f:GetName()) or (f.GetObjectType and f:GetObjectType()) or "?" end
    ns.Print("under the cursor now: " .. (#names > 0 and table.concat(names, ", ") or "nothing"))
end
