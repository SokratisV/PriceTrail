local _, ns = ...

--------------------------------------------------
-- THE GRAPH
-- Two views on one plot:
--   history - one point per day: the day's lowest price (gold line), the spread up to the day's
--             highest low (shaded bar), the full-scan median listing (pale line), the quantity for
--             sale (grey bars along the bottom); guildmates' days are blue dots.
--   supply  - the latest full scan's price ladder: one bar per price, as tall as the quantity at it.
-- Hovering shows the numbers for the day / price under the mouse. Everything is drawn from pooled
-- textures and lines, so redrawing costs nothing new.
--------------------------------------------------
ns.Graph = {}

local GOLD = { 1, 0.78, 0.2 }
local PEER = { 0.35, 0.72, 1 }
local MEDIAN = { 0.85, 0.85, 0.95 }
local QTY = { 0.55, 0.52, 0.48 }
local GRID = { 1, 1, 1, 0.07 }
local PAD_L, PAD_R, PAD_T, PAD_B = 58, 12, 22, 22
local QTY_SHARE = 0.22   -- the bottom part of the plot the quantity bars use

local Graph = {}
Graph.__index = Graph

local function Pool(create)
    return { items = {}, used = 0, create = create }
end
local function Take(pool)
    pool.used = pool.used + 1
    local item = pool.items[pool.used]
    if not item then
        item = pool.create()
        pool.items[pool.used] = item
    end
    item:Show()
    return item
end
local function Release(pool)
    for i = 1, #pool.items do pool.items[i]:Hide() end
    pool.used = 0
end

function ns.Graph.Create(parent)
    local self = setmetatable({}, Graph)
    local frame = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    self.frame = frame
    local plot = CreateFrame("Frame", nil, frame)
    plot:SetPoint("TOPLEFT", PAD_L, -PAD_T)
    plot:SetPoint("BOTTOMRIGHT", -PAD_R, PAD_B)
    self.plot = plot

    self.textures = Pool(function()
        local t = plot:CreateTexture(nil, "ARTWORK")
        return t
    end)
    self.lines = Pool(function()
        local line = plot:CreateLine(nil, "OVERLAY")
        line:SetThickness(2)
        return line
    end)
    self.canLine = type(plot.CreateLine) == "function"
    self.labels = Pool(function()
        local fs = frame:CreateFontString(nil, "OVERLAY", "PriceTrail_Small")
        return fs
    end)

    self.cursor = plot:CreateTexture(nil, "OVERLAY", nil, 2)
    self.cursor:SetColorTexture(1, 1, 1, 0.35)
    self.cursor:SetWidth(1)
    self.cursor:Hide()

    self.message = frame:CreateFontString(nil, "OVERLAY", "PriceTrail_Grey")
    self.message:SetPoint("CENTER", plot)
    self.message:SetWidth(320)
    self.message:SetWordWrap(true)

    self.legend = frame:CreateFontString(nil, "OVERLAY", "PriceTrail_Small")
    self.legend:SetPoint("TOPRIGHT", -PAD_R, -5)
    self.legend:SetJustifyH("RIGHT")

    plot:EnableMouse(true)
    plot:SetScript("OnEnter", function() self.hovering = true end)
    plot:SetScript("OnLeave", function()
        self.hovering = false
        self.cursor:Hide()
        self.hoverIndex = nil
        GameTooltip:Hide()
    end)
    plot:SetScript("OnUpdate", function() if self.hovering then self:Hover() end end)
    return self
end

function Graph:Reset()
    Release(self.textures)
    Release(self.lines)
    Release(self.labels)
    self.points, self.tiers, self.hoverIndex = nil, nil, nil
    self.message:SetText("")
    self.legend:SetText("")
    self.cursor:Hide()
end

function Graph:Size()
    local w, h = self.plot:GetWidth(), self.plot:GetHeight()
    if not w or w <= 0 then w = 400 end
    if not h or h <= 0 then h = 160 end
    return w, h
end

