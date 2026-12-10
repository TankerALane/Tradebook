-- Core/Share.lua
-- /tb export (also /tb share): your vendor, trainer and auctioneer scans as a packed string to
-- paste on tradebook.cc/contribute/ (older copies sent the plain text to a GitHub issue), so
-- they can be merged into the community database (Data/CommunityVendors.lua) for everyone.
-- Only NPC data is shared: NPC names, IDs, where they stand, what they sell or teach and for how
-- much. Nothing about your characters or account.
--
-- Format (one record per line, fields separated by "~"):
--   TBV1~<game build>~<Tradebook version>~<vendors>
--   V~<npcID>~<name>~<uiMapID>~<x>~<y>~<seenAt>
--   I~<itemID>~<gold price or "">~<stock>~<cost or "">~<stack or "">   (items of the V line above;
--                           the price is for the stack: how many one purchase gives, when more than 1.
--                           Older copies read only the first fields)
--   T~<npcID>~<name>~<skillLineID>~<uiMapID>~<x>~<y>~<seenAt>   (a trainer)
--   S~<name>~<subText>~<type>~<level>~<skill req>~<cost>~<prof>  (its services, as read)
--   C~<npcID>~<seenAt>      a vendor you scanned that still matches the community data
--   CT~<npcID>~<seenAt>     a trainer that still matches
--   D~<bandID>~<casts>~<itemID>:<times>:<total>:<min>:<max>;...   what your disenchants of one
--                           Forever disenchant band gave (Core/Disenchant.lua). Older copies
--                           of Tradebook skip these lines.
--   F~<V|T>~<npcID>~<A|H|AH>  which factions' characters opened that vendor (V) / trainer (T):
--                           both = a neutral NPC (Share.AddSide). Older copies skip these too.
-- "~" and line breaks are removed from names.
-- NPCs that still match what Tradebook already ships (Data/CommunityVendors.lua /
-- CommunityTrainers.lua) are sent as one C / CT line ("confirmed again") instead of in full.
-- Lower gold prices than the community's (by up to 25%) still match: that's a reputation
-- discount, not a change.

local _, ns = ...
local L, Compat = ns.L, ns.Compat
-- ns.W (UI/Widgets.lua) loads after the core files: looked up when the window is built.

local Share = {}
ns.Share = Share

local CONTRIBUTE_URL = "https://tradebook.cc/contribute/"
Share.CONTRIBUTE_URL = CONTRIBUTE_URL

local function clean(s)
    return (tostring(s or ""):gsub("[~\r\n|]", " "))
end

local DISCOUNT = 0.75 -- a price this much lower than the community's is still the same price

-- PURE. Does a vendor scan still match the community's entry? (Same items and costs, gold
-- prices equal or a reputation discount lower; nothing the scan would add, like a location.)
-- Limited-stock items the community has may be missing (sold out).
function Share.VendorMatches(e, c)
    if not c or not c.items then return false end
    if e.loc and not c.loc then return false end
    for itemID, it in pairs(e.items or {}) do
        local ci = c.items[itemID]
        if not ci then return false end
        if (it.c or "") ~= (ci.c or "") then return false end
        if it.q and it.q ~= ci.q then return false end -- the community data doesn't know the stack yet
        if it.p and not ci.p then return false end
        if it.p and ci.p and (it.p > ci.p or it.p < ci.p * DISCOUNT) then return false end
    end
    for itemID, ci in pairs(c.items) do
        if not (e.items and e.items[itemID]) and (ci.s or -1) < 0 then return false end
    end
    return true
end

-- PURE. Does a trainer read still match the community's? (Same services; costs equal or a
-- reputation discount lower.)
function Share.TrainerMatches(t, c)
    if not c or not c.services then return false end
    if t.loc and not c.loc then return false end
    local function index(services)
        local out, n = {}, 0
        for _, line in ipairs(services or {}) do
            local name, sub, _, _, _, cost = line:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)")
            if name then
                out[name .. "|" .. sub] = tonumber(cost) or false
                n = n + 1
            end
        end
        return out, n
    end
    local mine, n1 = index(t.services)
    local theirs, n2 = index(c.services)
    if n1 ~= n2 then return false end
    for key, cost in pairs(mine) do
        local tc = theirs[key]
        if tc == nil then return false end -- a service they don't have
        if cost and tc and (cost > tc or cost < tc * DISCOUNT) then return false end
    end
    return true
