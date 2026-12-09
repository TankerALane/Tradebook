-- UI/Details.lua
-- Right-hand recipe details: result item, who knows it, reagents (with an expandable
-- tree of reagents made by other recipes), sources, and the craft controls.

local _, ns = ...
local L, W, Compat = ns.L, ns.W, ns.Compat
local Recipes, Reagents = ns.Recipes, ns.Reagents

local Details = {}
ns.Details = Details

-- Window width outside the details pane: insets plus the recipe list column (ProfessionView).
local DETAILS_MARGIN = 6 + 8 + 330 + 22 + 8 + 6
local LINE_H = 22
local LARGE_LINE_H = 42 -- reagent rows
local LARGE_ICON = 36   -- about the size of the default window's reagent slots
local Pane = {}
Pane.__index = Pane

---------------------------------------------------------------------------
-- a simple vertical line layout inside a scroll frame
---------------------------------------------------------------------------

function Pane:Line()
    self.used = self.used + 1
    local line = self.lines[self.used]
    if not line then
        line = CreateFrame("Button", nil, self.content)
        line:SetHeight(LINE_H)
        line.item = W.ItemButton(line, 18)
        line.toggle = CreateFrame("Button", nil, line)
        line.toggle:SetSize(14, 14)
        line.toggle:SetNormalAtlas("Professions-Slot-Plus")
        line.text = W.Text(line, "GameFontHighlightSmall")
        line.text:SetWordWrap(false)
        line.right = W.Text(line, "GameFontHighlightSmall", "RIGHT")
        line.right:SetPoint("RIGHT", -4, 0)
        line.right:SetWordWrap(false)
        line:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        self.lines[self.used] = line
    end
    line:ClearAllPoints()
    line:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, -self.y)
    line:SetPoint("RIGHT", self.content, "RIGHT", 0, 0)
    line.item:Hide()
    line.toggle:Hide()
    if line.check then line.check:Hide() end
    line.text:SetFontObject("GameFontHighlightSmall")
    line.text:SetTextColor(1, 1, 1)
    line.right:SetText("")
    line.right:SetFontObject("GameFontHighlightSmall")
    line.right:ClearAllPoints()
    line.right:SetPoint("RIGHT", -4, 0)
    line.right:SetJustifyH("RIGHT")
    line:SetScript("OnClick", nil)
    line:SetScript("OnEnter", nil)
    line:SetScript("OnLeave", nil)
    line:GetHighlightTexture():SetAlpha(0)
    line:Show()
    return line
end

-- Add a line: { indent, itemID, text, right, color, font, onClick, toggle = bool|nil, expanded, onToggle,
-- tooltip, large = true for a big icon row (reagents, like the default window's slots),
-- target = NPC name: clicking also targets it when nearby (secure button, out of combat),
-- rightAt = x: put the right value left-aligned at x instead of at the right edge,
-- check = bool|nil: a checkbox at the left, ticked or not; onCheck(on) when it's clicked;
-- checkSpace = true: no checkbox, but the same space for it }
function Pane:Add(o)
    local line = self:Line()
    local height = o.large and LARGE_LINE_H or LINE_H
    line:SetHeight(height)
    self.y = self.y + height
    local x = (o.indent or 0) * 16
    if o.toggle ~= nil then
        line.toggle:Show()
        line.toggle:ClearAllPoints()
        line.toggle:SetPoint("LEFT", x, 0)
        line.toggle:SetNormalAtlas(o.expanded and "Campaign_HeaderIcon_Open" or "Professions-Slot-Plus")
        line.toggle:SetScript("OnClick", o.onToggle)
    end
    if o.check ~= nil then
        if not line.check then
            line.check = CreateFrame("CheckButton", nil, line, "UICheckButtonTemplate")
            line.check:SetSize(20, 20)
        end
        local check = line.check
        check:Show()
        check:ClearAllPoints()
        check:SetPoint("LEFT", x - 2, 0)
        check:SetChecked(o.check)
        check:SetScript("OnClick", function(btn)
            if o.onCheck then o.onCheck(btn:GetChecked() and true or false) end
        end)
        x = x + 20
    elseif o.checkSpace then
        x = x + 20 -- lines up with rows that have a checkbox
    end
    -- Large rows always keep the "+" column so their icons line up with or without it.
    if o.toggle ~= nil or o.large then x = x + 16 end
    if o.itemID or o.spellID then
        local size = o.large and LARGE_ICON or 18
        line.item:SetSize(size, size)
        line.item:SetSlotStyle(o.large == true)
        line.item:Show()
        line.item:ClearAllPoints()
        line.item:SetPoint("LEFT", x, 0)
        line.item:SetItem(o.itemID, nil, o.icon, o.spellID)
        x = x + size + 6
    end
    line.text:ClearAllPoints()
    line.text:SetPoint("LEFT", x, 0)
    line.text:SetPoint("RIGHT", line.right, "LEFT", -6, 0)
    if o.font then line.text:SetFontObject(o.font) end
    if o.large then line.right:SetFontObject("GameFontHighlight") end
    line.text:SetText(o.text or "")
    if o.color then line.text:SetTextColor(o.color:GetRGB()) end
    line.right:SetText(o.right or "")
    -- The right column (place and distance) always fits on one line; the name gets "..."
    -- instead when space runs out.
    local fs = line.right
    local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
    fs:SetWidth(math.ceil(w) + 2)
    if o.rightAt then
        fs:ClearAllPoints()
        fs:SetPoint("LEFT", o.rightAt, 0)
        fs:SetJustifyH("LEFT")
    end
    if o.onClick then
        line:GetHighlightTexture():SetAlpha(1)
        line:SetScript("OnClick", o.onClick)
    end
    if o.tooltip then W.Tooltip(line, o.tooltip) end
    if o.target and o.onClick then
        ns.TargetButtons.Attach(self, line, o.target, o.onClick,
            o.targetTooltip or o.tooltip)
    end
    return line
end

function Pane:Gap(h)
    self.y = self.y + (h or 6)
end

function Pane:Begin()
    self.used, self.y = 0, 0
    ns.TargetButtons.Release(self)
end

function Pane:Finish()
    for i = self.used + 1, #self.lines do self.lines[i]:Hide() end
    self.content:SetHeight(math.max(1, self.y))
end

-- A scrolling line pane (Add/Gap/Begin/Finish) inside `parent`, for other windows.
-- Fills `parent` (leave room for a scroll bar on the right).
function Details.NewLinePane(parent)
    local self = setmetatable({ lines = {}, used = 0, y = 0, expanded = {} }, Pane)
    local scroll = CreateFrame("ScrollFrame", nil, parent)
    scroll:SetPoint("TOPLEFT")
    scroll:SetPoint("BOTTOMRIGHT", -14, 0)
    local bar = CreateFrame("EventFrame", nil, parent, "MinimalScrollBar")
    bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 4, 0)
    bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 4, 0)
    self.content = CreateFrame("Frame", nil, scroll)
    self.content:SetSize(1, 1)
    scroll:SetScrollChild(self.content)
    scroll:SetScript("OnSizeChanged", function(_, w) self.content:SetWidth(w) end)
    ScrollUtil.InitScrollFrameWithScrollBar(scroll, bar)
    self.scroll = scroll
    return self
end

---------------------------------------------------------------------------
-- construction
---------------------------------------------------------------------------