function Graph:Rect(x, y, w, h, r, g, b, a, layer)
    local t = Take(self.textures)
    t:SetDrawLayer(layer or "ARTWORK")
    t:ClearAllPoints()
    t:SetPoint("BOTTOMLEFT", self.plot, "BOTTOMLEFT", x, y)
    t:SetSize(math.max(1, w), math.max(1, h))
    t:SetColorTexture(r, g, b, a or 1)
    return t
end

function Graph:Line(x1, y1, x2, y2, color, alpha, thickness)
    if not self.canLine then return end
    local line = Take(self.lines)
    line:SetThickness(thickness or 2)
    line:SetColorTexture(color[1], color[2], color[3], alpha or 1)
    line:SetStartPoint("BOTTOMLEFT", self.plot, x1, y1)
    line:SetEndPoint("BOTTOMLEFT", self.plot, x2, y2)
end

function Graph:Label(text, point, x, y, justify)
    local fs = Take(self.labels)
    fs:ClearAllPoints()
    fs:SetPoint(point, self.plot, "BOTTOMLEFT", x, y)
    fs:SetJustifyH(justify or "CENTER")
    fs:SetText(text)
    return fs
end

function Graph:Grid(minValue, maxValue, bottom, height, format)
    local w = self:Size()
    for i = 0, 3 do
        local y = bottom + height * i / 3
        self:Rect(0, y, w, 1, GRID[1], GRID[2], GRID[3], GRID[4], "BACKGROUND")
        self:Label(format(minValue + (maxValue - minValue) * i / 3), "RIGHT", -6, y, "RIGHT")
    end
end

function Graph:ShowMessage(text)
    self:Reset()
    self.message:SetText(text)
end

--------------------------------------------------
-- HISTORY
--------------------------------------------------
-- `intraday`: the points are single full scans (fractional days, with a time `t`), not whole days
local function TimeText(day)
    return date("%a %H:%M", ns.DayZero() + day * 86400)
end

