local _, ns = ...

--------------------------------------------------
-- PRICETRAIL WINDOW
-- Left: search any item by name or ID (recently opened items when the box is empty).
-- Right: the chosen item: its price now, the graph (history or the listing ladder) and the full
-- breakdown underneath. Footer: the sharing switches and the guild sync.
-- Drawn in the same FlareUI look as BagWorth and ItemPeek; FlareUI's art when it is loaded, Blizzard's
-- textures otherwise. Nothing of Blizzard's is written to.
--------------------------------------------------
local FLARE = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("FlareUI")
local FLARE_MEDIA = "Interface\\AddOns\\FlareUI\\Media\\"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local TOOLTIP_EDGE = "Interface\\Tooltips\\UI-Tooltip-Border"

local EDGE_COLOR = { 0.55, 0.42, 0.24 }
local EDGE_HOVER = { 0.98, 0.74, 0.36 }
local BRONZE_MUTED = { 0.61, 0.48, 0.29 }
local GOLD = { 1, 0.82, 0 }
local GREY = { 0.64, 0.60, 0.54 }
local GOOD, BAD = "|cff4cd964", "|cffff5f57"

local WIDTH, HEIGHT = 900, 620
local EDGE = 14
local LEFT_W = 250
local ROW_H = 24
local FOOTER_H = 30
local LIST_TOP = 96
local LIST_H = HEIGHT - LIST_TOP - EDGE - FOOTER_H
local NUM_ROWS = math.floor((LIST_H - 8) / ROW_H)
local RIGHT_X = EDGE + LEFT_W + 14
local GRAPH_TOP, GRAPH_H = 132, 210
local STATS_TOP = GRAPH_TOP + GRAPH_H + 10
local STAT_H = 16

--------------------------------------------------
-- 1. FONTS
--------------------------------------------------
local FACE = _G.STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local function MakeFont(name, size, color)
    local font = CreateFont(name)
    font:SetFont(FACE, size, "")
    font:SetShadowColor(0, 0, 0, 1)
    font:SetShadowOffset(1, -1)
    font:SetTextColor(color[1], color[2], color[3])
    return font
end
MakeFont("PriceTrail_Text", 12, { 1, 1, 1 })
MakeFont("PriceTrail_Gold", 12, GOLD)
MakeFont("PriceTrail_Grey", 11, GREY)
MakeFont("PriceTrail_Small", 10, { 0.8, 0.78, 0.74 })
MakeFont("PriceTrail_Title", 17, GOLD)
MakeFont("PriceTrail_Big", 16, { 1, 1, 1 })

--------------------------------------------------
-- 2. SKIN PIECES (as in ItemPeek)
--------------------------------------------------
local function HasAtlas(name)
    return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil
end

