-- Core/Takeover.lua
-- Replaces the default Professions window with Tradebook without tainting it.
--
-- Phase 0: every way of opening professions shows ProfessionsFrame, and hiding that
-- frame closes the trade-skill session (its OnHide calls CloseTradeSkill). So while
-- Tradebook is up, the default frame stays OPEN but invisible: alpha 0 and moved
-- off-screen so it can't catch clicks. Its scale is never touched (the panel manager
-- scales it to fit, and Blizzard sizes some buttons from text width). Closing Tradebook
-- closes the default frame, which ends the session normally. No Blizzard function is
-- replaced; only EventRegistry callbacks, HookScript/hooksecurefunc and our own button.
--
-- In combat the default frame is protected (it holds secure buttons): addons can't move it.
-- Invisible but not moved it would sit on screen catching clicks meant for what's under it
-- (bags...), so in combat it is never hidden: it shows as usual and Tradebook takes over
-- when combat ends.

local _, ns = ...
local L = ns.L

local Takeover = {}
ns.Takeover = Takeover

local owner = {}
local state = {
    hidden = false,      -- default frame currently hidden behind Tradebook
    useDefault = false,  -- user chose the default UI until the default frame closes
    closingFromUs = false,
    points = nil,        -- the panel manager's anchors, restored when shown again
    clamped = nil,
    moving = false,
    clampLater = nil,    -- SetClampedToScreen value to put back once combat ends
    defaultLater = false, -- "Default UI" clicked in combat: switch when it ends
    told = false,        -- said once why the default window shows in combat
}

local function frame()
    return _G.ProfessionsFrame
end

-- Can the default frame be moved now? Not in combat, while the game protects it.
local function canMove(f)
    return not (InCombatLockdown() and f:IsProtected())
end

function Takeover.IsDefaultShown()
    local f = frame()
    return f ~= nil and f:IsShown()
end

function Takeover.IsHiding()
    return state.hidden
end

local OFFSCREEN_X = -5000
local onCombatEnded -- defined below Takeover.OnTradebookHidden, registered in Start

local function capturePoints(f)
    local points = {}
    for i = 1, f:GetNumPoints() do points[i] = { f:GetPoint(i) } end
    -- Ignore our own off-screen anchor (the panel manager may not have moved the frame).
    if #points > 0 and points[1][4] ~= OFFSCREEN_X then state.points = points end
end

local function moveOffscreen(f)
    state.moving = true
    f:ClearAllPoints()
    f:SetPoint("TOPRIGHT", UIParent, "TOPLEFT", OFFSCREEN_X, 0)
    state.moving = false
end

-- The panel manager gives the (invisible) default frame the left slot and pushes another
-- panel, like the Character window, to the center slot beside it. While the default frame is
-- hidden, move that center panel back to where a left panel goes (only its x offset; out of
-- combat, never a protected frame). `shifted` keeps the anchor the panel manager gave it, to
-- put back when the default frame shows again. The left position comes from the default
-- frame's own anchor: x = (LEFT_OFFSET + its xoffset) / its scale.
local shifted = {}

-- A panel's layout attribute (read only): set on the frame once the panel manager has used
-- it, else in UIPanelWindows.
local function panelAttribute(f, key, default)
    local value = f:GetAttribute("UIPanelLayout-" .. key)
    if value == nil then
        local windows = _G.UIPanelWindows
        local entry = type(windows) == "table" and f:GetName() and windows[f:GetName()]
        value = type(entry) == "table" and entry[key] or nil
    end
    return tonumber(value) or default
end

