-- scripts/research/export_factions.lua
-- Part of "import npc data": which factions opened each vendor/trainer window, from Tradebook
-- Dev's notes (TradebookDevDB.sides, dev/TradebookDev/Dev.lua "Sides"), merged into
-- docs/research/npc_factions.json for the website.
--
--   luajit scripts/research/export_factions.lua <path to SavedVariables/TradebookDev.lua>
--
-- The JSON keeps, per NPC ID: { "name", "kind", "A": true when an Alliance character opened
-- it, "H": true for Horde, "npc": what UnitFactionGroup("npc") said ("Alliance", "Horde",
-- "none") }. "side" is "Both" (opened from both: neutral), "Alliance" or "Horde" (only that
-- side so far). Earlier exports are kept and only added to, so a side seen once stays seen.
-- Only NPC data is written: no character names, times or anything about the player.

local svPath = arg[1]
if not svPath then
    io.stderr:write("usage: luajit scripts/research/export_factions.lua <TradebookDev.lua>\n")
    os.exit(1)
end
local OUT = "docs/research/npc_factions.json"

local env = {}
assert(loadfile(svPath, "t", env))()
local sides = (env.TradebookDevDB or {}).sides or {}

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
for id, e in pairs(sides) do
    id = tonumber(id)
    if id then
        local k = known[id]
        if not k then
            k = {}
            known[id] = k
            added = added + 1
        end
        local wasBoth = k.A and k.H
        k.name = type(e.name) == "string" and e.name or k.name
        k.kind = e.kind or k.kind
        if e.A then k.A = true end
        if e.H then k.H = true end
        if e.npc then k.npc = e.npc end
        if not wasBoth and k.A and k.H then nowBoth = nowBoth + 1 end
    end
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
local lines = {}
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
    end
end

local out = assert(io.open(OUT, "wb"))
out:write("{\n", table.concat(lines, ",\n"), "\n}\n")
out:close()
print(("npc factions: %d NPCs (%d neutral, %d Alliance only, %d Horde only); %d new, %d now seen from both sides")
    :format(#lines, totals.Both, totals.Alliance, totals.Horde, added, nowBoth))
