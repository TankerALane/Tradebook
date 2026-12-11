-- luacheck config for Tradebook (WoW Forever, Lua 5.1)
std = "lua51"
max_line_length = 140
codes = true
self = false

exclude_files = {
    "Tradebook/Libs/",
    "dev/TradebookDev/LastImport.lua", -- local, written by scripts/research/mark_import.lua
    "spikes/",
    ".release/",
    "scripts/lfs_shim/",
}

ignore = {
    "212/self",  -- unused self in methods
    "211/_.*",   -- unused locals starting with _
    "212/_.*",   -- unused args starting with _
    "213/_.*",
    "542",       -- empty if branch
}

-- Globals Tradebook defines
globals = {
    "TradebookDB",
    "SLASH_TRADEBOOK1",
    "SLASH_TRADEBOOK2",
    "SlashCmdList",
    "TradebookDev",
    "TradebookDevDB",
    "SLASH_TRADEBOOKDEV1",
    "StaticPopupDialogs",
    "UISpecialFrames",
    "Tradebook_CraftKey", -- Bindings.xml
    "BINDING_HEADER_TRADEBOOK",
    "BINDING_NAME_TRADEBOOK_CRAFT",
}

-- WoW API used (read-only)
read_globals = {
    "_G", "NUM_CHAT_WINDOWS", "ChatFrame_RemoveChannel", "ChatFrameUtil", "C_AddOns", "C_Bank", "C_ClassColor", "C_Container", "C_GameRules", "C_Item", "C_QuestLog", "C_Spell",
    "C_SpellBook", "C_Texture", "DEFAULT_CHAT_FRAME", "IsInGuild", "GetNumSubgroupMembers", "IsInRaid", "GetChannelList", "C_Timer", "C_TradeSkillUI", "C_Traits", "CLASS_ICON_TCOORDS", "ChatEdit_InsertLink",
    "Constants", "CreateColor", "CreateDataProvider", "CreateFrame", "CreateScrollBoxListLinearView", "Enum",
    "EventRegistry", "GameTooltip", "GameTooltip_Hide", "GetProfessionInfo", "GetProfessions", "GetRealmID",
    "GetRealmName", "GetServerTime", "GetTime", "GetTimePreciseSec", "debugprofilestop", "HIGHLIGHT_FONT_COLOR", "RED_FONT_COLOR", "PROFESSIONS_REQUIRED_TOOLS", "PROFESSIONS_REQUIREMENT_TABLE", "PROFESSIONS_REQUIREMENT_TOOL", "HideUIPanel", "ITEM_QUALITY_COLORS",
    "InCombatLockdown", "UnitExists", "UnitName", "issecretvalue", "SetRaidTarget", "IsModifiedClick", "IsShiftKeyDown", "IsAltKeyDown", "IsControlKeyDown", "GetMouseButtonClicked", "HandleModifiedItemClick", "SendMail", "ItemLocation", "C_AuctionHouse", "ATTACHMENTS_MAX_SEND", "ATTACHMENTS_MAX_RECEIVE", "LEVEL", "LibStub", "MenuUtil", "NO",
    "NUM_BAG_SLOTS", "NUM_TOTAL_EQUIPPED_BAG_SLOTS", "OTHER", "PanelTemplates_SetNumTabs", "PanelTemplates_SetTab",
    "PanelTemplates_TabResize", "PanelTemplates_DeselectTab", "PlaySound", "ProfessionsFrame", "ScrollBoxConstants", "ScrollUtil", "Settings",
    "SettingsPanel", "ShowProfessionsFrame", "SOUNDKIT", "StaticPopup_Show", "StaticPopup_Hide", "StaticPopup_FindVisible", "UIParent", "UnitClass",
    "UnitFactionGroup", "UnitFullName", "UnitGUID", "UnitLevel", "UnitRace", "YES", "date", "issecretvalue",
    "tinsert", "unpack", "UpdateUIPanelPositions", "hooksecurefunc", "Professions", "CreateVector2D", "UiMapPoint", "Screenshot", "time",
}

files["tests/run.lua"] = { std = "lua51" }
files["Tradebook/Data/SourceData.lua"] = { max_line_length = false } -- generated
files["Tradebook/Data/RecipeVendors.lua"] = { max_line_length = false } -- generated
files["Tradebook/Data/WebItems.lua"] = { max_line_length = false } -- generated (build_site.py --addon-items)
files["Tradebook/Data/CommunityVendors.lua"] = { max_line_length = false } -- generated
files["Tradebook/Data/CommunityTrainers.lua"] = { max_line_length = false } -- generated
files["Tradebook/Data/ItemPrices.lua"] = { max_line_length = false } -- generated