local function shiftCenterPanel()
    local f = frame()
    local getPanel = _G.GetUIPanel
    if not (state.hidden and f and state.points and type(getPanel) == "function") or InCombatLockdown() then return end
    if getPanel("left") ~= f then return end
    local center = getPanel("center")
    if not center or center == f or center:IsProtected() or center:GetNumPoints() ~= 1 then return end
    local p = state.points[1]
    if p[1] ~= "TOPLEFT" or p[3] ~= "TOPLEFT" then return end
    local leftOffset = p[4] * f:GetScale() - panelAttribute(f, "xoffset", 35)
    local point, rel, relPoint, x, y = center:GetPoint(1)
    if point ~= "TOPLEFT" or relPoint ~= "TOPLEFT" then return end
    local newX = (leftOffset + panelAttribute(center, "xoffset", 0)) / center:GetScale()
    if math.abs(x - newX) < 0.5 then return end
    if not shifted[center] or shifted[center].newX ~= x then
        shifted[center] = { point, rel, relPoint, x, y } -- the panel manager's anchor
    end
    shifted[center].newX = newX
    center:ClearAllPoints()
    center:SetPoint(point, rel, relPoint, newX, y)
end

-- Put shifted panels back where the panel manager had them (default frame showing again).
local function unshiftPanels()
    if InCombatLockdown() then return end
    local getPanel = _G.GetUIPanel
    for panel, p in pairs(shifted) do
        local _, _, _, x = panel:GetPoint(1)
        -- Only while it is still the center panel: once the default frame closes, the panel
        -- manager moves it to the left slot itself.
        if panel:IsShown() and x and math.abs(x - p.newX) < 0.5
            and type(getPanel) == "function" and getPanel("center") == panel then
            panel:ClearAllPoints()
            panel:SetPoint(p[1], p[2], p[3], p[4], p[5])
        end
    end
    shifted = {}
end

-- Returns true once hidden; false when it can't be (in combat: see the top of the file).
local function hideDefault()
    local f = frame()
    if not f or not canMove(f) then return false end
    if not state.hidden then
        capturePoints(f)
        state.clamped = f:IsClampedToScreen()
    end
    f:SetClampedToScreen(false)
    f:SetAlpha(0)
    moveOffscreen(f)
    state.hidden = true
    shiftCenterPanel()
    return true
end

local function restoreDefault()
    local f = frame()
    if not f or not state.hidden then return end
    state.hidden = false
    f:SetAlpha(1)
    if not canMove(f) then
        -- It was closed (or revealed) in combat. The panel manager anchors it itself when it
        -- shows again; only the clamping waits for the end of combat.
        state.clampLater = state.clamped
        state.points, state.clamped = nil, nil
        return
    end
    if state.points then
        f:ClearAllPoints()
        for _, p in ipairs(state.points) do f:SetPoint(unpack(p)) end
    end
    if state.clamped ~= nil then f:SetClampedToScreen(state.clamped) end
    state.points, state.clamped = nil, nil
    unshiftPanels()
end

-- The panel manager re-anchors panels when others open or close; keep ours hidden.
local function onPanelsMoved()
    local f = frame()
    if state.hidden and f and f:IsShown() and not state.moving then
        if not canMove(f) then
            local _, _, _, x = f:GetPoint(1)
            if x == OFFSCREEN_X then return end -- still out of the way
            -- Back on screen and stuck there until combat ends: show it, not Tradebook.
            restoreDefault()
            if ns.UI then ns.UI.Hide(true) end
            Takeover.UpdateSwitchButton()
            return
        end
        capturePoints(f)
        moveOffscreen(f)
        shiftCenterPanel()
    end
end

-- Someone else's recipe list (a profession link clicked in chat, or a guild member's).
function Takeover.IsForeignView()
    return ns.Linked.IsOpen()
end

local function shouldTakeOver()
    return ns.db and ns.db.settings.replaceDefault and not state.useDefault
end