function Details.Create(parent)
    local self = setmetatable({ lines = {}, used = 0, y = 0, expanded = {} }, Pane)
    local f = CreateFrame("Frame", nil, parent)
    self.frame = f

    -- Header: result item, name, makes N, favorite/pin.
    self.output = W.ItemButton(f, 42)
    self.output:SetPoint("TOPLEFT", 2, -2)
    self.output:SetSlotStyle(true)
    -- Right-click the result: the recipe's page on the Tradebook website, to copy.
    self.output:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    self.output:HookScript("OnClick", function(_, button)
        if button == "RightButton" and self.recipeID then
            local r = ns.db.recipes and ns.db.recipes[self.recipeID]
            ns.Web.Show(ns.Web.Recipe(self.recipeID, r and r.n), r and r.n)
        end
    end)
    self.output:HookScript("OnEnter", function()
        if self.recipeID and GameTooltip:IsOwned(self.output) then
            GameTooltip:AddLine(L.WEB_RIGHT_CLICK, 0.7, 0.7, 0.7)
            GameTooltip:Show()
        end
    end)
    self.title = W.Text(f, "GameFontNormalLarge")
    self.title:SetPoint("TOPLEFT", self.output, "TOPRIGHT", 10, -2)
    self.title:SetPoint("RIGHT", f, "RIGHT", -96, 0)
    self.title:SetWordWrap(false)
    self.sub = W.Text(f, "GameFontHighlightSmall")
    self.sub:SetPoint("TOPLEFT", self.title, "BOTTOMLEFT", 0, -4)
    self.sub:SetPoint("RIGHT", f, "RIGHT", -96, 0)

    -- Required tools under "Makes N", like the default window: "Requires: Anvil, Forge", each
    -- red when you're not near one (re-read every 0.75 s while the profession is open). Click
    -- a red station for a waypoint to the nearest one (Questie).
    local tools = CreateFrame("Frame", nil, f)
    tools:SetPoint("TOPLEFT", self.sub, "BOTTOMLEFT", 0, -2)
    tools:SetPoint("RIGHT", f, "RIGHT", -96, 0)
    tools:SetHeight(14)
    tools:SetHyperlinksEnabled(true)
    tools.text = W.Text(tools, "GameFontHighlightSmall")
    tools.text:SetAllPoints()
    tools.text:SetWordWrap(false)
    tools:SetScript("OnHyperlinkClick", function(_, link) self:ToolClick(link) end)
    tools:SetScript("OnHyperlinkEnter", function(frame, link) self:ToolTooltip(frame, link) end)
    tools:SetScript("OnHyperlinkLeave", GameTooltip_Hide)
    local since = 0
    tools:SetScript("OnUpdate", function(_, elapsed)
        since = since + elapsed
        if since < 0.75 then return end
        since = 0
        self:RefreshTools()
    end)
    tools:Hide()
    self.tools = tools

    self.favBtn = CreateFrame("Button", nil, f)
    self.favBtn:SetSize(22, 22)
    self.favBtn:SetPoint("TOPRIGHT", -2, -2)
    self.favBtn.tex = self.favBtn:CreateTexture(nil, "ARTWORK")
    self.favBtn.tex:SetAllPoints()
    self.favBtn.tex:SetAtlas("auctionhouse-icon-favorite")
    self.favBtn:SetScript("OnClick", function()
        local id = self.recipeID
        if not id then return end
        ns.db.favorites[id] = not ns.db.favorites[id] or nil
        ns.UI.Refresh()
    end)
    W.Tooltip(self.favBtn, function() return ns.db.favorites[self.recipeID] and L.UNFAVORITE or L.FAVORITE end)

    self.pinBtn = W.Button(f, L.PIN, 56, 20)
    self.pinBtn:SetPoint("RIGHT", self.favBtn, "LEFT", -6, 0)
    self.pinBtn:SetScript("OnClick", function()
        local id = self.recipeID
        if not id then return end
        if ns.db.pinned[id] then ns.db.pinned[id] = nil else ns.db.pinned[id] = self:Quantity() end
        ns.UI.Refresh() -- moves it into/out of the Pinned group in the list
    end)

    -- Scrolling body.
    local scroll = CreateFrame("ScrollFrame", nil, f)
    scroll:SetPoint("TOPLEFT", self.output, "BOTTOMLEFT", 0, -10)
    scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 64)
    local bar = CreateFrame("EventFrame", nil, f, "MinimalScrollBar")
    bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 4, 0)
    bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 4, 0)
    self.content = CreateFrame("Frame", nil, scroll)
    self.content:SetSize(1, 1)
    scroll:SetScrollChild(self.content)
    scroll:SetScript("OnSizeChanged", function(_, w) self.content:SetWidth(w) end)
    ScrollUtil.InitScrollFrameWithScrollBar(scroll, bar)
    self.scroll = scroll

    -- Craft bar.
    self.status = W.Text(f, "GameFontNormalSmall")
    self.status:SetPoint("BOTTOMLEFT", 2, 36)
    self.status:SetPoint("RIGHT", f, "RIGHT", -2, 0)

    self.craftAll = W.Button(f, L.CRAFT_ALL, 90, 22)
    self.craftAll:SetPoint("BOTTOMRIGHT", -2, 4)
    self.qty = CreateFrame("EditBox", nil, f, "NumericInputSpinnerTemplate")
    self.qty:SetPoint("RIGHT", self.craftAll, "LEFT", -34, 0)
    self.qty:SetMinMaxValues(1, 999)
    self.qty:SetValue(1)
    self.qty:SetOnValueChangedCallback(function()
        -- Typed or spun by hand during a batch: stop counting down (the game keeps crafting
        -- the batch it was given; the box now shows your number).
        if not self.settingQty then self.qtyDetached = true end
        self:RefreshReagents()
    end)
    self.craft = W.Button(f, L.CRAFT, 80, 22)
    self.craft:SetPoint("RIGHT", self.qty, "LEFT", -30, 0)
    -- Each click makes exactly one call (Phase 0: crafting and opening need a hardware event).
    -- If only the profession is closed, the button reads "Open <profession>" and opens it.
    -- The quantity box counts down as the crafts finish (Core/Crafting.lua: CRAFT_PROGRESS).
    self.craft:SetScript("OnClick", function()
        self.qtyDetached = false
        ns.Crafting.Click(self.recipeID, self:Quantity())
        C_Timer.After(0.3, function() self:Refresh() end)
    end)
    self.craftAll:SetScript("OnClick", function()
        local _, max = ns.Crafting.State(self.recipeID)
        if max and max > 0 then
            self.qtyDetached = false
            local ok, times = ns.Crafting.Craft(self.recipeID, max)
            if ok then self:SetQuantity(times) end
        end
        C_Timer.After(0.2, function() self:Refresh() end)
    end)
    ns.Listen("CRAFT_PROGRESS", function(recipeID, left, stopped)
        if recipeID == self.recipeID then self:RefreshCraft() end -- "Next (n left)" for enchants
        if recipeID ~= self.recipeID or self.qtyDetached then return end
        -- Done: back to 1. Stopped early: what's left, to carry on with Craft.
        self:SetQuantity(left > 0 and left or 1)
        if left <= 0 and not stopped then self.qtyDetached = false end
    end)

    self.defaultBtn = W.Button(f, L.OPEN_IN_DEFAULT, 180, 22)
    self.defaultBtn:SetPoint("BOTTOMLEFT", 2, 4)
    self.defaultBtn:SetScript("OnClick", function()
        if self.recipeID then ns.Crafting.OpenInDefault(self.recipeID) end
    end)
    self.shopBtn = W.Button(f, L.SHOPPING_LIST, 120, 22)
    self.shopBtn:SetPoint("LEFT", self.defaultBtn, "RIGHT", 4, 0)
    self.shopBtn:SetScript("OnClick", function(btn)
        MenuUtil.CreateContextMenu(btn, function(_, root)
            root:CreateButton(L.SHOPPING_LIST, function()
                ns.Shopping.Show({ { recipeID = self.recipeID, times = self:Quantity() } })
            end)
            root:CreateButton(L.SHOPPING_PINNED, function() ns.Shopping.ShowPinned() end)
        end)
    end)
    f:SetScript("OnSizeChanged", function() self:LayoutButtons() end)
    return self
