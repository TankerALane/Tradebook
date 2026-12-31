-- tests/run.lua
-- Plain-Lua tests for Tradebook's pure data logic. Run from the repo root:
--   luajit tests/run.lua      (or lua5.1 tests/run.lua)
-- Loads the PURE addon files the way WoW does (addonName, ns as varargs); no WoW API needed.

local PURE_FILES = {
    "Tradebook/Core/Namespace.lua",
    "Tradebook/Locales/enUS.lua",
    "Tradebook/Data/Professions.lua",
    "Tradebook/Data/NotInForever.lua",
    "Tradebook/Data/Camp.lua",
    "Tradebook/Data/SourceData.lua",
    "Tradebook/Data/RecipeVendors.lua",
    "Tradebook/Data/RecipeItems.lua",
    "Tradebook/Data/ItemPrices.lua",
    "Tradebook/Data/VendorStacks.lua",
    "Tradebook/Data/SellPrices.lua",
    "Tradebook/Data/CommunityVendors.lua",
    "Tradebook/Data/CommunityTrainers.lua",
    "Tradebook/Data/CommunityAuctioneers.lua",
    "Tradebook/Data/NpcFactions.lua",
    "Tradebook/Data/SkillLevels.lua",
    "Tradebook/Data/Sources.lua",
    "Tradebook/Data/RankUps.lua",
    "Tradebook/Data/RankTrainers.lua",
    "Tradebook/Data/Specializations.lua",
    "Tradebook/Data/Cooldowns.lua",
    "Tradebook/Data/WebItems.lua",
    "Tradebook/Core/DB.lua",
    "Tradebook/Core/Characters.lua",
    "Tradebook/Core/TabLayout.lua",
    "Tradebook/Core/Recipes.lua",
    "Tradebook/Core/Reagents.lua",
    "Tradebook/Core/Friends.lua",
    "Tradebook/Core/Locations.lua",
    "Tradebook/Data/DisenchantBands.lua",
    "Tradebook/Data/Disenchant.lua",
    "Tradebook/Data/CommunityDisenchants.lua",
    "Tradebook/Core/Prices.lua",
    "Tradebook/Core/Auction.lua",
    "Tradebook/Core/Disenchant.lua",
    "Tradebook/Core/Trainers.lua",
    "Tradebook/Core/Merchants.lua",
    "Tradebook/Core/VendorDB.lua",
    "Tradebook/Core/Share.lua",
    "Tradebook/Core/Net.lua",
    "Tradebook/Core/PriceShare.lua",
    "Tradebook/Core/Web.lua",
    "Tradebook/Core/LookUp.lua",
    "Tradebook/Core/Cooldowns.lua",
    "Tradebook/Core/Mail.lua",
    "Tradebook/Core/Planner.lua",
    "Tradebook/Debug/FakeData.lua",
}

local function loadAddon()
    local ns = {}
    for _, path in ipairs(PURE_FILES) do
        local chunk = assert(loadfile(path))
        chunk("Tradebook", ns)
    end
    return ns
end

local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print("FAIL " .. name .. ": " .. tostring(err))
    end
end

