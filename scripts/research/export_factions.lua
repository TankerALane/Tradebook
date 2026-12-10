-- scripts/research/export_factions.lua
-- Part of "import npc data": which factions opened each vendor/trainer window, merged into
-- docs/research/npc_factions.json for the website. Sources:
--   Tradebook Dev's notes (TradebookDevDB.sides, dev/TradebookDev/Dev.lua "Sides"): yours.
--   Tradebook's own scans (TradebookDB.vendors/trainers[npc].sides = "A"|"H"|"AH"): yours.
--   What other players shared in game (TradebookDB.heard: reports' e.sides and
--   heard.confirmSides): a faction counts once 2+ different players report it.
--
--   luajit scripts/research/export_factions.lua <SavedVariables/TradebookDev.lua> [<SavedVariables/Tradebook.lua>]
--
-- The JSON keeps, per NPC ID: { "name", "kind", "A": true when an Alliance character opened
-- it, "H": true for Horde, "npc": what UnitFactionGroup("npc") said ("Alliance", "Horde",
-- "none"; Tradebook Dev only) }. "side" is "Both" (opened from both: neutral), "Alliance" or
-- "Horde" (only that side so far). Earlier exports are kept and only added to, so a side seen
-- once stays seen. Only NPC data is written: no character names, player hashes or times.

local devPath, tbPath = arg[1], arg[2]
if not devPath then
    io.stderr:write("usage: luajit scripts/research/export_factions.lua <TradebookDev.lua> [<Tradebook.lua>]\n")
    os.exit(1)
end
local OUT = "docs/research/npc_factions.json"
local LUA_OUT = "Tradebook/Data/NpcFactions.lua" -- the same, for the addon (Core/Locations.lua NpcUsable)

-- Read as data (scripts/research/svload.lua): loadfile fails on a big file.
local svload = dofile("scripts/research/svload.lua")
local function loadSV(path, var)
    return svload(path)[var] or {}
end

-- found[npcID] = { name, kind, A, H, npc } from every source, before merging into the file.
local found = {}
local function note(id, name, kind, a, h, npcGroup)
    id = tonumber(id)
    if not id or not (a or h) then return end
    local e = found[id] or {}
    found[id] = e
    if type(name) == "string" and name ~= "" then e.name = name end
    e.kind = e.kind or kind
    if a then e.A = true end
    if h then e.H = true end
    if npcGroup then e.npc = npcGroup end
end
local function has(code, letter) return type(code) == "string" and code:find(letter, 1, true) ~= nil end

local fromDev, fromOwn, fromPlayers = 0, 0, 0
for id, e in pairs(loadSV(devPath, "TradebookDevDB").sides or {}) do
    note(id, e.name, e.kind, e.A, e.H, e.npc)
    fromDev = fromDev + 1
end

if tbPath then
    local db = loadSV(tbPath, "TradebookDB")
    for _, kind in ipairs({ "vendor", "trainer" }) do
        for id, e in pairs(db[kind .. "s"] or {}) do
            if e.sides then
                -- e.group: what UnitFactionGroup("npc") said when you opened it ("A" / "H").
                local group = e.group == "A" and "Alliance" or e.group == "H" and "Horde" or nil
                note(id, e.name, kind, has(e.sides, "A"), has(e.sides, "H"), group)
                fromOwn = fromOwn + 1
            end
        end
    end
    -- Other players: count the different players per NPC and faction.
    local heard = db.heard or {}
    local votes = {} -- [npcID] = { name, kind, A = { [who] = true }, H = { ... } }
    local function vote(id, name, kind, who, code)
        if type(code) ~= "string" then return end
        local v = votes[id] or { A = {}, H = {} }
        votes[id] = v
        v.name = v.name or name
        v.kind = v.kind or kind
        if has(code, "A") then v.A[who] = true end
        if has(code, "H") then v.H[who] = true end
    end
    for _, kind in ipairs({ "vendor", "trainer" }) do
        for id, rec in pairs(heard[kind .. "s"] or {}) do
            for who, r in pairs(rec.reports or {}) do
                if r.e then vote(id, r.e.name, kind, who, r.e.sides) end
            end
        end
        for id, byWho in pairs((heard.confirmSides or {})[kind] or {}) do
            for who, code in pairs(byWho) do vote(id, nil, kind, who, code) end
        end
    end
    local function n(t) local c = 0 for _ in pairs(t) do c = c + 1 end return c end
    for id, v in pairs(votes) do
        local a, h = n(v.A) >= 2, n(v.H) >= 2
        if a or h then
            note(id, v.name, v.kind, a, h)
            fromPlayers = fromPlayers + 1
        end
    end
