-- Core/Crafting.lua
-- Crafting for the logged-in character. Phase 0 rules:
--   * CraftRecipe only works from a click (hardware event); timers are blocked.
--   * It silently does nothing unless that recipe's profession is open.
-- So: one CraftRecipe call per click, and the UI only enables Craft when State() says so.
--
-- Enchants onto an item you chose in Tradebook (Crafting.SetEnchantTarget): Craft casts straight
-- onto it (C_TradeSkillUI.CraftEnchant, no targeting cursor), asking the game for the whole
-- batch. While the batch runs, the game's "Replace enchant?" question is answered Yes when the
-- item's enchant is the same one (leveling: Enchant Bracer over and over); a different enchant
-- still asks you. If the game stops after one, the batch waits for your next click
-- (batch.waiting: the Craft button reads "Next (n left)"): one click per enchant, nothing else.

local _, ns = ...
local Compat, L = ns.Compat, ns.L

local Crafting = {}
ns.Crafting = Crafting

-- Can the current character craft this recipe right now?
-- Returns state ("ok", "combat", "other", "notlearned", "cooldown", "closed", "missing"), max craftable,
-- reason text.
function Crafting.State(recipeID)
    local recipe = ns.db.recipes[recipeID]
    if ns.fake then
        -- Made-up account (screenshots): look like the real thing from the fake bags; the
        -- Craft call itself does nothing (Crafting.Craft returns early).
        -- One profession counts as open (ns.fakeOpen), like a real character, so other
        -- professions show "Open <profession>".
        local mine = recipe and ns.char and ns.char.professions[recipe.s]
        if not (mine and mine.recipes[recipeID]) then return "notlearned", 0, L.CRAFT_NOT_LEARNED end
        if recipe.s ~= ns.fakeOpen then
            local def = ns.Professions.Get(recipe.s)
            return "closed", 0, L.CRAFT_NEED_OPEN:format(def and (L[def.name] or def.name) or "?")
        end
        local _, possible = ns.Reagents.Shortage(ns.db, ns.char, recipe, 1)
        if possible > 0 then return "ok", possible end
        return "missing", 0, L.CRAFT_MISSING
    end
    if not recipe then return "notlearned", 0, L.CRAFT_NOT_LEARNED end
    local prof = ns.Professions.Get(recipe.s)
    local profName = prof and (L[prof.name] or prof.name) or "?"
    local mine = ns.char and ns.char.professions[recipe.s]
    if not (mine and mine.recipes and mine.recipes[recipeID]) then
        local who = ns.Recipes.KnownBy(ns.db, recipeID)
        if #who > 0 then return "other", 0, L.CRAFT_OTHER_CHAR:format(ns.CharName(who[1])) end
        return "notlearned", 0, L.CRAFT_NOT_LEARNED
    end
    if InCombatLockdown() then return "combat", 0, L.CRAFT_COMBAT end
    local left = ns.Cooldowns.Left(ns.char, recipeID, GetServerTime())
    if left and left > 0 then return "cooldown", 0, L.CRAFT_COOLDOWN:format(ns.Cooldowns.Long(left)) end
    local open = ns.Scanner.OpenProfession()
    if not open or open.professionID ~= recipe.s then
        return "closed", 0, L.CRAFT_NEED_OPEN:format(profName)
    end
    local count = Compat.Call("C_TradeSkillUI.GetCraftableCount", recipeID) or 0
    if count <= 0 then return "missing", 0, L.CRAFT_MISSING end
    return "ok", count
end

---------------------------------------------------------------------------
-- Enchanting onto a chosen item
---------------------------------------------------------------------------

local ENCHANTING = 333
local targets = {} -- [recipeID] = item GUID (this session)

-- Is this recipe an enchant (cast onto an item)?
function Crafting.IsEnchant(recipeID)
    local r = recipeID and ns.db.recipes[recipeID]
    if not r then return false end
    local schematic = Compat.Call("C_TradeSkillUI.GetRecipeSchematic", recipeID, false)
    local enchantType = Enum and Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Enchant
    if type(schematic) == "table" and enchantType and schematic.recipeType ~= nil then
        return schematic.recipeType == enchantType
    end
    return r.s == ENCHANTING and not r.o
end

