-- Core/Web.lua
-- Links to the Tradebook website (https://tradebook.cc): its address for an item, vendor,
-- trainer or recipe, and a box to copy it from (the game can't open a browser).
-- The URL functions are PURE (tests/run.lua); Web.Show needs the game.
--
-- The website is built from each release's data (scripts/build_site.py), so a page exists for:
--   item/<id>/     items a vendor in the community data sells
--   vendor/<id>/   vendors in the community data;  trainer/<id>/  trainers in it
--   recipe/<id>/   profession recipes (Data/SkillLevels.lua knows them)
-- Anything else links to the site's search with its name.

local _, ns = ...

local Web = {}
ns.Web = Web

Web.BASE = "https://tradebook.cc/"

local soldItems -- [itemID] = true: sold by a community vendor (built once)
local function sold(itemID)
    if not soldItems then
        soldItems = {}
        for _, v in pairs(ns.CommunityVendors or {}) do
            for id in pairs(v.items or {}) do soldItems[id] = true end
        end
    end
    return soldItems[itemID] == true
end

-- PURE. Percent-encodes text for a URL query.
function Web.Encode(text)
    return (tostring(text):gsub("[^%w%-_%.~]", function(c) return ("%%%02X"):format(c:byte()) end))
end

function Web.Search(text)
    if not text or text == "" then return Web.BASE end
    return Web.BASE .. "search/?q=" .. Web.Encode(text)
end

-- PURE. The address for an item (its page, else a search for `name`).
function Web.Item(itemID, name)
    if itemID and sold(itemID) then return Web.BASE .. "item/" .. itemID .. "/" end
    return Web.Search(name)
end

function Web.Vendor(npc, name)
    if npc and ns.CommunityVendors and ns.CommunityVendors[npc] then return Web.BASE .. "vendor/" .. npc .. "/" end
    return Web.Search(name)
end

function Web.Trainer(npc, name)
    if npc and ns.CommunityTrainers and ns.CommunityTrainers[npc] then return Web.BASE .. "trainer/" .. npc .. "/" end
    return Web.Search(name)
end

function Web.Recipe(recipeID, name)
    if recipeID and ns.RecipeLevels and ns.RecipeLevels[recipeID] then return Web.BASE .. "recipe/" .. recipeID .. "/" end
    return Web.Search(name)
end

-- The copy box: a popup with the address selected, ready for Ctrl+C. Typing in it puts the
-- address back (it's there to copy, not to edit).
function Web.Show(url, what)
    local L = ns.L
    if not StaticPopupDialogs then return end
    if not StaticPopupDialogs.TRADEBOOK_WEB_LINK then
        local function box(dialog) return dialog.GetEditBox and dialog:GetEditBox() or dialog.editBox or dialog.EditBox end
        StaticPopupDialogs.TRADEBOOK_WEB_LINK = {
            text = "%s",
            button1 = _G.CLOSE or "Close",
            hasEditBox = true,
            editBoxWidth = 340,
            timeout = 0,
            whileDead = true,
            hideOnEscape = true,
            OnShow = function(dialog)
                local eb = box(dialog)
                if not eb then return end
                eb:SetText(Web.current or "")
                eb:SetFocus()
                eb:HighlightText()
            end,
            -- The popup's own hook (the edit box is shared with other popups, so its scripts
            -- stay as they are).
            EditBoxOnTextChanged = function(eb)
                if Web.current and eb:GetText() ~= Web.current then
                    eb:SetText(Web.current)
                    eb:HighlightText()
                end
            end,
            EditBoxOnEnterPressed = function(self) self:GetParent():Hide() end,
            EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
        }
    end
    local title = (what and what ~= "") and (L.WEB_TITLE .. ": " .. what) or L.WEB_TITLE
    Web.current = url
    StaticPopup_Hide("TRADEBOOK_WEB_LINK") -- showing again with a new address
    StaticPopup_Show("TRADEBOOK_WEB_LINK", title .. "\n" .. L.WEB_HELP)
end
