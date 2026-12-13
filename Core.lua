local ADDON, ns = ...

--------------------------------------------------
-- PRICETRAIL CORE
-- The part with no frames in it: settings, the price archive, reading Auctionator, the item name
-- index and search, the statistics and money text. Scan.lua adds full-scan listings, Sync.lua trades
-- prices with guildmates, Graph.lua and UI.lua draw it all.
--------------------------------------------------
ns.NAME = "PriceTrail"
ns.VERSION = "1.1.1"

--------------------------------------------------
-- 1. A TINY CALLBACK BUS (core -> window)
--------------------------------------------------
local listeners = {}
function ns.On(event, fn)
    listeners[event] = listeners[event] or {}
    table.insert(listeners[event], fn)
end
function ns.Fire(event, ...)
    for _, fn in ipairs(listeners[event] or {}) do
        local ok, err = pcall(fn, ...)
        if not ok and _G.geterrorhandler then _G.geterrorhandler()(err) end
    end
end

function ns.Print(text)
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffe6b84dPriceTrail|r: " .. tostring(text)) end
end

--------------------------------------------------
-- 2. SETTINGS AND STORAGE
-- WoW Forever hands SavedVariables over empty at ADDON_LOADED and swaps in the real table later, so
-- nothing keeps a reference: ns.DB() reads the global every time (and fills in what is missing once
-- per table it sees).
--
-- PriceTrailDB = {
--   cfg    = { settings },
--   own    = { [realmKey] = { [itemID] = { l = {[day]=copper}, h = {...}, a = {...}, m = {...} } } },
--   peer   = { [realmKey] = { [itemID] = { l, h, a, m, by = "Name-Realm", t = time } } },
--   snap   = { [realmKey] = { [itemID] = last full-scan listing breakdown, see Scan.lua } },
--   recent = { itemID, ... newest first },
-- }
-- l = lowest price seen that day, h = highest of the day's lowest prices, a = most for sale that day,
-- m = median unit price of the listings in that day's full scan. Days count like Auctionator's.
--------------------------------------------------
local DEFAULTS = {
    share = true,       -- answer guildmates' requests with my prices
    accept = true,      -- take in guildmates' prices
    showPeer = true,    -- use guildmates' prices in the graph and the numbers
    autoQuery = true,   -- ask the guild about an item when it is opened
    altClick = true,    -- alt-click an item to open it here
    keepDays = 60,      -- how long prices are kept (KEEP_MIN..KEEP_MAX)
    range = 30,         -- graph range in days (0 = everything)
    mode = "history",   -- graph mode: "history" or "supply"
}
ns.DEFAULTS = DEFAULTS
ns.KEEP_MIN, ns.KEEP_MAX = 21, 120
local CFG_VERSION = 2

local function ClampKeep(days)
    days = math.floor(tonumber(days) or DEFAULTS.keepDays)
    return math.max(ns.KEEP_MIN, math.min(ns.KEEP_MAX, days))
end

local checked
function ns.DB()
    local db = _G.PriceTrailDB
    if type(db) ~= "table" then
        db = {}
        _G.PriceTrailDB = db
    end
    if db ~= checked then
        if type(db.cfg) ~= "table" then db.cfg = {} end
        for key, value in pairs(DEFAULTS) do
            if db.cfg[key] == nil or type(db.cfg[key]) ~= type(value) then db.cfg[key] = value end
        end
        -- pre-release builds kept 180 days by default; that was never a choice, so it becomes the new default
        if (tonumber(db.cfgVersion) or 1) < 2 and db.cfg.keepDays == 180 then db.cfg.keepDays = DEFAULTS.keepDays end
        db.cfgVersion = CFG_VERSION
        db.cfg.keepDays = ClampKeep(db.cfg.keepDays)
        for _, key in ipairs({ "own", "peer", "snap" }) do
            if type(db[key]) ~= "table" then db[key] = {} end
        end
        if type(db.recent) ~= "table" then db.recent = {} end
        if type(db.pos) ~= "table" then db.pos = nil end
        checked = db
    end
    return db