local function eq(actual, expected, msg)
    if actual ~= expected then
        error((msg or "values differ") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
    end
end

local DAY = 86400
local NOW = 1800000000

-- A small account: two characters, a few recipes.
local function fixture(ns)
    local db = ns.DB.Migrate(nil)
    local R = ns.Recipes
    R.Store(db, 100, { s = 197, n = "Bolt of Linen Cloth", o = 2996, r = { 2589, 2 }, c = 2576 })
    R.Store(db, 101, { s = 197, n = "Linen Bag", o = 4238, r = { 2996, 3, 2320, 3 }, c = 2578 })
    R.Store(db, 102, { s = 197, n = "Frosty Vest", o = 5000, r = { 2996, 1 }, c = 2598, x = true })
    R.Store(db, 103, { s = 197, n = "Spinning Wheel", o = 279943, r = { 4470, 2, 4305, 5 }, c = 2591, camp = true })
    R.Store(db, 200, { s = 185, n = "Basic Campfire", o = 279981, r = { 4470, 1 }, c = 2714, camp = true })
    R.Store(db, 201, { s = 185, n = "Roasted Boar Meat", o = 2888, r = { 769, 1 }, c = 2632 })

    local C = ns.Characters
    local a = C.Ensure(db, "Ana-Forever")
    C.UpdateIdentity(a, { name = "Ana", second = "Forever", class = "MAGE", level = 30, playType = "normal" }, NOW)
    C.UpdateProfessions(a, { { id = 197, rank = 140, max = 150, name = "Tailoring", primary = true } }, NOW)
    C.SetRecipes(a, 197, { [100] = 3, [101] = 2 }, NOW)
    a.bags = { [2589] = 5, [2320] = 10 }
    a.bank = { [2589] = 20 }

    local b = C.Ensure(db, "Bo-Ironside")
    C.UpdateIdentity(b, { name = "Bo", second = "Ironside", class = "WARRIOR", level = 20, playType = "normal" }, NOW - 40 * DAY)
    C.UpdateProfessions(b, {
        { id = 197, rank = 75, max = 75, name = "Tailoring", primary = true },
        { id = 185, rank = 10, max = 75, name = "Cooking", primary = false },
    }, NOW - 40 * DAY)
    C.SetRecipes(b, 197, { [100] = 0, [103] = 1 }, NOW - 40 * DAY)
    C.SetRecipes(b, 185, { [200] = 0 }, NOW - 40 * DAY)
    db.account.bank = { [2320] = 4 }
    R.Invalidate()
    return db, a, b
end

local ns = loadAddon()

---------------------------------------------------------------------------
-- migration
---------------------------------------------------------------------------

test("migrate nil creates defaults", function()
    local db = ns.DB.Migrate(nil)
    eq(db.version, ns.DB.VERSION)
    eq(db.settings.replaceDefault, true)
    eq(db.settings.staleDays, 30)
    eq(type(db.characters), "table")
end)

test("migrate keeps existing data and settings", function()
    local db = ns.DB.Migrate({ version = ns.DB.VERSION, settings = { replaceDefault = false, scale = 1.2 },
        characters = { X = { key = "X" } } })
    eq(db.settings.replaceDefault, false, "setting kept")
    eq(db.settings.scale, 1.2, "scale kept")
    eq(db.settings.staleDays, 30, "missing default filled")
    eq(db.characters.X.key, "X", "character kept")
    eq(db.version, ns.DB.VERSION)
end)

test("migrate leaves newer data alone", function()
    local db = ns.DB.Migrate({ version = ns.DB.VERSION + 5, characters = { Y = {} } })
    eq(db.version, ns.DB.VERSION + 5)
    eq(db.newerVersion, ns.DB.VERSION + 5)
    eq(type(db.characters.Y), "table")
end)

test("migration v5: gathering tabs turned off become hidden tabs", function()
    local db = ns.DB.Migrate({ version = 4, settings = { showGathering = false } })
    eq(db.settings.showGathering, nil)
    local hidden = db.settings.tabLayout.shared.hidden
    eq(hidden[182], true, "Herbalism")
    eq(hidden[186], true, "Mining")
    eq(hidden[393], true, "Skinning")
    eq(hidden[171], nil, "Alchemy stays")
    local on = ns.DB.Migrate({ version = 4, settings = { showGathering = true } })
    eq(next(on.settings.tabLayout.shared and on.settings.tabLayout.shared.hidden or {}), nil)
end)

test("recipe list game order: learned, colour, higher level, name; categories by game order", function()
    local list = {
        { id = 1, name = "Zeta", learned = true, diff = 3, t = 50 },
        { id = 2, name = "Alpha", learned = true, diff = 1, t = 60 },
        { id = 3, name = "Beta", learned = true, diff = 1, t = 90 },
        { id = 4, name = "Gamma", learned = true, diff = 0, t = 40 },
        { id = 5, name = "Aaa", learned = false, diff = 0, t = 99 },
        { id = 6, name = "Delta", learned = true, t = 70 }, -- colour unknown
        { id = 7, name = "Able", learned = true, diff = 1, t = 60 },
    }
    table.sort(list, ns.Recipes.GameOrderLess)
    local ids = {}
    for i, it in ipairs(list) do ids[i] = it.id end
    eq(table.concat(ids, ","), "4,3,7,2,1,6,5")
    local cats = { "Cloth", "Bags", "Shirts", "Other" }
    local o = { Cloth = 2, Bags = 5, Shirts = 1 }
    table.sort(cats, function(a, b) return ns.Recipes.CategoryLess(a, b, o[a], o[b]) end)
    eq(table.concat(cats, ","), "Shirts,Cloth,Bags,Other")
end)

test("Fellowship Ledger friends: only the same faction when asked", function()
    local fl = { friends = { f1 = { name = "F", characters = {
        a = { name = "Ha", faction = "Horde", professions = { ["197"] = { rank = 100 } } },
        b = { name = "Al", faction = "Alliance", professions = { ["197"] = { rank = 150 } } },
        c = { name = "Old", professions = { ["197"] = { rank = 50 } } },
    } } } }
    eq(#ns.Friends.WithProfession(fl, 197), 3)
    local horde = ns.Friends.WithProfession(fl, 197, "Horde")
    eq(#horde, 2)
    eq(horde[1].name, "Ha")
    eq(horde[2].name, "Old", "no faction saved: kept")
end)

test("characters of the other faction aren't combined (unless crossFaction)", function()
    local db = ns.DB.Migrate(nil)
    db.characters.A = { key = "A", faction = "Horde", professions = { [197] = { rank = 50 } }, bags = { [2589] = 5 } }
    db.characters.B = { key = "B", faction = "Alliance", professions = { [197] = { rank = 80 } }, bags = { [2589] = 9 } }
    db.characters.C = { key = "C", faction = "Horde", professions = { [197] = { rank = 20 } }, bags = { [2589] = 1 } }
    local with = ns.Characters.WithProfession(db, 197, "A")
    eq(#with, 2)
    eq(with[1].key, "A")
    eq(ns.Characters.ProfessionCounts(db, "A")[197], 2)
    local others = ns.Reagents.OnOtherCharacters(db, 2589, "A")
    eq(#others, 1)
    eq(others[1].key, "C")
    db.settings.crossFaction = true
    eq(#ns.Characters.WithProfession(db, 197, "A"), 3)
    eq(#ns.Reagents.OnOtherCharacters(db, 2589, "A"), 2)
end)

test("tab layout: order, move, hide, per character", function()
    local TL = ns.TabLayout
    local keys = { 1, 2, 3, 4, "camp" }
    local s = {}
    local l = TL.Get(s, "A")
    eq(table.concat(TL.Order(l, keys), ","), "1,2,3,4,camp")
    assert(TL.Move(l, keys, 3, "first"))
    eq(table.concat(TL.Order(l, keys), ","), "3,1,2,4,camp")
    TL.SetHidden(l, 1, true)
    eq(table.concat(TL.Visible(l, keys), ","), "3,2,4,camp")
    eq(table.concat(TL.Visible(l, keys, 1), ","), "3,1,2,4,camp", "the open tab shows anyway")
    -- Moving right skips hidden tabs (swaps with the next visible one).
    assert(TL.Move(l, keys, 3, 1))
    eq(table.concat(TL.Visible(l, keys), ","), "2,3,4,camp")
    eq(TL.Move(l, keys, "camp", 1), false, "already last")
    assert(TL.Move(l, keys, 2, "last"))
    eq(table.concat(TL.Visible(l, keys), ","), "3,4,camp,2")
    eq(table.concat(TL.Hidden(l, keys), ","), "1")
    -- A new tab (not in the saved order) still shows up, in its usual place after the rest.
    eq(table.concat(TL.Visible(l, { 1, 2, 3, 4, 5, "camp" }), ","), "3,4,camp,2,5")
    -- Per character: a copy of the shared layout; changes stay with that character.
    TL.SetOwn(s, "B", true)
    assert(TL.HasOwn(s, "B") and not TL.HasOwn(s, "A"))
    local b = TL.Get(s, "B")
    TL.SetHidden(b, 4, true)
    eq(table.concat(TL.Visible(b, keys), ","), "3,camp,2")
    eq(table.concat(TL.Visible(TL.Get(s, "A"), keys), ","), "3,4,camp,2", "A keeps the shared one")
    TL.SetOwn(s, "B", false)
    eq(TL.Get(s, "B"), TL.Get(s, "A"), "back to shared")
    -- Hide what nobody has; show all; reset.
    eq(TL.HideUnused(l, keys, function(k) return k == 3 or k == "camp" end), 2)
    eq(table.concat(TL.Visible(l, keys), ","), "3,camp")
    TL.ShowAll(l)
    eq(#TL.Visible(l, keys), 5)
    TL.Reset(l)
    eq(table.concat(TL.Visible(l, keys), ","), "1,2,3,4,camp")
end)

test("migration v2 rescales the window scale (old 1.25 -> new 1.0)", function()
    local db = ns.DB.Migrate({ version = 1, settings = { scale = 1.25 } })
    eq(db.settings.scale, 1)
    eq(type(db.settings.tabLayout), "table", "new setting defaulted")
    eq(ns.DB.Migrate({ version = 1, settings = { scale = 1 } }).settings.scale, 0.8)
    eq(ns.DB.Migrate({ version = 2, settings = { scale = 1.25 } }).settings.scale, 1.25, "not applied twice")
end)

test("tab order: crafting, secondary, gathering last", function()
    local list = ns.Professions.list
    eq(#list, 12)
    eq(list[1].name, "Alchemy")
    eq(list[9].name, "Fishing")
    eq(list[10].gathering, true)
    eq(list[11].name, "Mining")
    eq(list[12].noRecipes, true)
    eq(ns.Characters.NextRank(75), "Journeyman")
    eq(ns.Characters.NextRank(225), "Artisan")
    eq(ns.Characters.NextRank(300), nil)
end)

test("migrate is idempotent", function()
    local db = ns.DB.Migrate(ns.DB.Migrate(nil))
    eq(db.version, ns.DB.VERSION)
end)

---------------------------------------------------------------------------
-- characters
---------------------------------------------------------------------------

test("character key and play type", function()
    eq(ns.Characters.Key("Ana", "Forever"), "Ana-Forever")
    eq(ns.Characters.Key("Ana", nil), "Ana")
    eq(ns.Characters.Key(nil, "x"), nil)
    eq(ns.Characters.PlayType(false, false), "normal")
    eq(ns.Characters.PlayType(true, false), "pvp")
    eq(ns.Characters.PlayType(false, true), "rp")
    eq(ns.Characters.PlayType(true, true), "rppvp")
    eq(ns.Characters.PlayType(nil, nil), "unknown")
end)

test("merging professions keeps recipes and drops unlearned professions", function()
    local db, a = fixture(ns)
    ns.Characters.UpdateProfessions(a, { { id = 197, rank = 145, max = 150, name = "Tailoring" },
        { id = 129, rank = 1, max = 75, name = "First Aid" } }, NOW)
    eq(a.professions[197].rank, 145)
    eq(a.professions[197].recipes[100], 3, "recipes kept after rank update")
    eq(a.professions[129].rank, 1)
    ns.Characters.UpdateProfessions(a, { { id = 129, rank = 2, max = 75 } }, NOW)
    eq(a.professions[197], nil, "unlearned profession removed")
    eq(db.characters["Ana-Forever"].professions[129].rank, 2)
end)

test("stale detection", function()
    local _, a, b = fixture(ns)
    eq(ns.Characters.IsStale(a, NOW, 30, "Ana-Forever"), false)
    eq(ns.Characters.IsStale(b, NOW, 30, "Ana-Forever"), true)
    eq(ns.Characters.IsStale(b, NOW, 60, "Ana-Forever"), false, "threshold respected")
    eq(ns.Characters.IsStale(b, NOW, 30, "Bo-Ironside"), false, "current character never stale")
    eq(ns.Characters.DaysSince(b, NOW), 40)
end)

test("list order, hide and delete", function()
    local db, _, b = fixture(ns)
    local list = ns.Characters.List(db, "Bo-Ironside")
    eq(list[1].key, "Bo-Ironside", "current first")
    b.hidden = true
    eq(#ns.Characters.List(db, "Ana-Forever"), 1, "hidden left out")
    eq(#ns.Characters.List(db, "Ana-Forever", true), 2, "hidden included on request")
    eq(ns.Characters.ProfessionCounts(db, "Ana-Forever")[197], 1, "hidden not counted")
    eq(ns.Characters.Delete(db, "Bo-Ironside"), true)
    eq(db.characters["Bo-Ironside"], nil)
    eq(ns.Characters.Delete(db, "Bo-Ironside"), false)
end)

test("profession counts and closest to rank-up", function()
    local db = fixture(ns)
    local counts = ns.Characters.ProfessionCounts(db, "Ana-Forever")
    eq(counts[197], 2)
    eq(counts[185], 1)
    eq(counts[171], nil)
    local c, gap = ns.Characters.ClosestToRankUp(db, 197, "Ana-Forever")
    eq(c.key, "Bo-Ironside", "75/75 is ready to train")
    eq(gap, 0)
end)

---------------------------------------------------------------------------
-- who can craft / search
---------------------------------------------------------------------------

test("who can craft: known by", function()
    local db = fixture(ns)
    local keys = ns.Recipes.KnownBy(db, 100)
    eq(#keys, 2)
    eq(keys[1], "Ana-Forever")
    eq(#ns.Recipes.KnownBy(db, 101), 1)
    eq(#ns.Recipes.KnownBy(db, 201), 0)
end)

test("search finds recipes, crafters first, hides extras", function()
    local db = fixture(ns)
    local res = ns.Recipes.Search(db, "  LINEN ")
    eq(#res, 2)
    eq(res[1].recipe.n, "Linen Bag", "both known; prefix match ranks first")
    eq(res[2].recipe.n, "Bolt of Linen Cloth")
    eq(#res[2].crafters, 2)
    eq(#ns.Recipes.Search(db, "frosty"), 0, "Season of Discovery hidden")
    eq(#ns.Recipes.Search(db, "frosty", { showExtras = true }), 1)
    local roast = ns.Recipes.Search(db, "boar")
    eq(#roast, 1)
    eq(#roast[1].crafters, 0, "nobody knows it")
    eq(#ns.Recipes.Search(db, "boar", { onlyKnown = true }), 0)
    eq(#ns.Recipes.Search(db, ""), 0, "empty query")
    eq(#ns.Recipes.Search(db, "a", { limit = 2 }), 2, "limit")
end)

test("search treats pattern characters literally", function()
    local db = fixture(ns)
    eq(#ns.Recipes.Search(db, "%"), 0)
    eq(#ns.Recipes.Search(db, "("), 0)
end)

test("index refreshes after a new recipe is learned", function()
    local db, a = fixture(ns)
    eq(#ns.Recipes.KnownBy(db, 201), 0)
    ns.Characters.SetRecipes(a, 185, { [201] = 0 }, NOW)
    ns.Recipes.Invalidate()
    eq(#ns.Recipes.KnownBy(db, 201), 1)
end)

test("missing recipes per character", function()
    local db, a, b = fixture(ns)
    local missing = ns.Recipes.Missing(db, a, 197)
    eq(#missing, 1, "Ana misses Spinning Wheel only (SoD hidden)")
    eq(missing[1], 103)
    eq(#ns.Recipes.Missing(db, a, 197, true), 2, "with extras")
    eq(ns.Recipes.Missing(db, a, 185), nil, "profession never scanned")
    eq(#ns.Recipes.Missing(db, b, 185), 1)
end)

test("camp recipes grouped by profession", function()
    local db = fixture(ns)
    local camp = ns.Recipes.Camp(db)
    eq(#camp[197], 1)
    eq(camp[197][1], 103)
    eq(#camp[185], 1)
    -- Same-name campsite recipes (one per faction): one row, the known one.
    db.recipes[901] = { n = db.recipes[103].n, camp = true, s = 197 }
    camp = ns.Recipes.Camp(db)
    eq(#camp[197], 1, "same-name camp recipes shown once")
    eq(camp[197][1], 103, "known version kept")
    eq(ns.Camp.IsCampCategory(2591), true)
    eq(ns.Camp.IsCampCategory(9999, "Camping"), true)
    eq(ns.Camp.IsCampCategory(9999, "Bags", 2714), true, "parent id")
    eq(ns.Camp.IsCampCategory(9999, "Bags", 1, { [1] = 197 }), true, "learned at runtime")
    eq(ns.Camp.IsCampCategory(9999, "Bags"), false)
end)

---------------------------------------------------------------------------
-- reagents
---------------------------------------------------------------------------

test("shortage math uses bags only and flags bank items", function()
    local db, a = fixture(ns)
    local list, possible = ns.Reagents.Shortage(db, a, db.recipes[100], 4) -- needs 8 linen, has 5 in bags, 20 in bank
    eq(#list, 1)
    eq(list[1].need, 8)
    eq(list[1].bags, 5)
    eq(list[1].missing, 3)
    eq(list[1].fetch, 3, "can be fetched from the bank")
    eq(possible, 2, "5 linen / 2 per craft")
end)

test("have materials except vendor items", function()
    local db, a = fixture(ns)
    local vendor = function(id) return id == 2320 end -- Coarse Thread
    a.bags = { [2996] = 7 } -- 7 bolts, no thread: Linen Bag needs 3 bolts and 3 thread
    local _, possible = ns.Reagents.Shortage(db, a, db.recipes[101], 1)
    eq(possible, 0, "thread missing")
    eq(ns.Reagents.PossibleExceptVendor(db, a, db.recipes[101], vendor), 2, "thread can be bought")
    a.bags = { [2320] = 30 }
    eq(ns.Reagents.PossibleExceptVendor(db, a, db.recipes[101], vendor), 0, "bolts still missing")
    eq(ns.Reagents.PossibleExceptVendor(db, a, db.recipes[101], function() return true end), 0,
        "only vendor materials: nothing gathered")
end)

test("vendor items: limited stock isn't always for sale", function()
    local V = ns.VendorDB
    local function rec(...) return { vendors = { ... } } end
    eq(V.AlwaysInStock(rec({ source = "community", stock = 3 })), false, "a few herbs at one vendor")
    eq(V.AlwaysInStock(rec({ source = "community", stock = 3 }, { source = "questie" })), false,
        "Questie's claim doesn't beat a window seen limited")
    eq(V.AlwaysInStock(rec({ source = "community", stock = 3 }, { source = "scanned", stock = -1 })), true,
        "unlimited somewhere else")
    eq(V.AlwaysInStock(rec({ source = "community" })), true, "no stock number: unlimited")
    eq(V.AlwaysInStock(rec({ source = "questie" })), true, "only Questie")
    eq(V.AlwaysInStock(nil), false)
end)

test("vendor prices: limited stock gives none (Lhara's 3 Liferoot at 3s)", function()
    local P, V = ns.Prices, ns.VendorDB
    local lhara = { vendors = { { source = "heard", stock = 3 } } }
    eq(P.VendorUsable(lhara, V.AlwaysInStock), false, "only a limited-stock vendor")
    eq(P.VendorUsable({ vendors = { { source = "community", stock = -1 } } }, V.AlwaysInStock), true, "thread")
    eq(P.VendorUsable(nil, V.AlwaysInStock), true, "no record: Auctionator's vendor price stands")
    -- The shopping list then buys it at the auction house, at the scanned price.
    local split = P.SplitShopping({ { itemID = 3357, missing = 20 } }, function() return { auction = 497 } end)
    eq(#split.vendor.items, 0)
    eq(split.auction.items[1].unit, 497)
    eq(split.auction.total, 9940)
end)

test("shortage with nothing", function()
    local db, _, b = fixture(ns)
    local list, possible = ns.Reagents.Shortage(db, b, db.recipes[101], 1)
    eq(possible, 0)
    eq(list[1].missing, 3)
    eq(list[2].account, 4, "account bank counted")
    eq(list[2].fetch, 3)
end)

test("other characters' counts: only those who have it, most first", function()
    local db, a, b = fixture(ns)
    b.bags = { [2589] = 3 }
    b.bank = { [2589] = 30 }
    local list = ns.Reagents.OnOtherCharacters(db, 2589, "Ana-Forever")
    eq(#list, 1, "Ana excluded as the current character")
    eq(list[1].name, "Bo")
    eq(list[1].total, 33)
    eq(list[1].bags, 3)
    eq(#ns.Reagents.OnOtherCharacters(db, 2320, "Ana-Forever"), 0, "Bo has none")
    eq(#ns.Reagents.OnOtherCharacters(db, 2589, "Bo-Ironside"), 1, "Ana has some")
    b.hidden = true
    eq(#ns.Reagents.OnOtherCharacters(db, 2589, "Ana-Forever"), 0, "hidden left out")
    eq(a.bags[2589], 5)
end)

test("shopping list totals across recipes", function()
    local db, a = fixture(ns)
    local list = ns.Reagents.ShoppingList(db, a, {
        { recipeID = 100, times = 2 }, -- 4 linen
        { recipeID = 101, times = 2 }, -- 6 bolts, 6 thread
    })
    -- linen: need 4, have 5 -> fine; bolts 2996: need 6, have 0; thread 2320: need 6, have 10
    eq(#list, 1)
    eq(list[1].itemID, 2996)
    eq(list[1].missing, 6)
    eq(#ns.Reagents.ShoppingList(db, a, {}), 0)
end)

test("reagent tree finds sub-recipes and stops on cycles", function()
    local db = fixture(ns)
    local tree = ns.Reagents.Tree(db, 101)
    eq(#tree, 2)
    eq(tree[1].itemID, 2996)
    eq(#tree[1].makers, 1, "bolt made by Tailoring")
    eq(tree[1].makers[1].recipeID, 100)
    eq(#tree[2].makers, 0)
    ns.Recipes.Store(db, 300, { s = 197, n = "Loop A", o = 1, r = { 2, 1 } })
    ns.Recipes.Store(db, 301, { s = 197, n = "Loop B", o = 2, r = { 1, 1 } })
    local loop = ns.Reagents.Tree(db, 300, 10)
    eq(#loop[1].makers, 1)
    eq(#loop[1].makers[1].children[1].makers, 0, "cycle cut")
    eq(#ns.Reagents.Tree(db, 100, 0), 0, "depth limit")
end)

---------------------------------------------------------------------------
-- bundled source data
---------------------------------------------------------------------------

test("source data loads and resolves", function()
    -- 2385 Brown Linen Vest: trainer recipe, required skill 10, thresholds 1/23/45/70 (borrowed req)
    local lines, borrowed = ns.Sources.Get(2385)
    eq(type(lines), "table")
    eq(lines[1].text, "Trainer")
    eq(lines[1].right, "33 locations")
    eq(borrowed, true)
    local req, reqBorrowed = ns.Sources.Required(2385)
    eq(req, 10)
    eq(reqBorrowed, true)
    eq(ns.Sources.Get(2387)[1].text, ns.L.SOURCE_AUTO, "auto-learned recipe")
    eq(ns.Sources.Get(-1), nil)
end)

test("difficulty from the game's own thresholds", function()
    -- 2385 Brown Linen Vest (SkillLineAbility low 45, high 70): orange 10, yellow 45, green 57, grey 70
    local t = ns.Sources.Thresholds(2385)
    eq(t[1], 45)
    eq(t[2], 57)
    eq(t[3], 70)
    eq(ns.Sources.Difficulty(2385, 44), 0)
    eq(ns.Sources.Difficulty(2385, 45), 1)
    eq(ns.Sources.Difficulty(2385, 57), 2)
    eq(ns.Sources.Difficulty(2385, 70), 3)
    eq(ns.Sources.Difficulty(-1, 10), nil)
end)

test("thresholds agree with colours the game reported", function()
    -- At Tailoring 115 the game showed Gloves of Meditation (3852) orange and
    -- Heavy Woolen Pants (3850) yellow; the old LibProfessionDB rows got both wrong.
    eq(ns.Sources.Difficulty(3852, 115), 0)
    eq(ns.Sources.Thresholds(3852)[1], 125)
    eq(ns.Sources.Difficulty(3850, 115), 1)
    for _, id in ipairs({ 3850, 3866, 3852, 8467, 3848, 3855, 8758, 6690 }) do
        assert(ns.Sources.Thresholds(id), "thresholds present for " .. id)
    end
end)

local function linesText(lines)
    local parts = {}
    for _, l in ipairs(lines) do
        parts[#parts + 1] = ns.L.SKILLUP_COLORS[l.colour + 1]:lower() .. (l.untilSkill and (" until " .. l.untilSkill) or " now")
    end
    return table.concat(parts, " / ")
end

test("skill-up lines: Gloves of Meditation at 115 and other cases", function()
    eq(linesText(ns.Sources.SkillUpLines(3852, 115, 0)), "orange until 125 / yellow until 140 / green until 155")
    eq(linesText(ns.Sources.SkillUpLines(3852, 130, 1)), "yellow until 140 / green until 155")
    eq(linesText(ns.Sources.SkillUpLines(3852, 150, 2)), "green until 155")
    eq(#ns.Sources.SkillUpLines(3852, 155, 3), 0, "grey: no section")
    eq(linesText(ns.Sources.SkillUpLines(3852, 115, nil)), "orange until 125 / yellow until 140 / green until 155",
        "colour worked out from the rank when the game's isn't known")
    eq(linesText(ns.Sources.SkillUpLines(3852, 115, 0, true)), "orange now", "thresholds the game disagreed with")
    eq(linesText(ns.Sources.SkillUpLines(-1, 50, 1)), "yellow now", "no data: game colour only")
    eq(#ns.Sources.SkillUpLines(-1, 50, nil), 0, "nothing known")
    -- Heavy Woolen Pants: yellow from 110, so at 115 the first line is yellow
    eq(linesText(ns.Sources.SkillUpLines(3850, 115, 1)), "yellow until 127 / green until 145")
end)

test("skill-up lines are right for every recipe at every skill 1-300", function()
    local checked = 0
    for id in pairs(ns.RecipeLevels) do
        for rank = 1, 300 do
            local current = ns.Sources.Difficulty(id, rank)
            local lines = ns.Sources.SkillUpLines(id, rank, current)
            if current == nil or current == 3 then
                eq(#lines, 0, "no section when grey/unknown: recipe " .. id .. " rank " .. rank)
            else
                assert(#lines > 0, "missing section: recipe " .. id .. " rank " .. rank)
                eq(lines[1].colour, current, "first line is the current colour: recipe " .. id .. " rank " .. rank)
                local last = rank
                for _, l in ipairs(lines) do
                    assert(l.untilSkill and l.untilSkill > last,
                        "until values rise above the rank: recipe " .. id .. " rank " .. rank)
                    eq(ns.Sources.Difficulty(id, l.untilSkill - 1), l.colour,
                        "colour holds until just before: recipe " .. id .. " rank " .. rank)
                    assert(ns.Sources.Difficulty(id, l.untilSkill) > l.colour,
                        "colour changes at the until value: recipe " .. id .. " rank " .. rank)
                    last = l.untilSkill
                end
                checked = checked + 1
            end
        end
    end
    assert(checked > 100000, "checked " .. checked)
end)

test("friends' professions from Fellowship Ledger data", function()
    local fl = { friends = {
        a = { name = "Sam", characters = {
            ["Grim-Stone"] = { display = "Grim Stone", class = "WARRIOR", lastSeen = 100,
                professions = { ["164"] = { name = "Blacksmithing", rank = 125, max = 150, lastAt = 200 },
                    ["186"] = { name = "Mining", rank = 140, max = 150 } } },
            ["Ivy-Leaf"] = { name = "Ivy", class = "DRUID", professions = { ["182"] = { rank = 60, max = 75 } } },
        } },
        b = { name = "Kim", characters = {
            ["Bolt-Iron"] = { display = "Bolt Iron", class = "ROGUE", professions = { [164] = { rank = 200, max = 225 } } },
            ["Nope-Nope"] = { display = "Nope", professions = "broken" },
        } },
        c = "not a table",
    } }
    local list = ns.Friends.WithProfession(fl, 164)
    eq(#list, 2)
    eq(list[1].name, "Bolt Iron", "highest rank first; numeric keys accepted")
    eq(list[1].rank, 200)
    eq(list[2].name, "Grim Stone")
    eq(list[2].max, 150)
    eq(list[2].at, 200)
    eq(list[2].friend, "Sam")
    eq(#ns.Friends.WithProfession(fl, 171), 0, "nobody has Alchemy")
    eq(#ns.Friends.WithProfession(nil, 164), 0, "Fellowship Ledger not installed")
    eq(#ns.Friends.WithProfession({ friends = 5 }, 164), 0, "unexpected shape")
end)

test("nearest vendors: closest on this continent first, then the rest", function()
    -- toWorld: area 1 and 2 on continent 0 (area 2 offset by 1000 yd), area 3 on continent 1
    local function toWorld(area, x, y)
        if area == 1 then return 0, x * 10, y * 10 end
        if area == 2 then return 0, 1000 + x * 10, y * 10 end
        if area == 3 then return 1, x * 10, y * 10 end
    end
    local here = { continent = 0, x = 500, y = 500 } -- (50, 50) in area 1
    local entries = {
        { id = 1, name = "Far", spawns = { [2] = { { 50, 50 } } } },                -- 1000 yd
        { id = 2, name = "Near", spawns = { [1] = { { 60, 50 }, { 90, 90 } } } },  -- 100 yd (best spawn)
        { id = 3, name = "Other continent", spawns = { [3] = { { 50, 50 } } } },
        { id = 4, name = "No spawns", spawns = {} },
        { id = 5, name = "Bad point", spawns = { [1] = { { -1, -1 } } } },
        { id = 6, name = "Unmapped", spawns = { [99] = { { 10, 10 } } } },
    }
    local list = ns.Locations.Nearest(entries, here, toWorld, 10)
    eq(#list, 4, "entries without valid spawns dropped")
    eq(list[1].name, "Near")
    eq(math.floor(list[1].distance + 0.5), 100)
    eq(list[1].x, 60, "nearest spawn picked")
    eq(list[2].name, "Far")
    eq(list[3].distance, nil, "no distance across continents")
    eq(#ns.Locations.Nearest(entries, here, toWorld, 2), 2, "limit")
    eq(ns.Locations.Nearest(entries, nil, toWorld, 10)[1].name, "Far", "position unknown: by name")
end)

test("faction filter and distance text", function()
    eq(ns.Locations.FriendlyTo("A", "Alliance"), true)
    eq(ns.Locations.FriendlyTo("H", "Alliance"), false)
    eq(ns.Locations.FriendlyTo("AH", "Horde"), true)
    eq(ns.Locations.FriendlyTo(nil, "Horde"), true)
    eq(ns.Locations.DistanceText(119.6), "120 yd")
    eq(ns.Locations.DistanceText(1500), "1.5k yd")
    eq(ns.Locations.DistanceText(nil), nil)
end)

test("fake data: four made-up characters, real data untouched", function()
    local real = ns.DB.Migrate(nil)
    real.recipes[2385] = { s = 197, n = "Brown Linen Vest", r = { 2996, 2 } }
    real.settings.scale = 1.1
    local before = ns.util.Count(real.recipes)
    local ensured = 0
    local db, key = ns.FakeData.Build(real, 1800000000, function(target, id, skill)
        ensured = ensured + 1
        target.recipes[id] = { s = skill, n = "Recipe " .. id, r = { 2589, 1 } }
    end)
    eq(ns.util.Count(db.characters), 4)
    eq(key, "Mirelle-Fernhollow", "Mirelle is the logged-in fake character")
    eq(db.fake, true)
    eq(ns.util.Count(real.characters), 0, "real characters untouched")
    eq(ns.util.Count(real.recipes), before, "real recipe cache untouched")
    assert(ensured > 0, "missing recipes are filled into the fake copy")
    eq(db.settings.scale, 1.1, "scale copied")
    eq(db.settings.filters.unlearned, false, "filters start at defaults")
    local aldric = db.characters["Aldric-Fernhollow"]
    assert(ns.util.Count(aldric.professions[164].recipes) > 10, "Blacksmithing recipes known")
    assert(next(aldric.bags), "bags filled")
    local stale = db.characters["Sefaria-Fernhollow"]
    eq(ns.Characters.IsStale(stale, 1800000000, 30, key), true, "one stale character for the warning")
    local friends = ns.FakeData.FriendsWith(164, 1800000000)
    eq(friends[1].name, "Grimwald Ashby")
    eq(#ns.FakeData.FriendsWith(202, 1800000000), 2, "two Engineering friends for the guide page")
    -- deterministic
    local db2 = ns.FakeData.Build(real, 1800000000, function(target, id, skill)
        target.recipes[id] = { s = skill, n = "Recipe " .. id, r = { 2589, 1 } }
    end)
    eq(ns.util.Count(db2.characters["Aldric-Fernhollow"].bags), ns.util.Count(aldric.bags), "same seed, same data")
end)

test("how a recipe is learned, and learnable now", function()
    -- 2385 Brown Linen Vest: trainer recipe, required 10; 2387: learned with the profession
    local k = ns.Sources.Kinds(2385)
    eq(k.trainer, true)
    eq(k.recipe, false)
    eq(ns.Sources.Kinds(2387).auto, true)
    eq(ns.Sources.Kinds(-1), nil)
    local vendorRecipe
    for id, s in pairs(ns.SourceData) do if s.v and not s.t then vendorRecipe = id break end end
    eq(ns.Sources.Kinds(vendorRecipe).recipe, true, "vendor-sold recipe item")
    -- vendor / drop kinds: Ice Deflector (3957) is sold; a world-drop recipe drops
    eq(ns.Sources.Kinds(3957).vendor, true)
    local dropped
    for id, d in pairs(ns.RecipeDrops) do if d.w then dropped = id break end end
    eq(ns.Sources.Kinds(dropped).drop, true)
    eq(ns.Sources.Kinds(dropped).recipe, true)
    eq(ns.Sources.Learnable(2385, 9), false)
    eq(ns.Sources.Learnable(2385, 10), true)
    eq(ns.Sources.Learnable(2385, nil), nil)
    eq(ns.Sources.Learnable(-1, 100), nil, "unknown required skill")
end)

test("migration v3 clears old threshold mismatches", function()
    local db = ns.DB.Migrate({ version = 2, badThresholds = { [3852] = true } })
    eq(next(db.badThresholds), nil)
end)

test("vendor and drop names are capped with a count", function()
    local found
    for id, s in pairs(ns.SourceData) do
        if s.d and s.dn and s.dn > 3 and not ns.RecipeVendors[id] and not ns.RecipeDrops[id] then found = id break end
    end
    local lines = ns.Sources.Get(found)
    local text
    for _, l in ipairs(lines) do if l.text:find("^Drop") then text = l.text end end
    assert(text and text:find("more%)"), "drop line shows the remaining count: " .. tostring(text))
end)

test("Forever-checked recipe vendors replace the classic ones", function()
    -- 6417 Dig Rat Stew: classic says vendors; in Forever it's a quest reward (862).
    local conf, unconf = ns.Sources.Vendors(6417)
    eq(#conf + #unconf, 0, "no vendor")
    eq(ns.Sources.Raw(6417).q[1], 862)
    eq(ns.Sources.Kinds(6417).recipe, true, "still learned from a recipe item")
    -- 20853 Corehound Boots: one source (Lokhtos Darkbargainer 12944), unconfirmed.
    conf, unconf = ns.Sources.Vendors(20853)
    eq(#conf, 0)
    eq(unconf[1], 12944)
    local lines = ns.Sources.Get(20853)
    local found
    for _, l in ipairs(lines) do if l.text:find("Lokhtos") then found = l.text end end
    assert(found and found:find("unconfirmed"), tostring(found))
    -- 28327 Steam Tonk Controller: seen in Gelvas Grimegate's window (14828), so confirmed.
    conf = ns.Sources.Vendors(28327)
    eq(conf[1], 14828)
    -- 24846 Spitfire Bracers: not in Forever yet, no vendor.
    eq(ns.Sources.Raw(24846).x, 1)
    eq(ns.Sources.Get(24846)[1].text, ns.L.SOURCE_NOT_YET)
    -- 7776 Enchant Chest - Lesser Intellect: Kithas doesn't sell it (seen in game).
    conf, unconf = ns.Sources.Vendors(7776)
    eq(#conf + #unconf, 0)
    eq(ns.Sources.Get(7776)[1].text, ns.L.SOURCE_NO_VENDOR)
    -- 3957 Ice Deflector: adds the Forever vendor Super-Seller 680 (12246), confirmed.
    conf = ns.Sources.Vendors(3957)
    local has = false
    for _, id in ipairs(conf) do if id == 12246 then has = true end end
    eq(has, true)
end)

test("Merchant's Favor recipes: cost, camp reputation by faction, skill", function()
    -- 1254966 Mystic Rugged Armor Kit: Pawani / Daniel Stitchsong, 90 Favor, Honored, skill 235.
    local conf = ns.Sources.Vendors(1254966, true)
    eq(table.concat(conf, ","), "248201,256734")
    local h = ns.Sources.Purchase(1254966, "Horde")
    eq(h.favor, 90)
    eq(h.factionID, 2587, "Durotar Supply and Logistics")
    eq(h.standing, 5, "Honored")
    eq(ns.Sources.Purchase(1254966, "Alliance").factionID, 2586, "Azeroth Commerce Authority")
    eq(ns.Sources.FactionName(2587), "Durotar Supply and Logistics")
    eq(ns.Sources.Required(1254966), 235)
    -- Gnomish Army Knife: QuestieDB said Fizzlefuse; his window (seen in game) doesn't have it.
    local c2, u2 = ns.Sources.Vendors(1266924, true)
    eq(#c2 + #u2, 0)
    -- Plans: Cracked Blacksmith Hammer: seen at Gor'mak, so confirmed (and his Alliance twin).
    eq(table.concat(ns.Sources.Vendors(1317962, true), ","), "248197,256730")
end)

test("deep dive: drops with chances, world drops, not in Forever", function()
    local S = ns.Sources
    -- a recipe with recorded loot counts: chance and sample, highest first
    local withChance
    for id, d in pairs(ns.RecipeDrops) do
        if d.n and d.n[1][4] > 0 and #d.n > 1 then withChance = id break end
    end
    assert(withChance, "some recipe has recorded loot counts")
    local drops = S.Drops(withChance)
    assert(drops[1].chance >= drops[2].chance, "highest chance first")
    assert(drops[1].loots > 0)
    -- a world drop shows its level range
    local world
    for id, d in pairs(ns.RecipeDrops) do if d.w then world = id break end end
    local found
    for _, l in ipairs(S.Get(world)) do if l.text:find("^World drop") then found = true end end
    eq(found, true)
    -- Soul Vessel (431362): a Season of Discovery leftover
    eq(S.Get(431362)[1].text, ns.L.SOURCE_NOT_IN_FOREVER)
    -- a recipe only known from drops counts as learned from a recipe item
    local onlyDrops
    for id in pairs(ns.RecipeDrops) do
        if not ns.SourceData[id] and not ns.RecipeVendors[id] then onlyDrops = id break end
    end
    if onlyDrops then eq(S.Kinds(onlyDrops).recipe, true) end
end)

test("vendor windows: merging visits", function()
    local M = ns.Merchants
    local e = M.Merge(nil, "Kithas", { [7793] = -1, [7776] = 1 }, 100)
    eq(e.ever[7776], true)
    eq(e.limited[7776], true, "stock 1 is limited")
    eq(e.limited[7793], nil, "-1 is unlimited")
    e = M.Merge(e, "Kithas", { [7793] = -1 }, 200)
    eq(e.recipes[7776], nil, "sold out on the second visit")
    eq(e.ever[7776], true, "still seen selling it once")
    eq(e.limited[7776], true)
    eq(e.seenAt, 200)
    -- prices: kept per recipe, updated when listed again
    e = M.Merge(e, "Kithas", { [7793] = -1 }, 300, { [7793] = 450 })
    eq(e.prices[7793], 450)
    e = M.Merge(e, "Kithas", { [7793] = -1 }, 400)
    eq(e.prices[7793], 450, "kept when a visit has no price")
    -- the game's buy price for recipe items (Smoked Sagefish 5s)
    eq(ns.RecipeItemPrice[21099], 500)
end)

test("vendor windows: seen vendors confirm, missing ones are noted", function()
    local S = ns.Sources
    -- 10 confirmed, 20 unconfirmed but seen selling it, 30 seen selling it and not in the data,
    -- 40 unconfirmed and visited without it (never seen selling it).
    local seen = { [20] = { ever = true }, [30] = { ever = true, limited = true } }
    local visits = { [20] = { sells = true, ever = true }, [30] = { sells = true, ever = true, limited = true },
        [40] = { sells = false, ever = false } }
    local conf, unconf, notes = S.MergeSeen({ 10 }, { 20, 40 }, seen, function(npc) return visits[npc] end)
    eq(table.concat(conf, ","), "10,20,30")
    eq(table.concat(unconf, ","), "40")
    eq(notes[30].limited, true)
    eq(notes[40].missing, true)
    eq(notes[10].missing, false, "never visited")
end)

test("vendor items: search finds the nearest vendor that sells it", function()
    local M = ns.Merchants
    local vendors = {
        [1] = { name = "Far Vendor", items = { [159] = { n = "Refreshing Spring Water", p = 25, s = -1 } },
            loc = { m = 1, x = 10, y = 10, c = 1, wx = 1000, wy = 0 } },
        [2] = { name = "Near Vendor", items = { [159] = { n = "Refreshing Spring Water", p = 25, s = -1 },
            [2320] = { n = "Coarse Thread", p = 10, s = -1 } }, loc = { m = 1, x = 50, y = 50, c = 1, wx = 10, wy = 0 } },
        [3] = { name = "Other Continent", items = { [159] = { n = "Refreshing Spring Water", p = 25, s = -1 } },
            loc = { m = 2, x = 1, y = 1, c = 0, wx = 0, wy = 0 } },
    }
    local pos = { c = 1, wx = 0, wy = 0 }
    local rows = M.Search(vendors, "spring", pos)
    eq(#rows, 1, "one row per item")
    eq(rows[1].vendor, "Near Vendor")
    eq(rows[1].others, 2)
    eq(math.floor(rows[1].distance), 10)
    eq(M.Distance(vendors[3].loc, pos), nil, "different continent")
    eq(#M.Search(vendors, "thread", nil), 1, "works without a position")
    eq(#M.Search(vendors, "", pos), 0)
end)

test("vendor database: sources merge, scanned first", function()
    local V = ns.VendorDB
    local items = {}
    V.AddSaved(items, { [10] = { name = "Mine", loc = { m = 1, x = 1, y = 1 }, seenAt = 5,
        items = { [2320] = { n = "Coarse Thread", p = 9, s = -1 } } } }, "scanned")
    V.AddSaved(items, { [10] = { name = "Old", items = { [2320] = { n = "Coarse Thread", p = 10, s = -1 } } },
        [11] = { name = "Theirs", items = { [2320] = { n = "Coarse Thread", p = 10, s = -1 } } } }, "community")
    V.AddQuestie(items, { { itemID = 2320, name = "Coarse Thread", vendors = { 10, 11, 12, 214098 } } }, { [2320] = 10 })
    local rec = items[2320]
    eq(rec.vendors[214098], nil, "an NPC that isn't in Forever is left out")
    eq(rec.vendors[10].source, "scanned")
    eq(rec.vendors[10].price, 9, "your price wins")
    eq(rec.vendors[11].source, "community")
    eq(rec.vendors[12].source, "questie")
    eq(rec.vendors[12].price, 10, "game data price")
    eq(rec.vendors[12].priceSeen, false)
    -- a vendor whose window was read and didn't have the item: Questie's claim is dropped
    local it2 = {}
    V.AddSaved(it2, { [6028] = { name = "Burkrum", items = { [2448] = { n = "Heavy Mithril Gauntlet", p = 1, s = -1 } } } },
        "community")
    local q = { { itemID = 3030, name = "Razor Arrow", vendors = { 6028, 12 } },
        { itemID = 5000, name = "Limited", vendors = { 6028 } }, { itemID = 5001, name = "Only Burkrum", vendors = { 6028 } } }
    V.AddQuestie(it2, q, nil, { [6028] = true }, function(id) return id == 5000 end)
    eq(it2[3030].vendors[6028], nil, "read window without it: dropped")
    eq(it2[3030].vendors[12].source, "questie", "unread vendor kept")
    eq(it2[5000].vendors[6028].source, "questie", "limited stock / recipe: may be sold out, kept")
    eq(it2[5001], nil, "no item left without vendors")
    -- filters
    eq(V.RowPasses({ zone = "Durotar", price = 1 }, { zone = "Barrens" }), false)
    eq(V.RowPasses({ friendly = false }, { friendlyOnly = true }), false)
    eq(V.RowPasses({ cost = "currency:3402:60" }, { payment = "gold" }), false)
    eq(V.RowPasses({ cost = "currency:3402:60" }, { payment = "tokens" }), true)
    eq(V.RowPasses({ source = "questie" }, { source = "scanned" }), false)
    -- item filters, like the auction house's
    eq(V.ItemPasses({ class = 2 }, {}), true)
    eq(V.ItemPasses({ level = 0 }, { minLevel = 1, maxLevel = 5 }), true, "no level needed counts as level 1")
    eq(V.ItemPasses({ level = 12 }, { minLevel = 1, maxLevel = 5 }), false)
    eq(V.ItemPasses({ quality = 2 }, { quality = 3 }), false, "rarity at least")
    -- several rarities / level ranges ticked
    eq(V.ItemPasses({ quality = 2 }, { qualities = { [2] = true, [4] = true } }), true)
    eq(V.ItemPasses({ quality = 3 }, { qualities = { [2] = true, [4] = true } }), false, "only those ticked")
    eq(V.ItemPasses({ level = 7 }, { levels = { [1] = true, [6] = true } }), true)
    eq(V.ItemPasses({ level = 0 }, { levels = { [1] = true } }), true, "no level needed is 1-5")
    eq(V.ItemPasses({ level = 12 }, { levels = { [1] = true, [6] = true } }), false)
    eq(V.LevelRange(60), 56)
    eq(V.ActiveSet({ [1] = true }, 6) ~= nil, true)
    eq(V.ActiveSet({}, 6), nil, "none ticked: any")
    eq(V.ActiveSet({ [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [5] = true }, 6), nil,
        "all ticked: any")
    -- cheaper at the auction house than a vendor pays: Light Leather sells for 15c
    local A = { [2318] = 10, [2319] = 30, [2589] = 5, [4306] = 20, [9999] = 1 }
    local S = { [2318] = 15, [2319] = 20, [2589] = 1, [4306] = 60, [9999] = 50 }
    local N = { [2318] = "Light Leather", [2319] = "Medium Leather", [2589] = "Linen Cloth", [4306] = "Silk Cloth" }
    local function nameOf(id) return N[id] end
    local function auc(id) return A[id] end
    local got = V.BelowSellPrice(S, "", nameOf, auc)
    eq(#got, 3, "Light Leather, Silk Cloth and the unnamed one")
    eq(got[1].itemID, 9999, "biggest difference first (49c), name not needed")
    eq(got[2].name, "Silk Cloth")
    eq(got[3].sell, 15)
    eq(#V.BelowSellPrice(S, "leather", nameOf, auc), 1, "a needle skips unknown names")
    local asked = {}
    eq(#V.BelowSellPrice(S, "", nameOf, auc, function(id) asked[id] = true return id ~= 4306 end), 2, "item filters")
    eq(asked[2319], nil, "filters only asked for items already cheaper")
    -- the game's own sell price wins over the data file (Golem Heart: file 2g 50s, game 50s)
    local live = { [9999] = 1, [4306] = 60 } -- 9999 really sells for 1c: not cheaper any more
    local seen = {}
    local list, unknown = V.BelowSellPrice(S, "", nameOf, auc, nil, function(id) seen[id] = true return live[id] end)
    eq(#list, 2, "9999 dropped: the game says a vendor pays only 1c")
    eq(unknown, 1, "Light Leather: the game didn't know it yet, the file's price is used")
    eq(seen[2319], nil, "the game is only asked about items cheaper by the file")
    -- name matches keep unknown names (they may load) so typing can narrow from them
    local pool = { { lower = "copper bar" }, { lower = "tin bar" }, {} }
    local low = function(e) return e.lower end
    eq(#V.NameMatches(pool, "copper", low), 2)
    eq(#V.NameMatches(pool, "", low), 3)
    eq(#V.NameMatches(V.NameMatches(pool, "bar", low), "tin", low), 2)
    eq(V.ItemPasses({ class = 4 }, { class = 2 }), false)
    eq(V.ItemPasses({ quality = 2 }, { quality = 2 }), true, "at least uncommon")
    eq(V.ItemPasses({ quality = 3 }, { quality = 2 }), true)
    eq(V.ItemPasses({ quality = 1 }, { quality = 2 }), false)
    eq(V.ItemPasses({}, { quality = 2 }), false, "not loaded yet")
    eq(V.ItemPasses({ level = 20 }, { minLevel = 15, maxLevel = 25 }), true)
    eq(V.ItemPasses({ level = 26 }, { minLevel = 15, maxLevel = 25 }), false)
    eq(V.ItemPasses({ level = 10 }, { minLevel = 15 }), false)
    eq(V.ItemPasses({ level = 0 }, { maxLevel = 10 }), true)
    eq(V.ItemPasses({ usable = false }, { usable = true }), false)
    eq(V.ItemPasses({}, { usable = true }), false, "unknown yet")
end)

test("share text round-trips and keeps nothing personal", function()
    local S = ns.Share
    local vendors = { [248201] = { name = "Pawani", loc = { m = 1413, x = 49.7, y = 29.4 }, seenAt = 100,
        items = { [252941] = { n = "Pattern: Mystic Rugged Armor Kit", s = -1, c = "currency:3402:90" },
            [2320] = { n = "Coarse Thread", p = 10, s = 5 } } },
        [5] = { name = "Empty" } }
    local text, n = S.Encode(vendors, "1.60.1", "v1")
    eq(n, 1, "vendors without items are left out")
    assert(text:find("^TBV1~1.60.1~v1~1"))
    local back = assert(S.Decode(text))
    eq(back[248201].name, "Pawani")
    eq(back[248201].loc.x, 49.7)
    eq(back[248201].items[252941].c, "currency:3402:90")
    eq(back[248201].items[2320].p, 10)
    eq(back[248201].items[2320].s, 5)
    eq(S.Decode("nonsense"), nil)
end)

test("characters: main profession slots and secondary professions", function()
    local C = ns.Characters
    local s = C.ProfessionSlots(ns.Professions.list, { [165] = { rank = 97, max = 150 }, [185] = { rank = 1, max = 75 } })
    eq(#s.main, 1)
    eq(s.main[1].def.id, 165)
    eq(s.mainFree, 1)
    eq(#s.secondary, 3, "Cooking, First Aid, Fishing")
    eq(s.secondaryKnown, 1)
    s = C.ProfessionSlots(ns.Professions.list, { [182] = {}, [186] = {} })
    eq(s.mainFree, 0, "gathering professions use main slots")
    eq(C.ProfessionSlots(ns.Professions.list, {}).mainFree, 2)
    eq(C.ProfessionSlots(ns.Professions.list, nil).secondaryKnown, 0)
end)

test("trainers: services, recipes they teach, share round-trip", function()
    local T = ns.Trainers
    local name, skill, cost = T.ParseService("Spiced Wolf Meat||used|0|Cooking 10|45|")
    eq(name, "Spiced Wolf Meat"); eq(skill, 10); eq(cost, 45)
    -- a trainer (yours) teaching a recipe found by name in the recipe cache
    local saved = ns.db
    ns.db = { recipes = { [2539] = { n = "Spiced Wolf Meat", s = 185 } },
        trainers = { [3399] = { name = "Zamja", skill = 185, seenAt = 1,
            services = { "Spiced Wolf Meat||used|0|Cooking 10|50|", "Journeyman Cook||used|0|Cooking 50|500|" } } },
        vendors = {} }
    T.Invalidate()
    local ok, err = pcall(function()
        local by = T.ForRecipe(2539)
        eq(by[3399].cost, 50)
        eq(T.RecipeSkill(2539), 10)
        eq(ns.Sources.Required(2539), 10, "trainer's skill beats the classic data")
        eq(T.Get(3399).name, "Zamja")
        -- read without a recipe: it doesn't teach it (unknown recipe or other profession: no claim)
        ns.db.recipes[9999] = { n = "Smoked Bear Meat", s = 185 }
        ns.db.recipes[9998] = { n = "Linen Bag", s = 197 }
        eq(T.Lacks(3399, 9999), true)
        eq(T.Lacks(3399, 2539), false)
        eq(T.Lacks(3399, 9998), false, "another profession")
        eq(T.Lacks(3399, 12345), false, "recipe name unknown")
        eq(T.Lacks(1, 9999), false, "never read")
        -- share text carries trainers and their services
        local text, nv, nt = ns.Share.Encode({}, "b", "v", ns.db.trainers)
        eq(nv, 0); eq(nt, 1)
        local _, trainers = ns.Share.Decode(text)
        eq(trainers[3399].skill, 185)
        eq(trainers[3399].services[1], "Spiced Wolf Meat||used|0|Cooking 10|50|")
    end)
    ns.db = saved
    T.Invalidate()
    assert(ok, err)
end)

test("share: NPCs that still match are only confirmed", function()
    local S = ns.Share
    local community = { [1] = { name = "A", loc = { m = 1, x = 1, y = 1 }, items = {
        [10] = { p = 100, s = -1 }, [11] = { s = 2 } } } }
    -- same items, 10% cheaper (reputation discount), the limited item sold out: still matches
    local mine = { [1] = { name = "A", seenAt = 50, loc = { m = 1, x = 1, y = 1 }, items = { [10] = { p = 90, s = -1 } } },
        [2] = { name = "B", seenAt = 50, items = { [12] = { p = 5, s = -1 } } } }
    local text, nv, _, stats = S.Encode(mine, "b", "v", nil, { community = community })
    eq(nv, 2)
    eq(stats.confirmed, 1)
    eq(stats.vendors, 1, "only B in full")
    assert(text:find("\nC~1~50"), text)
    local _, _, confirmed = S.Decode(text)
    eq(confirmed[1].npc, 1)
    -- a higher price, a new item, or an unlimited item gone: changed
    eq(S.VendorMatches({ items = { [10] = { p = 120, s = -1 } } }, community[1]), false)
    eq(S.VendorMatches({ items = { [10] = { p = 100, s = -1 }, [99] = { p = 1, s = -1 } } }, community[1]), false)
    eq(S.VendorMatches({ items = { [11] = { s = 1 } } }, community[1]), false, "item 10 (unlimited) missing")
    -- since: only scans after the last share
    local _, n2 = S.Encode(mine, "b", "v", nil, { community = community, since = 60 })
    eq(n2, 0)
    -- trainers
    local ct = { [7] = { services = { "Linen Bag||used|0|Tailoring 5|50|" } } }
    eq(S.TrainerMatches({ services = { "Linen Bag||used|0|Tailoring 5|45|" } }, ct[7]), true, "discount")
    eq(S.TrainerMatches({ services = { "Linen Bag||used|0|Tailoring 5|50|", "Linen Belt||used|0|Tailoring 15|50|" } }, ct[7]), false)
end)

test("recipe items map to the recipe they teach", function()
    eq(ns.RecipeItems[2598], 2389, "Pattern: Red Linen Robe")
    eq(ns.RecipeItems[6346], 7776, "Formula: Enchant Chest - Lesser Intellect")
    eq(ns.RecipeItems[16072], 3413, "Expert Cookbook teaches Expert Cooking")
end)

---------------------------------------------------------------------------
-- rank-ups
---------------------------------------------------------------------------

test("rank-up button shows 25 points before the cap", function()
    local R = ns.RankUps
    eq(R.Ready(197, { rank = 49, max = 75 }), false)
    local ready, nextRank = R.Ready(197, { rank = 50, max = 75 })
    eq(ready, true)
    eq(nextRank.rank, "Journeyman")
    eq(nextRank.level, 10)
    eq(select(2, R.Ready(197, { rank = 130, max = 150 })).level, 20)
    eq(select(2, R.Ready(197, { rank = 200, max = 225 })).level, 35)
    eq(R.Ready(197, { rank = 210, max = 300 }), false, "nothing after Artisan")
    eq(R.Ready(197, nil), false)
    eq(R.Next(185, { max = 75 }).level, nil, "Cooking: no level requirement")
    eq(R.Next(182, { max = 150 }).level, nil, "Herbalism: no level requirement")
    eq(R.Next(197, { max = 150 }).cost, 5000, "Expert base price 50s")
end)

test("rank-up routes: books and quests for the secondary professions", function()
    local R = ns.RankUps
    eq(R.Next(185, { max = 150 }).book, 16072, "Expert Cookbook")
    eq(R.Next(185, { max = 225 }).book, nil, "Artisan Cooking: trainer")
    eq(R.Next(356, { max = 150 }).bookLevel, 20)
    eq(R.Next(356, { max = 225 }).quest, "Nat Pagle, Angler Extreme")
    eq(R.Next(129, { max = 225 }).quest, "Triage")
    eq(R.Next(185, { max = 225 }).quest, "Clamlette Surprise", "Artisan Cooking is a quest")
    eq(R.Next(356, { max = 75 }).level, 10, "Journeyman Fishing needs level 10")
    eq(R.Next(197, { max = 150 }).book, nil, "Tailoring: trainer")
    eq(R.Next(197, { max = 75 }).cost, 500, "Journeyman fee")
    eq(R.Next(197, { max = 225 }).cost, 50000, "Artisan fee")
    eq(R.Next(185, { max = 150 }).cost, nil, "book: no training fee")
    eq(R.Next(185, { max = 150 }).bookPrice, 10000)
end)

test("rank-up requirements are checked against the character", function()
    local nextRank = ns.RankUps.Next(197, { max = 150 })
    local reqs = ns.RankUps.Requirements(nextRank, { rank = 131, max = 150 }, 18)
    eq(reqs[1].ok, true, "skill 131 >= 125")
    eq(reqs[2].ok, false, "level 18 < 20")
    eq(ns.RankUps.Requirements(nextRank, { rank = 131 }, nil)[2].ok, false, "unknown level")
end)

test("could learn: characters with the profession, closest first", function()
    local db = fixture(ns)
    local real = ns.Sources.Required
    ns.Sources.Required = function(id) return ({ [101] = 70, [102] = 145, [103] = 160 })[id] end
    -- 101 (needs 70): Bo (75/75) knows 100 and 103 but not 101 -> learnable now.
    local list = ns.Recipes.CouldLearn(db, 101)
    eq(#list, 1)
    eq(list[1].key, "Bo-Ironside")
    eq(list[1].status, "now")
    -- 102 (needs 145): Ana 140/150 -> 5 more skill; Bo 75/75 -> train the next rank.
    list = ns.Recipes.CouldLearn(db, 102)
    eq(list[1].key, "Ana-Forever")
    eq(list[1].status, "skill")
    eq(list[2].status, "rank")
    -- 103 (needs 160): Ana 140/150 -> needs Expert first.
    list = ns.Recipes.CouldLearn(db, 103)
    eq(#list, 1)
    eq(list[1].status, "rank")
    ns.Sources.Required = real
end)

test("trainer services: rank and profession from the trainer window", function()
    local T = ns.Trainers
    -- Service names as Forever's trainers list them (Undercity, 1.60.1).
    eq(T.ParseRank("Journeyman Enchanting"), "Journeyman")
    eq(T.ParseRank("Expert Herbalism"), "Expert")
    eq(T.ParseRank("Journeyman Cook"), "Journeyman")
    eq(T.ParseRank("Enchant Chest - Minor Stats"), nil)
    eq(T.ParseRank("Mastery"), nil)
    local ranks = T.RanksFromServices({
        "Apprentice Herbalism||available|0| 0|9|prof",
        "Journeyman Herbalism||unavailable|0|Herbalism 50|450|",
        "Expert Herbalism||unavailable|0|Herbalism 125|4500|",
        "Artisan Herbalism||unavailable|0|Herbalism 200|45000|",
        "Incense Candle|Tier 1|unavailable|0|Herbalism 20|90|",
    })
    eq(ranks.Expert.cost, 4500)
    eq(ranks.Artisan.skill, 200)
    eq(ranks.Journeyman.level, 0)
    eq(ranks["Incense Candle"], nil)
    eq(T.SkillLineFor("Cooking"), 185)
    eq(T.SkillLineFor("First Aid"), 129)
    eq(T.SkillLineFor("Swords"), nil)
end)

test("researched rank trainers", function()
    local RT = ns.RankTrainers
    local list, known = RT.For(333, "Expert")
    eq(known, true)
    local names = {}
    for _, t in ipairs(list) do names[t.name] = true end
    eq(names["Hgarth"], true)
    eq(names["Lavinia Crowe"], nil, "Lavinia teaches Journeyman, not Expert (seen in game)")
    eq(RT.For(333, "Artisan")[1].id, 11073, "Annora")
    eq(select(2, RT.For(182, "Artisan")), true, "gathering trainers teach every rank")
    eq(select(2, RT.For(185, "Journeyman")), false, "Cooking: any trainer (searched)")
    -- Every listed trainer has a name, and IDs are numbers when present.
    for _, ranks in pairs(RT.crafting) do
        for _, l in pairs(ranks) do
            for _, t in ipairs(l) do assert(type(t.name) == "string" and (t.id == nil or type(t.id) == "number")) end
        end
    end
end)

test("specializations", function()
    local S = ns.Specializations
    eq(#S.For(202).options, 2, "Gnomish and Goblin Engineering")
    eq(S.For(202).level, 30)
    eq(#S.For(165).options, 3, "Dragonscale, Elemental, Tribal")
    eq(S.For(164), nil, "Blacksmithing: not confirmed for Forever")
    eq(S.For(197), nil, "Tailoring: none")
    eq(S.Spells()[20222], 202)
    eq(S.Chosen({ specs = { [202] = 20222 } }, 202).name, "Goblin Engineering")
    eq(S.Chosen({ specs = {} }, 202), nil)
end)

---------------------------------------------------------------------------
-- leveling planner
---------------------------------------------------------------------------

test("planner: skill-up chance", function()
    local P = ns.Planner
    local t = { 100, 110, 120 }
    eq(P.Chance(t, 90), 1, "orange")
    eq(P.Chance(t, 100), 1, "yellow starts: (120-100)/(120-100)")
    eq(P.Chance(t, 110), 0.5)
    eq(P.Chance(t, 120), 0, "grey")
    eq(P.Chance(nil, 100), 0)
end)

test("planner: orange recipes only while any gives the point, merged steps, materials", function()
    -- A: cheap but yellow from 100, grey at 105. B: dearer, orange until 110, grey at 130.
    local recipes = {
        A = { t = { 100, 102, 105 }, r = { { itemID = 1, count = 1 } } },
        B = { t = { 110, 120, 130 }, r = { { itemID = 2, count = 2 } } },
    }
    local prices = { [1] = 10, [2] = 30 }
    local plan = ns.Planner.Plan({
        rank = 100, target = 110, recipes = { "A", "B" },
        thresholds = function(id) return recipes[id].t end,
        reagents = function(id) return recipes[id].r end,
        price = function(item) return prices[item] end,
        inventory = { [2] = 4 }, -- two crafts of B in the bags
    })
    eq(plan.reached, 110)
    eq(#plan.steps, 1, "B all the way: never the cheaper yellow A")
    eq(plan.steps[1].recipeID, "B")
    eq(plan.steps[1].crafts, 10, "one craft per point")
    eq(plan.steps[1].sure, true)
    eq(plan.sure, true)
    eq(plan.materials[2].need, 20)
    eq(plan.materials[2].have, 4)
    eq(plan.steps[1].cost, 16 * 30, "the bill only counts what you buy")
end)

test("planner: yellow only where no orange is left, marked not sure", function()
    -- B is orange until 110, yellow to 120; nothing else.
    local plan = ns.Planner.Plan({
        rank = 105, target = 115, recipes = { "B" },
        thresholds = function() return { 110, 120, 130 } end,
        reagents = function() return { { itemID = 2, count = 1 } } end,
        price = function() return 30 end,
    })
    eq(#plan.steps, 2, "the orange and the yellow points are separate steps")
    eq(plan.steps[1].sure, true)
    eq(plan.steps[1].to, 110)
    eq(plan.steps[2].sure, false)
    eq(plan.steps[2].from, 110)
    eq(plan.sure, false)
end)

test("planner: orange from your own materials before a yellow one you also have", function()
    -- Enchanting at 130: Enchant 2H Weapon - Minor Impact (yellow) and Enchant Boots - Minor
    -- Stamina / Bracer - Lesser Stamina (orange), materials for all of them in the bags.
    local recipes = {
        Impact = { t = { 130, 140, 150 }, r = { { itemID = 1, count = 1 } } },
        Boots = { t = { 150, 160, 170 }, r = { { itemID = 2, count = 1 } } },
        Bracer = { t = { 150, 160, 170 }, r = { { itemID = 3, count = 1 } } },
    }
    local prices = { [1] = 442, [2] = 396, [3] = 500 }
    local plan = ns.Planner.Plan({
        rank = 130, target = 150, recipes = { "Impact", "Boots", "Bracer" },
        thresholds = function(id) return recipes[id].t end,
        reagents = function(id) return recipes[id].r end,
        price = function(item) return prices[item] end,
        inventory = { [1] = 20, [2] = 10, [3] = 10 },
    })
    eq(plan.reached, 150)
    eq(plan.steps[1].recipeID, "Boots", "orange, cheapest materials first")
    eq(plan.steps[1].to, 140)
    eq(plan.steps[2].recipeID, "Bracer")
    eq(plan.steps[2].to, 150)
    eq(#plan.steps, 2, "never the yellow one")
    eq(plan.cost, 0, "nothing to buy")
end)

test("planner: orange however cheap the yellow one is", function()
    local function first(yellowPrice, orangePrice)
        local recipes = {
            Y = { t = { 100, 110, 120 }, r = { { itemID = 1, count = 1 } } },
            O = { t = { 120, 130, 140 }, r = { { itemID = 2, count = 1 } } },
        }
        local prices = { [1] = yellowPrice, [2] = orangePrice }
        return ns.Planner.Plan({
            rank = 100, target = 101, recipes = { "Y", "O" },
            thresholds = function(id) return recipes[id].t end,
            reagents = function(id) return recipes[id].r end,
            price = function(item) return prices[item] end,
        }).steps[1].recipeID
    end
    eq(first(1, 100), "O")
    eq(first(1, nil), "O", "even an orange one with materials of unknown price")
end)

test("planner: each step has its own materials (need, have, buy for that step alone)", function()
    -- B orange until 105; C (a trainer recipe from 105) orange until 115.
    local recipes = {
        B = { t = { 105, 110, 115 }, r = { { itemID = 2, count = 2 } } },
        C = { t = { 115, 120, 125 }, r = { { itemID = 1, count = 1 }, { itemID = 2, count = 1 } } },
    }
    local plan = ns.Planner.Plan({
        rank = 100, target = 110, recipes = { "B", "C" },
        thresholds = function(id) return recipes[id].t end,
        reagents = function(id) return recipes[id].r end,
        price = function(item) return ({ [1] = 10, [2] = 30 })[item] end,
        learnAt = function(id) return id == "C" and 105 or nil end,
        inventory = { [2] = 12 },
    })
    eq(#plan.steps, 2)
    local first, last = plan.steps[1], plan.steps[2]
    eq(first.recipeID, "B")
    eq(first.materials[2].need, 10)
    eq(first.materials[2].have, 12, "have: everything you have")
    eq(first.materials[2].buy, 0, "the first step uses what you have")
    eq(last.recipeID, "C")
    eq(last.materials[2].need, 5)
    eq(last.materials[2].have, 12)
    eq(last.materials[2].buy, 0, "on its own: all 12 count, the earlier step isn't subtracted")
    eq(last.materials[1].have, 0)
    eq(last.materials[1].buy, 5)
    eq(plan.materials[2].need, 15, "the whole plan's total")
end)

test("planner: a step shows everything you have, and buys nothing when it covers whole crafts", function()
    -- Yellow all the way: chance < 1, so the expected crafts are fractions. You have more than
    -- the step needs: it once showed "need 16, have 15, buy 1" with 20 vials in the bags.
    local recipes = { P = { t = { 50, 100, 150 }, r = { { itemID = 1, count = 1 }, { itemID = 2, count = 2 } } } }
    local plan = ns.Planner.Plan({
        rank = 75, target = 90, recipes = { "P" },
        thresholds = function(id) return recipes[id].t end,
        reagents = function(id) return recipes[id].r end,
        price = function() return 10 end,
        inventory = { [1] = 30, [2] = 60 },
    })
    local s = plan.steps[1]
    eq(#plan.steps, 1)
    assert(s.crafts <= 30, "few enough crafts for the test: " .. s.crafts)
    eq(s.materials[1].have, 30, "have: all 30 vials, not just what is needed")
    eq(s.materials[1].buy, 0, "30 vials cover it")
    eq(s.materials[2].have, 60)
    eq(s.materials[2].buy, 0, "60 spices cover it")
end)

test("planner: stops when nothing gives skill-ups; trainer recipes wait for their skill", function()
    local plan = ns.Planner.Plan({
        rank = 100, target = 120, recipes = { 1, 2 },
        thresholds = function(id) return id == 1 and { 90, 95, 105 } or { 110, 115, 125 } end,
        reagents = function() return { { itemID = 9, count = 1 } } end,
        price = function() return 5 end,
        learnAt = function(id) return id == 2 and 115 or nil end,
    })
    eq(plan.reached, 105, "recipe 2 can't be learned until 115")
    eq(#plan.steps, 1)
end)

test("planner: without prices, fewest unknown-price materials first", function()
    local plan = ns.Planner.Plan({
        rank = 50, target = 51, recipes = { 1, 2 },
        thresholds = function() return { 60, 70, 80 } end,
        reagents = function(id) return { { itemID = 100 + id, count = id == 1 and 5 or 2 } } end,
        price = function() return nil end,
    })
    eq(plan.steps[1].recipeID, 2, "2 unknown materials beat 5")
end)

test("planner: unpriced recipes only when nothing priced works", function()
    local plan = ns.Planner.Plan({
        rank = 50, target = 52, recipes = { 1, 2 },
        thresholds = function() return { 60, 70, 80 } end,
        reagents = function(id) return { { itemID = id, count = 1 } } end,
        price = function(item) return item == 2 and 100 or nil end,
    })
    eq(plan.steps[1].recipeID, 2, "priced beats unpriced")
    eq(plan.unpriced, false)
end)

---------------------------------------------------------------------------
-- disenchanting
---------------------------------------------------------------------------

test("disenchant: Forever's bands decide what can be disenchanted", function()
    local D = ns.Disenchant
    local bands = ns.DisenchantBands
    assert(#bands >= 50, "bands generated from the game data")
    eq(D.Band(bands, 4, 2, 18)[3], 16, "green armor 18 is in the 16-20 band")
    eq(D.Band(bands, 2, 3, 10)[2], 3, "Forever has blue bands below item level 21")
    eq(D.Band(bands, 4, 4, 30), nil, "no purple band below 40")
    eq(D.Band(bands, 4, 1, 30), nil, "white items don't disenchant")
    eq(D.Band(bands, 7, 2, 30), nil, "trade goods don't disenchant")
end)

test("disenchant: classic table, armor vs weapons", function()
    local D = ns.Disenchant
    local armor = D.Classic(ns.DisenchantClassic, 4, 2, 12)
    eq(armor[1][1], 10940, "green armor 5-15: Strange Dust first")
    eq(armor[1][2], 0.80)
    local weapon = D.Classic(ns.DisenchantClassic, 2, 2, 12)
    eq(weapon[2][1], 10938, "green weapon 5-15: Lesser Magic Essence")
    eq(weapon[2][2], 0.80, "weapons give essence most often")
    eq(D.Classic(ns.DisenchantClassic, 4, 3, 33)[1][1], 11138, "blue 31-35: Small Glowing Shard")
    eq(D.Classic(ns.DisenchantClassic, 2, 4, 58)[1][1], 20725, "purple 56-60: Nexus Crystal")
    -- Every Forever band has a classic row (so tooltips never go blank for a real band).
    for _, b in ipairs(ns.DisenchantBands) do
        for lvl = b[3], math.min(b[4], 70) do
            assert(D.Classic(ns.DisenchantClassic, b[1], b[2], lvl), "no classic row for band " .. b[7] .. " at " .. lvl)
        end
    end
end)

test("disenchant: recordings that fit the classic table confirm it (classic chances kept)", function()
    local D = ns.Disenchant
    local records = {}
    local band = D.Band(ns.DisenchantBands, 4, 2, 12)
    for i = 1, D.CONFIRM_AT - 1 do D.Record(records, band[7], { [10940] = (i % 2) + 1 }) end
    local r = D.Results(ns.DisenchantBands, ns.DisenchantClassic, records, 4, 2, 12)
    eq(r.source, "classic")
    eq(r.seen, D.CONFIRM_AT - 1)
    eq(r.differs, false)
    D.Record(records, band[7], { [10938] = 2 }, 2580, 12)
    eq(records[band[7]].items[2580], 12, "the item and the level it was read at are kept")
    r = D.Results(ns.DisenchantBands, ns.DisenchantClassic, records, 4, 2, 12)
    eq(r.source, "confirmed", "7 Strange Dust + 3 Lesser Magic Essence fit the classic 80/20")
    eq(r.results[1][2], 0.80, "classic chances kept: 10 disenchants can't measure them better")
    eq(D.Results(ns.DisenchantBands, ns.DisenchantClassic, records, 4, 1, 12), nil, "white: nothing")
end)

test("disenchant: recordings that don't fit are flagged, then shown instead", function()
    local D = ns.Disenchant
    local records = {}
    local band = D.Band(ns.DisenchantBands, 2, 2, 28) -- green weapon 26-30
    D.Record(records, band[7], { [10939] = 2 }) -- Greater Magic Essence: not in the classic row
    local r = D.Results(ns.DisenchantBands, ns.DisenchantClassic, records, 2, 2, 28)
    eq(r.source, "classic")
    eq(r.differs, true)
    for _ = 2, D.CONFIRM_AT do D.Record(records, band[7], { [10939] = 1 }) end
    r = D.Results(ns.DisenchantBands, ns.DisenchantClassic, records, 2, 2, 28)
    eq(r.source, "seen")
    eq(r.results[1][1], 10939)
    eq(r.results[1][2], 1)
    eq(r.results[1][3], 1)
    eq(r.results[1][4], 2)
    -- A count outside the classic range doesn't fit either.
    eq(D.Fits({ { 1, 1, 1, 2 } }, { mats = { [1] = { t = 1, q = 3, lo = 3, hi = 3 } } }), false)
    eq(D.Fits({ { 1, 0.95, 1, 2 }, { 2, 0.05, 1, 1 } }, { mats = { [1] = { t = 4, q = 6, lo = 1, hi = 2 } } }), true,
        "a rare material not seen yet is fine")
end)

test("disenchant: expected value, nil when a result has no price", function()
    local D = ns.Disenchant
    local results = { { 1, 0.75, 1, 3 }, { 2, 0.25, 1, 1 } }
    eq(D.Value(results, function(id) return id == 1 and 100 or 40 end), 160, "0.75 x 2 x 100 + 0.25 x 1 x 40")
    eq(D.Value(results, function(id) return id == 1 and 100 or nil end), nil)
    eq(D.Value({}, function() return 1 end), nil)
end)

test("disenchant: list profit counts the materials' value as is", function()
    local mats = { { itemID = 1, need = 2 } }
    local lookup = function() return { vendor = 10 } end
    local profit, cost, value = ns.Prices.ListProfit(mats, 1, "disenchant", 95, lookup)
    eq(cost, 20)
    eq(value, 95, "the auction cut is already in the disenchant value")
    eq(profit, 75)
end)

test("disenchant: shared totals travel in D lines and come back the same", function()
    local records = { [4] = { n = 10, mats = { [10940] = { t = 7, q = 11, lo = 1, hi = 2 }, [10938] = { t = 3, q = 4, lo = 1, hi = 2 } } } }
    local text = ns.Share.Encode({}, "1.60.1", "1.2.0", nil, { disenchants = records })
    assert(text:find("\nD~4~10~10938:3:4:1:2;10940:7:11:1:2", 1, true), text)
    local vendors, trainers, confirmed, de = ns.Share.Decode(text)
    assert(vendors and trainers and confirmed)
    eq(de[4].n, 10)
    eq(de[4].mats[10940].q, 11)
    -- A copy that doesn't know D lines (older Tradebook) just skips them: no vendors, no error.
    eq(next(vendors), nil)
end)

test("disenchant: shared totals are checked before they're kept", function()
    local C = ns.Net.CleanDisenchant
    assert(C(4, { n = 2, mats = { [10940] = { t = 2, q = 3, lo = 1, hi = 2 } } }))
    eq(C(4, { n = 2, mats = { [10940] = { t = 3, q = 3, lo = 1, hi = 1 } } }), nil, "seen more often than disenchanted")
    eq(C(4, { n = 2, mats = { [10940] = { t = 2, q = 9, lo = 1, hi = 2 } } }), nil, "total outside min/max")
    eq(C(4, { n = 0, mats = { [10940] = { t = 0, q = 0, lo = 1, hi = 1 } } }), nil)
    eq(C(-1, { n = 1, mats = { [10940] = { t = 1, q = 1, lo = 1, hi = 1 } } }), nil)
    eq(C(4, { n = 1, mats = {} }), nil, "nothing in it")
    local heard = {}
    ns.Net.Accept(heard, ns.Share.Encode({}, "b", "v", nil, { disenchants = {
        [4] = { n = 1, mats = { [10940] = { t = 1, q = 2, lo = 2, hi = 2 } } } } }), "p1", 100)
    eq(heard.de.p1.bands[4].n, 1)
    ns.Net.Accept(heard, ns.Share.Encode({}, "b", "v", nil, { disenchants = {
        [4] = { n = 3, mats = { [10940] = { t = 3, q = 4, lo = 1, hi = 2 } } } } }), "p1", 200)
    eq(heard.de.p1.bands[4].n, 3, "a player's latest totals replace the older ones")
end)

test("disenchant: a player who reset their data keeps what they shared before", function()
    local R = ns.Net.RecordDisenchants
    local heard = {}
    R(heard, { [4] = { n = 30 }, [9] = { n = 5 } }, "p1", 100)
    R(heard, { [4] = { n = 2 }, [12] = { n = 1 } }, "p1", 200) -- after a reset
    eq(heard.de.p1.bands[4].n, 30, "fewer than before: the older band stays")
    eq(heard.de.p1.bands[9].n, 5, "a band missing from the new totals stays")
    eq(heard.de.p1.bands[12].n, 1, "a new band is added")
    eq(heard.de.p1.at, 200)
    R(heard, { [4] = { n = 31 } }, "p1", 300)
    eq(heard.de.p1.bands[4].n, 31, "more than before: the new totals win")
end)

test("disenchant: other players count for a band once 2+ players reported it", function()
    local D = ns.Disenchant
    local one = { mats = { [10940] = { t = 1, q = 1, lo = 1, hi = 1 } }, n = 1 }
    local heard = { p1 = { at = 1, bands = { [4] = one, [5] = one } }, p2 = { at = 1, bands = { [5] = one } } }
    local c = D.Combine({ [4] = { n = 2, mats = { [10940] = { t = 2, q = 3, lo = 1, hi = 2 } } } }, heard)
    eq(c[4].n, 3, "you + p1")
    eq(c[4].players, 2)
    eq(c[5].n, 2, "p1 + p2")
    local alone = D.Combine({}, { p1 = { at = 1, bands = { [6] = one } } })
    eq(alone[6], nil, "one other player alone doesn't count")
    local copy = function() return { [6] = { n = 1, mats = { [10940] = { t = 1, q = 1, lo = 1, hi = 1 } } } } end
    local alts = D.Combine({}, { a1 = { at = 1, bands = copy() }, a2 = { at = 2, bands = copy() } })
    eq(alts[6], nil, "one player's characters sending the same totals count once")
    local function base()
        local b = copy()
        b[3], b[4] = copy()[6], copy()[6]
        return b
    end
    local early, late = base(), base()
    early[99] = { n = 1, mats = { [10940] = { t = 1, q = 1, lo = 1, hi = 1 } } }
    late[99] = { n = 4, mats = { [10940] = { t = 4, q = 5, lo = 1, hi = 2 } } }
    late[7] = { n = 1, mats = { [10939] = { t = 1, q = 1, lo = 1, hi = 1 } } }
    local snaps = D.Combine({}, { s1 = { at = 1, bands = early }, s2 = { at = 2, bands = late } })
    eq(snaps[99], nil, "one player's characters sending earlier and later totals count once")
    local other = { [99] = { n = 1, mats = { [10940] = { t = 1, q = 1, lo = 1, hi = 1 } } } }
    local two = D.Combine({}, { s1 = { at = 1, bands = late }, o = { at = 2, bands = other } })
    eq(two[99] and two[99].players, 2, "a different player with one alike band still counts")
    -- Oldest matches the middle snapshot but not the newest: still one player.
    local function rec(n) return { n = n, mats = { [10940] = { t = n, q = n, lo = 1, hi = 1 } } } end
    local old = { [1] = rec(1), [2] = rec(1), [3] = rec(1), [4] = rec(1), [5] = rec(1) }
    local mid = { [1] = rec(1), [2] = rec(1), [3] = rec(1), [4] = rec(2), [5] = rec(2) }
    local new = { [1] = rec(3), [2] = rec(3), [3] = rec(1), [4] = rec(2), [5] = rec(2) }
    local chain = D.Combine({ [1] = rec(1) }, { a = { at = 1, bands = old }, b = { at = 2, bands = mid },
        c = { at = 3, bands = new } })
    eq(chain[1].players, 2, "you + one player (three snapshots)")
    local r = D.Results(ns.DisenchantBands, ns.DisenchantClassic, c, 4, 2, 12, ns.DisenchantForeverSeen)
    eq(r.players, 2)
    eq(r.outside, "Wowhead", "green armor 5-15 was seen in Forever by Wowhead")
end)

test("disenchant: reverse lookup, disputed row, best option", function()
    local D = ns.Disenchant
    local src = D.Sources(ns.DisenchantBands, ns.DisenchantClassic, 10938) -- Lesser Magic Essence
    eq(#src, 2, "green armor and weapons 5-15")
    eq(src[1][2], 4, "armor first")
    eq(src[2][5], 0.80, "weapons give it 80%")
    local r = D.Results(ns.DisenchantBands, ns.DisenchantClassic, {}, 4, 3, 58)
    eq(r.disputed, true, "blue 56+ Nexus chance is disputed")
    eq(D.Results(ns.DisenchantBands, ns.DisenchantClassic, {}, 4, 2, 58).disputed, false)
    eq(D.Best(100, 50, 80), "disenchant")
    local best, close = D.Best(100, 95, nil)
    eq(best, "disenchant")
    eq(close, true, "within 10%: roughly equal")
    eq(D.Best(100, 300, nil), "vendor")
    eq(D.Best(nil, 300, nil), nil)
end)

test("disenchant: shipped community totals don't add to your own (the bigger one is used)", function()
    local D = ns.Disenchant
    local live = { [4] = { n = 3, players = 1, mats = {} }, [7] = { n = 20, players = 2, mats = {} } }
    local community = { [4] = { n = 10, players = 1, mats = {} }, [7] = { n = 5, players = 1, mats = {} }, [8] = { n = 2, mats = {} } }
    local r = D.WithCommunity(live, community)
    eq(r[4].n, 10)
    eq(r[7].n, 20)
    eq(r[8].n, 2)
    assert(type(ns.CommunityDisenchants) == "table")
end)

test("dev: heard notifications say what came in, marking new NPCs", function()
    SlashCmdList = SlashCmdList or {}
    assert(loadfile("dev/TradebookDev/Dev.lua"))()
    local ctx = {
        isNew = function(_, npc) return npc == 12027 or npc == 11084 end,
        mapName = function(m) return m == 1454 and "Orgrimmar" or nil end,
        profName = function() return "Leatherworking" end,
        npcName = function(_, npc) return npc == 3005 and "Mahu" or "Keena" end,
        bandLabel = function(band) return band == 7 and "green weapon 21-25" or "green armor 5-15" end,
        deStatus = function(band) return { new = band == 7, differs = band == 7 } end,
        itemName = function(id) return id == 10939 and "Greater Magic Essence" or "Strange Dust" end,
    }
    local lines = TradebookDev.HeardLines("Another player (#1)", {
        vendors = { [12027] = { name = "Tukk", items = 12, map = 1454 }, [3005] = { name = "Mahu", items = 27 } },
        trainers = { [11084] = { name = "Tarn", skill = 165, services = 17 } },
        confirmed = { ["vendor:3005"] = { kind = "vendor", npc = 3005 }, ["vendor:2821"] = { kind = "vendor", npc = 2821 } },
        deBands = { [7] = { n = 2, mats = { [10939] = { t = 2, q = 3, lo = 1, hi = 2 } } },
            [4] = { n = 1, mats = { [10940] = { t = 1, q = 1, lo = 1, hi = 1 } } } },
    }, ctx)
    local text = table.concat(lines, "\n")
    eq(lines[1], "Another player (#1):")
    assert(text:find("2 vendors: Mahu (27 items), |cff40ff40NEW|r Tukk (12 items, Orgrimmar)", 1, true), text)
    assert(text:find("1 trainer: |cff40ff40NEW|r Tarn (Leatherworking, 17 services)", 1, true), text)
    assert(text:find("2 confirmed (2 players): Keena, Mahu", 1, true), text)
    assert(text:find("Disenchants, 2 bands: green armor 5-15: 1 (Strange Dust x1); "
        .. "|cff40ff40NEW|r |cffffd100DIFFERS|r green weapon 21-25: 2 (Greater Magic Essence x1-2)", 1, true), text)
    eq(TradebookDev.HeardLines("x", { vendors = {}, trainers = {}, confirmed = {}, deBands = {} }, ctx), nil)
    -- Alerts: only NEW (nobody reported it before) and the 1 -> 2 confirmation, each once.
    do
        local alerted = {}
        local agree = { [12027] = 1, [11084] = 2, [3005] = 3 }
        local function agreeOf(_, npc) return agree[npc] end
        local h = { vendors = { [12027] = { name = "Tukk" }, [3005] = { name = "Mahu" } },
            trainers = { [11084] = { name = "Tarn" } },
            confirmed = { ["vendor:2821"] = { kind = "vendor", npc = 2821 } }, deBands = { [7] = {} } }
        local a = TradebookDev.Alerts(h, ctx, agreeOf, alerted)
        eq(a.vendors[12027].name, "Tukk")
        eq(a.vendors[3005], nil) -- already in the data: not new, extra confirmations not shown
        eq(a.trainers[11084], nil)
        eq(a.confirmed["trainer:11084"].name, "Tarn")
        eq(a.confirmed["vendor:2821"], nil)
        eq(next(a.deBands), nil)
        local again = TradebookDev.Alerts(h, ctx, agreeOf, alerted)
        eq(next(again.vendors), nil)
        eq(next(again.confirmed), nil)
        agree[12027] = 2
        eq(TradebookDev.Alerts(h, ctx, agreeOf, alerted).confirmed["vendor:12027"].name, "Tukk")
        agree[12027] = 3
        eq(next(TradebookDev.Alerts(h, ctx, agreeOf, alerted).confirmed), nil)
    end
    eq(TradebookDev.HeardKinds({ vendors = { 1, 2 }, trainers = {}, confirmed = {}, deBands = { [7] = {} } }, 1, 0, 1),
        "2 vendors (1 new), disenchants for 1 band (1 new)")
    -- What Tradebook reports it kept from a share text.
    local heard = {}
    local share = ns.Share.Encode({ [3005] = { name = "Mahu", seenAt = 100, items = { [2320] = { p = 10, s = -1 } },
        loc = { m = 1456, x = 43.7, y = 44.4 } } }, "b", "v", nil, { disenchants = {
        [4] = { n = 1, mats = { [10940] = { t = 1, q = 1, lo = 1, hi = 1 } } } } })
    local kept, info = ns.Net.Accept(heard, share, "p1", 200)
    eq(kept, 2)
    eq(info.vendors[3005].name, "Mahu")
    eq(info.vendors[3005].items, 1)
    eq(info.vendors[3005].map, 1456)
    eq(info.disenchants, 1)
    eq(info.deBands[4].n, 1)
end)

test("auction: house keys, the side from the deposit, and Blackwater auctioneers", function()
    local A = loadAddon().Auction
    eq(A.HouseKey("normal", "Horde"), "normal:Horde")
    eq(A.HouseID("normal:Horde"), 114)
    eq(A.HouseID("normal:Alliance"), 111)
    eq(A.HouseID("normal:Blackwater"), 117)
    eq(A.HouseID("pvp:Alliance"), 110)
    eq(A.HouseID("rp:Horde"), 120)
    eq(A.HouseID("rppvp:Blackwater"), 125)
    eq(A.HouseID("pvp:Horde"), nil) -- not confirmed yet
    eq(A.HouseKey(nil, "Horde"), nil)
    -- Measured 2026-12-08, 20 Linen Cloth (sell 13): 13 at the faction houses, 65 at Blackwater.
    eq(A.SideFromDeposit(13, 13, 20), "faction")
    eq(A.SideFromDeposit(65, 13, 20), "Blackwater")
    eq(A.SideFromDeposit(-1, 13, 20), nil) -- item not loaded yet
    eq(A.SideFromDeposit(nil, 13, 20), nil)
    eq(A.SideFromDeposit(30, 13, 20), nil) -- neither
    eq(A.NPCS[15681], "Blackwater")
end)

test("auction: results per item, the stored string, daily lows and pruning", function()
    local A = loadAddon().Auction
    local items = {}
    A.AddResult(items, 2589, 50, 100)
    A.AddResult(items, 2589, 40, 20) -- another item key of the same item: lowest, summed
    A.AddResult(items, 4306, nil, 5) -- no buyout: quantity only
    A.AddResult(items, "x", 1, 1)
    eq(items[2589].min, 40)
    eq(items[2589].qty, 120)
    eq(items[4306].min, nil)
    eq(items[4306].qty, 5)
    -- Big prices survive (past 2^31; %d overflowed in game).
    local big = A.Decode(A.Encode({ min = 11999999999880, qty = 1, at = NOW }))
    eq(big.min, 11999999999880)
    eq(A.Decode("junk"), nil)
    eq(A.Decode(A.Encode({ qty = 5, at = NOW })).min, nil) -- no price stays no price

    local house = {}
    eq(A.Record(house, { [2589] = { min = 50, qty = 10 } }, NOW), 1)
    A.Record(house, { [2589] = { min = 45, qty = 12 } }, NOW + 3600) -- same day: the low drops
    local e = A.Decode(house.items[2589])
    eq(e.min, 45)
    eq(e.qty, 12)
    eq(e.at, NOW + 3600)
    eq(#e.days, 1)
    eq(e.days[1][2], 45)
    A.Record(house, { [2589] = { min = 60, qty = 3 } }, NOW + DAY) -- next day: a new point, newest first
    e = A.Decode(house.items[2589])
    eq(#e.days, 2)
    eq(e.days[1][2], 60)
    eq(e.days[2][2], 45)
    A.Record(house, { [2589] = { min = 70, qty = 3 } }, NOW + 8 * DAY) -- older than 7 days: dropped
    e = A.Decode(house.items[2589])
    eq(#e.days, 1)
    eq(e.days[1][2], 70)
    eq(house.scans, 4)
    eq(house.lastCount, 1)
    -- Not seen for 14 days: pruned; seen lately: kept.
    house.items[4306] = A.Encode({ min = 5, qty = 1, at = NOW })
    eq(A.Prune(house, NOW + 15 * DAY), 1)
    eq(house.items[4306], nil)
    eq(house.items[2589] ~= nil, true)
end)

test("prices: own scan first, then Auctionator, labelled with source and age", function()
    local P = loadAddon().Prices
    -- Own scan wins over Auctionator.
    local price, source, age = P.PickAuction({ min = 27, at = NOW - 7200 }, nil, 20, 1, NOW)
    eq(price, 27)
    eq(source, "scan")
    eq(age, 7200)
    -- No own price: Auctionator, its age in days turned into seconds.
    price, source, age = P.PickAuction(nil, nil, 20, 2, NOW)
    eq(price, 20)
    eq(source, "auctionator")
    eq(age, 2 * DAY)
    price, source = P.PickAuction({ qty = 5, at = NOW }, nil, nil, nil, NOW) -- scanned, but no buyout
    eq(price, nil)
    eq(source, nil)
    eq(P.PickAuction(nil, nil, 20, nil, NOW), 20) -- Auctionator without an age
    -- A shared scan: instead of yours only when more than an hour newer; before Auctionator.
    eq(select(2, P.PickAuction({ min = 27, at = NOW - 7200 }, { min = 30, at = NOW - 3600 }, 20, 0, NOW)), "scan")
    price, source = P.PickAuction({ min = 27, at = NOW - 3 * 3600 }, { min = 30, at = NOW - 600 }, 20, 0, NOW)
    eq(price, 30)
    eq(source, "shared")
    eq(select(2, P.PickAuction(nil, { min = 30, at = NOW }, 20, 0, NOW)), "shared")
    eq(P.AgeNote({ source = "shared", ageSeconds = 600 }), "(shared scan, 10 min)")
    eq(P.AgeNote({ source = "scan", ageSeconds = 3 * 3600 }), "(your scan, 3 h)")
    eq(P.AgeNote({ source = "auctionator", ageSeconds = 2 * DAY }), "(Auctionator, 2 days)")
    eq(P.AgeNote({ source = "auctionator" }), "(Auctionator)")
    eq(P.AgeNote({}), "")
end)

test("prices: the auction house cut of the house you sell at", function()
    local A = loadAddon()
    eq(A.Auction.CutFor("normal:Blackwater"), 0.15)
    eq(A.Auction.CutFor("normal:Horde"), 0.05)
    eq(A.Auction.CutFor(nil), 0.05)
    eq(A.Prices.Profit(0, 1000, 1), 950) -- the faction houses' 5% by default
    eq(A.Prices.Profit(0, 1000, 1, 0.15), 850)
    local lookup = function() return { vendor = 100 } end
    local _, _, value = A.Prices.ListProfit({ { itemID = 1, need = 1 } }, 1, "auction", 1000, lookup, 0.15)
    eq(value, 850)
end)

test("price sharing: base 36, messages and what to send", function()
    local PS = loadAddon().PriceShare
    eq(PS.B36(0), "0")
    eq(PS.B36(35), "z")
    eq(PS.B36(36), "10")
    eq(PS.FromB36(PS.B36(11999999999880)), 11999999999880) -- past 2^31 and 2^32
    eq(PS.FromB36("A1"), nil)
    eq(PS.FromB36(""), nil)
    local n = 0
    local function newID() n = n + 1; return "ab12" .. n end
    local entries = {}
    for i = 1, 60 do entries[i] = { 2000 + i, 27 * i, 100 + i } end
    local msgs = PS.Pack("normal:Horde", NOW, entries, newID)
    eq(#msgs > 1, true)
    local back = {}
    for _, m in ipairs(msgs) do
        eq(#m <= 255, true)
        local house, at, items = PS.Unpack(m)
        eq(house, "normal:Horde")
        eq(at, NOW)
        for _, it in ipairs(items) do back[#back + 1] = it end
    end
    eq(#back, 60)
    eq(back[60][1], 2060)
    eq(back[60][2], 27 * 60)
    eq(back[60][3], 160)
    eq(PS.Unpack("ab12~P~normal:Horde~zz~1.2.3|x"), nil) -- stray characters
    eq(PS.Unpack("ab12~1~2~TBV1"), nil)
    -- What to send: changed price, big quantity change, a day old, never sent; profession items first.
    local own = { [10] = { min = 50, qty = 100 }, [11] = { min = 60, qty = 100 }, [12] = { min = 70, qty = 100 },
        [13] = { min = 80, qty = 100 }, [14] = { min = 90, qty = 10 }, [15] = { min = 5, qty = 1 } }
    local sent = { [10] = PS.Encode(50, 100, NOW - 60), [11] = PS.Encode(61, 100, NOW - 60),
        [12] = PS.Encode(70, 50, NOW - 60), [13] = PS.Encode(80, 100, NOW - 2 * DAY), [14] = PS.Encode(90, 11, NOW - 60) }
    local shared = { [10] = PS.Encode(40, 100, NOW - 30) } -- the channel heard 40 since: 50 goes out again
    local list = PS.Select(own, sent, shared, NOW, function(id) return id == 15 end)
    local ids = {}
    for _, e in ipairs(list) do ids[#ids + 1] = e[1] end
    eq(table.concat(ids, ","), "15,10,11,12,13") -- 14: quantity 11 -> 10 is not enough
end)

test("price sharing: taking prices in", function()
    local addon = loadAddon()
    local PS, A = addon.PriceShare, addon.Auction
    local own = { items = { [1] = A.Encode({ min = 100, qty = 5, at = NOW - 3600 }),
        [2] = A.Encode({ min = 100, qty = 5, at = NOW }) } }
    local store, held = { items = {} }, {}
    -- 1: newer than your scan, normal price: kept. 2: your scan is newer: yours wins. 3: no scan of yours: kept.
    local kept = PS.Accept(store, own, NOW - 60, { { 1, 110, 4 }, { 2, 120, 4 }, { 3, 7, 1 } }, NOW, "a", held, A.Decode)
    eq(kept, 2)
    eq(PS.Decode(store.items[1]).min, 110)
    eq(store.items[2], nil)
    -- An older share doesn't replace a newer one.
    eq(PS.Accept(store, own, NOW - 120, { { 3, 9, 1 } }, NOW, "b", held, A.Decode), 0)
    eq(PS.Decode(store.items[3]).min, 7)
    -- 20x off your recent scan: held until a second player says about the same.
    local k, waiting = PS.Accept(store, own, NOW - 30, { { 1, 2000, 1 } }, NOW, "a", held, A.Decode)
    eq(k, 0)
    eq(waiting, 1)
    eq(PS.Decode(store.items[1]).min, 110)
    k = PS.Accept(store, own, NOW - 20, { { 1, 2100, 1 } }, NOW, "b", held, A.Decode)
    eq(k, 1)
    eq(PS.Decode(store.items[1]).min, 2100)
    -- From the future, or older than 7 days: dropped.
    eq(PS.Accept(store, own, NOW + 3600, { { 4, 5, 1 } }, NOW, "c", held, A.Decode), 0)
    eq(PS.Accept(store, own, NOW - 8 * DAY, { { 4, 5, 1 } }, NOW, "c", held, A.Decode), 0)
    -- Pruning and claims.
    store.items[9] = PS.Encode(5, 1, NOW - 8 * DAY)
    eq(PS.Prune(store, NOW), 1)
    eq(PS.Loses(NOW, "aaaa", NOW + 1, "zzzz"), true) -- a newer scan wins
    eq(PS.Loses(NOW, "bbbb", NOW, "aaaa"), true)    -- same scan time: the lower hash
    eq(PS.Loses(NOW, "aaaa", NOW, "bbbb"), false)
    eq(PS.Loses(NOW, "aaaa", NOW - 5, "0000"), false)
end)

test("prices: seller's net after the cut matches the price server (server/packages/shared/test)", function()
    local Prices = loadAddon().Prices
    local f = assert(io.open("server/packages/shared/test/net_vectors.json", "rb"))
    local text = f:read("*a")
    f:close()
    local n = 0
    for unit, count, cut, net in text:gmatch("%[(%d+),%s*(%d+),%s*([%d%.]+),%s*(%d+)%]") do
        eq(Prices.Profit(0, tonumber(unit), tonumber(count), tonumber(cut)), tonumber(net))
        n = n + 1
    end
    eq(n >= 7, true)
end)

test("auction: nearest Blackwater auctioneer and materials saving", function()
    local A = loadAddon().Auction
    local spots = { { town = "Booty Bay", continent = 0, wx = 100, wy = 100 },
        { town = "Gadgetzan", continent = 1, wx = 500, wy = 500 }, { town = "Everlook", continent = 1, wx = 0, wy = 0 } }
    local function worldOf(s) return s.continent, s.wx, s.wy end
    local s, yards, route = A.NearestBlackwater(spots, { continent = 1, x = 450, y = 450 }, worldOf)
    eq(s.town, "Gadgetzan")
    eq(math.floor(yards + 0.5), 71)
    eq(route, nil)
    -- Only Booty Bay known: from Kalimdor, the boat from Ratchet.
    s, yards, route = A.NearestBlackwater({ spots[1] }, { continent = 1, x = 0, y = 0 }, worldOf)
    eq(s.town, "Booty Bay")
    eq(yards, nil)
    eq(route, "BW_ROUTE_RATCHET")
    eq(A.NearestBlackwater({ spots[1] }, nil, worldOf).town, "Booty Bay") -- position unknown
    -- Saving: only materials priced at both houses count.
    local mine = { [1] = 100, [2] = 50, [3] = 10 }
    local theirs = { [1] = 60, [2] = 70 }
    local save, cost = A.BlackwaterSaving({ { itemID = 1, need = 10 }, { itemID = 2, need = 2 }, { itemID = 3, need = 5 } },
        function(id) return mine[id] end, function(id) return theirs[id] end)
    eq(save, 400) -- (100 - 60) x 10; item 2 is dearer there; item 3 has no Blackwater price
    eq(cost, 1100)
end)

test("auction: auctioneers shared, agreed on, known and used for directions", function()
    local addon = loadAddon()
    local A, Net, Share = addon.Auction, addon.Net, addon.Share
    local bw = { name = "Auctioneer X", loc = { m = 1446, x = 52.1, y = 28.4 }, side = "Blackwater", sides = "H",
        seenAt = NOW - 60 }
    local text, _, _, stats = Share.Encode({}, "b", "v", nil, { auctioneers = { [9001] = bw,
        [9002] = { name = "No place", side = "faction", seenAt = NOW } } }) -- no location: left out
    eq(stats.auctioneers, 1)
    local v, t, c, d, auc = Share.Decode(text)
    eq(next(v), nil)
    eq(auc[9001].side, "Blackwater")
    eq(auc[9001].loc.x, 52.1)
    eq(auc[9001].sides, "H")
    eq(auc[9002], nil)
    -- Older copies skip the A lines: nothing else is decoded from them.
    eq(#c, 0)
    eq(next(t), nil)
    eq(next(d), nil)
    -- Two players agreeing make it count; one doesn't.
    local heard = {}
    local kept, info = Net.Accept(heard, text, "aaaa", NOW)
    eq(kept, 1)
    eq(info.auctioneers[9001].side, "Blackwater")
    eq(Net.BestAll(heard, "auctioneers")[9001].agree, 1)
    Net.Accept(heard, text, "bbbb", NOW)
    eq(Net.BestAll(heard, "auctioneers")[9001].agree, 2)
    local other = Share.Encode({}, "b", "v", nil, { auctioneers = { [9001] = { name = "Auctioneer X",
        loc = bw.loc, side = "faction", seenAt = NOW } } })
    Net.Accept(heard, other, "cccc", NOW)
    eq(Net.BestAll(heard, "auctioneers")[9001].side, "Blackwater") -- 2 against 1
    eq(Net.CleanAuctioneer({ name = "X", side = "Goblins", loc = bw.loc }, NOW), nil)
    eq(Net.CleanAuctioneer({ name = "X", side = "faction" }, NOW), nil)
    -- Catch-up and passing along include them.
    eq(#Net.SyncReports(heard, { auctioneers = { [9003] = bw } }, NOW, 7, 100), 4)
    eq(#Net.Unrelayed(heard, 100, "cccc"), 2)
    eq(Net.Fingerprint("auctioneer", bw) ~= Net.Fingerprint("auctioneer", { name = "Auctioneer X", side = "faction" }),
        true)
    -- Which house: your own visits, the probe list, the shipped list, then 2+ players; zone guesses
    -- saved in auctionNpcs are known but not sure.
    local heardBest = Net.BestAll(heard, "auctioneers")
    local db = { auctioneers = {}, auctionNpcs = { [7777] = "faction" } }
    eq(select(2, A.KnownSide(15681, db, nil, nil)), true)
    eq(A.KnownSide(15681, db, nil, nil), "Blackwater")
    eq(A.KnownSide(8724, db, addon.CommunityAuctioneers, nil), "faction")
    local side, sure = A.KnownSide(9001, db, nil, heardBest)
    eq(side, "Blackwater")
    eq(sure, true)
    side, sure = A.KnownSide(7777, db, nil, heardBest)
    eq(side, "faction")
    eq(sure, false)
    eq(A.KnownSide(nil, db, nil, heardBest), nil)
    -- Directions: built-in spots first, then other Blackwater auctioneers with a place.
    local spots = A.BlackwaterSpots(A.BLACKWATER_SPOTS, { addon.CommunityAuctioneers, heardBest,
        { [9004] = { name = "One player", side = "Blackwater", loc = bw.loc, heard = true, agree = 1 } } },
        function(m) return m == 1446 and "Tanaris" or nil end)
    local times = {}
    for _, sp in ipairs(spots) do times[sp.npc] = (times[sp.npc] or 0) + 1 end
    eq(spots[1].npc, 15681)
    eq(times[15681], 1)   -- not again from the shipped list
    eq(times[8661], 1)    -- shipped (Gadgetzan)
    eq(times[8722], nil)  -- a faction auctioneer
    eq(times[9004], nil)  -- one player only
    local last = spots[#spots]
    eq(last.npc, 9001)    -- heard, 2 players: after the shipped ones
    eq(last.town, "Tanaris")
    eq(last.zone, nil)
end)

test("net: protocol tag on every message and newer Tradebook seen", function()
    local Net = loadAddon().Net
    eq(Net.ProtocolTag(1), "")
    eq(Net.ProtocolTag(2), "g")
    eq(Net.ProtocolOf("a3f1c~1~2~TBV1"), 1)   -- before 2.0: hex tag
    eq(Net.ProtocolOf("ga3f1c~CTL~SYNC"), 2)
    eq(Net.ProtocolOf(Net.ProtocolTag(Net.PROTOCOL) .. "0000~P~x"), Net.PROTOCOL)
    eq(Net.ProtocolOf("~x"), nil)
    -- Older copies' patterns still take a tagged message.
    eq(("g12ab3~1~1~TBV1"):match("^(%w+)~(%d+)~(%d+)~(.*)$") ~= nil, true)
    eq(Net.Control("g12ab~CTL~SYNC~5"), "SYNC")
    -- Versions.
    eq(Net.IsNewer("2.0.0", "1.18.3"), true)
    eq(Net.IsNewer("v1.18.10", "1.18.9"), true)
    eq(Net.IsNewer("1.18.3", "1.18.3"), false)
    eq(Net.IsNewer("2.1", "2.0.5"), true)
    eq(Net.IsNewer("2.0.0", "@project-version@"), false) -- a development copy is never told
    eq(Net.IsNewer("?", "1.0.0"), false)
    -- Two players before the note; each player counts once; then not again.
    local seen = {}
    eq(Net.CountNewer(seen, "a", "2.1.0", 2, "2.0.0", 2), nil)
    eq(Net.CountNewer(seen, "a", "2.1.0", 2, "2.0.0", 2), nil)
    local what, v = Net.CountNewer(seen, "b", "v2.1", 2, "2.0.0", 2)
    eq(what, "version")
    eq(v, "2.1.0")
    eq(Net.CountNewer(seen, "c", "2.1.0", 2, "2.0.0", 2), nil)
    eq(Net.CountNewer(seen, "d", "1.18.3", 1, "2.0.0", 2), nil) -- older: nothing
    -- A newer message format (no version known from it).
    seen = {}
    eq(Net.CountNewer(seen, "a", nil, 3, "2.0.0", 2), nil)
    what, v = Net.CountNewer(seen, "b", nil, 3, "2.0.0", 2)
    eq(what, "protocol")
    eq(v, 3)
end)

test("recipes: extras by top category in any language", function()
    local addon = loadAddon()
    local R, P = addon.Recipes, addon.Professions
    local alchemy, smithing = P.Get(171), P.Get(164)
    eq(R.IsExtra(alchemy, 2424, "연금술", "Alchemy", false), nil)  -- its own top category, Korean name
    eq(R.IsExtra(alchemy, 2592, "SEASON OF DISCOVERY", "Alchemy", true), true)
    eq(R.IsExtra(alchemy, nil, nil, "Alchemy", true), nil)        -- category unknown: shown
    eq(R.IsExtra(smithing, 9999, "SEASON OF DISCOVERY", "Blacksmithing", true), true) -- by name, English
    eq(R.IsExtra(smithing, 9999, "대장기술", "Blacksmithing", false), nil)          -- other languages: shown
    -- Saved marks from before the fix are repaired: a Korean client's learned Alchemy recipe was hidden.
    local db = { categories = { [2424] = { n = "연금술" }, [2450] = { n = "비약", p = 2424 },
        [2592] = { n = "SEASON OF DISCOVERY" } },
        recipes = { [1] = { s = 171, c = 2450, x = true }, [2] = { s = 171, c = 2592 }, [3] = { s = 171, c = 2450 } } }
    eq(R.FixExtras(db, false), 2)
    eq(db.recipes[1].x, nil)
    eq(db.recipes[2].x, true)
    eq(db.recipes[3].x, nil)
    eq(R.FixExtras(db, false), 0)
end)

test("price sharing: catch-up parts and whispers", function()
    local addon = loadAddon()
    local PS, A, N = addon.PriceShare, addon.Auction, addon.Net
    local own = { [8] = A.Encode({ min = 100, qty = 5, at = NOW - 600 }),
        [16] = A.Encode({ min = 50, qty = 2, at = NOW - 9 * DAY }), -- too old
        [9] = A.Encode({ min = 70, qty = 1, at = NOW - 600 }) }
    local shared = { [8] = PS.Encode(90, 3, NOW - 7200), -- older than own: own wins
        [24] = PS.Encode(30, 1, NOW - 300), [32] = PS.Encode(40, 1, NOW - 4000) }
    eq(PS.Newest(own, shared, A.Decode, NOW), NOW - 300)
    eq(PS.Newest({}, {}, A.Decode, NOW), 0)
    local function prof(id) return id == 32 end
    -- Part 0 (IDs divisible by 8), newer than an hour ago: 32 (profession) first, then newest first.
    local list = PS.CatchList(own, shared, NOW - 3600, { [0] = true }, NOW, prof, A.Decode)
    eq(#list, 2) -- 32 is older than `since`; 16 too old; 9 another part
    eq(list[1][1], 24)
    eq(list[2][1], 8)
    eq(list[2][2], 100)
    list = PS.CatchList(own, shared, 0, { [0] = true, [1] = true }, NOW, prof, A.Decode)
    eq(list[1][1], 32) -- profession first
    eq(#list, 4)
    -- Same-time items share a message; each message carries its own scan time.
    local n = 0
    local function newID() n = n + 1 return "m" .. n end
    local msgs = PS.PackRuns("normal:Horde", list, newID)
    eq(#msgs, 3) -- 32 | 24 | 8 and 9 (both NOW - 600)
    local house, at, items = PS.Unpack(msgs[3])
    eq(house, "normal:Horde")
    eq(at, NOW - 600)
    eq(#items, 2)
    -- Fresher data claims sooner; parts in order.
    assert(PS.CatchWait(NOW - 60, NOW, 0) < PS.CatchWait(NOW - 5 * 3600, NOW, 0))
    eq(PS.CatchWait(NOW - 30 * DAY, NOW, 1), 10.5)
    eq(PS.NextPart({ [0] = true, [1] = true }), 2)
    local all = {}
    for p = 0, PS.PARTS - 1 do all[p] = true end
    eq(PS.NextPart(all), nil)
    -- "No player named" lines.
    local fmt = "No player named '%s' is currently playing."
    eq(N.NotFoundName("No player named 'Aa Bb' is currently playing.", fmt), "Aa Bb")
    eq(N.NotFoundName("Something else.", fmt), nil)
    eq(N.NotFoundName("x", nil), nil)
end)

test("auction: tooltip trend and house order", function()
    local A = loadAddon().Auction
    local today = math.floor(NOW / DAY)
    -- Earlier days average 100; now 120: +20%. Today's own low is left out of the average.
    eq(A.Trend({ min = 120, at = NOW, days = { { today, 120 }, { today - 1, 90 }, { today - 2, 110 } } }), 20)
    eq(A.Trend({ min = 120, at = NOW, days = { { today, 120 }, { today - 1, 90 } } }), nil) -- one earlier day
    eq(A.Trend({ min = 80, at = NOW, days = { { today - 1, 100 }, { today - 3, 100 } } }), -20)
    eq(table.concat(A.SidesFor("Horde"), ","), "Horde,Alliance,Blackwater")
    eq(table.concat(A.SidesFor("Alliance"), ","), "Alliance,Horde,Blackwater")
    eq(table.concat(A.SidesFor("Blackwater"), ","), "Blackwater,Horde,Alliance")
end)

test("dev: AH probe tallies the lowest unit buyout and quantity per item", function()
    SlashCmdList = SlashCmdList or {}
    assert(loadfile("dev/TradebookDev/Dev.lua"))()
    assert(loadfile("dev/TradebookDev/AhProbe.lua"))()
    local D, items = TradebookDev, {}
    D.AhAdd(items, 2589, 20, 1000) -- 50 each
    D.AhAdd(items, 2589, 5, 200)   -- 40 each: lowest
    D.AhAdd(items, 2589, 3, 0)     -- bid only: counts toward quantity, not the price
    D.AhAdd(items, 14047, 1, 0)
    eq(items[2589].min, 40)
    eq(items[2589].qty, 28)
    eq(items[2589].n, 3)
    eq(D.AhItemsString(items), "2589:40:28;14047:0:1")
    local big = {}
    D.AhAdd(big, 19225, 120, 11999999999880) -- seen in game: past 2^31, %d overflowed there
    eq(D.AhItemsString(big), "19225:99999999999:120")
    eq(D.AhRuleset(false, false), "Normal")
    eq(D.AhRuleset(true, true), "RP-PvP")
    eq(D.AhRuleset(nil, nil), "unknown")
end)

test("dev: net test pings pack and parse", function()
    SlashCmdList = SlashCmdList or {}
    assert(loadfile("dev/TradebookDev/Dev.lua"))()
    assert(loadfile("dev/TradebookDev/AhProbe.lua"))()
    assert(loadfile("dev/TradebookDev/NetTest.lua"))()
    local D = TradebookDev
    local ping = { session = "a1b2", kind = "C", n = 3, faction = "Horde", ruleset = "Normal" }
    eq(D.NetTestPack(ping), "a1b2~C~3~Horde~Normal")
    local back = D.NetTestParse("a1b2~C~3~Horde~Normal")
    eq(back.kind, "C")
    eq(back.n, 3)
    eq(back.faction, "Horde")
    local reply = { session = "ffff", kind = "R", n = 3, faction = "Alliance", ruleset = "Normal",
        toSession = "a1b2", toKind = "C" }
    local r = D.NetTestParse(D.NetTestPack(reply))
    eq(r.toSession, "a1b2")
    eq(r.toKind, "C")
    eq(D.NetTestParse("a1b2~R~3~Horde~Normal"), nil) -- a reply must name the ping
    eq(D.NetTestParse("a1b2~C~3~Horde~Normal~x"), nil)
    eq(D.NetTestParse("hello"), nil)
    eq(D.NetTestParse(nil), nil)
    eq(#D.NetTestLines({ log = {} }), 1)
end)

test("dev: whisper rate test messages", function()
    SlashCmdList = SlashCmdList or {}
    assert(loadfile("dev/TradebookDev/Dev.lua"))()
    assert(loadfile("dev/TradebookDev/NetTest.lua"))()
    local D = TradebookDev
    local msg = D.NetRatePack("a1b2", 3, 17, 80)
    eq(#msg, 255)
    local m = D.NetRateParse(msg)
    eq(m.kind, "T")
    eq(m.phase, 3)
    eq(m.n, 17)
    eq(m.total, 80)
    local s = D.NetRateParse(D.NetRateSummary("a1b2", 2, 12, 10, 2, 19.96))
    eq(s.kind, "S")
    eq(s.got, 12)
    eq(s.second, 2)
    eq(s.span, 20)
    eq(D.NetRateParse("a1b2~C~3~Horde~Normal"), nil) -- a ping is not a rate message
    eq(D.NetTestParse(msg), nil)
    eq(D.NetRateTotal({ lanes = 8, each = 0.75, secs = 60 }), 360)
    local lines = D.NetTestLines({ log = { { at = 0, dir = "rate", phase = 1, to = "A B", lanes = 1, each = 1,
        secs = 20, sent = 20, ok = 20, refused = "", got = 20, first = 10, second = 10, span = 19 } } })
    assert(lines[1]:find("got 20 %(10 %+ 10%) over 19.0 s"), lines[1])
end)

test("dev: counts what came in since the last import", function()
    SlashCmdList = SlashCmdList or {}
    assert(loadfile("dev/TradebookDev/Dev.lua"))()
    local log = {
        { at = 50, who = "a", v = 9, vn = 9, t = 0, tn = 0, c = 0, d = 0 }, -- before the import
        { at = 150, who = "a", v = 2, vn = 1, t = 1, tn = 1, c = 3, d = 0 },
        { at = 160, who = "b", v = 1, vn = 0, t = 0, tn = 0, c = 0, d = 4 },
        { at = 170, who = "a", v = 0, vn = 0, t = 0, tn = 0, c = 1, d = 2 },
    }
    local s = TradebookDev.SinceImport(log, 100)
    eq(s.vendors, 3)
    eq(s.newVendors, 1)
    eq(s.trainers, 1)
    eq(s.confirms, 4)
    eq(s.disenchantPlayers, 2)
    eq(s.players, 2)
    eq(TradebookDev.SinceImport(log, 200).messages, 0, "all imported")
    eq(TradebookDev.SinceText(TradebookDev.SinceImport(log, 200), 200), nil)
    local heard = { [1] = { agree = 2 }, [2] = { agree = 1 }, [3] = { agree = 3 }, [4] = {} }
    local known = { [3] = true }
    eq(TradebookDev.Confirmed(heard, function(npc) return not known[npc] end), 1, "2+ players, not in the data yet")
    local text = TradebookDev.SinceText(s, 0, { vendors = 2, trainers = 0 })
    assert(text:find("3 vendors (1 new, 2 Confirmed)", 1, true), text)
    assert(TradebookDev.SinceText(TradebookDev.SinceImport(log, 200), 0, { vendors = 1, trainers = 0 }),
        "confirmed shows even with no new messages")
end)

---------------------------------------------------------------------------
-- prices (Auctionator)
---------------------------------------------------------------------------

test("cheapest price prefers the vendor when it is cheaper or equal", function()
    local P = ns.Prices
    eq(select(2, P.Cheapest({ vendor = 50, auction = 80 })), "vendor")
    eq(select(2, P.Cheapest({ vendor = 90, auction = 80 })), "auction")
    eq(P.Cheapest({ vendor = 80, auction = 80 }), 80)
    eq(P.Cheapest({ auction = 7 }), 7)
    eq(P.Cheapest({}), nil)
    eq(P.Cheapest(nil), nil)
end)

test("craft cost sums priced materials and counts unpriced ones", function()
    local prices = { [1] = { auction = 100 }, [2] = { vendor = 25, auction = 40 }, [3] = {} }
    local lookup = function(id) return prices[id] end
    local total, unpriced = ns.Prices.CraftCost({
        { itemID = 1, need = 3 }, { itemID = 2, need = 4 }, { itemID = 3, need = 1 },
    }, lookup)
    eq(total, 400)
    eq(unpriced, 1)
    eq(select(2, ns.Prices.CraftCost({}, lookup)), 0)
end)

test("profit takes the auction house cut off the sale", function()
    local value, profit = ns.Prices.Profit(500, 1000, 2)
    eq(value, 1900)
    eq(profit, 1400)
    eq(ns.Prices.Profit(500, nil, 1), nil, "no auction price")
end)

test("list profit: buy every material, sell to a vendor or at auction", function()
    local prices = { [1] = { auction = 100 }, [2] = { vendor = 25, auction = 40 }, [3] = {} }
    local lookup = function(id) return prices[id] end
    local mats = { { itemID = 1, need = 3 }, { itemID = 2, need = 4 } } -- 300 + 100 = 400
    local profit, cost, value = ns.Prices.ListProfit(mats, 2, "vendor", 150, lookup)
    eq(cost, 400); eq(value, 300); eq(profit, -100)
    local p2, _, v2 = ns.Prices.ListProfit(mats, 1, "auction", 1000, lookup)
    eq(v2, 950, "auction house cut"); eq(p2, 550)
    eq(ns.Prices.ListProfit(mats, 1, "auction", nil, lookup), nil, "no sale price")
    eq(ns.Prices.ListProfit({ { itemID = 3, need = 1 } }, 1, "vendor", 100, lookup), nil, "a material without a price")
    eq(ns.Prices.ListProfit({}, 1, "vendor", 100, lookup), nil, "no materials")
    eq(ns.Prices.ListProfit(mats, 1, "off", 100, lookup), nil, "off")
    eq(ns.Prices.RoundForList(12345), 12300)
    eq(ns.Prices.RoundForList(-25678), -25700)
    eq(ns.Prices.RoundForList(9999), 9999)
end)

test("No Merchant's Favor hides recipes only bought with favor", function()
    eq(ns.Sources.NeedsFavor(1213622), true, "Enchant Gloves - Holy Power: supply camp only")
    eq(ns.Sources.NeedsFavor(2163), false, "White Leather Jerkin: dropped, no favor")
    -- Any recipe that costs favor but a trainer teaches or a mob drops stays.
    for id, o in pairs(ns.RecipeVendors) do
        if o.fv then
            local k = ns.Sources.Kinds(id)
            if k and (k.trainer or k.drop) then eq(ns.Sources.NeedsFavor(id), false, "other source " .. id) end
        end
    end
end)

test("tabs wrap onto more rows only when they don't fit", function()
    local wrap = ns.util.WrapRows
    local rows = wrap({ 50, 50, 50 }, 200, 300, 3)
    eq(#rows, 1, "all fit")
    rows = wrap({ 50, 50, 50, 50, 50 }, 110, 300, 3) -- first row: 50 + 3 + 50 = 103
    eq(#rows, 2); eq(#rows[1], 2); eq(rows[2][1], 3); eq(#rows[2], 3)
    rows = wrap({ 120, 40 }, 100, 100, 3)
    eq(#rows[1], 1, "a row always takes one tab, even a too-wide one"); eq(rows[2][1], 2)
    eq(#wrap({}, 100, 100, 3), 0)
end)

test("game vendor prices only for items a vendor sells", function()
    local real = ns.VendorPrices
    ns.VendorPrices = { [2320] = 10, [3371] = 4 }
    local sold = function(id) return id == 2320 end
    eq(ns.Prices.GameVendorPrice(2320, sold), 10, "Coarse Thread")
    eq(ns.Prices.GameVendorPrice(3371, sold), nil, "has a buy price but no vendor sells it")
    eq(ns.Prices.GameVendorPrice(999, sold), nil)
    ns.VendorPrices = real
end)

test("shopping list split: vendor vs auction house", function()
    local prices = { [1] = { vendor = 10 }, [2] = { auction = 50, vendor = 80 }, [3] = { auction = 5, vendor = 10 }, [4] = {} }
    local split = ns.Prices.SplitShopping({
        { itemID = 1, missing = 3 }, { itemID = 2, missing = 2 }, { itemID = 3, missing = 1 }, { itemID = 4, missing = 7 },
    }, function(id) return prices[id] end)
    eq(#split.vendor.items, 1, "thread: vendor")
    eq(split.vendor.total, 30)
    eq(#split.auction.items, 3, "cheaper at auction, or no price")
    eq(split.auction.total, 105)
    eq(split.auction.unpriced, 1)
    eq(split.vendor.items[1].unit, 10)
end)

test("money text", function()
    eq(ns.Prices.MoneyText(12345), "1g 23s 45c")
    eq(ns.Prices.MoneyText(10000), "1g")
    eq(ns.Prices.MoneyText(0), "0c")
    eq(ns.Prices.MoneyText(-250), "-2s 50c")
end)

test("net: channels (lanes), their prefixes, how many to join, send results", function()
    local N = ns.Net
    eq(N.LaneName(1), "TradebookShare")
    eq(N.LaneName(3), "TradebookShare3")
    eq(N.LanePrefix(1), "TRADEBOOK")
    eq(N.LanePrefix(5), "TRADEBOOK5")
    eq(N.LaneOfPrefix("TRADEBOOK"), 1)
    eq(N.LaneOfPrefix("TRADEBOOK4"), 4)
    eq(N.LaneOfPrefix("TRADEBOOK9"), nil, "beyond the lanes")
    eq(N.LaneOfPrefix("TRADEBOOK1"), nil)
    eq(N.LaneOfPrefix("TBRATE1"), nil)
    eq(N.LaneOfChannel("TradebookShare2"), 2)
    eq(N.LaneOfChannel("TradebookRateTest"), nil)
    eq(N.LaneOfChannel("General - Durotar"), nil)
    -- 20 channels at most, 5 kept free: in 7 (lane 1 counted) -> all 4 extra; in 13 -> 2; in 16 -> none
    eq(N.ExtraLanes(7, 20, 5, 5), 4)
    eq(N.ExtraLanes(13, 20, 5, 5), 2)
    eq(N.ExtraLanes(16, 20, 5, 5), 0)
    -- Free numbers below 6 get a placeholder while joining: General 1 and Trade 2 in use
    eq(table.concat(N.FreeBelow({ [1] = true, [2] = true, [7] = true }, 6), ","), "3,4,5")
    eq(#N.FreeBelow({ [1] = true, [2] = true, [3] = true, [4] = true, [5] = true }, 6), 0)
    local E = { AddonMessageThrottle = 3, ChannelThrottle = 8, InvalidChannel = 7, Success = 0, GeneralError = 9 }
    eq(N.SendOutcome(nil, E), "sent", "older clients return nothing")
    eq(N.SendOutcome(0, E), "sent")
    eq(N.SendOutcome(3, E), "backoff")
    eq(N.SendOutcome(8, E), "backoff")
    eq(N.SendOutcome(7, E), "gone")
    eq(N.SendOutcome(9, E), "sent", "other errors: dropped as before")
    -- a copy sending on every lane must stay under what receivers allow from one player
    eq(N.SENDER_LIMIT >= N.LANES * 60 / N.INTERVAL, true, "sender limit covers all lanes")
end)

test("net: share text survives chunking, any part order, and rejects bad parts", function()
    local N = ns.Net
    local lines = { "TBV1~b~v~1~0", "V~5~Odd ^ Name~1453~50.1~60.2~100" }
    for i = 1, 60 do lines[#lines + 1] = ("I~%d~%d~-1~"):format(1000 + i, i * 10) end
    local text = table.concat(lines, "\n")
    local parts = assert(N.Chunk(text, "a1"))
    assert(#parts > 1, "long text is split")
    for _, p in ipairs(parts) do assert(#p <= 255, "fits in one addon message") end
    local asm = N.NewAssembler()
    local full
    for i = #parts, 1, -1 do full = N.Feed(asm, "p1", parts[i], 0) or full end
    local back = assert(ns.Share.Decode(full))
    eq(back[5].name, "Odd   Name", "a ^ in a name can't break the lines")
    eq(back[5].items[1060].p, 600)
    eq(N.Feed(asm, "p1", "junk", 0), nil)
    eq(N.Feed(asm, "p1", "a2~3~2~x", 0), nil, "part beyond the total")
    eq(N.Feed(asm, "p1", "a3~1~99~x", 0), nil, "too many parts")
    -- unfinished texts expire
    N.Feed(asm, "p2", "b1~1~2~TBV1", 0)
    eq(asm.n, 1)
    N.Feed(asm, "p3", "c1~1~2~TBV1", 1000)
    eq(asm.pending["p2/b1"], nil, "expired")
end)

test("net: heard vendors are checked, and agreeing players confirm them", function()
    local N, S = ns.Net, ns.Share
    local NOW_T = 1800000000
    local v = { name = "Pawani", seenAt = NOW_T - 60, loc = { m = 1453, x = 50, y = 60 },
        items = { [2320] = { p = 10, s = -1 }, [252941] = { s = -1, c = "currency:3402:90" } } }
    local text = S.Encode({ [248201] = v }, "b", "v")
    local heard = {}
    eq(N.Accept(heard, text, "aaaa", NOW_T), 1)
    local best = N.BestAll(heard, "vendors")[248201]
    eq(best.name, "Pawani")
    eq(best.agree, 1, "one player: unconfirmed")
    eq(N.Accept(heard, text, "bbbb", NOW_T + 1), 1)
    eq(N.BestAll(heard, "vendors")[248201].agree, 2, "two players agree")
    -- a third player with a different price doesn't beat the two who agree
    local odd = { name = "Pawani", seenAt = NOW_T, loc = v.loc, items = { [2320] = { p = 99, s = -1 } } }
    N.Accept(heard, S.Encode({ [248201] = odd }, "b", "v"), "cccc", NOW_T + 2)
    best = N.BestAll(heard, "vendors")[248201]
    eq(best.items[2320].p, 10)
    eq(best.agree, 2)
    -- a fourth player replaces the oldest report (3 kept)
    N.Accept(heard, text, "dddd", NOW_T + 5)
    local n = 0
    for _ in pairs(heard.vendors[248201].reports) do n = n + 1 end
    eq(n, N.MAX_REPORTERS)
    -- bad data is dropped
    eq(N.CleanVendor({ name = "X", items = { [1] = { p = -5 } } }, NOW_T), nil, "negative price")
    eq(N.CleanVendor({ name = "X", loc = { m = 1, x = 500, y = 1 }, items = { [1] = { p = 1 } } }, NOW_T), nil, "off the map")
    eq(N.CleanVendor({ name = "X", items = {} }, NOW_T), nil, "sells nothing")
    eq(N.CleanVendor({ name = string.rep("x", 80), items = { [1] = { p = 1 } } }, NOW_T), nil, "name too long")
    eq(N.CleanVendor({ name = "X", seenAt = NOW_T * 2, items = { [1] = { p = 1 } } }, NOW_T).seenAt, NOW_T,
        "a time in the future becomes now")
    -- confirmations and trainers
    eq(N.Accept(heard, "TBV1~b~v~1~0\nC~3399~" .. NOW_T, "aaaa", NOW_T), 1)
    eq(heard.confirms.vendor[3399].aaaa, NOW_T)
    local t = { [3399] = { name = "Zamja", skill = 185, seenAt = NOW_T, services = { "Spiced Wolf Meat||used|0|Cooking 10|50|" } } }
    N.Accept(heard, S.Encode({}, "b", "v", t), "aaaa", NOW_T)
    eq(N.BestAll(heard, "trainers")[3399].services[1], "Spiced Wolf Meat||used|0|Cooking 10|50|")
    -- the Vendors tab keeps how many agree
    local items = ns.VendorDB.AddSaved({}, N.BestAll(heard, "vendors"), "players")
    eq(items[2320].vendors[248201].agree, 2)
    eq(items[2320].vendors[248201].source, "players")
end)

test("vendors tab: items no vendor sells, by name", function()
    local V = ns.VendorDB
    local all = { { itemID = 1, name = "Copper Bar" }, { itemID = 2, name = "Copper Ore" },
        { itemID = 3, name = "Linen Cloth" }, { itemID = 4, name = "Coarse Thread" } }
    local vendorItems = { [4] = { vendors = { [9] = {} } }, [2] = { vendors = { [9] = {} } } }
    local classes = { [1] = 7, [2] = 7, [3] = 7 }
    local out = V.WithoutVendors(all, vendorItems, { [2] = "Copper Ore" }, "copper")
    eq(#out, 2)
    eq(out[1].name, "Copper Bar")
    eq(out[1].noVendor, "none")
    eq(out[2].name, "Copper Ore")
    eq(out[2].noVendor, "filtered", "a vendor sells it, but not one passing the filters")
    eq(#V.WithoutVendors(all, vendorItems, {}, "thread"), 0, "sold by a vendor: listed with its vendors")
    eq(#V.WithoutVendors(all, vendorItems, {}, "linen", function(id) return classes[id] == 2 end), 0, "item type filter")
    eq(#V.WithoutVendors(nil, vendorItems, {}, "linen"), 0, "no Questie")
end)

test("net: your own characters' hashes", function()
    local N = ns.Net
    local own = N.OwnHashes({ ["Ann-Smith"] = {}, ["Bob-Jones"] = {} })
    eq(own[N.Hash("Ann Smith")], true, "as Forever names senders")
    eq(own[N.Hash("Bob-Jones")], true)
    eq(own[N.Hash("Bob")], true)
    eq(own[N.Hash("Cat Smith")], nil)
    -- your own reports passed back to you are dropped from heard data
    local me, other = N.Hash("Ann Smith"), "0badf00d"
    local heard = { vendors = { [1] = { reports = { [me] = { at = 1, e = {} }, [other] = { at = 1, e = {} } } },
        [2] = { reports = { [me] = { at = 1, e = {} } } } },
        de = { [me] = { at = 1, bands = {} }, [other] = { at = 1, bands = {} } },
        confirms = { vendor = { [5] = { [me] = 1, [other] = 1 } } } }
    eq(N.ForgetMine(heard, { ["Ann-Smith"] = {} }), 4)
    eq(heard.vendors[1].reports[me], nil)
    assert(heard.vendors[1].reports[other])
    eq(heard.vendors[2], nil, "nothing left of that NPC")
    eq(heard.de[me], nil)
    eq(heard.confirms.vendor[5][me], nil)
    eq(heard.confirms.vendor[5][other], 1)
end)

test("net: a scan goes out again only when something changed", function()
    local N = ns.Net
    local e = { name = "Mahu", seenAt = 100, loc = { m = 1, x = 10, y = 10 },
        items = { [2320] = { p = 10, s = -1 }, [2321] = { p = 50, s = 3 } } }
    local fp = N.Fingerprint("vendor", e, nil)
    -- another visit: new date, standing elsewhere, limited stock sold down
    local again = { name = "Mahu", seenAt = 900, loc = { m = 1, x = 11, y = 12 },
        items = { [2320] = { p = 10, s = -1 }, [2321] = { p = 50, s = 1 } } }
    eq(N.Fingerprint("vendor", again, nil), fp, "same vendor, nothing new")
    again.items[2322] = { p = 5, s = -1 }
    assert(N.Fingerprint("vendor", again, nil) ~= fp, "a new item")
    local pricier = { name = "Mahu", items = { [2320] = { p = 12, s = -1 }, [2321] = { p = 50, s = 3 } } }
    assert(N.Fingerprint("vendor", pricier, nil) ~= fp, "a new price")
    -- matching the community data: a confirmation, the same every visit
    eq(N.Fingerprint("vendor", e, { loc = { m = 1, x = 10, y = 10 }, items = { [2320] = { p = 10 }, [2321] = { p = 50 } } }), "C")
    local t = { name = "Tarn", skill = 165, services = { "a||used|1|0|10|prof" } }
    local tfp = N.Fingerprint("trainer", t, nil)
    eq(N.Fingerprint("trainer", { name = "Tarn", skill = 165, seenAt = 5, services = { "a||used|1|0|10|prof" } }, nil), tfp)
    local more = { name = "Tarn", skill = 165, services = { "a||used|1|0|10|prof", "b||used|1|0|10|prof" } }
    assert(N.Fingerprint("trainer", more, nil) ~= tfp, "a new service")
    -- when to send
    eq(N.ShouldSend(nil, fp), true, "first visit")
    eq(N.ShouldSend({ fp = fp }, fp), false, "nothing new")
    eq(N.ShouldSend({ fp = "x" }, fp), true, "something changed")
    eq(N.ShouldSend({ seen = 100, at = 1 }, fp), true, "sent by an older version: once more")
    eq(N.ShouldSend({ fp = fp }, fp, true), true, "a collector came online and none was there when it went out")
    eq(N.ShouldSend({ fp = fp, collector = true }, fp, true), false, "a collector was online when it went out")
end)

test("net: passing heard reports along to a collector", function()
    local N, S = ns.Net, ns.Share
    -- Control messages, and the wire format doesn't take them as data.
    local what, arg = N.Control("ab12~CTL~ACK~ab12f")
    eq(what, "ACK")
    eq(arg, "ab12f")
    eq(N.Control("ab12~CTL~HELLO"), "HELLO")
    eq(N.Control("ab121~1~1~TBV1~x"), nil)
    eq(N.Feed(N.NewAssembler(), "x", "ab12~CTL~HELLO", 0), nil, "older copies ignore control messages")
    -- A heard vendor, passed along for player 0badf00d.
    local text = S.Encode({ [3005] = { name = "Mahu", seenAt = 100, items = { [2320] = { p = 10, s = -1 } } } }, "b", "v")
    local relay = N.RelayText(text, "0badf00d")
    assert(relay:sub(1, 5) == "TBR1~", relay)
    local who, back = N.ParseRelay(relay)
    eq(who, "0badf00d")
    eq(back, (text:gsub("^(TBV1[^\n]*)", "%1\nR~0badf00d")), "the R line stays; Decode skips it")
    local vendors = S.Decode(back)
    eq(vendors[3005].name, "Mahu")
    eq(S.Decode(relay), nil, "a regular copy (old or new) doesn't take passed-along text")
    eq(N.ParseRelay(text), nil)
    -- It survives being cut into messages and put back together.
    local asm = N.NewAssembler()
    local got
    for _, part in ipairs(N.Chunk(relay, "ab12f")) do got = N.Feed(asm, "relayer", part, 0) or got end
    eq(N.ParseRelay(got), "0badf00d")
    -- Which heard reports still wait for a collector.
    local heard = {}
    N.Accept(heard, text, "aaaa", 100)
    local de = { [4] = { n = 1, mats = { [10940] = { t = 1, q = 1, lo = 1, hi = 1 } } } }
    N.Accept(heard, S.Encode({}, "b", "v", nil, { disenchants = de }), "bbbb", 100)
    local refs = N.Unrelayed(heard, 10)
    eq(#refs, 2)
    eq(#N.Unrelayed(heard, 10, "aaaa"), 1, "the collector's own reports aren't sent back to it")
    eq(#N.Unrelayed(heard, 1), 1, "at most `limit`")
    for _, ref in ipairs(refs) do ref.rec.relayed = true end
    eq(#N.Unrelayed(heard, 10), 0, "received: not sent again")
    eq(N.Accept(heard, text, "aaaa", 200), 0, "the same scan again: nothing new")
    eq(#N.Unrelayed(heard, 10), 0)
    local newer = S.Encode({ [3005] = { name = "Mahu", seenAt = 150, items = { [2320] = { p = 10, s = -1 } } } }, "b", "v")
    N.Accept(heard, newer, "aaaa", 200)
    eq(#N.Unrelayed(heard, 10), 1, "a newer report from that player waits again")
end)

test("net: catching up a player who just came online", function()
    local N, S = ns.Net, ns.Share
    local function vendor(seen, p)
        return S.Encode({ [3005] = { name = "Mahu", seenAt = seen, items = { [2320] = { p = p or 10, s = -1 } } } }, "b", "v")
    end
    local heard = {}
    -- passed along (indirect): shown, but counts for nobody agreeing
    N.Accept(heard, vendor(100), "aaaa", 100, true)
    N.Accept(heard, vendor(100), "bbbb", 100, true)
    local best = N.BestAll(heard, "vendors")[3005]
    eq(best.name, "Mahu")
    eq(best.agree, 1, "two passed-along reports: still unconfirmed")
    -- one of them sends it directly: that one counts
    eq(N.Accept(heard, vendor(100), "aaaa", 120), 1, "direct replaces passed-along")
    eq(N.BestAll(heard, "vendors")[3005].agree, 1)
    N.Accept(heard, vendor(100), "cccc", 130)
    eq(N.BestAll(heard, "vendors")[3005].agree, 2, "two players sent it directly")
    -- a passed-along copy of a direct report changes nothing
    eq(N.Accept(heard, vendor(100), "cccc", 140, true), 0)
    eq(heard.vendors[3005].reports.cccc.indirect, nil)
    -- what a catch-up sends: newest first, recent only, at most `limit`
    local now = 10 * 86400
    local own = { vendors = { [1] = { name = "Mine", seenAt = now - 10, items = {} } },
        trainers = { [2] = { name = "Old", seenAt = now - 9 * 86400, services = {} } } }
    local h = { vendors = { [3] = { reports = { x = { at = 1, e = { name = "Heard", seenAt = now - 5 } },
        y = { at = 1, e = { name = "Heard", seenAt = now - 99 * 86400 } } } } } }
    local out = N.SyncReports(h, own, now, 7, 10)
    eq(#out, 2, "the old trainer and the old report are left out")
    eq(out[1].npc, 3)
    eq(out[1].who, "x", "heard: sent for the original player")
    eq(out[2].npc, 1)
    eq(out[2].who, nil, "your own scan")
    eq(#N.SyncReports(h, own, now, 7, 1), 1, "at most `limit`")
end)

test("net: own messages are known by the session tag; migration 4 forgets heard data", function()
    local N = ns.Net
    eq(N.IsOwn("ab121f~1~2~TBV1", "ab12"), true)
    eq(N.IsOwn("cd341f~1~2~TBV1", "ab12"), false)
    eq(N.IsOwn("ab12", ""), false)
    local db = ns.DB.Migrate({ version = 3, heard = { vendors = { [1] = { reports = {} } } }, netSent = { x = 1 } })
    eq(next(db.heard), nil, "echoed reports forgotten")
    eq(db.netSent.x, 1, "what you sent is kept")
end)

test("net: test messages are known as your own and ignored by everyone else", function()
    local N = ns.Net
    local msg = N.TestMessage("ab12", 7)
    eq(N.IsOwn(msg, "ab12"), true)
    eq(N.Feed(N.NewAssembler(), "x", msg, 0), nil)
    assert(#msg <= 255)
end)

test("dev: thank-you list counts what each player sent", function()
    SlashCmdList = {}
    assert(loadfile("dev/TradebookDev/Dev.lua"))()
    local D, helpers = TradebookDev, {}
    D.Credit(helpers, "aa", { v = 3, t = 1, new = 2, c = 2, d = 0 }, 100, nil)
    D.Credit(helpers, "aa", { v = 1, t = 0, new = 0, c = 0, d = 1 }, 200, "Bob")
    D.Credit(helpers, "bb", { v = 2 }, 150, "Ann")
    D.Credit(helpers, "cc", { c = 1 }, 150, nil)
    eq(helpers.aa.reports, 2)
    eq(helpers.aa.first, 100)
    eq(helpers.aa.last, 200)
    local lines = D.ThanksLines(helpers)
    eq(lines[1], "Bob (8)")
    eq(lines[2], "Ann (2)")
    eq(lines[3], "name not seen yet, cc (1)")
    helpers.cc.via = "Dan"
    eq(D.ThanksLines(helpers)[3], "name not seen yet, cc, passed along by Dan (1)")
    helpers.aa.full = "Bob-Server"
    eq(D.ThanksLines(helpers)[1], "Bob (8) [as the game sends it: Bob-Server]")
    -- the first message of a passed-along report names the original player (as Net cuts it)
    local relay = ns.Net.RelayText(ns.Share.Encode({ [3005] = { name = "Mahu", seenAt = 100,
        items = { [2320] = { p = 10, s = -1 } } } }, "b", "v"), "0badf00d")
    eq(D.RelayedFor(ns.Net.Chunk(relay, "ab12f")[1]), "0badf00d")
    eq(D.RelayedFor("ab12cd~1~3~TBR1~x^R~0badf00d^V~1~A"), "0badf00d")
    eq(D.RelayedFor("ab12cd~2~3~TBR1~x^R~0badf00d"), nil, "not the first part")
    eq(D.RelayedFor("ab12cd~1~1~TBV1~x^V~1~A"), nil, "not passed along")
    SlashCmdList = nil
end)

test("dev: send rate test plan and results", function()
    SlashCmdList = {}
    assert(loadfile("dev/TradebookDev/Dev.lua"))()
    assert(loadfile("dev/TradebookDev/RateTest.lua"))()
    local D = TradebookDev
    local plan = D.RatePlan()
    eq(plan[1].rate, 1)
    eq(plan[11].rate, 20)
    eq(plan[12].prefixes, 2, "then spread over prefixes")
    eq(#plan, 14)
    eq(D.RateHigher()[1].rate, 30)
    -- 20 sent in a 20 s phase, 2 a second; the last 10 s: 10 sent, 8 echoed
    local p = { rate = 2, prefixes = 1, tried = 22, sent = 20, refused = 2, echoed = 18, sentAt = {}, echoAt = {},
        reasons = { AddonMessageThrottle = 2 }, firstRefused = 3.5 }
    for i = 1, 20 do
        p.sentAt[i] = (i - 1) / 2 * 2
        if i ~= 15 and i ~= 20 then p.echoAt[i] = 1 end
    end
    eq(D.RateClean(p), false)
    eq(D.RateSustained(p), 0.8)
    local lines = D.RateLines({ p })
    eq(#lines, 2)
    assert(lines[2]:find("AddonMessageThrottle 2", 1, true), lines[2])
    assert(lines[2]:find("3.5 s", 1, true), lines[2])
    eq(D.RateClean({ sent = 5, refused = 0, echoed = 5 }), true)
    local list = D.ChannelList(2, "Trade - City", false, 1, "General - Durotar", false, 5, "TradebookShare", false)
    eq(#list, 3)
    eq(list[1].name, "General - Durotar")
    eq(list[3].id, 5)
    -- the channel test: 3 channels, then all free ones, each one prefix and a prefix each
    local cp = D.RateChannelPlan(7)
    eq(#cp, 4)
    eq(cp[1].channels, 3)
    eq(cp[1].prefixes, 1)
    eq(cp[2].prefixes, 3, "a prefix per channel")
    eq(cp[3].channels, 7)
    eq(#D.RateChannelPlan(2), 2, "only 2 free: just those")
    local ch = { channels = 2, distinct = false, rate = 2, tried = 4, sent = 3, refused = 1, echoed = 3, duration = 60,
        sustain = 30, sentAt = { 0, 40, 41 }, echoAt = { 1, 1, 1 },
        byChan = { { sent = 2, refused = 0, echoed = 2, reasons = {} },
            { sent = 1, refused = 1, echoed = 1, reasons = { ChannelThrottle = 1 } } } }
    local cl = D.RateChannelLines({ ch })
    eq(cl[1], "2 channels, one prefix: 4 tried, 3 accepted, 1 refused, 3 echoed; 0.1/s delivered at the end (tried 2/s)")
    eq(cl[3], "    channel 2: 1 accepted, 1 refused, 1 echoed  (ChannelThrottle 1)")
    -- the long test: a line per minute, then totals and when the first problem came
    local long = { sentAt = {}, echoAt = {}, refusedAt = {} }
    for i = 1, 120 do long.sentAt[i] = i - 1; long.echoAt[i] = 1 end
    long.echoAt[100] = nil -- lost at 1:39
    long.sentAt[110], long.refusedAt[110] = nil, 109 -- refused at 1:49
    local ll = D.RateLongLines(long, 120)
    eq(ll[2], "1  60  60  0  60  0")
    eq(ll[3], "2  60  59  1  58  1")
    eq(ll[4], "total  120  119  1  118  1")
    eq(ll[5], "First problem after 1:39.")
    long.echoAt[100], long.sentAt[110], long.refusedAt[110] = 1, 109, nil
    eq(D.RateLongLines(long, 120)[5], "No problems: every message went out and came back.")
    -- running totals: a message sent in the last 5 s isn't lost yet
    local prog = { sentAt = { 0, 1, 2, 18 }, echoAt = { 1, 1 }, refusedAt = { [5] = 3 } }
    eq(D.RateProgress(prog, 20), "0:20  tried 5, accepted 4, refused 1, echoed 2, lost 1")
    SlashCmdList = nil
end)

test("dev: unscanned vendors leave out everyone's scans", function()
    SlashCmdList = {}
    assert(loadfile("dev/TradebookDev/Dev.lua"))()
    local set = TradebookDev.Unscanned(
        { { itemID = 1, vendors = { 10, 11 } }, { itemID = 2, vendors = { 10 } } },
        { [500] = { v = { 11, 12 } }, [501] = { x = 3 } },
        { { [11] = {} }, { [99] = {} } })
    eq(set[10].items, 2)
    eq(set[11], nil, "scanned")
    eq(set[12].recipe, true, "recipe vendor Questie doesn't list")
    eq(set[12].items, 0)
    -- sorting: faction (yours, Both, the other, hostile, unknown), then nearest first
    local rows = { { npcID = 1, faction = "Alliance", distance = 5 }, { npcID = 2, faction = "Both", distance = 50 },
        { npcID = 3, faction = "Horde", distance = 90 }, { npcID = 4, faction = "Horde", distance = 10 },
        { npcID = 5, distance = 1 }, { npcID = 6, faction = "Neither", distance = 2 } }
    local order = {}
    for _, r in ipairs(TradebookDev.Sort(rows, "faction", "Horde")) do order[#order + 1] = r.npcID end
    eq(table.concat(order, ","), "4,3,2,1,6,5")
    order = {}
    for _, r in ipairs(TradebookDev.Sort(rows, "distance", "Horde")) do order[#order + 1] = r.npcID end
    eq(table.concat(order, ","), "5,6,1,4,2,3")
    -- filters: faction checkboxes, distance, checked NPCs
    local D = TradebookDev
    local f = { factions = D.DefaultFactions("Horde") }
    eq(D.Passes({ faction = "Horde", distance = 10 }, f), true)
    eq(D.Passes({ faction = "Alliance", distance = 10 }, f), false, "other faction off by default")
    eq(D.Passes({ distance = 10 }, f), true, "unknown faction shown")
    eq(D.Passes({ faction = "Neither" }, f), false)
    f.within = 500
    eq(D.Passes({ faction = "Both", distance = 600 }, f), false, "too far")
    eq(D.Passes({ faction = "Both" }, f), false, "distance unknown")
    eq(D.Passes({ faction = "Both", distance = 400, marks = { novendor = "auto" } }, f), false, "marked: hidden")
    f.showChecked = true
    eq(D.Passes({ faction = "Both", distance = 400, marks = { novendor = "auto" } }, f), true)
    f.showChecked = nil
    -- world events: off-season event NPCs hidden; "not there" doesn't count while the event is on
    eq(D.EventOf("Lhara", "Darkmoon Faire"), "Darkmoon Faire")
    eq(D.EventOf("Valadar Starsong", "Lunar Festival Vendor"), "Lunar Festival")
    eq(D.EventOf("Joseph Moore", "Leatherworking Supplies"), nil)
    local dmf = { faction = "Both", distance = 100, event = "Darkmoon Faire", marks = { missing = "manual" } }
    eq(D.Passes(dmf, f, {}), false, "event not on")
    eq(D.Passes(dmf, f, D.EventsInTitles({ "Darkmoon Faire: Elwynn" })), true, "on now: shown, not-there ignored")
    eq(D.Passes(dmf, f, nil), false, "calendar unknown: the not-there mark still counts")
    dmf.marks = { novendor = "manual" }
    eq(D.Passes(dmf, f, D.EventsInTitles({ "Darkmoon Faire" })), false, "not a vendor still counts")
    dmf.marks = nil
    f.events = "all"
    eq(D.Passes(dmf, f, {}), true, "always: shown off-season")
    f.events = "none"
    eq(D.Passes(dmf, f, D.EventsInTitles({ "Darkmoon Faire" })), false, "world events off: hidden even when on")
    eq(D.Passes({ faction = "Both", distance = 100 }, f, {}), true, "other NPCs unaffected")
    f.events = nil
    -- marks: "not there" and "not a vendor" are kept apart; no marks left removes the NPC
    local marks = {}
    D.Mark(marks, 7, "Brother Zendraas", "missing", "manual", 1)
    D.Mark(marks, 7, "Brother Zendraas", "novendor", "auto", 2)
    eq(marks[7].missing, "manual"); eq(marks[7].novendor, "auto")
    D.Mark(marks, 7, nil, "missing", nil, 3)
    eq(marks[7].missing, nil); eq(marks[7].novendor, "auto")
    eq(D.Mark(marks, 7, nil, "novendor", nil, 4), nil)
    eq(marks[7], nil)
    TradebookDev, SlashCmdList, SLASH_TRADEBOOKDEV1 = nil, nil, nil
end)

test("tracking spell: newest known rank, only for herbalism and mining", function()
    local tns = { L = {}, Compat = {}, On = function() end }
    assert(loadfile("Tradebook/UI/TrackingButton.lua"))("Tradebook", tns)
    local T = tns.TrackingButton
    local knows = function(set) return function(id) return set[id] == true end end
    eq(T.KnownSpell(182, knows({ [2383] = true })), 2383, "Find Herbs")
    eq(T.KnownSpell(182, knows({ [2383] = true, [8387] = true })), 8387, "newer rank first")
    eq(T.KnownSpell(186, knows({ [2580] = true })), 2580, "Find Minerals")
    eq(T.KnownSpell(186, knows({})), nil, "not learned")
    eq(T.KnownSpell(393, knows({ [2383] = true })), nil, "skinning has no tracking")
end)

test("profession spell icons: the profession, then tracking", function()
    local tns = { L = {}, Compat = {}, On = function() end }
    assert(loadfile("Tradebook/UI/TrackingButton.lua"))("Tradebook", tns)
    local T = tns.TrackingButton
    local knows = function(set) return function(id) return set[id] == true end end
    local s = T.SpellsFor(197, knows({ [3908] = true, [3909] = true }))
    eq(#s, 1)
    eq(s[1].spellID, 3909, "newest Tailoring rank")
    eq(s[1].cast, false, "Tailoring opens through Tradebook")
    s = T.SpellsFor(186, knows({ [2656] = true, [2580] = true }))
    eq(#s, 2)
    eq(s[1].spellID, 2656, "Smelting first")
    eq(s[2].spellID, 2580, "then Find Minerals")
    eq(s[2].cast, true)
    eq(s[2].tracking, true)
    s = T.SpellsFor(356, knows({ [7620] = true }))
    eq(s[1].cast, true, "Fishing is cast")
    eq(#T.SpellsFor(393, knows({ [2656] = true })), 0, "skinning has none")
    eq(#T.SpellsFor(197, knows({})), 0, "not learned")
end)

test("Disenchant icon: Enchanting only, once known, cast through the secure button", function()
    local tns = { L = {}, Compat = {}, On = function() end }
    assert(loadfile("Tradebook/UI/TrackingButton.lua"))("Tradebook", tns)
    local T = tns.TrackingButton
    local knows = function(set) return function(id) return set[id] == true end end
    local s = T.SpellsFor(333, knows({ [7411] = true, [13262] = true }))
    eq(#s, 2)
    eq(s[1].spellID, 7411, "Enchanting itself drags from the box")
    eq(s[2].spellID, 13262)
    eq(s[2].cast, true)
    eq(s[2].disenchant, true)
    eq(s[2].tracking, nil, "not a tracking spell")
    eq(T.DisenchantFor(333, knows({})), nil, "not known")
    eq(T.DisenchantFor(197, knows({ [13262] = true })), nil, "Enchanting only")
end)

-- luacheck: push ignore 111 113 121
test("takeover: the default window is never left invisible on screen in combat", function()
    local names = { "ProfessionsFrame", "EventRegistry", "InCombatLockdown", "hooksecurefunc", "UpdateUIPanelPositions",
        "C_Timer", "CreateFrame", "UIParent", "HideUIPanel", "GameTooltip_Hide", "GetUIPanel", "UIPanelWindows" }
    local saved = {}
    for _, n in ipairs(names) do saved[n] = rawget(_G, n) end
    local ok, err = pcall(function()
        local combat, blocked, printed = false, 0, 0
        local show, panels
        local f = { shown = false, alpha = 1, clamped = true, x = 16, hooks = {} }
        local function guarded(fn) return function(self, ...) if combat then blocked = blocked + 1 else fn(self, ...) end end end
        function f:IsShown() return self.shown end
        function f:IsProtected() return true end
        function f:GetNumPoints() return 1 end
        function f:GetPoint() return "TOPLEFT", nil, "TOPLEFT", self.x, -116 end
        function f:SetAlpha(a) self.alpha = a end
        function f:IsClampedToScreen() return self.clamped end
        function f:HookScript(_, fn) self.hooks[#self.hooks + 1] = fn end
        f.SetClampedToScreen = guarded(function(self, v) self.clamped = v end)
        f.ClearAllPoints = guarded(function() end)
        f.SetPoint = guarded(function(self, _, _, _, x) self.x = x end)
        local function open() f.shown, f.x = true, 16; show() end -- the panel manager places it, then OnShow
        local function close() f.shown = false; for _, h in ipairs(f.hooks) do h() end end
        local button = setmetatable({}, { __index = function() return function() end end })
        ProfessionsFrame, UIParent = f, {}
        EventRegistry = { RegisterCallback = function(_, _, fn) show = fn end }
        InCombatLockdown = function() return combat end
        UpdateUIPanelPositions = function() end
        hooksecurefunc = function(_, fn) panels = fn end
        C_Timer = { After = function() end }
        CreateFrame = function() return button end
        HideUIPanel = function() if not combat then close() end end
        GetUIPanel, UIPanelWindows = nil, nil
        local handlers, ui = {}, false
        local tns = { L = {}, Debug = function() end, Print = function() printed = printed + 1 end,
            On = function(e, fn) handlers[e] = fn end, Compat = { Call = function() end },
            Linked = { IsOpen = function() return false end }, db = { settings = { replaceDefault = true } } }
        tns.UI = { Show = function() ui = true end, IsShown = function() return ui end, OnDefaultClosed = function() ui = false end,
            Hide = function(keep) if ui then ui = false; if not keep then tns.Takeover.OnTradebookHidden() end end end }
        assert(loadfile("Tradebook/Core/Takeover.lua"))("Tradebook", tns)
        local T = tns.Takeover
        T.Start()
        local function invisibleOnScreen() return f.shown and f.alpha == 0 and f.x > -1000 end
        local function endCombat() combat = false; handlers.PLAYER_REGEN_ENABLED() end

        open()
        eq(ui, true, "out of combat: Tradebook"); eq(f.alpha, 0); eq(f.x, -5000)
        tns.UI.Hide()
        eq(f.shown, false); eq(f.alpha, 1); eq(f.clamped, true)

        combat = true
        open()
        eq(f.alpha, 1, "in combat: the default window, visible"); eq(ui, false); eq(printed, 1)
        endCombat()
        eq(ui, true, "Tradebook once combat ends"); eq(f.alpha, 0); eq(f.x, -5000)

        combat = true
        panels()
        eq(ui, true, "still off-screen: nothing changes"); eq(f.alpha, 0)
        f.x = 16
        panels()
        eq(invisibleOnScreen(), false, "moved back on screen in combat: shown"); eq(ui, false)
        endCombat()
        eq(ui, true); eq(f.x, -5000)

        combat = true
        T.UseDefault()
        eq(ui, true, "Default UI in combat waits"); eq(f.alpha, 0)
        endCombat()
        eq(ui, false); eq(f.alpha, 1); eq(f.x, 16, "back where the panel manager had it"); eq(f.clamped, true)

        T.UseTradebook()
        eq(ui, true)
        combat = true
        close()
        eq(f.alpha, 1); eq(f.clamped, false, "can't be changed in combat")
        endCombat()
        eq(f.clamped, true, "clamped again after combat"); eq(ui, false)
        eq(blocked, 0, "no blocked calls")
    end)
    for _, n in ipairs(names) do rawset(_G, n, saved[n]) end
    if not ok then error(err, 0) end
end)
-- luacheck: pop

test("sides: which factions opened an NPC travel with shared scans", function()
    local S, N = ns.Share, ns.Net
    eq(S.AddSide(nil, "Horde"), "H")
    eq(S.AddSide("H", "Alliance"), "AH")
    eq(S.AddSide("AH", "Horde"), "AH")
    eq(S.AddSide("A", nil), "A", "no faction: unchanged")
    eq(S.AddSide(nil, nil), nil)
    eq(S.CleanSides("AH"), "AH")
    eq(S.CleanSides("X"), nil)
    eq(S.CleanSides(5), nil)

    local vendors = { [3413] = { name = "Sovik", seenAt = 100, sides = "H", items = { [10647] = { p = 2000, s = -1 } } } }
    local trainers = { [3412] = { name = "Nogg", skill = 202, seenAt = 100, sides = "AH",
        services = { "Copper Tube||used|0|Engineering 50|150|" } } }
    local text = S.Encode(vendors, "1.60.1", "v1", trainers)
    assert(text:find("\nF~V~3413~H", 1, true), "vendor F line")
    assert(text:find("\nF~T~3412~AH", 1, true), "trainer F line")
    local v, t = S.Decode(text)
    eq(v[3413].sides, "H")
    eq(t[3412].sides, "AH")
    eq(v[3413].items[10647].p, 2000, "items still read")

    -- Confirmations ("still matches") carry it too.
    local community = { [3413] = { items = { [10647] = { p = 2000, s = -1 } } } }
    text = S.Encode(vendors, "1.60.1", "v1", nil, { community = community })
    assert(text:find("\nC~3413~100\nF~V~3413~H", 1, true), "F line after the C line")
    local _, _, confirmed = S.Decode(text)
    eq(confirmed[1].sides, "H")

    -- Older text without F lines still reads; scans without sides keep their old fingerprint.
    local old = S.Encode({ [3413] = { name = "Sovik", seenAt = 100, items = vendors[3413].items } }, "1.60.1", "v1")
    eq(S.Decode(old)[3413].sides, nil)
    local plain = N.Fingerprint("vendor", { name = "Sovik", items = vendors[3413].items })
    eq(N.Fingerprint("vendor", vendors[3413]), plain .. ":H", "sides change the fingerprint")
    eq(N.Fingerprint("vendor", vendors[3413], community[3413]), "C:H", "a confirmation with sides")

    -- Heard: kept on reports (checked) and on confirmations, per player.
    eq(N.CleanVendor({ name = "Sovik", items = { [1] = { p = 1 } }, sides = "AH" }, 1000).sides, "AH")
    eq(N.CleanVendor({ name = "Sovik", items = { [1] = { p = 1 } }, sides = "ZZ" }, 1000).sides, nil, "bad code dropped")
    local heard = {}
    N.Accept(heard, text, "aaaa1111", 1000)
    eq(heard.confirmSides.vendor[3413].aaaa1111, "H")
end)

test("tbdev sides: a window opened from both factions means a neutral NPC", function()
    SlashCmdList = SlashCmdList or {}
    assert(loadfile("dev/TradebookDev/Dev.lua"))()
    local D = TradebookDev
    local list = {}
    local e, both = D.NoteSide(list, 3413, "Sovik", "vendor", "Horde", "Horde", 100)
    eq(D.SideOf(e), "Horde")
    eq(both, false)
    e, both = D.NoteSide(list, 3413, "Sovik", "vendor", "Horde", nil, 200)
    eq(both, false, "same side again")
    eq(e.npc, "Horde", "earlier hint kept")
    e = D.NoteSide(list, 2672, "Cowardly Crosby", "vendor", "Alliance", "none", 300)
    eq(D.SideOf(e), "Alliance")
    e, both = D.NoteSide(list, 2672, nil, nil, "Horde", "none", 400)
    eq(D.SideOf(e), "Both")
    eq(both, true, "just became neutral")
    eq(e.name, "Cowardly Crosby", "name kept")
    eq(D.NoteSide(list, 1, "x", "vendor", "Neutral", nil, 1), nil, "only Alliance/Horde characters")
    eq(D.SideOf(nil), nil)
    local t = D.SideTotals(list)
    eq(t.Both, 1)
    eq(t.Horde, 1)
    eq(t.Alliance, 0)
    eq(t.vendor, 2)
end)

test("crafting trainers only train from their highest rank's skill", function()
    local T = ns.Trainers
    T.Invalidate()
    eq(T.MinSkill(2857, 202), 0, "Thund (Apprentice only) trains anyone")
    eq(T.MinSkill(3412, 202), 50, "Nogg (Journeyman) from 50")
    eq(T.MinSkill(11017, 202), 125, "Roxxik (Expert) from 125")
    eq(T.CanTrain(11017, 202, 63), false, "Roxxik won't train 63")
    eq(T.CanTrain(3412, 202, 63), true, "Nogg trains 63")
    eq(T.CanTrain(3412, 202, 30), false, "Nogg won't train 30")
    eq(T.MinSkill(3357, 186), 0, "Makaru (Mining) trains anyone")
    eq(T.MinSkill(11073, 333), 200, "Annora (Artisan, research list only) from 200")
    eq(T.MinSkill(-1, 202), nil, "unknown trainer")
    eq(T.CanTrain(-1, 202, 0), true, "unknown: not left out")
end)

test("NPC factions seen in game decide who can use an NPC", function()
    local L = ns.Locations
    eq(L.NpcUsable({ o = "A", g = "A" }, "Alliance"), true, "opened by your faction")
    eq(L.NpcUsable({ o = "A", g = "A" }, "Horde"), false, "the game said Alliance")
    eq(L.NpcUsable({ o = "A" }, "Horde"), nil, "only Alliance opened it: may be neutral")
    eq(L.NpcUsable({ o = "AH", g = "A" }, "Horde"), true, "a Horde character opened it after all")
    eq(L.NpcUsable({ o = "H", g = "H" }, "Horde"), true)
    eq(L.NpcUsable(nil, "Horde"), nil, "nothing known")
    eq(L.NpcUsable({ o = "A", g = "A" }, nil), nil, "no faction (Neutral pandaren)")
    -- Shipped data plus your own scans.
    local saved = ns.NpcFactions
    ns.NpcFactions = { [10] = { o = "A", g = "A" } }
    local db = { vendors = { [10] = { sides = "H" }, [11] = { sides = "H", group = "H" } }, trainers = {} }
    local info = L.NpcSideInfo(10, db)
    eq(info.o, "AH", "both factions opened it")
    eq(info.g, "A")
    eq(L.NpcUsable(info, "Horde"), true, "your Horde scan wins")
    eq(L.NpcUsable(L.NpcSideInfo(11, db), "Alliance"), false, "your scan read it as Horde")
    eq(L.NpcSideInfo(12, db), nil, "unknown NPC")
    ns.NpcFactions = saved
    eq(type(ns.NpcFactions), "table", "Data/NpcFactions.lua loaded")
end)

test("restock notes: sold out, then back in stock", function()
    local M = ns.Merchants
    local before = { [10] = { s = 2 }, [11] = { s = -1 } }
    -- 1000: item 10 missing from the window (sold out); 11 is unlimited and ignored.
    local log = M.TrackStock(nil, before, { [11] = { s = -1 } }, 1000)
    eq(log[10].out, 1000, "seen sold out")
    eq(log[11], nil, "unlimited items aren't tracked")
    -- 1600: still out (stock 0 counts as out too).
    log = M.TrackStock(log, {}, { [10] = { s = 0 } }, 1600)
    eq(log[10].out, 1000, "first seen out kept")
    eq(log[10].last, 1600)
    -- 3700: back.
    log = M.TrackStock(log, {}, { [10] = { s = 1 } }, 3700)
    eq(log[10].out, nil, "no longer out")
    eq(log[10].back, 2700, "back within 45 min")
    eq(log[10].after, 600, "still out after 10 min")
    eq(log[10].n, 1)
    -- A window still loading: missing, then there 0.3 s later, isn't a restock.
    log = M.TrackStock(log, { [10] = { s = 1 } }, {}, 5000)
    log = M.TrackStock(log, {}, { [10] = { s = 1 } }, 5000.3)
    eq(log[10].n, 1, "no comeback counted")
    eq(log[10].back, 2700)
    eq(M.TrackStock(nil, {}, { [12] = { s = -1 } }, 1), nil, "nothing limited: no log")
    eq(M.DurationText(2700), "45 min")
    eq(M.DurationText(9000), "2.5 hours")
end)

test("website links", function()
    local Web = ns.Web
    eq(Web.Encode("Rage Potion's"), "Rage%20Potion%27s")
    eq(Web.Search(""), "https://tradebook.cc/")
    eq(Web.Search("Bronze Framework"), "https://tradebook.cc/search/?q=Bronze%20Framework")
    local npc, v = next(ns.CommunityVendors)
    local item = next(v.items)
    eq(Web.Vendor(npc, "x"), "https://tradebook.cc/vendor/" .. npc .. "/")
    eq(Web.Item(item, "x"), "https://tradebook.cc/item/" .. item .. "/")
    eq(Web.Item(-5, "Nothing"), "https://tradebook.cc/search/?q=Nothing", "not on the site: search")
    local trainer = next(ns.CommunityTrainers)
    eq(Web.Trainer(trainer, "x"), "https://tradebook.cc/trainer/" .. trainer .. "/")
    local recipe = next(ns.RecipeLevels)
    eq(Web.Recipe(recipe, "x"), "https://tradebook.cc/recipe/" .. recipe .. "/")
    -- Prices (2.0): any item, with the house
    eq(Web.HouseParam("normal:Horde"), "normal-horde")
    eq(Web.HouseParam(""), nil)
    eq(Web.Prices(2589, "normal:Blackwater"), "https://tradebook.cc/i/2589?h=normal-blackwater")
    eq(Web.Prices(2589), "https://tradebook.cc/i/2589")
    -- Which items have a page (Data/WebItems.lua: base-36 gaps between ids)
    local set = Web.Unpack("1,1,a,1z")
    eq(set[1], true); eq(set[2], true); eq(set[12], true); eq(set[83], true); eq(set[3], nil)
    eq(Web.HasPage(2589), true, "Linen Cloth has a page")
    eq(type(ns.WebItems), "string")
end)

test("alt+click item lookup", function()
    local FromLink = ns.LookUp.FromLink
    local id, name = FromLink("|cffffffff|Hitem:2589::::::::60:::::|h[Linen Cloth]|h|r")
    eq(id, 2589)
    eq(name, "Linen Cloth")
    id, name = FromLink("|cff1eff00|Hitem:10019:0:0:0|h[Dreamfoil Gloves: \"Fine\"]|h|r")
    eq(id, 10019)
    eq(name, "Dreamfoil Gloves: \"Fine\"", "brackets and quotes in a name")
    eq(FromLink("item:765"), 765, "a bare item string")
    eq(FromLink("|cff71d5ff|Hspell:2259|h[Alchemy]|h|r"), nil, "not an item")
    eq(FromLink(nil), nil)
end)

test("profession cooldowns: groups, time left, lists", function()
    local nsx = loadAddon()
    local db, a, b = fixture(nsx)
    local CD = nsx.Cooldowns
    eq(CD.GroupOf(17187), "c310", "Arcanite shares the transmute cooldown")
    eq(CD.GroupOf(17559), "c310")
    eq(CD.GroupOf(18560), "r18560", "Mooncloth has its own")
    eq(CD.GroupOf(100), nil, "no cooldown")
    local g, secs, id = CD.FromSpell(19566)
    eq(g, "i15846", "the Salt Shaker's spell")
    eq(secs, 255600)
    eq(id, 15846)
    eq((CD.FromSpell(17187)), "c310")

    -- Ana: Alchemy with two transmutes (one group) and a Salt Shaker in the bank.
    a.professions[171] = { rank = 300, max = 300, recipes = { [17187] = 3, [17559] = 3 } }
    a.bank[15846] = 1
    local groups = CD.GroupsOf(a)
    eq(groups.c310.recipeID, 17187, "the longest transmute stands for the group")
    eq(groups.i15846.itemID, 15846)
    eq(CD.Left(a, 17187, NOW), nil, "not checked yet")
    CD.Set(a, "c310", NOW + 3600, 17559)
    eq(CD.Left(a, 17187, NOW), 3600, "shared: any transmute shows the group's time")
    eq(CD.Left(a, 17559, NOW + 7200), 0, "ready")
    CD.Set(a, "i15846", 0)

    -- Bo: Mooncloth on cooldown for 2 days.
    b.professions[197].recipes[18560] = 3
    CD.Set(b, "r18560", NOW + 2 * DAY, 18560)
    local all = CD.All(db, NOW, "Ana-Forever")
    eq(#all, 3)
    eq(all[1].ready, true, "ready first")
    eq(all[2].group, "c310", "then the soonest")
    eq(all[2].recipeID, 17559, "the transmute last used")
    eq(all[3].left, 2 * DAY)
    eq(CD.ReadyCount(all), 1)
    eq(#CD.Soon(all, 12 * 3600), 1, "only the transmute is due within 12 hours")
    b.hidden = true
    eq(#CD.All(db, NOW, "Ana-Forever"), 2, "hidden characters left out")
    b.hidden = nil
    a.professions[171].recipes[99999] = 3
    eq(#CD.ForCharacter(a, NOW), 2)

    eq(CD.Short(3600 + 600), "1h 10m")
    eq(CD.Short(DAY + 4 * 3600), "1d 4h")
    eq(CD.Short(30), "1m", "never 0m before it's ready")
    eq(CD.Long(DAY + 3600), "1 day 1 hour")
    eq(CD.Long(2 * 3600 + 120), "2 hours 2 minutes")
    local fakeDate = function(fmt, t)
        if fmt == "%H:%M" then return "12:00" end
        if fmt == "%Y%m%d" then return tostring(math.floor(t / DAY)) end
        return "Friday "
    end
    eq(CD.AtText(NOW, NOW, fakeDate), "today 12:00")
    eq(CD.AtText(NOW + DAY, NOW, fakeDate), "tomorrow 12:00")
    eq(CD.AtText(NOW + 3 * DAY, NOW, fakeDate), "Friday 12:00")
end)

test("mail: only your own characters, COD apart", function()
    local nsx = loadAddon()
    local db, a, b = fixture(nsx)
    local Mail = nsx.Mail
    a.faction, b.faction = "Alliance", "Alliance"
    eq(Mail.Resolve(db, "Ana-Forever", "Bo Ironside"), "Bo-Ironside", "full name")
    eq(Mail.Resolve(db, "Ana-Forever", "bo-ironside"), "Bo-Ironside", "any case, with a dash")
    eq(Mail.Resolve(db, "Ana-Forever", "Bo"), "Bo-Ironside", "first name, only one of yours has it")
    eq(Mail.Resolve(db, "Ana-Forever", "Friend"), nil, "a friend is never counted")
    eq(Mail.Resolve(db, "Ana-Forever", "Ana Forever"), nil, "not yourself")
    local c = nsx.Characters.Ensure(db, "Bo-Stonefist")
    nsx.Characters.UpdateIdentity(c, { name = "Bo", second = "Stonefist", faction = "Alliance" }, NOW)
    eq(Mail.Resolve(db, "Ana-Forever", "Bo"), nil, "two of yours called Bo: not sure which")
    c.faction = "Horde"
    eq(Mail.Resolve(db, "Ana-Forever", "Bo"), "Bo-Ironside", "the other faction can't get your mail")

    -- Ana sends Bo 6 Linen Cloth, and a COD mail of 4.
    Mail.AddSent(b, { [2589] = 6 }, false, "Ana-Forever")
    Mail.AddSent(b, { [2589] = 4 }, true, "Ana-Forever")
    local have = nsx.Reagents.Have(db, b, 2589)
    eq(have.mail, 6)
    eq(have.cod, 4)
    eq(have.total, 6, "COD isn't yours until paid")
    eq(Mail.From(b, 2589)[1].key, "Ana-Forever")
    eq(Mail.From(b, 2589)[1].count, 6)
    local list = nsx.Reagents.Shortage(db, b, db.recipes[100], 2)
    eq(list[1].missing, 4)
    eq(list[1].fetch, 4, "in the mail: fetch it first")
    eq(list[1].mail, 6)
    local others = nsx.Reagents.OnOtherCharacters(db, 2589, "Ana-Forever")
    eq(others[1].mail, 6)

    -- Bo opens the mailbox: the inbox replaces what was saved.
    Mail.SetInbox(db, b, {
        { sender = "Ana Forever", cod = false, items = { [2589] = 2 } },
        { sender = "Auction House", cod = false, items = { [2589] = 1 } },
    }, NOW)
    eq(b.mail[2589], 3)
    eq(next(b.mailCOD), nil)
    eq(b.mailFrom[2589]["Ana-Forever"], 2, "only your own characters as senders")
    eq(b.mailAt, NOW)
end)

test("mail: auction house purchases", function()
    local nsx = loadAddon()
    local db, _, b = fixture(nsx)
    local Mail = nsx.Mail
    Mail.AddSent(b, { [2589] = 20 }, false, Mail.AH)
    eq(nsx.Reagents.Have(db, b, 2589).mail, 20, "counted as soon as it's bought")
    eq(Mail.From(b, 2589)[1].key, Mail.AH)
    Mail.SetInbox(db, b, { { sender = "Auction House", ah = true, cod = false, items = { [2589] = 20 } } }, NOW)
    eq(b.mail[2589], 20, "the mailbox read doesn't count it twice")
    eq(b.mailFrom[2589][Mail.AH], 20)
    Mail.SetInbox(db, b, {}, NOW + 60)
    eq(nsx.Reagents.Have(db, b, 2589).mail, 0, "taken out of the mailbox")
end)

test("enchant slots from the recipe name", function()
    local nsx = loadAddon()
    local S = nsx.Recipes.EnchantSlots
    eq(S("Enchant Bracer - Inferior Stamina").INVTYPE_WRIST, true)
    eq(S("Enchant 2H Weapon - Lesser Intellect").INVTYPE_2HWEAPON, true)
    eq(S("Enchant 2H Weapon - Lesser Intellect").INVTYPE_WEAPON, nil, "not one-handers")
    eq(S("Enchant Weapon - Minor Beastslayer").INVTYPE_WEAPONMAINHAND, true)
    eq(S("Enchant Chest - Minor Health").INVTYPE_ROBE, true)
    eq(S("Runed Copper Rod"), nil)
    eq(S(nil), nil)
end)

test("export: /tb export packs the share text and unpacks it the same", function()
    local S = ns.Share
    eq(S.Adler32("Wikipedia"), 0x11E60398)
    local vendors = { [1250] = { name = "Drake Lindgren", seenAt = 1765000000, loc = { m = 1429, x = 47.6, y = 41.6 },
        items = { [2678] = { p = 10, s = -1 }, [159] = { p = 25, s = -1 }, [2320] = { p = 10, s = 5 } } } }
    local trainers = { [1103] = { name = "Eldrin", skill = 197, seenAt = 1765000100, loc = { m = 1429, x = 43, y = 65.2 },
        services = { "Linen Cloak|Tailoring|available|0|1|1|50|Tailoring" } } }
    local text = S.Encode(vendors, "1.15.8", "2.0.0", trainers, { auctioneers = {
        [2622] = { name = "Auctioneer Beardo", side = "Blackwater", seenAt = 1765000200, loc = { m = 1446, x = 52, y = 29.6 } } } })
    assert(text:find("\nA~2622~Auctioneer Beardo~1446~52~29.6~1765000200~B", 1, true), text)
    local packed = S.Pack(text)
    assert(packed:match("^TBX1%.%x+%.\n[A-Za-z0-9+/\n]+$"), packed)
    for line in packed:gmatch("[^\n]+") do assert(#line <= 64, line) end
    eq(S.Unpack(packed), text)
    eq(S.Unpack("  " .. packed:gsub("\n", "\r\n ") .. "\n"), text, "spaces and line breaks don't matter")
    -- Long, repetitive text (dictionary past 4096 codes) and every byte value.
    local parts = {}
    for i = 1, 4000 do parts[#parts + 1] = "I~" .. (i * 7919 % 100000) .. "~" .. i .. "~-1~" end
    for b = 0, 255 do parts[#parts + 1] = string.char(b) end
    local long = table.concat(parts, "\n")
    eq(S.Unpack(S.Pack(long)), long)
    eq(S.Unpack(S.Pack("")), "")
    eq(S.Unpack(S.Pack("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")), "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "the KwKwK case")
    -- Damage is caught.
    local body = packed:sub(1, -3) .. (packed:sub(-2, -2) == "A" and "B" or "A") .. packed:sub(-1)
    eq(select(2, S.Unpack(body)) ~= nil, true, "a changed letter")
    eq(S.Unpack("TBV1~x"), nil)
    -- The same string the website and the merge script are tested with.
    eq(S.Pack("TBV1~1.15.8~2.0.0~1~0\nV~1250~Drake Lindgren~1429~47.6~41.6~1765000000\nI~2678~10~-1~\nI~2678~10~-1~"),
        "TBX1.37de1b03.\nKhCKwxPwxFwxGouHB+GQuGENgh+GAKK0EGQ1GB+IhyMJrMogJhpNxkM5yMpugg0G\n"
        .. "Q5Pw0G4uG0sgswGI3G0XGE4nAKJMLGw3hQxjAtgc7ns/glCgY")
end)

test("vendor stacks: the price is for the stack, and the stack size travels", function()
    local nsx = loadAddon()
    eq(nsx.VendorStacks[3371], 5, "Empty Vial: 5 per purchase (game data)")
    eq(nsx.VendorStacks[2320], nil, "Coarse Thread: one at a time")
    local M = nsx.Merchants
    eq(M.Stack(5), 5)
    eq(M.Stack(1), nil)
    eq(M.Stack("x"), nil)
    eq(M.Stack(5000), nil, "nonsense")
    nsx.Prices.Money = function(c) return c .. "c" end
    eq(M.PriceText({ price = 20, stack = 5 }), "20c for 5")
    eq(M.PriceText({ price = 10 }), "10c")
    -- Vendor rows: a scan's own count, else the game data's; Questie's per-item price becomes the stack's.
    local V = nsx.VendorDB
    local items = V.AddSaved({}, { [66] = { name = "Tharynn", items = {
        [3371] = { p = 20, s = -1 }, [3372] = { p = 200, s = -1, q = 5 }, [2320] = { p = 10, s = -1 } } } }, "community")
    eq(items[3371].vendors[66].stack, 5)
    eq(items[3372].vendors[66].stack, 5)
    eq(items[2320].vendors[66].stack, nil)
    V.AddQuestie(items, { { itemID = 3371, name = "Empty Vial", vendors = { 99 } } }, { [3371] = 4 })
    eq(items[3371].vendors[99].price, 20, "4c each = 20c for 5")
    eq(items[3371].vendors[99].stack, 5)
    -- Shared on I lines (a 6th field older copies skip) and back.
    local S = nsx.Share
    local text = S.Encode({ [66] = { name = "Tharynn", seenAt = 5, items = {
        [3371] = { p = 20, s = -1, q = 5 }, [2320] = { p = 10, s = -1 } } } }, "b", "v")
    assert(text:find("\nI~3371~20~-1~~5", 1, true), text)
    assert(text:find("\nI~2320~10~-1~\n", 1, true) or text:find("\nI~2320~10~-1~$"), text)
    local vendors = S.Decode(text)
    eq(vendors[66].items[3371].q, 5)
    eq(vendors[66].items[2320].q, nil)
    -- A scan that knows the stack isn't "unchanged" from community data that doesn't.
    eq(S.VendorMatches({ items = { [3371] = { p = 20, s = -1, q = 5 } } }, { items = { [3371] = { p = 20, s = -1 } } }), false)
    eq(S.VendorMatches({ items = { [3371] = { p = 20, s = -1, q = 5 } } }, { items = { [3371] = { p = 20, s = -1, q = 5 } } }), true)
    eq(nsx.Net.CleanVendor({ name = "Tharynn", loc = { m = 1429, x = 40, y = 40 }, seenAt = 5,
        items = { [3371] = { p = 20, s = -1, q = 5 } } }, 10).items[3371].q, 5)
end)

test("item loads: failed ones and other addons' don't redraw, no repeated requests", function()
    local nsc = { L = {}, Debug = function() end }
    assert(loadfile("Tradebook/Core/Compat.lua"))("Tradebook", nsc)
    local C, asked, t = nsc.Compat, 0, 100
    local oldItem, oldTime = rawget(_G, "C_Item"), rawget(_G, "GetTime")
    rawset(_G, "C_Item", { RequestLoadItemDataByID = function() asked = asked + 1 end, GetItemInfo = function() end,
        GetItemIconByID = function() end })
    rawset(_G, "GetTime", function() return t end)
    for _ = 1, 50 do C.ItemInfo(5) end -- fifty redraws of an item that isn't loaded
    local once = asked
    local other = C.ItemArrived(6, true)
    local failedLoad = C.ItemArrived(5, false)
    C.ItemInfo(5)
    local afterFail = asked
    t = 100 + C.ITEM_RETRY
    C.RequestItem("|Hitem:5::|h[x]|h")
    local retried = asked
    local arrived, again = C.ItemArrived(5, true), C.ItemArrived(5, true)
    rawset(_G, "C_Item", oldItem)
    rawset(_G, "GetTime", oldTime)
    eq(once, 1)
    eq(other, false)
    eq(failedLoad, false)
    eq(afterFail, 1)
    eq(retried, 2)
    eq(arrived, true)
    eq(again, false) -- the second event for the same load
end)

test("net: updating the best reports one NPC at a time gives the same as all at once", function()
    local nsu = loadAddon()
    local Net, S, heard, lists = nsu.Net, nsu.Share, {}, nil
    for i = 1, 60 do
        local npc, who = 100 + i % 7, "p" .. (i % 5)
        local e = { name = "V" .. npc, loc = { m = 1429, x = 40, y = 40 }, seenAt = 1000 + i,
            items = { [3371] = { p = 20 + i % 3, s = -1 } } }
        local tr = { name = "T" .. npc, loc = { m = 1429, x = 40, y = 40 }, seenAt = 1000 + i, skill = 333,
            services = { "S" .. i % 2 .. "||available|0|0|10|" } }
        local _, info = Net.Accept(heard, S.Encode({ [npc] = e }, "b", "v", { [npc] = tr }), who, 2000)
        if not lists then
            lists = { vendors = Net.BestAll(heard, "vendors"), trainers = Net.BestAll(heard, "trainers") }
        else
            Net.UpdateBest(lists, heard, info)
        end
        for kind, list in pairs(lists) do
            local all, n = Net.BestAll(heard, kind), 0
            for id, b in pairs(all) do
                n = n + 1
                eq(list[id].agree, b.agree)
            end
            for id in pairs(list) do n = n - (all[id] and 1 or 0) end
            eq(n, 0)
        end
    end
end)

test("recipe index: kept when a scan finds nothing new, rebuilt when it does", function()
    local n2 = loadAddon()
    local R, C = n2.Recipes, n2.Characters
    local c = { key = "A-B", name = "A", faction = "Horde", professions = {} }
    local db2 = { recipes = {}, characters = { ["A-B"] = c }, settings = {} }
    eq(C.SetRecipes(c, 197, { [1] = 0 }, 5), true)
    R.Store(db2, 1, { s = 197, n = "Shirt", o = 50 })
    eq(#R.KnownBy(db2, 1), 1)
    eq(C.SetRecipes(c, 197, { [1] = 2 }, 6), false) -- only the colour changed
    eq(C.SetRecipes(c, 197, { [1] = 2, [2] = 0 }, 7), true)
    eq(C.SetRecipes(c, 197, { [1] = 2 }, 8), true) -- unlearned
    local dropped = 0
    local real = R.Invalidate
    R.Invalidate = function() dropped = dropped + 1; real() end
    R.Store(db2, 1, { s = 197, n = "Shirt", i = 7 })
    eq(dropped, 0)
    R.Store(db2, 1, { s = 197, n = "Linen Shirt" })
    eq(dropped, 1)
    R.Store(db2, 2, { s = 197, n = "Hat" })
    eq(dropped, 2)
end)

test("tooltip: what a vendor pays, left out when the game shows it", function()
    local n3 = loadAddon()
    local A = n3.Auction
    eq(A.VendorLine(nil), nil)
    eq(A.VendorLine(0), nil) -- vendors won't buy it
    eq(A.VendorLine(125)[1], n3.L.TT_VENDOR)
    eq(A.VendorLine(125)[2], n3.Prices.Money(125))
    eq(A.VendorLine(125, 20)[2], n3.Prices.Money(2500))
    eq(A.VendorLine(125, 20)[1]:find("x20", 1, true) ~= nil, true)
    eq(A.HasSellLine({ { type = 0 }, { type = 11 } }, 11), true)
    eq(A.HasSellLine({ { type = 0 } }, 11), false)
    eq(A.HasSellLine({ { type = 0 }, {} }, nil), false)
    eq(A.HasSellLine(nil, 11), false)
    n3.SellPrice = { [5] = 40, [6] = 50 }
    n3.Prices.SellPrice = function(id) if id == 6 then return 0 end end
    eq(n3.Prices.VendorPays(5), 40) -- not loaded: the data file
    eq(n3.Prices.VendorPays(6), 0) -- the game wins
    eq(n3.Prices.VendorPays(7), nil)
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
