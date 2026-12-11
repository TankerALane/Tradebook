-- dev/TradebookDev/AhProbe.lua
-- /tbdev ah: what the Forever client's auction house gives an addon (Tradebook 2.0, docs/PLAN.md
-- section 4). Maintainer only; never packaged.
--
-- Every time an auction house opens (AUCTION_HOUSE_SHOW) it notes, in TradebookDevDB.ahProbe.visits
-- (newest last, at most MAX_VISITS): the auctioneer (NPC id, name), where (uiMapId, x/y, zone,
-- continent and world position), your faction and ruleset, the commodity deposit the house asks
-- for (CalculateCommodityDeposit on DEPOSIT_ITEM: Blackwater's 25% vs 5% should show here, as
-- there is no "which house" API), and which APIs exist.
-- /tbdev ah scan (AH open): one full scan with C_AuctionHouse.ReplicateItems. Nothing scans on its
-- own, so Auctionator's scan is never taken. It notes how long the data takes, how many rows and
-- distinct items, rows without a buyout or full info, secret values, the time to read every row
-- (in batches across frames) and memory. Run it again right after to see the cooldown: a call
-- that gets no data within WAIT s is noted as such.
-- Per scan it keeps SAMPLES random listings ("itemID:count:buyout") for
-- tools/probe-api/match-house.mjs, which finds which of the API's 15 houses they are in, and the
-- lowest buyout per unit and quantity of every item (compared with the price server's numbers
-- later). Sellers' names are never read into the record.
-- A full scan started by another addon (Auctionator) is read the same way (noted as "passive"):
-- the game sends REPLICATE_ITEM_LIST_UPDATE to every addon.
-- /tbdev ah browse: a browse scan (see "The browse scan" below).
-- Correction 2026-12-07: Auctionator's Full Scan here is its browse scan (its replicate option is off),
-- so it says nothing about the ReplicateItems cooldown. Known: ReplicateItems worked once, then was
-- refused at 2, 6.5, 10 and 13.75 min, on two characters of the account.
-- /tbdev ah: a window with the report to copy. /tbdev ah clear: forget the records.

local Dev = TradebookDev

local MAX_VISITS = 20
local MAX_SCANS = 10
local SAMPLES = 60
local BATCH = 2000        -- rows read per frame
local SETTLE = 3          -- s with no new REPLICATE_ITEM_LIST_UPDATE before reading
local WAIT = 90           -- s to wait for any data after the call
local DEPOSIT_ITEM = 2589 -- Linen Cloth, 20 of them, each duration
local DEPOSIT_QTY = 20

local APIS = {
    "C_AuctionHouse.ReplicateItems", "C_AuctionHouse.GetNumReplicateItems", "C_AuctionHouse.GetReplicateItemInfo",
    "C_AuctionHouse.SendBrowseQuery", "C_AuctionHouse.SearchForItemKeys", "C_AuctionHouse.SendSearchQuery",
    "C_AuctionHouse.GetCommoditySearchResultInfo", "C_AuctionHouse.IsThrottledMessageSystemReady",
    "C_AuctionHouse.CalculateCommodityDeposit", "C_Map.GetWorldPosFromMapPos", "C_Map.GetMapRectOnMap",
    "C_Map.SetUserWaypoint", "C_SuperTrack.SetSuperTrackedUserWaypoint", "Menu.ModifyMenu",
    "MenuUtil.CreateContextMenu", "UIDropDownMenu_Initialize", "C_GameRules.IsGameRuleActive",
}

local function say(msg) print("|cffd9a54aTradebook Dev|r: " .. msg) end

local function get(path)
    local v = _G
    for part in path:gmatch("[^%.]+") do
        if type(v) ~= "table" then return nil end
        v = v[part]
    end
    return v
end

local function call(path, ...)
    local fn = get(path)
    if type(fn) ~= "function" then return nil end
    local r = { pcall(fn, ...) }
    if not r[1] then return nil end
    return unpack(r, 2)
end

local function secret(v) return issecretvalue ~= nil and issecretvalue(v) end

local function store()
    local d = Dev.DB()
    d.ahProbe = d.ahProbe or { visits = {}, scans = {} }
    return d.ahProbe
