-- Favourite items, step 2 (D-092, D-093): tell the player when a favourite shows up. Signals used, all read defensively (Forever hides some values from addons;
-- anything secret or missing is skipped, never compared): START_LOOT_ROLL (a favourite is up for roll), LOOT_OPENED (a favourite is in the loot window),
-- CHAT_MSG_LOOT (someone got one), and a "Favourite" line on every item tooltip. The alert is our own small toast; roll windows belong to other addons.
-- What the client really delivers is what `/dm probe loot` records (OQ-037..040); until that is read, this is written to fail quietly.
local _, ns = ...

local TOAST_SECONDS = 7
local toast, hideAt

local function readable(v) return v ~= nil and not (issecretvalue and issecretvalue(v)) end

local function idOf(link)
    if not readable(link) or type(link) ~= "string" then return nil end
    return tonumber(link:match("item:(%d+)"))
end

local function ensureToast()
    if toast then return toast end
    toast = CreateFrame("Button", nil, UIParent)
    toast:SetSize(300, 46)
    toast:SetPoint("TOP", UIParent, "TOP", 0, -160)
    toast:SetFrameStrata("HIGH")
    toast.bg = toast:CreateTexture(nil, "BACKGROUND")
    toast.bg:SetAllPoints()
    toast.bg:SetColorTexture(0, 0, 0, 0.75)
    toast.edge = toast:CreateTexture(nil, "BORDER")
    toast.edge:SetPoint("TOPLEFT"); toast.edge:SetPoint("BOTTOMLEFT"); toast.edge:SetWidth(3)
    toast.edge:SetColorTexture(1, 0.82, 0, 1)
    toast.icon = toast:CreateTexture(nil, "ARTWORK")
    toast.icon:SetSize(34, 34)
    toast.icon:SetPoint("LEFT", 8, 0)
    toast.title = toast:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    toast.title:SetPoint("TOPLEFT", toast.icon, "TOPRIGHT", 8, -1)
    toast.title:SetPoint("RIGHT", -8, 0)
    toast.title:SetJustifyH("LEFT")
    toast.title:SetWordWrap(false)
    toast.line = toast:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    toast.line:SetPoint("BOTTOMLEFT", toast.icon, "BOTTOMRIGHT", 8, 1)
    toast.line:SetPoint("RIGHT", -8, 0)
    toast.line:SetJustifyH("LEFT")
    toast.line:SetWordWrap(false)
    toast:SetScript("OnClick", function(self) self:Hide() end)
    toast:SetScript("OnUpdate", function(self)
        if hideAt and GetTime() >= hideAt then hideAt = nil; self:Hide() end
    end)
    toast:Hide()
    return toast
end

-- what: "up for roll" | "in the loot" | "dropped"
function ns.FavouriteAlert(id, what, link)
    if DungeonMapDB.favAlerts == false or not ns.IsFavourite(id) then return false end
    local t = ensureToast()
    local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)
    t.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
    t.title:SetText("Favourite " .. what)
    local name = readable(link) and type(link) == "string" and link or (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)) or ("Item " .. id)
    t.line:SetText(name)
    hideAt = GetTime() + TOAST_SECONDS
    t:Show()
    if PlaySound and SOUNDKIT and SOUNDKIT.UI_EPICLOOT_TOAST then pcall(PlaySound, SOUNDKIT.UI_EPICLOOT_TOAST) end
    return true
end

local function onEvent(_, event, ...)
    if event == "START_LOOT_ROLL" then
        local rollID = ...
        local ok, link = pcall(GetLootRollItemLink, rollID)
        local id = ok and idOf(link)
        if id then ns.FavouriteAlert(id, "up for roll", link) end
    elseif event == "LOOT_OPENED" then
        local n = (GetNumLootItems and select(2, pcall(GetNumLootItems))) or 0
        if type(n) ~= "number" or not readable(n) then return end
        for i = 1, n do
            local ok, link = pcall(GetLootSlotLink, i)
            local id = ok and idOf(link)
            if id and ns.FavouriteAlert(id, "in the loot", link) then return end
        end
    elseif event == "CHAT_MSG_LOOT" then
        local msg = ...
        if not readable(msg) or type(msg) ~= "string" then return end
        local link = msg:match("(|c%x+|Hitem:.-|h%[.-%]|h|r)")
        local id = idOf(link)
        if id then ns.FavouriteAlert(id, "dropped", link) end
    end
end

-- the same favourite line on every item tooltip (hover, bags, links)
local function tooltipLine(tooltip, data)
    if DungeonMapDB == nil or tooltip == nil or not readable(data) then return end
    local id = data.id
    if readable(id) and ns.IsFavourite(id) then
        tooltip:AddLine("|cffffd100Favourite|r")
    end
end

local f = CreateFrame("Frame")
for _, e in ipairs({ "START_LOOT_ROLL", "LOOT_OPENED", "CHAT_MSG_LOOT" }) do pcall(f.RegisterEvent, f, e) end
f:SetScript("OnEvent", onEvent)
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
    pcall(TooltipDataProcessor.AddTooltipPostCall, Enum.TooltipDataType.Item, tooltipLine)
end
