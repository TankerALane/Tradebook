-- Core/Recipes.lua
-- PURE. Shared recipe cache plus the account-wide queries built on it:
-- "who can craft this?", recipe search, missing recipes, camp recipes.
--
-- db.recipes[recipeID] = {
--   s = skillLineID, n = name, c = categoryID, o = outputItemID, i = icon,
--   q1 = quantityMin, q2 = quantityMax, r = { itemID, count, itemID, count, ... },
--   camp = true|nil, x = true|nil (outside the profession's own categories, e.g. Season of Discovery),
--   t = maxTrivialLevel,
-- }

local _, ns = ...
local util = ns.util

local Recipes = {}
ns.Recipes = Recipes

-- Store or refresh one recipe in the cache. The indexes only use its name and what it makes, so
-- they're kept when those are the same (every craft reads the open profession again).
function Recipes.Store(db, recipeID, data)
    local r = db.recipes[recipeID]
    local new = not r
    r = r or {}
    local n, o = r.n, r.o
    for k, v in pairs(data) do r[k] = v end
    db.recipes[recipeID] = r
    if new or r.n ~= n or r.o ~= o then Recipes.Invalidate() end
    return r
end

-- Reagents as a list of { itemID, count }.
function Recipes.Reagents(recipe)
    local out = {}
    local r = recipe and recipe.r
    if not r then return out end
    for i = 1, #r, 2 do out[#out + 1] = { itemID = r[i], count = r[i + 1] } end
    return out
end

function Recipes.PackReagents(list)
    local r = {}
    for _, item in ipairs(list) do
        r[#r + 1] = item.itemID
        r[#r + 1] = item.count
    end
    return r
end

-- PURE. Is a recipe an extra (Season of Discovery style: under another top category than the
-- profession's own)? def: the profession (Data/Professions.lua); rootID, rootName: the recipe's top
-- category; professionName: the profession's name in the game's language. By category ID when the
-- profession's is known (any language); else by name, only in English clients (`english`), since the
-- names may differ in other languages. nil (shown) when unsure.
function Recipes.IsExtra(def, rootID, rootName, professionName, english)
    if not rootID then return nil end
    if def and def.root then return rootID ~= def.root or nil end
    if english and rootName and professionName then return rootName ~= professionName or nil end
    return nil
end

-- PURE. Re-mark saved recipes as extras or not from their saved top category (Recipes.IsExtra). Before
-- 1.18.1 the English profession name was compared with the game's category names, so in a Korean
-- client every learned Alchemy recipe was marked as an extra and hidden. Returns how many changed.
function Recipes.FixExtras(db, english)
    local changed = 0
    for _, r in pairs(db.recipes or {}) do
        local def = r.s and ns.Professions.Get(r.s)
        if def and def.root and r.c and r.c ~= 0 then
            local id, guard, rootID, rootName = r.c, 0, nil, nil
            while id and id ~= 0 and guard < 8 do
                guard = guard + 1
                local c = db.categories and db.categories[id]
                if not c then break end
                rootID, rootName = id, c.n
                id = c.p
            end
            if rootID then
                local x = Recipes.IsExtra(def, rootID, rootName, nil, english)
                if (r.x and true or nil) ~= x then
                    r.x = x
                    changed = changed + 1
                end
            end
        end
    end
    if changed > 0 then Recipes.Invalidate() end
    return changed
end

-- Is this recipe shown by default? Excludes Season of Discovery style extras.
function Recipes.IsVisible(recipe, showExtras)
    return recipe ~= nil and (showExtras or not recipe.x)
end

---------------------------------------------------------------------------
-- indexes (rebuilt lazily when the cache or characters change)
---------------------------------------------------------------------------

local index -- { byName = { {id, lname} ... }, byOutput = { [itemID] = {recipeID...} }, knownBy = {[recipeID] = {keys}} }

function Recipes.Invalidate()
    index = nil
end

local function build(db)
    index = { byName = {}, byOutput = {}, knownBy = {} }
    for id, r in pairs(db.recipes) do
        if r.n then index.byName[#index.byName + 1] = { id = id, lname = r.n:lower() } end
        if r.o then
            index.byOutput[r.o] = index.byOutput[r.o] or {}
            table.insert(index.byOutput[r.o], id)
        end
    end
    table.sort(index.byName, function(a, b) return a.lname < b.lname end)
    for key, c in pairs(db.characters) do
        for _, p in pairs(c.professions or {}) do
            for id in pairs(p.recipes or {}) do
                index.knownBy[id] = index.knownBy[id] or {}
                table.insert(index.knownBy[id], key)
            end
        end
    end
    for _, keys in pairs(index.knownBy) do table.sort(keys) end
    return index
end

local function getIndex(db)
    return index or build(db)
end

-- Keys of every saved character that knows the recipe (hidden ones excluded unless asked;
-- characters of the other faction left out: Characters.SameSide).
function Recipes.KnownBy(db, recipeID, includeHidden)
    local out = {}
    for _, key in ipairs(getIndex(db).knownBy[recipeID] or {}) do
        local c = db.characters[key]
        if c and (includeHidden or not c.hidden) and ns.Characters.SameSide(db, c, ns.charKey) then
            out[#out + 1] = key
        end
    end
    return out
end

-- Characters who have the profession but not this recipe, and how close they are to it:
-- { { key, rank, max, required, status } }, closest first. status:
--   "now"   - skill is high enough to learn it now
--   "skill" - needs (required - rank) more skill, within the current cap
--   "rank"  - needs more than the cap: train the next rank first
--   "unknown" - the recipe's required skill isn't known
function Recipes.CouldLearn(db, recipeID)
    local r = db.recipes[recipeID]
    if not r or not r.s then return {} end
    local required = ns.Sources and ns.Sources.Required(recipeID)
    local out = {}
    for key, c in pairs(db.characters) do
        local prof = not c.hidden and ns.Characters.SameSide(db, c, ns.charKey) and c.professions and c.professions[r.s]
        if prof and not (prof.recipes and prof.recipes[recipeID]) then
            local rank, max = prof.rank or 0, prof.max or 0
            local status
            if not required then status = "unknown"
            elseif rank >= required then status = "now"
            elseif required <= max then status = "skill"
            else status = "rank" end
            out[#out + 1] = { key = key, rank = rank, max = max, required = required, status = status }
        end
    end
    local order = { now = 1, skill = 2, rank = 3, unknown = 4 }
    table.sort(out, function(a, b)
        if order[a.status] ~= order[b.status] then return order[a.status] < order[b.status] end
        if a.rank ~= b.rank then return a.rank > b.rank end
        return a.key < b.key
    end)
    return out
end

-- Recipes that produce an item (for the reagent tree).
function Recipes.ProducedBy(db, itemID)
    return getIndex(db).byOutput[itemID] or {}
end

-- "Who can craft this?": search recipe names across the whole cache.
-- Returns { { id, recipe, crafters = {keys} } ... }, crafters first, then by name.
-- opts: limit, onlyKnown, skillLineID, showExtras, nameOf(itemID) for reagent names (unused if nil)
function Recipes.Search(db, query, opts)
    opts = opts or {}
    local q = util.Query(query)
    if not q then return {} end
    local out = {}
    for _, entry in ipairs(getIndex(db).byName) do
        if entry.lname:find(q, 1, true) then
            local r = db.recipes[entry.id]
            if Recipes.IsVisible(r, opts.showExtras) and (not opts.skillLineID or r.s == opts.skillLineID) then
                local crafters = Recipes.KnownBy(db, entry.id)
                if #crafters > 0 or not opts.onlyKnown then
                    out[#out + 1] = { id = entry.id, recipe = r, crafters = crafters }
                end
            end
        end
    end
    table.sort(out, function(a, b)
        local ka, kb = #a.crafters > 0, #b.crafters > 0
        if ka ~= kb then return ka end
        local sa, sb = a.recipe.n:lower():find(q, 1, true) == 1, b.recipe.n:lower():find(q, 1, true) == 1
        if sa ~= sb then return sa end
        return a.recipe.n < b.recipe.n
    end)
    if opts.limit and #out > opts.limit then
        for i = #out, opts.limit + 1, -1 do out[i] = nil end
    end
    return out
end

-- All cached recipe IDs of a profession, sorted by name.
-- PURE. The equipment slots a classic enchant goes on, from its name ("Enchant Bracer - ...",
-- "Enchant 2H Weapon - ..."): { [INVTYPE_...] = true }, or nil (not an enchant onto gear).
local ENCHANT_SLOTS = {
    { "2H Weapon", { INVTYPE_2HWEAPON = true } },
    { "Weapon", { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true,
        INVTYPE_2HWEAPON = true } },
    { "Bracer", { INVTYPE_WRIST = true } },
    { "Chest", { INVTYPE_CHEST = true, INVTYPE_ROBE = true } },
    { "Boots", { INVTYPE_FEET = true } },
    { "Gloves", { INVTYPE_HAND = true } },
    { "Cloak", { INVTYPE_CLOAK = true } },
    { "Shield", { INVTYPE_SHIELD = true } },
}
function Recipes.EnchantSlots(name)
    local part = type(name) == "string" and name:match("^Enchant (.-) %- ")
    if not part then return nil end
    for _, e in ipairs(ENCHANT_SLOTS) do
        if part == e[1] then return e[2] end
    end
    return nil
end

function Recipes.ForProfession(db, skillLineID, showExtras)
    local out = {}
    for id, r in pairs(db.recipes) do
        if r.s == skillLineID and Recipes.IsVisible(r, showExtras) then out[#out + 1] = id end
    end
    table.sort(out, function(a, b)
        local na, nb = db.recipes[a].n or "", db.recipes[b].n or ""
        if na ~= nb then return na < nb end
        return a < b
    end)
    return out
end

-- PURE. The default window's order within a category, for list items { learned, diff, t,
-- name, id }: learned first (the game lists not-learned recipes in their own block below),
-- then by colour (orange, yellow, green, grey; unknown last), then the higher-level recipe
-- first (t: the skill where it turns grey), then by name.
function Recipes.GameOrderLess(a, b)
    if (a.learned and true or false) ~= (b.learned and true or false) then return a.learned and true or false end
    local da, db = a.diff or 9, b.diff or 9
    if da ~= db then return da < db end
    local ta, tb = a.t or 0, b.t or 0
    if ta ~= tb then return ta > tb end
    if a.name ~= b.name then return (a.name or "") < (b.name or "") end
    return (a.id or 0) < (b.id or 0)
end

-- PURE. Category order: the game's (o, from the scan), categories without one after those,
-- by name.
function Recipes.CategoryLess(a, b, oa, ob)
    if oa and ob and oa ~= ob then return oa < ob end
    if (oa ~= nil) ~= (ob ~= nil) then return oa ~= nil end
    return a < b
end

-- Recipes of a profession the character hasn't learned (needs the profession scanned once).
function Recipes.Missing(db, character, skillLineID, showExtras)
    local p = character and character.professions and character.professions[skillLineID]
    if not p or not (p.scannedAt or p.quickAt) then return nil end
    local out = {}
    for _, id in ipairs(Recipes.ForProfession(db, skillLineID, showExtras)) do
        if not p.recipes[id] then out[#out + 1] = id end
    end
    return out
end

-- Every camp recipe in the cache, grouped by profession: { [skillLineID] = {recipeIDs} }.
-- charKey (optional): the current character, whose version wins when two recipes share a name.
function Recipes.Camp(db, charKey)
    -- Some campsite recipes exist once per faction with the same name (e.g. Faction Banner);
    -- show one per name: the current character's version, else one a character knows,
    -- else the lowest ID.
    local function score(id, skill)
        local mine = charKey and db.characters[charKey]
        local p = mine and mine.professions and mine.professions[skill]
        if p and p.recipes and p.recipes[id] then return 2 end
        for _, c in pairs(db.characters or {}) do
            local cp = c.professions and c.professions[skill]
            if cp and cp.recipes and cp.recipes[id] then return 1 end
        end
        return 0
    end
    local best = {} -- [skill][name] = id
    for id, r in pairs(db.recipes) do
        if r.camp and r.s then
            best[r.s] = best[r.s] or {}
            local name = r.n or ("#" .. id)
            local cur = best[r.s][name]
            if not cur then
                best[r.s][name] = id
            else
                local a, b = score(id, r.s), score(cur, r.s)
                if a > b or (a == b and id < cur) then best[r.s][name] = id end
            end
        end
    end
    local out = {}
    for skill, byName in pairs(best) do
        out[skill] = {}
        for _, id in pairs(byName) do table.insert(out[skill], id) end
        table.sort(out[skill], function(a, b) return (db.recipes[a].n or "") < (db.recipes[b].n or "") end)
    end
    return out
end
