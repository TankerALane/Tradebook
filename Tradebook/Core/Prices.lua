-- Core/Prices.lua
-- Material prices and craft cost: Tradebook's own and shared scans, then Auctionator when it is
-- installed (optional dependency). Only Auctionator's public, stable API (Auctionator.API.v1) is used:
--   GetAuctionPriceByItemID / GetAuctionAgeByItemID: last scanned auction price, its age in days
--   GetVendorPriceByItemID: price at a merchant with unlimited stock (recorded when the
--     player visits one), per item
--   ConvertToSearchString / CreateShoppingList: send a shopping list to Auctionator
-- Everything is wrapped in pcall: a missing or changed API never breaks Tradebook.
--
-- Where an auction price comes from (Tradebook 2.0, docs/PLAN.md section 5, item 4), first found wins:
--   1. your own scan (Core/Auction.lua; the house you're at, else your faction's), when auction prices are on;
--   2. other players' shared scans (Core/PriceShare.lua): instead of yours when more than an hour newer;
--   3. Auctionator.
-- (Auctioneer was planned as a 4th; it isn't known to exist for Forever's auction house, so it isn't used.)
-- Prices.Get labels each price with its source and age (Prices.AgeNote shows both).
--
-- The pure parts (Cheapest, CraftCost, Profit, MoneyText) are tested in tests/run.lua.

local _, ns = ...
local L = ns.L

local Prices = {}
ns.Prices = Prices

local CALLER = "Tradebook" -- Auctionator's callerID: the add-on name

local function api()
    local a = _G.Auctionator
    local v1 = type(a) == "table" and type(a.API) == "table" and a.API.v1
    if type(v1) == "table" and type(v1.GetAuctionPriceByItemID) == "function" then return v1 end
    return nil
end

-- Is there any source of auction prices: Tradebook's own scans (when on) or Auctionator.
function Prices.Available()
    return api() ~= nil or (ns.Auction ~= nil and ns.Auction.Enabled())
end

-- Auctionator itself (its shopping lists).
function Prices.HasAuctionator()
    return api() ~= nil
end

-- A number that changes whenever Auctionator's prices change (a scan finished), so lists built
-- from auction prices know when to build again. Registers with Auctionator on first use;
-- without its update callback, it changes every PRICE_VERSION_FALLBACK s instead.
local PRICE_VERSION_FALLBACK = 30
local priceVersion, registered, hasCallback = 0, false, false
local ownVersion = 0 -- your own scans (PRICES_UPDATED, Core/Auction.lua)
function Prices.OwnScanned() ownVersion = ownVersion + 1 end
function Prices.Version()
    return Prices.AuctionatorVersion() + ownVersion * 1000003
end
function Prices.AuctionatorVersion()
    local v1 = api()
    if v1 and not registered then
        registered = true
        if type(v1.RegisterForDBUpdate) == "function" then
            hasCallback = pcall(v1.RegisterForDBUpdate, CALLER, function() priceVersion = priceVersion + 1 end)
        end
    end
    if hasCallback then return priceVersion end
    return math.floor((GetTime and GetTime() or 0) / PRICE_VERSION_FALLBACK)
end

local function call(name, ...)
    local v1 = api()
    local fn = v1 and v1[name]
    if type(fn) ~= "function" then return nil end
    local ok, result = pcall(fn, CALLER, ...)
    if ok then return result end
    ns.Debug("Auctionator", name, "failed:", result)
    return nil
end

-- PURE. The vendor price from Forever's item data (Data/VendorPrices.lua), when a vendor sells
-- the item. soldByVendor(itemID) -> bool decides (every item has a buy price in the data).
function Prices.GameVendorPrice(itemID, soldByVendor)
    local p = ns.VendorPrices and ns.VendorPrices[itemID]
    if p and soldByVendor(itemID) then return p end
    return nil
end

-- Can you always buy it from a vendor: the vendor database (scanned, community, other players;
-- VendorDB.Buyable), else QuestieDB's lists, so vendor goods have a price without Questie too.
-- Limited stock doesn't count (Lhara's few Liferoot at the Darkmoon Faire are no price for 20).
local function soldByVendor(itemID)
    if ns.VendorDB then return ns.VendorDB.Buyable(itemID) end
    return ns.Questie.SoldByVendor(itemID) or false
end
Prices.SoldByVendor = soldByVendor

