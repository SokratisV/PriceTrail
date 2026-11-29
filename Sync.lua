local _, ns = ...

--------------------------------------------------
-- SYNC WITH OTHER PRICETRAIL USERS
-- Addon messages on the guild channel (and the party/raid for single items). Only your own prices
-- (Auctionator's history and your full scans) are ever sent; prices received are kept apart from
-- yours, under "peer", and are never written into Auctionator. Every number received is range-checked.
--
-- Messages (fields split by "^", numbers in base 36; realm = "Realm-Faction", only same-realm data is used):
--   H^1^realm^latest^count     hello, on the guild channel at login and after a full scan
--   h^1^realm^latest^count     the reply to a hello, whispered
--   Q^realm^item^since         "who has prices for this item newer than `since`?" (guild / group)
--   D^realm^item^day=l,h,a,m;  the answer, on the same channel; one answer is enough, so other users
--                              who see it before their own goes out drop theirs
--   R^realm^since              "send me everything newer than `since`" (guild)
--   C^realm^requester^count    a user claims the request; the others stand down
--   B^day^item=l,h,a,m;...     the claimed data, whispered to the requester
--   E^count                    end of the data
--   X                          the requester already has a source: stop sending
-- l = lowest price, h = highest daily low (left out when equal), a = quantity, m = full-scan median.
--
-- The send queue keeps to the per-prefix limit (a burst of 10, then about one message a second),
-- answers come before bulk data, and nothing is sent in combat.
--------------------------------------------------
local PREFIX = "PriceTrail"
local PROTOCOL = "1"
local MAX_LEN = 250
local BULK_DAYS = 7          -- a bulk request covers at most the last week
local QUERY_COOLDOWN = 600   -- ask about one item at most every 10 minutes

ns.Sync = {}
local S = ns.Sync

--------------------------------------------------
-- 1. ENCODING
--------------------------------------------------
local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"

local function Enc(n)
    if type(n) ~= "number" then return "" end
    n = math.floor(n)
    if n <= 0 then return "0" end
    local out = {}
    while n > 0 do
        local r = n % 36
        out[#out + 1] = DIGITS:sub(r + 1, r + 1)
        n = math.floor(n / 36)
    end
    return string.reverse(table.concat(out))
end

-- by hand: Lua 5.1's tonumber(text, 36) goes through C's strtoul, which stops at 2^32 - 1 on
-- Windows (about 429k gold)
local VALUE = {}
for i = 1, #DIGITS do VALUE[DIGITS:byte(i)] = i - 1 end

local function Dec(text)
    if type(text) ~= "string" or text == "" or #text > 9 then return nil end
    local n = 0
    for i = 1, #text do
        local v = VALUE[text:byte(i)]
        if not v then return nil end
        n = n * 36 + v
    end
    return n
end

local function Split(text, sep)
    local out = {}
    local start = 1
    while true do
        local at = text:find(sep, start, true)
        if not at then
            out[#out + 1] = text:sub(start)
            return out
        end
        out[#out + 1] = text:sub(start, at - 1)
        start = at + 1
    end
end

local function Values(entry, day)
    local low = entry.l[day]
    local high = entry.h[day]
    local text = Enc(low) .. "," .. ((high and high ~= low) and Enc(high) or "") .. ","
        .. Enc(entry.a[day]) .. "," .. Enc(entry.m and entry.m[day])
    return (text:gsub(",+$", ""))
end

local function ParseValues(text)
    local parts = Split(text, ",")
    return Dec(parts[1]), Dec(parts[2]), Dec(parts[3]), Dec(parts[4])
end

-- header + as many ";"-joined items as fit, repeated until all items are out
local function Pack(header, items)
    local messages, current = {}, nil
    for _, item in ipairs(items) do
        if current and #current + 1 + #item > MAX_LEN then
            messages[#messages + 1] = current
            current = nil
        end
        current = current and (current .. ";" .. item) or (header .. item)
    end
    if current then messages[#messages + 1] = current end
    return messages
end

S.Enc, S.Dec, S.Pack, S.Split = Enc, Dec, Pack, Split   -- for the tests

--------------------------------------------------
-- 2. SENDING
--------------------------------------------------
local urgent, bulk = {}, {}
local tokens, lastRefill, blockedUntil = 10, 0, 0
local pump = CreateFrame("Frame")

local function Sent(result)
    if result == nil or result == true or result == 0 then return true end
    local enum = _G.Enum and _G.Enum.SendAddonMessageResult
    return enum ~= nil and result == enum.Success
end

local function RawSend(text, channel, target)
    local api = _G.C_ChatInfo
    local fn = api and api.SendAddonMessage or _G.SendAddonMessage
    if not fn then return true end
    local ok, result = pcall(fn, PREFIX, text, channel, target)
    return ok and Sent(result)
end

local function Pump()
    local now = GetTime()
    tokens = math.min(10, tokens + (now - lastRefill))
    lastRefill = now
    if now < blockedUntil or InCombatLockdown() then return end
    while tokens >= 1 do
        local queue = (#urgent > 0) and urgent or bulk
        local message = queue[1]
        if not message then break end
        if message.cancelled then
            table.remove(queue, 1)
        elseif RawSend(message.text, message.channel, message.target) then
            table.remove(queue, 1)
            tokens = tokens - 1
            if message.onSent then pcall(message.onSent) end
        else
            -- throttled or refused: wait, and give up on a message after a few tries
            message.tries = (message.tries or 0) + 1
            if message.tries >= 4 then table.remove(queue, 1) end
            blockedUntil = now + 3
            break
        end
    end
    if #urgent == 0 and #bulk == 0 then pump:SetScript("OnUpdate", nil) end
end

local function Send(text, channel, target, isBulk, onSent)
    local message = { text = text, channel = channel, target = target, onSent = onSent }
    table.insert(isBulk and bulk or urgent, message)
    if not pump:GetScript("OnUpdate") then
        lastRefill = math.max(lastRefill, GetTime() - 10)
        pump:SetScript("OnUpdate", Pump)
    end
    return message
end

function S.QueueSizes() return #urgent, #bulk end

--------------------------------------------------
-- 3. WHO I AM, WHO ELSE IS OUT THERE
--------------------------------------------------
local peers = {}   -- [full name] = { latest = day, count = n, seen = time() }

local function MyName() return _G.UnitName and _G.UnitName("player") end

local function IsMe(sender)
    local short = _G.Ambiguate and _G.Ambiguate(sender, "none") or sender:match("^[^-]+")
    return short == MyName() or sender == MyName()
end

local function InGuild() return _G.IsInGuild and _G.IsInGuild() end

local function GroupChannel()
    if _G.IsInRaid and _G.IsInRaid() then return "RAID" end
    if _G.IsInGroup and _G.IsInGroup() then return "PARTY" end
    return nil
end

-- how many items I have and my newest day
local function Summary()
    local count, latest = 0, nil
    for _, entry in pairs(ns.Store("own")) do
        count = count + 1
        local day = ns.LatestDay(entry)
        if day and (not latest or day > latest) then latest = day end
    end
    return count, latest
end
S.Summary = Summary

local helloSent = 0
function S.Hello()
    if not InGuild() or ns.RealmKey() == "?" then return end
    local count, latest = Summary()
    helloSent = time()
    Send(table.concat({ "H", PROTOCOL, ns.RealmKey(), Enc(latest or 0), Enc(count) }, "^"), "GUILD")
end

function S.Peers() return peers end

function S.PrintStatus()
    local count, latest = Summary()
    ns.Print(("you: %d items, newest %s."):format(count, latest and ns.DayText(latest) or "none"))
    local any = false
    for name, peer in pairs(peers) do
        any = true
        ns.Print(("  %s: %d items, newest %s (seen %d min ago)"):format(name, peer.count or 0,
            peer.latest and peer.latest > 0 and ns.DayText(peer.latest) or "none", math.floor((time() - peer.seen) / 60)))
    end
    if not any then ns.Print("no other PriceTrail user seen yet this session.") end
    local u, b = S.QueueSizes()
    if u + b > 0 then ns.Print(("%d messages waiting to be sent."):format(u + b)) end
end

--------------------------------------------------
-- 4. ONE ITEM: ASK AND ANSWER
--------------------------------------------------
local asked = {}         -- [item id] = time asked
local answering = {}     -- [item id] = { timer, latest }

local function ItemSince(id)
    local latest
    for _, kind in ipairs({ "own", "peer" }) do
        local day = ns.LatestDay(ns.Store(kind)[id])
        if day and (not latest or day > latest) then latest = day end
    end
    return latest or (ns.Today() - 30)
end

function S.Query(id)
    if not (ns.Cfg("accept") and type(id) == "number") then return false end
    if asked[id] and time() - asked[id] < QUERY_COOLDOWN then return false end
    if ns.RealmKey() == "?" then return false end
    local text = table.concat({ "Q", ns.RealmKey(), Enc(id), Enc(ItemSince(id)) }, "^")
    local sent = false
    if InGuild() then Send(text, "GUILD"); sent = true end
    local group = GroupChannel()
    if group then Send(text, group); sent = true end
    if sent then asked[id] = time() end
    return sent
end

local function Answer(id, since, channel)
    local entry = ns.Store("own")[id]
    if not entry then return end
    local items = {}
    local days = {}
    for day in pairs(entry.l) do
        if day > since then days[#days + 1] = day end
    end
    table.sort(days, function(a, b) return a > b end)
    for _, day in ipairs(days) do items[#items + 1] = Enc(day) .. "=" .. Values(entry, day) end
    if #items == 0 then return end
    for _, text in ipairs(Pack(table.concat({ "D", ns.RealmKey(), Enc(id) }, "^") .. "^", items)) do
        Send(text, channel)
    end
end

local function OnQuery(fields, channel)
    if not ns.Cfg("share") then return end
    local id, since = Dec(fields[3]), Dec(fields[4])
    if not (id and since) then return end
    local latest = ns.LatestDay(ns.Store("own")[id])
    if not latest or latest <= since or answering[id] then return end
    -- wait a moment: whoever answers first, the rest stand down
    local pending = { latest = latest }
    answering[id] = pending
    pending.timer = C_Timer.NewTimer(0.3 + math.random() * 2, function()
        answering[id] = nil
        if not pending.cancelled then Answer(id, since, channel) end
    end)
end

local function MergeDays(id, list, sender)
    local store = ns.Store("peer")
    local changed, newest = false, nil
    for _, item in ipairs(Split(list, ";")) do
        local dayText, values = item:match("^(%w+)=([%w,]+)$")
        local day = Dec(dayText)
        if day and values then
            local low, high, qty, med = ParseValues(values)
            if ns.Record(store, id, day, low, high, qty, med) then changed = true end
            if not newest or day > newest then newest = day end
        end
    end
    if changed then
        store[id].by, store[id].t = sender, time()
    end
    return changed, newest
end

local function OnData(fields, sender)
    local id = Dec(fields[3])
    if not (id and fields[4]) then return end
    local changed, newest = false, nil
    if ns.Cfg("accept") then changed, newest = MergeDays(id, fields[4], sender) end
    if not newest then
        for dayText in fields[4]:gmatch("(%w+)=") do
            local day = Dec(dayText)
            if day and (not newest or day > newest) then newest = day end
        end
    end
    -- someone answered: drop my own answer if it adds nothing newer
    local pending = answering[id]
    if pending and newest and newest >= pending.latest then
        pending.cancelled = true
        if pending.timer then pending.timer:Cancel() end
        answering[id] = nil
    end
    if changed then ns.Fire("peer", id) end
end

--------------------------------------------------
-- 5. BULK: ASK FOR EVERYTHING NEWER, ONE USER ANSWERS
--------------------------------------------------
local request    -- my open request: { since, source, expected, received, items, timer, last }
local stream     -- what I am sending: { target, messages = {...queued}, total }
local claimTimer -- my pending claim: { requester, timer }

local function EndRequest(message)
    if not request then return end
    if request.timer then request.timer:Cancel() end
    if message then ns.Print(message) end
    request = nil
    ns.Fire("sync")
end

local function WatchRequest()
    if request and request.timer then request.timer:Cancel() end
    if not request then return end
    request.timer = C_Timer.NewTimer(request.source and 120 or 12, function()
        if not request then return end
        if request.source then
            EndRequest(("%s stopped sending (%d of about %d days received)."):format(
                request.source, request.received, request.expected or 0))
        else
            EndRequest("no guildmate with newer prices answered.")
        end
    end)
end

function S.RequestBulk()
    if not InGuild() then ns.Print("you need to be in a guild to sync.") return end
    if not ns.Cfg("accept") then ns.Print("taking in guild prices is switched off.") return end
    if request then ns.Print("a sync is already running.") return end
    local _, latest = Summary()
    local since = math.max((latest or 0) - 1, ns.Today() - BULK_DAYS)
    request = { since = since, received = 0, items = 0 }
    Send(table.concat({ "R", ns.RealmKey(), Enc(since) }, "^"), "GUILD")
    ns.Print(("asking the guild for prices since %s..."):format(ns.DayText(since)))
    WatchRequest()
    ns.Fire("sync")
end

function S.Status()
    if request then
        if request.source then
            return ("receiving from %s: %d/%d"):format(request.source, request.received, request.expected or 0)
        end
        return "waiting for an answer..."
    end
    if stream then
        local left = 0
        for _, message in ipairs(stream.messages) do
            if not message.cancelled and not message.done then left = left + 1 end
        end
        return ("sending to %s: %d left"):format(stream.short, left)
    end
    local n = 0
    for _ in pairs(peers) do n = n + 1 end
    return n == 1 and "1 other user seen" or (n .. " other users seen")
end

local function StopStream(reason)
    if not stream then return end
    for _, message in ipairs(stream.messages) do message.cancelled = true end
    stream = nil
    if reason then ns.Print(reason) end
    ns.Fire("sync")
end

-- everything newer than `since`, newest day first, grouped by day
local function BuildBulk(since)
    local byDay = {}
    for id, entry in pairs(ns.Store("own")) do
        for day in pairs(entry.l) do
            if day > since then
                byDay[day] = byDay[day] or {}
                table.insert(byDay[day], Enc(id) .. "=" .. Values(entry, day))
            end
        end
    end
    local days = {}
    for day in pairs(byDay) do days[#days + 1] = day end
    table.sort(days, function(a, b) return a > b end)
    local messages, entries = {}, 0
    for _, day in ipairs(days) do
        entries = entries + #byDay[day]
        for _, text in ipairs(Pack("B^" .. Enc(day) .. "^", byDay[day])) do messages[#messages + 1] = text end
    end
    return messages, entries
end

local function StartStream(target, since)
    local texts, entries = BuildBulk(since)
    if #texts == 0 then return end
    stream = { target = target, short = _G.Ambiguate and _G.Ambiguate(target, "none") or target, messages = {} }
    Send(table.concat({ "C", ns.RealmKey(), target, Enc(entries) }, "^"), "GUILD")
    for _, text in ipairs(texts) do
        local message
        message = Send(text, "WHISPER", target, true, function() message.done = true end)
        table.insert(stream.messages, message)
    end
    table.insert(stream.messages, Send("E^" .. Enc(entries), "WHISPER", target, true, function()
        ns.Print(("sent %d prices to %s."):format(entries, stream and stream.short or target))
        stream = nil
        ns.Fire("sync")
    end))
    ns.Print(("sending %d prices to %s (%d messages, about %d min)."):format(
        entries, stream.short, #texts, math.ceil(#texts / 60)))
    ns.Fire("sync")
end

local function OnRequest(fields, sender)
    if not ns.Cfg("share") or stream or claimTimer then return end
    local since = Dec(fields[3])
    if not since then return end
    local _, latest = Summary()
    if not latest or latest <= since then return end
    local claim = { requester = sender }
    claim.timer = C_Timer.NewTimer(0.5 + math.random() * 3, function()
        claimTimer = nil
        if not claim.cancelled then StartStream(sender, math.max(since, ns.Today() - BULK_DAYS)) end
    end)
    claimTimer = claim
end

local function OnClaim(fields, sender)
    local requester, expected = fields[3], Dec(fields[4])
    if not requester then return end
    -- someone else took it: stand down
    if claimTimer and claimTimer.requester == requester then
        claimTimer.cancelled = true
        claimTimer.timer:Cancel()
        claimTimer = nil
    end
    -- for me?
    if request and IsMe(requester) then
        if not request.source then
            request.source, request.expected = sender, expected
            ns.Print(("%s is sending about %d prices."):format(sender, expected or 0))
            WatchRequest()
            ns.Fire("sync")
        elseif request.source ~= sender then
            Send("X", "WHISPER", sender)
        end
    end
end

local function OnBulk(fields, sender)
    if not (request and request.source == sender) then return end
    local day = Dec(fields[2])
    if not (day and fields[3]) then return end
    local store = ns.Store("peer")
    for _, item in ipairs(Split(fields[3], ";")) do
        local idText, values = item:match("^(%w+)=([%w,]+)$")
        local id = Dec(idText)
        if id and values then
            local low, high, qty, med = ParseValues(values)
            if ns.Record(store, id, day, low, high, qty, med) then
                store[id].by, store[id].t = sender, time()
                request.items = request.items + 1
            end
            request.received = request.received + 1
        end
    end
    WatchRequest()
    ns.Fire("sync")
end

local function OnEnd(_, sender)
    if not (request and request.source == sender) then return end
    local source, received, items = request.source, request.received, request.items
    EndRequest(("sync done: %d prices from %s, %d of them new to you."):format(received, source, items))
    ns.Fire("data")
end

--------------------------------------------------
-- 6. RECEIVING
--------------------------------------------------
local GROUP = { GUILD = true, PARTY = true, RAID = true, INSTANCE_CHAT = true }

local function Secret(value)
    return _G.issecretvalue and _G.issecretvalue(value)
end

function S.OnMessage(text, channel, sender)
    if Secret(text) or Secret(sender) or type(text) ~= "string" or type(sender) ~= "string" then return end
    if #text > 255 or IsMe(sender) then return end
    local fields = Split(text, "^")
    local kind = fields[1]
    local whisper = channel == "WHISPER"

    if kind == "B" and whisper then return OnBulk(fields, sender) end
    if kind == "E" and whisper then return OnEnd(fields, sender) end
    if kind == "X" and whisper then
        if stream and stream.target == sender then StopStream() end
        return
    end
    if kind == "H" or kind == "h" then
        if fields[2] ~= PROTOCOL or fields[3] ~= ns.RealmKey() then return end
        peers[sender] = { latest = Dec(fields[4]), count = Dec(fields[5]), seen = time() }
        -- say hello back, a little later so a whole guild does not answer at once
        if kind == "H" and channel == "GUILD" then
            C_Timer.After(1 + math.random() * 7, function()
                local count, latest = Summary()
                Send(table.concat({ "h", PROTOCOL, ns.RealmKey(), Enc(latest or 0), Enc(count) }, "^"), "WHISPER", sender)
            end)
        end
        ns.Fire("sync")
        return
    end
    if whisper or not GROUP[channel] then return end
    if fields[2] ~= ns.RealmKey() then return end
    if kind == "Q" then return OnQuery(fields, channel) end
    if kind == "D" then return OnData(fields, sender) end
    if channel ~= "GUILD" then return end
    if kind == "R" then return OnRequest(fields, sender) end
    if kind == "C" then return OnClaim(fields, sender) end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("CHAT_MSG_ADDON")
events:RegisterEvent("CHAT_MSG_SYSTEM")
events:SetScript("OnEvent", function(_, event, a, b, c, d)
    if event == "CHAT_MSG_ADDON" then
        if a == PREFIX then
            local ok, err = pcall(S.OnMessage, b, c, d)
            if not ok and _G.geterrorhandler then _G.geterrorhandler()(err) end
        end
    elseif event == "CHAT_MSG_SYSTEM" then
        -- the requester went offline mid-stream
        if stream and _G.ERR_CHAT_PLAYER_NOT_FOUND_S and type(a) == "string" and not Secret(a)
            and (a == _G.ERR_CHAT_PLAYER_NOT_FOUND_S:format(stream.short) or a == _G.ERR_CHAT_PLAYER_NOT_FOUND_S:format(stream.target)) then
            StopStream(stream.short .. " went offline; stopped sending.")
        end
    elseif event == "PLAYER_LOGIN" then
        local api = _G.C_ChatInfo
        if api and api.RegisterAddonMessagePrefix then
            pcall(api.RegisterAddonMessagePrefix, PREFIX)
        elseif _G.RegisterAddonMessagePrefix then
            pcall(_G.RegisterAddonMessagePrefix, PREFIX)
        end
        C_Timer.After(20, S.Hello)
    end
end)

-- after a full scan, tell the guild there is something new
ns.On("scan", function()
    if time() - helloSent > 60 then C_Timer.After(5, S.Hello) end
end)