-- "Tradebook" button on the default frame, to switch back. It is our own top-level
-- button (parented to UIParent, drawn above the default frame's title art) anchored to
-- the frame, shown only while the default frame is visible to the player.
local switchButton

local function updateSwitchButton()
    local f = frame()
    if not switchButton then return end
    switchButton:SetShown(f ~= nil and f:IsShown() and not state.hidden)
end

Takeover.UpdateSwitchButton = updateSwitchButton

local function ensureSwitchButton(f)
    if not f or switchButton then return end
    switchButton = CreateFrame("Button", nil, UIParent, "UIPanelButtonTemplate")
    switchButton:SetText(L.OPEN_TRADEBOOK)
    switchButton:SetSize(96, 20)
    switchButton:SetPoint("TOPRIGHT", f, "TOPRIGHT", -30, -1)
    switchButton:SetFrameStrata("HIGH")
    switchButton:SetToplevel(true)
    switchButton:Hide()
    switchButton:SetScript("OnClick", function() Takeover.UseTradebook() end)
    switchButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText(L.OPEN_TRADEBOOK_TIP)
        GameTooltip:Show()
    end)
    switchButton:SetScript("OnLeave", GameTooltip_Hide)
end

local hookedHide = false
local function onDefaultShow()
    local f = frame()
    if not f then return end
    ensureSwitchButton(f)
    if not hookedHide then
        hookedHide = true
        f:HookScript("OnHide", function()
            restoreDefault()
            state.useDefault = false
            updateSwitchButton()
            if not state.closingFromUs and ns.UI and ns.UI.OnDefaultClosed then ns.UI.OnDefaultClosed() end
        end)
    end
    if shouldTakeOver() and not hideDefault() then
        if not state.told then
            state.told = true
            ns.Print(L.TAKEOVER_COMBAT)
        end
    elseif shouldTakeOver() then
        if Takeover.IsForeignView() then
            Takeover.OnTradeSkillShow() -- shows the linked list once it's read
            -- If it can't be read (not a profession Tradebook knows...), don't leave the
            -- player with nothing: show the default window after all.
            C_Timer.After(2, function()
                if Takeover.IsForeignView() and state.hidden and not (ns.UI and ns.UI.IsShown()) then
                    Takeover.UseDefault()
                end
            end)
        elseif ns.UI then
            ns.UI.Show()
        end
    end
    updateSwitchButton()
end

function Takeover.Start()
    if EventRegistry and EventRegistry.RegisterCallback then
        EventRegistry:RegisterCallback("ProfessionsFrame.Show", onDefaultShow, owner)
    end
    if type(UpdateUIPanelPositions) == "function" then
        hooksecurefunc("UpdateUIPanelPositions", onPanelsMoved)
    end
    ns.On("PLAYER_REGEN_ENABLED", onCombatEnded)
    -- The K key and the profession micro button (ToggleProfessionsBook): when that opens
    -- Tradebook, on the Professions tab like the game's Professions book (even with a profession
    -- window open), or on your last tab with "K opens on Professions" off (UI.KeyPressed).
    if type(_G.ToggleProfessionsBook) == "function" then
        hooksecurefunc("ToggleProfessionsBook", function()
            if ns.UI and ns.UI.IsShown() and not Takeover.IsForeignView() then ns.UI.KeyPressed() end
        end)
    end
    -- A profession link clicked while Tradebook has the default frame hidden: the frame is
    -- already open (no Show event), so switch to it here; back on your own list, offer
    -- the Tradebook button again.
    ns.On("TRADE_SKILL_SHOW", function() C_Timer.After(0, Takeover.OnTradeSkillShow) end)
    ns.On("TRADE_SKILL_DATA_SOURCE_CHANGED", function() C_Timer.After(0, Takeover.OnTradeSkillShow) end)
    ns.On("TRADE_SKILL_LIST_UPDATE", function()
        if Takeover.IsForeignView() and not (ns.Linked.char and ns.UI and ns.UI.IsShown()) then
            ns.Throttle("linked", 0.3, Takeover.OnTradeSkillShow)
        end
    end)
end