end

-- Sides: which factions have opened an NPC's window, as a code: "A" (Alliance), "H" (Horde) or
-- "AH" (both: the NPC is neutral; a window only opens for an NPC that's friendly to you).
-- Saved on scans (vendor/trainer entry .sides) and shared as F lines:
--   F~<V|T>~<npcID>~<code>   (V vendor, T trainer; older copies of Tradebook skip these lines)

-- PURE. The sides code with `faction` ("Alliance"/"Horde") added, or the old code unchanged.
function Share.AddSide(code, faction)
    local a = (code or ""):find("A", 1, true) or faction == "Alliance"
    local h = (code or ""):find("H", 1, true) or faction == "Horde"
    if a and h then return "AH" end
    if a then return "A" end
    if h then return "H" end
    return nil
end

-- PURE. A checked sides code ("A", "H", "AH"), or nil.
function Share.CleanSides(code)
    if code == "A" or code == "H" or code == "AH" then return code end
    return nil
end

-- PURE. The share text for saved vendors and trainers. Only vendors seen with items and
-- trainers with services are included. opts (optional):
--   community, communityTrainers   what Tradebook ships: matching NPCs become C / CT lines
--   since                          only NPCs scanned after this time (your last share)
-- Returns text, vendors, trainers (counted with confirmations) and
-- { vendors, trainers, confirmed } (full entries and confirmations).
function Share.Encode(vendors, build, version, trainers, opts)
    opts = opts or {}
    local since = opts.since or 0
    local ids, confirm = {}, {}
    for npc, e in pairs(vendors or {}) do
        if e.items and next(e.items) and (e.seenAt or 0) > since then
            if Share.VendorMatches(e, opts.community and opts.community[npc]) then
                confirm[#confirm + 1] = { "C", npc, e.seenAt or "" }
            else
                ids[#ids + 1] = npc
            end
        end
    end
    table.sort(ids)
    local tids = {}
    for npc, t in pairs(trainers or {}) do
        if t.services and #t.services > 0 and (t.seenAt or 0) > since then
            if Share.TrainerMatches(t, opts.communityTrainers and opts.communityTrainers[npc]) then
                confirm[#confirm + 1] = { "CT", npc, t.seenAt or "" }
            else
                tids[#tids + 1] = npc
            end
        end
    end
    table.sort(tids)
    table.sort(confirm, function(a, b) return a[1] .. a[2] < b[1] .. b[2] end)
    local nv, nt = #ids, #tids
    for _, c in ipairs(confirm) do
        if c[1] == "C" then nv = nv + 1 else nt = nt + 1 end
    end
    local out = { table.concat({ "TBV1", clean(build), clean(version), nv, nt }, "~") }
    -- Which factions opened the NPC (also for confirmations).
    local function addSide(kind, npc, e)
        local code = e and Share.CleanSides(e.sides)
        if code then out[#out + 1] = table.concat({ "F", kind, npc, code }, "~") end
    end
    for _, c in ipairs(confirm) do
        out[#out + 1] = table.concat(c, "~")
        if c[1] == "C" then addSide("V", c[2], (vendors or {})[c[2]]) else addSide("T", c[2], (trainers or {})[c[2]]) end
    end
    for _, line in ipairs(Share.DisenchantLines(opts.disenchants)) do out[#out + 1] = line end
    for _, npc in ipairs(ids) do
        local e = vendors[npc]
        local loc = e.loc or {}
        out[#out + 1] = table.concat({ "V", npc, clean(e.name), loc.m or "", loc.x or "", loc.y or "", e.seenAt or "" }, "~")
        local items = {}
        for itemID in pairs(e.items) do items[#items + 1] = itemID end
        table.sort(items)
        for _, itemID in ipairs(items) do
            local it = e.items[itemID]
            out[#out + 1] = table.concat({ "I", itemID, it.p or "", it.s or -1, clean(it.c or "") }, "~")
                .. (it.q and ("~" .. it.q) or "")
        end
        addSide("V", npc, e)
    end
    for _, npc in ipairs(tids) do
        local t = trainers[npc]
        local loc = t.loc or {}
        out[#out + 1] = table.concat({ "T", npc, clean(t.name), t.skill or "", loc.m or "", loc.x or "", loc.y or "",
            t.seenAt or "" }, "~")
        for _, line in ipairs(t.services) do
            local f = {}
            for field in (line .. "|"):gmatch("([^|]*)|") do f[#f + 1] = clean(field) end
            out[#out + 1] = "S~" .. table.concat(f, "~")
        end
        addSide("T", npc, t)
    end
    -- Auctioneers: where each auction house is and whether it's Blackwater (B) or the faction's (F).
    -- Older copies skip these lines.
    local aids = {}
    for npc, a in pairs(opts.auctioneers or {}) do
        if a.loc and (a.side == "faction" or a.side == "Blackwater") and (a.seenAt or 0) > since then
            aids[#aids + 1] = npc
        end
    end
    table.sort(aids)
    for _, npc in ipairs(aids) do
        local a = opts.auctioneers[npc]
        out[#out + 1] = table.concat({ "A", npc, clean(a.name or ""), a.loc.m or "", a.loc.x or "", a.loc.y or "",
            a.seenAt or "", a.side == "Blackwater" and "B" or "F" }, "~")
        addSide("A", npc, a)
    end
    return table.concat(out, "\n"), nv, nt, { vendors = #ids, trainers = #tids, confirmed = #confirm,
        auctioneers = #aids }
end

-- PURE. D lines for disenchant records ({ [bandID] = { n, mats = { [itemID] = { t, q, lo, hi } } } }),
-- bands in order.
function Share.DisenchantLines(records)
    local bands = {}
    for band, rec in pairs(records or {}) do
        if type(band) == "number" and rec.n and rec.n > 0 then bands[#bands + 1] = band end
    end
    table.sort(bands)
    local out = {}
    for _, band in ipairs(bands) do
        local rec = records[band]
        local mats = {}
        for id in pairs(rec.mats or {}) do mats[#mats + 1] = id end
        table.sort(mats)
        local parts = {}
        for _, id in ipairs(mats) do
            local m = rec.mats[id]
            parts[#parts + 1] = table.concat({ id, m.t, m.q, m.lo, m.hi }, ":")
        end
        out[#out + 1] = table.concat({ "D", band, rec.n, table.concat(parts, ";") }, "~")
    end
    return out
end

-- PURE. Parse share text back: vendors { [npcID] = { name, loc = { m, x, y }, seenAt, items,
-- sides } }, trainers { [npcID] = { name, skill, loc, seenAt, services, sides } },
-- confirmations { { kind, npc, seenAt, sides } } and disenchant records { [bandID] = { n, mats } }
-- (unchecked: see Net.CleanDisenchant), or nil plus an error. sides: from F lines (unchecked).
function Share.Decode(text)
    local vendors, current = {}, nil
    local trainers, trainer = {}, nil
    local confirmed = {}
    local disenchants = {}
    local auctioneers = {}
    local sides = { V = {}, T = {}, A = {} }
    local header = false
    for line in (text or ""):gmatch("[^\r\n]+") do
        local f = {}
        for field in (line .. "~"):gmatch("([^~]*)~") do f[#f + 1] = field end
        if f[1] == "TBV1" then
            header = true
        elseif f[1] == "V" and tonumber(f[2]) then
            current = { name = f[3], seenAt = tonumber(f[7]), items = {},
                loc = tonumber(f[4]) and { m = tonumber(f[4]), x = tonumber(f[5]), y = tonumber(f[6]) } or nil }
            vendors[tonumber(f[2])] = current
        elseif f[1] == "I" and current and tonumber(f[2]) then
            current.items[tonumber(f[2])] = { p = tonumber(f[3]), s = tonumber(f[4]) or -1, c = f[5] ~= "" and f[5] or nil,
                q = tonumber(f[6]) }
        elseif f[1] == "T" and tonumber(f[2]) then
            trainer = { name = f[3], skill = tonumber(f[4]), seenAt = tonumber(f[8]), services = {},
                loc = tonumber(f[5]) and { m = tonumber(f[5]), x = tonumber(f[6]), y = tonumber(f[7]) } or nil }
            trainers[tonumber(f[2])] = trainer
            current = nil
        elseif (f[1] == "C" or f[1] == "CT") and tonumber(f[2]) then
            confirmed[#confirmed + 1] = { kind = f[1] == "C" and "vendor" or "trainer", npc = tonumber(f[2]),
                seenAt = tonumber(f[3]) }
            current, trainer = nil, nil
        elseif f[1] == "S" and trainer then
            table.remove(f, 1)
            trainer.services[#trainer.services + 1] = table.concat(f, "|")
        elseif f[1] == "D" and tonumber(f[2]) and tonumber(f[3]) then
            local rec = { n = tonumber(f[3]), mats = {} }
            for part in (f[4] or ""):gmatch("[^;]+") do
                local id, t, q, lo, hi = part:match("^(%d+):(%d+):(%d+):(%d+):(%d+)$")
                if id then
                    rec.mats[tonumber(id)] = { t = tonumber(t), q = tonumber(q), lo = tonumber(lo), hi = tonumber(hi) }
                end
            end
            disenchants[tonumber(f[2])] = rec
            current, trainer = nil, nil
        elseif f[1] == "A" and tonumber(f[2]) and (f[8] == "B" or f[8] == "F") then
            auctioneers[tonumber(f[2])] = { name = f[3], seenAt = tonumber(f[7]),
                side = f[8] == "B" and "Blackwater" or "faction",
                loc = tonumber(f[4]) and { m = tonumber(f[4]), x = tonumber(f[5]), y = tonumber(f[6]) } or nil }
            current, trainer = nil, nil
        elseif f[1] == "F" and sides[f[2]] and tonumber(f[3]) then
            sides[f[2]][tonumber(f[3])] = f[4]
        end
    end
    if not header then return nil, "missing TBV1 header" end
    for npc, code in pairs(sides.V) do
        if vendors[npc] then vendors[npc].sides = code end
    end
    for npc, code in pairs(sides.T) do
        if trainers[npc] then trainers[npc].sides = code end
    end
    for npc, code in pairs(sides.A) do
        if auctioneers[npc] then auctioneers[npc].sides = code end
    end
    for _, c in ipairs(confirmed) do
        c.sides = sides[c.kind == "vendor" and "V" or "T"][c.npc]
    end
    return vendors, trainers, confirmed, disenchants, auctioneers
end

-- /tb export: the share text above, packed into a shorter string to paste on tradebook.cc/contribute/.
-- Format "TBX1.<checksum>.<data>", where:
--   checksum  Adler-32 of the share text, 8 lowercase hex digits
--   data      the share text's bytes, LZW-compressed (dictionary starts with the 256 byte values;
--             new codes up to 65535, then no more; code number i is written with
--             min(16, bit length of 256 + i) bits), the bits taken 6 at a time, first bit first, as
--             A-Z a-z 0-9 + /, the last group padded with zero bits
-- Spaces and line breaks anywhere are ignored (Pack breaks the data every 64 characters). The
-- website (site/src/tbexport.ts) and the merge script (scripts/merge_vendor_shares.py) read it too.
-- Written for Tradebook; plain arithmetic only, so it runs on any Lua 5.1.
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64_VALUE = {}
for i = 1, 64 do B64_VALUE[B64:byte(i)] = i - 1 end
local MAX_CODE = 65535

-- PURE. Adler-32 of a string, as a number.
function Share.Adler32(s)
    local a, b = 1, 0
    for i = 1, #s do
        a = (a + s:byte(i)) % 65521
        b = (b + a) % 65521
    end
    return b * 65536 + a
end

local function codeWidth(i)
    local n, w = 256 + i, 0
    while n >= 1 do n, w = math.floor(n / 2), w + 1 end
    return w < 16 and w or 16
end

-- PURE. The packed export string for share text.
function Share.Pack(text)
    text = text or ""
    local out, line = {}, {}
    local acc, nbits, count = 0, 0, 0
    local function put(code)
        local w = codeWidth(count)
        count = count + 1
        acc = acc * 2 ^ w + code
        nbits = nbits + w
        while nbits >= 6 do
            nbits = nbits - 6
            local scale = 2 ^ nbits
            local v = math.floor(acc / scale)
            acc = acc - v * scale
            line[#line + 1] = B64:sub(v + 1, v + 1)
            if #line == 64 then
                out[#out + 1] = table.concat(line)
                line = {}
            end
        end
    end
    local dict, nextCode, w = {}, 256, nil
    for i = 1, #text do
        local c = text:byte(i)
        if w == nil then
            w = c
        else
            local key = w * 256 + c
            local code = dict[key]
            if code then
                w = code
            else
                put(w)
                if nextCode <= MAX_CODE then
                    dict[key] = nextCode
                    nextCode = nextCode + 1
                end
                w = c
            end
        end
    end
    if w then put(w) end
    if nbits > 0 then
        local v = acc * 2 ^ (6 - nbits)
        line[#line + 1] = B64:sub(v + 1, v + 1)
    end
    if #line > 0 then out[#out + 1] = table.concat(line) end
    return ("TBX1.%08x.\n"):format(Share.Adler32(text)) .. table.concat(out, "\n")
end

-- PURE. The share text from a packed string, or nil plus an error.
function Share.Unpack(s)
    s = (s or ""):gsub("%s+", "")
    local sum, data = s:match("^TBX1%.(%x%x%x%x%x%x%x%x)%.([A-Za-z0-9+/]*)$")
    if not sum then return nil, "not a Tradebook export" end
    local entries, out, nextCode = {}, {}, 256
    local acc, nbits, count, prev = 0, 0, 0, nil
    for i = 1, #data do
        acc = acc * 64 + B64_VALUE[data:byte(i)]
        nbits = nbits + 6
        local w = codeWidth(count)
        if nbits >= w then
            nbits = nbits - w
            local scale = 2 ^ nbits
            local code = math.floor(acc / scale)
            acc = acc - code * scale
            count = count + 1
            local entry
            if code < 256 then
                entry = string.char(code)
            elseif entries[code] then
                entry = entries[code]
            elseif prev and code == nextCode then
                entry = prev .. prev:sub(1, 1)
            else
                return nil, "damaged export"
            end
            if prev and nextCode <= MAX_CODE then
                entries[nextCode] = prev .. entry:sub(1, 1)
                nextCode = nextCode + 1
            end
            out[#out + 1] = entry
            prev = entry
        end
    end
    local text = table.concat(out)
    if ("%08x"):format(Share.Adler32(text)) ~= sum:lower() then return nil, "checksum doesn't match" end
    return text
end

local sharePopup
local function ensure()
    if sharePopup then return sharePopup end
    local W = ns.W
    local popup = _G.TradebookShareFrame or CreateFrame("Frame", "TradebookShareFrame", UIParent, "BasicFrameTemplateWithInset")
    popup:SetSize(520, 380)
    popup:SetPoint("CENTER")
    popup:SetFrameStrata("DIALOG")
    popup:SetToplevel(true)
    popup:SetMovable(true)
    popup:EnableMouse(true)
    popup:RegisterForDrag("LeftButton")
    popup:SetScript("OnDragStart", popup.StartMoving)
    popup:SetScript("OnDragStop", popup.StopMovingOrSizing)
    popup.title = W.Text(popup, "GameFontHighlight", "CENTER")
    popup.title:SetPoint("TOP", 0, -5)
    popup.title:SetText(L.SHARE_TITLE)
    popup.help = W.Text(popup, "GameFontHighlightSmall")
    popup.help:SetPoint("TOPLEFT", 14, -32)
    popup.help:SetPoint("RIGHT", -14, 0)
    popup.help:SetJustifyV("TOP")
    -- Step 2: the website's address, selectable.
    popup.url = CreateFrame("EditBox", nil, popup, "InputBoxTemplate")
    popup.url:SetSize(480, 20)
    popup.url:SetPoint("TOPLEFT", popup.help, "BOTTOMLEFT", 6, -8)
    popup.url:SetAutoFocus(false)
    popup.url:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    popup.url:SetScript("OnTextChanged", function(self) self:SetText(CONTRIBUTE_URL) end)
    -- The share text, selected for copying.
    local scroll = CreateFrame("ScrollFrame", nil, popup, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", popup.url, "BOTTOMLEFT", -4, -12)
    scroll:SetPoint("BOTTOMRIGHT", -32, 40)
    popup.box = CreateFrame("EditBox", nil, scroll)
    popup.box:SetMultiLine(true)
    popup.box:SetFontObject("ChatFontSmall")
    popup.box:SetWidth(440)
    popup.box:SetAutoFocus(false)
    popup.box:SetScript("OnEscapePressed", function() popup:Hide() end)
    popup.box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    popup.box:SetScript("OnTextChanged", function(self, user) if user then self:SetText(popup.text or "") self:HighlightText() end end)
    scroll:SetScrollChild(popup.box)
    popup.select = W.Button(popup, L.SHARE_SELECT, 140, 22)
    popup.select:SetPoint("BOTTOMLEFT", 12, 10)
    popup.select:SetScript("OnClick", function()
        popup.box:SetFocus()
        popup.box:HighlightText()
    end)
    -- Copying counts as sharing: the next share only holds what you scan after this.
    popup.select:HookScript("OnClick", function() ns.db.settings.lastShareAt = GetServerTime() end)
    popup.all = W.Check(popup, L.SHARE_ALL, function(checked)
        ns.db.settings.shareAll = checked or nil
        Share.Show(true)
    end)
    popup.all:SetPoint("BOTTOMRIGHT", -150, 10)
    popup.count = W.Text(popup, "GameFontDisableSmall")
    popup.count:SetPoint("LEFT", popup.select, "RIGHT", 10, 0)
    popup.count:SetPoint("RIGHT", popup.all, "LEFT", -6, 0)
    tinsert(UISpecialFrames, "TradebookShareFrame")
    popup:Hide()
    sharePopup = popup
    return popup
end

function Share.Show()
    local p = ensure()
    local version = Compat.Call("C_AddOns.GetAddOnMetadata", "Tradebook", "Version") or "?"
    local build = Compat.Call("GetBuildInfo") or "?"
    local s = ns.db.settings
    p.all:SetChecked(s.shareAll == true)
    local text, nv, nt, stats = Share.Encode(ns.db.vendors, build, version, ns.db.trainers, {
        community = ns.CommunityVendors, communityTrainers = ns.CommunityTrainers,
        auctioneers = ns.db.auctioneers,
        since = not s.shareAll and s.lastShareAt or nil })
    p.text = Share.Pack(text)
    p.box:SetText(p.text)
    p.url:SetText(CONTRIBUTE_URL)
    local count = nv + nt + stats.auctioneers
    p.help:SetText(count > 0 and L.SHARE_HELP or (s.lastShareAt and not s.shareAll and L.SHARE_NOTHING_NEW or L.SHARE_NOTHING))
    p.count:SetText(L.SHARE_COUNT:format(stats.vendors, stats.trainers, stats.auctioneers, stats.confirmed))
    p:Show()
    if count > 0 then
        p.box:SetFocus()
        p.box:HighlightText()
    end
end