end

-- The earlier export (small hand-rolled reader for this file's own flat format).
local known = {}
local f = io.open(OUT, "r")
if f then
    local text = f:read("*a")
    f:close()
    for id, body in text:gmatch('"(%d+)":%s*(%b{})') do
        known[tonumber(id)] = {
            name = body:match('"name":%s*"(.-)"'),
            kind = body:match('"kind":%s*"(.-)"'),
            A = body:match('"A":%s*true') and true or nil,
            H = body:match('"H":%s*true') and true or nil,
            npc = body:match('"npc":%s*"(.-)"'),
        }
    end
end

local added, nowBoth = 0, 0
for id, e in pairs(found) do
    local k = known[id]
    if not k then
        k = {}
        known[id] = k
        added = added + 1
    end
    local wasBoth = k.A and k.H
    k.name = k.name or e.name -- a name once known stays (other clients report translated names)
    k.kind = k.kind or e.kind
    if e.A then k.A = true end
    if e.H then k.H = true end
    if e.npc then k.npc = e.npc end
    if not wasBoth and k.A and k.H then nowBoth = nowBoth + 1 end
end

-- Quotes, backslashes and control characters are dropped (NPC names don't need them), which
-- keeps the file readable by the simple reader above.
local function str(s)
    return '"' .. (tostring(s):gsub('[%c"\\]', "")) .. '"'
end

local ids = {}
for id in pairs(known) do ids[#ids + 1] = id end
table.sort(ids)
local totals = { Both = 0, Alliance = 0, Horde = 0 }
local lines, luaLines = {}, {}
for _, id in ipairs(ids) do
    local k = known[id]
    local side = (k.A and k.H) and "Both" or k.A and "Alliance" or k.H and "Horde" or nil
    if side then
        totals[side] = totals[side] + 1
        local parts = { '"side": ' .. str(side) }
        if k.name then parts[#parts + 1] = '"name": ' .. str(k.name) end
        if k.kind then parts[#parts + 1] = '"kind": ' .. str(k.kind) end
        if k.A then parts[#parts + 1] = '"A": true' end
        if k.H then parts[#parts + 1] = '"H": true' end
        if k.npc then parts[#parts + 1] = '"npc": ' .. str(k.npc) end
        lines[#lines + 1] = ' "' .. id .. '": {' .. table.concat(parts, ", ") .. "}"
        local g = k.npc == "Alliance" and ',g="A"' or k.npc == "Horde" and ',g="H"' or ""
        luaLines[#luaLines + 1] = ('[%d]={o="%s"%s},'):format(id, (k.A and "A" or "") .. (k.H and "H" or ""), g)
    end
end

local out = assert(io.open(OUT, "wb"))
out:write("{\n", table.concat(lines, ",\n"), "\n}\n")
out:close()

out = assert(io.open(LUA_OUT, "wb"))
out:write("-- Tradebook/Data/NpcFactions.lua\n",
    "-- GENERATED by scripts/research/export_factions.lua (\"import npc data\"); do not edit by hand.\n",
    "-- Vendors and trainers whose faction was seen in game: [npcID] = { o = which factions'\n",
    "-- characters opened it (\"A\", \"H\", \"AH\" = neutral), g = the NPC's own faction as the game\n",
    "-- reported it (\"A\" / \"H\"; absent: none or not read) }. Core/Locations.lua NpcUsable reads it.\n",
    "local _, ns = ...\n",
    "ns.NpcFactions = {\n", table.concat(luaLines, "\n"), "\n}\n")
out:close()
print(("npc factions: %d NPCs (%d neutral, %d Alliance only, %d Horde only); %d new, %d now seen from both sides")
    :format(#lines, totals.Both, totals.Alliance, totals.Horde, added, nowBoth))
print(("  from: Tradebook Dev %d, your scans %d, other players (2+ agree) %d"):format(fromDev, fromOwn, fromPlayers))