function Graph:SetHistory(points, firstDay, lastDay, intraday)
    self:Reset()
    if not points or #points == 0 then
        self.message:SetText(intraday
            and "No full scans of this item in the last 48 hours.\nEvery Auctionator Full Scan at the auction house adds a point here."
            or "No price history for this item yet.\nSearch for it at the auction house with Auctionator, or run a full scan.")
        return
    end
    self.mode = "history"
    self.intraday = intraday
    self.points = points
    firstDay = math.min(firstDay or points[1].day, points[1].day)
    lastDay = math.max(lastDay or points[#points].day, points[#points].day)
    if lastDay == firstDay then firstDay = firstDay - (intraday and 1 / 24 or 1) end
    self.firstDay, self.lastDay = firstDay, lastDay

    local w, h = self:Size()
    local priceBottom = h * QTY_SHARE + 6
    local priceHeight = h - priceBottom - 4
    local lo, hi, maxQty = math.huge, 0, 0
    local hasMed, hasPeer = false, false
    for _, p in ipairs(points) do
        lo = math.min(lo, p.low)
        hi = math.max(hi, p.high or p.low, p.med or 0)
        if p.qty and p.qty > maxQty then maxQty = p.qty end
        if p.med then hasMed = true end
        if p.peer or p.guild then hasPeer = true end
    end
    if hi <= lo then hi, lo = lo * 1.1 + 1, math.max(0, lo * 0.9 - 1) end
    local span = hi - lo
    lo, hi = math.max(0, lo - span * 0.08), hi + span * 0.08
    self.lo, self.hi = lo, hi

    local step = w / (lastDay - firstDay)
    local barW = intraday and 6 or math.max(2, math.min(14, step * 0.6))
    local function X(day) return (day - firstDay) * step end
    local function Y(value) return priceBottom + (value - lo) / (hi - lo) * priceHeight end
    self.X = X

    self:Grid(lo, hi, priceBottom, priceHeight, ns.ShortMoney)
    if maxQty > 0 then
        self:Label("qty " .. maxQty, "LEFT", 2, h * QTY_SHARE - 4, "LEFT")
    end

    local prev, prevMed
    for _, p in ipairs(points) do
        local x = X(p.day)
        local color = p.peer and PEER or GOLD
        -- quantity bar
        if p.qty and maxQty > 0 then
            self:Rect(x - barW / 2, 0, barW, math.max(1, p.qty / maxQty * (h * QTY_SHARE)), QTY[1], QTY[2], QTY[3], 0.55, "BORDER")
        end
        -- the day's spread
        local high = p.high or p.low
        if high > p.low then
            self:Rect(x - barW / 2, Y(p.low), barW, Y(high) - Y(p.low), color[1], color[2], color[3], 0.22, "BORDER")
        end
        -- lines
        local y = Y(p.low)
        if prev then self:Line(prev.x, prev.y, x, y, GOLD, prev.peer and p.peer and 0.6 or 1) end
        prev = { x = x, y = y, peer = p.peer }
        if p.med then
            local ym = Y(p.med)
            if prevMed then self:Line(prevMed.x, prevMed.y, x, ym, MEDIAN, 0.55, 1.5) end
            prevMed = { x = x, y = ym }
        end
        -- dot; a day combined with guild prices gets a blue ring
        if p.guild then self:Rect(x - 4.5, y - 4.5, 9, 9, PEER[1], PEER[2], PEER[3], 1, "OVERLAY") end
        local dot = self:Rect(x - 2.5, y - 2.5, 5, 5, color[1], color[2], color[3], 1, "OVERLAY")
        dot:SetDrawLayer("OVERLAY", 1)
    end

    -- dates (or times) along the bottom
    local Text = intraday and TimeText or ns.DayText
    self:Label(Text(firstDay), "TOPLEFT", 0, -4, "LEFT")
    self:Label(Text(lastDay), "TOPRIGHT", w, -4, "RIGHT")
    if intraday or lastDay - firstDay >= 4 then
        local mid = intraday and (firstDay + lastDay) / 2 or math.floor((firstDay + lastDay) / 2)
        self:Label(Text(mid), "TOP", X(mid), -4)
    end

    local legend = intraday and "|cffffc733lowest per scan|r" or "|cffffc733lowest|r"
    if hasMed then legend = legend .. "   |cffd9d9f2median listing|r" end
    if maxQty > 0 then legend = legend .. "   |cff8c857aquantity|r" end
    if hasPeer then legend = legend .. "   |cff59b8ffguild|r" end
    self.legend:SetText(legend)
end

--------------------------------------------------
-- SUPPLY
--------------------------------------------------
function Graph:SetSupply(tiers, snap)
    self:Reset()
    if not tiers or #tiers == 0 then
        self.message:SetText("No listings recorded for this item.\nRun a full scan with Auctionator (its Full Scan button) to see who sells it for what.")
        return
    end
    self.mode = "supply"
    self.tiers = tiers
    local w, h = self:Size()
    local maxQty = 0
    for _, tier in ipairs(tiers) do maxQty = math.max(maxQty, tier.qty) end
    local slot = w / #tiers
    local barW = math.max(2, slot * 0.75)
    self.slot = slot
    self:Grid(0, maxQty, 0, h - 4, function(v) return tostring(math.floor(v + 0.5)) end)
    local cheapest = tiers[1].unit
    for i, tier in ipairs(tiers) do
        -- gold for the cheapest, fading to bronze as the price climbs
        local share = math.min(1, (tier.unit / cheapest - 1) / 0.5)
        local r, g, b = 1 - share * 0.35, 0.78 - share * 0.4, 0.2 + share * 0.05
        self:Rect((i - 1) * slot + (slot - barW) / 2, 0, barW, math.max(1, tier.qty / maxQty * (h - 4)), r, g, b, 0.85)
    end
    self:Label(ns.ShortMoney(tiers[1].unit), "TOPLEFT", 0, -4, "LEFT")
    self:Label(ns.ShortMoney(tiers[#tiers].unit), "TOPRIGHT", w, -4, "RIGHT")
    local shown = 0
    for _, tier in ipairs(tiers) do shown = shown + tier.qty end
    local note = snap and snap.q and shown < snap.q and ("  |cff8c857a(cheapest %d prices of %d listings)|r"):format(#tiers, snap.n or 0) or ""
    self.legend:SetText("|cffffc733quantity at each price|r" .. note)
end

--------------------------------------------------
-- HOVER
--------------------------------------------------
function Graph:Hover()
    local plot = self.plot
    local scale = plot:GetEffectiveScale()
    local cx = GetCursorPosition() / scale
    local left = plot:GetLeft()
    if not left then return end
    local x = cx - left
    local w, h = self:Size()

    if self.mode == "history" and self.points then
        local best, bestDist
        for i, p in ipairs(self.points) do
            local d = math.abs(self.X(p.day) - x)
            if not bestDist or d < bestDist then best, bestDist = i, d end
        end
        if not best then return end
        if best ~= self.hoverIndex then
            self.hoverIndex = best
            local p = self.points[best]
            self.cursor:ClearAllPoints()
            self.cursor:SetPoint("BOTTOM", plot, "BOTTOMLEFT", self.X(p.day), 0)
            self.cursor:SetHeight(h)
            self.cursor:Show()
            GameTooltip:SetOwner(plot, "ANCHOR_CURSOR")
            if self.intraday and p.t then
                GameTooltip:AddLine("Full scan, " .. date("%a %d %b, %H:%M", p.t), 1, 0.82, 0)
            else
                GameTooltip:AddLine(ns.DayText(p.day, true), 1, 0.82, 0)
            end
            GameTooltip:AddDoubleLine("Lowest price", ns.Money(p.low), 1, 1, 1, 1, 1, 1)
            if p.high and p.high ~= p.low then
                GameTooltip:AddDoubleLine("Highest of the day's lows", ns.Money(p.high), 1, 1, 1, 1, 1, 1)
            end
            if p.med then GameTooltip:AddDoubleLine("Median listing (full scan)", ns.Money(p.med), 1, 1, 1, 1, 1, 1) end
            if p.qty then GameTooltip:AddDoubleLine(self.intraday and "For sale" or "Most for sale", tostring(p.qty), 1, 1, 1, 1, 1, 1) end
            if p.peer then GameTooltip:AddLine("From " .. p.peer .. " (guild)", PEER[1], PEER[2], PEER[3]) end
            if p.guild then GameTooltip:AddLine("Combined with prices from " .. p.guild .. " (guild)", PEER[1], PEER[2], PEER[3]) end
            GameTooltip:Show()
        end
    elseif self.mode == "supply" and self.tiers then
        local index = math.max(1, math.min(#self.tiers, math.floor(x / self.slot) + 1))
        if index ~= self.hoverIndex then
            self.hoverIndex = index
            self.cursor:ClearAllPoints()
            self.cursor:SetPoint("BOTTOM", plot, "BOTTOMLEFT", (index - 0.5) * self.slot, 0)
            self.cursor:SetHeight(h)
            self.cursor:Show()
            local tier = self.tiers[index]
            local cumulative, cost = 0, 0
            for i = 1, index do
                cumulative = cumulative + self.tiers[i].qty
                cost = cost + self.tiers[i].qty * self.tiers[i].unit
            end
            GameTooltip:SetOwner(plot, "ANCHOR_CURSOR")
            GameTooltip:AddLine(ns.Money(tier.unit) .. " each", 1, 0.82, 0)
            GameTooltip:AddDoubleLine("Quantity at this price", tostring(tier.qty), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("Listings", tostring(tier.n), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("Up to here", cumulative .. " items", 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("Buying all of them", ns.Money(cost), 1, 1, 1, 1, 1, 1)
            local above = (tier.unit / self.tiers[1].unit - 1)
            if above > 0 then GameTooltip:AddLine(ns.Percent(above, true) .. " over the cheapest", 0.6, 0.6, 0.6) end
            GameTooltip:Show()
        end
    end
end