local function Box(frame, alpha)
    if FLARE then
        frame:SetBackdrop({ bgFile = WHITE, edgeFile = FLARE_MEDIA .. "Borders\\FlareUI-Thin.tga", edgeSize = 8,
            insets = { left = 4, right = 4, top = 4, bottom = 4 } })
    else
        frame:SetBackdrop({ bgFile = WHITE, edgeFile = TOOLTIP_EDGE, edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    end
    frame:SetBackdropColor(0, 0, 0, alpha or 0.28)
    frame:SetBackdropBorderColor(EDGE_COLOR[1], EDGE_COLOR[2], EDGE_COLOR[3], 1)
end

local function Rounded(texture, r, g, b, a)
    if FLARE then
        texture:SetTexture(FLARE_MEDIA .. "Panel\\RoundRect.tga")
        if texture.SetTextureSliceMargins then
            texture:SetTextureSliceMargins(8, 8, 8, 8)
            if Enum.UITextureSliceMode then texture:SetTextureSliceMode(Enum.UITextureSliceMode.Stretched) end
        end
        texture:SetVertexColor(r, g, b, a or 1)
    else
        texture:SetColorTexture(r, g, b, a or 1)
    end
end

local function ApplyFrameArt(frame)
    if HasAtlas("heavybronze-frame-basic") then
        local bronze = CreateFrame("Frame", nil, frame)
        bronze:SetAllPoints()
        bronze:SetFrameLevel(frame:GetFrameLevel() + 30)
        bronze.edge = bronze:CreateTexture(nil, "BORDER")
        bronze.edge:SetAtlas("heavybronze-frame-basic")
        bronze.edge:SetPoint("TOPLEFT", -9, 15)
        bronze.edge:SetPoint("BOTTOMRIGHT", 9, -15)
        for _, corner in ipairs({ { "TL", "TOPLEFT" }, { "BR", "BOTTOMRIGHT" } }) do
            local bracket = bronze:CreateTexture(nil, "ARTWORK")
            bracket:SetAtlas("heavybronze-horz-cornerbracket-" .. corner[1], true)
            bracket:SetPoint(corner[2], bronze.edge, corner[2])
        end
        frame.bronze = bronze
        return 8
    end
    if FLARE then
        frame:SetBackdrop({ edgeFile = FLARE_MEDIA .. "Borders\\FlareUI-Thick.tga", edgeSize = 16 })
        frame:SetBackdropBorderColor(0.65, 0.49, 0.27, 1)
    else
        frame:SetBackdrop({ edgeFile = TOOLTIP_EDGE, edgeSize = 16 })
        frame:SetBackdropBorderColor(0.80, 0.60, 0.34, 1)
    end
    return -3
end

-- a small plate button; `selected` turns it gold
local function PlateButton(parent, text, width, onClick)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(width, 20)
    button.plate = button:CreateTexture(nil, "BACKGROUND")
    button.plate:SetAllPoints()
    Rounded(button.plate, 0, 0, 0, 0.45)
    button.glow = button:CreateTexture(nil, "BACKGROUND", nil, 1)
    button.glow:SetAllPoints()
    Rounded(button.glow, EDGE_HOVER[1], EDGE_HOVER[2], EDGE_HOVER[3], 0.25)
    button.glow:Hide()
    button.text = button:CreateFontString(nil, "OVERLAY", "PriceTrail_Grey")
    button.text:SetPoint("CENTER")
    button.text:SetText(text)
    button:SetScript("OnEnter", function(self) self.glow:Show() end)
    button:SetScript("OnLeave", function(self) if not self.selected then self.glow:Hide() end end)
    button:SetScript("OnClick", onClick)
    function button:SetSelected(on)
        self.selected = on
        self.text:SetFontObject(on and "PriceTrail_Gold" or "PriceTrail_Grey")
        self.glow:SetShown(on)
    end
    return button
end

-- a tick box with a label
local function Toggle(parent, label, key, tip)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(20, 20)
    local box = CreateFrame("Frame", nil, button, "BackdropTemplate")
    box:SetSize(16, 16)
    box:SetPoint("LEFT")
    Box(box, 0.5)
    button.check = box:CreateTexture(nil, "OVERLAY")
    button.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    button.check:SetPoint("CENTER")
    button.check:SetSize(20, 20)
    button.text = button:CreateFontString(nil, "OVERLAY", "PriceTrail_Grey")
    button.text:SetPoint("LEFT", box, "RIGHT", 5, 0)
    button.text:SetText(label)
    button:SetWidth(22 + button.text:GetStringWidth())
    function button:Refresh() self.check:SetShown(ns.Cfg(key) and true or false) end
    button:SetScript("OnClick", function(self)
        ns.SetCfg(key, not ns.Cfg(key))
        self:Refresh()
    end)
    button:SetScript("OnEnter", function(self)
        box:SetBackdropBorderColor(EDGE_HOVER[1], EDGE_HOVER[2], EDGE_HOVER[3], 1)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(label, 1, 0.82, 0)
        GameTooltip:AddLine(tip, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function()
        box:SetBackdropBorderColor(EDGE_COLOR[1], EDGE_COLOR[2], EDGE_COLOR[3], 1)
        GameTooltip:Hide()
    end)
    button:Refresh()
    return button
end

local function CreateScrollBar(parent)
    local ok, bar = pcall(CreateFrame, "EventFrame", nil, parent, "MinimalScrollBar")
    if not ok or not bar then return nil end
    bar:SetScale(0.7)
    local setting = false
    function bar:SetValues(visible, position)
        if visible >= 0.999 then self:Hide() return end
        self:Show()
        setting = true
        self:SetVisibleExtentPercentage(visible)
        self:SetPanExtentPercentage(math.max(0.01, visible * 0.25))
        self:SetScrollPercentage(math.max(0, math.min(1, position)), true)
        setting = false
    end
    bar:RegisterCallback("OnScroll", function(_, position)
        if setting or not bar.onScroll then return end
        bar.onScroll(math.max(0, math.min(1, position or 0)))
    end, bar)
    return bar
end

--------------------------------------------------
-- 3. STATE
--------------------------------------------------
local win
local data, truncated = {}, false
local offset = 0
local rows = {}
local search = ""
local selected        -- { id, link }
local pending = {}    -- item ids waiting for item info
local hoveredRow
local graph
local statsLeft, statsRight = {}, {}

local function MaxOffset() return math.max(0, #data - NUM_ROWS) end

--------------------------------------------------
-- 4. THE LIST
--------------------------------------------------
local function SetRow(row, item)
    row.item = item
    if not item then row:Hide() return end
    local name, _, quality = ns.ItemInfo(item.id)
    if quality == nil then
        pending[item.id] = true
        ns.RequestItem(item.id)
    end
    local r, g, b = ns.QualityColor(quality)
    row.icon:SetTexture(ns.ItemIcon(item.id) or 134400)
    row.iconRim:SetColorTexture(r, g, b, 1)
    row.name:SetText(name or item.name or ("item:" .. item.id))
    row.name:SetTextColor(r, g, b)
    row.price:SetText(ns.ShortMoney((ns.Current(item.id))))
    row.selected:SetShown(selected ~= nil and selected.id == item.id)
    row:Show()
end

local function UpdateRows()
    offset = math.max(0, math.min(MaxOffset(), offset))
    for i = 1, NUM_ROWS do SetRow(rows[i], data[offset + i]) end
    if win.scrollBar then
        if #data <= NUM_ROWS then
            win.scrollBar:Hide()
        else
            local max = MaxOffset()
            win.scrollBar:SetValues(NUM_ROWS / #data, max > 0 and offset / max or 0)
        end
    end
end

local function UpdateListStatus()
    local state, progress = ns.IndexState()
    local message, footer = "", ""
    if search == "" then
        footer = #data > 0 and "Recently opened" or ""
        if #data == 0 then message = "Type an item's name or ID, or shift-click an item link into the box.\n\nAlt-click any item in your bags or a link to open it here." end
    elseif #data == 0 then
        message = state == "building" and ("Indexing item names... %d%%"):format(math.floor(progress * 100)) or "No item matches."
    else
        footer = truncated and ("first %d matches"):format(#data) or (#data == 1 and "1 match" or (#data .. " matches"))
    end
    win.listMessage:SetText(message)
    win.listFooter:SetText(footer)
end

local function RunSearch()
    if search == "" then
        data, truncated = {}, false
        for _, id in ipairs(ns.DB().recent) do data[#data + 1] = { id = id } end
    else
        data, truncated = ns.Search(search)
    end
    offset = 0
    UpdateRows()
    UpdateListStatus()
end

local searchQueued = false
local function QueueSearch()
    if searchQueued then return end
    searchQueued = true
    C_Timer.After(0.12, function()
        searchQueued = false
        if win and win:IsShown() then RunSearch() end
    end)
end

--------------------------------------------------
-- 5. THE DETAILS
--------------------------------------------------
local function SetStat(list, index, label, value, header)
    local line = list[index]
    if not line then return end
    line.label:SetText(label or "")
    line.value:SetText(value or "")
    line.label:SetFontObject(header and "PriceTrail_Gold" or "PriceTrail_Grey")
    line.rule:SetShown(header and true or false)
end

local function Signed(x, lowIsGood)
    if type(x) ~= "number" then return "-" end
    local text = ns.Percent(x, true)
    if math.abs(x) < 0.005 then return text end
    local good = (x < 0) == (lowIsGood and true or false)
    return (good and GOOD or BAD) .. text .. "|r"
end

local function Ago(seconds)
    if seconds < 3600 then return math.max(1, math.floor(seconds / 60)) .. " min ago" end
    if seconds < 86400 * 2 then return math.floor(seconds / 3600) .. " h ago" end
    return math.floor(seconds / 86400) .. " days ago"
end

local INTRADAY = -1   -- the "48h" range: every full scan of the last 48 hours

local function RangeText(range)
    if range == INTRADAY then return "48 hours" end
    return range > 0 and (range .. " days") or "all days"
end

local function GuildDays(stats)
    local parts = {}
    if stats.peerDays > 0 then parts[#parts + 1] = stats.peerDays .. " guild only" end
    if stats.mixedDays > 0 then parts[#parts + 1] = stats.mixedDays .. " combined" end
    if #parts == 0 then return tostring(stats.n) end
    return ("%d (%s)"):format(stats.n, table.concat(parts, ", "))
end

local function FillHistory(stats, current, vendor)
    local range = ns.Cfg("range")
    local intraday = range == INTRADAY
    local i = 0
    local function Add(label, value, header) i = i + 1; SetStat(statsLeft, i, label, value, header) end
    Add((intraday and "Full scans (" or "Price history (") .. RangeText(range) .. ")", nil, true)
    if stats then
        Add("Lowest price", ns.Money(stats.lowest))
        Add(intraday and "Highest scan low" or "Highest daily low", ns.Money(stats.highest))
        Add(intraday and "Average scan low" or "Average daily low", ns.Money(stats.mean))
        Add(intraday and "Median scan low" or "Median daily low", ns.Money(stats.median))
        Add("Now vs average", current and Signed(current / stats.mean - 1, true) or "-")
        Add(intraday and "Trend per day" or "Trend per week", stats.trend and Signed(stats.trend, true)
            or (intraday and "need 3+ scans" or "need 3+ days"))
        local v = stats.volatility
        Add("Volatility", ("%s (%s)"):format(v < 0.1 and "low" or v < 0.25 and "medium" or "high", ns.Percent(v)))
        if intraday then
            Add("Full scans", tostring(stats.n))
        else
            Add("Days with a price", GuildDays(stats))
        end
        Add("Average for sale", stats.avgQty and tostring(math.floor(stats.avgQty + 0.5)) or "-")
    else
        Add("No prices in this range.", nil)
    end
    Add("Vendor sells for", vendor and ns.Money(vendor) or "can't be sold to a vendor")
    if current then
        local net = current * 0.95 - (vendor or 0)
        Add("AH after 5% cut, over vendor", (net >= 0 and GOOD or BAD) .. ns.ShortMoney(math.abs(net)) .. (net < 0 and " less" or "") .. "|r")
    end
    for k = i + 1, #statsLeft do SetStat(statsLeft, k) end
end

local function FillSnapshot(snap)
    local i = 0
    local function Add(label, value, header) i = i + 1; SetStat(statsRight, i, label, value, header) end
    if not snap then
        Add("Latest full scan", nil, true)
        Add("Not in any full scan yet.")
        Add("Run Auctionator's Full Scan at the")
        Add("auction house to see the listings.")
    else
        Add(("Full scan, %s"):format(Ago(time() - (snap.t or time()))), nil, true)
        Add("Listings with a buyout", tostring(snap.n or 0))
        Add("Items for sale", tostring(snap.q or 0))
        Add("Sellers", tostring(snap.s or 0) .. ((snap.mine or 0) > 0 and (" (you: %d listings)"):format(snap.mine) or ""))
        if (snap.b or 0) > 0 then Add("Bid-only listings", tostring(snap.b)) end
        if snap.min then
            Add("Cheapest", ns.Money(snap.min))
            Add("10% of items under", ns.Money(snap.p10))
            Add("Median (by quantity)", ns.Money(snap.med))
            Add("Average (by quantity)", ns.Money(snap.mean))
            Add("Most expensive", ns.Money(snap.max))
            Add("Within 5% / 20% of cheapest", ("%d / %d items"):format(snap.d5 or 0, snap.d20 or 0))
        end
    end
    for k = i + 1, #statsRight do SetStat(statsRight, k) end
end

local function DrawGraph(points, snap)
    local mode = ns.Cfg("mode")
    win.modeHistory:SetSelected(mode == "history")
    win.modeSupply:SetSelected(mode == "supply")
    for _, button in ipairs(win.rangeButtons) do
        button:SetSelected(button.days == ns.Cfg("range"))
        button:SetShown(mode == "history")
    end
    if mode == "supply" then
        graph:SetSupply(ns.Scan.Tiers(snap), snap)
    elseif ns.Cfg("range") == INTRADAY then
        local now = (time() - ns.DayZero()) / 86400
        graph:SetHistory(points, now - ns.SCAN_WINDOW / 86400, now, true)
    else
        local range = ns.Cfg("range")
        local today = ns.Today()
        graph:SetHistory(points, range > 0 and (today - range + 1) or nil, today)
    end
end

local function Render()
    if not (win and win:IsShown()) then return end
    win.detail:SetShown(selected ~= nil)
    win.noItem:SetShown(selected == nil)
    if not selected then return end
    local id, link = selected.id, selected.link
    local name, itemLink, quality = ns.ItemInfo(link or id)
    if not name then
        pending[id] = true
        ns.RequestItem(id)
    end
    selected.link = link or itemLink
    local r, g, b = ns.QualityColor(quality)
    win.itemIcon:SetTexture(ns.ItemIcon(id) or 134400)
    win.itemRim:SetColorTexture(r, g, b, 1)
    win.itemName:SetText(name or ("item:" .. id))
    win.itemName:SetTextColor(r, g, b)

    local current, age, exact = ns.Current(id, selected.link)
    win.itemPrice:SetText(current and ns.Money(current) or "|cff808080no auction price|r")
    local sub = "Item ID " .. id
    if age then sub = sub .. "  |  " .. (age == 0 and "seen today" or age == 1 and "seen yesterday" or ("seen %d days ago"):format(age)) end
    if current and exact == false then sub = sub .. "  |  price of the base item" end
    if not ns.HasAuctionator() then sub = sub .. "  |  |cffff5f57Auctionator not loaded|r" end
    win.itemSub:SetText(sub)

    local range = ns.Cfg("range")
    local today = ns.Today()
    local points, stats
    if range == INTRADAY then
        points = ns.ScanPoints(id)
        stats = ns.Stats(points, 1)
    else
        points = ns.Points(id, range > 0 and (today - range + 1) or nil, ns.Cfg("showPeer"))
        stats = ns.Stats(points)
    end
    local snap = ns.Store("snap")[id]
    DrawGraph(points, snap)
    FillHistory(stats, current, ns.VendorPrice(id, selected.link))
    FillSnapshot(snap)

    local peer = ns.Store("peer")[id]
    if peer and peer.by and ns.Cfg("showPeer") then
        win.peerNote:SetText(("Guild prices from %s, %s"):format(peer.by, Ago(time() - (peer.t or time()))))
    else
        win.peerNote:SetText("")
    end
end

local renderQueued = false
local function QueueRender()
    if renderQueued then return end
    renderQueued = true
    C_Timer.After(0.2, function()
        renderQueued = false
        Render()
        if win and win:IsShown() then UpdateRows() end
    end)
end

local function UpdateSyncStatus()
    if not win then return end
    win.syncStatus:SetText(ns.Sync and ns.Sync.Status() or "")
end

local function UpdateKeep()
    if not win then return end
    local days = ns.Cfg("keepDays")
    win.keepValue:SetText(days .. " days")
    win.keepMinus:SetEnabled(days > ns.KEEP_MIN)
    win.keepPlus:SetEnabled(days < ns.KEEP_MAX)
    win.keepMinus.text:SetAlpha(days > ns.KEEP_MIN and 1 or 0.35)
    win.keepPlus.text:SetAlpha(days < ns.KEEP_MAX and 1 or 0.35)
end

--------------------------------------------------
-- 6. BUILDING THE WINDOW
--------------------------------------------------
local function ShowItemTooltip(owner, id, link)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    if link then
        GameTooltip:SetHyperlink(link)
    elseif GameTooltip.SetItemByID then
        GameTooltip:SetItemByID(id)
    else
        GameTooltip:SetHyperlink("item:" .. id)
    end
    GameTooltip:Show()
end

local function CreateRow(parent, index)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(ROW_H - 2)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 4, -4 - (index - 1) * ROW_H)
    row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -4, -4 - (index - 1) * ROW_H)
    row:RegisterForClicks("LeftButtonUp")
    row.plate = row:CreateTexture(nil, "BACKGROUND")
    row.plate:SetAllPoints()
    Rounded(row.plate, 0, 0, 0, 0.30)
    row.hover = row:CreateTexture(nil, "BACKGROUND", nil, 1)
    row.hover:SetAllPoints()
    Rounded(row.hover, EDGE_HOVER[1], EDGE_HOVER[2], EDGE_HOVER[3], 0.18)
    row.hover:Hide()
    row.selected = row:CreateTexture(nil, "BACKGROUND", nil, 2)
    row.selected:SetAllPoints()
    Rounded(row.selected, GOLD[1], GOLD[2], GOLD[3], 0.16)
    row.selected:Hide()

    row.iconRim = row:CreateTexture(nil, "ARTWORK", nil, 0)
    row.iconRim:SetSize(20, 20)
    row.iconRim:SetPoint("LEFT", 5, 0)
    row.icon = row:CreateTexture(nil, "ARTWORK", nil, 1)
    row.icon:SetSize(18, 18)
    row.icon:SetPoint("CENTER", row.iconRim)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    row.price = row:CreateFontString(nil, "OVERLAY", "PriceTrail_Small")
    row.price:SetPoint("RIGHT", -6, 0)
    row.price:SetJustifyH("RIGHT")
    row.name = row:CreateFontString(nil, "OVERLAY", "PriceTrail_Text")
    row.name:SetPoint("LEFT", row.iconRim, "RIGHT", 6, 0)
    row.name:SetPoint("RIGHT", row.price, "LEFT", -6, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    row:EnableMouseWheel(true)
    row:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * 3
        UpdateRows()
    end)
    row:SetScript("OnEnter", function(self)
        self.hover:Show()
        hoveredRow = self
        if self.item then ShowItemTooltip(self, self.item.id) end
    end)
    row:SetScript("OnLeave", function(self)
        self.hover:Hide()
        hoveredRow = nil
        GameTooltip:Hide()
    end)
    row:SetScript("OnClick", function(self)
        if not self.item then return end
        if IsModifiedClick and IsModifiedClick() then
            local _, link = ns.ItemInfo(self.item.id)
            if link and _G.HandleModifiedItemClick then pcall(_G.HandleModifiedItemClick, link) end
            return
        end
        ns.OpenItem(self.item.id)
    end)
    return row
end

local function CreateStatList(parent, list, x, width, count)
    for i = 1, count do
        local line = {}
        local y = -(i - 1) * STAT_H
        line.label = parent:CreateFontString(nil, "OVERLAY", "PriceTrail_Grey")
        line.label:SetPoint("TOPLEFT", x, y)
        line.label:SetJustifyH("LEFT")
        line.value = parent:CreateFontString(nil, "OVERLAY", "PriceTrail_Text")
        line.value:SetPoint("TOPRIGHT", parent, "TOPLEFT", x + width, y)
        line.value:SetJustifyH("RIGHT")
        line.rule = parent:CreateTexture(nil, "ARTWORK")
        line.rule:SetColorTexture(BRONZE_MUTED[1], BRONZE_MUTED[2], BRONZE_MUTED[3], 0.5)
        line.rule:SetHeight(1)
        line.rule:SetPoint("TOPLEFT", x, y - 14)
        line.rule:SetWidth(width)
        line.rule:Hide()
        list[i] = line
    end
end

local function SavePosition()
    ns.DB().pos = { left = win:GetLeft(), top = win:GetTop() }
end

local function Build()
    win = CreateFrame("Frame", "PriceTrailFrame", UIParent, "BackdropTemplate")
    win:SetSize(WIDTH, HEIGHT)
    win:SetFrameStrata("HIGH")
    win:SetToplevel(true)
    win:SetClampedToScreen(true)
    win:SetMovable(true)
    win:EnableMouse(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", function(self) self:StartMoving() end)
    win:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePosition()
    end)
    win:Hide()

    local under = ApplyFrameArt(win)
    local art = win:CreateTexture(nil, "BACKGROUND", nil, 1)
    art:SetPoint("TOPLEFT", 3, under)
    art:SetPoint("BOTTOMRIGHT", -3, -under)
    art:SetTexture("Interface\\FrameGeneral\\UI-Background-Rock", "REPEAT", "REPEAT")
    art:SetHorizTile(true)
    art:SetVertTile(true)
    art:SetDesaturated(true)
    art:SetVertexColor(0.85, 0.68, 0.47)
    local wash = win:CreateTexture(nil, "BACKGROUND", nil, 2)
    wash:SetAllPoints(art)
    wash:SetColorTexture(0.05, 0.038, 0.026, 0.35)

    -- header
    local logo = win:CreateTexture(nil, "ARTWORK", nil, 2)
    logo:SetTexture("Interface\\Icons\\INV_Misc_Note_05")
    logo:SetSize(30, 30)
    logo:SetPoint("TOPLEFT", EDGE + 8, -12)
    local mask = win:CreateMaskTexture()
    mask:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(logo)
    logo:AddMaskTexture(mask)
    if FLARE then
        local rim = win:CreateTexture(nil, "ARTWORK", nil, 1)
        rim:SetTexture(FLARE_MEDIA .. "Panel\\Circle.tga")
        rim:SetSize(35, 35)
        rim:SetPoint("CENTER", logo)
        rim:SetVertexColor(0.78, 0.6, 0.34)
    end
    local title = win:CreateFontString(nil, "OVERLAY", "PriceTrail_Title")
    title:SetPoint("LEFT", logo, "RIGHT", 10, 1)
    title:SetText("PriceTrail")
    local subtitle = win:CreateFontString(nil, "OVERLAY", "PriceTrail_Grey")
    subtitle:SetPoint("LEFT", title, "RIGHT", 8, -2)
    subtitle:SetText("auction prices from Auctionator's scans")

    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    if win.bronze then
        close:SetPoint("TOPRIGHT", win.bronze.edge, "TOPRIGHT", -2, -2)
    else
        close:SetPoint("CENTER", win, "TOPRIGHT", -5, -3)
    end
    close:SetFrameLevel(win:GetFrameLevel() + 40)
    close:SetScript("OnClick", function() win:Hide() end)

    ---------------- header right: how long prices are kept
    -- click: to the next 10 days; shift-click or the mouse wheel: 1 day
    local keep = CreateFrame("Frame", nil, win)
    keep:SetSize(190, 20)
    keep:SetPoint("TOPRIGHT", -(EDGE + 40), -18)
    local function Step(direction, fine)
        local days = ns.Cfg("keepDays")
        if fine then
            days = days + direction
        elseif direction > 0 then
            days = math.floor(days / 10) * 10 + 10
        else
            days = math.ceil(days / 10) * 10 - 10
        end
        ns.SetKeepDays(days)
    end
    local plus = PlateButton(keep, "+", 20, function() Step(1, IsShiftKeyDown()) end)
    plus:SetPoint("RIGHT")
    win.keepValue = keep:CreateFontString(nil, "OVERLAY", "PriceTrail_Text")
    win.keepValue:SetPoint("RIGHT", plus, "LEFT", -4, 0)
    win.keepValue:SetWidth(58)
    win.keepValue:SetJustifyH("CENTER")
    local minus = PlateButton(keep, "-", 20, function() Step(-1, IsShiftKeyDown()) end)
    minus:SetPoint("RIGHT", win.keepValue, "LEFT", -4, 0)
    local keepLabel = keep:CreateFontString(nil, "OVERLAY", "PriceTrail_Grey")
    keepLabel:SetPoint("RIGHT", minus, "LEFT", -6, 0)
    keepLabel:SetText("Keep prices for")
    win.keepPlus, win.keepMinus = plus, minus
    local function KeepTip(owner)
        GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Keep prices for", 1, 0.82, 0)
        GameTooltip:AddLine(("How many days of prices PriceTrail keeps, %d to %d. Click +/- for 10 days, shift-click or scroll for 1."):format(ns.KEEP_MIN, ns.KEEP_MAX), 1, 1, 1, true)
        GameTooltip:AddLine("A shorter time deletes the older prices straight away. Auctionator keeps its own history separately.", 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end
    for _, button in ipairs({ plus, minus }) do
        button:SetScript("OnEnter", function(self) self.glow:Show(); KeepTip(self) end)
        button:SetScript("OnLeave", function(self) self.glow:Hide(); GameTooltip:Hide() end)
    end
    keep:EnableMouse(true)
    keep:EnableMouseWheel(true)
    keep:SetScript("OnMouseWheel", function(_, delta) Step(delta > 0 and 1 or -1, true) end)
    keep:SetScript("OnEnter", function(self) KeepTip(self) end)
    keep:SetScript("OnLeave", function() GameTooltip:Hide() end)

    ---------------- left: search + list
    local boxFrame = CreateFrame("Frame", nil, win, "BackdropTemplate")
    boxFrame:SetPoint("TOPLEFT", EDGE + 4, -60)
    boxFrame:SetSize(LEFT_W - 4, 26)
    Box(boxFrame, 0.45)
    local box = CreateFrame("EditBox", "PriceTrailSearch", boxFrame)
    box:SetPoint("TOPLEFT", 10, -3)
    box:SetPoint("BOTTOMRIGHT", -26, 3)
    box:SetFontObject("PriceTrail_Text")
    box:SetAutoFocus(false)
    box:SetMaxLetters(120)
    box:SetScript("OnTextChanged", function(self)
        local text = self:GetText() or ""
        if text == search then return end
        search = text
        win.clear:SetShown(text ~= "")
        QueueSearch()
    end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
        if data[1] then ns.OpenItem(data[1].id) end
    end)
    box:SetScript("OnEditFocusGained", function() boxFrame:SetBackdropBorderColor(EDGE_HOVER[1], EDGE_HOVER[2], EDGE_HOVER[3], 1) end)
    box:SetScript("OnEditFocusLost", function() boxFrame:SetBackdropBorderColor(EDGE_COLOR[1], EDGE_COLOR[2], EDGE_COLOR[3], 1) end)
    win.search = box
    local clear = CreateFrame("Button", nil, boxFrame, "UIPanelCloseButton")
    clear:SetSize(22, 22)
    clear:SetPoint("RIGHT", -2, 0)
    clear:SetScript("OnClick", function()
        box:SetText("")
        box:SetFocus()
    end)
    clear:Hide()
    win.clear = clear

    local list = CreateFrame("Frame", nil, win, "BackdropTemplate")
    list:SetPoint("TOPLEFT", EDGE, -LIST_TOP)
    list:SetSize(LEFT_W, LIST_H)
    Box(list, 0.28)
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * 3
        UpdateRows()
    end)
    for i = 1, NUM_ROWS do rows[i] = CreateRow(list, i) end
    win.listMessage = list:CreateFontString(nil, "OVERLAY", "PriceTrail_Grey")
    win.listMessage:SetPoint("TOPLEFT", 14, -20)
    win.listMessage:SetPoint("TOPRIGHT", -14, -20)
    win.listMessage:SetJustifyH("CENTER")
    win.listMessage:SetWordWrap(true)
    win.listFooter = win:CreateFontString(nil, "OVERLAY", "PriceTrail_Grey")
    win.listFooter:SetPoint("TOPLEFT", boxFrame, "BOTTOMLEFT", 4, -3)

    win.scrollBar = CreateScrollBar(win)
    if win.scrollBar then
        win.scrollBar:SetPoint("TOPLEFT", list, "TOPRIGHT", 1, 0)
        win.scrollBar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 1, 0)
        win.scrollBar.onScroll = function(position)
            offset = math.floor(position * MaxOffset() + 0.5)
            for i = 1, NUM_ROWS do SetRow(rows[i], data[offset + i]) end
        end
    end

    ---------------- right: the item
    local detail = CreateFrame("Frame", nil, win)
    detail:SetPoint("TOPLEFT", RIGHT_X, -56)
    detail:SetPoint("BOTTOMRIGHT", -EDGE, EDGE + FOOTER_H)
    win.detail = detail
    local detailW = WIDTH - RIGHT_X - EDGE

    win.noItem = win:CreateFontString(nil, "OVERLAY", "PriceTrail_Grey")
    win.noItem:SetPoint("CENTER", detail, "CENTER")
    win.noItem:SetText("Pick an item on the left.")

    local iconButton = CreateFrame("Button", nil, detail)
    iconButton:SetSize(38, 38)
    iconButton:SetPoint("TOPLEFT", 0, 0)
    win.itemRim = iconButton:CreateTexture(nil, "ARTWORK", nil, 0)
    win.itemRim:SetAllPoints()
    win.itemIcon = iconButton:CreateTexture(nil, "ARTWORK", nil, 1)
    win.itemIcon:SetPoint("TOPLEFT", 2, -2)
    win.itemIcon:SetPoint("BOTTOMRIGHT", -2, 2)
    win.itemIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    iconButton:SetScript("OnEnter", function(self)
        if selected then ShowItemTooltip(self, selected.id, selected.link) end
    end)
    iconButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
    iconButton:SetScript("OnClick", function()
        if selected and selected.link and IsModifiedClick and IsModifiedClick() and _G.HandleModifiedItemClick then
            pcall(_G.HandleModifiedItemClick, selected.link)
        end
    end)
    win.itemName = detail:CreateFontString(nil, "OVERLAY", "PriceTrail_Big")
    win.itemName:SetPoint("TOPLEFT", iconButton, "TOPRIGHT", 10, -2)
    win.itemName:SetPoint("RIGHT", detail, "RIGHT", -200, 0)
    win.itemName:SetJustifyH("LEFT")
    win.itemName:SetWordWrap(false)
    win.itemSub = detail:CreateFontString(nil, "OVERLAY", "PriceTrail_Grey")
    win.itemSub:SetPoint("TOPLEFT", win.itemName, "BOTTOMLEFT", 0, -5)
    win.itemPrice = detail:CreateFontString(nil, "OVERLAY", "PriceTrail_Big")
    win.itemPrice:SetPoint("TOPRIGHT", 0, -2)
    win.itemPrice:SetJustifyH("RIGHT")
    local priceLabel = detail:CreateFontString(nil, "OVERLAY", "PriceTrail_Grey")
    priceLabel:SetPoint("TOPRIGHT", win.itemPrice, "BOTTOMRIGHT", 0, -5)
    priceLabel:SetText("Auctionator's price now")

    -- graph controls
    local controlsY = -(GRAPH_TOP - 56 - 26)
    win.rangeButtons = {}
    local x = 0
    for _, days in ipairs({ INTRADAY, 7, 30, 90, 0 }) do
        local text = days == INTRADAY and "48h" or days > 0 and (days .. "d") or "All"
        local button = PlateButton(detail, text, 44, function()
            ns.SetCfg("range", days)
            Render()
        end)
        button.days = days
        button:SetPoint("TOPLEFT", x, controlsY)
        x = x + 48
        table.insert(win.rangeButtons, button)
    end
    win.modeSupply = PlateButton(detail, "Listings", 72, function()
        ns.SetCfg("mode", "supply")
        Render()
    end)
    win.modeSupply:SetPoint("TOPRIGHT", 0, controlsY)
    win.modeHistory = PlateButton(detail, "History", 72, function()
        ns.SetCfg("mode", "history")
        Render()
    end)
    win.modeHistory:SetPoint("RIGHT", win.modeSupply, "LEFT", -4, 0)
    win.peerNote = detail:CreateFontString(nil, "OVERLAY", "PriceTrail_Small")
    win.peerNote:SetPoint("RIGHT", win.modeHistory, "LEFT", -10, 0)
    win.peerNote:SetTextColor(0.35, 0.72, 1)

    -- graph
    graph = ns.Graph.Create(detail)
    graph.frame:SetPoint("TOPLEFT", 0, -(GRAPH_TOP - 56))
    graph.frame:SetSize(detailW, GRAPH_H)
    Box(graph.frame, 0.4)

    -- breakdown
    local stats = CreateFrame("Frame", nil, detail)
    stats:SetPoint("TOPLEFT", 0, -(STATS_TOP - 56))
    stats:SetPoint("BOTTOMRIGHT")
    local colW = math.floor((detailW - 24) / 2)
    CreateStatList(stats, statsLeft, 4, colW - 8, 13)
    CreateStatList(stats, statsRight, colW + 20, colW - 8, 13)

    ---------------- footer: sharing
    local footer = CreateFrame("Frame", nil, win)
    footer:SetPoint("BOTTOMLEFT", EDGE + 4, EDGE + 2)
    footer:SetPoint("BOTTOMRIGHT", -(EDGE + 4), EDGE + 2)
    footer:SetHeight(24)
    local toggles = {
        Toggle(footer, "Share my prices", "share", "Answer guildmates' PriceTrail requests with your own Auctionator prices. Only your own scans are sent, never prices you got from others."),
        Toggle(footer, "Use guild prices", "showPeer", "Fill the days you have no price for with guildmates' prices (shown in blue)."),
        Toggle(footer, "Ask guild on open", "autoQuery", "When you open an item, ask the guild (and your group) for newer prices of it."),
        Toggle(footer, "Take in guild prices", "accept", "Store prices guildmates send. Switch off to ignore all incoming prices."),
    }
    local prev
    for _, toggle in ipairs(toggles) do
        if prev then toggle:SetPoint("LEFT", prev, "RIGHT", 14, 0) else toggle:SetPoint("LEFT", 0, 0) end
        prev = toggle
    end
    win.toggles = toggles
    local syncButton = PlateButton(footer, "Sync with guild", 110, function() ns.Sync.RequestBulk() end)
    syncButton:SetPoint("RIGHT", 0, 0)
    syncButton:SetScript("OnEnter", function(self)
        self.glow:Show()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Sync with guild", 1, 0.82, 0)
        GameTooltip:AddLine("Ask the guild for every price newer than your own latest scan (up to a week). One guildmate with PriceTrail sends them; it takes a few minutes, in the background.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    syncButton:SetScript("OnLeave", function(self) self.glow:Hide(); GameTooltip:Hide() end)
    win.syncStatus = footer:CreateFontString(nil, "OVERLAY", "PriceTrail_Small")
    win.syncStatus:SetPoint("RIGHT", syncButton, "LEFT", -8, 0)
    win.syncStatus:SetJustifyH("RIGHT")

    win:SetScript("OnHide", function()
        if box:HasFocus() then box:ClearFocus() end
        GameTooltip:Hide()
    end)
    if type(_G.UISpecialFrames) == "table" then tinsert(_G.UISpecialFrames, "PriceTrailFrame") end

    win:ClearAllPoints()
    local pos = ns.DB().pos
    if pos and type(pos.left) == "number" and type(pos.top) == "number" then
        win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos.left, pos.top)
    else
        win:SetPoint("CENTER", UIParent, "CENTER", 0, 30)
    end
end

--------------------------------------------------
-- 7. OPENING
--------------------------------------------------
local function Show()
    if not win then Build() end
    if not InCombatLockdown() and _G.SettingsPanel and _G.SettingsPanel:IsShown() then HideUIPanel(_G.SettingsPanel) end
    win:Show()
    for _, toggle in ipairs(win.toggles) do toggle:Refresh() end
    UpdateSyncStatus()
    UpdateKeep()
    ns.BuildIndex(function()
        if win:IsShown() and search ~= "" then RunSearch() end
    end)
    RunSearch()
    Render()
end

-- open the window on one item
function ns.OpenItem(id, link)
    if type(id) ~= "number" then return end
    selected = { id = id, link = link }
    ns.Remember(id)
    ns.RefreshFromAuctionator(id)
    if ns.Cfg("autoQuery") and ns.Sync then ns.Sync.Query(id) end
    if win and win:IsShown() then
        if search == "" then RunSearch() else UpdateRows() end
        Render()
    else
        Show()
    end
end

-- open the window searching for `text`; a link or ID opens that item straight away
function ns.Open(text)
    local id = ns.ItemIDFromLink(text) or tonumber((text or ""):match("^#?(%d+)$") or "")
    if id then
        ns.OpenItem(id, ns.ItemIDFromLink(text) and text or nil)
        return
    end
    if not win then Build() end
    win.search:SetText(text or "")
    search = text or ""
    win.clear:SetShown(search ~= "")
    Show()
    ns.BuildIndex(function()
        if not win:IsShown() then return end
        RunSearch()
        if #data == 1 then ns.OpenItem(data[1].id) end
    end)
end

function ns.Toggle()
    if win and win:IsShown() then win:Hide() else Show() end
end

--------------------------------------------------
-- 8. KEEPING UP TO DATE
--------------------------------------------------
ns.On("data", QueueRender)
ns.On("scan", QueueRender)
ns.On("config", function(key)
    if key == "showPeer" then QueueRender() end
    if key == "keepDays" then UpdateKeep() end
end)
ns.On("peer", function(id)
    if selected and selected.id == id then QueueRender() end
end)
ns.On("auctionator", function()
    if selected then ns.RefreshFromAuctionator(selected.id) end
    QueueRender()
end)
ns.On("sync", UpdateSyncStatus)

local events = CreateFrame("Frame")
events:RegisterEvent("GET_ITEM_INFO_RECEIVED")
events:SetScript("OnEvent", function(_, _, id)
    if not (id and pending[id]) then return end
    pending[id] = nil
    if not (win and win:IsShown()) then return end
    for i = 1, NUM_ROWS do
        local row = rows[i]
        if row.item and row.item.id == id then
            SetRow(row, row.item)
            if hoveredRow == row and row:IsMouseOver() then ShowItemTooltip(row, id) end
        end
    end
    if selected and selected.id == id then QueueRender() end
end)

-- shift-clicking an item link while the search box has focus opens that item
local function OnInsertLink(link)
    if not (win and win:IsShown() and win.search:HasFocus()) then return end
    local id = ns.ItemIDFromLink(link)
    if id then
        win.search:ClearFocus()
        ns.OpenItem(id, link)
    end
end
if type(_G.ChatEdit_InsertLink) == "function" then hooksecurefunc("ChatEdit_InsertLink", OnInsertLink) end
if type(_G.ChatFrameUtil) == "table" and type(_G.ChatFrameUtil.InsertLink) == "function" then
    hooksecurefunc(_G.ChatFrameUtil, "InsertLink", OnInsertLink)
end

-- refresh the sync line while a sync runs
C_Timer.NewTicker(1, function()
    if win and win:IsShown() then UpdateSyncStatus() end
end)

ns.UI = {
    Rows = function() return rows end,
    Data = function() return data end,
    Selected = function() return selected end,
    Win = function() return win end,
    Graph = function() return graph end,
    StatsLeft = function() return statsLeft end,
    StatsRight = function() return statsRight end,
    Render = Render,
}
