local _, ns = ...

--------------------------------------------------
-- FULL SCANS
-- When Auctionator finishes a full scan it hands every listing it saw to whoever listens on its event
-- bus. Auctionator itself keeps only the lowest price per item; PriceTrail keeps the whole picture for
-- the newest scan of each item: how many listings and sellers, the quantity for sale, the price
-- ladder, the median. Nothing of Auctionator's is changed.
--
-- snap[itemID] = {
--   t = time of the scan, day = scan day,
--   n = listings with a buyout, b = bid-only listings, q = items for sale, s = sellers, mine = my listings,
--   min, p10, med, mean, max = unit buyout prices (p10/med/mean weighted by quantity),
--   d5, d20 = how many items are within 5% / 20% of the cheapest,
--   tiers = "unit:qty:listings;..." for the cheapest MAX_TIERS prices,
-- }
--------------------------------------------------
local MAX_TIERS = 40
local STEP = 600   -- listings handled per frame

ns.Scan = {}

local function Summarize(list, me)
    table.sort(list, function(a, b) return a.unit < b.unit end)
    local snap = { n = #list, q = 0, s = 0, mine = 0 }
    local sellers = {}
    local value = 0
    for _, listing in ipairs(list) do
        snap.q = snap.q + listing.count
        value = value + listing.unit * listing.count
        if listing.owner then
            if not sellers[listing.owner] then sellers[listing.owner] = true; snap.s = snap.s + 1 end
            if listing.owner == me then snap.mine = snap.mine + 1 end
        end
    end
    if #list == 0 then return snap end
    snap.min, snap.max = list[1].unit, list[#list].unit
    snap.mean = math.floor(value / snap.q + 0.5)

    local cumulative, d5, d20 = 0, 0, 0
    for _, listing in ipairs(list) do
        cumulative = cumulative + listing.count
        if not snap.p10 and cumulative >= snap.q * 0.1 then snap.p10 = listing.unit end
        if not snap.med and cumulative >= snap.q * 0.5 then snap.med = listing.unit end
        if listing.unit <= snap.min * 1.05 then d5 = d5 + listing.count end
        if listing.unit <= snap.min * 1.20 then d20 = d20 + listing.count end
    end
    snap.d5, snap.d20 = d5, d20

    -- the price ladder: one step per distinct unit price, cheapest first
    local tiers, last = {}, nil
    for _, listing in ipairs(list) do
        if last and last.unit == listing.unit then
            last.qty, last.n = last.qty + listing.count, last.n + 1
        else
            if #tiers >= MAX_TIERS then break end
            last = { unit = listing.unit, qty = listing.count, n = 1 }
            tiers[#tiers + 1] = last
        end
    end
    local parts = {}
    for i, tier in ipairs(tiers) do parts[i] = tier.unit .. ":" .. tier.qty .. ":" .. tier.n end
    snap.tiers = table.concat(parts, ";")
    return snap
end

function ns.Scan.Tiers(snap)
    local tiers = {}
    if type(snap) ~= "table" or type(snap.tiers) ~= "string" then return tiers end
    for unit, qty, n in snap.tiers:gmatch("(%d+):(%d+):(%d+)") do
        tiers[#tiers + 1] = { unit = tonumber(unit), qty = tonumber(qty), n = tonumber(n) }
    end
    return tiers
end

-- `raw` is Auctionator's list of { auctionInfo = { GetAuctionItemInfo(...) }, itemLink = link }
-- (count is field 3, buyout 10, owner 14, item id 17). Grouped by item across frames.
local busy = false
function ns.Scan.Process(raw, done)
    if busy or type(raw) ~= "table" then return false end
    busy = true
    local me = _G.UnitName and _G.UnitName("player")
    local byItem, bidOnly = {}, {}
    local i, total = 1, #raw

    local function Finish()
        local snaps, own = ns.Store("snap"), ns.Store("own")
        local now, today = time(), ns.Today()
        local items = 0
        for id, list in pairs(byItem) do
            local snap = Summarize(list, me)
            snap.t, snap.day, snap.b = now, today, bidOnly[id] or 0
            snaps[id] = snap
            items = items + 1
            if snap.min then
                ns.Record(own, id, today, snap.min, snap.min, snap.q, snap.med)
                ns.RecordScan(own, id, now, snap.min, snap.med, snap.q)
            end
        end
        -- items that only had bids still get a (smaller) entry
        for id, count in pairs(bidOnly) do
            if not byItem[id] then
                snaps[id] = { t = now, day = today, n = 0, q = 0, s = 0, mine = 0, b = count }
                items = items + 1
            end
        end
        ns.DB().lastScan = ns.DB().lastScan or {}
        ns.DB().lastScan[ns.RealmKey()] = now
        busy = false
        ns.Fire("scan", items)
        ns.Fire("data")
        if done then done(items) end
    end

    local ticker
    ticker = C_Timer.NewTicker(0, function()
        local stop = math.min(total, i + STEP - 1)
        for k = i, stop do
            local entry = raw[k]
            local info = type(entry) == "table" and entry.auctionInfo
            if type(info) == "table" then
                local id = tonumber(info[17]) or ns.ItemIDFromLink(entry.itemLink)
                local count, buyout = tonumber(info[3]), tonumber(info[10])
                if id and id > 0 and count and count > 0 then
                    if buyout and buyout > 0 then
                        local list = byItem[id]
                        if not list then list = {}; byItem[id] = list end
                        local owner = info[14]
                        list[#list + 1] = { unit = math.ceil(buyout / count), count = count,
                            owner = (type(owner) == "string" and owner ~= "") and owner or nil }
                    else
                        bidOnly[id] = (bidOnly[id] or 0) + 1
                    end
                end
            end
        end
        i = stop + 1
        if i > total then
            ticker:Cancel()
            local ok, err = pcall(Finish)
            if not ok then
                busy = false
                if _G.geterrorhandler then _G.geterrorhandler()(err) end
            end
        end
    end)
    return true
end

--------------------------------------------------
-- LISTENING ON AUCTIONATOR'S EVENT BUS
-- Its listeners are called in a plain loop, so an error here must not escape into Auctionator.
--------------------------------------------------
local listener = {}
function listener:ReceiveEvent(eventName, raw)
    local ok, err = pcall(function()
        if eventName == ns.Scan.completeEvent then
            ns.Scan.Process(raw, function(items)
                ns.Print(("recorded the listings of %d items from the full scan."):format(items))
            end)
        end
    end)
    if not ok and _G.geterrorhandler then _G.geterrorhandler()(err) end
end

local registered = false
function ns.Scan.Register()
    if registered then return true end
    local a = _G.Auctionator
    local bus = type(a) == "table" and a.EventBus
    local fullScan = type(a) == "table" and a.FullScan
    local event = type(fullScan) == "table" and type(fullScan.Events) == "table" and fullScan.Events.ScanComplete
    if type(bus) ~= "table" or type(bus.Register) ~= "function" or not event then return false end
    ns.Scan.completeEvent = event
    local ok = pcall(bus.Register, bus, listener, { event })
    registered = ok
    return ok
end

if not ns.Scan.Register() then ns.On("login", ns.Scan.Register) end