end

-- The button row: Open in default window, Shopping list | Craft, quantity, Craft All. When
-- the pane is too narrow for one row, the left two move up onto their own row (and the
-- status line and the scrolling body move up with them). The window keeps at least the
-- width of the wider half.
function Pane:LayoutButtons()
    local left = self.defaultBtn:GetWidth() + 4 + self.shopBtn:GetWidth() + 2
    local right = self.craft:GetWidth() + 30 + self.qty:GetWidth() + 34 + self.craftAll:GetWidth() + 2
    ns.UI.SetMinWidth("craftRow", math.max(left, right) + 4 + DETAILS_MARGIN)
    local stacked = self.frame:GetWidth() < left + 16 + right
    if stacked == self.stacked then return end
    self.stacked = stacked
    local lift = stacked and 26 or 0
    self.defaultBtn:ClearAllPoints()
    self.defaultBtn:SetPoint("BOTTOMLEFT", 2, 4 + lift)
    self.status:ClearAllPoints()
    self.status:SetPoint("BOTTOMLEFT", 2, 36 + lift)
    self.status:SetPoint("RIGHT", self.frame, "RIGHT", -2, 0)
    self.scroll:SetPoint("BOTTOMRIGHT", self.frame, "BOTTOMRIGHT", -14, 64 + lift)
end

function Pane:Quantity()
    return math.max(1, tonumber(self.qty:GetValue()) or 1)
end

-- Set the quantity box (1-999), e.g. to a leveling plan step's crafts.
function Pane:SetQuantity(n)
    if not (self.qty and n) then return end
    self.settingQty = true
    self.qty:SetValue(math.max(1, math.min(999, math.floor(n))))
    self.settingQty = false
end

---------------------------------------------------------------------------
-- content
---------------------------------------------------------------------------

function Pane:SetRecipe(recipeID, charKey)
    if self.recipeID ~= recipeID then
        self.expanded = {}
        -- Back on a recipe that's still being crafted: show what's left of its batch.
        local batch = ns.Crafting.Batch()
        self.qtyDetached = false
        self:SetQuantity(batch and batch.recipeID == recipeID and batch.left or 1)
    end
    self.recipeID, self.charKey = recipeID, charKey
    self:Refresh()
end

