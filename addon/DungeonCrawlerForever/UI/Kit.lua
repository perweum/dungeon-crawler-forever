-- The small UI kit (D-090): the shared sizes and the few building blocks every window of this addon uses, so buttons, tabs and text look and behave the same
-- everywhere. Blizzard's own templates, textures and colours only. New windows reuse these instead of making their own buttons (see docs/DECISIONS.md D-090).
--   Kit.ICON        side of an icon button (the header's gear and minimize, the map tools)
--   Kit.BTN_H       height of a text button; Kit.TAB_H height of a tab; Kit.ROW_H height of a list row
--   Kit.PAD, Kit.GAP  the padding inside a panel and the gap between neighbours
--   Kit.IconButton  a red Blizzard button with a drawn or textured icon, a tooltip and an action
--   Kit.Fit / Kit.Wrap  text that must fit a width: one line cut with "...", or wrapped
--   Kit.Measure     the width a text takes in a font
--   Kit.TabPlan     which look the tabs of a strip take so that all of them fit (pure: it is tested without the game)
local _, ns = ...

local Kit = { ICON = 26, BTN_H = 22, TAB_H = 28, ROW_H = 36, PAD = 12, GAP = 6 }
ns.Kit = Kit

-- The pages of the header's tabs (Bosses, Quests, Highscore) share one frame: the same margin to the window, the same gap between boxes, the same bottom edge, the
-- same text sizes (the boxes' gold title, rows in the normal sizes). New pages take their numbers from here.
Kit.PAGE = { margin = 12, gap = 8, bottom = 8 }

-- Type scale ------------------------------------------------------------------------------------------------------------------------
-- One scale of text sizes for the pages (D-112), by role, so the hierarchy is the same everywhere: Kit.Type(wide) returns the font objects to use.
--   display  the name of the thing a detail pane is about       head   a section heading (gold)      body   the main text and the names in a list
--   name     a gold name in a list (an ability, a loot percentage)
--   small    secondary text (what to do, a time, a stat)         dim    quiet notes (grey)             note   a short gold explanation
-- The compact window (the panel beside the map) keeps the game's own sizes (16 / 12 / 12 / 10 / 10 / 10). The full-size page has room: 22 / 16 / 14 / 12 / 12 / 12,
-- each step big enough to tell apart and none bigger than a heading needs. Made from the game's own font file; a client without CreateFont gets the nearest stock font.
local COMPACT = { display = "GameFontNormalLarge", head = "GameFontNormal", body = "GameFontHighlight", small = "GameFontHighlightSmall", dim = "GameFontDisableSmall", note = "GameFontNormalSmall", name = "GameFontNormal" }
local WIDE_STOCK = { display = "GameFontNormalHuge", head = "GameFontNormalLarge", body = "GameFontHighlightLarge", small = "GameFontHighlight", dim = "GameFontDisable", note = "GameFontNormal", name = "GameFontNormalLarge" }
local WIDE_SIZE = { display = 22, head = 16, body = 14, small = 12, dim = 12, note = 12, name = 14 }
local WIDE_COLOR = { display = { 1, 0.82, 0 }, head = { 1, 0.82, 0 }, body = { 1, 1, 1 }, small = { 1, 1, 1 }, dim = { 0.5, 0.5, 0.5 }, note = { 1, 0.82, 0 }, name = { 1, 0.82, 0 } }
local wideSet
function Kit.Type(wide)
    if not wide then return COMPACT end
    if wideSet then return wideSet end
    local out = {}
    local path = GameFontNormal and GameFontNormal.GetFont and GameFontNormal:GetFont()
    for role, size in pairs(WIDE_SIZE) do
        local name = "DungeonCrawlerType_" .. role
        local ok = false
        if CreateFont and path then
            local f = _G[name] or CreateFont(name)
            if f and f.SetFont and f.SetTextColor then
                f:SetFont(path, size, "")
                local c = WIDE_COLOR[role]
                f:SetTextColor(c[1], c[2], c[3])
                ok = true
            end
        end
        out[role] = ok and name or WIDE_STOCK[role]
    end
    wideSet = out
    return out
end

-- Icon button -----------------------------------------------------------------------------------------------------------------------
-- draw(button) puts the picture on the button: Kit.Icons.gear, Kit.Icons.minimize or a function of your own.
Kit.Icons = {
    gear = function(b)
        b.icon = b:CreateTexture(nil, "OVERLAY")
        b.icon:SetSize(16, 16)
        b.icon:SetPoint("CENTER", 0, 0)
        b.icon:SetTexture("Interface\\Buttons\\UI-OptionsButton")
    end,
    -- a plain bar: "minimize" (the panel shrinks to its tab, it does not close)
    minimize = function(b)
        b.icon = b:CreateTexture(nil, "OVERLAY")
        b.icon:SetSize(12, 3)
        b.icon:SetPoint("CENTER", 0, -1)
        b.icon:SetColorTexture(1, 0.82, 0, 1)
    end,
}

function Kit.IconButton(parent, draw, title, tip, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(Kit.ICON, Kit.ICON)
    if type(draw) == "string" then draw = Kit.Icons[draw] end
    if draw then draw(b) end
    b.title, b.tip = title, tip
    b:SetScript("OnClick", function(self) if onClick then onClick(self) end end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText(self.title or "")
        if self.tip then GameTooltip:AddLine(self.tip, 1, 1, 1, true) end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    return b
end

-- The game's own minus / plus (the collapse and expand buttons of the damage meter and the quest tracker): state "collapse" = "-", "expand" = "+".
-- Falls back to a red button with a drawn bar or cross on a client without the atlas.
local function hasAtlas(name) return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil end
Kit.Icons.plus = function(b)
    b.icon = b:CreateTexture(nil, "OVERLAY")
    b.icon:SetSize(12, 3)
    b.icon:SetPoint("CENTER", 0, 0)
    b.icon:SetColorTexture(1, 0.82, 0, 1)
    b.icon2 = b:CreateTexture(nil, "OVERLAY")
    b.icon2:SetSize(3, 12)
    b.icon2:SetPoint("CENTER", 0, 0)
    b.icon2:SetColorTexture(1, 0.82, 0, 1)
end

function Kit.StateButton(parent, state, title, tip, onClick)
    local base = "ui-questtrackerbutton-" .. state .. "-all"
    if hasAtlas(base) and hasAtlas(base .. "-pressed") then
        local b = CreateFrame("Button", nil, parent)
        b:SetSize(Kit.ICON, Kit.ICON)
        b:SetNormalAtlas(base)
        b:SetPushedAtlas(base .. "-pressed")
        if hasAtlas("ui-questtrackerbutton-red-highlight") then b:SetHighlightAtlas("ui-questtrackerbutton-red-highlight", "ADD") end
        b.title, b.tip = title, tip
        b:SetScript("OnClick", function(self) if onClick then onClick(self) end end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText(self.title or "")
            if self.tip then GameTooltip:AddLine(self.tip, 1, 1, 1, true) end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", GameTooltip_Hide)
        return b
    end
    return Kit.IconButton(parent, state == "collapse" and Kit.Icons.minimize or Kit.Icons.plus, title, tip, onClick)
end

-- Text that fits ---------------------------------------------------------------------------------------------------------------------
-- One line in a fixed width: the game cuts it with "..." when it is longer. Left aligned.
function Kit.Fit(fs, width)
    fs:SetWidth(math.max(10, width))
    fs:SetWordWrap(false)
    fs:SetJustifyH("LEFT")
    return fs
end

-- Several lines in a fixed width. Left aligned.
function Kit.Wrap(fs, width)
    fs:SetWidth(math.max(10, width))
    fs:SetWordWrap(true)
    fs:SetJustifyH("LEFT")
    return fs
end

local meter
function Kit.Measure(fontObject, text)
    if not meter then
        meter = UIParent:CreateFontString(nil, "OVERLAY")
        meter:Hide()
    end
    meter:SetFontObject(fontObject or "GameFontNormal")
    meter:SetText(text or "")
    return meter:GetStringWidth() or 0
end

-- Scroll fade ------------------------------------------------------------------------------------------------------------------------
-- A soft fade at the bottom edge of a scroll frame while there is more below, so it is clear that the content goes on (gone at the end and when
-- everything fits). color = { r, g, b } of the surface under it (default: the panel's dark brown). Returns the fade frame.
function Kit.ScrollFade(scroll, color, height)
    local host = CreateFrame("Frame", nil, scroll:GetParent())
    host:SetFrameLevel(scroll:GetFrameLevel() + 8)
    host:EnableMouse(false)
    host:SetHeight(height or 34)
    host:SetPoint("BOTTOMLEFT", scroll, "BOTTOMLEFT", 0, 0)
    host:SetPoint("BOTTOMRIGHT", scroll, "BOTTOMRIGHT", 0, 0)
    local c = color or { 0.05, 0.04, 0.03 }
    local tex = host:CreateTexture(nil, "OVERLAY")
    tex:SetAllPoints()
    if tex.SetGradient and CreateColor then -- transparent at the top, the surface's colour at the bottom
        local ok = pcall(tex.SetGradient, tex, "VERTICAL", CreateColor(c[1], c[2], c[3], 0.96), CreateColor(c[1], c[2], c[3], 0))
        if not ok then tex:SetColorTexture(c[1], c[2], c[3], 0.5) end
    else
        tex:SetColorTexture(c[1], c[2], c[3], 0.5)
    end
    function host:Update()
        local range = tonumber(scroll.GetVerticalScrollRange and scroll:GetVerticalScrollRange()) or 0
        local cur = tonumber(scroll.GetVerticalScroll and scroll:GetVerticalScroll()) or 0
        self:SetShown(scroll:IsVisible() and range > 1 and cur < range - 2)
    end
    scroll:HookScript("OnVerticalScroll", function() host:Update() end)
    scroll:HookScript("OnScrollRangeChanged", function() host:Update() end)
    scroll:HookScript("OnShow", function() host:Update() end)
    scroll:HookScript("OnHide", function() host:Hide() end)
    host:Update()
    return host
end

-- Tabs -------------------------------------------------------------------------------------------------------------------------------
-- items = { { text = width of the full label, count = width of the count only (0 for none) }, ... }, icon = width of the tab icon, avail = the strip's width,
-- gap = space between the tabs, pad = space inside a tab on each side. One look for the whole strip, the richest one in which every tab fits:
--   "full"  icon and label ("Highscore (1)")        "count"  icon and the count ("(1)"); no count: the icon alone          "icon"  the icon alone
function Kit.TabPlan(avail, items, icon, gap, pad)
    local n = #items
    if n == 0 then return "full", 0 end
    local w = math.floor((avail - (n - 1) * gap) / n)
    local function fits(field)
        for _, it in ipairs(items) do
            local t = it[field] or 0
            local need = 2 * pad + icon + (t > 0 and (gap + t) or 0)
            if need > w then return false end
        end
        return true
    end
    if fits("text") then return "full", w end
    if fits("count") then return "count", w end
    return "icon", w
end

-- The label a tab shows in a look; the full label is always in its tooltip.
function Kit.TabLabel(mode, label, count)
    if mode == "full" then return label end
    if mode == "count" then return count or "" end
    return ""
end

-- Tier borders (D-095): the game's own tooltip border (a neutral edge), tinted. Kit.TierBorder(frame) puts one around a frame; border:SetTier(tier) colours it:
-- "iron" | "bronze" | "silver" | "gold" | nil (a dim, plain edge: nothing earned yet).
Kit.TIER = {
    iron = { 0.62, 0.64, 0.68 }, bronze = { 0.8, 0.5, 0.22 }, silver = { 0.86, 0.88, 0.95 }, gold = { 1, 0.82, 0.1 },
}
Kit.TIER_NAME = { iron = "Iron", bronze = "Bronze", silver = "Silver", gold = "Gold" }
function Kit.TierBorder(frame, edge, pad)
    edge, pad = edge or 12, pad or 3 -- edge: the border's thickness; pad: how far outside the frame it is drawn (the art has a clear margin inside, so the line itself lands on the frame's edge)
    local b = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    pcall(b.SetBackdrop, b, { edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = edge })
    b:SetPoint("TOPLEFT", -pad, pad)
    b:SetPoint("BOTTOMRIGHT", pad, -pad)
    b:SetFrameLevel(frame:GetFrameLevel() + 3)
    function b:SetTier(tier)
        local c = tier and Kit.TIER[tier]
        if c then pcall(self.SetBackdropBorderColor, self, c[1], c[2], c[3], 1)
        else pcall(self.SetBackdropBorderColor, self, 0.35, 0.28, 0.16, 0.9) end
    end
    b:SetTier(nil)
    return b
end

-- Kit.Grain(texture, w, h, seed, atlas): the grainy brown texture at its own scale (never stretched): a w x h piece of the atlas, cut from a place that depends on
-- the seed, so every row looks a little different. If the atlas is smaller than the piece it is stretched, as before. Returns false when this client lacks the atlas.
function Kit.Grain(tex, w, h, seed, atlas)
    atlas = atlas or "heavybronze-frame-background"
    local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas)
    if not (info and pcall(tex.SetAtlas, tex, atlas)) then return false end
    local aw, ah = tonumber(info.width) or 0, tonumber(info.height) or 0
    local l, r, t, b = info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord
    if not (aw > 0 and ah > 0 and l and r and t and b) then return true end
    local fw, fh = math.min(1, w / aw), math.min(1, h / ah)
    local ox = ((seed * 0.6180339) % 1) * (1 - fw)
    local oy = ((seed * 0.4142135) % 1) * (1 - fh)
    tex:SetTexCoord(l + (r - l) * ox, l + (r - l) * (ox + fw), t + (b - t) * oy, t + (b - t) * (oy + fh))
    return true
end

-- Sub-tabs: the header's tabs (UI/Shell.lua) in small, for a page that has views of its own (Quests: Journey | List). Same states everywhere: muted gold, white on
-- hover, one pixel down when pressed, gold with a gold line below when selected. b:SetSelected(on); the width follows the label.
function Kit.SubTab(parent, label, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(26)
    b.controllerFocusAnchor = true
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.text:SetText(label)
    b.hover = b:CreateTexture(nil, "BACKGROUND")
    b.hover:SetAllPoints()
    b.hover:Hide()
    b.under = b:CreateTexture(nil, "ARTWORK")
    b.under:SetPoint("BOTTOMLEFT", 4, 0); b.under:SetPoint("BOTTOMRIGHT", -4, 0); b.under:SetHeight(2)
    b.under:SetColorTexture(1, 0.82, 0, 1)
    b.under:Hide()
    b:SetWidth(Kit.Measure("GameFontNormal", label) + 28)
    b.icon = {} -- (the old view buttons carried pictures; none here)
    function b:Paint()
        if self.on then self.text:SetTextColor(1, 0.82, 0)
        elseif self.over then self.text:SetTextColor(1, 1, 1)
        else self.text:SetTextColor(0.85, 0.78, 0.6) end
        if self.down then self.hover:SetColorTexture(0, 0, 0, 0.28); self.hover:Show()
        else self.hover:SetColorTexture(1, 0.9, 0.6, 0.10); self.hover:SetShown(self.over and not self.on and true or false) end
        self.text:ClearAllPoints()
        self.text:SetPoint("CENTER", 0, self.down and -1 or 0)
    end
    function b:SetSelected(on)
        self.on = on and true or false
        self.under:SetShown(self.on)
        self:Paint()
    end
    b:SetScript("OnEnter", function(self) self.over = true; self:Paint() end)
    b:SetScript("OnLeave", function(self) self.over, self.down = false, false; self:Paint() end)
    b:SetScript("OnMouseDown", function(self) self.down = true; self:Paint() end)
    b:SetScript("OnMouseUp", function(self) self.down = false; self:Paint() end)
    b:SetScript("OnClick", function(self) if onClick then onClick(self) end end)
    b:Paint()
    return b
end

-- Smooth mouse wheel for a scroll frame. The game's own handler moves the list by half its height in one go and, worse, works from the (hidden) scroll bar's value:
-- a list that was scrolled by code (the journal opening on your level) had a bar value of 0, so the wheel could not scroll up until it had been scrolled down first.
-- This one reads the frame's own position, moves a fixed distance per notch (a few rows), and eases towards the target over a fraction of a second; a quick spin adds up.
local WHEEL_STEP = 64       -- pixels per notch
local WHEEL_EASE = 16       -- how fast the position follows the target (per second)
function Kit.SmoothWheel(scroll, step)
    if scroll.dcWheel then return end
    scroll.dcWheel = true
    local target
    local driver = CreateFrame("Frame", nil, scroll)
    driver:Hide()
    local function range()
        local child = scroll:GetScrollChild()
        return math.max(0, (child and child:GetHeight() or 0) - (scroll:GetHeight() or 0))
    end
    driver:SetScript("OnUpdate", function(self, dt)
        local cur = tonumber(scroll:GetVerticalScroll()) or 0
        if not target then self:Hide() return end
        local diff = target - cur
        if math.abs(diff) < 0.6 then
            scroll.dcMoving = true; scroll:SetVerticalScroll(target); scroll.dcMoving = nil
            target = nil
            self:Hide()
            return
        end
        scroll.dcMoving = true
        scroll:SetVerticalScroll(cur + diff * math.min(1, dt * WHEEL_EASE))
        scroll.dcMoving = nil
    end)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(_, delta)
        local r = range()
        if r <= 0 then return end
        local base = target or tonumber(scroll:GetVerticalScroll()) or 0
        target = math.max(0, math.min(r, base - delta * (step or WHEEL_STEP) * (IsShiftKeyDown and IsShiftKeyDown() and 4 or 1)))
        driver:Show()
    end)
    scroll:HookScript("OnVerticalScroll", function() if not scroll.dcMoving and target then target = nil end end) -- (a drag or code takes over)
    scroll:HookScript("OnHide", function() target = nil; driver:Hide() end)
end

-- A scroll bar whose handle is as long as the part of the list that is in view (the game's own bar has a fixed square handle on this client, so a long list
-- had a handle that jumped). Draggable, a click on the track pages. It also keeps the scroll position inside the list: a list that gets shorter (a search, a
-- filter) or that was scrolled before it had its size is pulled back, instead of showing blank space that needs scrolling up first.
function Kit.ScrollBar(scroll)
    if scroll.dcBar then return scroll.dcBar end
    Kit.SmoothWheel(scroll)
    local classic = scroll.ScrollBar
    if type(classic) == "table" and classic.Hide then
        classic:Hide()
        classic.Show, classic.SetShown = function() end, function() end -- (the layout code shows it when the list is long)
        for _, k in ipairs({ "ScrollUpButton", "ScrollDownButton" }) do
            local b = classic[k] or (scroll.GetName and scroll:GetName() and _G[scroll:GetName() .. k])
            if type(b) == "table" and b.Hide then b:Hide(); b.Show = function() end end
        end
    end
    local bar = CreateFrame("Frame", nil, scroll:GetParent())
    bar:SetWidth(9)
    bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 9, -2)
    bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 9, 2)
    bar:SetFrameLevel(scroll:GetFrameLevel() + 6)
    bar:EnableMouse(true)
    bar.track = bar:CreateTexture(nil, "BACKGROUND")
    bar.track:SetAllPoints()
    bar.track:SetColorTexture(1, 1, 1, 0.07)
    bar.thumb = CreateFrame("Button", nil, bar)
    bar.thumb:SetWidth(9)
    bar.thumb.tex = bar.thumb:CreateTexture(nil, "ARTWORK")
    bar.thumb.tex:SetAllPoints()
    bar.thumb.tex:SetColorTexture(0.62, 0.47, 0.24, 0.9)
    bar.thumb.controllerSkip = true
    local function metrics()
        local child = scroll:GetScrollChild()
        local view = scroll:GetHeight() or 0
        local content = child and child:GetHeight() or 0
        return view, content, math.max(0, content - view)
    end
    function bar:Update()
        local view, content, range = metrics()
        local cur = tonumber(scroll:GetVerticalScroll()) or 0
        if cur > range + 0.5 then cur = range; scroll:SetVerticalScroll(range) end -- never beyond the end of the list
        if cur < 0 then cur = 0; scroll:SetVerticalScroll(0) end
        local on = range > 1 and scroll:IsVisible()
        self:SetShown(on and true or false)
        if not on then return end
        local trackH = self:GetHeight() or 100
        local h = math.max(26, math.min(trackH, trackH * view / math.max(content, 1)))
        self.thumb:SetHeight(h)
        self.thumb:ClearAllPoints()
        self.thumb:SetPoint("TOP", self, "TOP", 0, -((trackH - h) * cur / range))
    end
    bar.thumb:SetScript("OnEnter", function(self) self.tex:SetColorTexture(0.85, 0.66, 0.32, 1) end)
    bar.thumb:SetScript("OnLeave", function(self) if not self.drag then self.tex:SetColorTexture(0.62, 0.47, 0.24, 0.9) end end)
    bar.thumb:SetScript("OnMouseDown", function(self)
        local _, y = GetCursorPosition()
        self.drag, self.y0, self.off0 = true, y / self:GetEffectiveScale(), tonumber(scroll:GetVerticalScroll()) or 0
        self:SetScript("OnUpdate", function(this)
            local _, cy = GetCursorPosition()
            local view, content, range = metrics()
            local trackH = bar:GetHeight() or 100
            local room = math.max(1, trackH - this:GetHeight())
            local off = this.off0 + (this.y0 - cy / this:GetEffectiveScale()) * range / room
            scroll:SetVerticalScroll(math.max(0, math.min(range, off)))
        end)
    end)
    bar.thumb:SetScript("OnMouseUp", function(self)
        self.drag = nil
        self:SetScript("OnUpdate", nil)
        self.tex:SetColorTexture(0.62, 0.47, 0.24, 0.9)
    end)
    bar:SetScript("OnMouseDown", function(self) -- a click on the track: one page towards it
        local view, content, range = metrics()
        local _, cy = GetCursorPosition()
        local top = self.thumb:GetTop()
        local cur = tonumber(scroll:GetVerticalScroll()) or 0
        local dir = (top and cy / self:GetEffectiveScale() > top) and -1 or 1
        scroll:SetVerticalScroll(math.max(0, math.min(range, cur + dir * view * 0.9)))
    end)
    scroll:HookScript("OnVerticalScroll", function() bar:Update() end)
    scroll:HookScript("OnScrollRangeChanged", function() bar:Update() end)
    scroll:HookScript("OnSizeChanged", function() bar:Update() end)
    scroll:HookScript("OnShow", function() bar:Update() end)
    scroll:HookScript("OnHide", function() bar:Hide() end)
    scroll.dcBar = bar
    bar:Update()
    return bar
end

return Kit
