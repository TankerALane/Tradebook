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

-- The game's own enchant recipe type (CraftEnchant takes a target item), else nil.
local function modernEnchant(recipeID)
    local schematic = Compat.Call("C_TradeSkillUI.GetRecipeSchematic", recipeID, false)
    local enchantType = Enum and Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Enchant
    return type(schematic) == "table" and enchantType ~= nil and schematic.recipeType == enchantType
end

-- Is this recipe an enchant (cast onto an item)? Forever's are mostly classic ones: an
-- Enchanting recipe that makes no item.
function Crafting.IsEnchant(recipeID)
    local r = recipeID and ns.db.recipes[recipeID]
    if not r then return false end
    return (r.s == ENCHANTING and not r.o) or modernEnchant(recipeID)
end

local function itemOf(guid)
    local loc = guid and Compat.Call("C_Item.GetItemLocation", guid)
    if not (loc and Compat.Call("C_Item.DoesItemExist", loc)) then return nil end
    return loc
end

local function describe(loc, guid)
    return { guid = guid, link = Compat.Call("C_Item.GetItemLink", loc),
        icon = Compat.Call("C_Item.GetItemIcon", loc), equipped = loc:IsEquipmentSlot() }
end

-- Can this item take the enchant? The game's answer for its own enchant recipes; for classic
-- ones, by the slot in the recipe's name ("Enchant Bracer" goes on wrists).
local function fits(recipeID, guid, itemID, slots, modern)
    if modern then return Compat.Call("C_TradeSkillUI.IsEnchantTargetValid", recipeID, guid) == true end
    if not slots then return false end
    local _, _, _, equipLoc = Compat.Call("C_Item.GetItemInfoInstant", itemID)
    return equipLoc ~= nil and slots[equipLoc] == true
end