end

function ns.Cfg(key) return ns.DB().cfg[key] end
function ns.SetCfg(key, value)
    ns.DB().cfg[key] = value
    ns.Fire("config", key, value)
end

-- Prices are per auction house: realm and faction
local realmKey
function ns.RealmKey()
    if realmKey then return realmKey end
    local realm = _G.GetNormalizedRealmName and _G.GetNormalizedRealmName()
    if not realm or realm == "" then
        realm = _G.GetRealmName and _G.GetRealmName()
        realm = realm and realm:gsub("[%s%-]", "") or nil
    end
    local faction = _G.UnitFactionGroup and _G.UnitFactionGroup("player")
    if not realm or realm == "" or not faction then return "?" end   -- too early; not cached
    realmKey = realm .. "-" .. faction
    return realmKey
end

function ns.Store(kind)
    local db = ns.DB()
    local realm = ns.RealmKey()
    local store = db[kind][realm]
    if type(store) ~= "table" then
        store = {}
        db[kind][realm] = store
    end
    return store
end

--------------------------------------------------
-- 3. DAYS
-- The same day numbers Auctionator uses (days since its day zero), so its history lines up.
--------------------------------------------------
local function DayZero()
    local a = _G.Auctionator
    local zero = type(a) == "table" and type(a.Constants) == "table" and a.Constants.SCAN_DAY_0
    if type(zero) == "number" then return zero end
    return time({ year = 2020, month = 1, day = 1, hour = 0 })
end

ns.DayZero = DayZero

function ns.Today()
    return math.floor((time() - DayZero()) / 86400)
end

function ns.DayTime(day)
    return DayZero() + day * 86400 + 43200   -- midday, clear of the clock change
end

function ns.DayText(day, long)
    return date(long and "%a %d %b %Y" or "%d %b", ns.DayTime(day))
end

--------------------------------------------------
-- 4. THE ARCHIVE
-- Every price PriceTrail learns lands here: Auctionator's own history (it forgets after 21 days by
-- default; this keeps `keepDays`), full scans, and guildmates' prices (kept apart, under "peer").
--------------------------------------------------
local MAX_COPPER = 1e11   -- 10 million gold: anything above is junk
ns.MAX_COPPER = MAX_COPPER

local function Valid(n, allowZero)
    return type(n) == "number" and n == n and n < MAX_COPPER and (n > 0 or (allowZero and n == 0))
end

local function Entry(store, id)
    local entry = store[id]
    if type(entry) ~= "table" then
        entry = { l = {}, h = {}, a = {} }
        store[id] = entry
    end
    return entry
end

-- Merge one day's numbers into one item: lowest of lows, highest of highs, most for sale.
-- Returns true when anything changed.
function ns.Record(store, id, day, low, high, qty, med)
    if type(id) ~= "number" or type(day) ~= "number" or not Valid(low) then return false end
    local today = ns.Today()
    if day > today + 1 or day < today - ns.Cfg("keepDays") then return false end
    high = Valid(high) and math.max(high, low) or low
    local entry = Entry(store, id)
    local changed = false
    if not entry.l[day] or low < entry.l[day] then entry.l[day] = low; changed = true end
    if not entry.h[day] or high > entry.h[day] then entry.h[day] = high; changed = true end
    if Valid(qty, true) then
        if not entry.a[day] or qty > entry.a[day] then entry.a[day] = qty; changed = true end
    end
    -- the day's median comes from its biggest full scan (by items for sale): a small late scan does
    -- not replace a big early one. mq holds the size of the scan the median came from.
    if Valid(med) then
        entry.m = entry.m or {}
        entry.mq = entry.mq or {}
        local weight = Valid(qty, true) and qty or 0
        local held = entry.mq[day]
        if entry.m[day] == nil or held == nil or weight >= held then
            if entry.m[day] ~= med or held ~= weight then
                entry.m[day], entry.mq[day] = med, weight
                changed = true
            end
        end
    end
    return changed
