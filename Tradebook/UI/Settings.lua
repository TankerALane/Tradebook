-- UI/Settings.lua
-- Settings panel in the game's Settings window (Options > AddOns > Tradebook).

local _, ns = ...
local L, W = ns.L, ns.W

local Settings_ = {}
ns.Settings = Settings_

local category

local function slider(parent, label, min, max, step, get, set, fmt)
    local s = CreateFrame("Slider", nil, parent, "MinimalSliderTemplate")
    s:SetSize(220, 18)
    s:SetMinMaxValues(min, max)
    s:SetValueStep(step)
    s:SetObeyStepOnDrag(true)
    s.label = W.Text(parent, "GameFontHighlight")
    s.label:SetPoint("BOTTOMLEFT", s, "TOPLEFT", 0, 4)
    s.value = W.Text(parent, "GameFontHighlightSmall")
    s.value:SetPoint("LEFT", s, "RIGHT", 10, 0)
    local function update(v)
        s.label:SetText(label)
        s.value:SetText(string.format(fmt or "%s", v))
    end
    s:SetScript("OnValueChanged", function(_, v)
        v = math.floor(v / step + 0.5) * step
        set(v)
        update(v)
    end)
    s.Refresh = function() s:SetValue(get()); update(get()) end
    return s
end

local function build()
    local panel = CreateFrame("Frame")
    panel:Hide()

    local title = W.Text(panel, "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(L.ADDON_TITLE)

    local replace = W.Check(panel, L.OPT_REPLACE, function(v) ns.db.settings.replaceDefault = v end)
    replace:SetPoint("TOPLEFT", title, "BOTTOMLEFT", -4, -16)

    local minimap = W.Check(panel, L.OPT_MINIMAP, function(v) ns.Minimap.SetShown(v) end)
    minimap:SetPoint("TOPLEFT", replace, "BOTTOMLEFT", 0, -6)

    -- Gathering tabs: shown or hidden in the tab layout (the current character's, Core/TabLayout.lua).
    local function gatheringIDs()
        local ids = {}
        for _, p in ipairs(ns.Professions.list) do if p.gathering then ids[#ids + 1] = p.id end end
        return ids
    end
    local function tabLayout() return ns.TabLayout.Get(ns.db.settings, ns.charKey) end
    local gathering = W.Check(panel, L.OPT_GATHERING, function(v)
        for _, id in ipairs(gatheringIDs()) do ns.TabLayout.SetHidden(tabLayout(), id, not v) end
        if ns.UI.LayoutTabs then ns.UI.LayoutTabs() end
    end)
    W.Tooltip(gathering, { L.OPT_GATHERING, L.OPT_TABS_TIP })
    gathering:SetPoint("TOPLEFT", minimap, "BOTTOMLEFT", 0, -6)

    local overview = W.Check(panel, L.OPT_OVERVIEW, function(v) ns.db.settings.openOverview = v end)
    W.Tooltip(overview, { L.OPT_OVERVIEW, L.OPT_OVERVIEW_TIP })
    overview:SetPoint("TOPLEFT", gathering, "BOTTOMLEFT", 0, -6)

    local keyOverview = W.Check(panel, L.OPT_KEY_OVERVIEW, function(v) ns.db.settings.keyOverview = v end)
    W.Tooltip(keyOverview, { L.OPT_KEY_OVERVIEW, L.OPT_KEY_OVERVIEW_TIP })
    keyOverview:SetPoint("TOPLEFT", overview, "BOTTOMLEFT", 0, -6)

    local crossFaction = W.Check(panel, L.OPT_CROSS_FACTION, function(v)
        ns.db.settings.crossFaction = v
        ns.Recipes.Invalidate()
        if ns.UI.LayoutTabs then ns.UI.LayoutTabs() end
        ns.UI.Refresh()
    end)
    crossFaction:SetPoint("TOPLEFT", keyOverview, "BOTTOMLEFT", 0, -6)
    W.Tooltip(crossFaction, { L.OPT_CROSS_FACTION, L.OPT_CROSS_FACTION_TIP })

    local netShare = W.Check(panel, L.OPT_NETSHARE, function(v) ns.Net.SetEnabled(v) end)
    netShare:SetPoint("TOPLEFT", crossFaction, "BOTTOMLEFT", 0, -6)
    W.Tooltip(netShare, { L.OPT_NETSHARE, L.OPT_NETSHARE_TIP })

    local altLookup = W.Check(panel, L.OPT_ALT_LOOKUP, function(v) ns.db.settings.altLookup = v end)
    altLookup:SetPoint("TOPLEFT", netShare, "BOTTOMLEFT", 0, -6)
    W.Tooltip(altLookup, { L.OPT_ALT_LOOKUP, L.OPT_ALT_LOOKUP_TIP })

    local cdRemind = W.Check(panel, L.OPT_CD_REMIND, function(v) ns.db.settings.cdRemind = v end)
    cdRemind:SetPoint("TOPLEFT", altLookup, "BOTTOMLEFT", 0, -6)
    W.Tooltip(cdRemind, { L.OPT_CD_REMIND, L.OPT_CD_REMIND_TIP })

    -- Disenchant information: one switch for all of it, the tooltip options under it.
    local deTooltip, deCompact
    local function deSubOptions()
        local on = ns.db.settings.deShow ~= false
        for _, c in ipairs({ deTooltip, deCompact }) do
            c:SetEnabled(on)
            if c.text then c.text:SetFontObject(on and "GameFontHighlight" or "GameFontDisable") end
        end
    end
    local deShow = W.Check(panel, L.OPT_DE_SHOW, function(v)
        ns.db.settings.deShow = v
        deSubOptions()
        ns.UI.Refresh()
    end)
    deShow:SetPoint("TOPLEFT", cdRemind, "BOTTOMLEFT", 0, -6)
    W.Tooltip(deShow, { L.OPT_DE_SHOW, L.OPT_DE_SHOW_TIP })
    deTooltip = W.Check(panel, L.OPT_DE_TOOLTIP, function(v) ns.db.settings.deTooltip = v end)
    deTooltip:SetPoint("TOPLEFT", deShow, "BOTTOMLEFT", 20, -6)
    deCompact = W.Check(panel, L.OPT_DE_COMPACT, function(v) ns.db.settings.deCompact = v end)
    deCompact:SetPoint("TOPLEFT", deTooltip, "BOTTOMLEFT", 0, -6)

    local scale = slider(panel, L.OPT_SCALE, 0.6, 1.4, 0.05,
        function() return ns.db.settings.scale or 1 end,
        function(v) ns.db.settings.scale = v; ns.UI.ApplyScale() end, "%.2f")
    scale:SetPoint("TOPLEFT", deCompact, "BOTTOMLEFT", -14, -36)

    local stale = slider(panel, L.OPT_STALE, 7, 180, 1,
        function() return ns.db.settings.staleDays or 30 end,
        function(v) ns.db.settings.staleDays = v end, "%d")
    stale:SetPoint("TOPLEFT", scale, "BOTTOMLEFT", 0, -40)

    local del = W.Button(panel, L.OPT_DELETE, 200, 24)
    del:SetPoint("TOPLEFT", stale, "BOTTOMLEFT", -2, -30)
    del:SetScript("OnClick", function()
        HideUIPanel(SettingsPanel)
        ns.UI.ShowCharacters()
    end)

    local credits = W.Text(panel, "GameFontDisableSmall")
    credits:SetPoint("BOTTOMLEFT", 16, 16)
    credits:SetPoint("RIGHT", -16, 0)
    credits:SetText(L.OPT_CREDITS)

    panel:SetScript("OnShow", function()
        replace:SetChecked(ns.db.settings.replaceDefault)
        minimap:SetChecked(not ns.db.settings.minimap.hide)
        local anyShown = false
        for _, id in ipairs(gatheringIDs()) do
            if not tabLayout().hidden[id] then anyShown = true end
        end
        gathering:SetChecked(anyShown)
        crossFaction:SetChecked(ns.db.settings.crossFaction == true)
        overview:SetChecked(ns.db.settings.openOverview ~= false)
        keyOverview:SetChecked(ns.db.settings.keyOverview ~= false)
        netShare:SetChecked(ns.db.settings.netShare ~= false)
        altLookup:SetChecked(ns.db.settings.altLookup ~= false)
        cdRemind:SetChecked(ns.db.settings.cdRemind ~= false)
        deShow:SetChecked(ns.db.settings.deShow ~= false)
        deTooltip:SetChecked(ns.db.settings.deTooltip ~= false)
        deCompact:SetChecked(ns.db.settings.deCompact ~= false)
        deSubOptions()
        scale.Refresh()
        stale.Refresh()
    end)
    return panel
end

-- The Prices page (Tradebook 2.0): auction prices on or off, and the options under it.
local function buildPrices()
    local panel = CreateFrame("Frame")
    panel:Hide()
    local s = function() return ns.db.settings end

    local title = W.Text(panel, "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(L.OPT_PRICES_TITLE)

    local subs = {}
    local hours
    local function subOptions()
        local on = s().prices == true
        for _, c in ipairs(subs) do
            local usable = on or c.key == "priceTooltipVendor" -- works without auction prices
            c:SetEnabled(usable)
            if c.text then c.text:SetFontObject(usable and "GameFontHighlight" or "GameFontDisable") end
        end
        hours:SetEnabled(on and s().autoScan == true)
    end
    local prices = W.Check(panel, L.OPT_PRICES, function(v)
        ns.Auction.SetEnabled(v)
        subOptions()
        ns.UI.Refresh()
    end)
    prices:SetPoint("TOPLEFT", title, "BOTTOMLEFT", -4, -16)
    W.Tooltip(prices, { L.OPT_PRICES, L.OPT_PRICES_TIP })

    -- { setting, label, tip, refresh the window }
    local list = {
        { "priceTooltipVendor", L.OPT_PRICE_VENDOR, L.OPT_PRICE_VENDOR_TIP },
        { "priceTooltip", L.OPT_PRICE_TOOLTIP, L.OPT_PRICE_TOOLTIP_TIP },
        { "priceTooltipOthers", L.OPT_PRICE_OTHERS, L.OPT_PRICE_OTHERS_TIP },
        { "autoScan", L.OPT_AUTOSCAN, L.OPT_AUTOSCAN_TIP },
        { "priceShareSend", L.OPT_PRICE_SEND, L.OPT_PRICE_SEND_TIP },
        { "priceShareReceive", L.OPT_PRICE_RECEIVE, L.OPT_PRICE_RECEIVE_TIP, true },
        { "webAltRight", L.OPT_WEB_ALT, L.OPT_WEB_ALT_TIP },
    }
    local last, autoScan = prices, nil
    for i, o in ipairs(list) do
        local c = W.Check(panel, o[2], function(v)
            s()[o[1]] = v
            subOptions()
            if o[4] then ns.UI.Refresh() end
        end)
        c:SetPoint("TOPLEFT", last, "BOTTOMLEFT", i == 1 and 20 or 0, -6)
        W.Tooltip(c, { o[2], o[3] })
        c.key = o[1]
        subs[#subs + 1] = c
        last = c
        if o[1] == "autoScan" then
            autoScan = c
            hours = slider(panel, L.OPT_AUTOSCAN_HOURS, 1, 24, 1,
                function() return s().autoScanHours or 6 end,
                function(v) s().autoScanHours = v end, "%d")
            hours:SetPoint("TOPLEFT", c, "BOTTOMLEFT", 30, -22)
            last = CreateFrame("Frame", nil, panel)
            last:SetSize(1, 24)
            last:SetPoint("TOPLEFT", c, "BOTTOMLEFT", 0, -30)
        end
    end
    assert(autoScan)

    local help = W.Text(panel, "GameFontHighlightSmall")
    help:SetPoint("TOPLEFT", last, "BOTTOMLEFT", -16, -20)
    help:SetPoint("RIGHT", -16, 0)
    help:SetJustifyH("LEFT")
    help:SetText(L.OPT_PRICES_HELP)

    -- Defaults: on unless set to false, except autoScan (off unless true).
    panel:SetScript("OnShow", function()
        prices:SetChecked(s().prices == true)
        for _, c in ipairs(subs) do
            if c.key == "autoScan" then c:SetChecked(s().autoScan == true) else c:SetChecked(s()[c.key] ~= false) end
        end
        hours.Refresh()
        subOptions()
    end)
    return panel
end

function Settings_.Start()
    if not (Settings and Settings.RegisterCanvasLayoutCategory) then return end
    local panel = build()
    category = Settings.RegisterCanvasLayoutCategory(panel, L.ADDON_TITLE)
    Settings.RegisterAddOnCategory(category)
    if Settings.RegisterCanvasLayoutSubcategory then
        Settings.RegisterCanvasLayoutSubcategory(category, buildPrices(), L.OPT_PRICES_TITLE)
    end
end

function Settings_.Open()
    if category and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(category:GetID())
    end
end