-- PURE. Is a vendor price usable? known: the vendor database's record for the item or nil;
-- alwaysInStock(rec) -> bool. An item every known vendor sells in limited stock has none (not
-- even the price Auctionator saw at one of them); an item with no record keeps Auctionator's.
function Prices.VendorUsable(known, alwaysInStock)
    return known == nil or alwaysInStock(known)
end

-- PURE. The auction price from the first source that has one (see the top of this file).
-- own / shared: { min, at } from your scan / other players' (Core/PriceShare.lua) or nil: yours unless the
-- shared one is more than an hour newer (Auction.Pick); auctionator: copper or nil, auctionatorDays: its age
-- in days. Returns copper, source ("scan" | "shared" | "auctionator"), age in seconds (nil when unknown).
function Prices.PickAuction(own, shared, auctionator, auctionatorDays, now)
    local e, isShared = ns.Auction.Pick(own, shared)
    if e and e.min and e.min > 0 then return e.min, isShared and "shared" or "scan", math.max(0, now - (e.at or now)) end
    if auctionator and auctionator > 0 then
        return auctionator, "auctionator", type(auctionatorDays) == "number" and auctionatorDays * 86400 or nil
    end
    return nil
end

-- { auction, source, ageSeconds, age (days), vendor } for one item: copper or nil each.
-- vendor: what Auctionator saw at a merchant, else the game's own vendor price for items a
-- vendor always sells (the vendor database or QuestieDB), so thread, dyes, vials and spices have a price
-- without a visit. None for limited stock only (Prices.VendorUsable).
function Prices.Get(itemID)
    if not itemID then return {} end
    local on = ns.Auction and ns.Auction.Enabled()
    local own = on and ns.Auction.Get(itemID) or nil
    local shared = on and ns.PriceShare and ns.PriceShare.Get(itemID, ns.Auction.CurrentKey()) or nil
    local aAuction = api() and call("GetAuctionPriceByItemID", itemID)
    aAuction = type(aAuction) == "number" and aAuction > 0 and aAuction or nil
    local aDays = aAuction and call("GetAuctionAgeByItemID", itemID) or nil
    local now = (GetServerTime and GetServerTime()) or os.time()
    local auction, source, ageSeconds = Prices.PickAuction(own, shared, aAuction, aDays, now)
    local known = ns.VendorDB and ns.VendorDB.Items()[itemID]
    local vendor
    if Prices.VendorUsable(known, ns.VendorDB and ns.VendorDB.AlwaysInStock) then
        vendor = api() and call("GetVendorPriceByItemID", itemID)
        vendor = type(vendor) == "number" and vendor > 0 and vendor or nil
        if not vendor then vendor = Prices.GameVendorPrice(itemID, soldByVendor) end
    end
    return { auction = auction, source = source, ageSeconds = ageSeconds,
        age = ageSeconds and math.floor(ageSeconds / 86400) or nil, vendor = vendor }
end

-- PURE. "(your scan, 3 h)" / "(Auctionator, 2 days)" / "(Auctionator)": where an auction price came
-- from and how old it is.
function Prices.AgeNote(p)
    if not (p and p.source) then return "" end
    local who = p.source == "scan" and L.PRICE_SRC_SCAN or p.source == "shared" and L.PRICE_SRC_SHARED
        or L.PRICE_SRC_AUCTIONATOR
    if p.ageSeconds and ns.Auction then return ("(%s, %s)"):format(who, ns.Auction.AgeText(p.ageSeconds)) end
    return ("(%s)"):format(who)
end

-- "No price yet" with what to do about it.
function Prices.NoPriceText()
    if ns.Auction and ns.Auction.Enabled() then return L.PRICE_NONE_SCAN end
    return L.PRICE_NONE
end

-- Auctionator's auction price for one item (copper), or nil.
function Prices.Auction(itemID)
    local a = itemID and api() and call("GetAuctionPriceByItemID", itemID)
    return type(a) == "number" and a > 0 and a or nil
end

-- Auctionator's recorded vendor price for an item (seen at a merchant), or nil.
function Prices.VendorPrice(itemID)
    local v = api() and call("GetVendorPriceByItemID", itemID)
    return type(v) == "number" and v > 0 and v or nil
end

-- PURE. The cheaper way to buy one: copper, "vendor" | "auction"; nil when neither is known.
function Prices.Cheapest(p)
    if not p then return nil end
    if p.vendor and (not p.auction or p.vendor <= p.auction) then return p.vendor, "vendor" end
    if p.auction then return p.auction, "auction" end
    return nil
end

