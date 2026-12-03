-- Core/Cooldowns.lua
-- Profession cooldowns (transmutes, Mooncloth, Salt Shaker...) for every character: when each
-- is ready again. Which recipes and items have one comes from Forever's game data
-- (Data/Cooldowns.lua); when a character's is ready comes from what Tradebook sees:
--   * a cast it saw (the recipe or the item's spell): ready after the cooldown's length;
--   * the game's own timer: the recipe's (C_TradeSkillUI.GetRecipeCooldown, while that
--     profession is open; nothing = ready) and the item's (C_Container.GetItemCooldown).
-- A character's are only known from its own logins, so an alt's stays as last seen; the ready
-- time doesn't move, so the countdown is still right.
--
-- Saved per character: c.cooldowns = { [group] = { at = server time ready (0 = ready),
-- id = recipe or item last used } }. A group is a cooldown shared by several recipes: "c310"
-- (the game's category: every transmute), "r<recipeID>" (its own) or "i<itemID>" (an item).
-- No entry: not checked yet (open the profession once).
-- Everything above Cooldowns.Start is PURE (tests/run.lua).

local _, ns = ...
local L = ns.L

local Cooldowns = {}
ns.Cooldowns = Cooldowns

-- PURE. The group of a recipe with a cooldown, else nil.
function Cooldowns.GroupOf(recipeID)
    local d = ns.CooldownRecipes and ns.CooldownRecipes[recipeID]
    if not d then return nil end
    if (d[2] or 0) > 0 then return "c" .. d[2] end
    return "r" .. recipeID
end

-- PURE. The group and length of whatever a spell cast starts: a recipe, or a cooldown item's
-- spell. Returns group, seconds, id (recipe or item).
function Cooldowns.FromSpell(spellID)
    local d = ns.CooldownRecipes and ns.CooldownRecipes[spellID]
    if d then return Cooldowns.GroupOf(spellID), d[1], spellID end
    for itemID, e in pairs(ns.CooldownItems or {}) do
        if e[1] == spellID then return "i" .. itemID, e[2], itemID end
    end
    return nil
end

-- PURE. The groups a character has: from the recipes it knows and the cooldown items in its
-- bags or bank. { [group] = { recipeID = one it knows (the longest cooldown), itemID } }.
function Cooldowns.GroupsOf(c)
    local out = {}
    for _, prof in pairs(c and c.professions or {}) do
        for id in pairs(prof.recipes or {}) do
            local g = Cooldowns.GroupOf(id)
            if g then
                local e = out[g]
                if not e or ns.CooldownRecipes[id][1] > ns.CooldownRecipes[e.recipeID][1] then
                    out[g] = { recipeID = id }
                end
            end
        end
    end
    for itemID in pairs(ns.CooldownItems or {}) do
        if ((c and c.bags and c.bags[itemID]) or 0) + ((c and c.bank and c.bank[itemID]) or 0) > 0 then
            out["i" .. itemID] = { itemID = itemID }
        end
    end
    return out
end

-- PURE. Group g of character c is ready at `at` (server time; 0 = ready now). id: what was used.
function Cooldowns.Set(c, g, at, id)
    c.cooldowns = c.cooldowns or {}
    local old = c.cooldowns[g]
    c.cooldowns[g] = { at = at, id = id or (old and old.id) }
end

-- PURE. Seconds until a character's cooldown for a recipe is over: 0 ready, nil when the
-- recipe has none or it wasn't checked yet.
function Cooldowns.Left(c, recipeID, now)
    local g = Cooldowns.GroupOf(recipeID)
    local e = g and c and c.cooldowns and c.cooldowns[g]
    if not e then return nil end
    return math.max(0, (e.at or 0) - now)
end

local function entry(key, c, g, info, now)
    local saved = c.cooldowns and c.cooldowns[g]
    local recipeID = info.recipeID
    if saved and saved.id and ns.CooldownRecipes and ns.CooldownRecipes[saved.id] then recipeID = saved.id end
    local left = saved and math.max(0, (saved.at or 0) - now) or nil
    return { key = key, group = g, recipeID = recipeID, itemID = info.itemID,
        at = saved and saved.at or nil, left = left, ready = left == 0, known = saved ~= nil }
end

-- Ready first, then the soonest; not checked yet last.
local function sort(list)
    table.sort(list, function(a, b)
        if a.known ~= b.known then return a.known end
        if (a.left or 0) ~= (b.left or 0) then return (a.left or 0) < (b.left or 0) end
        if a.key ~= b.key then return tostring(a.key) < tostring(b.key) end
        return a.group < b.group
    end)
    return list
end

-- PURE. One character's cooldowns: { { key, group, recipeID, itemID, at, left, ready, known } }.
function Cooldowns.ForCharacter(c, now)
    local out = {}
    for g, info in pairs(Cooldowns.GroupsOf(c)) do out[#out + 1] = entry(c.key, c, g, info, now) end
    return sort(out)
end

-- PURE. Every character's cooldowns (hidden characters and the other faction's left out, as
-- everywhere else).
function Cooldowns.All(db, now, viewerKey)
    local out = {}
    for key, c in pairs(db.characters or {}) do
        if not c.hidden and ns.Characters.SameSide(db, c, viewerKey) then
            for g, info in pairs(Cooldowns.GroupsOf(c)) do out[#out + 1] = entry(key, c, g, info, now) end
        end
    end
    return sort(out)
end

-- PURE. How many are ready.
function Cooldowns.ReadyCount(list)
    local n = 0
    for _, e in ipairs(list) do if e.ready then n = n + 1 end end
    return n
end

-- PURE. "1d 4h", "6h 10m", "25m" (rounded up to the minute, so it never says 0m too early).
function Cooldowns.Short(secs)
    local mins = math.ceil(math.max(0, secs) / 60)
    local d, h, m = math.floor(mins / 1440), math.floor(mins % 1440 / 60), mins % 60
    if d > 0 then return L.CD_SHORT_DH:format(d, h) end
    if h > 0 then return L.CD_SHORT_HM:format(h, m) end
    return L.CD_SHORT_M:format(math.max(1, m))
end

local function plural(n, one, many) return (n == 1 and one or many):format(n) end

-- PURE. "1 day 4 hours", "6 hours 10 minutes", "25 minutes".
function Cooldowns.Long(secs)
    local mins = math.ceil(math.max(0, secs) / 60)
    local d, h, m = math.floor(mins / 1440), math.floor(mins % 1440 / 60), mins % 60
    if d > 0 then return plural(d, L.CD_DAY, L.CD_DAYS) .. " " .. plural(h, L.CD_HOUR, L.CD_HOURS) end
    if h > 0 then return plural(h, L.CD_HOUR, L.CD_HOURS) .. " " .. plural(m, L.CD_MINUTE, L.CD_MINUTES) end
    return plural(math.max(1, m), L.CD_MINUTE, L.CD_MINUTES)
end

-- PURE. When it's ready, in your local time: "today 23:40", "tomorrow 09:30", "Friday 21:10".
-- dateFn: date (the game's) or os.date.
function Cooldowns.AtText(at, now, dateFn)
    dateFn = dateFn or date or os.date
    local clock = dateFn("%H:%M", at)
    local day = dateFn("%Y%m%d", at)
    if day == dateFn("%Y%m%d", now) then return L.CD_TODAY:format(clock) end
    if day == dateFn("%Y%m%d", now + 86400) then return L.CD_TOMORROW:format(clock) end
    if at - now < 6 * 86400 then return dateFn("%A ", at) .. clock end
    return dateFn("%d %b ", at) .. clock
end

-- PURE. Due within `within` seconds (not ready yet).
function Cooldowns.Soon(list, within)
    local out = {}
    for _, e in ipairs(list) do
        if e.known and not e.ready and e.left <= within then out[#out + 1] = e end
    end
    return out
end

---------------------------------------------------------------------------
-- In the game
---------------------------------------------------------------------------

local Compat = ns.Compat
local REMIND_WITHIN = 12 * 3600 -- the login reminder's "ready soon" line

local function now() return GetServerTime() end

-- A cooldown group's name: "Transmutes" for the shared transmute one, else the recipe's or
-- the item's name.
function Cooldowns.Name(e)
    if e.group == "c310" then return L.CD_TRANSMUTES end
    if e.itemID then return (Compat.ItemInfo(e.itemID)) or ("item:" .. e.itemID) end
    local r = ns.db and ns.db.recipes[e.recipeID]
    return (r and r.n) or Compat.Call("C_Spell.GetSpellName", e.recipeID) or ("spell:" .. tostring(e.recipeID))
end

-- The icon to show for one.
function Cooldowns.Icon(e)
    if e.itemID then return select(4, Compat.ItemInfo(e.itemID)) or Compat.Call("C_Item.GetItemIconByID", e.itemID) end
    local r = ns.db and ns.db.recipes[e.recipeID]
    return (r and r.i) or 134400
end

local function changed() ns.Fire("COOLDOWNS_UPDATED") end

-- A cast of a cooldown recipe or item: ready after its full length.
local function onCast(_, unit, _, spellID)
    if unit ~= "player" or not ns.char or ns.fake then return end
    local g, secs, id = Cooldowns.FromSpell(spellID)
    if not g then return end
    Cooldowns.Set(ns.char, g, now() + secs, id)
    ns.Debug("cooldown started", g, secs)
    changed()
end

-- The open profession's cooldown recipes, from the game's own timer (nothing = ready).
function Cooldowns.ReadOpenProfession()
    local c = ns.char
    if not c or ns.fake then return end
    local open = ns.Scanner.OpenProfession()
    local prof = open and c.professions[open.professionID]
    if not (prof and prof.recipes) then return end
    -- A shared group (transmutes): the recipe with the most time left decides.
    local found = {} -- [group] = { at, id }
    for id in pairs(prof.recipes) do
        local g = Cooldowns.GroupOf(id)
        if g and Compat.Call("C_TradeSkillUI.GetRecipeInfo", id) then
            local left = Compat.Call("C_TradeSkillUI.GetRecipeCooldown", id)
            local at = (type(left) == "number" and left > 0) and (now() + math.floor(left)) or 0
            if not found[g] or at > found[g].at then found[g] = { at = at, id = at > 0 and id or nil } end
        end
    end
    for g, f in pairs(found) do Cooldowns.Set(c, g, f.at, f.id) end
    if next(found) then changed() end
end

-- Cooldown items in the bags: the game's item timer.
function Cooldowns.ReadItems()
    local c = ns.char
    if not c or ns.fake then return end
    local any = false
    for itemID in pairs(ns.CooldownItems or {}) do
        if (c.bags and c.bags[itemID] or 0) > 0 then
            local start, duration = Compat.Call("C_Container.GetItemCooldown", itemID)
            if type(start) == "number" and type(duration) == "number" then
                local at = 0
                if duration > 2 and start > 0 then at = now() + math.floor(start + duration - GetTime()) end
                Cooldowns.Set(c, "i" .. itemID, at, itemID)
                any = true
            end
        end
    end
    if any then changed() end
end

-- At login: the recipes' spell timers where the game gives them (only a running one is
-- trusted; a recipe the spellbook doesn't hold may report nothing even on cooldown).
function Cooldowns.ReadSpells()
    local c = ns.char
    if not c or ns.fake then return end
    local any = false
    for g, info in pairs(Cooldowns.GroupsOf(c)) do
        if info.recipeID then
            local cd = Compat.Call("C_Spell.GetSpellCooldown", info.recipeID)
            local start, duration = 0, 0
            if type(cd) == "table" then start, duration = cd.startTime or 0, cd.duration or 0 end
            if duration > 60 and start > 0 then
                Cooldowns.Set(c, g, now() + math.floor(start + duration - GetTime()), nil)
                any = true
            end
        end
    end
    if any then changed() end
end

-- A character's first name in its class colour.
function Cooldowns.Who(key)
    local c = ns.db.characters[key]
    return Compat.ClassColor(c and c.class):WrapTextInColorCode((c and c.name) or key)
end

local function white(text) return "|cffffffff" .. text .. "|r" end

-- "ready: Transmutes on Sefaria, Salt Shaker on Thornick." and what's ready within 12 hours.
function Cooldowns.Remind()
    if not ns.db or ns.db.settings.cdRemind == false then return end
    local list = Cooldowns.All(ns.db, now(), ns.charKey)
    local ready = {}
    for _, e in ipairs(list) do
        if e.ready then ready[#ready + 1] = L.CD_ON:format(white(Cooldowns.Name(e)), Cooldowns.Who(e.key)) end
    end
    if #ready > 0 then ns.Print(L.CD_REMIND_READY:format(table.concat(ready, ", "))) end
    for _, e in ipairs(Cooldowns.Soon(list, REMIND_WITHIN)) do
        ns.Print(L.CD_REMIND_SOON:format(white(Cooldowns.Name(e)), Cooldowns.Who(e.key), Cooldowns.Short(e.left)))
    end
end

function Cooldowns.Start()
    ns.On("UNIT_SPELLCAST_SUCCEEDED", onCast)
    ns.On("TRADE_SKILL_LIST_UPDATE", function() ns.Throttle("cooldowns", 1.5, Cooldowns.ReadOpenProfession) end)
    ns.On("TRADE_SKILL_SHOW", function() ns.Throttle("cooldowns", 1.5, Cooldowns.ReadOpenProfession) end)
    ns.On("BAG_UPDATE_COOLDOWN", function() ns.Throttle("cooldownItems", 1, Cooldowns.ReadItems) end)
    ns.On("PLAYER_ENTERING_WORLD", function(_, initialLogin)
        C_Timer.After(4, function()
            Cooldowns.ReadSpells()
            Cooldowns.ReadItems()
            if initialLogin then C_Timer.After(4, Cooldowns.Remind) end
        end)
    end)
    -- The time left counts down: refresh what's on screen once a minute.
    C_Timer.NewTicker(60, function() ns.Fire("COOLDOWNS_UPDATED") end)
end
