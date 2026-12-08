-- dev/TradebookDev/NetTest.lua
-- /tbdev nettest: the two sharing checks that need a second player (docs/PLAN.md section 4).
-- Maintainer only; never packaged. Both players need this dev addon (and Tradebook, for its channel).
--   1. Do addon whispers reach "Name-Surname"? (Bare names failed in 2026-11.)
--   2. Are custom channels split by faction? (Decides how Blackwater prices are shared.)
--
-- /tbdev nettest whisper <Name-Surname>: sends a whisper ping (addon message, prefix PREFIX).
-- /tbdev nettest channel: sends a ping on Tradebook's channel (TradebookShare) with this addon's own
--   prefix, so no copy of Tradebook takes it in.
-- Any copy of this addon that hears a ping prints it ("got ... from <sender>, Horde, Normal") and
-- answers twice: a whisper to the sender name exactly as the game gave it, and a channel reply.
-- So the sender learns which way works: "reply by whisper" and/or "reply on the channel".
-- Each message carries the sender's faction and ruleset, so a Horde-Alliance pair shows whether the
-- channel crosses factions. Your own channel message coming back is noted as the echo.
-- /tbdev nettest: a window with the log to copy. /tbdev nettest clear: forget it.
-- The log (TradebookDevDB.netTest, at most MAX_LOG) keeps the other player's name as the game wrote
-- it, to see its form (with or without "-Surname"). Local only: this file's records are never
-- committed or exported.

local Dev = TradebookDev

local PREFIX = "TBDEVNET"
local CHANNEL = "TradebookShare"
local MAX_LOG = 60
local REPLY_WAIT = 10   -- s before "no reply" is printed
local MAX_REPLIES = 20  -- answers per minute at most

local function say(msg) print("|cffd9a54aTradebook Dev|r: " .. msg) end

local session = ("%04x"):format(math.random(0, 65535))
local count = 0

-- PURE. A ping or reply: "<session>~<kind>~<n>~<faction>~<ruleset>[~<to session>~<to kind>]".
-- kind W = whisper ping, C = channel ping, R = reply.
function Dev.NetTestPack(m)
    local s = table.concat({ m.session, m.kind, tostring(m.n), m.faction or "?", m.ruleset or "?" }, "~")
    if m.kind == "R" then s = s .. "~" .. (m.toSession or "?") .. "~" .. (m.toKind or "?") end
    return s
end

-- PURE. The other way; nil for anything else.
function Dev.NetTestParse(text)
    if type(text) ~= "string" then return nil end
    local sess, kind, n, faction, ruleset, rest = text:match("^(%x%x%x%x)~([WCR])~(%d+)~([^~]*)~([^~]*)(.*)$")
    if not sess then return nil end
    local m = { session = sess, kind = kind, n = tonumber(n), faction = faction, ruleset = ruleset }
    if kind == "R" then
        m.toSession, m.toKind = rest:match("^~(%x%x%x%x)~([WC])$")
        if not m.toSession then return nil end
    elseif rest ~= "" then
        return nil
    end
    return m
end

local function store()
    local d = Dev.DB()
    d.netTest = d.netTest or { log = {} }
    return d.netTest
end

