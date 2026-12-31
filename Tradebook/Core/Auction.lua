-- Core/Auction.lua
-- Auction house prices (Tradebook 2.0, docs/PLAN.md section 5, items 1-3): which house you are at,
-- the browse scan, and the price store. On unless settings.prices is off (/tb prices off).
--
-- Houses. Each ruleset has three: Alliance, Horde and Blackwater (the neutral houses in Booty Bay,
-- Gadgetzan and Everlook). A house is kept as "<playType>:<side>" (playType as in Core/Characters.lua,
-- side "Alliance" | "Horde" | "Blackwater"). HOUSES maps it to the Blizzard API's house id where it
-- has been confirmed in game (docs/research/ah_ingame.md); other rulesets work the same, without an id.
-- Which side: there is no API for it. The deposit tells: for a commodity it is a share of the item's
-- sell price, 5% at the faction houses and 25% at Blackwater (measured 2026-12-08, 20 Linen Cloth:
-- 13 vs 65 copper for 12 h). The item's data must be loaded first, so it is asked for and tried again
-- a few times. If that gives nothing: the auctioneer (NPC id) as seen before, then the subzone.
--
-- The browse scan: an empty-text browse query, then RequestMoreBrowseResults each time the AH's
-- message throttle is ready, until HasFullBrowseResults (measured: ~45 s, ~67 pages, ~33k results for
-- ~7,250 items, no cooldown). The results (one per item key: lowest buyout per unit, total quantity)
-- are read in batches across frames. Your own search during the scan replaces its results, so it
-- stops the scan and nothing is saved. A scan that stalls or is cut short by closing the AH keeps what
-- it read (each result is complete for its item).
--
-- The price store (TradebookDB.prices[house]): per item one string,
--   "<min>:<qty>:<time>|<day>:<min>,<day>:<min>..."
-- the latest lowest buyout per unit (copper), total quantity and scan time, then the lowest price of
-- each of the last HISTORY_DAYS days (day = server time / 86400). Prices can pass 2^31 copper: they
-- are written with %.0f, never %d. Items not seen for PRUNE_DAYS days are dropped at login.
-- In game, "price" means the lowest buyout: the browse scan has no other listings. The server's
-- market price (cheapest 15% of the quantity) comes from Blizzard's full data, on the website.

local _, ns = ...
local L = ns.L
local Compat = ns.Compat

local Auction = {}
ns.Auction = Auction