-- The items this enchant can go on (bags first, then what you wear): { { guid, link, icon, equipped } }.
function Crafting.EnchantTargets(recipeID)
    local out = {}
    local modern = modernEnchant(recipeID)
    local guids = modern and Compat.Call("C_TradeSkillUI.GetEnchantItems", recipeID)
    if type(guids) == "table" and #guids > 0 then
        for _, guid in ipairs(guids) do
            local loc = itemOf(guid)
            if loc then out[#out + 1] = describe(loc, guid) end
        end
    else
        local r = ns.db.recipes[recipeID]
        local slots = ns.Recipes.EnchantSlots(r and r.n)
        local function try(loc)
            if not Compat.Call("C_Item.DoesItemExist", loc) then return end
            local guid = Compat.Call("C_Item.GetItemGUID", loc)
            local itemID = Compat.Call("C_Item.GetItemID", loc)
            if guid and itemID and fits(recipeID, guid, itemID, slots, modern) then out[#out + 1] = describe(loc, guid) end
        end
        for bag = 0, NUM_BAG_SLOTS or 4 do
            for slot = 1, Compat.Call("C_Container.GetContainerNumSlots", bag) or 0 do
                try(ItemLocation:CreateFromBagAndSlot(bag, slot))
            end
        end
        for slot = 1, 18 do try(ItemLocation:CreateFromEquipmentSlot(slot)) end
    end
    table.sort(out, function(a, b)
        if a.equipped ~= b.equipped then return not a.equipped end -- bags first
        return tostring(a.link) < tostring(b.link)
    end)
    return out
end

function Crafting.SetEnchantTarget(recipeID, guid)
    targets[recipeID] = guid
end

-- The chosen item, if it's still there: guid, link, icon.
function Crafting.EnchantTarget(recipeID)
    local guid = targets[recipeID]
    local loc = itemOf(guid)
    if not loc then
        targets[recipeID] = nil
        return nil
    end
    return guid, Compat.Call("C_Item.GetItemLink", loc), Compat.Call("C_Item.GetItemIcon", loc)
end

-- One cast onto the chosen item (from a click). The game's own enchant recipes take the item
-- (and may repeat the batch); a classic one gives the targeting cursor, which is pointed at the
-- item the way clicking it would (the item in your bags, or on your character).
-- How many more the game itself still means to cast (its own repeat count).
local function recasts()
    local n = Compat.Call("C_TradeSkillUI.GetRemainingRecasts")
    return type(n) == "number" and n or nil
end

-- What happened in the last enchant batches (saved for checking it in game; never sent).
local function note(e)
    if not ns.db then return end
    ns.db.enchantCheck = ns.db.enchantCheck or {}
    table.insert(ns.db.enchantCheck, 1, e)
    while #ns.db.enchantCheck > 20 do table.remove(ns.db.enchantCheck) end
end

-- How long the game may take to start the next enchant of a batch (the "Replace enchant?"
-- question and the server's reply come in between) before Craft offers "Next".
local NEXT_WAIT = 6

local function castEnchant(recipeID, times)
    local loc = itemOf(targets[recipeID])
    if not loc then return false end
    local b = Crafting.batch
    local classic = b and b.classic and not modernEnchant(recipeID)
    if classic or type(C_TradeSkillUI) ~= "table" or type(C_TradeSkillUI.CraftEnchant) ~= "function" then
        Compat.Call("C_TradeSkillUI.CraftRecipe", recipeID, 1)
    else
        -- The whole quantity: the game repeats it, like Craft All in other professions.
        Compat.Call("C_TradeSkillUI.CraftEnchant", recipeID, times, nil, loc)
        if b and not b.started then
            -- Nothing at all after a while (no cast, no question): this client can't; the
            -- next click casts the classic way.
            C_Timer.After(NEXT_WAIT, function()
                if Crafting.batch ~= b or b.started then return end
                if Compat.Call("SpellIsTargeting") then Compat.Call("SpellStopTargeting") end
                b.classic, b.waiting = true, true
                note({ at = GetServerTime(), event = "no cast: one per click" })
                ns.Print(L.ENCHANT_SINGLE)
                ns.Fire("CRAFT_PROGRESS", b.recipeID, b.left, false)
            end)
        end
    end
    if Compat.Call("SpellIsTargeting") then
        if loc:IsEquipmentSlot() then
            Compat.Call("PickupInventoryItem", loc:GetEquipmentSlot())
        else
            Compat.Call("C_Container.PickupContainerItem", loc:GetBagAndSlot())
        end
        if Compat.Call("SpellIsTargeting") then Compat.Call("SpellStopTargeting") end
    end
    return true
end

-- Must be called directly from a button's OnClick.
function Crafting.Craft(recipeID, times)
    if ns.fake then return false end -- /tb fake: never craft
    local b = Crafting.batch
    if b and b.waiting and b.recipeID == recipeID then
        -- An enchant batch waiting for a click: ask for all that's left again.
        b.waiting = false
        if not castEnchant(recipeID, b.left) then
            b.waiting = true
            return false
        end
        ns.Fire("CRAFT_PROGRESS", recipeID, b.left, false)
        return true, b.left
    end
    local state, max = Crafting.State(recipeID)
    if state ~= "ok" then return false end
    times = math.max(1, math.min(tonumber(times) or 1, max))
    if Crafting.IsEnchant(recipeID) and Crafting.EnchantTarget(recipeID) then
        -- The batch first: the game asks "Replace enchant?" during the cast itself.
        Crafting.batch = { recipeID = recipeID, left = times, enchant = true }
        if not castEnchant(recipeID, times) then
            Crafting.batch = nil
            return false
        end
        ns.Debug("enchant", recipeID, times)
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
    if b.enchant then note({ at = GetServerTime(), event = "enchanted", left = b.left, recasts = recasts() }) end
    if b.left <= 0 then Crafting.batch = nil end
    ns.Fire("CRAFT_PROGRESS", b.recipeID, math.max(0, b.left), false)
    -- An enchant batch: if the game doesn't start the next one by itself, wait for a click.
    if b.enchant and b.left > 0 then
        local done = b.left
        C_Timer.After(b.classic and 0.5 or NEXT_WAIT, function()
            if Crafting.batch == b and b.left == done and not b.casting and not b.waiting then
                note({ at = GetServerTime(), event = "stopped: Next", left = b.left })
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
    b.started = true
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
local function same(a, b)
    local function norm(s) return (tostring(s or ""):lower():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("%s+", " ")) end
    return a ~= nil and norm(a) ~= "" and norm(a) == norm(b)
end

-- REPLACE_ENCHANT (an enchant cast onto an item) and REPLACE_TRADESKILL_ENCHANT (CraftEnchant,
-- from the profession) ask the same question; each has its own popup and its own Yes.
local ANSWERS = {
    REPLACE_ENCHANT = { popup = "REPLACE_ENCHANT", api = "ReplaceEnchant" },
    REPLACE_TRADESKILL_ENCHANT = { popup = "REPLACE_TRADESKILL_ENCHANT", api = "ReplaceTradeskillEnchant" },
}

local function onReplaceEnchant(event, existing, replacement)
    local b = Crafting.batch
    if b and b.enchant then b.started = true end
    local e = { at = GetServerTime(), event = event, existing = existing, replacement = replacement,
        batch = (b and b.enchant) and true or false }
    note(e)
    if not e.batch or not same(existing, replacement) then return end
    local answer = ANSWERS[event]
    e.recasts = recasts()
    -- A frame later, through the dialog's own Yes button: the same as clicking it (answering
    -- inside the event, before the dialog was up, ended the game's repeat after that enchant).
    C_Timer.After(0, function()
        local dialog = StaticPopup_FindVisible and StaticPopup_FindVisible(answer.popup)
        local yes = dialog and ((dialog.GetButton1 and dialog:GetButton1()) or dialog.button1)
        if yes and yes:IsShown() then
            yes:Click()
            e.result = "clicked Yes"
        else
            local fn = (C_Item and C_Item[answer.api]) or _G[answer.api]
            if type(fn) ~= "function" then
                e.result = "no API"
                return
            end
            local ok, err = pcall(fn)
            e.result = ok and "yes" or tostring(err)
            StaticPopup_Hide(answer.popup)
        end
        e.recastsAfter = recasts()
    end)
end

ns.On("ADDON_ACTION_BLOCKED", function(_, addon, fn)
    if addon == "Tradebook" then note({ at = GetServerTime(), blocked = tostring(fn) }) end
end)
ns.On("ADDON_ACTION_FORBIDDEN", function(_, addon, fn)
    if addon == "Tradebook" then note({ at = GetServerTime(), forbidden = tostring(fn) }) end
end)

-- The "Tradebook: Craft / Next" key binding (Bindings.xml): the Craft button of the recipe
-- shown, so a key press does what clicking it does.
function Crafting.KeyPress()
    local view = ns.UI and ns.UI.views and ns.UI.views.profession
    local pane = view and view.details
    local button = pane and pane.craft
    if button and button:IsVisible() and button:IsEnabled() then button:Click() end
end
Tradebook_CraftKey = Crafting.KeyPress

ns.On("UNIT_SPELLCAST_SUCCEEDED", onSucceeded)
ns.On("UNIT_SPELLCAST_START", onStart)
ns.On("REPLACE_ENCHANT", onReplaceEnchant)
ns.On("REPLACE_TRADESKILL_ENCHANT", onReplaceEnchant)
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
