-- Edit mode: record boss positions in-game (no player coordinates needed — you click the spot on the map).
-- /dm edit   toggle; select a boss in the list, click the map to place it. Saved in DungeonMapDB.manual.
-- /dm export prints CSV lines for data/manual/bosses.csv (instanceMapID,uiMapID,name,x,y).
local _, ns = ...

ns.editing = false
ns.editKind = "boss" -- what a click places: boss | entrance | exit | up | down | portal

function ns.EditPlaceAtCursor(canvas, state)
    if not state.selected then
        ns.Print("Select a boss in the list first.")
        return
    end
    local floors = ns.GetFloors(state.instanceID, state.wing)
    local floor = floors and floors[state.floorIndex]
    if not floor then
        ns.Print("This dungeon has no map to place a boss on.")
        return
    end
    local left, top = canvas:GetLeft(), canvas:GetTop()
    local scale = canvas:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    local x = (cx / scale - left) / canvas:GetWidth()
    local y = (top - cy / scale) / canvas:GetHeight()
    if x < 0 or x > 1 or y < 0 or y > 1 then
        ns.Print("That click was outside the map image: click on the map itself.")
        return
    end
    if floor.combined then -- the click is on the combined map: find the floor and the spot on it
        local fid, fx, fy = ns.CombinedInverse(floor, x, y)
        if not fid then
            ns.Print("That spot is between the pieces of the combined map: click on a piece.")
            return
        end
        floor, x, y = { uiMapID = fid }, fx, fy
    end
    local bosses = ns.GetBosses(state.instanceID, state.diff, state.wing)
    local placed = false
    for _, b in ipairs(bosses) do
        if b.id == state.selected and b.trash then
            ns.Print("The Trash entry has no place on the map: pick a boss.")
            return
        end
        if b.id == state.selected then
            -- a stitched floor (second map style, D-108) has its own set of positions: they must not overwrite the painted ones
            DungeonMapDB.manualAlt = DungeonMapDB.manualAlt or {}
            local m = floor.stitched and DungeonMapDB.manualAlt or DungeonMapDB.manual
            m[state.instanceID] = m[state.instanceID] or {}
            m[state.instanceID][b.name] = { floor = floor.uiMapID, x = x, y = y }
            ns.Print(format("%s placed at %.4f, %.4f (floor %d)", b.name, x, y, floor.uiMapID))
            placed = true
        end
    end
    if not placed then ns.Print("The selected boss is not in this dungeon's list: pick a boss in the sidebar first.") end
    ns.RefreshMap()
end

function ns.ToggleEdit()
    if ns.editing and ns.EndRouteDrawing then ns.EndRouteDrawing() end -- leaving edit mode: a route cut left open is joined up
    ns.editing = not ns.editing
    if ns.editing then ns.GetState().page = nil end -- edit mode works on the Map tab
    if ns.editing and DungeonMapDB.tileView then -- recording on the tile map would be lost (the importer keeps only the community floors)
        DungeonMapDB.tileView = false
        ns.Print("Game tiles turned off: edit mode records on the community map.")
    end
    ns.Print("Edit mode " .. (ns.editing and "ON: open the sidebar, click a boss in the list, then click its spot on the map (the buttons at the top of the map choose what a click places: Boss, Entrance, Exit, Stairs, Portal)" or "OFF"))
    ns.RefreshMap()
end