Auction.HOUSES = { -- confirmed in game (docs/research/ah_ingame.md)
    ["normal:Alliance"] = 111, ["normal:Horde"] = 114, ["normal:Blackwater"] = 117,
    ["pvp:Alliance"] = 110, ["pvp:Blackwater"] = 116, -- PvP Horde (113 by the pattern) not seen yet
    ["rp:Alliance"] = 119, ["rp:Horde"] = 120, ["rp:Blackwater"] = 121,
    ["rppvp:Alliance"] = 123, ["rppvp:Blackwater"] = 125, -- RP-PvP Horde (124) not seen yet
}
-- Auctioneers seen with the dev probe (2026-12-07/08): the side when the deposit check gives nothing.
Auction.NPCS = {
    [8674] = "faction", [8722] = "faction", [15659] = "faction", [15682] = "faction", -- TB, TB, SW, UC
    [15681] = "Blackwater", -- Booty Bay
}
Auction.BLACKWATER_ZONES = { ["Booty Bay"] = true, ["Gadgetzan"] = true, ["Everlook"] = true } -- enUS only
-- Blackwater auctioneers for directions (item 8), confirmed in game only (docs/research/ah_ingame.md):
-- map = UiMapID, x/y = 0-100 map coordinates, continent = 0 Eastern Kingdoms, 1 Kalimdor. Other
-- Blackwater auctioneers (Gadgetzan's Beardo, confirmed 2026-12-09) come from the recorded and
-- shipped lists (Auction.BlackwaterSpots).
Auction.BLACKWATER_SPOTS = {
    { npc = 15681, name = "Auctioneer O'reely", town = "Booty Bay", zone = "Stranglethorn Vale", map = 1434,
        x = 26.6, y = 76.4, continent = 0 },
}
-- How to get there from another continent: ["<from continent>>town"] = locale key.
Auction.ROUTES = { ["1>Booty Bay"] = "BW_ROUTE_RATCHET" }
-- A recipe's materials show "cheaper at Blackwater" when they'd cost this much less there.
Auction.BW_SAVE_MIN = 5000      -- copper (50s)
Auction.BW_SAVE_SHARE = 0.10    -- and this share of the materials' cost
Auction.DEPOSIT_ITEM = 2589 -- Linen Cloth
Auction.DEPOSIT_QTY = 20
Auction.HISTORY_DAYS = 7
Auction.PRUNE_DAYS = 14
Auction.BATCH = 2000 -- results read per frame
Auction.STALL = 30   -- s without a page before the scan stops
local DAY = 86400

---------------------------------------------------------------------------
-- PURE
---------------------------------------------------------------------------

function Auction.HouseKey(playType, side)
    if not playType or not side then return nil end
    return playType .. ":" .. side
end

function Auction.HouseID(key) return key and Auction.HOUSES[key] or nil end

-- PURE. "faction", "Blackwater" or nil: the deposit for qty of an item as a share of its sell price.
function Auction.SideFromDeposit(deposit, sell, qty)
    if type(deposit) ~= "number" or deposit <= 0 or not sell or sell <= 0 or not qty or qty <= 0 then return nil end
    local share = deposit / (sell * qty)
    if share >= 0.04 and share <= 0.06 then return "faction" end
    if share >= 0.2 and share <= 0.3 then return "Blackwater" end
    return nil
end

-- PURE. One browse result into items[itemID] = { min, qty } (lowest buyout per unit, total quantity).
-- Several results can share an item id (item keys differ by level or suffix): lowest and sum.
function Auction.AddResult(items, itemID, minPrice, quantity)
    if type(itemID) ~= "number" then return end
    local e = items[itemID]
    if not e then
        e = { qty = 0 }
        items[itemID] = e
    end
    e.qty = e.qty + (tonumber(quantity) or 0)
    if type(minPrice) == "number" and minPrice > 0 and (not e.min or minPrice < e.min) then e.min = minPrice end
end

-- PURE. The stored string and back. Decode gives { min, qty, at, days = { {day, min}, ... } } (newest
-- day first) or nil.
function Auction.Encode(e)
    local s = ("%.0f:%.0f:%.0f"):format(e.min or 0, e.qty or 0, e.at or 0)
    local days = {}
    for i, d in ipairs(e.days or {}) do days[i] = ("%.0f:%.0f"):format(d[1], d[2]) end
    if #days > 0 then s = s .. "|" .. table.concat(days, ",") end
    return s
end

function Auction.Decode(s)
    if type(s) ~= "string" then return nil end
    local min, qty, at, rest = s:match("^(%d+):(%d+):(%d+)(.*)$")
    if not min then return nil end
    local e = { min = tonumber(min), qty = tonumber(qty), at = tonumber(at), days = {} }
    if e.min == 0 then e.min = nil end
    for day, low in (rest or ""):gmatch("(%d+):(%d+)") do e.days[#e.days + 1] = { tonumber(day), tonumber(low) } end
    return e
end

-- PURE. A scan into a house record (TradebookDB.prices[key]): latest price, quantity and time per
-- item, today's low, days older than HISTORY_DAYS dropped. Returns the number of items written.
function Auction.Record(house, items, now)
    house.items = house.items or {}
    local today = math.floor(now / DAY)
    local n = 0
    for id, it in pairs(items) do
        local e = Auction.Decode(house.items[id]) or { days = {} }
        e.min, e.qty, e.at = it.min, it.qty, now
        local days = {}
        local merged = false
        for _, d in ipairs(e.days) do
            if d[1] == today then
                if it.min and it.min < d[2] then d[2] = it.min end
                merged = true
            end
            if d[1] > today - Auction.HISTORY_DAYS then days[#days + 1] = d end
        end
        if not merged and it.min then table.insert(days, 1, { today, it.min }) end
        table.sort(days, function(a, b) return a[1] > b[1] end)
        e.days = days
        house.items[id] = Auction.Encode(e)
        n = n + 1
    end
    house.lastScan = now
    house.scans = (house.scans or 0) + 1
    house.lastCount = n
    return n
end

-- PURE. Drop items not seen for PRUNE_DAYS days. Returns how many were dropped.
function Auction.Prune(house, now)
    local cutoff, dropped = now - Auction.PRUNE_DAYS * DAY, 0
    for id, s in pairs(house.items or {}) do
        local e = Auction.Decode(s)
        if not e or (e.at or 0) < cutoff then
            house.items[id] = nil
            dropped = dropped + 1
        end
    end
    return dropped
end

-- PURE. A short age: "5 min", "3 h", "2 days".
function Auction.AgeText(seconds)
    seconds = math.max(0, seconds or 0)
    if seconds < 3600 then return (L.AGE_MIN):format(math.max(1, math.floor(seconds / 60))) end
    if seconds < 2 * DAY then return (L.AGE_HOURS):format(math.floor(seconds / 3600)) end
    return (L.AGE_DAYS):format(math.floor(seconds / DAY))
end

---------------------------------------------------------------------------
-- In game
---------------------------------------------------------------------------

local function enabled() return ns.db and ns.db.settings.prices == true end
function Auction.Enabled() return enabled() end

local ahOpen = false
local here = nil -- { key, side, npc, how } for the open auction house
local scan = nil
local button = nil

local function now() return Compat.Call("GetServerTime") or time() end

local function houseRecord(key)
    ns.db.prices[key] = ns.db.prices[key] or { items = {} }
    local h = ns.db.prices[key]
    h.id = Auction.HouseID(key)
    return h
end

local function npcID()
    local guid = Compat.Call("UnitGUID", "npc")
    if not guid or Compat.IsSecret(guid) then return nil end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    if kind == "Creature" then return tonumber(id) end
end

local function sideName(side)
    if side == "faction" then return Compat.Call("UnitFactionGroup", "player") end
    return side
end

local function setTabText(text)
    button:SetText(text)
    if PanelTemplates_TabResize then PanelTemplates_TabResize(button, 20, nil, 70) end -- as the AH's tabs
end

-- While scanning the tab glows: a layer of its own (the tab's hover highlight art when it has one,
-- else the classic tab highlight), pulsing.
local function setGlow(on)
    if on and not button.glow then
        local glow = button:CreateTexture(nil, "OVERLAY")
        local hl = button:GetHighlightTexture()
        local atlas = hl and hl.GetAtlas and hl:GetAtlas()
        local file = hl and hl:GetTexture()
        if atlas then
            glow:SetAtlas(atlas)
        else
            glow:SetTexture(file or "Interface\\PaperDollInfoFrame\\UI-Character-Tab-RealHighlight")
        end
        glow:SetBlendMode("ADD")
        glow:SetPoint("TOPLEFT", 3, 5)
        glow:SetPoint("BOTTOMRIGHT", -3, 0)
        glow:Hide()
        local g = glow:CreateAnimationGroup()
        g:SetLooping("BOUNCE")
        local a = g:CreateAnimation("Alpha")
        a:SetFromAlpha(1)
        a:SetToAlpha(0.2)
        a:SetDuration(0.6)
        button.glow, button.pulse = glow, g
    end
    if not button.glow then return end
    if on then
        button.glow:Show()
        if not button.pulse:IsPlaying() then button.pulse:Play() end
    else
        button.pulse:Stop()
        button.glow:Hide()
    end
end

local function updateButton()
    if not button then return end
    button:SetShown(enabled() and ahOpen)
    setGlow(scan ~= nil)
    if scan then
        setTabText((L.AH_SCANNING):format(scan.pages))
    elseif not here then
        setTabText(L.AH_CHECKING)
    else
        setTabText(L.AH_SCAN)
    end
end

-- PURE. What's known about auctioneer npc's house, "faction" | "Blackwater" or nil, and whether
-- it's sure (worth recording and sharing): your own recorded visits (db.auctioneers), the ones
-- seen with the dev probe (Auction.NPCS), the shipped list (ns.CommunityAuctioneers), what at
-- least two other players agree on (heard), and last, what you saw before by any means
-- (db.auctionNpcs, which includes zone guesses: not sure).
function Auction.KnownSide(npc, db, community, heard)
    if not npc then return nil end
    local function side(e) return e and (e.side == "faction" or e.side == "Blackwater") and e.side or nil end
    local sure = side(db.auctioneers and db.auctioneers[npc]) or Auction.NPCS[npc]
        or side(community and community[npc])
    local h = heard and heard[npc]
    if not sure and h and (h.agree or 0) >= 2 then sure = side(h) end
    if sure then return sure, true end
    return db.auctionNpcs and db.auctionNpcs[npc], false
end

-- Keep an auctioneer whose house was told by the deposit check or known for sure: name, where,
-- which house, which factions used it. Shared like a vendor scan (Core/Net.lua).
local function record(npc, side)
    local loc = ns.Merchants and ns.Merchants.Here and ns.Merchants.Here()
    local name = Compat.Call("UnitName", "npc")
    if not (npc and loc and type(name) == "string" and not Compat.IsSecret(name)) then return end
    ns.db.auctioneers = ns.db.auctioneers or {}
    local old = ns.db.auctioneers[npc]
    ns.db.auctioneers[npc] = { name = name, loc = { m = loc.m, x = loc.x, y = loc.y }, side = side,
        sides = ns.Share.AddSide(old and old.sides, Compat.Call("UnitFactionGroup", "player")),
        seenAt = now() }
    if ns.Net and ns.Net.Scanned then ns.Net.Scanned("auctioneer", npc) end
end

-- The side of the open house, then what follows (auto-scan).
local function decided(side, npc, how)
    local key = Auction.HouseKey(ns.char and ns.char.playType, sideName(side))
    if not key then return end
    here = { key = key, side = sideName(side), npc = npc, how = how }
    if npc then ns.db.auctionNpcs[npc] = side end
    if npc and (how == "deposit" or how == "auctioneer") then record(npc, side) end
    ns.Debug("auction house:", key, "id", tostring(Auction.HouseID(key)), "by", how, "npc", tostring(npc))
    updateButton()
    local s = ns.db.settings
    if s.autoScan then
        local h = ns.db.prices[key]
        local age = now() - (h and h.lastScan or 0)
        if age >= (s.autoScanHours or 6) * 3600 then
            C_Timer.After(1, function() if ahOpen and not scan then Auction.Scan() end end)
        end
    end
end

local function detect(npc, try)
    if not ahOpen then return end
    local deposit = Compat.Call("C_AuctionHouse.CalculateCommodityDeposit", Auction.DEPOSIT_ITEM, 1, Auction.DEPOSIT_QTY)
    local side = Auction.SideFromDeposit(deposit, ns.SellPrice and ns.SellPrice[Auction.DEPOSIT_ITEM], Auction.DEPOSIT_QTY)
    if side then return decided(side, npc, "deposit") end
    -- A known auctioneer decides at once; otherwise the deposit check gets a few more tries
    -- (the item's data can take a moment to load).
    local known, sure = Auction.KnownSide(npc, ns.db, ns.CommunityAuctioneers,
        ns.Net and ns.Net.HeardAuctioneers and ns.Net.HeardAuctioneers())
    if sure then return decided(known, npc, "auctioneer") end
    if try < 5 then
        C_Timer.After(2, function() detect(npc, try + 1) end)
        return
    end
    if known then return decided(known, npc, "seen before") end
    local sub = Compat.Call("GetSubZoneText")
    if sub and Auction.BLACKWATER_ZONES[sub] then return decided("Blackwater", npc, "zone") end
    if sub and sub ~= "" then return decided("faction", npc, "zone") end
    ns.Print(L.AH_UNKNOWN_HOUSE)
end

---------------------------------------------------------------------------
-- The scan
---------------------------------------------------------------------------

local sending = false -- our own SendBrowseQuery (any other one stops the scan)

-- discard: the browse list no longer holds the scan's results (your own search replaced them).
local function finish(note, discard)
    local s = scan
    if not s then return end
    s.finishing = true
    local ok, results = pcall(C_AuctionHouse.GetBrowseResults)
    if discard or not ok or type(results) ~= "table" then results = {} end
    local items, i = {}, 1
    local function step()
        local last = math.min(#results, i + Auction.BATCH - 1)
        for k = i, last do
            local r = results[k]
            local id = r and r.itemKey and r.itemKey.itemID
            if id and not Compat.IsSecret(id) and not Compat.IsSecret(r.minPrice) then
                Auction.AddResult(items, id, r.minPrice, r.totalQuantity)
            end
        end
        i = last + 1
        if i <= #results then return C_Timer.After(0, step) end
        local t = now()
        local n = 0
        if s.key and #results > 0 then n = Auction.Record(houseRecord(s.key), items, t) end
        local secs = (GetTime() - s.t0)
        scan = nil
        updateButton()
        if note == "done" then
            ns.Print((L.AH_SCAN_DONE):format(n, secs))
            if n > 0 and ns.PriceShare then ns.PriceShare.AfterScan(s.key, t) end
        else
            ns.Print((L.AH_SCAN_STOPPED):format(note, n))
        end
        ns.Debug("auction scan", note, "pages", s.pages, "results", #results, "items", n, "s", secs)
        if ns.Prices.OwnScanned then ns.Prices.OwnScanned() end -- lists built from prices build again
        ns.Fire("PRICES_UPDATED", s.key)
    end
    step()
end

local function nextPage()
    local s = scan
    if not s or s.finishing then return end
    if Compat.Call("C_AuctionHouse.HasFullBrowseResults") then return finish("done") end
    if Compat.Call("C_AuctionHouse.IsThrottledMessageSystemReady") then
        s.waiting = false
        Compat.Call("C_AuctionHouse.RequestMoreBrowseResults")
    else
        s.waiting = true -- AUCTION_HOUSE_THROTTLED_SYSTEM_READY asks again
    end
end

local function watch(s)
    C_Timer.After(1, function()
        if scan ~= s or s.finishing then return end
        if GetTime() - s.lastAt >= Auction.STALL then return finish(L.AH_STOP_STALL) end
        watch(s)
    end)
end

function Auction.Scan()
    if not enabled() then return ns.Print(L.PRICES_OFF) end
    if not ahOpen then return ns.Print(L.AH_OPEN_FIRST) end
    if scan then return end
    if not here then return ns.Print(L.AH_CHECKING) end
    scan = { key = here.key, t0 = GetTime(), lastAt = GetTime(), pages = 0 }
    sending = true
    local ok = pcall(C_AuctionHouse.SendBrowseQuery, { searchString = "", sorts = {}, filters = {}, itemClassFilters = {} })
    sending = false
    if not ok then
        scan = nil
        updateButton()
        return ns.Print(L.AH_SCAN_FAILED)
    end
    ns.Print(L.AH_SCAN_START)
    updateButton()
    watch(scan)
end

local function onPage()
    local s = scan
    if not s or s.finishing then return end
    s.pages = s.pages + 1
    s.lastAt = GetTime()
    updateButton()
    nextPage()
end

-- The Scan button is a tab like the AH's own (Buy, Sell, Auctions), always unselected, placed after
-- the last tab shown (other addons', e.g. Auctionator's, too), again on every show, because other
-- addons add their tabs late.
local function num(v) -- a position, or nil when missing or secret (protected frames give secret values)
    if v == nil or Compat.IsSecret(v) then return nil end
    return v
end

local function placeButton()
    local ah = _G.AuctionHouseFrame
    if not (button and ah) then return end
    local bottom, left, rightEdge = num(ah:GetBottom()), num(ah:GetLeft()), num(ah:GetRight())
    if not (bottom and left and rightEdge) then return end
    -- The rightmost tab-sized frame in the tab row (its middle between the AH's bottom edge and 40
    -- below it), among the AH's frames and theirs, down a few levels: other addons' tabs (Auctionator)
    -- may sit inside a frame of their own. Only the AH's frames: the game's protected frames elsewhere
    -- give secret positions.
    local last, right = nil, nil
    local function visit(frame, depth)
        for _, f in ipairs({ frame:GetChildren() }) do
            if f ~= button and f:IsVisible() then
                local fb, ft, fr, fl = num(f:GetBottom()), num(f:GetTop()), num(f:GetRight()), num(f:GetLeft())
                if fb and ft and fr and fl and ft - fb >= 20 and ft - fb <= 45 and fr - fl < 250 then
                    local mid = (fb + ft) / 2
                    if mid < bottom and mid > bottom - 40 and fr > left and fr < rightEdge + 50
                        and (not right or fr > right) then
                        last, right = f, fr
                    end
                end
                if depth < 3 then visit(f, depth + 1) end
            end
        end
    end
    visit(ah, 1)
    button:ClearAllPoints()
    if last then
        -- the same gap as between the AH's own Sell and Auctions tabs
        local gap = 6
        local sell, auctions = ah.SellTab, ah.AuctionsTab
        local sr, al = sell and num(sell:GetRight()), auctions and num(auctions:GetLeft())
        if sr and al and al - sr > -30 and al - sr < 30 then gap = al - sr end
        button:SetPoint("LEFT", last, "RIGHT", gap, 0)
    else
        button:SetPoint("BOTTOMRIGHT", ah, "BOTTOMRIGHT", -20, -28)
    end
    button:SetFrameStrata(last and last:GetFrameStrata() or ah:GetFrameStrata())
    button:SetFrameLevel((last and last:GetFrameLevel() or ah:GetFrameLevel()) + 1)
    ns.Debug("scan tab after", last and (last:GetName() or "a frame") or "nothing (right end)")
end

local function placeButtonSafely()
    local ok, err = pcall(placeButton)
    if not ok then ns.Debug("scan tab placing failed:", err) end
end

local function createButton()
    local ah = _G.AuctionHouseFrame
    if button or not ah then return end
    -- The AH's own tab template (Forever's tab art, whatever it is). Its parent is a holder frame, not
    -- the AH: the template puts each tab in its parent's Tabs list, and the AH's tab code must never
    -- count this one. The holder covers the AH, so the tab shows and hides with it.
    local holder = CreateFrame("Frame", nil, ah)
    holder:SetAllPoints(ah)
    button = CreateFrame("Button", "TradebookAuctionScanTab", holder, "AuctionHouseFrameTabTemplate")
    if PanelTemplates_DeselectTab then PanelTemplates_DeselectTab(button) end -- always the unselected look
    button:SetScript("OnClick", function()
        if PlaySound and SOUNDKIT then PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB) end
        if not scan then Auction.Scan() end
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(L.AH_SCAN)
        GameTooltip:AddLine(L.AH_SCAN_TIP, 1, 1, 1, true)
        local h = here and ns.db.prices[here.key]
        if h and h.lastScan then
            GameTooltip:AddLine((L.AH_LAST_SCAN):format(Auction.AgeText(now() - h.lastScan), h.lastCount or 0), 0.8, 0.8, 0.8)
        end
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

---------------------------------------------------------------------------
-- Lookups and status
---------------------------------------------------------------------------

-- The house you'd use here and now: the open one, else your faction's on your ruleset.
function Auction.CurrentKey()
    if here then return here.key end
    return Auction.HouseKey(ns.char and ns.char.playType, Compat.Call("UnitFactionGroup", "player"))
end

-- { min, qty, at, days } for an item at a house (default: the current one), or nil.
function Auction.Get(itemID, key)
    key = key or Auction.CurrentKey()
    local h = key and ns.db and ns.db.prices[key]
    return h and h.items and Auction.Decode(h.items[itemID]) or nil
end

-- PURE. Your scan or the shared one, whichever to show: yours unless the shared one is more than
-- PREFER_OWN s newer. Returns the entry and whether it is the shared one.
Auction.PREFER_OWN = 3600
function Auction.Pick(own, shared)
    if own and own.min and not (shared and shared.min and (shared.at or 0) > (own.at or 0) + Auction.PREFER_OWN) then
        return own, false
    end
    if shared and shared.min then return shared, true end
    return own, false
end

-- PURE. The Blackwater auctioneer to go to: the nearest on your continent, else the first one with
-- a route from yours, else the first. pos: { continent, x, y } (world position) or nil; worldOf(spot):
-- its continent, x, y (or nil). Returns spot, distance in yards (same continent) or nil, route key.
function Auction.NearestBlackwater(spots, pos, worldOf)
    local best, bestD
    if pos then
        for _, s in ipairs(spots) do
            local c, x, y = worldOf(s)
            if c == pos.continent and x then
                local d = math.sqrt((x - pos.x) ^ 2 + (y - pos.y) ^ 2)
                if not bestD or d < bestD then best, bestD = s, d end
            end
        end
        if best then return best, bestD, nil end
        for _, s in ipairs(spots) do
            local route = Auction.ROUTES[tostring(pos.continent) .. ">" .. s.town]
            if route then return s, nil, route end
        end
    end
    return spots[1], nil, nil
end

-- PURE. How much less a recipe's materials ({ { itemID, need } }) would cost at Blackwater:
-- mine(itemID), theirs(itemID): lowest unit prices (nil = none). Only materials priced at both.
-- Returns the saving and the cost (at your house) of the materials compared.
function Auction.BlackwaterSaving(materials, mine, theirs)
    local save, cost = 0, 0
    for _, m in ipairs(materials) do
        local a, b = mine(m.itemID), theirs(m.itemID)
        if a and b then
            cost = cost + a * m.need
            if b < a then save = save + (a - b) * m.need end
        end
    end
    return math.floor(save + 0.5), math.floor(cost + 0.5)
end

-- PURE. The Blackwater auctioneers to choose from: the built-in spots first, then any other
-- Blackwater auctioneer with a location from lists ({ [npc] = { name, loc, side, agree } }, in
-- order; heard ones need agree >= 2). mapName(m): the zone's name for the "in" part.
function Auction.BlackwaterSpots(builtin, lists, mapName)
    local out, have = {}, {}
    for _, s in ipairs(builtin) do
        out[#out + 1] = s
        have[s.npc] = true
    end
    for _, list in ipairs(lists) do
        local ids = {}
        for npc in pairs(list or {}) do ids[#ids + 1] = npc end
        table.sort(ids)
        for _, npc in ipairs(ids) do
            local a = list[npc]
            if not have[npc] and a.side == "Blackwater" and a.loc and a.loc.m and a.loc.x and a.loc.y
                and (not a.heard or (a.agree or 0) >= 2) then
                out[#out + 1] = { npc = npc, name = a.name or "?", town = mapName(a.loc.m) or "?", map = a.loc.m,
                    x = a.loc.x, y = a.loc.y }
                have[npc] = true
            end
        end
    end
    return out
end

local function playerWorld()
    local map = Compat.Call("C_Map.GetBestMapForUnit", "player")
    if not map or Compat.IsSecret(map) then return nil end
    local pos = Compat.Call("C_Map.GetPlayerMapPosition", map, "player")
    if not pos then return nil end
    local continent, world = Compat.Call("C_Map.GetWorldPosFromMapPos", map, pos)
    if not continent or not world then return nil end
    local x, y = world:GetXY()
    return { continent = continent, x = x, y = y }
end

local function spotWorld(s)
    if not CreateVector2D then return s.continent end
    local continent, world = Compat.Call("C_Map.GetWorldPosFromMapPos", s.map, CreateVector2D(s.x / 100, s.y / 100))
    if not continent or not world then return s.continent end
    local x, y = world:GetXY()
    return continent, x, y
end

-- /tb blackwater: the nearest Blackwater auctioneer, how to get there, and a waypoint.
function Auction.Directions()
    local spots = Auction.BlackwaterSpots(Auction.BLACKWATER_SPOTS, { ns.db.auctioneers, ns.CommunityAuctioneers,
        ns.Net and ns.Net.HeardAuctioneers and ns.Net.HeardAuctioneers() }, function(m)
            local info = Compat.Call("C_Map.GetMapInfo", m)
            return info and info.name
        end)
    local spot, yards, route = Auction.NearestBlackwater(spots, playerWorld(), spotWorld)
    if not spot then return end
    local where = spot.zone and (L.BW_WHERE):format(spot.name, spot.town, spot.zone)
        or (L.BW_WHERE_TOWN):format(spot.name, spot.town)
    if yards then where = where .. " " .. (L.BW_YARDS):format(yards) end
    ns.Print(where)
    if route and L[route] then ns.Print(L[route]) end
    if ns.Waypoints and ns.Waypoints.SetOnMap then ns.Waypoints.SetOnMap(spot.map, spot.x, spot.y, spot.name) end
end

-- A recipe's materials, cheaper at Blackwater than at your house? Returns the saving (copper) when
-- it's worth the trip (BW_SAVE_MIN and BW_SAVE_SHARE), else nil. Not while you're at Blackwater.
function Auction.RecipeBlackwaterSaving(materials)
    if not enabled() then return nil end
    local mine = Auction.CurrentKey()
    local bw = Auction.HouseKey(ns.char and ns.char.playType, "Blackwater")
    if not mine or not bw or mine == bw then return nil end
    local function price(key) return function(id) local e = Auction.Best(id, key) return e and e.min end end
    local save, cost = Auction.BlackwaterSaving(materials, price(mine), price(bw))
    if save >= Auction.BW_SAVE_MIN and save >= cost * Auction.BW_SAVE_SHARE then return save end
    return nil
end

function Auction.Best(itemID, key)
    key = key or Auction.CurrentKey()
    return Auction.Pick(Auction.Get(itemID, key), ns.PriceShare and ns.PriceShare.Get(itemID, key))
end

function Auction.StatusLines()
    local lines = {}
    lines[#lines + 1] = enabled() and L.PRICES_ON_TEXT or L.PRICES_OFF
    local t = now()
    for key, h in pairs(ns.db.prices) do
        lines[#lines + 1] = (L.PRICES_HOUSE_LINE):format(key, h.id and ("#" .. h.id) or "-", ns.util.Count(h.items or {}),
            h.lastScan and Auction.AgeText(t - h.lastScan) or "-", h.scans or 0)
    end
    if here then lines[#lines + 1] = (L.PRICES_HERE):format(here.key, here.how) end
    if ns.PriceShare then
        for _, line in ipairs(ns.PriceShare.StatusLines()) do lines[#lines + 1] = line end
    end
    local newer = ns.Net and ns.Net.NewerLine and ns.Net.NewerLine()
    if newer then lines[#lines + 1] = newer end
    return lines
end

function Auction.ItemLines(itemID)
    local lines = {}
    local t = now()
    for key in pairs(ns.db.prices) do
        local e = Auction.Get(itemID, key)
        if e then
            local days = {}
            for _, d in ipairs(e.days) do days[#days + 1] = ns.Prices.MoneyText(d[2]) end
            lines[#lines + 1] = (L.PRICES_ITEM_LINE):format(key, e.min and ns.Prices.MoneyText(e.min) or "-", e.qty or 0,
                Auction.AgeText(t - (e.at or 0)), #days > 0 and table.concat(days, ", ") or "-")
        end
    end
    if #lines == 0 then lines[1] = L.PRICES_NO_ITEM end
    return lines
end

---------------------------------------------------------------------------
-- Tooltips (item 5): Tradebook's own lines, from your scans only (Auctionator adds its own).
---------------------------------------------------------------------------

Auction.BLACKWATER_CUT = 0.15 -- the neutral houses' cut (the faction houses take 5%; for the profit math)

-- PURE. A house's cut: 15% at Blackwater, else the faction houses' 5%.
function Auction.CutFor(key)
    if key and key:match(":Blackwater$") then return Auction.BLACKWATER_CUT end
    return ns.Prices.AH_CUT
end

-- PURE. The latest price against the average of the earlier daily lows (today's left out): a
-- whole percent, or nil with fewer than 2 earlier days.
function Auction.Trend(e)
    if not (e and e.min and e.days) then return nil end
    local today = math.floor((e.at or 0) / DAY)
    local sum, n = 0, 0
    for _, d in ipairs(e.days) do
        if d[1] < today then sum, n = sum + d[2], n + 1 end
    end
    if n < 2 or sum <= 0 then return nil end
    local avg = sum / n
    return math.floor((e.min - avg) / avg * 100 + 0.5)
end

-- PURE. The sides of a ruleset in tooltip order: yours first, then the other faction, then Blackwater.
function Auction.SidesFor(mySide)
    local other = mySide == "Horde" and "Alliance" or "Horde"
    if mySide == "Blackwater" then return { "Blackwater", "Horde", "Alliance" } end
    return { mySide, other, "Blackwater" }
end

local function trendText(pct)
    if not pct or math.abs(pct) < 5 then return "" end
    local color = pct > 0 and "|cffff6060" or "|cff60ff60"
    return ("  %s%s%d%%|r"):format(color, pct > 0 and "+" or "", pct)
end

-- Tooltip lines { left, right } for an item: your house; with `others` the other houses of your
-- ruleset too. Lowest buyouts only, as every price line (no "after the cut": that belongs in the selling
-- math, profit, which should use the house's own cut). nil: nothing scanned. (No modifier key:
-- Auctionator's tooltip lines turn into stack totals while Shift is held.) count > 1: the prices are
-- for that many (Shift over a stack, as Auctionator does), the label says "x<count>".
function Auction.TooltipLines(itemID, others, count)
    count = count or 1
    local playType = ns.char and ns.char.playType
    local mine = here and here.side or Compat.Call("UnitFactionGroup", "player")
    if not (playType and mine) then return nil end
    local t = now()
    local lines = {}
    for i, side in ipairs(Auction.SidesFor(mine)) do
        local key = Auction.HouseKey(playType, side)
        local e, shared = Auction.Best(itemID, key)
        if e and e.min then
            if i == 1 or others then
                local right = ns.Prices.Money(e.min * count) .. "  |cff999999" .. Auction.AgeText(t - (e.at or t))
                    .. (shared and (" " .. L.TT_SHARED) or "") .. "|r" .. (shared and "" or trendText(Auction.Trend(e)))
                local label = (L.TT_AH):format(L["SIDE_" .. side:upper()] or side)
                if count > 1 then label = label .. " |cff66bbffx" .. count .. "|r" end -- light blue, as Auctionator's
                lines[#lines + 1] = { label, right }
            end
        end
    end
    if #lines == 0 then return nil end
    return lines
end

-- How many are in the hovered bag slot (1 elsewhere, or when the game won't say).
local function stackCount(tooltip)
    local owner = tooltip.GetOwner and tooltip:GetOwner()
    if not (owner and owner.GetBagID and owner.GetID) then return 1 end
    local ok, bag = pcall(owner.GetBagID, owner)
    if not ok or type(bag) ~= "number" or Compat.IsSecret(bag) then return 1 end
    local info = Compat.Call("C_Container.GetContainerItemInfo", bag, owner:GetID())
    local n = info and info.stackCount
    if type(n) ~= "number" or Compat.IsSecret(n) or n < 1 then return 1 end
    return n
end

-- PURE. Does the tooltip already have the game's own "Sell Price" line? lines: the tooltip data's
-- lines; sellType: Enum.TooltipDataLineType.SellPrice.
function Auction.HasSellLine(lines, sellType)
    if not sellType then return false end
    for _, line in ipairs(lines or {}) do
        if line.type == sellType then return true end
    end
    return false
end

-- PURE. The tooltip line for what a vendor pays (`sell` copper for one), or nil when vendors don't
-- buy it. count: as in Auction.TooltipLines.
function Auction.VendorLine(sell, count)
    if type(sell) ~= "number" or sell <= 0 then return nil end
    count = count or 1
    return { L.TT_VENDOR .. (count > 1 and (" |cff66bbffx" .. count .. "|r") or ""), ns.Prices.Money(sell * count) }
end

-- What a vendor pays, above the auction prices (also with auction prices off). Not when Auctionator
-- is there (it has its own Vendor line and setting) or the game already shows its Sell Price.
local function vendorLine(itemID, count, data)
    if ns.db.settings.priceTooltipVendor == false or ns.Prices.HasAuctionator() then return nil end
    local types = Enum and Enum.TooltipDataLineType
    if Auction.HasSellLine(data and data.lines, types and types.SellPrice) then return nil end
    return Auction.VendorLine(ns.Prices.VendorPays(itemID), count)
end

local function addTooltip(tooltip, id, data)
    local s = ns.db and ns.db.settings
    if not s or not id or Compat.IsSecret(id) then return end
    local itemID = tonumber(id) or tonumber(tostring(id):match("item:(%d+)"))
    if not itemID then return end
    local count = IsShiftKeyDown() and stackCount(tooltip) or 1
    local lines = enabled() and s.priceTooltip ~= false
        and Auction.TooltipLines(itemID, s.priceTooltipOthers ~= false, count) or {}
    local vendor = vendorLine(itemID, count, data)
    if vendor then table.insert(lines, 1, vendor) end
    for _, line in ipairs(lines) do
        if type(line) == "table" then
            tooltip:AddDoubleLine(line[1], line[2], 1, 0.82, 0, 1, 1, 1)
        else
            tooltip:AddLine(line, 0.6, 0.6, 0.6)
        end
    end
end

-- Hooked before the disenchant lines (Core/Init.lua), so the price comes first.
function Auction.StartTooltips()
    local processor = _G.TooltipDataProcessor
    if processor and processor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        processor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
            if tooltip ~= GameTooltip and tooltip ~= _G.ItemRefTooltip then return end
            addTooltip(tooltip, data and data.id, data)
        end)
        return
    end
    for _, tt in ipairs({ GameTooltip, _G.ItemRefTooltip }) do
        if tt and tt.HookScript then
            tt:HookScript("OnTooltipSetItem", function(self)
                local _, link = self:GetItem()
                addTooltip(self, link)
            end)
        end
    end
end

-- Auction prices on or off (/tb prices on|off, the Prices settings page).
function Auction.SetEnabled(on)
    ns.db.settings.prices = on and true or false
    updateButton()
end

-- /tb prices [on | off | <item link or id>], /tb scan
function Auction.Command(rest)
    rest = rest or ""
    local word = rest:lower():match("^(%S*)")
    if word == "on" or word == "off" then
        Auction.SetEnabled(word == "on")
        return ns.Print(word == "on" and L.PRICES_ON_TEXT or L.PRICES_OFF)
    end
    if word == "sim" then return ns.PriceShare.Simulate(rest:match("^%S+%s+(%d+)")) end
    if word == "catchup" then return ns.PriceShare.CatchUpCommand() end
    if word == "tab" then -- where the Scan tab is (debugging its placement)
        if not button then return ns.Print("Scan tab: not made" .. (_G.AuctionHouseFrame and "" or " (no AH window yet)")) end
        local function n(v) return v == nil and "nil" or Compat.IsSecret(v) and "secret" or tostring(math.floor(v + 0.5)) end
        local p1, rel, p2, x, y = button:GetPoint(1)
        ns.Print(("Scan tab: shown %s visible %s alpha %s size %sx%s at L%s B%s, strata %s level %s, text %q"):format(
            tostring(button:IsShown()), tostring(button:IsVisible()), tostring(button:GetAlpha()), n(button:GetWidth()),
            n(button:GetHeight()), n(button:GetLeft()), n(button:GetBottom()), tostring(button:GetFrameStrata()),
            tostring(button:GetFrameLevel()), tostring(button:GetText())))
        ns.Print(("  anchored %s to %s %s %s,%s; parent visible %s; AH L%s B%s R%s"):format(tostring(p1),
            rel and (rel:GetName() or "a frame") or "nil", tostring(p2), tostring(x), tostring(y),
            tostring(button:GetParent() and button:GetParent():IsVisible()), n(_G.AuctionHouseFrame:GetLeft()),
            n(_G.AuctionHouseFrame:GetBottom()), n(_G.AuctionHouseFrame:GetRight())))
        return
    end
    local id = tonumber(rest:match("item:(%d+)") or rest:match("^%s*(%d+)%s*$"))
    if id then
        for _, line in ipairs(Auction.ItemLines(id)) do ns.Print(line) end
        return
    end
    Auction.ShowStatus()
end

-- /tb prices: the status lines in a window, selectable to copy.
local statusFrame
function Auction.ShowStatus()
    local text = table.concat(Auction.StatusLines(), "\n")
    if not CreateFrame then return ns.Print(text) end
    local f = statusFrame
    if not f then
        local W = ns.W
        f = CreateFrame("Frame", "TradebookPricesStatusFrame", UIParent, "BasicFrameTemplateWithInset")
        f:SetSize(560, 300)
        f:SetPoint("CENTER")
        f:SetFrameStrata("DIALOG")
        f:SetToplevel(true)
        f:SetMovable(true)
        f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        f.title = W.Text(f, "GameFontHighlight", "CENTER")
        f.title:SetPoint("TOP", 0, -5)
        f.title:SetText(L.PRICES_STATUS_TITLE)
        local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 12, -30)
        scroll:SetPoint("BOTTOMRIGHT", -32, 40)
        f.box = CreateFrame("EditBox", nil, scroll)
        f.box:SetMultiLine(true)
        f.box:SetFontObject("ChatFontNormal")
        f.box:SetWidth(500)
        f.box:SetAutoFocus(false)
        f.box:SetScript("OnEscapePressed", function() f:Hide() end)
        -- Read-only: typing puts the text back.
        f.box:SetScript("OnTextChanged", function(self, user) if user then self:SetText(f.text or "") end end)
        scroll:SetScrollChild(f.box)
        f.select = W.Button(f, L.SHARE_SELECT, 120, 22)
        f.select:SetPoint("BOTTOMLEFT", 12, 10)
        f.select:SetScript("OnClick", function()
            f.box:SetFocus()
            f.box:HighlightText()
        end)
        f.hint = W.Text(f, "GameFontDisableSmall")
        f.hint:SetPoint("LEFT", f.select, "RIGHT", 10, 0)
        f.hint:SetText(L.PRICES_STATUS_COPY)
        f.refresh = W.Button(f, L.PRICES_STATUS_REFRESH, 90, 22)
        f.refresh:SetPoint("BOTTOMRIGHT", -12, 10)
        f.refresh:SetScript("OnClick", function() Auction.ShowStatus() end)
        tinsert(UISpecialFrames, "TradebookPricesStatusFrame")
        statusFrame = f
    end
    f.text = text
    f.box:SetText(text)
    f.box:ClearFocus()
    f:Show()
end

function Auction.Start()
    local t = now()
    for _, h in pairs(ns.db.prices) do Auction.Prune(h, t) end
    ns.On("AUCTION_HOUSE_SHOW", function()
        ahOpen = true
        here = nil
        if not enabled() then return end
        -- The AH window (Blizzard_AuctionHouseUI) loads on the first AUCTION_HOUSE_SHOW, possibly after
        -- this handler runs: wait for it (a few tries), then add the tab.
        local function addTab(try)
            if not ahOpen then return end
            if not _G.AuctionHouseFrame then
                if try < 20 then C_Timer.After(0.1, function() addTab(try + 1) end) end
                return
            end
            local ok, err = pcall(createButton)
            if not ok then ns.Print("couldn't add the Scan tab (" .. tostring(err) .. "). /tb scan still works.") end
            updateButton()
            placeButtonSafely()
            C_Timer.After(0.5, placeButtonSafely) -- after other addons' tabs
        end
        addTab(1)
        Compat.Call("C_Item.RequestLoadItemDataByID", Auction.DEPOSIT_ITEM)
        detect(npcID(), 1)
    end)
    ns.On("AUCTION_HOUSE_CLOSED", function()
        ahOpen = false
        if scan and not scan.finishing then finish(L.AH_STOP_CLOSED) end
        here = nil
        updateButton()
    end)
    ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", onPage)
    ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", onPage)
    ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function()
        if scan and scan.waiting then nextPage() end
    end)
    if C_AuctionHouse and C_AuctionHouse.SendBrowseQuery then
        hooksecurefunc(C_AuctionHouse, "SendBrowseQuery", function()
            if scan and not sending and not scan.finishing then finish(L.AH_STOP_SEARCH, true) end
        end)
    end
end
