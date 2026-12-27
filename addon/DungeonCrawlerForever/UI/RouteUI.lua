-- The route's surfaces in the dungeon map:
--  * two red buttons in the map's bottom-left corner: "Hide route" / "Show route" (toggles) and "Edit route";
--  * the EDITOR BAR over the map while a route is being drawn (the player's "Edit route", or the Route tool of /dm edit): tool tiles for the selection
--    (previous / next / to the end), the changes (cut, join, delete) and the history (undo, start over), Save route and Reset to default, the stops
--    (click one to select it) with their best times, the time in dungeon switches, a status line and the hints.
-- The route's data and rules are in UI/Route.lua; the clicks on the map itself are handled in UI/View.lua and UI/Edit.lua.
local _, ns = ...
local ui = {}
ns.RouteUI = ui

local BRONZE = { 0.66, 0.49, 0.28 }
local ROUND = "Interface\\CharacterFrame\\TempPortraitAlphaMask"

local function setIcon(tex, name)
    if type(name) == "string" and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) then
        tex:SetAtlas(name)
    else
        tex:SetTexture(name)
    end
end

-- Where a tooltip goes: under the editor bar (centred), so it never covers the tile, the badge or the button it is about; for the corner buttons to
-- their right (the corner is at the bottom of the map: below would be pushed back up over the button).
local function tooltip(owner, tip)
    if owner.tipBelow then
        GameTooltip:SetOwner(owner, "ANCHOR_NONE")
        GameTooltip:ClearAllPoints()
        GameTooltip:SetPoint("TOP", owner.tipBelow, "BOTTOM", 0, -6)
    else
        GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    end
    local title, body = tip:match("^(.-)\n(.*)$")
    GameTooltip:SetText(title or tip)
    if body then GameTooltip:AddLine(body, 1, 1, 1, true) end
    GameTooltip:Show()
end

local function redButton(parent, w, h, text, tip, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, h)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end
    if tip then
        b:SetScript("OnEnter", function(self) tooltip(self, tip) end)
        b:SetScript("OnLeave", GameTooltip_Hide)
    end
    return b
end

--------------------------------------------------------------------------------------------------------------------------------
-- The editor bar
--------------------------------------------------------------------------------------------------------------------------------

local function checkbox(parent, label, onClick)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(22, 22)
    cb.label = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cb.label:SetPoint("LEFT", cb, "RIGHT", 2, 1)
    cb.label:SetText(label)
    cb:SetScript("OnClick", onClick)
    return cb
end