local function itemOf(guid)
    local loc = guid and Compat.Call("C_Item.GetItemLocation", guid)
    if not (loc and Compat.Call("C_Item.DoesItemExist", loc)) then return nil end
    return loc
end

-- The items this enchant can go on (bags and equipped): { { guid, link, icon } }.
function Crafting.EnchantTargets(recipeID)
    local out = {}
    local guids = Compat.Call("C_TradeSkillUI.GetEnchantItems", recipeID)
    for _, guid in ipairs(type(guids) == "table" and guids or {}) do
        local loc = itemOf(guid)
        if loc then
            out[#out + 1] = { guid = guid, link = Compat.Call("C_Item.GetItemLink", loc),
                icon = Compat.Call("C_Item.GetItemIcon", loc), equipped = loc.IsEquipmentSlot and loc:IsEquipmentSlot() }
        end
    end
    table.sort(out, function(a, b)
        if (a.equipped or false) ~= (b.equipped or false) then return not a.equipped end -- bags first
        return tostring(a.link) < tostring(b.link)
    end)
    return out
end

function Crafting.SetEnchantTarget(recipeID, guid)
    targets[recipeID] = guid
end

-- The chosen item, if it's still there and the enchant can go on it: guid, link, icon.
function Crafting.EnchantTarget(recipeID)
    local guid = targets[recipeID]
    local loc = itemOf(guid)
    if not loc then
        targets[recipeID] = nil
        return nil
    end
    local valid = Compat.Call("C_TradeSkillUI.IsEnchantTargetValid", recipeID, guid)
    if valid == false then return nil end
    return guid, Compat.Call("C_Item.GetItemLink", loc), Compat.Call("C_Item.GetItemIcon", loc)
end

-- One cast (or a batch the game may repeat) onto the chosen item.
local function castEnchant(recipeID, times)
    local guid = Crafting.EnchantTarget(recipeID)
    local loc = itemOf(guid)
    if not loc then return false end
    Compat.Call("C_TradeSkillUI.CraftEnchant", recipeID, times, nil, loc)
    return true
end

-- Must be called directly from a button's OnClick.
function Crafting.Craft(recipeID, times)
    if ns.fake then return false end -- /tb fake: never craft
    local b = Crafting.batch
    if b and b.waiting and b.recipeID == recipeID then
        -- An enchant batch waiting for the next click.
        if not castEnchant(recipeID, 1) then return false end
        b.waiting = false
        ns.Fire("CRAFT_PROGRESS", recipeID, b.left, false)
        return true, b.left
    end
    local state, max = Crafting.State(recipeID)
    if state ~= "ok" then return false end
    times = math.max(1, math.min(tonumber(times) or 1, max))
    if Crafting.IsEnchant(recipeID) and Crafting.EnchantTarget(recipeID) then
        if not castEnchant(recipeID, times) then return false end
        ns.Debug("enchant", recipeID, times)
        Crafting.batch = { recipeID = recipeID, left = times, enchant = true }
        ns.Fire("CRAFT_PROGRESS", recipeID, times, false)
        return true, times
    end
    Compat.Call("C_TradeSkillUI.CraftRecipe", recipeID, times)
    ns.Debug("craft", recipeID, times)
    Crafting.batch = { recipeID = recipeID, left = times }
    ns.Fire("CRAFT_PROGRESS", recipeID, times, false)
    return true, times
end

---------------------------------------------------------------------------
-- Batch progress: how many of the last Craft / Craft All are still to come, counted down as
-- each craft finishes (UNIT_SPELLCAST_SUCCEEDED; a recipe's ID is its craft spell's ID). Fires
-- CRAFT_PROGRESS (recipeID, left, stopped): stopped when the batch ended early (interrupted,
-- out of materials), with `left` still to make.
---------------------------------------------------------------------------

function Crafting.Batch()
    return Crafting.batch
end

local function onSucceeded(_, unit, _, spellID)
    local b = Crafting.batch
    if unit ~= "player" or not b or spellID ~= b.recipeID then return end
    b.left = b.left - 1
    b.casting = false
    if b.left <= 0 then Crafting.batch = nil end
    ns.Fire("CRAFT_PROGRESS", b.recipeID, math.max(0, b.left), false)
    -- An enchant batch: if the game doesn't start the next one by itself, wait for a click.
    if b.enchant and b.left > 0 then
        C_Timer.After(1.5, function()
            if Crafting.batch == b and not b.casting and not b.waiting then
                b.waiting = true
                ns.Fire("CRAFT_PROGRESS", b.recipeID, b.left, false)
            end
        end)
    end