function ns.ExportManual()
    local lines = {}
    for instanceID, bosses in pairs(DungeonMapDB.manual) do
        for name, m in pairs(bosses) do
            lines[#lines + 1] = format('%d,%d,"%s",%.4f,%.4f', instanceID, m.floor, name, m.x, m.y)
        end
    end
    table.sort(lines)
    local alt = {}
    for instanceID, bosses in pairs(DungeonMapDB.manualAlt or {}) do
        for name, m in pairs(bosses) do
            alt[#alt + 1] = format('%d,%d,"%s",%.4f,%.4f', instanceID, m.floor, name, m.x, m.y)
        end
    end
    table.sort(alt)
    local disp = {}
    for instanceID, bosses in pairs(DungeonMapDB.portraits or {}) do
        for name, id in pairs(bosses) do
            disp[#disp + 1] = format('%d,"%s",%d', instanceID, name, id)
        end
    end
    table.sort(disp)
    local marks = {}
    for instanceID, floors in pairs(DungeonMapDB.markers or {}) do
        for floorID, list in pairs(floors) do
            for _, mk in ipairs(list) do
                marks[#marks + 1] = format("%d,%d,%s,%.4f,%.4f", instanceID, floorID, mk.kind, mk.x, mk.y)
            end
        end
    end
    table.sort(marks)
    if #lines == 0 and #disp == 0 and #marks == 0 and #alt == 0 then ns.Print("Nothing recorded yet.") return end
    if #marks > 0 then
        for i = #marks, 1, -1 do table.insert(lines, 1, marks[i]) end
        table.insert(lines, 1, "# data/manual/markers.csv: instanceMapID,uiMapID,kind,x,y")
    end
    if #lines > 0 then table.insert(lines, 1, "# data/manual/bosses.csv: instanceMapID,uiMapID,name,x,y") end
    if #alt > 0 then
        lines[#lines + 1] = "# data/manual/bosses_stitched.csv: instanceMapID,uiMapID,name,x,y (positions on the stitched maps)"
        for _, l in ipairs(alt) do lines[#lines + 1] = l end
    end
    if #disp > 0 then
        table.insert(lines, "# data/manual/boss_display.csv: instanceMapID,name,displayID")
        for _, d in ipairs(disp) do lines[#lines + 1] = d end
    end
    local f = DungeonMapExportFrame
    if not f then
        f = ns.NewWindow("DungeonMapExportFrame")
        f:SetSize(520, 340)
        f:SetPoint("CENTER")
        f:SetFrameStrata("FULLSCREEN_DIALOG")
        local sf = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
        ns.Kit.SmoothWheel(sf)
        sf:SetPoint("TOPLEFT", 12, -34)
        sf:SetPoint("BOTTOMRIGHT", -30, 12)
        local eb = CreateFrame("EditBox", nil, sf)
        eb:SetMultiLine(true)
        eb:SetFontObject(ChatFontNormal)
        eb:SetWidth(470)
        eb:SetAutoFocus(true)
        eb:SetScript("OnEscapePressed", function() f:Hide() end)
        sf:SetScrollChild(eb)
        f.edit = eb
        if f.SetTitle then f:SetTitle("Dungeon Crawler export (Ctrl+A, Ctrl+C)") end
    end
    f.edit:SetText(table.concat(lines, "\n"))
    f.edit:HighlightText()
    f:Show()
end

-- Small window with a selectable link (WoW addons cannot open a browser).
function ns.ShowLink(url)
    local f = DungeonMapLinkFrame
    if not f then
        f = ns.NewWindow("DungeonMapLinkFrame")
        f:SetSize(460, 90)
        f:SetPoint("CENTER")
        f:SetFrameStrata("FULLSCREEN_DIALOG")
        local eb = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
        eb:SetSize(420, 24)
        eb:SetPoint("CENTER", 0, -6)
        eb:SetAutoFocus(true)
        eb:SetScript("OnEscapePressed", function() f:Hide() end)
        f.edit = eb
        if f.SetTitle then f:SetTitle("Copy link (Ctrl+C)") end
    end
    f.edit:SetText(url)
    f.edit:HighlightText()
    f:Show()
end

-- /dm portrait: with a boss selected in the list and the real boss targeted in the world, remember the target's
-- creature display ID so the boss gets a proper portrait (no image files needed). Read back with tools/import_manual.py.
function ns.RecordPortrait()
    local state = ns.GetState()
    if not state.instanceID or not state.selected then
        ns.Print("Select a boss in the list first, target that boss in the world, then type /dm portrait.")
        return
    end
    local boss
    for _, b in ipairs(ns.GetBosses(state.instanceID, state.diff, state.wing)) do
        if b.id == state.selected then boss = b end
    end
    if not boss then return end
    if not UnitExists("target") then
        ns.Print("Target the boss first.")
        return
    end
    local model = ns.portraitModel or CreateFrame("PlayerModel", nil, UIParent)
    ns.portraitModel = model
    model:SetSize(8, 8)
    model:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", -100, -100)
    model:SetUnit("target")
    C_Timer.After(0.5, function()
        local id = model.GetDisplayInfo and model:GetDisplayInfo()
        if type(id) == "number" and id > 0 then
            local d = DungeonMapDB.portraits
            d[state.instanceID] = d[state.instanceID] or {}
            d[state.instanceID][boss.name] = id
            ns.Print(format("%s portrait saved (display ID %d).", boss.name, id))
            ns.RefreshMap()
        else
            ns.Print("Could not read the target's display ID (the model may still be loading - try again).")
        end
    end)
end

-- /dm display <id>: set the selected boss's creature display ID by hand (e.g. looked up on a database site).
function ns.SetDisplayID(id)
    local state = ns.GetState()
    if not state.instanceID or not state.selected then
        ns.Print("Select a boss in the list first, then type /dm display <displayID>.")
        return
    end
    for _, b in ipairs(ns.GetBosses(state.instanceID, state.diff, state.wing)) do
        if b.id == state.selected then
            local d = DungeonMapDB.portraits
            d[state.instanceID] = d[state.instanceID] or {}
            d[state.instanceID][b.name] = id
            ns.Print(format("%s portrait set to display ID %d.", b.name, id))
            ns.RefreshMap()
            return
        end
    end
end

-- Place a floor marker (entrance / exit / stairs / portal) where the cursor is.
-- Label prompt for a trigger marker (and a quest item marker: "Roughshod Pike", "Urok's Tribute Pile"). Our own small window: writing into Blizzard's StaticPopupDialogs (or UISpecialFrames)
-- taints those tables, and the client then blocks Blizzard's own calls (for example the Escape key).
local labelBox
local function askTriggerLabel(entry, initial, commit)
    local isItem = entry.kind == "questitem"
    local npcKind = ns.MARKER_KINDS[entry.kind] and ns.MARKER_KINDS[entry.kind].npc
    local isFlight = entry.kind == "flight"
    if not labelBox then
        local f = ns.NewWindow("DungeonMapLabelFrame")
        f:SetSize(380, 110)
        f:SetPoint("CENTER", 0, 120)
        f:SetFrameStrata("FULLSCREEN_DIALOG")
        local t = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        t:SetPoint("TOPLEFT", 14, -34)
        t:SetWidth(352)
        t:SetJustifyH("LEFT")
        f.prompt = t
        local eb = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
        eb:SetSize(350, 22)
        eb:SetPoint("TOPLEFT", 18, -66)
        eb:SetMaxLetters(80)
        eb:SetAutoFocus(false)
        local function accept()
            if f.entry then
                f.entry.label = strtrim(eb:GetText() or "")
                if f.commit then f.commit(f.entry) end -- an edit of a shipped marker: the recorded copy is made only now
                ns.RefreshMap()
            end
            f:Hide()
        end
        eb:SetScript("OnEnterPressed", accept)
        eb:SetScript("OnEscapePressed", function() f:Hide() end)
        f.edit = eb
        labelBox = f
    end
    labelBox.entry, labelBox.commit = entry, commit
    if labelBox.SetTitle then labelBox:SetTitle((npcKind or isFlight) and (ns.MARKER_KINDS[entry.kind].label .. " label") or (isItem and "Quest item label" or "Trigger label")) end
    labelBox.prompt:SetText(isFlight and "Where is this flight path, or where does it go? (for example: Entrance, End of the Undergrove; Enter with nothing typed leaves it unlabeled)"
        or npcKind and "Who is this and what do they do? (for example: Annora: Artisan Enchanting trainer, 225-300; Plugger Spazzring: drinks and food)"
        or isItem and "What is here? (for example: Roughshod Pike, Urok's Tribute Pile; Enter with nothing typed leaves it unlabeled)"
        or "Short label for this trigger (for example 1, 2 or: Statue, Kill 12 Atal'ai here)")
    labelBox.edit:SetText(initial or "")
    labelBox:Show()
    labelBox.edit:SetFocus()
end

-- Edit mode: change the label of a marker that has one (trigger, quest item, trainer, vendor ...). A marker that ships with the addon gets a recorded copy
-- with the new label (shown at once; the next import puts it into the data).
function ns.MarkerLabelKind(kind)
    local k = ns.MARKER_KINDS[kind]
    return k and (k.npc or k.labelled or kind == "trigger" or kind == "questitem") or false
end
function ns.EditMarkerLabel(mk)
    if not (mk and ns.MarkerLabelKind(mk.kind)) then return end
    local list = DungeonMapDB.markers and DungeonMapDB.markers[mk.instance] and DungeonMapDB.markers[mk.instance][mk.floor]
    local entry
    if mk.db and list then entry = list[mk.idx] end
    if entry then
        askTriggerLabel(entry, entry.label)
    else
        local copy = { kind = mk.kind, x = mk.x, y = mk.y, boss = mk.boss, quest = mk.quest, label = mk.label }
        askTriggerLabel(copy, mk.label, function(e)
            DungeonMapDB.markers = DungeonMapDB.markers or {}
            DungeonMapDB.markers[mk.instance] = DungeonMapDB.markers[mk.instance] or {}
            DungeonMapDB.markers[mk.instance][mk.floor] = DungeonMapDB.markers[mk.instance][mk.floor] or {}
            local l = DungeonMapDB.markers[mk.instance][mk.floor]
            for _, o in ipairs(l) do -- a recorded copy on this spot already: its label is changed
                if o.kind == e.kind and o.quest == e.quest and math.abs(o.x - e.x) < 0.004 and math.abs(o.y - e.y) < 0.004 then o.label = e.label return end
            end
            l[#l + 1] = e
        end)
    end
end

-- `at` (optional): { floor = uiMapID, x, y } puts the marker exactly there (a click on a marker that is already there: a quest hand-in on a pick-up
-- spot), instead of where the cursor is.
function ns.EditPlaceMarker(canvas, state, at)
    local floors = ns.GetFloors(state.instanceID, state.wing)
    local floor = floors and floors[state.floorIndex]
    if not floor then return end
    local triggerBoss
    if ns.MARKER_KINDS[ns.editKind] and ns.MARKER_KINDS[ns.editKind].quest and not (ns.editQuest and ns.QuestById(state.instanceID, ns.editQuest)) then
        ns.Print("Pick the quest first: open the Quests tab and click the quest this marker is for, then click the map.")
        return
    end
    if ns.editKind == "trigger" then -- a trigger belongs to the boss selected in the list
        for _, b in ipairs(ns.GetBosses(state.instanceID, state.diff, state.wing)) do
            if b.id == state.selected and not b.trash then triggerBoss = b.name end
        end
        if not triggerBoss then
            ns.Print("Select the boss in the list first: a trigger belongs to the boss it starts.")
            return
        end
    end
    local x, y
    if at then
        floor, x, y = { uiMapID = at.floor, name = ns.FloorName(state.instanceID, at.floor) }, at.x, at.y
    else
        local left, top = canvas:GetLeft(), canvas:GetTop()
        local scale = canvas:GetEffectiveScale()
        local cx, cy = GetCursorPosition()
        x = (cx / scale - left) / canvas:GetWidth()
        y = (top - cy / scale) / canvas:GetHeight()
        if x < 0 or x > 1 or y < 0 or y > 1 then return end
        if floor.combined then
            local fid, fx, fy = ns.CombinedInverse(floor, x, y)
            if not fid then return end
            floor, x, y = { uiMapID = fid, name = ns.FloorName(state.instanceID, fid) }, fx, fy
        end
    end
    -- the same kind for the same quest already stands here (a double click): not a second one
    if ns.MARKER_KINDS[ns.editKind].quest then
        for _, o in ipairs(ns.GetMarkers(state.instanceID, floor.uiMapID)) do
            if o.kind == ns.editKind and o.quest == ns.editQuest and math.abs(o.x - x) < 0.003 and math.abs(o.y - y) < 0.003 then
                ns.Print(format("%s for this quest is already here.", ns.MARKER_KINDS[ns.editKind].label))
                return
            end
        end
    end
    DungeonMapDB.markers = DungeonMapDB.markers or {}
    local m = DungeonMapDB.markers
    m[state.instanceID] = m[state.instanceID] or {}
    m[state.instanceID][floor.uiMapID] = m[state.instanceID][floor.uiMapID] or {}
    local entry = { kind = ns.editKind, x = x, y = y, boss = triggerBoss }
    if ns.MARKER_KINDS[ns.editKind].quest then entry.quest = ns.editQuest end -- a quest marker belongs to the quest picked in the Quests tab
    table.insert(m[state.instanceID][floor.uiMapID], entry)
    if triggerBoss or ns.editKind == "questitem" or ns.MARKER_KINDS[ns.editKind].npc or ns.MARKER_KINDS[ns.editKind].labelled then askTriggerLabel(entry) end -- a quest can have several item spots: the label says which is which
    -- placing a marker where one was removed before cancels that removal
    local rem = DungeonMapDB.markerRemovals or {}
    for i = #rem, 1, -1 do
        local r = rem[i]
        if r.instance == state.instanceID and r.floor == floor.uiMapID and r.kind == ns.editKind and math.abs(r.x - x) < 0.004 and math.abs(r.y - y) < 0.004 then
            table.remove(rem, i)
        end
    end
    local qn = ns.editQuest and ns.MARKER_KINDS[ns.editKind].quest and ns.QuestById(state.instanceID, ns.editQuest)
    local done = format("%s placed on %s (%.3f, %.3f)%s. Shift-click a marker to remove it.", ns.MARKER_KINDS[ns.editKind].label, floor.name or "this floor", x, y, qn and (" for " .. ns.QuestTitle(qn)) or "")
    ns.Print(done)
    state.editNote = { text = "PLACED: " .. done, untilTime = GetTime() + 5 } -- also on the map, where chat is hidden
    C_Timer.After(5.2, function() ns.RefreshMap() end)
    ns.RefreshMap()
end

-- Edit mode, Quests tab: a click on a quest picks it for the quest markers (start / hand-in / item) placed next
function ns.EditSelectQuest(q)
    if not q then return end
    ns.editQuest = q.id
    ns.RefreshMap() -- the banner on the map names the quest
    ns.Print(format("Quest picked: %s (%d). Click the map to place a %s.", ns.QuestTitle(q), q.id, ns.MARKER_KINDS[ns.editKind] and ns.MARKER_KINDS[ns.editKind].label or "marker"))
end

function ns.RemoveMarker(mk)
    if ns.RouteDropMarker then ns.RouteDropMarker(mk.instance, mk.floor, mk.kind, mk.x, mk.y) end -- steps of a route on this marker go with it
    local gone = ns.GetLinkTargets(mk.instance, mk.floor, mk.x, mk.y) -- a link needs both of its markers (a flight path can have several)
    for i = #gone, 1, -1 do ns.RemoveLink(gone[i].link, mk.instance) end -- last first: a recorded link is removed by its place in the list, which the others would shift
    local list = DungeonMapDB.markers and DungeonMapDB.markers[mk.instance] and DungeonMapDB.markers[mk.instance][mk.floor]
    if mk.db then -- recorded in this game's saved variables only
        if list and list[mk.idx] then
            table.remove(list, mk.idx)
            ns.Print("Marker removed.")
            ns.RefreshMap()
        end
        return
    end
    -- a shipped marker (imported earlier): drop any recorded copy and remember the removal; tools/import_manual.py deletes it from the data
    for i = #(list or {}), 1, -1 do
        local m = list[i]
        if m.kind == mk.kind and m.quest == mk.quest and math.abs(m.x - mk.x) < 0.004 and math.abs(m.y - mk.y) < 0.004 then table.remove(list, i) end
    end
    DungeonMapDB.markerRemovals = DungeonMapDB.markerRemovals or {}
    table.insert(DungeonMapDB.markerRemovals, { instance = mk.instance, floor = mk.floor, kind = mk.kind, x = mk.x, y = mk.y, quest = mk.quest })
    ns.Print("Marker removed (it is deleted from the shipped data by the next import).")
    ns.RefreshMap()
end

-- Link tool (edit mode, "Link floors"): click a marker, then the matching marker on another floor. The icons do not matter (stairs, a hallway,
-- an arrow); shift-clicking an already linked marker removes its link.
function ns.RemoveLink(link, instanceID)
    if link.db then
        local list = DungeonMapDB.markerLinks and DungeonMapDB.markerLinks[instanceID]
        if list and list[link.idx] then table.remove(list, link.idx) end
    else -- a shipped link: remember the removal, tools/import_manual.py deletes it from the data
        DungeonMapDB.linkRemovals = DungeonMapDB.linkRemovals or {}
        table.insert(DungeonMapDB.linkRemovals, { instance = instanceID, fa = link.fa, xa = link.xa, ya = link.ya, fb = link.fb, xb = link.xb, yb = link.yb })
    end
end

function ns.EditLinkClick(mk, unlink)
    local targets = ns.GetLinkTargets(mk.instance, mk.floor, mk.x, mk.y)
    local multi = ns.MarkerMultiLink(mk.kind)
    local from0 = ns.linkFrom
    if #targets > 0 and multi then
        -- a flight path takes any number of links. Shift-click removes ONE: the link to the marker picked before, else the most recent one.
        if unlink then
            local pick
            if from0 then
                for _, t in ipairs(targets) do
                    if t.floor == from0.floor and math.abs(t.x - from0.x) < 0.006 and math.abs(t.y - from0.y) < 0.006 then pick = t end
                end
            end
            pick = pick or targets[#targets]
            ns.RemoveLink(pick.link, mk.instance)
            ns.linkFrom = nil
            local left = #targets - 1
            ns.Print(format("Flight link to %s removed (%d left on this flight path).", ns.FloorName(mk.instance, pick.floor), left))
            ns.LinkNotice(format("Link removed (%d left)", left))
            ns.RefreshMap()
            return
        end
    elseif #targets > 0 then
        local target = targets[1]
        if not unlink then -- a double click must not undo the link it just made: removing needs shift
            ns.LinkNotice("Already linked to " .. ns.FloorName(mk.instance, target.floor) .. " (shift-click to remove the link)")
            ns.RefreshMap()
            return
        end
        ns.RemoveLink(target.link, mk.instance)
        ns.linkFrom = nil
        ns.Print("Link removed. Click the marker again to link it elsewhere.")
        ns.LinkNotice("Link removed")
        ns.RefreshMap()
        return
    end
    local from = ns.linkFrom
    local same = from and from.instance == mk.instance and from.floor == mk.floor and math.abs(from.x - mk.x) < 0.006 and math.abs(from.y - mk.y) < 0.006
    if same then -- the picked marker clicked again: let go of it
        ns.linkFrom = nil
        ns.LinkNotice("Selection cleared")
    elseif not from or from.instance ~= mk.instance then
        ns.linkFrom = { instance = mk.instance, floor = mk.floor, x = mk.x, y = mk.y }
        ns.Print("Marker selected. Now click the matching marker.")
    else
        for _, t in ipairs(ns.GetLinkTargets(mk.instance, from.floor, from.x, from.y)) do -- these two are joined already (flight paths can be picked in any order)
            if t.floor == mk.floor and math.abs(t.x - mk.x) < 0.006 and math.abs(t.y - mk.y) < 0.006 then
                ns.linkFrom = nil
                ns.LinkNotice("Already linked (shift-click to remove)")
                ns.RefreshMap()
                return
            end
        end
        DungeonMapDB.markerLinks = DungeonMapDB.markerLinks or {}
        local l = DungeonMapDB.markerLinks
        l[mk.instance] = l[mk.instance] or {}
        table.insert(l[mk.instance], { fa = from.floor, xa = from.x, ya = from.y, fb = mk.floor, xb = mk.x, yb = mk.y })
        -- a removal of this very link recorded earlier is cancelled
        local rem = DungeonMapDB.linkRemovals or {}
        for i = #rem, 1, -1 do
            local r = rem[i]
            -- (by position, not by floor: in a dungeon whose links all join the same floor (Sunken Temple) a match by floor brought every removed link back)
            local function at(f, x, y, g, gx, gy) return f == g and math.abs(x - gx) < 0.006 and math.abs(y - gy) < 0.006 end
            if r.instance == mk.instance and ((at(r.fa, r.xa, r.ya, from.floor, from.x, from.y) and at(r.fb, r.xb, r.yb, mk.floor, mk.x, mk.y))
                or (at(r.fa, r.xa, r.ya, mk.floor, mk.x, mk.y) and at(r.fb, r.xb, r.yb, from.floor, from.x, from.y))) then table.remove(rem, i) end
        end
        ns.linkFrom = nil
        ns.Print("Floors linked. Clicking either marker outside edit mode now opens the other floor.")
        local letter = ns.LinkLetter(mk.instance, mk.floor, mk.x, mk.y)
        ns.LinkNotice(from.floor == mk.floor and format("Linked as %s", letter or "?") or
            format("Linked (%s): %s <-> %s", letter or "?", ns.FloorName(mk.instance, from.floor), ns.FloorName(mk.instance, mk.floor)))
    end
    ns.RefreshMap()
end

-- Route tool (edit mode, "Route"): a click on the map adds a point, a click on a boss pin adds a stop at that boss, shift-click removes the last point.
local function cursorOnMap(canvas)
    local left, top = canvas:GetLeft(), canvas:GetTop()
    local scale = canvas:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    local x = (cx / scale - left) / canvas:GetWidth()
    local y = (top - cy / scale) / canvas:GetHeight()
    if x < 0 or x > 1 or y < 0 or y > 1 then return nil end
    return x, y
end

-- Where a point of the route is drawn on the shown map (fractions of the canvas), nil when it is not on it.
local function routeShown(floor, p)
    if floor.combined then return ns.CombinedPoint(floor, p.f, p.x, p.y) end
    if p.f == floor.uiMapID then return p.x, p.y end
end

-- The route point under the mouse (within 10 pixels), or nil. Only points the mouse can reach: a boss pin or a marker on top takes the click.
function ns.RouteHitPoint(canvas, state)
    local floors = ns.GetFloors(state.instanceID, state.wing)
    local floor = floors and floors[state.floorIndex]
    local x, y = cursorOnMap(canvas)
    if not (floor and x) then return nil end
    local route = ns.GetRoute(state.instanceID, state.wing) or {}
    local W, H = canvas:GetWidth(), canvas:GetHeight()
    local best, bestD = nil, 10
    for i, p in ipairs(route) do
        local px, py = routeShown(floor, p)
        if px then
            local d = math.sqrt(((x - px) * W) ^ 2 + ((y - py) * H) ^ 2)
            if d <= bestD then best, bestD = i, d end
        end
    end
    return best
end

-- Move a plain point of the route to the mouse (dragging).
function ns.RouteMoveTo(canvas, state, index)
    local floors = ns.GetFloors(state.instanceID, state.wing)
    local floor = floors and floors[state.floorIndex]
    local route = ns.GetRoute(state.instanceID, state.wing)
    local p = route and route[index]
    local x, y = cursorOnMap(canvas)
    if not (floor and p and x) then return false end
    local f = floor.uiMapID
    if floor.combined then
        local fid, fx, fy = ns.CombinedInverse(floor, x, y)
        if not fid then return false end
        f, x, y = fid, fx, fy
    end
    p.f, p.x, p.y = f, x, y
    return true
end

function ns.EditRouteClick(canvas, state, undo)
    if undo then
        if ns.RouteUndo(state.instanceID, state.wing) then ns.RefreshMap() end
        return
    end
    local floors = ns.GetFloors(state.instanceID, state.wing)
    local floor = floors and floors[state.floorIndex]
    local x, y = cursorOnMap(canvas)
    if not (floor and x) then return end
    local dispX, dispY = x, y
    local f = floor.uiMapID
    if floor.combined then
        local fid, fx, fy = ns.CombinedInverse(floor, x, y)
        if not fid then return end
        f, x, y = fid, fx, fy
    end
    if IsControlKeyDown and IsControlKeyDown() then
        -- Ctrl-click on a line of the route: a new point on that leg, where you clicked
        local route = ns.GetRoute(state.instanceID, state.wing) or {}
        local W, H = canvas:GetWidth(), canvas:GetHeight()
        local function shown(p) return routeShown(floor, p) end
        local best, bestD = nil, 10 -- pixels
        for i = 1, #route - 1 do
            local a, b = route[i], route[i + 1]
            local ax, ay = shown(a)
            local bx, by = shown(b)
            if ax and bx and not b.pair then
                local px, py = (dispX - ax) * W, (dispY - ay) * H
                local sx, sy = (bx - ax) * W, (by - ay) * H
                local len2 = sx * sx + sy * sy
                local t = len2 > 0 and math.max(0, math.min(1, (px * sx + py * sy) / len2)) or 0
                local d = math.sqrt((px - t * sx) ^ 2 + (py - t * sy) ^ 2)
                if d < bestD then best, bestD = i, d end
            end
        end
        if best then
            ns.RouteInsert(state.instanceID, state.wing, best, { f = f, x = x, y = y })
            ns.RefreshMap()
        else
            ns.Print("Ctrl-click on a line of the route to add a point on it.")
        end
        return
    end
    ns.RouteAdd(state.instanceID, state.wing, { f = f, x = x, y = y })
    ns.RefreshMap()
end

function ns.EditRouteStop(boss)
    local state = ns.GetState()
    if not (boss.x and boss.floor) then
        ns.Print(boss.name .. " has no position yet: place it first, then add it to the route.")
        return
    end
    -- A boss is ONE stop of a route (a stop is a reference to the boss), and its pin sits on top of the stop's dot, so the mouse cannot reach the dot:
    -- a click on a boss that is already in the route must not add a second stop (two numbers on one boss).
    --   * the route is cut and the boss is in the grey part: the click joins the new section to it, like a click on a dot of the grey part;
    --   * otherwise the existing stop is selected (to cut there, delete it, or add after it). To move a stop: select it, Delete, select where it
    --     should go, click the boss again.
    local inst, wing = state.instanceID, state.wing
    local route = ns.GetRoute(inst, wing) or {}
    local gap = ns.RouteGap(inst, wing)
    local here, grey, number, n = nil, nil, nil, 0
    for i, p in ipairs(route) do
        if p.boss then
            n = n + 1
            if p.boss == boss.name then
                if gap and i >= gap then grey = grey or i
                elseif not here then here, number = i, n end
            end
        end
    end
    if here then
        ns.routeAt = here
        ns.Print(format("%s is already stop %d of the route: selected it. To move it, press Delete, select where it goes and click it again.", boss.name, number))
    elseif grey then
        local dropped = ns.RouteConnect(inst, wing, grey)
        if dropped and #dropped > 0 then ns.Print("Joined up at " .. boss.name .. ". Removed the stops: " .. table.concat(dropped, ", ") .. " (Undo brings them back).")
        else ns.Print("Joined up at " .. boss.name .. ".") end
    else
        ns.RouteAdd(inst, wing, { f = tonumber(boss.floor), x = boss.x, y = boss.y, boss = boss.name })
        if ns.routePick == boss.name then ns.routePick = nil end -- (the picked up stop is placed by its pin too)
    end
    ns.RefreshMap()
end

-- Route tool: a click on a marker adds a step there (stairs, doors, arrows, triggers ...). A linked marker also adds its other end, so the route
-- continues on the other side (drawn dotted between the two).
function ns.EditRouteMarker(mk)
    local mkind = ns.MARKER_KINDS[mk.kind]
    if mkind and (mkind.npc or mkind.quest) then return end -- a trainer or a quest marker is no step of a route
    local state = ns.GetState()
    local function tagOf(m)
        if m.kind == "trigger" then return m.label end
        return ns.LinkLetter(m.instance, m.floor, m.x, m.y)
    end
    ns.RouteBatch(state.instanceID, state.wing, function()
    ns.RouteAdd(state.instanceID, state.wing, { f = mk.floor, x = mk.x, y = mk.y, kind = mk.kind, tag = tagOf(mk), mboss = mk.boss })
    local to = ns.GetLinkTarget(mk.instance, mk.floor, mk.x, mk.y)
    if to then
        -- the marker at the other end (its icon): look it up by position
        local other
        for _, m in ipairs(ns.GetMarkers(mk.instance, to.floor)) do
            if math.abs(m.x - to.x) < 0.006 and math.abs(m.y - to.y) < 0.006 then other = m end
        end
        ns.RouteAdd(state.instanceID, state.wing, { f = to.floor, x = to.x, y = to.y, kind = other and other.kind or mk.kind,
                                                      tag = other and tagOf(other) or tagOf(mk), pair = true })
    end
    end)
    ns.RefreshMap()
end
