-- Core/Mail.lua
-- Materials waiting in your characters' mailboxes: bought on the auction house, or sent by one
-- of your own characters. Shown as "(mail)", like the bank: yours, but take it out to craft.
--   * A character's mailbox is read when it opens the mailbox (everything in the inbox).
--   * Mail you send to one of your OTHER characters (one Tradebook knows) is added to that
--     character as soon as it's sent, so your alchemist shows the herbs your herbalist just
--     mailed. Mail to anyone else (a friend, a guildmate) is never counted.
--   * Cash on delivery (COD) mail is kept apart: it isn't yours until you pay for it.
--
-- Saved per character: c.mail = { [itemID] = count }, c.mailCOD = { [itemID] = count },
-- c.mailFrom = { [itemID] = { [characterKey] = count } } (only your own characters as senders),
-- c.mailAt = when the mailbox was last read.
-- Everything above Mail.Start is PURE (tests/run.lua).

local _, ns = ...

local Mail = {}
ns.Mail = Mail

local function norm(s) return (tostring(s or ""):lower():gsub("[%s%-']", "")) end

-- PURE. The key of your own character a mail name means (the recipient you typed, or an inbox
-- sender), seen from character fromKey: same side, not fromKey itself. "Name Second",
-- "Name-Second" or just "Name" when only one of your characters has it. nil: not one of yours
-- (or not sure which).
function Mail.Resolve(db, fromKey, who)
    if not who or who == "" then return nil end
    local me = db.characters[fromKey]
    local want = norm(who)
    local full, first = {}, {}
    for key, c in pairs(db.characters or {}) do
        local sameSide = not (me and me.faction and c.faction) or me.faction == c.faction
        if key ~= fromKey and sameSide and c.name then
            if norm(c.name .. (c.second or "")) == want or norm(key) == want then full[#full + 1] = key end
            if norm(c.name) == want then first[#first + 1] = key end
        end
    end
    if #full == 1 then return full[1] end
    if #full == 0 and #first == 1 then return first[1] end
    return nil
end

-- PURE. Add a sent mail's items ({ [itemID] = count }) to character c's mailbox.
function Mail.AddSent(c, items, cod, fromKey)
    local into = cod and "mailCOD" or "mail"
    c[into] = c[into] or {}
    for itemID, n in pairs(items) do
        c[into][itemID] = (c[into][itemID] or 0) + n
        if not cod and fromKey then
            c.mailFrom = c.mailFrom or {}
            c.mailFrom[itemID] = c.mailFrom[itemID] or {}
            c.mailFrom[itemID][fromKey] = (c.mailFrom[itemID][fromKey] or 0) + n
        end
    end
end

-- PURE. A whole inbox read: { { sender, cod = bool, items = { [itemID] = count } } } replaces
-- what was saved. Senders resolve to your own characters with Mail.Resolve.
function Mail.SetInbox(db, c, mails, now)
    c.mail, c.mailCOD, c.mailFrom = {}, {}, {}
    for _, m in ipairs(mails) do
        local from = (not m.cod) and Mail.Resolve(db, c.key, m.sender) or nil
        Mail.AddSent(c, m.items, m.cod, from)
    end
    c.mailAt = now
end

-- PURE. Your characters an item in c's mail came from, most first: { { key, count } }.
function Mail.From(c, itemID)
    local out = {}
    for key, n in pairs(c and c.mailFrom and c.mailFrom[itemID] or {}) do out[#out + 1] = { key = key, count = n } end
    table.sort(out, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.key < b.key
    end)
    return out
end

---------------------------------------------------------------------------
-- In the game
---------------------------------------------------------------------------

local Compat = ns.Compat
local open = false
local pending -- the mail being sent: { to = key, items, cod }

local function readInbox()
    local c = ns.char
    if not (open and c) or ns.fake then return end
    local mails = {}
    for i = 1, (Compat.Call("GetInboxNumItems") or 0) do
        local _, _, sender, _, _, codAmount, _, itemCount = Compat.Call("GetInboxHeaderInfo", i)
        if (itemCount or 0) > 0 then
            local m = { sender = sender, cod = (codAmount or 0) > 0, items = {} }
            for j = 1, ATTACHMENTS_MAX_RECEIVE or 16 do
                local _, itemID, _, count = Compat.Call("GetInboxItem", i, j)
                if itemID then m.items[itemID] = (m.items[itemID] or 0) + (count or 1) end
            end
            mails[#mails + 1] = m
        end
    end
    Mail.SetInbox(ns.db, c, mails, GetServerTime())
    ns.Fire("ITEMS_UPDATED")
end

-- After SendMail: what's attached, if it goes to one of your other characters.
local function onSend(recipient)
    pending = nil
    if not ns.char or ns.fake then return end
    local to = Mail.Resolve(ns.db, ns.charKey, recipient)
    if not to then return end
    local items, any = {}, false
    for i = 1, ATTACHMENTS_MAX_SEND or 12 do
        local _, itemID, _, count = Compat.Call("GetSendMailItem", i)
        if itemID then
            items[itemID] = (items[itemID] or 0) + (count or 1)
            any = true
        end
    end
    if any then pending = { to = to, items = items, cod = (Compat.Call("GetSendMailCOD") or 0) > 0 } end
end

function Mail.Start()
    if type(SendMail) == "function" then hooksecurefunc("SendMail", onSend) end
    ns.On("MAIL_SEND_SUCCESS", function()
        local p = pending
        pending = nil
        local c = p and ns.db.characters[p.to]
        if not c then return end
        Mail.AddSent(c, p.items, p.cod, ns.charKey)
        ns.Debug("mail to own character", p.to)
        ns.Fire("ITEMS_UPDATED")
    end)
    ns.On("MAIL_FAILED", function() pending = nil end)
    ns.On("MAIL_SHOW", function() open = true end)
    ns.On("MAIL_CLOSED", function() open = false end)
    ns.On("MAIL_INBOX_UPDATE", function() ns.Throttle("mailInbox", 0.5, readInbox) end)
end
