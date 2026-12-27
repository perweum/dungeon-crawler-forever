-- The map style choice: shown once, a few seconds after the first login with a version that has both map styles. Two pictures of the same dungeon (Razorfen Kraul),
-- the illustrated map and the in-game map (built from the game's own minimap tiles); click the one you want as the default. Closing the window keeps what is set.
-- Pictures: Art/style-illustrated.blp and Art/style-ingame.blp (tools/make_style_previews.py). /dm style-choice shows it again; the choice is also the
-- "Use the in-game maps" option of the Settings tab. DungeonMapDB.styleAsked = it has been shown.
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
local f

local CHOICES = {
    { style = "painted", tex = ART .. "style-illustrated", name = "Illustrated maps",
      text = "Hand-drawn maps in the game's own style: clean, easy to read and made for each dungeon.", button = "Use illustrated maps" },
    { style = "stitched", tex = ART .. "style-ingame", name = "In-game maps",
      text = "Built from the game's own minimap tiles: the real layout, every corridor and room where it is.", button = "Use in-game maps" },
}

local function choose(style)
    DungeonMapDB.mapStyle = style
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
    if f.SetTitle then f:SetTitle("Choose your maps") end

    f.banner = f:CreateTexture(nil, "ARTWORK")
    f.banner:SetSize(WIDTH - 16, BANNER_H)
    f.banner:SetPoint("TOP", 0, -TITLE_H)
    f.banner:SetTexture(BANNER)
    f.banner:SetTexCoord(0, 1, 0, BANNER_V)

    f.intro = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.intro:SetPoint("TOPLEFT", PAD, -(TITLE_H + BANNER_H + 12))
    f.intro:SetWidth(WIDTH - 2 * PAD)
    f.intro:SetJustifyH("LEFT")
    f.intro:SetSpacing(3)
    f.intro:SetText("Dungeon Crawler shows every dungeon in two looks. Click the one you want to start with.")

    local top = TITLE_H + BANNER_H + 12 + 36
    f.cards = {}
    local buttons = {}
    for i, c in ipairs(CHOICES) do
        local x = PAD + (i - 1) * (PIC_W + GAP)
        local pic = CreateFrame("Button", nil, f)
        pic:SetSize(PIC_W, PIC_H)
        pic:SetPoint("TOPLEFT", x, -top)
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

        local name = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        name:SetPoint("TOPLEFT", pic, "BOTTOMLEFT", 0, -12)
        name:SetText(GOLD .. c.name .. "|r")
        local text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        text:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -6)
        text:SetWidth(PIC_W)
        text:SetJustifyH("LEFT")
        text:SetSpacing(2)
        text:SetText(c.text)

        local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(PIC_W, 28)
        b:SetPoint("TOPLEFT", pic, "BOTTOMLEFT", 0, -92)
        b:SetText(c.button)
        b:SetScript("OnClick", function() choose(c.style) end)
        buttons[#buttons + 1] = b
        f.cards[i] = { pic = pic, button = b }
    end

    f.foot = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.foot:SetPoint("TOPLEFT", f.cards[1].button, "BOTTOMLEFT", 0, -14)
    f.foot:SetWidth(WIDTH - 2 * PAD)
    f.foot:SetJustifyH("LEFT")
    f.foot:SetText("You can switch at any time with \"Use the in-game maps\" in the Settings tab. Dungeons that have only one kind of map are not affected.")
    f:SetHeight(top + PIC_H + 92 + 28 + 14 + 30 + 18)

    f:SetScript("OnHide", function(self)
        if DungeonMapDB then DungeonMapDB.styleAsked = true end -- (closed without a pick: what is set stays)
    end)
    if ns.ControllerPopup then ns.ControllerPopup(f, function() return buttons end) end
end

function ns.ShowMapStyleChoice()
    if not (ns.NewWindow and DungeonMapDB) then return false end
    if not f then build() end
    f.chosen = false
    f:Show()
    return true
end

-- once, a few seconds after login: not in combat, not in an instance, not over another window; tried again every 20 seconds (ten times at most)
local tries = 0
function ns.MaybeMapStyleChoice()
    local db = DungeonMapDB
    if not (ns.isForever and db) or db.styleAsked then return end
    if db.mapStyle == "stitched" then db.styleAsked = true return end -- (already chose the in-game maps with the option)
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
