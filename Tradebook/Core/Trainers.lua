-- Core/Trainers.lua
-- Learns which trainer teaches which profession rank, from the trainer window itself.
-- Trainer services live on the server (not in the game files), so the only reliable source
-- is to read a trainer's list when the player opens it. Saved account-wide in
-- TradebookDB.trainers[npcID]:
--   { name, skill = skillLineID, seenAt, ranks = { [rank] = { level, skill, cost } },
--     services = { "name|subText|type|level|skill|cost", ... } (raw, for checking) }
-- Unavailable services (too low level/skill) are hidden by the trainer's default filter, so
-- the filters are switched on for the read and put back right after.
-- Also saved: loc (your map position at the trainer, like vendors). Trainers other players read
-- and shared (/tb share) ship in Data/CommunityTrainers.lua (same fields); your own reads win.
-- From the services Tradebook also knows which trainers teach which recipe, the skill needed
-- and the cost (Trainers.ForRecipe / RecipeSkill).

local _, ns = ...
local Compat = ns.Compat

local Trainers = {}
ns.Trainers = Trainers

local RANK_WORDS = { "Apprentice", "Journeyman", "Expert", "Artisan", "Master" }

-- PURE. The rank a trainer service teaches, or nil. Forever names them "<Rank> <profession>"
-- ("Journeyman Enchanting", "Expert Herbalism", "Journeyman Cook"); the game only flags
-- Apprentice as a profession service, so the name is what counts.
function Trainers.ParseRank(name)
    for _, word in ipairs(RANK_WORDS) do
        if (name or ""):find("^" .. word .. " %a") then return word end
    end
    return nil
end

-- PURE. Rebuild a trainer's ranks from its saved raw service lines
-- ("name|subText|type|level|skill rank|cost|prof").
function Trainers.RanksFromServices(services)
    local ranks = {}
    for _, line in ipairs(services or {}) do
        local name, _, _, level, skill, cost = line:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)")
        local rank = name and Trainers.ParseRank(name)
        if rank then
            ranks[rank] = { level = tonumber(level), skill = tonumber(skill:match("(%d+)%s*$")), cost = tonumber(cost) }
        end
    end
    return ranks
end

-- PURE. Skill line ID for a profession name as the trainer shows it, or nil.
function Trainers.SkillLineFor(name)
    if not name or name == "" then return nil end
    for _, p in ipairs(ns.Professions.list) do
        if name == p.name or name == ns.L[p.name] then return p.id end
    end
    return nil
end

local function npcID()
    local guid = Compat.Call("UnitGUID", "npc")
    if not guid or Compat.IsSecret(guid) then return nil end
    local id = guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    return tonumber(id)
end

local FILTERS = { "available", "unavailable", "used" }
local reading = false

-- A note of the last few trainer windows read (TradebookDB.trainerCheck, local only, never
-- sent): whether the game called it a profession trainer, how many services it listed, and the
-- profession found. To see why a trainer wasn't kept.
local function note(id, name, tradeskill, services, skill, kept)
    local log = ns.db.trainerCheck or {}
    ns.db.trainerCheck = log
    log[#log + 1] = { npc = id, name = name, at = GetServerTime(), tradeskill = tradeskill and true or false,
        services = services, skill = skill, kept = kept }
    while #log > 20 do table.remove(log, 1) end
end