local ROUND = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local function stopBadge(parent)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(24, 24)
    b.ring = b:CreateTexture(nil, "ARTWORK", nil, 1)
    b.ring:SetAllPoints()
    b.disc = b:CreateTexture(nil, "ARTWORK", nil, 2)
    b.disc:SetPoint("TOPLEFT", 2, -2)
    b.disc:SetPoint("BOTTOMRIGHT", -2, 2)
    b.disc:SetColorTexture(0.06, 0.05, 0.03, 0.95)
    for _, t in ipairs({ b.ring, b.disc }) do
        local m = b:CreateMaskTexture()
        m:SetTexture(ROUND, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        m:SetAllPoints(t)
        t:AddMaskTexture(m)
    end
    b.num = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.num:SetPoint("CENTER")
    b.check = b:CreateTexture(nil, "OVERLAY")
    b.check:SetAtlas("common-icon-checkmark")
    b.check:SetSize(12, 12)
    b.check:SetPoint("BOTTOMRIGHT", 3, -3)
    b:SetScript("OnClick", function(self)
        if self.pointIndex then ns.routeAt = self.pointIndex end
        ns.RefreshMap()
    end)
    b.tipBelow = parent
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_NONE")
        GameTooltip:ClearAllPoints()
        GameTooltip:SetPoint("TOP", self.tipBelow, "BOTTOM", 0, -6)
        GameTooltip:SetText(self.boss or "")
        local best = self.best and ns.FormatTime(self.best)
        if self.skipped then GameTooltip:AddLine("Skipped in this run", 0.7, 0.7, 0.7)
        elseif self.killed then GameTooltip:AddLine("Defeated", 0.4, 0.85, 0.4) end
        if best then GameTooltip:AddLine("Best kill " .. best, 1, 1, 1) end
        GameTooltip:AddLine("Click to select this stop", 0.5, 0.8, 1)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    return b
end

local BAR_H, BAR_W, FOLDED_W = 228, 784, 330
local bar
function ui.Bar() return bar end -- (the smoke test looks at it)

-- a tile: an icon over a gold label in a bronze frame; greyed when it cannot be used now, gold-edged when it is the thing going on
local function tile(parent, label, icon, tip, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(58, 50)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetColorTexture(0, 0, 0, 0.4)
    b.edges = {}
    for i = 1, 4 do
        b.edges[i] = b:CreateTexture(nil, "BORDER")
        b.edges[i]:SetColorTexture(BRONZE[1], BRONZE[2], BRONZE[3], 1)
    end
    b.edges[1]:SetPoint("TOPLEFT"); b.edges[1]:SetPoint("TOPRIGHT"); b.edges[1]:SetHeight(1)
    b.edges[2]:SetPoint("BOTTOMLEFT"); b.edges[2]:SetPoint("BOTTOMRIGHT"); b.edges[2]:SetHeight(1)
    b.edges[3]:SetPoint("TOPLEFT"); b.edges[3]:SetPoint("BOTTOMLEFT"); b.edges[3]:SetWidth(1)
    b.edges[4]:SetPoint("TOPRIGHT"); b.edges[4]:SetPoint("BOTTOMRIGHT"); b.edges[4]:SetWidth(1)
    b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(24, 24)
    b.icon:SetPoint("TOP", 0, -6)
    setIcon(b.icon, icon)
    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.label:SetPoint("BOTTOM", 0, 4)
    b.label:SetText(label)
    if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end
    b:SetScript("OnClick", onClick)
    b:SetScript("OnEnter", function(self) tooltip(self, tip) end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    b.tipBelow = parent -- (the editor bar)
    function b:SetUsable(on)
        on = on and true or false
        self:SetEnabled(on)
        self.icon:SetDesaturated(not on)
        self.icon:SetAlpha(on and 1 or 0.4)
        if on then self.label:SetTextColor(1, 0.82, 0) else self.label:SetTextColor(0.5, 0.5, 0.5) end
    end
    function b:SetActive(on)
        local c = on and { 1, 0.82, 0 } or BRONZE
        for _, e in ipairs(self.edges) do e:SetColorTexture(c[1], c[2], c[3], 1) end
    end
    return b
end

local function state() return ns.GetState() end
local function refresh() ns.RefreshMap() end

local function buildBar(view)
    local body
    -- the same look as the sidebar: its grainy bronze background and thin golden-bronze border
    bar = CreateFrame("Frame", nil, view)
    bar:SetFrameLevel(view:GetFrameLevel() + 260)
    bar:SetSize(784, BAR_H)
    bar:EnableMouse(true) -- clicks on the bar are not clicks on the map under it
    bar.bg = bar:CreateTexture(nil, "BACKGROUND")
    bar.bg:SetAtlas("heavybronze-frame-background")
    bar.bg:SetPoint("TOPLEFT", 3, -3)
    bar.bg:SetPoint("BOTTOMRIGHT", -3, 3)
    local okb, border = pcall(CreateFrame, "Frame", nil, bar, "TooltipBorderBackdropTemplate")
    if not (okb and border) then
        border = CreateFrame("Frame", nil, bar, "BackdropTemplate")
        pcall(border.SetBackdrop, border, { edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14 })
    end
    border:SetAllPoints(bar)
    border:SetFrameLevel(bar:GetFrameLevel() + 1)
    pcall(border.SetBackdropColor, border, 0, 0, 0, 0)
    pcall(border.SetBackdropBorderColor, border, 0.78, 0.6, 0.32, 1)
    bar.border = border
    bar.title = bar:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    bar.title:SetPoint("TOP", 0, -9)
    -- everything but the title row lives in the body, so the bar can fold up to its title row (the "-" button) and be dragged by the title
    body = CreateFrame("Frame", nil, bar)
    body:SetAllPoints(bar)
    bar.body = body

    local function group(label, x)
        local fs = body:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetPoint("TOPLEFT", x, -32)
        fs:SetText(label)
        return fs
    end
    local function place(t, x) t:SetPoint("TOPLEFT", bar, "TOPLEFT", x, -48) end

    group("Selection", 16)
    bar.prev = tile(body, "Previous", "Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up", "Previous point\nSelect the previous point of the route, stops and steps too.", function()
        ns.RouteSelectStep(state().instanceID, state().wing, -1); refresh()
    end)
    bar.next = tile(body, "Next", "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up", "Next point\nSelect the next point of the route, stops and steps too.", function()
        ns.RouteSelectStep(state().instanceID, state().wing, 1); refresh()
    end)
    bar.toEnd = tile(body, "To the end", "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up", "Add at the end\nDeselect the point: new points go at the end of the route again.", function()
        ns.routeAt = nil; refresh()
    end)
    place(bar.prev, 16); place(bar.next, 78); place(bar.toEnd, 140)

    group("Change", 216)
    bar.cut = tile(body, "Cut here", "Interface\\Icons\\INV_Weapon_ShortBlade_05",
        "Cut the route here\nTo replace a stretch of the route:\n1. Click a dot on the route to select it.\n2. Press Cut here. Everything after that point turns dark grey and is no longer connected.\n3. Click the map, a boss or a marker to draw the new part.\n4. Click a dot or a boss in the grey part, or select one and press Join here. The grey points before it are dropped.\nUndo takes any step back.",
        function()
            local st = state()
            if not ns.routeAt then ns.Print("Cut: first click a dot on the route to select where to cut.") refresh() return end
            if ns.RouteGap(st.instanceID, st.wing) then ns.Print("Cut: the route is already cut. Draw the new part and click a dot in the grey part to join it.") refresh() return end
            if not ns.RouteCut(st.instanceID, st.wing, ns.routeAt) then ns.Print("Cut: select a point that has another point behind it (not the last one).") end
            refresh()
        end)
    bar.join = tile(body, "Join here", "Interface\\Icons\\INV_Misc_Gear_01", "Join the new part here\nWith a point in the grey part selected (click its dot, or step to it), this joins the new part to it. The grey points before it are dropped.", function()
        local st = state()
        local g = ns.RouteGap(st.instanceID, st.wing)
        if not (g and ns.routeAt and ns.routeAt >= g) then ns.Print("Join: select a point in the grey part first.") return end
        local dropped = ns.RouteConnect(st.instanceID, st.wing, ns.routeAt)
        if dropped and #dropped > 0 then ns.Print("Joined up. Removed the stops: " .. table.concat(dropped, ", ") .. " (Undo brings them back).") end
        refresh()
    end)
    bar.delete = tile(body, "Delete", "Interface\\Buttons\\UI-GroupLoot-Pass-Up", "Delete point\nRemove the selected point (a linked door loses both ends).", function()
        local st = state()
        ns.RouteDeletePoint(st.instanceID, st.wing, ns.routeAt)
        refresh()
    end)
    bar.move = tile(body, "Move stop", "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up",
        "Move a stop\nTo put a stop in another place of the route:\n1. Click the stop (its boss pin) to select it, then press Move stop. The stop is picked up.\n2. Click the dot it should follow.\n3. Press Move stop again (or click the boss) to put it there.\nUndo takes each step back.",
        function()
            local st = state()
            if ns.routePick then
                if not ns.RoutePlace(st.instanceID, st.wing) then ns.Print("Move: that boss has no position, so it cannot be placed.") end
            else
                local route = ns.GetRoute(st.instanceID, st.wing) or {}
                if not (ns.routeAt and route[ns.routeAt] and route[ns.routeAt].boss) then ns.Print("Move: first click a stop (a boss on the route) to select it.") refresh() return end
                local name = route[ns.routeAt].boss
                if ns.RoutePickUp(st.instanceID, st.wing, ns.routeAt) then
                    ns.Print(name .. " picked up. Click the dot it should follow, then press Move stop (or click " .. name .. ").")
                end
            end
            refresh()
        end)
    place(bar.cut, 216); place(bar.join, 278); place(bar.delete, 340); place(bar.move, 402)

    group("History", 478)
    bar.undo = tile(body, "Undo", "Interface\\Buttons\\UI-RefreshButton", "Undo\nTake back the last thing you did: a point, a move, a cut, a delete. Shift-click on the map does the same.", function()
        local st = state()
        if ns.RouteUndo(st.instanceID, st.wing) then refresh() else ns.Print("Nothing to undo.") end
    end)
    bar.startOver = tile(body, "Start over", "Interface\\TimeManager\\ResetButton", "Start over\nRemove every point and start with an empty route. Undo brings it back.", function()
        local st = state()
        ns.RouteClear(st.instanceID, st.wing); refresh()
    end)
    place(bar.undo, 478); place(bar.startOver, 540)

    bar.save = redButton(body, 122, 30, "Save route", "Save route\nKeep the route and stop drawing.", function()
        ns.RouteDrawStop()
        ns.Print("Route saved. Open the Route tab to show or hide it.")
    end)
    bar.save.tipBelow = bar
    bar.save:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -16, -46)
    bar.reset = redButton(body, 122, 22, "Reset to Default", "Reset to Default\nRemove your drawing and go back to the route that comes with the addon (or no route, if this dungeon has none).", function()
        local st = state()
        local own = ns.RouteCanRename(st.instanceID, st.wing) -- a route of your own: it is deleted; otherwise back to the one that ships
        ns.RouteReset(st.instanceID, st.wing)
        if ns.routeDraw then ns.RouteDrawStop() else refresh() end
        ns.Print(own and "Route deleted." or "Back to the built-in route of this dungeon.")
    end)
    bar.reset.tipBelow = bar
    bar.reset:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -16, -82)
    -- the close button, top right: saves the route and closes the bar (in /dm edit it puts the Route tool down)
    bar.close = CreateFrame("Button", nil, bar, "UIPanelCloseButton")
    bar.close:SetFrameLevel(bar:GetFrameLevel() + 30) -- above the border frame
    bar.close:SetSize(28, 28)
    bar.close:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -4, -4)
    bar.close:SetScript("OnClick", function()
        if ns.routeDraw then
            ns.RouteDrawStop()
        else
            if ns.EndRouteDrawing then ns.EndRouteDrawing() end
            ns.editKind = "boss"
            ns.RefreshMap()
        end
    end)
    bar.close:SetScript("OnEnter", function(self)
        tooltip(self, ns.routeDraw and "Save and close\nKeeps the route and closes the editor." or "Close\nPut the Route tool down.")
    end)
    bar.close:SetScript("OnLeave", GameTooltip_Hide)
    bar.close.tipBelow = bar
    -- the fold button next to it: only the title row stays (the bar covers a lot of the map)
    bar.fold = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
    bar.fold:SetFrameLevel(bar:GetFrameLevel() + 30)
    bar.fold:SetSize(24, 20)
    bar.fold:SetPoint("RIGHT", bar.close, "LEFT", -2, 0)
    bar.fold:SetScript("OnClick", function()
        DungeonMapDB.routeBarFolded = not DungeonMapDB.routeBarFolded
        refresh()
    end)
    bar.fold:SetScript("OnEnter", function(self)
        tooltip(self, DungeonMapDB.routeBarFolded and "Unfold\nShow the whole route editor again." or "Fold up\nKeep only the title row, so the map is free. Drag the title to move the editor.")
    end)
    bar.fold:SetScript("OnLeave", GameTooltip_Hide)
    bar.fold.tipBelow = bar
    -- the title row drags the bar; where it was left is remembered (offset from the map's top-left corner)
    bar:SetMovable(true)
    bar:SetClampedToScreen(true)
    bar.drag = CreateFrame("Button", nil, bar) -- a Button: a plain Frame has no OnDoubleClick script
    bar.drag:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
    bar.drag:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -64, 0)
    bar.drag:SetHeight(30)
    bar.drag:SetFrameLevel(bar:GetFrameLevel() + 5)
    bar.drag:EnableMouse(true)
    bar.drag:RegisterForDrag("LeftButton")
    bar.drag:SetScript("OnDragStart", function() bar:StartMoving() end)
    bar.drag:SetScript("OnDragStop", function()
        bar:StopMovingOrSizing()
        local es, ves = bar:GetEffectiveScale(), view:GetEffectiveScale()
        if bar:GetLeft() and view:GetLeft() and es and es > 0 then
            DungeonMapDB.routeBarPos = { (bar:GetLeft() * es - view:GetLeft() * ves) / es, (bar:GetTop() * es - view:GetTop() * ves) / es }
        end
        refresh()
    end)
    bar.drag:SetScript("OnDoubleClick", function() -- back to the default place
        DungeonMapDB.routeBarPos = nil
        refresh()
    end)
    bar.drag:SetScript("OnEnter", function(self) tooltip(self, "Drag to move\nMove the editor out of the way. Double-click the title to put it back.") end)
    bar.drag:SetScript("OnLeave", GameTooltip_Hide)
    bar.drag.tipBelow = bar

    -- the stops: a numbered badge each (in the leg's colour); a click selects that stop's point, so it can be cut at, deleted or added after
    bar.stopsLabel = body:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    bar.stopsLabel:SetPoint("TOPLEFT", 16, -110)
    bar.stopsLabel:SetText("Stops")
    bar.badges = {}

    -- the routes: which one is shown / drawn, a name box, New route and Rename (a route of your own), Reset to Default = Delete for those
    bar.routeLabel = body:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    bar.routeLabel:SetPoint("TOPLEFT", 16, -172)
    bar.routeLabel:SetText("Route")
    bar.pick = redButton(body, 176, 22, "Route", "Choose the route\nA dungeon can have several routes (the living and the undead side of Stratholme ...). Pick the one to show or to draw. The Full run shows them all and cannot be edited.", function(self)
        ui.PickRoute(self)
    end)
    bar.pick.tipBelow = bar
    bar.pick:SetPoint("TOPLEFT", body, "TOPLEFT", 60, -167)
    bar.nameBox = CreateFrame("EditBox", nil, body, "InputBoxTemplate")
    bar.nameBox:SetSize(140, 22)
    bar.nameBox:SetPoint("TOPLEFT", body, "TOPLEFT", 252, -167)
    bar.nameBox:SetMaxLetters(30)
    bar.nameBox:SetAutoFocus(false)
    bar.nameBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    bar.nameBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    bar.newRoute = redButton(body, 86, 22, "New route", "New route\nStart an empty route with the name in the box (for example: Quick run). It is shown at once and you draw it from the first point.", function()
        local st = state()
        local name, why = ns.RouteNew(st.instanceID, st.wing, bar.nameBox:GetText())
        if name then bar.nameBox:SetText(""); bar.nameBox:ClearFocus(); refresh() else ns.Print(why) end
    end)
    bar.newRoute.tipBelow = bar
    bar.newRoute:SetPoint("LEFT", bar.nameBox, "RIGHT", 8, 0)
    bar.rename = redButton(body, 70, 22, "Rename", "Rename\nGive the route you are drawing the name in the box. The Main route can be named too: it then takes that name.", function()
        local st = state()
        local name, why = ns.RouteRename(st.instanceID, st.wing, bar.nameBox:GetText())
        if name then bar.nameBox:SetText(""); bar.nameBox:ClearFocus(); refresh(); if why then ns.Print(why) end else ns.Print(why) end
    end)
    bar.rename.tipBelow = bar
    bar.rename:SetPoint("LEFT", bar.newRoute, "RIGHT", 4, 0)

    -- the split timer
    bar.timerLabel = body:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    bar.timerLabel:SetPoint("TOPLEFT", 16, -142)
    bar.timerLabel:SetText("Time in dungeon")
    bar.showSplits = checkbox(body, "Show the timer window", function(self)
        DungeonMapDB.showSplits = self:GetChecked() and true or false
        if ns.SplitsRefresh then ns.SplitsRefresh() end
    end)
    bar.showSplits:SetPoint("TOPLEFT", 120, -137)
    bar.compareLast = checkbox(body, "Compare with my last visit", function(self)
        DungeonMapDB.splitCompareLast = self:GetChecked() and true or false
        if ns.SplitsRefresh then ns.SplitsRefresh() end
    end)
    bar.compareLast:SetPoint("TOPLEFT", 300, -137)

    bar.info = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.info:SetPoint("BOTTOMLEFT", 16, 24)
    bar.info:SetJustifyH("LEFT")
    bar.hint = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.hint:SetPoint("BOTTOMLEFT", 16, 8)
    bar.hint:SetJustifyH("LEFT")
    bar.hint:SetText("|cffffd100Click|r the map: add a point   |cffffd100Click|r a boss or marker: add a stop or step   |cffffd100Drag|r a dot: move it   |cffffd100Ctrl-click|r a line: insert   |cffffd100Shift-click|r: undo   |cffffd100Esc|r: close the map")
    bar:Hide()
end

-- The text of the route button: "Route: Living side", or just the name.
function ui.RouteLabel(inst, wing)
    local active = ns.RouteActive(inst, wing)
    for _, v in ipairs(ns.RouteVariants(inst, wing)) do
        if v.name == active then return #ns.RouteVariants(inst, wing) > 1 and ("Route: " .. v.label) or v.label end
    end
    return "Route"
end

-- The list of routes under (or, for the button in the map's corner, over) the Route button. Our own frame on top of the map and the editor bar; a click anywhere else closes it.
local popup
function ui.RoutePopupFrame() return popup end
function ui.RoutePopup(owner, list, active, choose)
    local view = _G.DungeonMapView or owner:GetParent()
    if popup and popup:IsShown() and popup.owner == owner then popup:Hide() return end
    if not popup then
        popup = CreateFrame("Frame", nil, view)
        popup:EnableMouse(true)
        popup.bg = popup:CreateTexture(nil, "BACKGROUND")
        popup.bg:SetAllPoints()
        popup.bg:SetColorTexture(0.07, 0.055, 0.04, 0.98)
        local okb, border = pcall(CreateFrame, "Frame", nil, popup, "TooltipBorderBackdropTemplate")
        if not (okb and border) then
            border = CreateFrame("Frame", nil, popup, "BackdropTemplate")
            pcall(border.SetBackdrop, border, { edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14 })
        end
        border:SetAllPoints(popup)
        pcall(border.SetBackdropColor, border, 0, 0, 0, 0)
        pcall(border.SetBackdropBorderColor, border, 0.78, 0.6, 0.32, 1)
        popup.catcher = CreateFrame("Button", nil, popup)
        popup.catcher:SetAllPoints(view)
        popup.catcher:SetScript("OnClick", function() popup:Hide() end)
        popup.items = {}
    end
    popup.owner = owner
    local level = view:GetFrameLevel() + 300 -- over the editor bar (+260 and its parts); the limit is 10000
    popup:SetFrameLevel(level)
    popup.catcher:SetFrameLevel(level - 1)
    local width = 150
    for i, v in ipairs(list) do
        local b = popup.items[i]
        if not b then
            b = CreateFrame("Button", nil, popup)
            b:SetHeight(22)
            b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            b.text:SetPoint("LEFT", 22, 0)
            b.dot = b:CreateTexture(nil, "OVERLAY")
            b.dot:SetSize(6, 6)
            b.dot:SetPoint("LEFT", 9, 0)
            b.dot:SetColorTexture(1, 0.82, 0, 1)
            b.hl = b:CreateTexture(nil, "HIGHLIGHT")
            b.hl:SetAllPoints()
            b.hl:SetColorTexture(1, 1, 1, 0.15)
            b:SetScript("OnClick", function(self)
                popup:Hide()
                choose(self.routeName)
            end)
            popup.items[i] = b
        end
        b:SetFrameLevel(level + 2)
        b.routeName = v.name
        b.text:SetText(v.label)
        b.text:SetTextColor(v.name == active and 1 or 0.95, v.name == active and 0.82 or 0.95, v.name == active and 0 or 0.95)
        b.dot:SetShown(v.name == active)
        local w = b.text:GetStringWidth()
        if type(w) == "number" and w + 36 > width then width = w + 36 end
        b:Show()
    end
    for i = #list + 1, #popup.items do popup.items[i]:Hide() end
    for i = 1, #list do
        local b = popup.items[i]
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", popup, "TOPLEFT", 4, -4 - (i - 1) * 22)
        b:SetPoint("RIGHT", popup, "RIGHT", -4, 0)
    end
    popup:SetSize(width, #list * 22 + 8)
    popup:ClearAllPoints()
    if owner.popupUp then popup:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", 0, 2) else popup:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2) end
    popup:Show()
end

-- Choose which route to show (and draw): a small list of our own under the button (the game's menu opened behind the editor bar, and its frames can taint, D-060); with a controller one click goes on to the next route. A hand pick stays for the
-- rest of the visit (kills stop switching the route).
function ui.PickRoute(owner)
    local st = state()
    local inst, wing = st.instanceID, st.wing
    local list = ns.RouteVariants(inst, wing)
    local function choose(name)
        if name == ns.ROUTE_FULL and ns.RouteTool() then ns.Print("The Full run shows all the routes together and cannot be drawn: pick one route to draw.") return end
        ns.RouteSelect(inst, wing, name, true)
        refresh()
    end
    -- With a controller the game's context menu is not used: a gamepad cannot drive it, and one press cycling to the next route works from the pad.
    local pad = ns.ControllerEnabled and ns.ControllerEnabled()
    if not pad and owner and owner.GetParent then
        ui.RoutePopup(owner, list, ns.RouteActive(inst, wing), choose)
        return
    end
    local active, nextIdx = ns.RouteActive(inst, wing), 1
    for i, v in ipairs(list) do if v.name == active then nextIdx = i % #list + 1 end end
    choose(list[nextIdx].name)
end

-- Shown while a route is drawn. reserve = the width the sidebar takes, so the bar centres over the map.
function ui.UpdateBar(view, show, reserve)
    if not show then
        if bar then bar:Hide() end
        return
    end
    if not bar then buildBar(view) end
    local st = state()
    local inst, wing = st.instanceID, st.wing
    local route = ns.GetRoute(inst, wing) or {}
    local sel, gap = ns.routeAt, ns.RouteGap(inst, wing)
    local stops = 0
    for _, p in ipairs(route) do if p.boss then stops = stops + 1 end end
    bar.title:SetText("Edit route - " .. ns.DungeonTitle(inst, wing))
    local active = ns.RouteActive(inst, wing)
    local isFull = active == ns.ROUTE_FULL
    local folded = DungeonMapDB.routeBarFolded == true
    bar.body:SetShown(not folded)
    bar.fold:SetText(folded and "+" or "-")
    bar:SetHeight(folded and 34 or BAR_H)
    bar.pick:SetText(ui.RouteLabel(inst, wing))
    bar.rename:SetShown(ns.RouteCanRename(inst, wing) or ns.RouteCanRenameMain(inst, wing))
    if isFull then for _, t in ipairs({ bar.cut, bar.join, bar.delete, bar.move, bar.undo, bar.startOver }) do t:SetUsable(false) end end
    bar.prev:SetUsable(#route > 0)
    bar.next:SetUsable(#route > 0)
    bar.toEnd:SetUsable(sel ~= nil)
    bar.cut:SetUsable(sel ~= nil and not gap and sel < #route)
    bar.cut:SetActive(gap ~= nil)
    bar.join:SetUsable(gap ~= nil and sel ~= nil and sel >= gap)
    bar.join:SetActive(gap ~= nil)
    bar.delete:SetUsable(sel ~= nil)
    bar.move:SetUsable(ns.routePick ~= nil or (sel ~= nil and route[sel] ~= nil and route[sel].boss ~= nil))
    bar.move:SetActive(ns.routePick ~= nil)
    bar.move.label:SetText(ns.routePick and "Place stop" or "Move stop")
    bar.undo:SetUsable(ns.RouteCanUndo(inst, wing))
    bar.startOver:SetUsable(#route > 0)
    if isFull then for _, t in ipairs({ bar.prev, bar.next, bar.toEnd, bar.cut, bar.join, bar.delete, bar.move, bar.undo, bar.startOver }) do t:SetUsable(false) end end
    -- the stops
    local prog = #route > 0 and ns.RouteProgress(inst, wing, ns.GetBosses(inst, st.diff, wing)) or nil
    local list = prog and prog.stops or {}
    for i, stop in ipairs(list) do
        local b = bar.badges[i]
        if not b then
            b = stopBadge(bar)
            bar.badges[i] = b
        end
        local cr, cg, cb = ns.RouteLegColor(i)
        b.ring:SetColorTexture(cr, cg, cb, 1)
        b.num:SetText(tostring(i))
        b.num:SetTextColor(cr, cg, cb)
        b.boss, b.killed, b.skipped, b.pointIndex = stop.boss, stop.killed, stop.skipped, stop.index
        b.best = ns.GetBestTime and ns.GetBestTime(inst, stop.boss) or nil
        b.check:SetShown(stop.killed and true or false)
        b:SetAlpha(stop.skipped and 0.5 or 1)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", bar, "TOPLEFT", 66 + (i - 1) * 28, -106)
        b:Show()
    end
    for i = #list + 1, #bar.badges do bar.badges[i]:Hide() end
    bar.stopsLabel:SetText(#list > 0 and "Stops" or "Stops: none yet")
    -- the split timer
    bar.showSplits:SetChecked(DungeonMapDB.showSplits == true)
    bar.compareLast:SetChecked(DungeonMapDB.splitCompareLast == true)
    local player = ns.routeDraw == true -- the player's Edit route; in /dm edit the data is kept as you go
    bar.save:SetShown(player)
    bar.reset:SetShown(not isFull) -- (in /dm edit too: there the data is kept as you go, so there is no Save, but a route still has to be deleted or reset)
    bar.reset:ClearAllPoints()
    bar.reset:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -16, player and -82 or -46)
    bar.reset:SetText(ns.RouteCanRename(inst, wing) and "Delete route" or "Reset to Default")
    bar.close:SetShown(true)
    if ns.routePick then
        bar.info:SetText(format("|cff66ccff%s picked up.|r Click the dot it should follow, then press Place stop (or click %s on the map).", ns.routePick, ns.routePick))
    elseif gap then
        bar.info:SetText("|cffff7a5aRoute cut.|r Draw the new part, then click a dot or a boss in the |cffaaaaaagrey part|r to join it (or press Join here).")
    elseif sel then
        bar.info:SetText(format("Points %d   Stops %d   -   point %d of %d selected: new points go in after it", #route, stops, sel, #route))
    else
        bar.info:SetText(format("Points %d   Stops %d   -   nothing selected: new points go at the end of the route", #route, stops))
    end
    local w = folded and FOLDED_W or BAR_W
    bar:SetWidth(w)
    local avail = view:GetWidth() - (reserve or 0) - 24
    local scale = math.max(0.6, math.min(1, avail / w))
    bar:SetScale(scale)
    bar:ClearAllPoints()
    local pos = DungeonMapDB.routeBarPos
    if pos then
        bar:SetPoint("TOPLEFT", view, "TOPLEFT", pos[1], pos[2]) -- where the player dragged it
    else
        bar:SetPoint("TOP", view, "TOP", -(reserve or 0) / 2 / scale, (ns.editing and -66 or -10) / scale) -- (edit mode has its row of tool buttons above)
    end
    bar:Show()
end


--------------------------------------------------------------------------------------------------------------------------------
-- The two buttons in the map's bottom-left corner: Hide route / Show route above Edit route (over the zoom row)
--------------------------------------------------------------------------------------------------------------------------------

local corner
function ui.Corner() return corner end

-- What the tool row above the map (UI/Shell.lua) shows about routes and quest markers: the same rules the corner buttons used.
function ui.ToolState()
    local st = state()
    local idle = not ns.editing and not ns.routeDraw and st.instanceID and ns.RouteAvailable() and true or false
    local route = idle and ns.GetRoute(st.instanceID, st.wing)
    local many = idle and #ns.RouteVariants(st.instanceID, st.wing) > 1
    return {
        idle = idle,
        has = (route and #route > 1) and true or false,
        many = many and true or false,
        label = many and ui.RouteLabel(st.instanceID, st.wing) or nil,
        editText = (route and #route > 1) and "Edit route" or "Draw a route",
        quests = (not ns.editing and not ns.routeDraw and st.instanceID and ns.HasQuestMarkers(st.instanceID)) and true or false,
    }
end

function ui.UpdateCorner(view, showMap)
    if not corner then
        corner = {}
        corner.edit = redButton(view, 124, 22, "Edit route", "Edit route\nDraw your own route: click the map to add points, a boss for a stop, a stairs or door marker for a step. Your route replaces the built-in one for this dungeon, and Reset to Default brings it back.", function()
            ns.RouteDrawStart()
        end)
        corner.edit:SetFrameLevel(view:GetFrameLevel() + 120)
        corner.edit:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 10, 36)
        corner.toggle = redButton(view, 124, 22, "Hide route", "Hide route\nShow or hide the dungeon routes on the map. Your choice is kept (it is also the option \"Show the dungeon route by default\").", function()
            ns.SetRouteShown(not ns.RouteVisible())
            ns.RefreshMap()
        end)
        corner.toggle:SetFrameLevel(view:GetFrameLevel() + 120)
        corner.toggle:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 10, 62)
        corner.quests = redButton(view, 124, 22, "Hide quests", "Hide quests\nShow or hide the quest markers on the map: the blue ! where a quest starts and the yellow ? where you hand it in. Your choice is kept.", function()
            DungeonMapDB.questMarkersHidden = not DungeonMapDB.questMarkersHidden
            ns.RefreshMap()
        end)
        corner.quests:SetFrameLevel(view:GetFrameLevel() + 120)
        corner.quests:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 10, 88)
        corner.pick = redButton(view, 150, 22, "Route", "Choose the route\nThis dungeon has more than one route (for example the living and the undead side). The map switches by itself when you kill a boss that belongs to only one of them; a pick here stays for the rest of the visit. Full run shows all of them.", function(self)
            ui.PickRoute(self)
        end)
        corner.pick:SetFrameLevel(view:GetFrameLevel() + 120)
        corner.pick.popupUp = true
        corner.pick:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 10, 114) -- above Hide quests
    end
    local st = state()
    local idle = showMap and not ns.editing and not ns.routeDraw and ns.RouteAvailable()
    local route = idle and ns.GetRoute(st.instanceID, st.wing)
    local has = route and #route > 1
    corner.edit:SetText(has and "Edit route" or "Draw a route")
    corner.edit:SetShown(idle and true or false)
    corner.toggle:SetText(ns.RouteVisible() and "Hide route" or "Show route")
    corner.toggle:SetShown(idle and has and true or false)
    corner.quests:SetText(DungeonMapDB.questMarkersHidden and "Show quests" or "Hide quests")
    corner.quests:SetShown(showMap and not ns.editing and not ns.routeDraw and st.instanceID and ns.HasQuestMarkers(st.instanceID) and true or false)
    local many = idle and #ns.RouteVariants(st.instanceID, st.wing) > 1
    corner.pick:SetShown(many and true or false)
    if many then
        local label = ui.RouteLabel(st.instanceID, st.wing)
        corner.pick:SetText(#label > 22 and (label:sub(1, 21) .. "...") or label)
    end
    if ns.Shell and ns.Shell.frame then -- the tool row carries these now (Route, Quests, the route picker, Edit route): the corner is empty
        for _, b in pairs({ corner.edit, corner.toggle, corner.quests, corner.pick }) do b:Hide() end
    end
end
