-- scripts/research/svload.lua
-- Reads a WoW SavedVariables file as data, without running it. LuaJIT can't load a big one with
-- loadfile ("main function has more than 65536 constants": Tradebook.lua passed that limit in
-- December 2026), and reading data rather than running code is safer anyway.
--
--   local svload = dofile("scripts/research/svload.lua")
--   local env = svload(path)          -- { TradebookDB = {...}, ... }: every top-level variable
--
-- Handles what the game writes: `Name = value` lines; values are tables, strings (with \ escapes),
-- numbers, true / false / nil; table fields as ["key"] = v, [1] = v or plain v (array items, with
-- the game's "-- [n]" comments).

local byte, sub, find, char = string.byte, string.sub, string.find, string.char

local ESCAPES = { n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v",
    ["\\"] = "\\", ['"'] = '"', ["'"] = "'", ["\n"] = "\n" }

return function(path)
    local fh = assert(io.open(path, "rb"))
    local s = fh:read("*a")
    fh:close()
    local pos = 1

    local function fail(what)
        local line = select(2, sub(s, 1, pos):gsub("\n", "")) + 1
        error(("%s: %s at line %d"):format(path, what, line), 0)
    end

    -- Skip spaces and -- comments.
    local function skip()
        while true do
            local _, e = find(s, "^%s+", pos)
            if e then pos = e + 1 end
            if sub(s, pos, pos + 1) == "--" then
                local nl = find(s, "\n", pos, true)
                pos = nl and nl + 1 or #s + 1
            else
                return
            end
        end
    end

    local function readString()
        local q = sub(s, pos, pos)
        pos = pos + 1
        local parts, start = {}, pos
        while true do
            local i = find(s, "[\\" .. q .. "]", pos)
            if not i then fail("unfinished string") end
            parts[#parts + 1] = sub(s, start, i - 1)
            if sub(s, i, i) == q then
                pos = i + 1
                return table.concat(parts)
            end
            local c = sub(s, i + 1, i + 1)
            local digits = s:match("^%d%d?%d?", i + 1)
            if digits then
                parts[#parts + 1] = char(tonumber(digits))
                pos = i + 1 + #digits
            elseif ESCAPES[c] then
                parts[#parts + 1] = ESCAPES[c]
                pos = i + 2
            else
                fail("unknown escape \\" .. c)
            end
            start = pos
        end
    end

    local readValue

    local function readTable()
        pos = pos + 1 -- {
        local t, n = {}, 0
        while true do
            skip()
            local c = byte(s, pos)
            if c == 125 then -- }
                pos = pos + 1
                return t
            end
            local key
            if c == 91 then -- [
                pos = pos + 1
                skip()
                key = readValue()
                skip()
                if byte(s, pos) ~= 93 then fail("expected ]") end
                pos = pos + 1
                skip()
                if byte(s, pos) ~= 61 then fail("expected =") end
                pos = pos + 1
                skip()
                t[key] = readValue()
            else
                local name, e = s:match("^([%a_][%w_]*)%s*=()", pos)
                if name and name ~= "true" and name ~= "false" and name ~= "nil" then
                    pos = e
                    skip()
                    t[name] = readValue()
                else
                    n = n + 1
                    t[n] = readValue()
                end
            end
            skip()
            local d = byte(s, pos)
            if d == 44 or d == 59 then pos = pos + 1 -- , or ;
            elseif d ~= 125 then fail("expected , or }") end
        end
    end

    function readValue()
        local c = byte(s, pos)
        if c == 123 then return readTable() end
        if c == 34 or c == 39 then return readString() end
        local num = s:match("^-?%d+%.?%d*[eE][-+]?%d+", pos) or s:match("^-?%d+%.?%d*", pos)
            or s:match("^-?%.%d+", pos)
        if num then
            pos = pos + #num
            return tonumber(num)
        end
        for word, value in pairs({ ["true"] = true, ["false"] = false }) do
            if sub(s, pos, pos + #word - 1) == word then
                pos = pos + #word
                return value
            end
        end
        if sub(s, pos, pos + 2) == "nil" then
            pos = pos + 3
            return nil
        end
        local inf = s:match("^-?inf", pos) or s:match("^-?nan", pos)
        if inf then
            pos = pos + #inf
            return inf:find("nan") and 0 / 0 or (inf:sub(1, 1) == "-" and -math.huge or math.huge)
        end
        fail("unexpected " .. ("%q"):format(sub(s, pos, pos + 10)))
    end

    local env = {}
    while true do
        skip()
        if pos > #s then return env end
        local name, e = s:match("^([%a_][%w_]*)%s*=()", pos)
        if not name then fail("expected a variable") end
        pos = e
        skip()
        env[name] = readValue()
    end
end