local function log(e)
    e.at = time()
    local l = store().log
    l[#l + 1] = e
    while #l > MAX_LOG do table.remove(l, 1) end
end

local function me()
    return { session = session, faction = UnitFactionGroup("player") or "?",
        ruleset = Dev.CurrentRuleset and Dev.CurrentRuleset() or "?" }
end

local function channelID()
    local id = _G.GetChannelName(CHANNEL)
    return (tonumber(id) or 0) > 0 and id or nil
end

local function send(m, how, target)
    local msg = Dev.NetTestPack(m)
    local ok, result = pcall(_G.C_ChatInfo.SendAddonMessage, PREFIX, msg, how, target)
    local r = ok and tostring(result) or ("error: " .. tostring(result))
    return r
end

local function resultText(r)
    if r == "0" or r == "true" or r == "nil" then return "accepted" end
    return "result " .. r
end

local waiting = {} -- [n] = { kind, target, replies = { whisper = bool, channel = bool } }

local function ping(kind, target)
    count = count + 1
    local m = me()
    m.kind, m.n = kind, count
    local how, to = "WHISPER", target
    if kind == "C" then
        to = channelID()
        if not to then return say("You're not in " .. CHANNEL .. " (is Tradebook loaded with sharing on?).") end
        how = "CHANNEL"
    end
    local r = send(m, how, to)
    local where = kind == "W" and ("whisper to " .. target) or ("channel " .. CHANNEL)
    say(("ping %d sent, %s: %s. Waiting %d s for replies."):format(count, where, resultText(r), REPLY_WAIT))
    log({ dir = "out", kind = kind, n = count, to = kind == "W" and target or CHANNEL, result = r,
        faction = m.faction, ruleset = m.ruleset })
    local w = { kind = kind, target = target, replies = {} }
    waiting[count] = w
    local n = count
    C_Timer.After(REPLY_WAIT, function()
        local got = {}
        if w.replies.WHISPER then got[#got + 1] = "by whisper" end
        if w.replies.CHANNEL then got[#got + 1] = "on the channel" end
        say(("ping %d (%s): %s."):format(n, where, #got > 0 and ("replies came " .. table.concat(got, " and "))
            or "no reply. Is the other player online with Tradebook Dev?"))
        log({ dir = "result", kind = kind, n = n, to = kind == "W" and target or CHANNEL,
            byWhisper = w.replies.WHISPER or false, byChannel = w.replies.CHANNEL or false })
        waiting[n] = nil
    end)
end

local replies, replyMinute = 0, 0

local function answer(m, sender)
    local minute = math.floor(GetTime() / 60)
    if minute ~= replyMinute then replyMinute, replies = minute, 0 end
    if replies >= MAX_REPLIES then return end
    replies = replies + 1
    local r = me()
    r.kind, r.n, r.toSession, r.toKind = "R", m.n, m.session, m.kind
    local rw = send(r, "WHISPER", sender)
    local id = channelID()
    local rc = id and send(r, "CHANNEL", id) or "not in channel"
    log({ dir = "answer", n = m.n, to = sender, whisperResult = rw, channelResult = rc })
end

local function onAddon(prefix, text, how, sender)
    if prefix ~= PREFIX then return end
    local m = Dev.NetTestParse(text)
    if not m then return end
    if type(sender) ~= "string" then sender = "?" end
    if m.session == session then
        if how == "CHANNEL" and m.kind ~= "R" then log({ dir = "echo", kind = m.kind, n = m.n }) end
        return
    end
    if m.kind == "R" then
        if m.toSession ~= session then return end -- someone else's reply on the channel
        local w = waiting[m.n]
        if w then w.replies[how] = true end
        say(("reply to ping %d %s from %s (%s, %s)."):format(m.n, how == "WHISPER" and "by whisper" or "on the channel",
            sender, m.faction, m.ruleset))
        log({ dir = "reply", n = m.n, via = how, from = sender, faction = m.faction, ruleset = m.ruleset })
        return
    end
    local mine = UnitFactionGroup("player") or "?"
    say(("got a %s ping from %s (%s, %s; you are %s). Answering by whisper and on the channel."):format(
        how == "WHISPER" and "whisper" or "channel", sender, m.faction, m.ruleset, mine))
    log({ dir = "in", kind = m.kind, n = m.n, via = how, from = sender, faction = m.faction, ruleset = m.ruleset,
        myFaction = mine })
    answer(m, sender)
end

-- PURE. The report lines.
function Dev.NetTestLines(t)
    local out = {}
    for _, e in ipairs(t and t.log or {}) do
        local when = date and date("%m-%d %H:%M:%S", e.at) or tostring(e.at)
        local line
        if e.dir == "out" then
            line = ("sent %s ping %d to %s (%s, %s): %s"):format(e.kind == "W" and "whisper" or "channel", e.n, e.to,
                e.faction, e.ruleset, e.result)
        elseif e.dir == "result" then
            line = ("ping %d to %s: reply by whisper %s, on the channel %s"):format(e.n, e.to,
                e.byWhisper and "yes" or "no", e.byChannel and "yes" or "no")
        elseif e.dir == "echo" then
            line = ("own channel ping %d came back (echo)"):format(e.n)
        elseif e.dir == "in" then
            line = ("got %s ping %d from %s (%s, %s; me %s)"):format(e.via, e.n, e.from, e.faction, e.ruleset, e.myFaction)
        elseif e.dir == "answer" then
            line = ("answered ping %d to %s: whisper %s, channel %s"):format(e.n, e.to, e.whisperResult, e.channelResult)
        elseif e.dir == "reply" then
            line = ("reply to ping %d via %s from %s (%s, %s)"):format(e.n, e.via, e.from, e.faction, e.ruleset)
        end
        if line then out[#out + 1] = when .. "  " .. line end
    end
    if #out == 0 then out[1] = "Nothing yet. /tbdev nettest whisper Name-Surname, or /tbdev nettest channel." end
    return out
end

-- /tbdev nettest [whisper <Name-Surname> | channel | clear]. `arg` keeps its case (names).
function Dev.NetTest(arg)
    arg = arg or ""
    local cmd, rest = arg:match("^(%S*)%s*(.-)$")
    cmd = cmd:lower()
    if cmd == "whisper" then
        if rest == "" then return say("Usage: /tbdev nettest whisper Name-Surname") end
        return ping("W", rest)
    end
    if cmd == "channel" then return ping("C") end
    if cmd == "clear" then
        Dev.DB().netTest = nil
        return say("Net test log cleared.")
    end
    Dev.ShowText("Tradebook Dev: net test", "Second-player checks. The log is in TradebookDevDB.netTest.",
        table.concat(Dev.NetTestLines(store()), "\n"))
end

if CreateFrame then
    local chat = _G.C_ChatInfo
    if chat and chat.RegisterAddonMessagePrefix then chat.RegisterAddonMessagePrefix(PREFIX) end
    local f = CreateFrame("Frame")
    f:RegisterEvent("CHAT_MSG_ADDON")
    f:SetScript("OnEvent", function(_, _, ...) onAddon(...) end)
end

Dev.TESTS = Dev.TESTS or {}
Dev.TESTS[#Dev.TESTS + 1] = {
    text = "Second player",
    tooltip = "Whisper and channel checks with another player who has Tradebook Dev (/tbdev nettest).",
    run = {
        { "Channel ping", "/tbdev nettest channel", function() Dev.NetTest("channel") end },
        { "Log", "/tbdev nettest: the log window", function() Dev.NetTest("") end },
    },
}
