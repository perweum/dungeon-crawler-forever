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

return Kit