end

local function onStart(_, unit, _, spellID)
    local b = Crafting.batch
    if unit ~= "player" or not b or spellID ~= b.recipeID then return end
    b.casting = true
    if b.waiting then
        b.waiting = false
        ns.Fire("CRAFT_PROGRESS", b.recipeID, b.left, false)
    end
end

local function onStopped(_, unit, _, spellID)
    local b = Crafting.batch
    if unit ~= "player" or not b or spellID ~= b.recipeID then return end
    Crafting.batch = nil
    ns.Fire("CRAFT_PROGRESS", b.recipeID, b.left, true)
end

-- "Replace <enchant> with <enchant>?" during a Tradebook enchant batch: Yes when it's the same
-- enchant (only replacing it with itself). Anything else is left for you to answer.
local function onReplaceEnchant(_, existing, replacement)
    local b = Crafting.batch
    if not (b and b.enchant) or not existing or existing ~= replacement then return end
    Compat.Call("C_Item.ReplaceEnchant")
    C_Timer.After(0, function() StaticPopup_Hide("REPLACE_ENCHANT") end)
end

ns.On("UNIT_SPELLCAST_SUCCEEDED", onSucceeded)
ns.On("UNIT_SPELLCAST_START", onStart)
ns.On("REPLACE_ENCHANT", onReplaceEnchant)
ns.On("UNIT_SPELLCAST_INTERRUPTED", onStopped)
ns.On("UNIT_SPELLCAST_FAILED", onStopped)

-- Open one of the current character's professions. Must be called from a click.
function Crafting.OpenProfession(skillLineID)
    if ns.fake then
        -- Made-up account: "open" it by remembering it, so the buttons switch to Craft.
        if not (ns.char and ns.char.professions[skillLineID]) then return false end
        ns.fakeOpen = skillLineID
        ns.UI.Refresh()
        return true
    end
    if InCombatLockdown() then return false end
    if not (ns.char and ns.char.professions[skillLineID]) then return false end
    local open = ns.Scanner.OpenProfession()
    if open and open.professionID == skillLineID then return true end
    return Compat.Call("C_TradeSkillUI.OpenTradeSkill", skillLineID) == true
end

-- The craft button's action from a click: open the profession if that's all that's
-- missing, otherwise craft. Returns true if something happened.
function Crafting.Click(recipeID, times)
    local state = Crafting.State(recipeID)
    if state == "closed" then
        local r = ns.db.recipes[recipeID]
        return r ~= nil and Crafting.OpenProfession(r.s)
    end
    return Crafting.Craft(recipeID, times)
end

-- Can "Open in default window" work? Only for the current character's professions.
function Crafting.CanOpenInDefault(recipeID)
    if ns.fake then return false end
    local r = recipeID and ns.db.recipes[recipeID]
    return r ~= nil and ns.char ~= nil and ns.char.professions[r.s] ~= nil and not InCombatLockdown()
end

-- Fallback: show this recipe in the default Professions window. Call from a click.
--   * Profession not open: C_TradeSkillUI.OpenRecipe opens it and the default window
--     selects the recipe itself (seen in the Phase 0 spike).
--   * Profession already open: Blizzard defers the response until the next list
--     update, which may never come, so select it the way Blizzard's own handler does.
function Crafting.OpenInDefault(recipeID)
    if not Crafting.CanOpenInDefault(recipeID) then return false end
    local r = ns.db.recipes[recipeID]
    local open = ns.Scanner.OpenProfession()
    local f = _G.ProfessionsFrame
    ns.Takeover.UseDefault(true)
    if open and open.professionID == r.s and f and f:IsShown() and f.CraftingPage and Professions
        and Professions.GetProfessionInfo then
        local ok = pcall(function()
            if f.recipesTabID and f.SetTab then f:SetTab(f.recipesTabID) end
            local info = Professions.GetProfessionInfo()
            info.openRecipeID = recipeID
            f.CraftingPage:Init(info)
        end)
        if ok then return true end
    end
    Compat.Call("C_TradeSkillUI.OpenRecipe", recipeID)
    return true
end
