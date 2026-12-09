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
-- /tbdev nettest rate <Name Surname>: how fast addon whispers go (for the price catch-up, item 6
--   step 2). Full-size (255) whispers in phases (RATE_PHASES): one prefix at 1/s, then 2/s; 4 and
--   8 prefixes at 1/s each; 8 at 0.75/s each for a minute (Tradebook's pace). GAP s between
--   phases. The sender counts sends accepted and refused (by reason); the other player counts
--   what arrived (first and second half of the phase) and whispers a summary back.
--   /tbdev nettest rate stop: stop early. Channel results for comparison (RateTest.lua): about
--   1/s per prefix and channel, a burst of 10, and sending faster stops the refill.
-- /tbdev nettest: a window with the log to copy. /tbdev nettest clear: forget it.
-- The log (TradebookDevDB.netTest, at most MAX_LOG) keeps the other player's name as the game wrote
-- it, to see its form (with or without "-Surname"). Local only: this file's records are never
-- committed or exported.

local Dev = TradebookDev

local PREFIX = "TBDEVNET"
local RATE_PREFIX = "TBDEVW" -- whisper rate test: TBDEVW1..TBDEVW8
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

local onRate, onSummary

local function onAddon(prefix, text, how, sender)
    if type(prefix) == "string" and prefix:sub(1, #RATE_PREFIX) == RATE_PREFIX and prefix ~= PREFIX then
        local m = Dev.NetRateParse(text)
        if m and m.kind == "T" and m.session ~= session then onRate(m, type(sender) == "string" and sender or "?") end
        return
    end
    if prefix ~= PREFIX then return end
    local s = Dev.NetRateParse(text)
    if s then
        if s.kind == "S" then onSummary(s) end
        return
    end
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

---------------------------------------------------------------------------
-- Whisper rate test
---------------------------------------------------------------------------

local RATE_LANES = 8
local RATE_LEN = 255
local GAP = 15        -- s between phases (late whispers, the allowance refills)
local QUIET = 5       -- s without a whisper before the other player sends its summary
Dev.RATE_PHASES = {
    { lanes = 1, each = 1, secs = 20 },
    { lanes = 1, each = 2, secs = 20 },
    { lanes = 4, each = 1, secs = 20 },
    { lanes = 8, each = 1, secs = 20 },
    { lanes = 8, each = 0.75, secs = 60 },
}

local function ratePrefix(i) return RATE_PREFIX .. i end

-- PURE. A rate whisper: "<session>~T~<phase>~<n>~<total>~" padded with "x" to RATE_LEN.
function Dev.NetRatePack(sess, phase, n, total)
    local s = ("%s~T~%d~%d~%d~"):format(sess, phase, n, total)
    return s .. ("x"):rep(RATE_LEN - #s)
end

-- PURE. A summary: "<session>~S~<phase>~<got>~<first half>~<second half>~<span tenths>".
function Dev.NetRateSummary(sess, phase, got, first, second, span)
    return ("%s~S~%d~%d~%d~%d~%d"):format(sess, phase, got, first, second, math.floor(span * 10 + 0.5))
end

-- PURE. Either kind back; nil for anything else.
function Dev.NetRateParse(text)
    if type(text) ~= "string" then return nil end
    local sess, phase, n, total = text:match("^(%x%x%x%x)~T~(%d+)~(%d+)~(%d+)~x*$")
    if sess then
        return { kind = "T", session = sess, phase = tonumber(phase), n = tonumber(n), total = tonumber(total) }
    end
    local got, first, second, span
    sess, phase, got, first, second, span = text:match("^(%x%x%x%x)~S~(%d+)~(%d+)~(%d+)~(%d+)~(%d+)$")
    if not sess then return nil end
    return { kind = "S", session = sess, phase = tonumber(phase), got = tonumber(got), first = tonumber(first),
        second = tonumber(second), span = tonumber(span) / 10 }
end

-- PURE. How many whispers a phase sends.
function Dev.NetRateTotal(p) return math.floor(p.lanes * p.each * p.secs + 0.5) end

local rateNames
local function refusedName(r)
    if r == true or r == 0 or r == nil then return nil end
    if not rateNames then
        rateNames = {}
        for k, v in pairs(Enum and Enum.SendAddonMessageResult or {}) do rateNames[v] = k end
    end
    if r == false then return "Refused" end
    return rateNames[r] or ("result " .. tostring(r))
end

local rate -- the run in progress: { target, index, phase = { sent, ok, refused = {}, ticker }, timer }

local function rateLog(p, idx)
    local parts = {}
    for k, v in pairs(p.refused) do parts[#parts + 1] = k .. " " .. v end
    table.sort(parts)
    local ph = Dev.RATE_PHASES[idx]
    log({ dir = "rate", phase = idx, lanes = ph.lanes, each = ph.each, secs = ph.secs, to = rate and rate.target,
        sent = p.sent, ok = p.ok, refused = table.concat(parts, ", "), got = p.summary and p.summary.got,
        first = p.summary and p.summary.first, second = p.summary and p.summary.second,
        span = p.summary and p.summary.span })
end

local function phaseText(ph)
    return ("%d prefix%s at %s/s each"):format(ph.lanes, ph.lanes == 1 and "" or "es", tostring(ph.each))
end

local runPhase

local function endPhase()
    local idx, p = rate.index, rate.phase
    local ph = Dev.RATE_PHASES[idx]
    local s = p.summary
    local refused = 0
    for _, v in pairs(p.refused) do refused = refused + v end
    say(("phase %d (%s): %d sent, %d accepted, %d refused; %s."):format(idx, phaseText(ph), p.sent, p.ok, refused,
        s and ("they got %d (%d in the first half, %d in the second) over %.1f s"):format(s.got, s.first, s.second,
            s.span) or "no summary back"))
    rateLog(p, idx)
    if idx >= #Dev.RATE_PHASES then
        say("Whisper rate test done. /tbdev nettest shows the log to copy.")
        rate = nil
        return
    end
    runPhase(idx + 1)
end

runPhase = function(idx)
    local ph = Dev.RATE_PHASES[idx]
    local total = Dev.NetRateTotal(ph)
    local p = { sent = 0, ok = 0, refused = {} }
    rate.index, rate.phase = idx, p
    say(("phase %d: %s for %d s (%d whispers)."):format(idx, phaseText(ph), ph.secs, total))
    local n = 0
    p.ticker = C_Timer.NewTicker(1 / (ph.lanes * ph.each), function()
        if not rate or rate.phase ~= p then return end
        n = n + 1
        local lane = (n - 1) % ph.lanes + 1
        local ok, r = pcall(_G.C_ChatInfo.SendAddonMessage, ratePrefix(lane),
            Dev.NetRatePack(session, idx, n, total), "WHISPER", rate.target)
        p.sent = p.sent + 1
        local why
        if ok then why = refusedName(r) else why = "error " .. tostring(r) end
        if why then p.refused[why] = (p.refused[why] or 0) + 1 else p.ok = p.ok + 1 end
        if n >= total then
            rate.timer = C_Timer.NewTimer(GAP, function() if rate and rate.phase == p then endPhase() end end)
        end
    end, total)
end

local function startRate(target)
    if rate then return say("A whisper rate test is already running (/tbdev nettest rate stop).") end
    rate = { target = target }
    local secs = 0
    for _, ph in ipairs(Dev.RATE_PHASES) do secs = secs + ph.secs + GAP end
    say(("Whisper rate test to %s: %d phases, about %d minutes. Keep both players logged in."):format(target,
        #Dev.RATE_PHASES, math.ceil(secs / 60)))
    runPhase(1)
end

local function stopRate()
    if not rate then return say("No whisper rate test is running.") end
    if rate.phase and rate.phase.ticker then rate.phase.ticker:Cancel() end
    if rate.timer then rate.timer:Cancel() end
    rateLog(rate.phase, rate.index)
    rate = nil
    say("Whisper rate test stopped.")
end

-- The other side: count arrivals per sender session and phase, then whisper a summary.
local heard = {} -- [session .. "/" .. phase] = { got, first, second, firstAt, lastAt, sender, n }

local function sendSummary(key)
    local h = heard[key]
    if not h or GetTime() - h.lastAt < QUIET - 0.1 then return end
    local msg = Dev.NetRateSummary(h.session, h.phase, h.got, h.first, h.second, h.lastAt - h.firstAt)
    pcall(_G.C_ChatInfo.SendAddonMessage, PREFIX, msg, "WHISPER", h.sender)
    say(("rate phase %d from %s: got %d of %d (%d first half, %d second) over %.1f s; summary sent."):format(
        h.phase, h.sender, h.got, h.total, h.first, h.second, h.lastAt - h.firstAt))
    log({ dir = "heard", phase = h.phase, from = h.sender, got = h.got, total = h.total, first = h.first,
        second = h.second, span = h.lastAt - h.firstAt })
    heard[key] = nil
end

onRate = function(m, sender)
    local key = m.session .. "/" .. m.phase
    local h = heard[key]
    local now = GetTime()
    if not h then
        h = { session = m.session, phase = m.phase, total = m.total, got = 0, first = 0, second = 0,
            firstAt = now, sender = sender }
        heard[key] = h
    end
    h.got, h.lastAt = h.got + 1, now
    if m.n <= m.total / 2 then h.first = h.first + 1 else h.second = h.second + 1 end
    C_Timer.After(QUIET, function() sendSummary(key) end)
end

onSummary = function(m)
    if m.session ~= session or not rate or rate.index ~= m.phase or not rate.phase then return end
    rate.phase.summary = m
end

-- PURE. The report lines.
function Dev.NetTestLines(t)
    local out = {}
    for _, e in ipairs(t and t.log or {}) do
        local when = date and date("%m-%d %H:%M:%S", e.at) or tostring(e.at)
        local line
        if e.dir == "rate" then
            line = ("rate phase %d to %s, %d prefixes at %s/s for %d s: sent %d, accepted %d, refused %s; got %s"):
                format(e.phase, tostring(e.to), e.lanes, tostring(e.each), e.secs, e.sent, e.ok,
                    e.refused ~= "" and e.refused or "0",
                    e.got and ("%d (%d + %d) over %.1f s"):format(e.got, e.first, e.second, e.span) or "no summary")
        elseif e.dir == "heard" then
            line = ("rate phase %d from %s: got %d of %d (%d + %d) over %.1f s"):format(e.phase, e.from, e.got,
                e.total, e.first, e.second, e.span)
        elseif e.dir == "out" then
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

-- /tbdev nettest [whisper <Name-Surname> | channel | rate <Name Surname> | rate stop | clear].
-- `arg` keeps its case (names).
function Dev.NetTest(arg)
    arg = arg or ""
    local cmd, rest = arg:match("^(%S*)%s*(.-)$")
    cmd = cmd:lower()
    if cmd == "rate" then
        if rest:lower() == "stop" then return stopRate() end
        if rest == "" then return say("Usage: /tbdev nettest rate Name Surname (as the game writes it)") end
        return startRate(rest)
    end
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
    if chat and chat.RegisterAddonMessagePrefix then
        chat.RegisterAddonMessagePrefix(PREFIX)
        for i = 1, RATE_LANES do chat.RegisterAddonMessagePrefix(ratePrefix(i)) end
    end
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
