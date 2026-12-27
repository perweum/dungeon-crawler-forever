-- "What's new": the changelog of the installed version, shown once after an update (a few seconds after login, when nothing else is in the way).
-- "Great news" closes it; "Don't show me this again" also turns it off for good (Options > the welcome page, or /dm whatsnew still shows it).
-- A new player (who gets the welcome window) is not shown the changelog of the version they installed. Text: Data/Changelog.lua (tools/gen_changelog.py).
local _, ns = ...

local WIDTH, PAD, TITLE_H = 480, 18, 26
local MAX_BODY = 260
local BANNER = "Interface\\AddOns\\DungeonCrawlerForever\\Art\\dc-banner" -- the wide banner (1024x256, the top 170 rows; tools/make_banner.py)
local BANNER_V = 170 / 256
local BANNER_H = math.floor((WIDTH - 16) * 170 / 1024 + 0.5)
local GOLD = "|cffffd100"
local f

local function version()
    return C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata("DungeonCrawlerForever", "Version")
end

local function build()
    f = ns.NewWindow("DungeonMapWhatsNew")
    f:SetWidth(WIDTH)
    f:SetPoint("CENTER", 0, 60)
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetClampedToScreen(true)
    if f.SetTitle then f:SetTitle("What's new") end

    f.banner = f:CreateTexture(nil, "ARTWORK")
    f.banner:SetSize(WIDTH - 16, BANNER_H)
    f.banner:SetPoint("TOP", 0, -TITLE_H)
    f.banner:SetTexture(BANNER)
    f.banner:SetTexCoord(0, 1, 0, BANNER_V)

    f.head = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.head:SetPoint("TOPLEFT", f.banner, "BOTTOMLEFT", PAD - 8, -10)
    f.head:SetWidth(WIDTH - 2 * PAD)
    f.head:SetJustifyH("LEFT")

    f.scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")

    ns.Kit.SmoothWheel(f.scroll)
    f.scroll:SetPoint("TOPLEFT", f.head, "BOTTOMLEFT", 0, -10)
    f.scroll:SetWidth(WIDTH - 2 * PAD - 26) -- (a scroll frame needs a width of its own; the bar sits in the 26 px to its right)
    f.child = CreateFrame("Frame", nil, f.scroll)
    f.child:SetSize(WIDTH - 2 * PAD - 26, 10)
    f.scroll:SetScrollChild(f.child)
    f.body = f.child:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.body:SetPoint("TOPLEFT")
    f.body:SetWidth(WIDTH - 2 * PAD - 26)
    f.body:SetJustifyH("LEFT")
    f.body:SetSpacing(3)

    f.great = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    f.great:SetSize(110, 26)
    f.great:SetPoint("BOTTOMRIGHT", -(PAD - 2), 16)
    f.great:SetText("Great news")
    f.great:SetScript("OnClick", function() f:Hide() end)
    f.never = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    f.never:SetSize(190, 26)
    f.never:SetPoint("RIGHT", f.great, "LEFT", -8, 0)
    f.never:SetText("Don't show me this again")
    f.never:SetScript("OnClick", function()
        DungeonMapDB.hideWhatsNew = true
        ns.Print("What's new will not be shown again. /dm whatsnew shows it, and you can switch it back on in the options.")
        f:Hide()
    end)
    if ns.ControllerPopup then ns.ControllerPopup(f, function() return { f.great, f.never } end) end
end

local function lines(log)
    local out = {}
    for _, s in ipairs(log.sections) do
        if s.title ~= "" then out[#out + 1] = (#out > 0 and "\n" or "") .. GOLD .. s.title .. "|r" end
        for _, item in ipairs(s.items) do out[#out + 1] = "- " .. item end
    end
    return table.concat(out, "\n")
end

function ns.ShowWhatsNew()
    local log = ns.Changelog
    if not (log and log.sections and #log.sections > 0) then
        ns.Print("There is no list of changes for this version.")
        return false
    end
    if InCombatLockdown and InCombatLockdown() then return false end
    if not f then build() end
    if f.SetTitle then f:SetTitle("What's new in version " .. log.version) end
    f.head:SetText(log.date ~= "" and ("|cff9a9a9aReleased " .. log.date .. "|r") or "")
    f.head:SetShown(log.date ~= "")
    f.body:SetText(lines(log))
    local h = math.max(40, math.ceil(f.body:GetStringHeight() or 100) + 4)
    f.child:SetHeight(h)
    local view = math.min(h, MAX_BODY)
    f.scroll:SetHeight(view)
    f.scroll:SetVerticalScroll(0)
    f:SetHeight(TITLE_H + BANNER_H + 12 + (f.head:IsShown() and math.ceil(f.head:GetStringHeight() or 14) or 0) + 10 + view + 20 + 26 + 16)
    f:Show()
    return true
end

-- Once per version, a few seconds after login: not for a new player, not when switched off, never in combat, in an instance or over another window.
-- A blocked prompt is tried again every 20 seconds (ten times at most); the version counts as seen once it has been shown.
local tries = 0
function ns.MaybeWhatsNew()
    local db, v = DungeonMapDB, version()
    if not (ns.isForever and db and v) or db.hideWhatsNew or db.seenVersion == v then return end
    if not db.welcomed or not (ns.Changelog and ns.Changelog.version == v) then return end
    local blocked = (InCombatLockdown and InCombatLockdown()) or (IsInInstance and IsInInstance())
        or (_G.DungeonMapWelcomeFrame and _G.DungeonMapWelcomeFrame:IsShown())
        or (_G.DungeonMapStylePick and _G.DungeonMapStylePick:IsShown())
        or (_G.DungeonMapRunDone and _G.DungeonMapRunDone:IsShown())
        or (_G.DungeonMapKeyCapture and _G.DungeonMapKeyCapture:IsShown())
        or (_G.DungeonMapShareConfirm and _G.DungeonMapShareConfirm:IsShown())
    if blocked then
        tries = tries + 1
        if tries < 10 then C_Timer.After(20, ns.MaybeWhatsNew) end
        return
    end
    if ns.ShowWhatsNew() then db.seenVersion = v end
end

-- the first login with the addon: nothing to show for the version that was just installed
function ns.WhatsNewInit()
    local db, v = DungeonMapDB, version()
    if db and v and not db.welcomed and not db.seenVersion then db.seenVersion = v end
end
