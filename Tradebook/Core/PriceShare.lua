-- Core/PriceShare.lua
-- Sharing auction prices with other Tradebook users (Tradebook 2.0, docs/PLAN.md section 5, item 6),
-- over Core/Net.lua's channels. Off with the rest of auction prices until 2.0 (settings.prices), and
-- each way has its own setting (priceShareSend, priceShareReceive).
--
-- After a finished scan (never a stopped one): a claim on the channel ("<session>~CTL~PRICE~<house>~<scan
-- time>"), then a random 5-30 s wait. Hearing a claim for the same house with a newer scan (or the same
-- scan time from a player whose hash sorts lower) cancels yours: one player sends, the newest scan wins.
-- Then every item whose lowest price changed, whose quantity changed by QTY_CHANGE or more, or that went
-- out more than RESEND s ago, against the newer of what you last sent and what the channel last carried;
-- profession items first (materials, crafted items, recipe scrolls, the Trade Goods and Recipe classes).
--
-- A message (no reassembly; one lost message loses only its items):
--   <msgID>~P~<house>~<scan time>~<itemID>.<price>.<quantity>,<itemID>.<price>.<quantity>,...
-- numbers in base 36 (prices can pass 2^31: decoded by hand, never tonumber(s, 36)), at most 255
-- characters. Older copies of Tradebook don't take it in (it fits neither their share text nor control
-- messages).
--
-- Taking one in (PriceShare.Accept): only your ruleset's houses for your faction and Blackwater (the
-- channel is per faction anyway); scan times in the future or more than MAX_AGE old are dropped; your
-- own scan of the item, when as new or newer, wins; a newer shared price replaces an older one; a price
-- more than OUTLIER times off your own recent scan (or the shared one) is held until a second player
-- reports about the same (within 2x); at most SENDER_ITEMS per player per hour. Without a recent scan of
-- your own there is nothing to compare with: the newest shared price is taken.
-- Kept in TradebookDB.sharedPrices[house].items[itemID] = "<price>:<quantity>:<time>": only the latest,
-- no daily lows, dropped after MAX_AGE. Players are never kept, not even as hashes.
--
-- Catch-up (whispered): CATCH_AFTER s after joining the channel (once a session, or /tb prices catchup),
-- for each of your houses whose newest price is older than CATCH_FRESH, ask on the channel:
-- "PCATCH~<house>~<newest time>". A player with newer prices for it waits CatchWait (1-10.5 s; the
-- fresher their data, the sooner), takes the first part nobody has claimed ("PCLAIM~<asker>~<house>~
-- <part>[.<part>...]"; parts by item ID mod PARTS) and whispers it: every item newer than yours, their own scan or
-- what they heard, profession items first, Net.WHISPER_RATE a second. The first to claim also takes
-- the parts still unclaimed FALLBACK s later, so one player alone sends everything. Whispered prices
-- are taken in like channel ones (same checks), and only within CATCH_WINDOW s of asking for that
-- house. A player answers one catch-up at a time and the same player at most every ANSWER_AGAIN s.

local _, ns = ...
local L = ns.L
local Compat = ns.Compat

local PS = {}
ns.PriceShare = PS

local DAY = 86400
PS.MAX_LEN = 255
PS.MAX_AGE = 7 * DAY
PS.FUTURE = 300        -- s of clock difference allowed
PS.OUTLIER = 10
PS.QTY_CHANGE = 0.25
PS.RESEND = DAY
PS.CLAIM_MIN, PS.CLAIM_MAX = 5, 30
PS.SENDER_ITEMS = 30000 -- items per player per hour
PS.PARTS = 8
PS.CATCH_AFTER = 40     -- s after joining the channel before asking
PS.CATCH_FRESH = 1800   -- a house with a price this new needs no catch-up
PS.CATCH_WINDOW = 600   -- s after asking that whispered prices are taken in
PS.FALLBACK = 10        -- s after the first claim before it takes the parts left
PS.ANSWER_AGAIN = 600   -- s before answering the same player again

---------------------------------------------------------------------------
-- PURE: numbers, messages
---------------------------------------------------------------------------

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"

function PS.B36(n)
    n = math.floor(tonumber(n) or 0)
    if n <= 0 then return "0" end
    local out = {}
    while n > 0 do
        local d = n % 36
        out[#out + 1] = DIGITS:sub(d + 1, d + 1)
        n = (n - d) / 36
    end
    return string.reverse(table.concat(out))
end

function PS.FromB36(s)
    if type(s) ~= "string" or s == "" or #s > 11 or s:find("[^0-9a-z]") then return nil end
    local n = 0
    for i = 1, #s do n = n * 36 + (DIGITS:find(s:sub(i, i), 1, true) - 1) end
    return n
end

-- PURE. Messages for entries { {id, min, qty}, ... } (in that order) of one house's scan.
function PS.Pack(house, at, entries, newID)
    local msgs, items, len, head = {}, {}, 0, nil
    local function flush()
        if #items > 0 then msgs[#msgs + 1] = head .. table.concat(items, ",") end
        items, len, head = {}, 0, nil
    end
    for _, e in ipairs(entries) do
        local item = PS.B36(e[1]) .. "." .. PS.B36(e[2]) .. "." .. PS.B36(e[3])
        if not head then head = newID() .. "~P~" .. house .. "~" .. PS.B36(at) .. "~" end
        if #head + len + #item + (#items > 0 and 1 or 0) > PS.MAX_LEN then
            flush()
            head = newID() .. "~P~" .. house .. "~" .. PS.B36(at) .. "~"
        end
        len = len + #item + (#items > 0 and 1 or 0)
        items[#items + 1] = item
    end
    flush()
    return msgs
end

-- PURE. house, scan time, { {id, min, qty}, ... } of a message; nil if it isn't one.
function PS.Unpack(text)
    if type(text) ~= "string" or #text > PS.MAX_LEN then return nil end
    local house, at, body = text:match("^%w+~P~([%a]+:[%a]+)~([0-9a-z]+)~([0-9a-z%.,]+)$")
    if not house then return nil end
    local items = {}
    for id, min, qty in body:gmatch("([0-9a-z]+)%.([0-9a-z]+)%.([0-9a-z]+)") do
        id, min, qty = PS.FromB36(id), PS.FromB36(min), PS.FromB36(qty)
        if id and min and qty and id > 0 and min > 0 then items[#items + 1] = { id, min, qty } end
    end
    return house, PS.FromB36(at), items
end

---------------------------------------------------------------------------
-- PURE: what to send, what to take in
---------------------------------------------------------------------------

local function decode3(s) -- "<min>:<qty>:<time>"
    if type(s) ~= "string" then return nil end
    local min, qty, at = s:match("^(%d+):(%d+):(%d+)")
    if not min then return nil end
    return { min = tonumber(min), qty = tonumber(qty), at = tonumber(at) }
end
PS.Decode = decode3

local function encode3(min, qty, at) return ("%.0f:%.0f:%.0f"):format(min, qty, at) end
PS.Encode = encode3

-- PURE. What to send from your scan of a house. own: { [id] = { min, qty, at } } (decoded); sent and
-- shared: [id] = "<min>:<qty>:<time>" (what you sent last; what the channel carried last). Returns
-- { {id, min, qty}, ... }, profession items (isProfession(id)) first, each group by item ID.
function PS.Select(own, sent, shared, now, isProfession)
    local first, rest = {}, {}
    for id, e in pairs(own) do
        if e.min and e.min > 0 then
            local a, b = decode3(sent and sent[id]), decode3(shared and shared[id])
            local base = a
            if b and (not base or b.at > base.at) then base = b end
            local send = not base or base.min ~= e.min or now - base.at >= PS.RESEND
                or math.abs((e.qty or 0) - (base.qty or 0)) >= PS.QTY_CHANGE * math.max(1, base.qty or 0)
            if send then
                local list = isProfession(id) and first or rest
                list[#list + 1] = { id, e.min, e.qty or 0 }
            end
        end
    end
    local function byID(x, y) return x[1] < y[1] end
    table.sort(first, byID)
    table.sort(rest, byID)
    for _, e in ipairs(rest) do first[#first + 1] = e end
    return first
end

-- PURE. Take in one message's items. store: the house's shared record { items }; own: the house's own
-- record { items = { [id] = encoded own string } } or nil (Core/Auction.lua's format, decoded with
-- decodeOwn); held: { [id] = { [who] = min } } (outliers waiting for a second player). Returns the
-- number kept and the number held.
function PS.Accept(store, own, at, items, now, who, held, decodeOwn)
    if not at or at > now + PS.FUTURE or at < now - PS.MAX_AGE then return 0, 0 end
    store.items = store.items or {}
    local kept, waiting = 0, 0
    for _, it in ipairs(items) do
        local id, min, qty = it[1], it[2], it[3]
        local mine = own and own.items and decodeOwn(own.items[id])
        local old = decode3(store.items[id])
        if mine and mine.at and mine.at >= at then
            -- your own scan is as new or newer: it wins
        elseif old and old.at >= at then
            -- already have a newer (or this) one
        else
            -- (against your own recent scan only: an older shared price may itself be the odd one)
            local ref = mine and mine.min and mine.at and mine.at > now - PS.MAX_AGE and mine.min
            local odd = ref and ref > 0 and (min > ref * PS.OUTLIER or min * PS.OUTLIER < ref)
            if odd then
                held[id] = held[id] or {}
                held[id][who] = min
                local agree = 0
                for _, m in pairs(held[id]) do
                    if m <= min * 2 and m * 2 >= min then agree = agree + 1 end
                end
                if agree >= 2 then
                    held[id] = nil
                    odd = false
                else
                    waiting = waiting + 1
                end
            end
            if not odd then
                store.items[id] = encode3(min, qty, at)
                kept = kept + 1
            end
        end
    end
    return kept, waiting
end

-- PURE. Drop shared prices older than MAX_AGE. Returns how many.
function PS.Prune(store, now)
    local n = 0
    for id, s in pairs(store.items or {}) do
        local e = decode3(s)
        if not e or e.at < now - PS.MAX_AGE then
            store.items[id] = nil
            n = n + 1
        end
    end
    return n
end

-- PURE. The newest price time (within MAX_AGE) of a house: own items (encoded, decodeOwn) and shared.
function PS.Newest(own, shared, decodeOwn, now)
    local newest = 0
    local function look(e)
        if e and e.at and e.at > newest and e.at >= now - PS.MAX_AGE and e.at <= now + PS.FUTURE then
            newest = e.at
        end
    end
    for _, s in pairs(own or {}) do look(decodeOwn(s)) end
    for _, s in pairs(shared or {}) do look(decode3(s)) end
    return newest
end

-- PURE. What to whisper for a catch-up: every item of the given parts ({ [part] = true }, item ID mod
-- PARTS) newer than `since`, the newer of own and shared, within MAX_AGE. { {id, min, qty, at}, ... }:
-- profession items first, then newest scan first, then by ID (same-time items share messages).
function PS.CatchList(own, shared, since, parts, now, isProfession, decodeOwn)
    local pick = {}
    local function consider(id, e)
        if not (e and e.min and e.min > 0 and e.at and e.at > since and e.at >= now - PS.MAX_AGE
            and e.at <= now + PS.FUTURE and parts[id % PS.PARTS]) then return end
        if not pick[id] or e.at > pick[id][4] then pick[id] = { id, e.min, e.qty or 0, e.at } end
    end
    for id, s in pairs(own or {}) do consider(id, decodeOwn(s)) end
    for id, s in pairs(shared or {}) do consider(id, decode3(s)) end
    local list, prof = {}, {}
    for id, e in pairs(pick) do
        list[#list + 1] = e
        prof[id] = isProfession(id) and true or false
    end
    table.sort(list, function(a, b)
        if prof[a[1]] ~= prof[b[1]] then return prof[a[1]] end
        if a[4] ~= b[4] then return a[4] > b[4] end
        return a[1] < b[1]
    end)
    return list
end

-- PURE. Messages for entries { {id, min, qty, at}, ... } with their own scan times: each run of the
-- same time packed together (PS.Pack), in order.
function PS.PackRuns(house, entries, newID)
    local msgs, run = {}, {}
    local function flush()
        if #run > 0 then
            for _, m in ipairs(PS.Pack(house, run[1][4], run, newID)) do msgs[#msgs + 1] = m end
        end
        run = {}
    end
    for _, e in ipairs(entries) do
        if #run > 0 and run[1][4] ~= e[4] then flush() end
        run[#run + 1] = e
    end
    flush()
    return msgs
end

-- PURE. Seconds to wait before claiming a part: the fresher your newest price, the sooner. r: 0-1.
function PS.CatchWait(newest, now, r)
    return 1 + math.min(8, math.max(0, now - newest) / 3600) + (r or 0) * 1.5
end

-- PURE. The first part nobody claimed ({ [part] = true }), or nil.
function PS.NextPart(claimed)
    for p = 0, PS.PARTS - 1 do
        if not claimed[p] then return p end
    end
    return nil
end

-- PURE. Should a claim (house, scan time, from `who`) cancel yours (your scan time, your hash)?
function PS.Loses(mineAt, mineWho, theirAt, theirWho)
    if theirAt > mineAt then return true end
    return theirAt == mineAt and tostring(theirWho) < tostring(mineWho)
end

---------------------------------------------------------------------------
-- In game
---------------------------------------------------------------------------

local function on(key)
    local s = ns.db and ns.db.settings
    return s and s.prices == true and s[key] ~= false
end

local function now() return Compat.Call("GetServerTime") or time() end

local professionIDs
-- Materials and products of every recipe Tradebook has seen, and recipe scrolls; else by item class
-- (7 Trade Goods, 9 Recipe; GetItemInfoInstant needs no server query).
local function isProfession(id)
    if not professionIDs then
        professionIDs = {}
        for itemID in pairs(ns.RecipeItems or {}) do professionIDs[itemID] = true end
        for _, r in pairs(ns.db.recipes or {}) do
            if r.o then professionIDs[r.o] = true end
            for _, m in ipairs(ns.Recipes.Reagents(r)) do professionIDs[m.itemID] = true end
        end
    end
    if professionIDs[id] then return true end
    local _, _, _, _, _, classID = Compat.Call("C_Item.GetItemInfoInstant", id)
    return classID == 7 or classID == 9
end
PS.IsProfession = isProfession

local function myHash()
    local name = Compat.Call("UnitName", "player")
    return ns.Net.Hash(tostring(name))
end

local claims = {}   -- [house] = { at, who }: the newest claim heard
local pending = nil -- { house, at, timer }: your claim waiting to send
local held = {}     -- [house] = { [id] = { [who] = min } }
local perSender = {} -- [who] = { hour, n }
local stats = { sentItems = 0, sentMsgs = 0, cancelled = 0, heardItems = 0, keptItems = 0, heldItems = 0,
    asked = 0, caughtItems = 0, answered = 0, answeredParts = 0, answeredMsgs = 0 }
local asked = {}    -- [house] = GetTime() you asked to catch up
local requests = {} -- ["<asker>/<house>"] = { asker, sender, house, since, claimed, anyClaim }
local answeredAt = {} -- [asker] = GetTime() you last answered them
local catchAsked = false -- asked automatically this session

local function allowed(house)
    local playType = ns.char and ns.char.playType
    local faction = Compat.Call("UnitFactionGroup", "player")
    return house == ns.Auction.HouseKey(playType, faction) or house == ns.Auction.HouseKey(playType, "Blackwater")
end

local function sharedStore(house)
    ns.db.sharedPrices[house] = ns.db.sharedPrices[house] or { items = {} }
    return ns.db.sharedPrices[house]
end

local function send(house, at)
    local h = ns.db.prices[house]
    if not h then return end
    local own = {}
    for id, s in pairs(h.items or {}) do
        local e = ns.Auction.Decode(s)
        if e and e.at == at then own[id] = e end -- only what this scan saw
    end
    ns.db.pricesSent[house] = ns.db.pricesSent[house] or {}
    local sent = ns.db.pricesSent[house]
    local list = PS.Select(own, sent, sharedStore(house).items, now(), isProfession)
    if #list == 0 then return ns.Debug("prices: nothing new to share for", house) end
    local msgs = PS.Pack(house, at, list, ns.Net.NewMsgID)
    ns.Net.QueuePrices(msgs)
    for _, e in ipairs(list) do sent[e[1]] = encode3(e[2], e[3], at) end
    stats.sentItems, stats.sentMsgs = stats.sentItems + #list, stats.sentMsgs + #msgs
    ns.Debug("prices: sharing", #list, "items of", house, "in", #msgs, "messages")
end

-- After a finished scan (Core/Auction.lua).
function PS.AfterScan(house, at)
    if not (on("priceShareSend") and ns.Net.Ready() and house and at) then return end
    ns.Net.SendControl("PRICE", house .. "~" .. PS.B36(at))
    local mine = { house = house, at = at }
    pending = mine
    C_Timer.After(PS.CLAIM_MIN + math.random() * (PS.CLAIM_MAX - PS.CLAIM_MIN), function()
        if pending ~= mine then return end
        pending = nil
        local c = claims[house]
        if c and PS.Loses(at, myHash(), c.at, c.who) then
            stats.cancelled = stats.cancelled + 1
            return ns.Debug("prices: another player has a newer scan of", house, "- not sharing")
        end
        send(house, at)
    end)
end

---------------------------------------------------------------------------
-- Catch-up
---------------------------------------------------------------------------

local function houseNewest(house)
    local own = ns.db.prices[house]
    local shared = ns.db.sharedPrices[house]
    return PS.Newest(own and own.items, shared and shared.items, ns.Auction.Decode, now())
end

local function myHouses()
    local playType = ns.char and ns.char.playType
    local faction = Compat.Call("UnitFactionGroup", "player")
    local out = {}
    for _, side in ipairs({ faction, "Blackwater" }) do
        local key = side and ns.Auction.HouseKey(playType, side)
        if key then out[#out + 1] = key end
    end
    return out
end

-- Ask the players online for prices newer than yours (force: even for houses with fresh prices).
-- Returns how many houses were asked about.
function PS.AskCatchUp(force)
    if not (on("priceShareReceive") and ns.Net.Ready()) then return 0 end
    local n = 0
    for _, house in ipairs(myHouses()) do
        local newest = houseNewest(house)
        if force or now() - newest > PS.CATCH_FRESH then
            ns.Net.SendControl("PCATCH", house .. "~" .. PS.B36(newest))
            asked[house] = GetTime()
            n = n + 1
        end
    end
    stats.asked = stats.asked + n
    ns.Debug("prices: asked to catch up on", n, "houses")
    return n
end

local function partsMessages(r, parts)
    local own = ns.db.prices[r.house]
    local shared = ns.db.sharedPrices[r.house]
    local list = PS.CatchList(own and own.items, shared and shared.items, r.since, parts, now(), isProfession,
        ns.Auction.Decode)
    return PS.PackRuns(r.house, list, ns.Net.NewMsgID)
end

local function claim(r, parts)
    local set = {}
    for _, p in ipairs(parts) do
        set[p] = true
        r.claimed[p] = true
    end
    ns.Net.SendControl("PCLAIM", r.asker .. "~" .. r.house .. "~" .. table.concat(parts, "."))
    local msgs = partsMessages(r, set)
    stats.answeredParts = stats.answeredParts + #parts
    stats.answeredMsgs = stats.answeredMsgs + #msgs
    if #msgs == 0 then return true end
    return ns.Net.Whisper(r.sender, msgs, function(reason, sent)
        -- (the request stays until claimPart's clean-up, so the first claimer's fallback still runs)
        ns.Debug("prices: catch-up for", r.house, reason, "after", sent, "messages")
    end)
end

local function claimPart(key)
    local r = requests[key]
    if not r or r.started then return end
    local part = PS.NextPart(r.claimed)
    if not part or ns.Net.WhisperBusy(r.sender) then
        requests[key] = nil
        return
    end
    r.started = true
    local first = not r.anyClaim
    if not claim(r, { part }) then
        requests[key] = nil
        return
    end
    if not answeredAt[r.asker] or GetTime() - answeredAt[r.asker] >= PS.ANSWER_AGAIN then
        stats.answered = stats.answered + 1
    end
    answeredAt[r.asker] = GetTime()
    ns.Debug("prices: catching a player up on", r.house, "part", part)
    if first then
        -- Nobody claimed before you: after FALLBACK s, take whatever nobody else did.
        C_Timer.After(PS.FALLBACK, function()
            if requests[key] ~= r then return end
            local left = {}
            for p = 0, PS.PARTS - 1 do
                if not r.claimed[p] then left[#left + 1] = p end
            end
            if #left > 0 then claim(r, left) end
        end)
    end
    C_Timer.After(300, function() if requests[key] == r then requests[key] = nil end end)
end

function PS.OnControl(what, arg, who, sender)
    arg = tostring(arg)
    if what == "PRICE" then
        local house, at = arg:match("^([%a]+:[%a]+)~([0-9a-z]+)$")
        at = at and PS.FromB36(at)
        if not (house and at) then return end
        local c = claims[house]
        if not c or PS.Loses(c.at, c.who, at, who) then claims[house] = { at = at, who = who } end
    elseif what == "PCATCH" then
        local house, since = arg:match("^([%a]+:[%a]+)~([0-9a-z]+)$")
        since = since and PS.FromB36(since)
        if not (house and since and type(sender) == "string" and sender ~= "") then return end
        if not on("priceShareSend") or ns.Net.WhisperBusy(sender) then return end
        if answeredAt[who] and GetTime() - answeredAt[who] < PS.ANSWER_AGAIN then return end
        local key = who .. "/" .. house
        if requests[key] then return end
        local newest = houseNewest(house)
        if newest <= since then return end
        requests[key] = { asker = who, sender = sender, house = house, since = since, claimed = {} }
        C_Timer.After(PS.CatchWait(newest, now(), math.random()), function() claimPart(key) end)
    elseif what == "PCLAIM" then
        local asker, house, parts = arg:match("^(%x+)~([%a]+:[%a]+)~([%d%.]+)$")
        local r = asker and requests[asker .. "/" .. house]
        if r then
            for p in parts:gmatch("%d+") do r.claimed[tonumber(p)] = true end
            r.anyClaim = true
        end
    end
end

local function take(text, who, whispered)
    if not on("priceShareReceive") then return end
    local house, at, items = PS.Unpack(text)
    if not house or not allowed(house) then return end
    if whispered and not (asked[house] and GetTime() - asked[house] < PS.CATCH_WINDOW) then return end
    local hour = math.floor(GetTime() / 3600)
    local s = perSender[who]
    if not s or s.hour ~= hour then
        s = { hour = hour, n = 0 }
        perSender[who] = s
    end
    s.n = s.n + #items
    if s.n > PS.SENDER_ITEMS then return end
    held[house] = held[house] or {}
    local kept, waiting = PS.Accept(sharedStore(house), ns.db.prices[house], at, items, now(), who, held[house],
        ns.Auction.Decode)
    stats.heardItems = stats.heardItems + #items
    stats.keptItems = stats.keptItems + kept
    stats.heldItems = stats.heldItems + waiting
    if whispered then stats.caughtItems = stats.caughtItems + kept end
    if kept > 0 then
        if ns.Prices.OwnScanned then ns.Prices.OwnScanned() end
        ns.Throttle("prices:shared", 5, function() ns.Fire("PRICES_UPDATED", house) end)
    end
end

function PS.OnMessage(text, who) take(text, who, false) end
function PS.OnWhisper(text, who) take(text, who, true) end

-- { min, qty, at } shared for an item at a house, or nil.
function PS.Get(itemID, key)
    local h = key and ns.db and ns.db.sharedPrices[key]
    return h and h.items and decode3(h.items[itemID]) or nil
end

function PS.StatusLines()
    local lines = {}
    lines[#lines + 1] = (L.SHARE_STATUS):format(on("priceShareSend") and L.ON or L.OFF, on("priceShareReceive") and L.ON or L.OFF,
        stats.sentItems, stats.sentMsgs, ns.Net.PricesWaiting(), stats.keptItems, stats.heardItems, stats.heldItems)
    for key, h in pairs(ns.db.sharedPrices) do
        lines[#lines + 1] = (L.SHARE_HOUSE):format(key, ns.util.Count(h.items or {}))
    end
    lines[#lines + 1] = (L.SHARE_CATCH):format(stats.asked, stats.caughtItems, stats.answered, stats.answeredParts,
        stats.answeredMsgs)
    return lines
end

-- /tb prices sim [players]: feed made-up shares from `players` senders (your latest scan of the house
-- you're at, prices moved a little, every 20th one 20x off, the last sender's scan from the future) into a
-- scratch store, your scan as the reference (as if a day old, so the shares are newer): what the checks
-- keep, hold and drop. Nothing is saved.
function PS.Simulate(n)
    n = math.max(1, math.min(50, tonumber(n) or 5))
    local key = ns.Auction.CurrentKey()
    local own = key and ns.db.prices[key]
    if not (own and own.items and next(own.items)) then return ns.Print(L.SHARE_SIM_NOSCAN) end
    local store, heldSim, t = { items = {} }, {}, now()
    local kept, waiting, offered, dropped = 0, 0, 0, 0
    local function asDayOld(s)
        local e = ns.Auction.Decode(s)
        if e then e.at = t - DAY end
        return e
    end
    for k = 1, n do
        local at = t - math.random(60, 3 * 3600)
        if k == n and n > 1 then at = t + 3600 end -- from the future
        local items, i = {}, 0
        for id, s in pairs(own.items) do
            local e = ns.Auction.Decode(s)
            i = i + 1
            if e and e.min and i <= 500 then
                local f = (i % 20 == 0) and 20 or (0.9 + math.random() * 0.2)
                items[#items + 1] = { id, math.max(1, math.floor(e.min * f)), e.qty or 1 }
            end
        end
        offered = offered + #items
        local a, b = PS.Accept(store, own, at, items, t, "sim" .. k, heldSim, asDayOld)
        if a == 0 and b == 0 then dropped = dropped + #items end
        kept, waiting = kept + a, waiting + b
    end
    ns.Print((L.SHARE_SIM):format(n, offered, kept, waiting, dropped, ns.util.Count(store.items)))
end

-- /tb prices catchup: ask now, even for houses with fresh prices.
function PS.CatchUpCommand()
    if not ns.Net.Ready() then return ns.Print(L.SHARE_CATCH_NOTREADY) end
    ns.Print((L.SHARE_CATCH_ASKED):format(PS.AskCatchUp(true)))
end

function PS.Start()
    local t = now()
    for _, h in pairs(ns.db.sharedPrices) do PS.Prune(h, t) end
    -- Catch up once a session, CATCH_AFTER s after the channel is joined (checked every 15 s, 5 min at most).
    local tries, joinedAt = 0, nil
    local ticker
    ticker = C_Timer.NewTicker(15, function()
        tries = tries + 1
        if catchAsked or tries > 20 then return ticker:Cancel() end
        if not ns.Net.Ready() then return end
        joinedAt = joinedAt or GetTime()
        if GetTime() - joinedAt < PS.CATCH_AFTER then return end
        catchAsked = true
        ticker:Cancel()
        PS.AskCatchUp(false)
    end)
end