end

-- Every full scan of the last 48 hours, one by one, so the graph can show a day's movement.
-- entry.s is a flat list: time, lowest, median (0 = none), quantity, time, lowest, ...
ns.SCAN_WINDOW = 48 * 3600

local function KeepRecentScans(s, cutoff)
    local kept = {}
    if type(s) ~= "table" then return kept end
    for i = 1, #s - 3, 4 do
        if type(s[i]) == "number" and s[i] >= cutoff then
            kept[#kept + 1], kept[#kept + 2], kept[#kept + 3], kept[#kept + 4] = s[i], s[i + 1], s[i + 2], s[i + 3]
        end
    end
    return kept
end

function ns.RecordScan(store, id, t, low, med, qty)
    if type(id) ~= "number" or type(t) ~= "number" or not Valid(low) then return false end
    local entry = Entry(store, id)
    local kept = KeepRecentScans(entry.s, time() - ns.SCAN_WINDOW)
    local n = #kept
    kept[n + 1], kept[n + 2] = t, low
    kept[n + 3] = Valid(med) and med or 0
    kept[n + 4] = Valid(qty, true) and qty or 0
    entry.s = kept
    return true
end

-- the scans as points: { t, day (fractional), low, high = low, med, qty }, oldest first
function ns.ScanPoints(id)
    local entry = ns.Store("own")[id]
    local points = {}
    if not entry then return points end
    local s = KeepRecentScans(entry.s, time() - ns.SCAN_WINDOW)
    local zero = ns.DayZero()
    for i = 1, #s, 4 do
        points[#points + 1] = { t = s[i], day = (s[i] - zero) / 86400, low = s[i + 1], high = s[i + 1],
            med = s[i + 2] > 0 and s[i + 2] or nil, qty = s[i + 3] }
    end
    table.sort(points, function(a, b) return a.t < b.t end)
    return points
end

-- the newest day the item has, or nil
function ns.LatestDay(entry)
    local latest
    if type(entry) == "table" and type(entry.l) == "table" then
        for day in pairs(entry.l) do
            if not latest or day > latest then latest = day end
        end
    end
    return latest
end

-- Drop days older than keepDays (once a session, in slices)
local function Prune(store, cutoff)
    for id, entry in pairs(store) do
        if type(entry) ~= "table" or type(entry.l) ~= "table" then
            store[id] = nil
        else
            for _, field in ipairs({ "l", "h", "a", "m", "mq" }) do
                local days = entry[field]
                if type(days) == "table" then
                    for day in pairs(days) do
                        if type(day) ~= "number" or day < cutoff then days[day] = nil end
                    end
                end
            end
            if entry.s ~= nil then
                entry.s = KeepRecentScans(entry.s, time() - ns.SCAN_WINDOW)
                if #entry.s == 0 then entry.s = nil end
            end
            if next(entry.l) == nil then store[id] = nil end
        end
    end
end

-- Drop everything older than keepDays now: own and guild prices, and full scans that old
function ns.PruneOld()
    local cutoff = ns.Today() - ns.Cfg("keepDays")
    Prune(ns.Store("own"), cutoff)
    Prune(ns.Store("peer"), cutoff)
    local snaps = ns.Store("snap")
    for id, snap in pairs(snaps) do
        if type(snap) ~= "table" or type(snap.day) ~= "number" or snap.day < cutoff then snaps[id] = nil end
    end
end

-- Change how long prices are kept (clamped to KEEP_MIN..KEEP_MAX); a shorter time prunes at once.
-- Returns the value actually set.
function ns.SetKeepDays(days)
    days = ClampKeep(days)
    local old = ns.Cfg("keepDays")
    if days == old then return days end
    ns.DB().cfg.keepDays = days
    if days < old then ns.PruneOld() end
    ns.Fire("config", "keepDays", days)
    ns.Fire("data")
    return days
end

--------------------------------------------------
-- 5. AUCTIONATOR
-- Its public API for current prices; its price database (read only, never written) for history.
--------------------------------------------------
local CALLER = "PriceTrail"

local function API()
    local a = _G.Auctionator
    local api = type(a) == "table" and a.API
    return type(api) == "table" and type(api.v1) == "table" and api.v1 or nil
end

function ns.HasAuctionator() return API() ~= nil end

local function Ask(name, id, link)
    local v1 = API()
    if not v1 then return nil end
    if link and type(v1[name .. "ByItemLink"]) == "function" then
        local ok, value = pcall(v1[name .. "ByItemLink"], CALLER, link)
        if ok and value ~= nil then return value end
    end
    if id and type(v1[name .. "ByItemID"]) == "function" then
        local ok, value = pcall(v1[name .. "ByItemID"], CALLER, id)
        if ok then return value end
    end
    return nil
end

-- what Auctionator says now: price, days since it was seen, whether it is for this exact item
function ns.Current(id, link)
    local price = Ask("GetAuctionPrice", id, link)
    if not Valid(price) then price = nil end
    local age = Ask("GetAuctionAge", id, link)
    local exact = Ask("IsAuctionDataExact", id, link)
    return price, (type(age) == "number" and age or nil), exact
end

function ns.VendorPrice(id, link)
    local fn = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
    if fn then
        local ok, _, _, _, _, _, _, _, _, _, _, sell = pcall(fn, link or id)
        if ok and type(sell) == "number" and sell > 0 then return sell end
    end
    local price = Ask("GetVendorPrice", id, link)
    return Valid(price) and price or nil
end

-- Auctionator's raw per-realm price table, or nil
local function AuctionatorPrices()
    local a = _G.Auctionator
    local database = type(a) == "table" and a.Database
    local db = type(database) == "table" and database.db
    return type(db) == "table" and db or nil
end

-- Copy one item's history from Auctionator into the archive
local function ImportEntry(store, id, raw)
    if type(raw) ~= "table" or type(raw.h) ~= "table" then return false end
    local changed = false
    for dayKey, high in pairs(raw.h) do
        local day = tonumber(dayKey)
        local low = type(raw.l) == "table" and raw.l[dayKey] or high
        local qty = type(raw.a) == "table" and raw.a[dayKey] or nil
        if day and ns.Record(store, id, day, low, high, qty) then changed = true end
    end
    return changed
end

-- Bring one item up to date (cheap; done whenever an item is shown)
function ns.RefreshFromAuctionator(id)
    local prices = AuctionatorPrices()
    if not prices or type(id) ~= "number" then return false end
    return ImportEntry(ns.Store("own"), id, prices[tostring(id)])
end

-- The whole Auctionator database, in slices across frames, then prune the old days
local importing = false
function ns.ImportAll(done)
    if importing then return end
    local prices = AuctionatorPrices()
    if not prices then
        if done then done(0) end
        return
    end
    importing = true
    local keys = {}
    for key in pairs(prices) do
        if type(key) == "string" and key:match("^%d+$") then keys[#keys + 1] = key end
    end
    local store = ns.Store("own")
    local i, count = 1, 0
    local ticker
    ticker = C_Timer.NewTicker(0, function()
        local stop = math.min(#keys, i + 400)
        for k = i, stop do
            if ImportEntry(store, tonumber(keys[k]), prices[keys[k]]) then count = count + 1 end
        end
        i = stop + 1
        if i > #keys then
            ticker:Cancel()
            ns.PruneOld()
            importing = false
            ns.Fire("data")
            if done then done(count) end
        end
    end)
end

--------------------------------------------------
-- 6. ITEM INFO
-- C_Item first (Forever has no item globals); every call guarded.
--------------------------------------------------
local function Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c = pcall(fn, ...)
    if not ok then return nil end
    return a, b, c
end

function ns.ItemInfo(id)
    local name, link, quality = Call((C_Item and C_Item.GetItemInfo) or _G.GetItemInfo, id)
    return name, link, quality
end

function ns.ItemIcon(id)
    if type(id) ~= "number" then return nil end
    return (Call((C_Item and C_Item.GetItemIconByID) or _G.GetItemIcon, id))
end

function ns.RequestItem(id)
    if C_Item and C_Item.RequestLoadItemDataByID then
        Call(C_Item.RequestLoadItemDataByID, id)
    else
        ns.ItemInfo(id)
    end
end

function ns.ItemIDFromLink(text)
    if type(text) ~= "string" then return nil end
    local id = text:match("item:(%d+)")
    return id and tonumber(id) or nil
end

function ns.QualityColor(quality)
    if quality and C_Item and C_Item.GetItemQualityColor then
        local ok, r, g, b = pcall(C_Item.GetItemQualityColor, quality)
        if ok and r then return r, g, b end
    end
    local color = quality and _G.ITEM_QUALITY_COLORS and _G.ITEM_QUALITY_COLORS[quality]
    if color then return color.r, color.g, color.b end
    return 1, 1, 1
end

function ns.HasData(id)
    return ns.Store("own")[id] ~= nil or ns.Store("peer")[id] ~= nil or ns.Store("snap")[id] ~= nil
end

function ns.Remember(id)
    local recent = ns.DB().recent
    for i = #recent, 1, -1 do
        if recent[i] == id then table.remove(recent, i) end
    end
    table.insert(recent, 1, id)
    while #recent > 40 do table.remove(recent) end
end

--------------------------------------------------
-- 7. THE NAME INDEX AND SEARCH (as in ItemPeek)
-- QuestieDB has a name for every item, loaded or not; read once, in slices, the first time it is
-- needed. Without it, the names the client has cached for items in the archive are searched.
--------------------------------------------------
local ids, names, lowers = {}, {}, {}
local indexState = "idle"   -- idle, building, ready, none
local indexProgress = 0
local onIndexed = {}
local indexer

-- QuestieDB hands its library to an addon that names the contract it was written for (6) and
-- itself; the LibQuestieDB global is going away. An older QuestieDB still has only the global.
local QUESTIEDB_CONTRACT = 6
local function QuestieLib()
    if type(_G.GetLibQuestieDB) == "function" then
        local ok, lib = pcall(_G.GetLibQuestieDB, QUESTIEDB_CONTRACT, ADDON)
        return ok and lib or nil
    end
    return rawget(_G, "LibQuestieDB")
end

local function QuestieItems()
    local lib = QuestieLib()
    local item = type(lib) == "table" and lib.Item
    if type(item) == "table" and type(item.GetAllIds) == "function" then return item end
    return nil
end

local function QuestieName(db, id)
    if type(db.name) == "function" then
        local ok, name = pcall(db.name, id)
        if ok then return name end
    end
    if type(db.Get) == "function" then
        local ok, name = pcall(db.Get, id, "name")
        if ok then return name end
    end
    return nil
end

function ns.IndexState() return indexState, indexProgress, #ids end

local function FinishIndex(state)
    indexState = state
    if indexer then indexer:SetScript("OnUpdate", nil) end
    local callbacks = onIndexed
    onIndexed = {}
    for _, callback in ipairs(callbacks) do pcall(callback) end
end

function ns.BuildIndex(callback)
    if callback then
        if indexState == "ready" or indexState == "none" then callback() return end
        onIndexed[#onIndexed + 1] = callback
    end
    if indexState ~= "idle" then return end
    local db = QuestieItems()
    local ok, all = false, nil
    if db then ok, all = pcall(db.GetAllIds) end
    if not ok or type(all) ~= "table" then FinishIndex("none") return end

    indexState = "building"
    local i, total = 1, #all
    local clock = _G.debugprofilestop
    indexer = indexer or CreateFrame("Frame")
    indexer:SetScript("OnUpdate", function()
        local start = clock and clock() or 0
        local done = 0
        while i <= total do
            local id = all[i]
            local name = QuestieName(db, id)
            if type(name) == "string" and name ~= "" then
                local n = #ids + 1
                ids[n], names[n], lowers[n] = id, name, name:lower()
            end
            i, done = i + 1, done + 1
            if (clock and clock() - start > 8) or (not clock and done >= 400) then break end
        end
        indexProgress = total > 0 and (i - 1) / total or 1
        if i > total then FinishIndex("ready") end
    end)
end

local function Trim(text) return (text:gsub("^%s+", ""):gsub("%s+$", "")) end
ns.Trim = Trim
ns.MAX_RESULTS = 200

-- a list of { id, name }, items with prices first; and whether it was cut short
function ns.Search(text)
    local results, seen = {}, {}
    if type(text) ~= "string" then return results, false end
    text = Trim(text)
    if text == "" then return results, false end
    local function Add(id, name)
        if seen[id] then return end
        seen[id] = true
        results[#results + 1] = { id = id, name = name }
    end

    local linked = ns.ItemIDFromLink(text) or tonumber(text:match("^#?(%d+)$") or "")
    if linked then
        Add(linked, ns.ItemInfo(linked) or ("item:" .. linked))
        return results, false
    end

    local query = text:lower()
    local words = {}
    for word in query:gmatch("%S+") do words[#words + 1] = word end

    -- the candidates: the QuestieDB index, or cached names of archived items
    local candIds, candNames, candLowers = ids, names, lowers
    if indexState ~= "ready" then
        candIds, candNames, candLowers = {}, {}, {}
        local own = ns.Store("own")
        for id in pairs(own) do
            local name = ns.ItemInfo(id)
            if name then
                local n = #candIds + 1
                candIds[n], candNames[n], candLowers[n] = id, name, name:lower()
            end
        end
    end

    local hits = {}
    for n = 1, #candLowers do
        local lower = candLowers[n]
        local match = true
        for w = 1, #words do
            if not lower:find(words[w], 1, true) then match = false break end
        end
        if match then
            local rank
            if lower == query then rank = 0
            elseif lower:sub(1, #query) == query then rank = 1
            elseif lower:find(" " .. query, 1, true) then rank = 2
            else rank = 3 end
            if not ns.HasData(candIds[n]) then rank = rank + 4 end   -- priced items first
            hits[#hits + 1] = { n = n, rank = rank }
        end
    end
    table.sort(hits, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        local la, lb = #candNames[a.n], #candNames[b.n]
        if la ~= lb then return la < lb end
        if candNames[a.n] ~= candNames[b.n] then return candNames[a.n] < candNames[b.n] end
        return candIds[a.n] < candIds[b.n]
    end)
    for k = 1, math.min(#hits, ns.MAX_RESULTS) do
        Add(candIds[hits[k].n], candNames[hits[k].n])
    end
    if #results == 0 then
        local name, link = ns.ItemInfo(text)
        local id = ns.ItemIDFromLink(link)
        if id then Add(id, name) end
    end
    return results, #hits > ns.MAX_RESULTS
end

--------------------------------------------------
-- 8. ONE ITEM'S PRICE POINTS AND THEIR STATISTICS
--------------------------------------------------
-- Sorted { day, low, high, qty, med, peer, guild } from `firstDay` on (nil = all).
-- With guild prices included, a day both have is combined: the lower low, the higher high, the most
-- for sale, the median of the bigger scan. `peer` = only guild prices that day (the sender's name);
-- `guild` = my day, which guild prices changed.
local function MedianWeight(entry, day)
    return (entry.mq and entry.mq[day]) or entry.a[day] or 0
end

function ns.Points(id, firstDay, includePeer)
    local byDay = {}
    local own = ns.Store("own")[id]
    if own then
        for day, low in pairs(own.l) do
            byDay[day] = { day = day, low = low, high = own.h[day] or low, qty = own.a[day],
                med = own.m and own.m[day], medWeight = MedianWeight(own, day) }
        end
    end
    local peer = includePeer and ns.Store("peer")[id]
    if peer then
        local by = peer.by or "guild"
        for day, low in pairs(peer.l) do
            local high, qty = peer.h[day] or low, peer.a[day]
            local med, weight = peer.m and peer.m[day], MedianWeight(peer, day)
            local p = byDay[day]
            if not p then
                byDay[day] = { day = day, low = low, high = high, qty = qty, med = med, medWeight = weight, peer = by }
            else
                local changed = false
                if low < p.low then p.low, changed = low, true end
                if high > p.high then p.high, changed = high, true end
                if qty and (not p.qty or qty > p.qty) then p.qty, changed = qty, true end
                if med and med ~= p.med and (not p.med or weight > (p.medWeight or 0)) then
                    p.med, p.medWeight, changed = med, weight, true
                end
                if changed then p.guild = by end
            end
        end
    end
    local points = {}
    for day, point in pairs(byDay) do
        if not firstDay or day >= firstDay then points[#points + 1] = point end
    end
    table.sort(points, function(a, b) return a.day < b.day end)
    return points
end

-- `trendDays`: the trend is given per this many days (7 = per week, the default)
function ns.Stats(points, trendDays)
    local n = #points
    if n == 0 then return nil end
    trendDays = trendDays or 7
    local lows = {}
    local sum, lowest, highest = 0, math.huge, 0
    local qtySum, qtyN, peerDays, mixedDays = 0, 0, 0, 0
    for i, p in ipairs(points) do
        lows[i] = p.low
        sum = sum + p.low
        if p.low < lowest then lowest = p.low end
        if (p.high or p.low) > highest then highest = p.high or p.low end
        if p.qty then qtySum, qtyN = qtySum + p.qty, qtyN + 1 end
        if p.peer then peerDays = peerDays + 1 end
        if p.guild then mixedDays = mixedDays + 1 end
    end
    local mean = sum / n
    table.sort(lows)
    local median = (n % 2 == 1) and lows[(n + 1) / 2] or (lows[n / 2] + lows[n / 2 + 1]) / 2

    local var = 0
    for _, p in ipairs(points) do var = var + (p.low - mean) ^ 2 end
    local volatility = mean > 0 and math.sqrt(var / n) / mean or 0

    -- trend: least-squares slope of the daily low, as a share of the mean per week
    local trend
    if n >= 3 then
        local sx, sy, sxx, sxy = 0, 0, 0, 0
        for _, p in ipairs(points) do
            sx, sy = sx + p.day, sy + p.low
            sxx, sxy = sxx + p.day * p.day, sxy + p.day * p.low
        end
        local denom = n * sxx - sx * sx
        if denom ~= 0 and mean > 0 then trend = ((n * sxy - sx * sy) / denom) * trendDays / mean end
    end

    return {
        n = n, lowest = lowest, highest = highest, mean = mean, median = median,
        volatility = volatility, trend = trend, latest = points[n],
        avgQty = qtyN > 0 and qtySum / qtyN or nil, peerDays = peerDays, mixedDays = mixedDays,
        first = points[1].day, last = points[n].day,
    }
end

--------------------------------------------------
-- 9. MONEY TEXT
--------------------------------------------------
function ns.Money(copper)
    if type(copper) ~= "number" then return "|cff808080-|r" end
    copper = math.floor(copper + 0.5)
    local info = _G.C_CurrencyInfo
    if info and info.GetCoinTextureString then return info.GetCoinTextureString(copper) end
    if _G.GetCoinTextureString then return _G.GetCoinTextureString(copper) end
    return ns.ShortMoney(copper)
end

-- "12g 5s", "45s 20c", "8c": for axes and tight spots
function ns.ShortMoney(copper)
    if type(copper) ~= "number" then return "-" end
    copper = math.floor(copper + 0.5)
    local gold, silver, cop = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local G, S, C = "|cffffd100g|r", "|cffc7c7cfs|r", "|cffeda55fc|r"
    if gold >= 100 then return gold .. G end
    if gold > 0 then return gold .. G .. (silver > 0 and (" " .. silver .. S) or "") end
    if silver > 0 then return silver .. S .. (cop > 0 and (" " .. cop .. C) or "") end
    return cop .. C
end

function ns.Percent(x, signed)
    if type(x) ~= "number" then return "-" end
    local text = ("%.0f%%"):format(x * 100)
    if signed and x > 0 then text = "+" .. text end
    return text
end

--------------------------------------------------
-- 10. STARTUP, ALT-CLICK, SLASH COMMAND
--------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event)
    if event ~= "PLAYER_LOGIN" then return end
    ns.DB()
    -- Auctionator sets up its database during login; give it a moment, then copy its history in
    C_Timer.After(4, function()
        ns.RealmKey()
        ns.ImportAll()
        local v1 = API()
        if v1 and type(v1.RegisterForDBUpdate) == "function" then
            pcall(v1.RegisterForDBUpdate, CALLER, function() ns.Fire("auctionator") end)
        end
    end)
    ns.Fire("login")
end)

-- alt-click any item (bags, links, loot...) to open it here; not while the auction house is open,
-- where Auctionator uses alt-click itself
local function AuctionHouseOpen()
    local frame = _G.AuctionFrame or _G.AuctionHouseFrame
    return frame and frame.IsShown and frame:IsShown()
end
if type(_G.HandleModifiedItemClick) == "function" then
    hooksecurefunc("HandleModifiedItemClick", function(link)
        if not (ns.Cfg("altClick") and IsAltKeyDown() and not IsShiftKeyDown() and not IsControlKeyDown()) then return end
        if AuctionHouseOpen() or not ns.ItemIDFromLink(link) then return end
        if ns.OpenItem then ns.OpenItem(ns.ItemIDFromLink(link), link) end
    end)
end

SLASH_PRICETRAIL1 = "/pricetrail"
SLASH_PRICETRAIL2 = "/pt"
SlashCmdList.PRICETRAIL = function(msg)
    msg = Trim(msg or "")
    local command = msg:lower()
    if command == "" then
        if ns.Toggle then ns.Toggle() end
    elseif command == "sync" then
        if ns.Sync then ns.Sync.RequestBulk() end
    elseif command == "status" then
        if ns.Sync then ns.Sync.PrintStatus() end
    elseif command:match("^keep") then
        local days = tonumber(command:match("^keep%s+(%d+)$") or "")
        if days then
            ns.Print(("prices are now kept for %d days."):format(ns.SetKeepDays(days)))
        else
            ns.Print(("prices are kept for %d days. /pt keep <%d-%d> to change it."):format(
                ns.Cfg("keepDays"), ns.KEEP_MIN, ns.KEEP_MAX))
        end
    elseif command == "help" then
        ns.Print("/pt - open the window.  /pt <item name, ID or link> - open an item.")
        ns.Print("/pt sync - fetch the guild's prices since your last scan.  /pt status - who has PriceTrail.")
        ns.Print(("/pt keep <days> - how long prices are kept (%d-%d, now %d)."):format(ns.KEEP_MIN, ns.KEEP_MAX, ns.Cfg("keepDays")))
        ns.Print("Alt-click any item (auction house closed) to open it.")
    else
        if ns.Open then ns.Open(msg) end
    end
end
