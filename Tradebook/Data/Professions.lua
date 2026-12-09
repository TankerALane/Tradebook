-- Data/Professions.lua
-- PURE. The 12 Forever professions in tab order: crafting primaries, secondaries, then the
-- gathering professions together (the Camp tab comes after these).
-- IDs are classic skill lines (confirmed in game for 129, 165, 185, 197, 333, 356, 393).
-- gathering: grouped at the right and can be hidden from the tabs (still saved).
-- noRecipes: has no recipe window to open (Mining has smelting, so it has recipes).
-- root: the game's top recipe category for the profession (TradeSkillCategory ID, the same in every
-- language), read from scans in game (2026-12). Recipes under another top category are extras (Season
-- of Discovery's, IDs 2592-2598). Blacksmithing's isn't known yet (likely 2425): its extras are told
-- by the category name, in English clients only.

local _, ns = ...

local Professions = {}
ns.Professions = Professions

Professions.list = {
    { id = 171, root = 2424, name = "Alchemy", primary = true, icon = "Interface\\Icons\\Trade_Alchemy" },
    { id = 164, name = "Blacksmithing", primary = true, icon = "Interface\\Icons\\Trade_BlackSmithing" },
    { id = 333, root = 2427, name = "Enchanting", primary = true, icon = "Interface\\Icons\\Trade_Engraving" },
    { id = 202, root = 2428, name = "Engineering", primary = true, icon = "Interface\\Icons\\Trade_Engineering" },
    { id = 165, root = 2432, name = "Leatherworking", primary = true, icon = "Interface\\Icons\\Trade_LeatherWorking" },
    { id = 197, root = 2435, name = "Tailoring", primary = true, icon = "Interface\\Icons\\Trade_Tailoring" },
    { id = 185, root = 2426, name = "Cooking", primary = false, icon = "Interface\\Icons\\INV_Misc_Food_15" },
    { id = 129, root = 2429, name = "First Aid", primary = false, icon = "Interface\\Icons\\Spell_Holy_SealOfSacrifice" },
    { id = 356, root = 2430, name = "Fishing", primary = false, icon = "Interface\\Icons\\Trade_Fishing" },
    { id = 182, root = 2431, name = "Herbalism", primary = true, gathering = true, noRecipes = true,
        icon = "Interface\\Icons\\Trade_Herbalism" },
    { id = 186, root = 2433, name = "Mining", primary = true, gathering = true, icon = "Interface\\Icons\\Trade_Mining" },
    { id = 393, root = 2434, name = "Skinning", primary = true, gathering = true, noRecipes = true,
        icon = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01" },
}

Professions.byID = {}
for index, p in ipairs(Professions.list) do
    p.order = index
    Professions.byID[p.id] = p
end

-- Skill caps and the rank you train next when you reach them.
Professions.nextRank = { [75] = "Journeyman", [150] = "Expert", [225] = "Artisan" }

function Professions.Get(id)
    return Professions.byID[tonumber(id)]
end

function Professions.IsKnown(id)
    return Professions.byID[tonumber(id)] ~= nil
end