-- PURE. Cost of a list of materials { { itemID, need } } at the cheapest known price.
-- lookup(itemID) -> { auction, vendor }. Returns total copper (of the priced ones) and how
-- many materials have no price.
function Prices.CraftCost(materials, lookup)
    local total, unpriced = 0, 0
    for _, m in ipairs(materials) do
        local unit = Prices.Cheapest(lookup(m.itemID))
        if unit then total = total + math.floor(unit * m.need + 0.5) else unpriced = unpriced + 1 end
    end
    return total, unpriced
end

-- PURE. What the made items sell for at auction and the profit after cost.
-- The price is the buyout; the auction house cut is taken off: `cut`, else AH_CUT (the faction
-- houses' 5%; Blackwater takes 15%: Prices.Cut).
Prices.AH_CUT = 0.05
function Prices.Profit(cost, auctionUnit, count, cut)
    if not auctionUnit then return nil end
    local value = math.floor(auctionUnit * (count or 1) * (1 - (cut or Prices.AH_CUT)) + 0.5)
    return value, value - cost
end

-- PURE. Profit of one craft for the recipe list: buy every material at its cheapest known
-- price, then sell what it makes (`made` items, on average) to a vendor (mode "vendor": the
-- item's vendor sell price) or at auction (mode "auction": the auction price less the cut).
-- saleUnit: that price for one made item. Returns profit, cost, value; nil when the sale
-- price or any material price is unknown (a profit from part of the materials would mislead).
function Prices.ListProfit(materials, made, mode, saleUnit, lookup, cut)
    if not saleUnit or saleUnit <= 0 or #materials == 0 then return nil end
    local cost, unpriced = Prices.CraftCost(materials, lookup)
    if unpriced > 0 then return nil end
    local value
    if mode == "auction" then
        value = math.floor(saleUnit * made * (1 - (cut or Prices.AH_CUT)) + 0.5)
    elseif mode == "vendor" or mode == "disenchant" then
        -- disenchant: saleUnit is already the materials' auction value after the cut
        value = math.floor(saleUnit * made + 0.5)
    else
        return nil
    end
    return value - cost, cost, value
end

-- PURE. Money rounded for a narrow column: whole silver from 1 gold up (so at most two coins).
function Prices.RoundForList(copper)
    if math.abs(copper) >= 10000 then
        local sign = copper < 0 and -1 or 1
        return sign * math.floor(math.abs(copper) / 100 + 0.5) * 100
    end
    return copper
end

-- What a vendor pays for one of an item (the game's sell price): copper, 0 when vendors
-- won't buy it, nil while the game hasn't loaded the item (asked for; the window refreshes
-- when it arrives).
function Prices.SellPrice(itemID)
    if not itemID then return nil end
    local name, _, _, _, _, _, _, _, _, _, sell = ns.Compat.Call("C_Item.GetItemInfo", itemID)
    if not name then
        ns.Compat.RequestItem(itemID)
        return nil
    end
    return type(sell) == "number" and sell or 0
end

-- What a vendor pays for one of an item: the game's price, or the data file's (Data/SellPrices.lua)
-- while the game hasn't loaded the item. 0: vendors won't buy it; nil: not known.
function Prices.VendorPays(itemID)
    return Prices.SellPrice(itemID) or (ns.SellPrice and ns.SellPrice[itemID])
end

-- The recipe list's profit for a recipe in the chosen mode ("vendor" / "auction" /
-- "disenchant": disenchant what it makes and sell the materials at auction):
-- profit, cost, value; or nil, "nosale" when vendors won't buy the item; nil, "node" when it
-- can't be disenchanted; or nil (unknown).
function Prices.RecipeProfit(r, mode)
    if not r or not r.o then return nil end -- enchants and the like make no item to sell
    if (mode == "auction" or mode == "disenchant") and not Prices.Available() then return nil end
    local saleUnit
    if mode == "auction" then
        saleUnit = Prices.Get(r.o).auction
    elseif mode == "disenchant" then
        if not ns.Disenchant.ForItem(r.o) then
            -- Not loaded yet (asked for) or not something that disenchants.
            if Prices.SellPrice(r.o) ~= nil then return nil, "node" end -- loaded: can't DE
            return nil
        end
        saleUnit = ns.Disenchant.ValueOf(r.o)
    else
        saleUnit = Prices.SellPrice(r.o)
        if saleUnit == 0 then return nil, "nosale" end
    end
    local materials = {}
    for _, m in ipairs(ns.Recipes.Reagents(r)) do materials[#materials + 1] = { itemID = m.itemID, need = m.count } end
    local made = ((r.q1 or 1) + (r.q2 or r.q1 or 1)) / 2
    return Prices.ListProfit(materials, made, mode, saleUnit, Prices.Get, Prices.Cut())
end

-- The auction house cut where you'd sell: the house whose prices you see (Core/Auction.lua: the
-- open one, else your faction's): 15% at Blackwater, else 5%.
function Prices.Cut()
    if ns.Auction and ns.Auction.Enabled() then return ns.Auction.CutFor(ns.Auction.CurrentKey()) end
    return Prices.AH_CUT
end

-- PURE. Split a shopping list { { itemID, missing, ... } } by where to buy each item, at its
-- cheapest known price: vendor or auction house (no price: auction house, unpriced).
-- lookup(itemID) -> { auction, vendor }. Returns
-- { vendor = { items, total }, auction = { items, total, unpriced } }, each item with
-- unit (copper or nil) and cost (unit * missing, or nil).
function Prices.SplitShopping(list, lookup)
    local out = { vendor = { items = {}, total = 0 }, auction = { items = {}, total = 0, unpriced = 0 } }
    for _, item in ipairs(list) do
        local unit, source = Prices.Cheapest(lookup(item.itemID))
        local group = source == "vendor" and out.vendor or out.auction
        local entry = {}
        for k, v in pairs(item) do entry[k] = v end
        entry.unit = unit
        entry.cost = unit and math.floor(unit * item.missing + 0.5) or nil
        group.items[#group.items + 1] = entry
        if entry.cost then group.total = group.total + entry.cost else out.auction.unpriced = out.auction.unpriced + 1 end
    end
    return out
end

-- PURE fallback money text ("1g 20s 5c"); the game's GetMoneyString is used when present.
function Prices.MoneyText(copper)
    copper = math.floor((copper or 0) + 0.5)
    local negative = copper < 0
    copper = math.abs(copper)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
    return (negative and "-" or "") .. table.concat(parts, " ")
end

-- Money with coin icons. Negative amounts get a minus sign (GetMoneyString can't show them).
function Prices.Money(copper)
    if not copper then return "" end
    if type(_G.GetMoneyString) ~= "function" then return Prices.MoneyText(copper) end
    local text = _G.GetMoneyString(math.abs(math.floor(copper + 0.5)), true)
    return (copper < 0 and "-" or "") .. text
end

-- Tooltip lines for one material: a "Purchase from:" header with the auction price (and its
-- age) and vendor price indented under it, so they read as buying prices (the item's own
-- tooltip shows what it sells to a vendor for).
local INDENT = "    "
function Prices.TooltipLines(itemID)
    local p = Prices.Get(itemID)
    local lines = {}
    if p.auction then
        lines[#lines + 1] = { INDENT .. L.PRICE_AUCTION, Prices.Money(p.auction) .. " " .. Prices.AgeNote(p) }
    end
    if p.vendor then lines[#lines + 1] = { INDENT .. L.PRICE_VENDOR, Prices.Money(p.vendor) } end
    if #lines == 0 then return { Prices.NoPriceText() } end
    table.insert(lines, 1, ns.W.ColorText(ns.W.GOLD, L.PRICE_PURCHASE_FROM))
    return lines
end

-- Send a shopping list { { itemID, missing } } to Auctionator as a list named `name`
-- (replacing any list with that name). Items whose names haven't loaded are skipped.
-- Returns the number of items sent, or nil when Auctionator's API isn't there.
function Prices.ExportShoppingList(list, name)
    local v1 = api()
    if not (v1 and v1.CreateShoppingList and v1.ConvertToSearchString) then return nil end
    local strings = {}
    for _, item in ipairs(list) do
        local itemName = ns.Compat.ItemInfo(item.itemID)
        if itemName and (item.missing or 0) > 0 then
            local s = call("ConvertToSearchString", { searchString = itemName, isExact = true, quantity = item.missing })
            if s then strings[#strings + 1] = s end
        end
    end
    if #strings == 0 then return 0 end
    local ok, err = pcall(v1.CreateShoppingList, CALLER, name, strings)
    if not ok then
        ns.Debug("Auctionator CreateShoppingList failed:", err)
        return nil
    end
    return #strings
end

function Prices.DebugState()
    return api() and "Auctionator API v1 found" or "Auctionator not loaded"
end