-- Another player's list: read it and show it in Tradebook (on its tab, as that player).
-- The list can take a moment to arrive; TRADE_SKILL_LIST_UPDATE tries again.
function Takeover.OnTradeSkillShow()
    if not Takeover.IsForeignView() then return end
    local f = frame()
    if not (f and f:IsShown()) or not shouldTakeOver() then
        ns.Debug("linked: not taking over", "frame=" .. tostring(f and f:IsShown()),
            "takeOver=" .. tostring(shouldTakeOver()))
        return
    end
    local c, skill = ns.Linked.Read()
    if not c then return end
    if not state.hidden and not hideDefault() then return end -- in combat: after it ends
    updateSwitchButton()
    if ns.UI then ns.UI.ShowLinked(c, skill) end
end

function Takeover.DebugState()
    local f = frame()
    return string.format("defaultShown=%s hidden=%s useDefault=%s switchButton=%s",
        tostring(f and f:IsShown()), tostring(state.hidden), tostring(state.useDefault),
        tostring(switchButton and switchButton:IsVisible()))
end

-- Tradebook is closing: close the hidden default frame too (ends the trade skill properly).
-- In combat HideUIPanel does nothing, so the hidden default frame stays hidden
-- (off-screen) and is closed when combat ends.
-- Close the hidden default frame, making sure it really closes:
--   1. HideUIPanel (normal path; does nothing in combat)
--   2. end the trade-skill session (Blizzard's frame closes itself on TRADE_SKILL_CLOSE)
--   3. out of combat only, hide the frame directly
local function closeDefault(f)
    state.closingFromUs = true
    HideUIPanel(f)
    local step = 1
    if f:IsShown() then
        ns.Compat.Call("C_TradeSkillUI.CloseTradeSkill")
        step = 2
    end
    if f:IsShown() and not InCombatLockdown() then
        f:Hide()
        step = 3
    end
    state.closingFromUs = false
    ns.Debug("closed default frame at step", step, "still shown:", tostring(f:IsShown()))
    return not f:IsShown()
end

function Takeover.OnTradebookHidden()
    local f = frame()
    state.defaultLater = false
    if state.hidden and f and f:IsShown() then
        if InCombatLockdown() then
            -- End the profession now; the (off-screen) frame is closed after combat.
            ns.Compat.Call("C_TradeSkillUI.CloseTradeSkill")
            if f:IsShown() then
                state.closeAfterCombat = true
                return
            end
        elseif not closeDefault(f) then
            return
        end
    end
    restoreDefault()
end

function onCombatEnded()
    local f = frame()
    if state.clampLater ~= nil and f then
        f:SetClampedToScreen(state.clampLater)
        state.clampLater = nil
    end
    if state.closeAfterCombat then
        state.closeAfterCombat = false
        if not (ns.UI and ns.UI.IsShown()) then Takeover.OnTradebookHidden() end
    elseif state.defaultLater then
        Takeover.UseDefault()
    elseif f and f:IsShown() and not state.hidden and shouldTakeOver() then
        onDefaultShow() -- opened in combat: take over now
    end
end

-- "Default UI" button: show the default window (with the same profession open).
-- noShow: don't open the book page (the caller opens a recipe itself).
function Takeover.UseDefault(noShow)
    local f = frame()
    if state.hidden and f and f:IsShown() and not canMove(f) then
        -- Off-screen, and it can't be moved back until combat ends.
        state.defaultLater = true
        ns.Print(L.DEFAULT_UI_COMBAT)
        return false
    end
    state.defaultLater = false
    state.useDefault = true
    state.closeAfterCombat = false
    if f and f:IsShown() then
        restoreDefault()
    elseif ShowProfessionsFrame and not noShow then
        ShowProfessionsFrame()
    end
    if ns.UI then ns.UI.Hide(true) end
    updateSwitchButton()
end

-- "Tradebook" button on the default frame.
function Takeover.UseTradebook()
    state.useDefault = false
    state.closeAfterCombat = false
    local f = frame()
    if f and f:IsShown() and not hideDefault() then
        ns.Print(L.TAKEOVER_COMBAT) -- onCombatEnded switches
        return
    end
    updateSwitchButton()
    if ns.UI then ns.UI.Show() end
end