end

local function push(list, entry, max)
    list[#list + 1] = entry
    while #list > max do table.remove(list, 1) end
end

-- PURE. Adds one listing to an item tally: lowest buyout per unit, total quantity, listings.
function Dev.AhAdd(items, itemID, count, buyout)
    local e = items[itemID]
    if not e then e = { qty = 0, n = 0 }; items[itemID] = e end
    e.qty = e.qty + count
    e.n = e.n + 1
    if buyout and buyout > 0 and count > 0 then
        local unit = math.floor(buyout / count)
        if not e.min or unit < e.min then e.min = unit end
    end
end

-- PURE. "itemID:min:qty;..." sorted by item id (min 0 = no buyout seen).
function Dev.AhItemsString(items)
    local ids = {}
    for id in pairs(items) do ids[#ids + 1] = id end
    table.sort(ids)
    local out = {}
    for _, id in ipairs(ids) do
        local e = items[id]
        out[#out + 1] = ("%d:%.0f:%.0f"):format(id, e.min or 0, e.qty) -- %.0f: prices can pass 2^31 copper
    end
    return table.concat(out, ";")
end

-- PURE. The ruleset name from the two game rules (as Characters.PlayType).
function Dev.AhRuleset(pvp, rp)
    if pvp == nil and rp == nil then return "unknown" end
    if pvp and rp then return "RP-PvP" end
    if pvp then return "PvP" end
    if rp then return "RP" end
    return "Normal"
end

local function rule(name)
    local enum = Enum and Enum.GameRule and Enum.GameRule[name]
    if not enum then return nil end
    return call("C_GameRules.IsGameRuleActive", enum)
end

-- The player's ruleset ("Normal", "PvP", "RP", "RP-PvP"; NetTest.lua uses it too).
function Dev.CurrentRuleset() return Dev.AhRuleset(rule("PvPRuleset"), rule("RPRuleset")) end

local function npcOf(unit)
    local guid = UnitGUID(unit)
    if not guid or secret(guid) then return nil end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
end

local ahOpen, lastVisit = false, nil

local function noteVisit()
    local v = { at = time() }
    v.npc = npcOf("npc")
    local name = UnitName("npc")
    if name and not secret(name) then v.name = name end
    v.faction = UnitFactionGroup("player")
    v.ruleset = Dev.CurrentRuleset()
    local map = call("C_Map.GetBestMapForUnit", "player")
    if map then
        v.map = map
        local info = call("C_Map.GetMapInfo", map)
        v.zone = info and info.name
        local pos = call("C_Map.GetPlayerMapPosition", map, "player")
        if pos then
            v.x, v.y = math.floor(pos.x * 10000 + 0.5) / 100, math.floor(pos.y * 10000 + 0.5) / 100
            local continent, world = call("C_Map.GetWorldPosFromMapPos", map, pos)
            v.continent = continent
            if world then v.wx, v.wy = math.floor(world.x + 0.5), math.floor(world.y + 0.5) end
        end
    end
    -- The deposit needs the item's data loaded: the first call on a fresh login gave nothing, so ask
    -- the game to load it and try again a few times (the record is updated in place).
    call("C_Item.RequestLoadItemDataByID", DEPOSIT_ITEM)
    v.deposit = {}
    local function deposit(try)
        local missing = false
        for duration = 1, 3 do
            local d = call("C_AuctionHouse.CalculateCommodityDeposit", DEPOSIT_ITEM, duration, DEPOSIT_QTY)
            v.deposit[duration] = d or -1
            if not d or d < 0 then missing = true end
        end
        if not missing then
            say(("deposit for 20 Linen Cloth (12/24/48 h): %s/%s/%s copper."):format(v.deposit[1], v.deposit[2], v.deposit[3]))
        elseif try < 5 then
            C_Timer.After(2, function() if ahOpen then deposit(try + 1) end end)
        else
            say("deposit: the game gave nothing after 5 tries. Close and reopen the auction house to try again.")
        end
    end
    deposit(1)
    v.apis = {}
    for _, path in ipairs(APIS) do v.apis[path] = type(get(path)) == "function" end
    v.auctionator = get("Auctionator.API.v1") ~= nil
    push(store().visits, v, MAX_VISITS)
    lastVisit = v
    say(("AH noted: %s (NPC %s) in %s, %s %s. /tbdev ah scan for a full scan, /tbdev ah for the report."):format(
        v.name or "?", v.npc or "?", v.zone or "?", v.faction or "?", v.ruleset))
end

-- The full scan ---------------------------------------------------------------------------------

local scan -- the running scan

local function finish(note)
    local s = scan
    scan = nil
    s.running = nil
    s.note = note
    push(store().scans, s, MAX_SCANS)
    say(("scan done: %s. /tbdev ah for the report."):format(note))
end

local function readRows()
    local s = scan
    local total = call("C_AuctionHouse.GetNumReplicateItems") or 0
    s.rows = total
    local items, samples, seen = {}, {}, 0
    local stats = { noBuyout = 0, noInfo = 0, secret = 0, failed = 0 }
    local cpu, i = 0, 0
    local memBefore = collectgarbage("count")
    local wallStart = GetTimePreciseSec()
    local function step()
        if scan ~= s then return end
        local t0 = debugprofilestop()
        local last = math.min(total, i + BATCH)
        for index = i, last - 1 do -- the list is 0-based
            local ok, _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID, hasAll =
                pcall(C_AuctionHouse.GetReplicateItemInfo, index)
            if not ok then
                stats.failed = stats.failed + 1
            elseif secret(count) or secret(buyout) or secret(itemID) then
                stats.secret = stats.secret + 1
            elseif itemID then
                if not hasAll then stats.noInfo = stats.noInfo + 1 end
                if not buyout or buyout == 0 then stats.noBuyout = stats.noBuyout + 1 end
                Dev.AhAdd(items, itemID, count or 0, buyout)
                if buyout and buyout > 0 then
                    seen = seen + 1
                    local entry = ("%d:%d:%.0f"):format(itemID, count or 0, buyout) -- %d overflows past 2^31
                    if #samples < SAMPLES then
                        samples[#samples + 1] = entry
                    else
                        local j = math.random(seen)
                        if j <= SAMPLES then samples[j] = entry end
                    end
                end
            end
        end
        i = last
        cpu = cpu + (debugprofilestop() - t0)
        if i < total then
            C_Timer.After(0, step)
            return
        end
        local n = 0
        for _ in pairs(items) do n = n + 1 end
        s.distinct = n
        s.stats = stats
        s.readCpuMs = math.floor(cpu + 0.5)
        s.readWallS = math.floor((GetTimePreciseSec() - wallStart) * 10 + 0.5) / 10
        s.memKB = math.floor(collectgarbage("count") - memBefore)
        s.match = ("%s|%s|NPC %s|%s|%d#%s"):format(s.faction or "?", s.ruleset or "?", tostring(s.npc or "?"),
            s.zone or "?", s.at, table.concat(samples, ","))
        s.items = Dev.AhItemsString(items)
        finish(("%d rows, %d items, read in %.1f s (%d ms CPU)"):format(total, n, s.readWallS, s.readCpuMs))
    end
    step()
end

local function onReplicate()
    local s = scan
    if not s and ahOpen then
        -- Another addon's full scan (Auctionator): the data is there for every addon. Read it too
        -- (Tradebook's scanner should do the same instead of spending the shared cooldown).
        local v = lastVisit or {}
        s = { running = true, passive = true, called = false, at = time(), t0 = GetTimePreciseSec(), updates = 0,
            npc = v.npc, zone = v.zone, faction = v.faction, ruleset = v.ruleset }
        scan = s
        say("another addon's full scan is coming in; reading it too.")
    end
    if not s or s.reading then return end
    local now = GetTimePreciseSec()
    s.updates = s.updates + 1
    s.firstDataS = s.firstDataS or math.floor((now - s.t0) * 10 + 0.5) / 10
    s.lastUpdate = now
    C_Timer.After(SETTLE, function()
        if scan ~= s or s.reading or GetTimePreciseSec() - s.lastUpdate < SETTLE - 0.05 then return end
        s.reading = true
        s.dataS = math.floor((GetTimePreciseSec() - s.t0) * 10 + 0.5) / 10
        readRows()
    end)
end

function Dev.AhScan()
    if not ahOpen then return say("open an auction house first.") end
    if scan then return say("a scan is already running.") end
    if type(get("C_AuctionHouse.ReplicateItems")) ~= "function" then
        return say("C_AuctionHouse.ReplicateItems doesn't exist in this client.")
    end
    local v = lastVisit or {}
    scan = {
        running = true, at = time(), t0 = GetTimePreciseSec(), updates = 0,
        npc = v.npc, zone = v.zone, faction = v.faction, ruleset = v.ruleset,
        rowsBefore = call("C_AuctionHouse.GetNumReplicateItems"),
    }
    local ok, err = pcall(C_AuctionHouse.ReplicateItems)
    scan.called = ok
    if not ok then scan.err = tostring(err) end
    say("full scan asked for; waiting for data (up to " .. WAIT .. " s). Keep the auction house open.")
    local s = scan
    C_Timer.After(WAIT, function()
        if scan == s and not s.reading then
            -- No "data ready" event: did rows arrive anyway (a missed event)? Then read them.
            s.rowsAfter = call("C_AuctionHouse.GetNumReplicateItems")
            if s.updates == 0 and (s.rowsAfter or 0) > 0 then
                s.reading, s.noEvent = true, true
                s.dataS = WAIT
                return readRows()
            end
            finish(s.updates > 0 and "data kept coming for " .. WAIT .. " s (not read)"
                or ("no data within %d s (cooldown?) rows before %s, after %s"):format(WAIT,
                    tostring(s.rowsBefore), tostring(s.rowsAfter)))
        end
    end)
end

-- The browse scan --------------------------------------------------------------------------------
-- /tbdev ah browse: an empty-text browse query, paged with RequestMoreBrowseResults whenever the AH's
-- message throttle is ready (what Auctionator's "Full Scan" does when its replicate option is off).
-- One result per item (lowest price, total quantity); no long cooldown. Measures the pace: pages,
-- requests, throttle waits, time. A browse another addon runs is timed too (passive).

local browse
local QUIET = 20 -- s with no new results before a passive browse counts as finished
local STALL = 30 -- s with no answer before our own browse gives up

local function browseResults()
    local ok, results = pcall(C_AuctionHouse.GetBrowseResults)
    if not ok or type(results) ~= "table" then return 0, 0, {} end
    local items, qty = {}, 0
    for _, r in ipairs(results) do
        local id = r.itemKey and r.itemKey.itemID
        if id and not secret(id) and not secret(r.minPrice) then
            Dev.AhAdd(items, id, 1, r.minPrice) -- per-unit price already: count 1
            items[id].qty = items[id].qty - 1 + (r.totalQuantity or 0)
            qty = qty + (r.totalQuantity or 0)
        end
    end
    return #results, qty, items
end

local function finishBrowse(note)
    local b = browse
    browse = nil
    local n, qty, items = browseResults()
    -- Closing the AH empties the browse list before AUCTION_HOUSE_CLOSED arrives: use the last page's copy.
    if n == 0 and b.snap then n, qty, items = b.snap.n, b.snap.qty, b.snap.items end
    b.snap = nil
    local distinct = 0
    for _ in pairs(items) do distinct = distinct + 1 end
    b.results, b.qty, b.distinct = n, qty, distinct
    b.seconds = math.floor(((b.lastAt or GetTimePreciseSec()) - b.t0) * 10 + 0.5) / 10
    b.full = call("C_AuctionHouse.HasFullBrowseResults")
    b.items = Dev.AhItemsString(items)
    b.note = note
    local p = store()
    p.browses = p.browses or {}
    push(p.browses, b, MAX_SCANS)
    say(("browse %s: %d results (%d items), %d pages in %.1f s. /tbdev ah for the report."):format(
        note, n, distinct, b.pages, b.seconds))
end

local function browseNext()
    local b = browse
    if not b or b.passive then return end
    if call("C_AuctionHouse.HasFullBrowseResults") then return finishBrowse("done") end
    if call("C_AuctionHouse.IsThrottledMessageSystemReady") then
        b.requests = b.requests + 1
        pcall(C_AuctionHouse.RequestMoreBrowseResults)
    else
        b.waiting = true -- AUCTION_HOUSE_THROTTLED_SYSTEM_READY asks again
        b.throttleWaits = b.throttleWaits + 1
    end
end

local function watchBrowse(b)
    C_Timer.After(1, function()
        if browse ~= b then return end
        local idle = GetTimePreciseSec() - (b.lastAt or b.t0)
        if b.passive and idle >= QUIET then return finishBrowse("(another addon's) quiet " .. QUIET .. " s") end
        if not b.passive and idle >= STALL then return finishBrowse("stalled " .. STALL .. " s") end
        watchBrowse(b)
    end)
end

local function newBrowse(passive)
    local v = lastVisit or {}
    browse = { at = time(), t0 = GetTimePreciseSec(), passive = passive, pages = 0, requests = passive and 0 or 1,
        throttleWaits = 0, dropped = 0, failures = 0,
        npc = v.npc, zone = v.zone, faction = v.faction, ruleset = v.ruleset }
    watchBrowse(browse)
    return browse
end

function Dev.AhBrowse()
    if not ahOpen then return say("open an auction house first.") end
    if browse then
        return say(browse.passive
            and "another addon's browse is running; it is being recorded. Keep the AH open until chat says it finished."
            or "a browse is already running.")
    end
    newBrowse(false)
    local ok, err = pcall(C_AuctionHouse.SendBrowseQuery,
        { searchString = "", sorts = {}, filters = {}, itemClassFilters = {} })
    if not ok then
        browse.err = tostring(err)
        return finishBrowse("failed to send")
    end
    say("browse scan started (paging as fast as the AH allows).")
end

local function onBrowseEvent(event)
    if event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
        if browse and browse.waiting then browse.waiting = nil; browseNext() end
        return
    end
    if event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
        if browse then browse.dropped = browse.dropped + 1 end
        return
    end
    if event == "AUCTION_HOUSE_BROWSE_FAILURE" then
        if browse then browse.failures = browse.failures + 1 end
        return
    end
    -- AUCTION_HOUSE_BROWSE_RESULTS_UPDATED / _ADDED: a page arrived.
    if not browse then
        if not ahOpen then return end
        newBrowse(true)
    end
    local b = browse
    b.pages = b.pages + 1
    local now = GetTimePreciseSec()
    if b.lastAt then
        local gap = now - b.lastAt
        b.maxGap = math.max(b.maxGap or 0, gap)
    end
    b.lastAt = now
    local n, qty, items = browseResults()
    if n > 0 then b.snap = { n = n, qty = qty, items = items } end
    if not b.passive then browseNext() end
end

-- Report -----------------------------------------------------------------------------------------

local function yes(b) return b and "yes" or "no" end

function Dev.AhReportLines(p)
    local lines = {}
    local function add(fmt, ...) lines[#lines + 1] = fmt:format(...) end
    add("Tradebook Dev AH probe, %s", date("%Y-%m-%d %H:%M"))
    add("")
    add("Visits (newest last):")
    for _, v in ipairs(p.visits or {}) do
        add("- %s  %s (NPC %s)  %s map %s at %s, %s  continent %s world %s, %s  %s %s  deposit 20 Linen 1/2/3: %s/%s/%s  Auctionator: %s",
            date("%m-%d %H:%M", v.at), v.name or "?", tostring(v.npc), v.zone or "?", tostring(v.map), tostring(v.x),
            tostring(v.y), tostring(v.continent), tostring(v.wx), tostring(v.wy), v.faction or "?", v.ruleset or "?",
            tostring(v.deposit and v.deposit[1]), tostring(v.deposit and v.deposit[2]), tostring(v.deposit and v.deposit[3]),
            yes(v.auctionator))
    end
    local v = p.visits and p.visits[#p.visits]
    if v and v.apis then
        local have, missing = {}, {}
        for _, path in ipairs(APIS) do
            if v.apis[path] then have[#have + 1] = path else missing[#missing + 1] = path end
        end
        add("")
        add("APIs present: %s", table.concat(have, ", "))
        add("APIs missing: %s", #missing > 0 and table.concat(missing, ", ") or "none")
    end
    add("")
    add("Scans (newest last):")
    for _, s in ipairs(p.scans or {}) do
        add("- %s  %s %s NPC %s %s  called: %s%s  first data %s s, data settled %s s, updates %d, rows before %s",
            date("%m-%d %H:%M:%S", s.at), s.faction or "?", s.ruleset or "?", tostring(s.npc), s.zone or "?",
            s.passive and "no (another addon's scan)" or yes(s.called),
            s.err and (" (" .. s.err .. ")") or "", tostring(s.firstDataS), tostring(s.dataS),
            s.updates or 0, tostring(s.rowsBefore))
        if s.noEvent then
            add("    (no data-ready event came; %s rows were there after %d s and were read)", tostring(s.rowsAfter), WAIT)
        end
        if s.rows then
            local st = s.stats or {}
            add("    rows %d, items %s, no buyout %s, not fully loaded %s, secret %s, failed %s; read %s s wall, %s ms CPU, +%s KB",
                s.rows, tostring(s.distinct), tostring(st.noBuyout), tostring(st.noInfo), tostring(st.secret),
                tostring(st.failed), tostring(s.readWallS), tostring(s.readCpuMs), tostring(s.memKB))
        end
        add("    %s", s.note or "")
    end
    add("")
    add("Browse scans (newest last):")
    for _, b in ipairs(p.browses or {}) do
        add("- %s  %s %s NPC %s %s  %s  %s results, %s items, qty %s, full: %s  pages %d, requests %d, throttle waits %d, "
            .. "dropped %d, failures %d, %s s (longest gap %.1f s)  %s",
            date("%m-%d %H:%M:%S", b.at), b.faction or "?", b.ruleset or "?", tostring(b.npc), b.zone or "?",
            b.passive and "another addon's" or "ours", tostring(b.results), tostring(b.distinct), tostring(b.qty),
            yes(b.full), b.pages, b.requests, b.throttleWaits, b.dropped, b.failures, tostring(b.seconds),
            b.maxGap or 0, b.err or "")
    end
    return lines
end

function Dev.AhProbe(arg)
    arg = arg or ""
    if arg == "scan" then return Dev.AhScan() end
    if arg == "browse" then return Dev.AhBrowse() end
    if arg == "clear" then
        Dev.DB().ahProbe = nil
        return say("AH probe records cleared.")
    end
    Dev.ShowText("Tradebook Dev: AH probe",
        "What the auction house gave the addon. The full records (samples, item prices) are in TradebookDevDB.ahProbe.",
        table.concat(Dev.AhReportLines(store()), "\n"))
end

if CreateFrame then
    local f = CreateFrame("Frame")
    f:RegisterEvent("AUCTION_HOUSE_SHOW")
    f:RegisterEvent("AUCTION_HOUSE_CLOSED")
    pcall(f.RegisterEvent, f, "REPLICATE_ITEM_LIST_UPDATE")
    for _, e in ipairs({ "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
        "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "AUCTION_HOUSE_BROWSE_FAILURE" }) do
        pcall(f.RegisterEvent, f, e)
    end
    f:SetScript("OnEvent", function(_, event)
        if event == "AUCTION_HOUSE_SHOW" then
            ahOpen = true
            noteVisit()
        elseif event == "AUCTION_HOUSE_CLOSED" then
            ahOpen = false
            if scan and not scan.reading then scan.closedEarly = true end
            if browse then finishBrowse("AH closed") end
        elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
            onReplicate()
        else
            onBrowseEvent(event)
        end
    end)
end

-- The minimap menu's Tests section (Minimap.lua loads after this file; same entry format as Dev.AddTest).
Dev.TESTS = Dev.TESTS or {}
Dev.TESTS[#Dev.TESTS + 1] = {
    text = "AH probe",
    tooltip = "What the auction house gives an addon (/tbdev ah). Open an auction house first.",
    run = {
        { "Full scan", "/tbdev ah scan: one ReplicateItems scan, timed", function() Dev.AhScan() end },
        { "Browse scan", "/tbdev ah browse: page through every item, as fast as the AH allows", function() Dev.AhBrowse() end },
        { "Report", "/tbdev ah: the report window", function() Dev.AhProbe("") end },
    },
}
