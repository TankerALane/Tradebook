-- Core/Compat.lua
-- Safe wrappers around the WoW API. Nothing here throws into the user's chat:
-- failures return nil and are only printed with /tb debug on.

local _, ns = ...

local Compat = {}
ns.Compat = Compat

local function resolve(path)
    local cur = _G
    for part in path:gmatch("[^%.]+") do
        if type(cur) ~= "table" then return nil end
        cur = cur[part]
    end
    return cur
end
Compat.Resolve = resolve

function Compat.Has(path)
    return type(resolve(path)) == "function"
end

local function passResults(path, ok, ...)
    if not ok then
        ns.Debug("API error", path, (...))
        return
    end
    return ...
end

-- Call an API by dotted name. Returns its results, or nothing on a missing API or error.
function Compat.Call(path, ...)
    local fn = resolve(path)
    if type(fn) ~= "function" then
        ns.Debug("missing API", path)
        return
    end
    return passResults(path, pcall(fn, ...))
end

function Compat.IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) == true
end

-- Debug printing (only when /tb debug is on). The last DEBUG_KEEP lines are also kept in
-- TradebookDB.debugLog (written on /reload or logout), so bug reports can be read from the
-- SavedVariables instead of copied out of chat.
local DEBUG_KEEP = 300
function ns.Debug(...)
    local db = ns.db
    if not (db and db.settings and db.settings.debug) then return end
    local parts = {}
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        parts[#parts + 1] = Compat.IsSecret(v) and "<secret>" or tostring(v)
    end
    local line = table.concat(parts, " ")
    print("|cffb07a3aTradebook debug|r: " .. line)
    db.debugLog = db.debugLog or {}
    local log = db.debugLog
    log[#log + 1] = date("%H:%M:%S ") .. line
    while #log > DEBUG_KEEP do table.remove(log, 1) end
end

function ns.Print(msg)
    print("|cffd9a54a" .. ns.L.ADDON_TITLE .. "|r: " .. tostring(msg))
end

-- Ask the game to load an item (ID or link), at most once every ITEM_RETRY s per item: an item
-- the game can't load would otherwise be asked for again on every redraw.
Compat.ITEM_RETRY = 60
local askedAt, waiting = {}, {}
function Compat.RequestItem(item)
    local id = tonumber(item) or tonumber(tostring(item):match("item:(%d+)"))
    if not id then return false end
    local now = GetTime and GetTime() or 0
    if askedAt[id] and now - askedAt[id] < Compat.ITEM_RETRY then return false end
    askedAt[id], waiting[id] = now, true
    Compat.Call("C_Item.RequestLoadItemDataByID", id)
    return true
end

-- An item load finished (ITEM_DATA_LOAD_RESULT, GET_ITEM_INFO_RECEIVED): true only when Tradebook
-- asked for that item and it loaded, so there's something new to show. Other addons' item loads
-- and failed ones are no reason to redraw.
function Compat.ItemArrived(id, success)
    if not id or Compat.IsSecret(id) or not waiting[id] then return false end
    waiting[id] = nil
    return success == true
end

-- Item name/icon/quality with a load request when not cached yet.
function Compat.ItemInfo(itemID)
    if not itemID then return end
    local name, link, quality, _, _, _, _, _, _, icon = Compat.Call("C_Item.GetItemInfo", itemID)
    if not name then
        Compat.RequestItem(itemID)
        icon = icon or Compat.Call("C_Item.GetItemIconByID", itemID)
    end
    return name, link, quality, icon
end

function Compat.ClassColor(classFile)
    local color = classFile and C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(classFile)
    if color then return color end
    return HIGHLIGHT_FONT_COLOR
end

function Compat.ProfessionTexture(skillLineID)
    local tex = Compat.Call("C_TradeSkillUI.GetTradeSkillTexture", skillLineID)
    if tex and tex ~= 0 then return tex end
    local p = ns.Professions.Get(skillLineID)
    return p and p.icon or "Interface\\Icons\\INV_Misc_QuestionMark"
end
