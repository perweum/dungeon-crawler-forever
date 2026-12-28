-- The map style choice: shown to every player once, a few seconds after the first login with a version that has both map styles. A title that says what to do, two
-- pictures of the same dungeon (Razorfen Kraul), the illustrated map and the in-game map (built from the game's own minimap tiles); click the one you want as the default.
-- The choice is remembered (DungeonMapDB.mapStyle, styleAsked, styleChoice). Closing the window without a pick keeps what is set and asks again at the next login, twice at most.
-- Pictures: Art/style-illustrated.blp and Art/style-ingame.blp (tools/make_style_previews.py). /dm maps shows it again, marking the current choice; the choice is also
-- the "Use the in-game maps" option of the Settings tab.
local _, ns = ...

local PIC_W, PIC_H = 300, 200
local PAD, GAP, TITLE_H = 18, 24, 26
local WIDTH = 2 * PAD + 2 * PIC_W + GAP
local ART = "Interface\\AddOns\\DungeonCrawlerForever\\Art\\"
local V = 342 / 512 -- the picture fills the top 342 rows of its 512 x 512 texture
local GOLD = "|cffffd100"
local BANNER = ART .. "dc-banner" -- the wide Dungeon Crawler banner (1024 x 256, the top 170 rows hold the picture; tools/make_banner.py)
local BANNER_V = 170 / 256
local BANNER_H = math.floor((WIDTH - 16) * 170 / 1024 + 0.5)
-- vertical rhythm: related things sit close (S), a label and its content (M), groups are set apart (L)
local S, M, L = 6, 12, 22
local DESC_H = 48 -- room for three lines of description, so the buttons of both cards line up
local BTN_H = 28
local MAX_SKIPS = 2
local f

local CHOICES = {
    { style = "painted", tex = ART .. "style-illustrated", name = "Illustrated maps",
      text = "Hand-drawn maps in the game's own style: clean, easy to read and made for each dungeon.", button = "Use illustrated maps" },
    { style = "stitched", tex = ART .. "style-ingame", name = "In-game maps",
      text = "Built from the game's own minimap tiles: the real layout, every corridor and room where it is.", button = "Use in-game maps" },
}

local function choose(style)
    DungeonMapDB.mapStyle = style
    DungeonMapDB.styleChoice = style
    DungeonMapDB.styleAsked = true
    f.chosen = true
    f:Hide()
    if ns.RefreshMap then pcall(ns.RefreshMap) end
    ns.Print((style == "stitched" and "In-game maps" or "Illustrated maps") .. " it is. You can change it at any time: Settings tab > \"Use the in-game maps\".")
end

local function build()
    f = ns.NewWindow("DungeonMapStylePick")
    f:SetWidth(WIDTH)
    f:SetPoint("CENTER", 0, 40)
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetClampedToScreen(true)
    if f.SetTitle then f:SetTitle("Dungeon Crawler") end

    local y = TITLE_H
    f.banner = f:CreateTexture(nil, "ARTWORK")
    f.banner:SetSize(WIDTH - 16, BANNER_H)
    f.banner:SetPoint("TOP", 0, -y)
    f.banner:SetTexture(BANNER)
    f.banner:SetTexCoord(0, 1, 0, BANNER_V)
    y = y + BANNER_H + L

    -- what to do: a title, then one line that says how
    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    f.title:SetPoint("TOP", 0, -y)
    f.title:SetText("Choose your default map")
    y = y + 26 + S
    f.sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.sub:SetPoint("TOP", 0, -y)
    f.sub:SetText("Every dungeon can be shown in two looks. Click the one you want to start with.")
    y = y + 16 + L

    f.cards = {}
    local buttons = {}
    for i, c in ipairs(CHOICES) do
        local x = PAD + (i - 1) * (PIC_W + GAP)
        local cy = y
        local pic = CreateFrame("Button", nil, f)
        pic:SetSize(PIC_W, PIC_H)
        pic:SetPoint("TOPLEFT", x, -cy)
        pic.tex = pic:CreateTexture(nil, "ARTWORK")
        pic.tex:SetAllPoints()
        pic.tex:SetTexture(c.tex)
        pic.tex:SetTexCoord(0, 1, 0, V)
        pic.border = CreateFrame("Frame", nil, pic, "BackdropTemplate")
        pic.border:SetPoint("TOPLEFT", -3, 3)
        pic.border:SetPoint("BOTTOMRIGHT", 3, -3)
        pic.border:SetBackdrop({ edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12 })
        pic.border:SetBackdropBorderColor(0.55, 0.45, 0.2, 1)
        pic:SetScript("OnEnter", function(self) self.border:SetBackdropBorderColor(1, 0.82, 0, 1) end)
        pic:SetScript("OnLeave", function(self) self.border:SetBackdropBorderColor(0.55, 0.45, 0.2, 1) end)
        pic:SetScript("OnClick", function() choose(c.style) end)
        cy = cy + PIC_H + M

        local name = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        name:SetPoint("TOPLEFT", x, -cy)
        name:SetText(GOLD .. c.name .. "|r")
        local current = f:CreateFontString(nil, "OVERLAY", "GameFontGreenSmall")
        current:SetPoint("TOPRIGHT", f, "TOPLEFT", x + PIC_W, -(cy + 4))
        current:SetText("Your current choice")
        current:Hide()
        cy = cy + 20 + S
        local text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        text:SetPoint("TOPLEFT", x, -cy)
        text:SetSize(PIC_W, DESC_H)
        text:SetJustifyH("LEFT")
        text:SetJustifyV("TOP")
        text:SetSpacing(2)
        text:SetText(c.text)
        cy = cy + DESC_H + M

        local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(PIC_W, BTN_H)
        b:SetPoint("TOPLEFT", x, -cy)
        b:SetText(c.button)
        b:SetScript("OnClick", function() choose(c.style) end)
        buttons[#buttons + 1] = b
        f.cards[i] = { pic = pic, button = b, current = current, style = c.style }
        f.cardsBottom = cy + BTN_H
    end
    y = f.cardsBottom + L

    -- the fine print, set apart from the choice by a thin line
    f.rule = f:CreateTexture(nil, "ARTWORK")
    f.rule:SetColorTexture(0.55, 0.45, 0.2, 0.5)
    f.rule:SetPoint("TOPLEFT", PAD, -y)
    f.rule:SetPoint("TOPRIGHT", -PAD, -y)
    f.rule:SetHeight(1)
    y = y + M
    f.foot = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.foot:SetPoint("TOPLEFT", PAD, -y)
    f.foot:SetWidth(WIDTH - 2 * PAD)
    f.foot:SetJustifyH("LEFT")
    f.foot:SetText("You can change this at any time: Settings tab > \"Use the in-game maps\".")
    y = y + 14 + S
    f.ps = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.ps:SetPoint("TOPLEFT", PAD, -y)
    f.ps:SetWidth(WIDTH - 2 * PAD)
    f.ps:SetJustifyH("LEFT")
    f.ps:SetText("P.S. Not all maps are available in each map type.")
    y = y + 14 + L
    f:SetHeight(y)

    f:SetScript("OnHide", function()
        local db = DungeonMapDB
        if not db or f.chosen or db.styleAsked then return end
        db.styleSkips = (db.styleSkips or 0) + 1 -- (closed without a pick: what is set stays; asked again at the next login, MAX_SKIPS times at most)
        if db.styleSkips >= MAX_SKIPS then db.styleAsked = true end
    end)
    if ns.ControllerPopup then ns.ControllerPopup(f, function() return buttons end) end
end

function ns.ShowMapStyleChoice()
    if not (ns.NewWindow and DungeonMapDB) then return false end
    if not f then build() end
    f.chosen = false
    for _, c in ipairs(f.cards) do -- the card of the style that is set now says so (when reopened with /dm maps, or when the player has chosen before)
        c.current:SetShown(DungeonMapDB.styleChoice == c.style or (DungeonMapDB.styleAsked and DungeonMapDB.mapStyle == c.style) or false)
    end
    f:Show()
    return true
end

-- once for every player, a few seconds after login: not in combat, not in an instance, not over another window; tried again every 20 seconds (ten times at most)
local tries = 0
function ns.MaybeMapStyleChoice()
    local db = DungeonMapDB
    if not (ns.isForever and db) or db.styleAsked then return end
    local blocked = (InCombatLockdown and InCombatLockdown()) or (IsInInstance and IsInInstance())
        or (_G.DungeonMapWelcomeFrame and _G.DungeonMapWelcomeFrame:IsShown())
        or (_G.DungeonMapWhatsNew and _G.DungeonMapWhatsNew:IsShown())
        or (_G.DungeonMapRunDone and _G.DungeonMapRunDone:IsShown())
        or (_G.DungeonMapShareConfirm and _G.DungeonMapShareConfirm:IsShown())
    if blocked then
        tries = tries + 1
        if tries < 10 then C_Timer.After(20, ns.MaybeMapStyleChoice) end
        return
    end
    ns.ShowMapStyleChoice()
end