local function knownByText(keys)
    local names = {}
    for i, key in ipairs(keys) do
        if i > 6 then
            names[#names + 1] = "+" .. (#keys - 6)
            break
        end
        local c = ns.db.characters[key]
        names[#names + 1] = c and W.ClassName(c) or key
    end
    return table.concat(names, ", ")
end

-- "Made by <recipe> (<profession>)" line for a reagent maker, with who knows it,
-- followed by that maker's own reagent sub-tree.
function Pane:AddMaker(maker, indent, path)
    local r = ns.db.recipes[maker.recipeID]
    local prof = ns.Professions.Get(maker.skillLineID)
    local profName = prof and (L[prof.name] or prof.name) or "?"
    local who = Recipes.KnownBy(ns.db, maker.recipeID)
    self:Add({ indent = indent, text = L.MADE_BY:format((r and r.n or "?") .. " (" .. profName .. ")"),
        right = #who > 0 and knownByText(who) or W.ColorText(W.GREY, L.NOBODY),
        onClick = function() ns.UI.OpenRecipe(maker.recipeID, nil, true) end })
    self:AddTree(maker.children, indent + 1, path .. "." .. maker.recipeID)
end

function Pane:AddTree(nodes, indent, path)
    for i, node in ipairs(nodes) do
        local key = path .. "." .. i
        local name = Compat.ItemInfo(node.itemID) or ("item:" .. node.itemID)
        if #node.makers > 0 then
            self:Add({ indent = indent, itemID = node.itemID, text = name, right = "x" .. node.count,
                toggle = true, expanded = self.expanded[key],
                onToggle = function() self.expanded[key] = not self.expanded[key]; self:Refresh() end })
            if self.expanded[key] then
                for _, maker in ipairs(node.makers) do self:AddMaker(maker, indent + 1, key) end
            end
        end
    end
end

-- Reagent tooltip: this character's bags/bank, then (no header) every other character who has
-- some (first name, class colour, bags + bank from their last login / bank visit).
-- "Name  (lvl 12-14)" for mobs.
local function levelText(e)
    if not e.minLevel then return "" end
    if e.maxLevel and e.maxLevel ~= e.minLevel then return "  " .. L.LEVEL_RANGE:format(e.minLevel, e.maxLevel) end
    return "  " .. L.LEVEL_ONE:format(e.minLevel)
end

-- "Stormwind City (52, 47)  ·  120 yd"
local function placeText(e)
    local text = L.PLACE:format(ns.Questie.ZoneName(e.areaID), e.x, e.y)
    local d = ns.Locations.DistanceText(e.distance)
    if d then text = text .. "  " .. W.ColorText(W.GREY, d) end
    return text
end
Details.PlaceText = placeText

-- "Learnable now" / "15 more skill (190)" / "Train Artisan first (190)" for Recipes.CouldLearn.
function Details.CouldLearnText(cl)
    if cl.status == "now" then return W.ColorText(W.GREEN, L.COULD_NOW) end
    if cl.status == "skill" then return W.ColorText(W.GOLD, L.COULD_MORE:format(cl.required - cl.rank, cl.required)) end
    if cl.status == "rank" then
        local step = ns.RankUps.byCap[cl.max]
        local rank = step and L.RANK_NAMES[step.rank]
        return W.ColorText(W.RED, rank and L.COULD_TRAIN:format(rank, cl.required) or L.COULD_NEEDS:format(cl.required))
    end
    return W.ColorText(W.GREY, L.COULD_UNKNOWN)
end


-- Does Tradebook know where to get a material: a vendor in the vendor database (scanned,
-- community, other players, Questie) or Questie's drops and nodes?
local function hasSources(itemID)
    return ns.VendorDB.HasVendors(itemID) or ns.Questie.HasSources(itemID)
end

-- Questie's vendor lists load in the background (a batch per frame); refresh once they're in.
local questieVendorsAsked = false
local function loadQuestieVendors(pane)
    if questieVendorsAsked or not ns.Questie.Available() or ns.VendorDB.QuestieLoaded() then return end
    questieVendorsAsked = true
    ns.VendorDB.Load(function() pane:Refresh() end)
end

-- The nearest vendors of a material from the vendor database, works without Questie.
local function vendorSetWaypoint(row)
    local w = row.waypoint
    if not w then return end
    if w.map then ns.Waypoints.SetOnMap(w.map, w.x, w.y, row.name) else ns.Waypoints.Set(w.areaID, w.x, w.y, row.name) end
end

local function vendorPlace(row)
    local parts = {}
    if row.zone then parts[#parts + 1] = row.zone end
    if row.waypoint and row.waypoint.x then parts[#parts + 1] = ("(%.0f, %.0f)"):format(row.waypoint.x, row.waypoint.y) end
    local d = ns.Locations.DistanceText(row.distance)
    if d then parts[#parts + 1] = W.ColorText(W.GREY, d) end
    return table.concat(parts, "  ")
end

function Pane:AddVendors(itemID, indent)
    loadQuestieVendors(self)
    local rows = ns.VendorDB.ItemVendors(itemID, 5)
    if #rows == 0 then return false end
    self:Add({ indent = indent, text = L.SOLD_BY, color = W.GOLD })
    for _, row in ipairs(rows) do
        local name = row.name or ("NPC " .. row.npcID)
        local price = ns.Merchants.PriceText({ price = row.price, cost = row.cost })
        self:Add({ indent = indent + 1, text = price ~= "" and (name .. "  " .. price) or name,
            right = vendorPlace(row),
            onClick = row.waypoint and function() vendorSetWaypoint(row) end or nil,
            target = row.waypoint and row.name or nil,
            tooltip = { name, row.waypoint and L.WAYPOINT_TARGET_CLICK or nil } })
    end
    return true
end

-- Where to get a material: the nearest vendors (vendor database), then mobs and gathering
-- nodes (QuestieDB); click a line to set a waypoint.
function Pane:AddWhereToGet(itemID, indent)
    local hadVendors = self:AddVendors(itemID, indent)
    local data = ns.Questie.WhereToGet(itemID)
    if not data then return end
    local function section(title, list, nameOf, isNpc)
        if #list == 0 then return end
        self:Add({ indent = indent, text = title, color = W.GOLD })
        for _, e in ipairs(list) do
            local hint = isNpc and L.WAYPOINT_TARGET_CLICK or L.WAYPOINT_CLICK
            self:Add({ indent = indent + 1, text = nameOf(e), right = placeText(e),
                onClick = function() ns.Waypoints.Set(e.areaID, e.x, e.y, e.name) end,
                target = isNpc and e.name or nil,
                tooltip = e.sub and { e.name, e.sub, hint } or { e.name, hint } })
        end
    end
    if not hadVendors then section(L.SOLD_BY, data.vendors, function(e) return e.name end, true) end
    section(L.DROPPED_BY, data.drops, function(e) return e.name .. levelText(e) end, true)
    section(L.GATHERED_FROM, data.objects, function(e) return e.name end, false)
    if not data.located then self:Add({ indent = indent, text = L.WHERE_NO_POSITION, color = W.GREY }) end
end

local INDENT = "    "

-- "(Bank: 3) (Mail: 5) " before a reagent's have/need when the bags are short: where the rest
-- is. COD mail separately, in grey (not yours until paid).
function Details.ElsewhereText(item)
    if (item.missing or 0) == 0 then return "" end
    local out = ""
    local bank = (item.bank or 0) + (item.account or 0)
    if bank > 0 then out = out .. W.ColorText(W.GOLD, "(" .. L.IN_BANK:format(bank) .. ") ") end
    if (item.mail or 0) > 0 then out = out .. W.ColorText(W.GOLD, "(" .. L.IN_MAIL:format(item.mail) .. ") ") end
    if (item.cod or 0) > 0 then out = out .. W.ColorText(W.GREY, "(" .. L.IN_MAIL_COD:format(item.cod) .. ") ") end
    return out
end

-- "In the mail from Thornick" / "In the mail: bought at the auction house".
function Details.MailFromText(key)
    if key == ns.Mail.AH then return L.MAIL_FROM_AH end
    local ch = ns.db.characters[key]
    return ch and L.MAIL_FROM:format(W.ClassName(ch)) or nil
end

-- Enchants you know: the item to enchant, chosen here once, so Craft casts straight onto it
-- (and repeats on it). Click: the items it can go on.
function Pane:AddEnchantTarget(id)
    local mine = ns.char and ns.char.professions[ns.db.recipes[id].s]
    if self.charKey ~= ns.charKey or not (mine and mine.recipes and mine.recipes[id]) then return end
    if not ns.Crafting.IsEnchant(id) then return end
    local _, link, icon = ns.Crafting.EnchantTarget(id)
    local pane = self
    local function choose(owner)
        local list = ns.Crafting.EnchantTargets(id)
        MenuUtil.CreateContextMenu(owner, function(_, root)
            root:CreateTitle(L.ENCHANT_ONTO)
            if #list == 0 then root:CreateTitle(L.ENCHANT_NO_TARGETS) end
            for _, t in ipairs(list) do
                local text = (t.icon and ("|T" .. t.icon .. ":14|t ") or "") .. (t.link or "?")
                if t.equipped then text = text .. W.ColorText(W.GREY, "  " .. L.ENCHANT_EQUIPPED) end
                root:CreateButton(text, function()
                    ns.Crafting.SetEnchantTarget(id, t.guid)
                    pane:Refresh()
                end)
            end
            if link then
                root:CreateButton(L.ENCHANT_CLEAR, function()
                    ns.Crafting.SetEnchantTarget(id, nil)
                    pane:Refresh()
                end)
            end
        end)
    end
    self:Add({ text = L.ENCHANT_ONTO, font = "GameFontNormal", color = W.GOLD })
    self:Add({ indent = 1,
        text = link and ((icon and ("|T" .. icon .. ":16|t ") or "") .. link) or W.ColorText(W.GREY, L.ENCHANT_CHOOSE),
        right = W.ColorText(W.GREY, L.ENCHANT_CHANGE),
        onClick = function(row) choose(row) end,
        tooltip = { L.ENCHANT_ONTO, L.ENCHANT_TIP } })
    self:Gap()
end

-- Cooldown section: for a recipe with a cooldown, each of your characters who knows it: ready,
-- or when.
function Pane:AddCooldown(id)
    local g = ns.Cooldowns.GroupOf(id)
    if not g then return end
    local now = GetServerTime()
    self:Add({ text = L.CD_SECTION, font = "GameFontNormal", color = W.GOLD,
        tooltip = g == "c310" and { L.CD_SECTION, L.CD_SHARED_TIP } or nil })
    for _, key in ipairs(Recipes.KnownBy(ns.db, id)) do
        local ch = ns.db.characters[key]
        if ch and not ns.Linked.IsKey(key) then
            local left = ns.Cooldowns.Left(ch, id, now)
            local right, color, tip
            if not left then
                right, color, tip = L.CD_NOT_CHECKED, W.GREY, { L.CD_NOT_CHECKED_TIP }
            elseif left == 0 then
                right, color = L.CD_READY, W.GREEN
            else
                right = L.CD_IN:format(ns.Cooldowns.Long(left)) .. "  "
                    .. W.ColorText(W.GREY, ns.Cooldowns.AtText(now + left, now))
                color = W.GOLD
            end
            self:Add({ indent = 1, text = W.ClassName(ch), right = W.ColorText(color, right), tooltip = tip })
        end
    end
    self:Gap()
end
local SKILLUP_VALUE_X = 184 -- fallback: the Shopping list button's left edge (2 + 180 + 4 - 2)
function Pane:ReagentTooltip(c, name, item)
    local lines = { name, L.IN_BAGS:format(item.bags), L.IN_BANK:format(item.bank) }
    if (item.mail or 0) > 0 then lines[#lines + 1] = L.IN_MAIL:format(item.mail) end
    if (item.cod or 0) > 0 then lines[#lines + 1] = L.IN_MAIL_COD:format(item.cod) end
    if item.fetch > 0 then
        lines[#lines + 1] = (item.bank + item.account > 0) and L.BANK_FETCH or L.MAIL_FETCH
    end
    for _, f in ipairs(ns.Mail.From(c, item.itemID)) do
        local text = Details.MailFromText(f.key)
        if text then lines[#lines + 1] = text .. ": " .. f.count end
    end
    if (item.cod or 0) > 0 then lines[#lines + 1] = W.ColorText(W.GREY, L.MAIL_COD_TIP) end
    local vendors = ns.VendorDB.ItemVendors(item.itemID, 5)
    if #vendors > 0 then
        lines[#lines + 1] = " "
        lines[#lines + 1] = W.ColorText(W.GOLD, L.SOLD_BY .. ":")
        for _, row in ipairs(vendors) do
            lines[#lines + 1] = { INDENT .. (row.name or ("NPC " .. row.npcID)), vendorPlace(row) }
        end
    else
        local where = ns.Questie.HasSources(item.itemID) and ns.Questie.WhereToGet(item.itemID)
        if where and #where.vendors > 0 then
            lines[#lines + 1] = " "
            lines[#lines + 1] = W.ColorText(W.GOLD, L.SOLD_BY .. ":")
            for _, e in ipairs(where.vendors) do lines[#lines + 1] = { INDENT .. e.name, placeText(e) } end
        end
    end
    if ns.Prices.Available() then
        lines[#lines + 1] = " "
        for _, p in ipairs(ns.Prices.TooltipLines(item.itemID)) do lines[#lines + 1] = p end
    end
    local others = Reagents.OnOtherCharacters(ns.db, item.itemID, c and c.key)
    if #others > 0 then
        lines[#lines + 1] = " "
        for _, o in ipairs(others) do
            local who = Compat.ClassColor(o.class):WrapTextInColorCode(o.name)
            lines[#lines + 1] = L.CHAR_HAS:format(who, o.total)
        end
    end
    return lines
end

-- Cost section (Auctionator): materials at their cheapest known price, what the result sells
-- for at auction, and the profit. Hidden without Auctionator.
function Pane:AddCost(r, list, times)
    local Prices = ns.Prices
    if not Prices.Available() or #list == 0 then return end
    self:Add({ text = L.COST, font = "GameFontNormal", color = W.GOLD, tooltip = { L.COST, L.COST_TIP } })
    local cost, unpriced = Prices.CraftCost(list, Prices.Get)
    if unpriced == #list then
        self:Add({ indent = 1, text = ns.Prices.NoPriceText(), color = W.GREY })
        self:Gap()
        return
    end
    self:Add({ indent = 1, text = L.COST_TO_CRAFT, right = Prices.Money(cost) })
    if unpriced > 0 then
        self:Add({ indent = 1, text = L.COST_UNPRICED:format(unpriced), color = W.GREY })
    end
    local made = ((r.q1 or 1) + (r.q2 or r.q1 or 1)) / 2 * times
    local value = Prices.Profit(cost, r.o and Prices.Get(r.o).auction, made, Prices.Cut())
    if value then self:Add({ indent = 1, text = L.COST_SELLS_FOR, right = Prices.Money(value) }) end
    local bwSave = ns.Auction.RecipeBlackwaterSaving(list)
    if bwSave then
        self:Add({ indent = 1, text = (L.BW_CHEAPER):format(Prices.Money(bwSave)), color = W.LINK,
            tooltip = { L.BW_CHEAPER_TITLE, L.BW_CHEAPER_TIP }, onClick = function() ns.Auction.Directions() end })
    end
    if r.o and ns.Web.PricesOn() then
        self:Add({ indent = 1, text = L.PRICE_HISTORY, color = W.LINK,
            tooltip = { L.PRICE_HISTORY, L.PRICE_HISTORY_TIP },
            onClick = function() ns.Web.ShowPrices(r.o, (Compat.ItemInfo(r.o))) end })
    end
    self:Gap()
    -- Profit section: selling at auction (after the cut) and to a vendor. None from part of
    -- the materials (it would mislead).
    if unpriced > 0 or not r.o then return end
    local lines = {}
    local function money(profit)
        return (profit >= 0 and W.GREEN or W.RED):WrapTextInColorCode(Prices.Money(profit))
    end
    if value then lines[#lines + 1] = { indent = 1, text = L.PROFIT_AUCTION_SHORT, right = money(value - cost) } end
    local sell = Prices.SellPrice(r.o)
    if sell == 0 then
        lines[#lines + 1] = { indent = 1, text = L.PROFIT_VENDOR_SHORT, right = W.ColorText(W.GREY, L.PROFIT_NO_SALE) }
    elseif sell then
        lines[#lines + 1] = { indent = 1, text = L.PROFIT_VENDOR_SHORT, right = money(math.floor(sell * made + 0.5) - cost) }
    end
    -- Disenchanting it and selling the materials at auction (after the cut).
    local deValue = ns.Disenchant.Shown() and ns.Disenchant.ValueOf(r.o)
    if deValue then
        local de = ns.Disenchant.ForItem(r.o)
        local note = de and ns.Disenchant.SourceText(de) or nil
        lines[#lines + 1] = { indent = 1, text = L.PROFIT_DISENCHANT_SHORT,
            right = money(math.floor(deValue * made + 0.5) - cost),
            tooltip = { L.PROFIT_TIP_DISENCHANT, note } }
    end
    if #lines == 0 then return end
    self:Add({ text = L.COST_PROFIT, font = "GameFontNormal", color = W.GOLD })
    for _, line in ipairs(lines) do self:Add(line) end
    self:Gap()
end

function Pane:RefreshReagents()
    self:Refresh()
end

---------------------------------------------------------------------------
-- Required tools (Anvil, Forge, Blacksmith Hammer...)
---------------------------------------------------------------------------

local SPELL_FOCUS = Enum and Enum.RecipeRequirementType and Enum.RecipeRequirementType.SpellFocus or 0

-- The recipe's requirements now: list of { name, type, met } while its profession is open
-- (yours), else the names last seen (met = nil: unknown), else nil.
local function readTools(pane, id, r)
    local open = pane.charKey == ns.charKey and ns.Scanner.OpenProfession()
    if open and open.professionID == r.s then
        local list = Compat.Call("C_TradeSkillUI.GetRecipeRequirements", id)
        if type(list) == "table" then
            local out = {}
            for _, req in ipairs(list) do
                local name, met = req.name, req.met
                if type(name) == "string" and not Compat.IsSecret(name) then
                    if Compat.IsSecret(met) then met = nil end
                    out[#out + 1] = { name = name, type = req.type, met = met }
                end
            end
            -- Remember the names, so the line also shows with the profession closed.
            local same = r.rq and #r.rq == #out
            for i, req in ipairs(out) do
                if not same or r.rq[i].n ~= req.name then same = false end
            end
            if not same then
                local rq = {}
                for i, req in ipairs(out) do rq[i] = { n = req.name, t = req.type } end
                r.rq = #rq > 0 and rq or nil
            end
            return out
        end
    end
    if not r.rq then return nil end
    local out = {}
    for i, req in ipairs(r.rq) do out[i] = { name = req.n, type = req.t } end
    return out
end

function Pane:RefreshTools()
    local id = self.recipeID
    local r = id and ns.db.recipes[id]
    local reqs = r and readTools(self, id, r)
    self.toolReqs = reqs
    if not reqs or #reqs == 0 then
        self.tools:Hide()
        return
    end
    local parts = {}
    for i, req in ipairs(reqs) do
        local link = "|Htbtool:" .. i .. "|h" .. req.name .. "|h"
        if req.met == false then
            link = W.ColorText(RED_FONT_COLOR or W.RED, link) -- the default window's red
        elseif req.met == nil then
            link = W.ColorText(W.GREY, link)
        end
        parts[#parts + 1] = link
    end
    local text = (PROFESSIONS_REQUIRED_TOOLS or L.REQUIRES):format(table.concat(parts, ", "))
    if self.tools.text:GetText() ~= text then self.tools.text:SetText(text) end
    self.tools:Show()
end

local function toolAt(pane, link)
    local i = tonumber((link or ""):match("^tbtool:(%d+)"))
    return i and pane.toolReqs and pane.toolReqs[i]
end

function Pane:ToolTooltip(frame, link)
    local req = toolAt(self, link)
    if not req then return end
    GameTooltip:SetOwner(frame, "ANCHOR_TOP")
    GameTooltip:AddLine(req.name, 1, 1, 1)
    local station = req.type == SPELL_FOCUS
    GameTooltip:AddLine(station and (PROFESSIONS_REQUIREMENT_TABLE or L.TOOL_STATION)
        or (PROFESSIONS_REQUIREMENT_TOOL or L.TOOL_ITEM), nil, nil, nil, true)
    if req.met == false then GameTooltip:AddLine(L.TOOL_NOT_IN_RANGE, 1, 0.3, 0.3, true) end
    if station and req.met ~= true then GameTooltip:AddLine(L.TOOL_CLICK_WAYPOINT, 0, 1, 0, true) end
    GameTooltip:Show()
end

-- A station you're not at: waypoint to the nearest one QuestieDB knows.
function Pane:ToolClick(link)
    local req = toolAt(self, link)
    if not req or req.met == true or req.type ~= SPELL_FOCUS then return end
    if not ns.Questie.Available() then
        ns.Print(L.RANKUP_NEED_QUESTIE)
        return
    end
    local e = ns.Questie.NearestObject(req.name)
    if e then
        ns.Waypoints.Set(e.areaID, e.x, e.y, req.name)
    else
        ns.Print(L.TOOL_NONE:format(req.name))
    end
end

function Pane:Refresh()
    local id = self.recipeID
    local r = id and ns.db.recipes[id]
    self:Begin()
    self:RefreshTools()
    if not r then
        self.output:Hide()
        self.title:SetText("")
        self.sub:SetText("")
        self.favBtn:Hide()
        self.pinBtn:Hide()
        self:Finish()
        self:RefreshCraft()
        return
    end
    self.output:Show()
    self.output:SetItem(r.o, nil, r.i, self.recipeID)
    local _, _, quality = Compat.ItemInfo(r.o)
    self.title:SetText(r.n)
    local qc = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    if qc then self.title:SetTextColor(qc.r, qc.g, qc.b) else self.title:SetTextColor(W.GOLD:GetRGB()) end
    local prof = ns.Professions.Get(r.s)
    local makes = (r.q1 and r.q2 and r.q2 > r.q1) and L.MAKES_RANGE:format(r.q1, r.q2) or L.MAKES:format(r.q1 or 1)
    self.sub:SetText((prof and (L[prof.name] or prof.name) or "") .. "  -  " .. makes)
    self.favBtn:Show()
    self.favBtn.tex:SetDesaturated(not ns.db.favorites[id])
    self.pinBtn:Show()
    self.pinBtn:SetText(ns.db.pinned[id] and L.UNPIN or L.PIN)

    self:AddEnchantTarget(id)

    -- Who can craft this.
    local who = Recipes.KnownBy(ns.db, id)
    self:Add({ text = L.WHO_CAN_CRAFT, font = "GameFontNormal", color = W.GOLD })
    self:Add({ indent = 1, text = #who > 0 and knownByText(who) or L.NOBODY, color = (#who == 0) and W.GREY or nil })
    -- Nobody knows it: which of your characters with this profession could learn it.
    if #who == 0 then
        local could = Recipes.CouldLearn(ns.db, id)
        if #could > 0 then
            self:Add({ indent = 1, text = L.COULD_LEARN, color = W.GOLD })
            for i, cl in ipairs(could) do
                if i > 4 then break end
                local ch = ns.db.characters[cl.key]
                self:Add({ indent = 2, text = (ch and W.ClassName(ch) or cl.key) .. "  "
                    .. W.ColorText(W.GREY, L.SKILL_RANK:format(cl.rank, cl.max)), right = Details.CouldLearnText(cl) })
            end
        end
    end
    self:Gap()

    self:AddCooldown(id)

    -- Reagents for the viewed character (bags usable; bank and mail shown as fetch-first).
    local c = ns.db.characters[self.charKey] or ns.char
    local times = self:Quantity()
    local list = Reagents.Shortage(ns.db, c, r, times)
    self:Add({ text = L.REAGENTS, font = "GameFontNormal", color = W.GOLD })
    local tree = Reagents.Tree(ns.db, id, 3)
    for i, item in ipairs(list) do
        local name = Compat.ItemInfo(item.itemID) or ("item:" .. item.itemID)
        local enough = item.missing == 0
        local right = L.HAVE_NEED:format(item.bags, item.need)
        right = (enough and W.GREEN or W.RED):WrapTextInColorCode(right)
        right = Details.ElsewhereText(item) .. right
        local node = tree[i]
        local key = "r." .. i
        local hasMakers = node and #node.makers > 0
        local sourced = hasSources(item.itemID)
        self:Add({ indent = 0, itemID = item.itemID, text = name, right = right, large = true,
            font = "GameFontHighlight", color = (not enough) and W.RED or nil,
            toggle = (hasMakers or sourced) and true or nil, expanded = self.expanded[key],
            onToggle = function() self.expanded[key] = not self.expanded[key]; self:Refresh() end,
            tooltip = self:ReagentTooltip(c, name, item) })
        -- Sent by one of your characters: "In the mail from Thornick".
        if not enough and (item.mail or 0) > 0 then
            local from = ns.Mail.From(c, item.itemID)[1]
            local text = from and Details.MailFromText(from.key)
            if text then self:Add({ indent = 1, text = text, color = W.GREY }) end
        end
        if self.expanded[key] then
            -- Made by (crafted) first, then where to get it (vendors, drops, nodes).
            if hasMakers then
                for _, maker in ipairs(node.makers) do self:AddMaker(maker, 1, key) end
            end
            if sourced then self:AddWhereToGet(item.itemID, 1) end
        end
    end
    self:Gap()
    self:AddCost(r, list, times)

    -- Skill-up section. The current colour comes from the game (live when the profession
    -- is open, else the last scan or trusted thresholds). "until N" lines come from the
    -- bundled thresholds and are only added when they're trustworthy for this recipe.
    -- Stacked from the current colour onward; grey is the default after green and isn't
    -- listed (no section once the recipe is grey).
    local current = ns.Scanner.Difficulty(c, r.s, id)
    local viewed = c and c.professions[r.s]
    local rank = viewed and viewed.rank
    -- A recipe not learned yet that needs more skill than the character has: the ranges
    -- start where it can be learned (Superior Stamina needs 300: orange 300 - 320, not from
    -- your 150).
    local startAt = rank
    local need = not (viewed and viewed.recipes and viewed.recipes[id]) and ns.Sources.Required(id)
    if need and rank and need > rank then
        startAt, current = need, nil
    end
    local lines = ns.Sources.SkillUpLines(id, startAt, current, ns.db.badThresholds[id])
    if #lines > 0 then
        -- Laid out like the other sections: colour (and what it means) on the left, the skill
        -- range on the right, starting from the character's rank (or the skill to learn it);
        -- then where grey starts.
        -- Values line up with the left edge of the Shopping list button below.
        local col = SKILLUP_VALUE_X
        if self.shopBtn:GetLeft() and self.content:GetLeft() then
            col = math.floor(self.shopBtn:GetLeft() - self.content:GetLeft() + 0.5)
        end
        -- Every range's "-" sits at one x (dashX), and the rank in the header is centred over it.
        local function width(text)
            self.measure = self.measure or self.content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            self.measure:Hide()
            self.measure:SetText(text)
            return self.measure:GetStringWidth()
        end
        local dashX, prev = col, startAt
        for _, line in ipairs(lines) do
            if prev and line.untilSkill then dashX = math.max(dashX, col + width(prev .. " ")) end
            prev = line.untilSkill
        end
        local headerAt = col
        if rank then
            local label = L.SKILLUP_YOUR_RANK:format(rank)
            local number = tostring(rank)
            headerAt = dashX + width("-") / 2 - (width(label) - width(number) / 2)
        end
        self:Add({ text = L.SKILLUP_LABEL, font = "GameFontNormal", color = W.GOLD, rightAt = math.floor(headerAt + 0.5),
            right = rank and W.ColorText(W.GREY, L.SKILLUP_YOUR_RANK:format(rank)) or nil })
        local from = startAt
        for _, line in ipairs(lines) do
            local name = W.DIFFICULTY[line.colour]:WrapTextInColorCode(L.SKILLUP_COLORS[line.colour + 1])
            local text = name .. "  " .. W.ColorText(W.GREY, L.SKILLUP_CHANCE[line.colour + 1])
            local right
            local at = col
            if line.untilSkill and from then
                right = L.SKILLUP_RANGE:format(from, line.untilSkill)
                at = math.floor(dashX - width(from .. " ") + 0.5)
            elseif line.untilSkill then
                right = L.SKILLUP_UNTIL:format(line.untilSkill)
            else
                right = L.SKILLUP_NOW
            end
            self:Add({ indent = 1, text = text, right = right, rightAt = at })
            from = line.untilSkill
        end
        if from then
            self:Add({ indent = 1, text = W.DIFFICULTY[3]:WrapTextInColorCode(L.SKILLUP_COLORS[4]) .. "  "
                .. W.ColorText(W.GREY, L.SKILLUP_CHANCE[4]), right = L.SKILLUP_FROM:format(from), rightAt = col })
        end
        self:Gap()
    end

    -- Sources (bundled data and vendor windows), also for recipes you know (to buy one for
    -- another character, or find the vendor again).
    do
        self:Add({ text = L.SOURCE, font = "GameFontNormal", color = W.GOLD })
        local required = ns.Sources.Required(id)
        if required then
            self:Add({ indent = 1, text = L.REQUIRES_SKILL:format(prof and (L[prof.name] or prof.name) or "", required) })
        end
        -- What a trainer charges (seen in trainer windows; before reputation discounts).
        local trainCost = ns.Trainers.RecipeCost(id)
        if trainCost then self:Add({ indent = 1, text = L.SOURCE_TRAINING_COST, right = ns.Prices.Money(trainCost) }) end
        -- What buying it needs: Merchant's Favor and reputation (new Forever vendors).
        local buy = ns.Sources.Purchase(id, Compat.Call("UnitFactionGroup", "player"))
        if buy and buy.favor then self:Add({ indent = 1, text = L.SOURCE_COST_FAVOR:format(buy.favor) }) end
        if buy and buy.factionID and buy.standing then
            local name = ns.Sources.FactionName(buy.factionID) or ("#" .. buy.factionID)
            local standing = _G["FACTION_STANDING_LABEL" .. buy.standing] or tostring(buy.standing)
            self:Add({ indent = 1, text = L.SOURCE_REPUTATION:format(standing, name) })
        end
        -- Nearest trainers/vendors that teach it (Questie locations); click for a waypoint.
        local near = ns.Questie.RecipeSources(id)
        if near then
            self:Add({ indent = 1, text = L.LEARN_FROM, color = W.GOLD })
            for _, e in ipairs(near.list) do
                -- Only what isn't confirmed is marked: a trainer nobody has seen teaching it
                -- (the classic list only) is "unconfirmed"; confirmed ones carry no label.
                local kind = e.kind == "trainer" and (e.seen and L.KIND_TRAINER or L.KIND_TRAINER_UNCONFIRMED) or L.KIND_VENDOR
                if e.missing then
                    kind = L.KIND_VENDOR_NOT_IN_STOCK
                elseif e.unconfirmed then
                    kind = L.KIND_VENDOR_UNCONFIRMED
                elseif e.limited then
                    kind = L.KIND_VENDOR_LIMITED
                end
                local tip = { e.name }
                if e.sub then tip[#tip + 1] = e.sub end
                -- Limited supply: the restocks you've seen at this vendor.
                local item = e.kind == "vendor" and e.limited and ns.Merchants.RecipeItemOf(id)
                for _, line in ipairs(item and ns.Merchants.RestockLines(e.id, item) or {}) do tip[#tip + 1] = line end
                tip[#tip + 1] = L.WAYPOINT_TARGET_CLICK
                self:Add({ indent = 2, text = e.name .. "  " .. W.ColorText(W.GREY, "(" .. kind .. ")"),
                    right = placeText(e),
                    onClick = function() ns.Waypoints.Set(e.areaID, e.x, e.y, e.name) end,
                    target = e.name,
                    tooltip = tip })
            end
        end
        -- Dropped by: the most likely droppers, with zone and drop chance; click for a waypoint.
        local drops = ns.Sources.Drops(id)
        if #drops > 0 then
            self:Add({ indent = 1, text = L.DROPPED_BY, color = W.GOLD })
            for _, d in ipairs(drops) do
                local e = ns.Questie.NpcNearest(d.npcID)
                local name = d.name or (e and e.name) or ("NPC " .. d.npcID)
                local chance = d.chance > 0 and ((d.chance >= 1 and "%.0f%%" or "%.2g%%"):format(d.chance)) or ""
                if d.loots > 0 then chance = chance .. " " .. W.ColorText(W.GREY, L.DROP_SAMPLE:format(d.drops, d.loots)) end
                if not d.confirmed then chance = chance .. " " .. W.ColorText(W.GREY, L.DROP_UNCONFIRMED) end
                local zone = e and placeText(e) or (d.areaID and ns.Questie.ZoneName(d.areaID)) or ""
                if e and e.minLevel then
                    local lv = (e.maxLevel and e.maxLevel ~= e.minLevel) and L.LEVEL_RANGE:format(e.minLevel, e.maxLevel)
                        or L.LEVEL_ONE:format(e.minLevel)
                    name = name .. "  " .. W.ColorText(W.GREY, lv)
                end
                self:Add({ indent = 2, text = name .. "  " .. W.ColorText(W.GOLD, chance), right = zone,
                    onClick = e and function() ns.Waypoints.Set(e.areaID, e.x, e.y, d.name or e.name) end or nil,
                    target = e and (d.name or e.name) or nil,
                    tooltip = e and { d.name or e.name, d.loots > 0 and L.DROP_SAMPLE_TIP:format(d.drops, d.loots) or nil,
                        L.WAYPOINT_TARGET_CLICK } or nil })
            end
        end
        local sources, borrowed, checked = ns.Sources.Get(id, {
            quest = function(q)
                -- The game only knows a quest's name once it's loaded; then Questie, then the data.
                return Compat.Call("C_QuestLog.GetTitleForQuestID", q) or ns.Questie.QuestName(q)
                    or (ns.RecipeQuestNames and ns.RecipeQuestNames[q])
            end,
            item = function(i) return (Compat.ItemInfo(i)) end,
        }, { noVendors = near ~= nil })
        if sources then
            for _, s in ipairs(sources) do
                -- A quest: click for a waypoint to its nearest quest giver (QuestieDB).
                local q = s.quest and ns.Questie.QuestInfo(s.quest, Compat.Call("UnitFactionGroup", "player"))
                local giver = q and q.givers[1]
                if giver then
                    self:Add({ indent = 1, text = s.text, right = placeText(giver),
                        onClick = function() ns.Waypoints.Set(giver.areaID, giver.x, giver.y, giver.name) end,
                        target = giver.name,
                        tooltip = { s.text, L.QUEST_GIVER:format(giver.name), L.WAYPOINT_TARGET_CLICK } })
                else
                    self:Add({ indent = 1, text = s.text, right = s.right, color = s.grey and W.GREY or nil })
                end
            end
            if borrowed then
                self:Add({ indent = 1, text = checked and L.SOURCE_PARTLY_CHECKED or L.SOURCE_UNCONFIRMED,
                    color = W.GREY })
            end
        elseif #drops == 0 and not near then
            self:Add({ indent = 1, text = L.SOURCE_UNKNOWN, color = W.GREY })
        end
        -- Purchase price (own section): vendor price (when a vendor sells it for gold) next to
        -- the auction house price (Auctionator, items that aren't soulbound); the cheaper one
        -- is marked.
        local vendorPrice, vendorNote = self:RecipeVendorPrice(id, buy)
        local priceHeader = false
        local function header()
            if priceHeader then return end
            priceHeader = true
            self:Gap()
            self:Add({ text = L.PURCHASE_PRICE, font = "GameFontNormal", color = W.GOLD })
        end
        for _, itemID in ipairs(ns.Sources.RecipeItems(id)) do
            local tradeable = ns.Sources.Tradeable(itemID)
            local p = tradeable and ns.Prices.Available() and ns.Prices.Get(itemID) or {}
            local vendor = vendorPrice and vendorPrice(itemID)
            if vendor or tradeable then
                header()
                local cheaper = vendor and p.auction and ((p.auction < vendor) and "auction" or "vendor")
                local mark = " " .. W.ColorText(W.GREEN, L.PRICE_CHEAPER)
                if vendor then
                    self:Add({ indent = 1, itemID = itemID, text = L.SOURCE_VENDOR_PRICE,
                        right = ns.Prices.Money(vendor) .. (vendorNote and (" " .. W.ColorText(W.GREY, vendorNote)) or "")
                            .. (cheaper == "vendor" and mark or "") })
                end
                if tradeable then
                    local right
                    if not ns.Prices.Available() then
                        right = W.ColorText(W.GREY, L.SOURCE_AH_NO_AUCTIONATOR)
                    elseif p.auction then
                        right = ns.Prices.Money(p.auction) .. " " .. W.ColorText(W.GREY, ns.Prices.AgeNote(p))
                            .. (cheaper == "auction" and mark or "")
                    else
                        right = W.ColorText(W.GREY, L.SOURCE_AH_NO_PRICE)
                    end
                    self:Add({ indent = 1, itemID = not vendor and itemID or nil, text = L.SOURCE_AUCTION_HOUSE, right = right })
                end
            end
        end
    end
    self:Finish()
    self:RefreshCraft()
end

-- The vendor price of a recipe's item, for recipes a vendor sells for gold: a function
-- itemID -> copper, and a note about it. Best first: what you saw in a vendor window (with your
-- reputation discount), Auctionator's vendor price, the game's item data (before discounts).
-- Recipes bought with Merchant's Favor or other tokens have no gold price.
function Pane:RecipeVendorPrice(recipeID, purchase)
    if purchase and purchase.favor then return nil end
    local raw = ns.Sources.Raw(recipeID)
    if raw and raw.ct then return nil end
    local conf, unconf = ns.Sources.Vendors(recipeID)
    if #conf + #unconf == 0 then return nil end
    local seen = ns.Merchants and ns.Merchants.Price(recipeID)
    if seen then return function() return seen end, nil end -- the real price: no note
    return function(itemID)
        local auctionatorVendor = ns.Prices.Available() and ns.Prices.VendorPrice and ns.Prices.VendorPrice(itemID)
        return auctionatorVendor or (ns.RecipeItemPrice and ns.RecipeItemPrice[itemID])
    end, L.PRICE_BEFORE_DISCOUNT
end

function Pane:RefreshCraft()
    local id = self.recipeID
    if not id then
        self.craft:Disable()
        self.craftAll:Disable()
        self.status:SetText("")
        return
    end
    local state, max, reason = ns.Crafting.State(id)
    local ok = state == "ok"
    local closed = state == "closed"
    local r = ns.db.recipes[id]
    local prof = r and ns.Professions.Get(r.s)
    local batch = ns.Crafting.Batch()
    local waiting = batch and batch.waiting and batch.recipeID == id
    if waiting then
        self.craft:SetText(L.ENCHANT_NEXT:format(batch.left))
    else
        self.craft:SetText(closed and prof and L.OPEN_PROFESSION:format(L[prof.name] or prof.name) or L.CRAFT)
    end
    self.craft:SetWidth(math.max(80, self.craft:GetFontString():GetStringWidth() + 26))
    self:LayoutButtons()
    self.craft:SetEnabled(ok or waiting or (closed and not InCombatLockdown()))
    self.craftAll:SetEnabled(ok and max > 0)
    self.defaultBtn:SetEnabled(ns.Crafting.CanOpenInDefault(id))
    self.qty:SetEnabled(state ~= "notlearned" and state ~= "other")
    if ok then
        self.status:SetText(W.ColorText(W.GREEN, L.CRAFT_ALL .. ": " .. max))
    else
        self.status:SetText(reason or "")
        self.status:SetTextColor(1, 0.82, 0)
    end
end
