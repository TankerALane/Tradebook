-- Core/LookUp.lua
-- Alt+click an item in your bags or an item link in chat: Tradebook opens on the Vendors tab
-- with that item (its nearest vendors, or its auction price when no vendor sells it).
-- Bag items and chat links both pass modified clicks to the game's HandleModifiedItemClick
-- (checked in Forever's UI source), so one hook covers both. Forever binds nothing to Alt there.
-- Left alone while the auction house, mailbox or trade window is open: other addons
-- (Auctionator, Postal) use Alt+click on bag items there. Setting: altLookup.
-- FromLink is PURE (tests/run.lua); the rest needs the game.

local _, ns = ...
local L = ns.L

local LookUp = {}
ns.LookUp = LookUp

-- PURE. The item ID and name in an item link ("|Hitem:2589:...|h[Linen Cloth]|h").
function LookUp.FromLink(link)
    if type(link) ~= "string" then return nil end
    local id = tonumber(link:match("|Hitem:(%d+)") or link:match("^item:(%d+)"))
    if not id then return nil end
    return id, link:match("|h%[(.-)%]|h")
end

function LookUp.Enabled()
    return not (ns.db and ns.db.settings.altLookup == false)
end

-- Windows where other addons use Alt+click on bag items.
local BUSY = { "AuctionHouseFrame", "AuctionFrame", "MailFrame", "TradeFrame" }

local function busy()
    for _, name in ipairs(BUSY) do
        local f = _G[name]
        if f and f.IsShown and f:IsShown() then return true end
    end
    return false
end

-- Alt+click looks items up right now.
function LookUp.Active()
    return LookUp.Enabled() and not busy()
end

local pending -- { itemID, name }: clicked in combat, opened when it ends

function LookUp.Open(itemID, name)
    if not (ns.UI and ns.UI.ShowVendorItem) then return end
    if InCombatLockdown() then
        -- The window holds secure buttons (Find Herbs...), which can't be shown in combat.
        if not pending then ns.Print(L.LOOKUP_COMBAT) end
        pending = { itemID, name }
        return
    end
    ns.UI.ShowVendorItem(itemID, name)
end

-- Alt+right-click: the item's prices address on the website (Tradebook 2.0; settings.prices and
-- webAltRight). The plain right-click is never touched.
function LookUp.WebActive()
    return ns.Web and ns.Web.PricesOn() and ns.db.settings.webAltRight ~= false and not busy()
end

local function onModifiedClick(link)
    if not (IsAltKeyDown() and not IsShiftKeyDown() and not IsControlKeyDown()) then return end
    local button = GetMouseButtonClicked and GetMouseButtonClicked()
    if button == "RightButton" then
        if not LookUp.WebActive() then return end
        local itemID, name = LookUp.FromLink(link)
        if itemID then ns.Web.ShowPrices(itemID, name) end
        return
    end
    if button and button ~= "LeftButton" then return end
    if not LookUp.Active() then return end
    local itemID, name = LookUp.FromLink(link)
    if itemID then LookUp.Open(itemID, name) end
end

-- Tooltip hint: only where Alt+click works (bag slots and chat links, while it's active).
local function bagSlot(owner)
    if not (owner and owner.GetBagID and owner.GetID) then return false end
    local ok, bag = pcall(owner.GetBagID, owner)
    return ok and type(bag) == "number"
end

-- The price history hint only for items with a page on the website.
function LookUp.HasPage(tooltip)
    if not tooltip.GetItem then return true end
    local _, link = tooltip:GetItem()
    local itemID = LookUp.FromLink(link)
    return not itemID or ns.Web.HasPage(itemID)
end

local function addHint(tooltip)
    local lookup, web = LookUp.Active(), LookUp.WebActive()
    if not (lookup or web) then return end
    local owner = tooltip.GetOwner and tooltip:GetOwner()
    if tooltip == _G.ItemRefTooltip or bagSlot(owner) then
        if lookup then tooltip:AddLine(L.LOOKUP_HINT, 0.5, 0.75, 1) end
        if web and LookUp.HasPage(tooltip) then tooltip:AddLine(L.LOOKUP_HINT_WEB, 0.5, 0.75, 1) end
    end
end

local function hookTooltips()
    local processor = _G.TooltipDataProcessor
    if processor and processor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        processor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip)
            if tooltip ~= GameTooltip and tooltip ~= _G.ItemRefTooltip then return end
            addHint(tooltip)
        end)
        return
    end
    for _, tt in ipairs({ GameTooltip, _G.ItemRefTooltip }) do
        if tt and tt.HookScript then tt:HookScript("OnTooltipSetItem", addHint) end
    end
end

function LookUp.Start()
    if type(HandleModifiedItemClick) == "function" then
        hooksecurefunc("HandleModifiedItemClick", onModifiedClick)
    end
    hookTooltips()
    ns.On("PLAYER_REGEN_ENABLED", function()
        if pending then
            local p = pending
            pending = nil
            ns.UI.ShowVendorItem(p[1], p[2])
        end
    end)
end