-- Reads every trainer window. Profession trainers are kept by what they list (a service in a
-- profession's skill line, or needing a profession's skill), not by IsTradeskillTrainer: that
-- said no for some profession trainers (Slagg, Cooking; Buzzek Bracketswing, Engineering), so
-- their windows were never kept. Class and weapon trainers list no profession and are skipped.
-- An empty list is read again once a second later (the list can arrive after the window).
local function read(retried)
    if reading or ns.fake then return end
    local id = npcID()
    if not id then return end
    reading = true
    -- Show everything for the read, then restore the player's filter choices.
    local saved = {}
    for _, f in ipairs(FILTERS) do
        saved[f] = Compat.Call("GetTrainerServiceTypeFilter", f)
        if not saved[f] then Compat.Call("SetTrainerServiceTypeFilter", f, true) end
    end
    local entry = { name = Compat.Call("UnitName", "npc"), seenAt = GetServerTime(), ranks = {}, services = {} }
    for i = 1, Compat.Call("GetNumTrainerServices") or 0 do
        local name, serviceType, _, reqLevel, subText = Compat.Call("GetTrainerServiceInfo", i)
        if name then
            local skillName, skillRank = Compat.Call("GetTrainerServiceSkillReq", i)
            local cost, isProfession = Compat.Call("GetTrainerServiceCost", i)
            local rank = Trainers.ParseRank(name)
            local line = Compat.Call("GetTrainerServiceSkillLine", i)
            entry.skill = entry.skill or Trainers.SkillLineFor(line)
                or Trainers.SkillLineFor(type(skillName) == "string" and skillName or nil)
            entry.services[#entry.services + 1] = table.concat({ tostring(name), tostring(subText or ""),
                tostring(serviceType or ""), tostring(reqLevel or ""), tostring(skillName or "") .. " "
                .. tostring(skillRank or ""), tostring(cost or ""), isProfession and "prof" or "" }, "|")
            if rank then
                entry.ranks[rank] = { level = reqLevel, skill = skillRank, cost = cost }
            end
        end
    end
    for _, f in ipairs(FILTERS) do
        if not saved[f] then Compat.Call("SetTrainerServiceTypeFilter", f, false) end
    end
    reading = false
    local tradeskill = Compat.Call("IsTradeskillTrainer")
    if #entry.services == 0 and not retried then
        C_Timer.After(1, function() read(true) end)
        return
    end
    -- Kept: it lists a profession, or the game calls it a profession trainer (as before).
    local kept = entry.skill ~= nil or (tradeskill and #entry.services > 0)
    note(id, entry.name, tradeskill, #entry.services, entry.skill, kept)
    if not kept then return end
    entry.loc = ns.Merchants and ns.Merchants.Here() or nil
    ns.db.trainers = ns.db.trainers or {}
    -- Which factions have opened it, kept across reads ("A", "H", "AH" = neutral; Share.AddSide).
    local old = ns.db.trainers[id]
    entry.sides = ns.Share.AddSide(old and old.sides, Compat.Call("UnitFactionGroup", "player"))
    -- The NPC's own faction as the game reports it ("A" / "H"; neutral NPCs have none).
    entry.group = ns.Share.AddSide(nil, Compat.Call("UnitFactionGroup", "npc")) or (old and old.group)
    ns.db.trainers[id] = entry
    Trainers.Invalidate()
    if ns.Net then ns.Net.Scanned("trainer", id) end
    ns.Debug("trainer", id, entry.name, "skill", entry.skill, "ranks",
        table.concat((function() local t = {} for r in pairs(entry.ranks) do t[#t + 1] = r end return t end)(), ","))
end

-- Every trainer read: your own, then the community's (Data/CommunityTrainers.lua), then ones
-- other players shared in game that at least two players agree on (Core/Net.lua).
-- { [npcID] = entry } (entries have .community = true when not yours).
local all
function Trainers.All()
    if all then return all end
    all = {}
    for id, t in pairs(ns.CommunityTrainers or {}) do
        if t.services and not t.ranks then t.ranks = Trainers.RanksFromServices(t.services) end
        t.community = true
        all[id] = t
    end
    for id, t in pairs(ns.Net and ns.Net.HeardTrainers() or {}) do
        if not all[id] and (t.agree or 1) >= 2 then
            t.ranks = t.ranks or Trainers.RanksFromServices(t.services)
            t.community = true
            all[id] = t
        end
    end
    for id, t in pairs(ns.db and ns.db.trainers or {}) do all[id] = t end
    return all
end

local byRecipe -- [recipeID] = { [npcID] = { cost, skill } }
function Trainers.Invalidate()
    all, byRecipe = nil, nil
end

-- What a trainer teaches (yours or the community's): the entry, or nil when nobody opened it.
function Trainers.Get(id)
    return Trainers.All()[id]
end

-- PURE. One service line ("name|subText|type|level|skill rank|cost|prof") as
-- name, required skill (number or nil), cost (copper or nil).
function Trainers.ParseService(line)
    local name, _, _, _, skill, cost = line:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)")
    if not name then return nil end
    return name, tonumber((skill or ""):match("(%d+)%s*$")), tonumber(cost)
end

-- Recipe IDs by name for a profession, from the recipe cache (built per call to ForRecipe's index).
local function recipesByName()
    local out = {}
    for id, r in pairs(ns.db and ns.db.recipes or {}) do
        if r.n and r.s then
            local key = r.s .. ":" .. r.n
            out[key] = out[key] or {}
            table.insert(out[key], id)
        end
    end
    return out
end

-- Trainers seen teaching a recipe: { [npcID] = { cost, skill, name, loc, seenAt, community } }, or nil.
function Trainers.ForRecipe(recipeID)
    if not byRecipe then
        byRecipe = {}
        local names = recipesByName()
        for npc, t in pairs(Trainers.All()) do
            for _, line in ipairs(t.services or {}) do
                local name, skill, cost = Trainers.ParseService(line)
                if name and not Trainers.ParseRank(name) and t.skill then
                    for _, rid in ipairs(names[t.skill .. ":" .. name] or {}) do
                        byRecipe[rid] = byRecipe[rid] or {}
                        byRecipe[rid][npc] = { cost = cost, skill = skill, name = t.name, loc = t.loc,
                            seenAt = t.seenAt, community = t.community }
                    end
                end
            end
        end
    end
    return byRecipe[recipeID]
end

-- The skill a trainer asked for to learn a recipe (seen in a trainer window), or nil.
function Trainers.RecipeSkill(recipeID)
    local best
    for _, e in pairs(Trainers.ForRecipe(recipeID) or {}) do
        if e.skill and (not best or e.skill > best) then best = e.skill end
    end
    return best
end

-- What a trainer charges for a recipe: the highest cost seen (before reputation discounts), or nil.
function Trainers.RecipeCost(recipeID)
    local best
    for _, e in pairs(Trainers.ForRecipe(recipeID) or {}) do
        if e.cost and (not best or e.cost > best) then best = e.cost end
    end
    return best
end

-- Was trainer `npc`'s window read without `recipeID` in it? true only when it was read (with
-- services) and the recipe's name is known and missing: the classic data that names it as a
-- teacher is wrong for Forever (Godan doesn't teach Enchant Shield - Lesser Stamina).
function Trainers.Lacks(npc, recipeID)
    local t = Trainers.Get(npc)
    local r = ns.db and ns.db.recipes and ns.db.recipes[recipeID]
    if not (t and t.services and #t.services > 0 and r and r.n) then return false end
    if r.s and t.skill and r.s ~= t.skill then return false end
    for _, line in ipairs(t.services) do
        if Trainers.ParseService(line) == r.n then return false end
    end
    return true
end

-- Does trainer `id` teach `rank`? true / false (opened, and it doesn't), nil (never opened).
function Trainers.Teaches(id, rank)
    local t = Trainers.Get(id)
    if not t then return nil end
    return t.ranks[rank] ~= nil
end

-- The level/skill/cost a trainer charged for `rank` of a profession, from any trainer seen.
function Trainers.RankInfo(skillLine, rank)
    for _, t in pairs(Trainers.All()) do
        if t.skill == skillLine and t.ranks[rank] then return t.ranks[rank] end
    end
    return nil
end

-- Crafting trainers come in tiers: Apprentice trainers (Thund) train anyone, but a trainer
-- that also teaches a higher rank only trains you once your skill reaches that rank's
-- requirement (Nogg, Journeyman: 50; Roxxik, Expert: 125). Reported in game 2026-11-29.
-- Gathering and secondary trainers (Makaru teaches every Mining rank) train anyone.
Trainers.TIERED = { [164] = true, [165] = true, [171] = true, [197] = true, [202] = true, [333] = true }
local RANK_INDEX = { Apprentice = 1, Journeyman = 2, Expert = 3, Artisan = 4 }
local RANK_SKILL = { Apprentice = 0, Journeyman = 50, Expert = 125, Artisan = 200 }

-- The highest rank trainer `id` teaches in a profession: from its window read in game, else
-- from Data/RankTrainers.lua (listed under its highest rank), else nil.
local function highestRank(id, skillLine)
    local best
    local t = Trainers.Get(id)
    if t and t.ranks and (not t.skill or t.skill == skillLine) then
        for rank in pairs(t.ranks) do
            if RANK_INDEX[rank] and (not best or RANK_INDEX[rank] > RANK_INDEX[best]) then best = rank end
        end
        if best then return best end
    end
    local c = ns.RankTrainers and ns.RankTrainers.crafting[skillLine]
    for rank, list in pairs(c or {}) do
        for _, e in ipairs(list) do
            if e.id == id and RANK_INDEX[rank] and (not best or RANK_INDEX[rank] > RANK_INDEX[best]) then
                best = rank
            end
        end
    end
    return best
end

-- The skill trainer `id` asks for before it trains you in `skillLine`: 0 for anyone, a number,
-- or nil when unknown.
function Trainers.MinSkill(id, skillLine)
    if not Trainers.TIERED[skillLine] then return 0 end
    local rank = highestRank(id, skillLine)
    if not rank then return nil end
    if rank == "Apprentice" then return 0 end
    local info = Trainers.RankInfo(skillLine, rank)
    return info and info.skill or RANK_SKILL[rank]
end

-- Will trainer `id` train someone with `skill` in `skillLine`? false only when known not to.
function Trainers.CanTrain(id, skillLine, skill)
    local need = Trainers.MinSkill(id, skillLine)
    return not (need and (skill or 0) < need)
end

-- PURE. The skill needed to learn `rank` (fallback when no trainer window had it).
function Trainers.RankSkill(rank)
    return RANK_SKILL[rank]
end

function Trainers.Start()
    -- Trainers read by an earlier version: rebuild their ranks from the saved services.
    for _, t in pairs(ns.db.trainers or {}) do
        if t.services then t.ranks = Trainers.RanksFromServices(t.services) end
    end
    Trainers.Invalidate()
    ns.On("TRAINER_SHOW", function() C_Timer.After(0.2, function() read() end) end)
end
