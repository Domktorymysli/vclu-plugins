--- Tests for the telegram plugin.
--
-- Run from the repository root:
--   lua plugins/telegram/test.lua
--
-- A fake Bot API: answers as api.telegram.org does ({ ok, result } or
-- { ok = false, error_code, description }), getUpdates hands out a queue.

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

local TOKEN = "123456789:ABCdefGHIjklMNOpqrsTUVwxyz"

local api = {
    updates = {},   -- getUpdates result, emptied once handed out
    fail = {},      -- method -> response
    calls = {},     -- { method, form, url } in order
    nextId = 500,
}

local function message(updateId, chatId, text, extra)
    local m = {
        message_id = updateId * 10,
        from = { id = chatId, is_bot = false, first_name = "Tytus", username = "tytus" },
        chat = { id = chatId, type = "private", first_name = "Tytus" },
        date = 1764950400,
        text = text,
    }
    for k, v in pairs(extra or {}) do m[k] = v end
    return { update_id = updateId, message = m }
end

local env = harness.install({
    http = function(req)
        local base, method = req.url:match("^(.-)" .. TOKEN:gsub("%p", "%%%0") .. "/(%w+)$")
        api.calls[#api.calls + 1] = { method = method, form = req.form, url = req.url, base = base }
        if not method then return { status = 404, json = { ok = false, error_code = 404, description = "Not Found" } } end
        if api.fail[method] then return api.fail[method] end
        if method == "getMe" then
            return { status = 200, json = { ok = true, result = { id = 123456789, is_bot = true, first_name = "Mądry Dom", username = "madry_dom_bot" } } }
        end
        if method == "getUpdates" then
            local u = api.updates
            api.updates = {}
            return { status = 200, json = { ok = true, result = u } }
        end
        api.nextId = api.nextId + 1
        return { status = 200, json = { ok = true, result = { message_id = api.nextId, chat = { id = req.form.chat_id }, date = 1764950400 } } }
    end
})

local tg = dofile(here .. "/init.lua")
local config = { botToken = TOKEN, chatId = "111222333", defaultParseMode = "HTML", enablePolling = true, pollingInterval = 5 }
tg.config = config
tg._init(config)

local function last() return api.calls[#api.calls] end

--------------------------------------------------------------------------------
-- Init
--------------------------------------------------------------------------------

check("getMe first, on api.telegram.org", api.calls[1].method == "getMe"
    and api.calls[1].url == "https://api.telegram.org/bot" .. TOKEN .. "/getMe")
check("ready with the bot name", tg:isReady() and tg:getBotUsername() == "madry_dom_bot")
check("polling starts", env.pollers.updates and env.pollers.updates.started)

--------------------------------------------------------------------------------
-- Sending
--------------------------------------------------------------------------------

local res, err
tg:send("Brama <b>otwarta</b>", nil, function(r, e) res, err = r, e end)
local c = last()
check("sendMessage by POST form", c.method == "sendMessage" and env.http[#env.http].method == "POST")
check("to the default chat, HTML", c.form.chat_id == "111222333" and c.form.parse_mode == "HTML"
    and c.form.text == "Brama <b>otwarta</b>")
check("loud and not a reply by default", c.form.disable_notification == nil and c.form.reply_to_message_id == nil)
check("the callback gets the message", res and res.message_id == api.nextId and err == nil)
local sent = env.emitsOf("telegram:sent")
check("sent event", #sent == 1 and sent[1].data.messageId == api.nextId)

tg:send("x", { chatId = "-1001234567890", parseMode = "MarkdownV2" })
check("chat and parse mode per message", last().form.chat_id == "-1001234567890" and last().form.parse_mode == "MarkdownV2")

tg:sendSilent("cicho")
check("silent", last().form.disable_notification == "true")

tg:reply({ chatId = 444, messageId = 77 }, "Zrobione")
check("reply to the message in its chat", last().form.chat_id == 444 and last().form.reply_to_message_id == 77)

tg:alert("ALARM!", "Ruch w strefie: Garaż")
check("alert is bold HTML", last().form.text == "<b>ALARM!</b>\nRuch w strefie: Garaż" and last().form.parse_mode == "HTML")
tg:error("Rekuperator: HTTP 401")
check("error is an alert", last().form.text == "<b>Error</b>\nRekuperator: HTTP 401")

tg:sendLocation(52.2297, 21.0122)
check("location as text", last().method == "sendLocation" and last().form.latitude == "52.2297"
    and last().form.longitude == "21.0122")
tg:sendPhoto("https://example.com/camera.jpg", { caption = "Kamera ogrodowa" })
check("photo with a caption", last().method == "sendPhoto" and last().form.photo == "https://example.com/camera.jpg"
    and last().form.caption == "Kamera ogrodowa")
tg:answerCallback("cbq-1", { text = "OK", showAlert = true })
check("answerCallbackQuery", last().method == "answerCallbackQuery" and last().form.callback_query_id == "cbq-1"
    and last().form.show_alert == "true")

local before = #api.calls
tg.config.chatId = nil
local noErr
tg:send("nikt", nil, function(_, e) noErr = e end)
check("no chat id: nothing sent, an error", #api.calls == before and noErr == "No chat ID")
tg:setChatId("987654321")
tg:send("teraz tu")
check("setChatId changes the default", last().form.chat_id == "987654321")

--------------------------------------------------------------------------------
-- Send errors
--------------------------------------------------------------------------------

env.clearEmits()
api.fail.sendMessage = { status = 400, json = { ok = false, error_code = 400, description = "Bad Request: chat not found" } }
local failRes, failErr
local sentBefore = tg:getStats().messagesSent
tg:send("x", nil, function(r, e) failRes, failErr = r, e end)
check("HTTP 400: an error to the callback", failRes == nil and failErr ~= nil)
check("HTTP 400: error event, not sent", #env.emitsOf("telegram:error") == 1 and #env.emitsOf("telegram:sent") == 0
    and tg:getStats().messagesSent == sentBefore)

api.fail.sendMessage = { status = 200, json = { ok = false, error_code = 403, description = "Forbidden: bot was blocked by the user" } }
tg:send("x", nil, function(_, e) failErr = e end)
check("ok=false: the description", failErr == "Forbidden: bot was blocked by the user"
    and tg:getLastError() == failErr)

api.fail.sendMessage = { err = "dial tcp: lookup api.telegram.org: no such host" }
tg:send("x", nil, function(_, e) failErr = e end)
check("offline: the network error", failErr == "dial tcp: lookup api.telegram.org: no such host")
api.fail.sendMessage = nil

--------------------------------------------------------------------------------
-- Polling
--------------------------------------------------------------------------------

env.clearEmits()
api.updates = {
    message(100, 111222333, "Dzień dobry"),
    message(101, 111222333, "/swiatlo salon on"),
    message(102, 111222333, "/start"),
    { update_id = 103, callback_query = { id = "cbq-9", from = { id = 111222333, first_name = "Tytus" },
        message = { message_id = 900, chat = { id = 111222333 } }, data = "brama:open" } },
}
local _, got = env.tick("updates")
local poll = env.http[#env.http]
check("getUpdates from offset 0", api.calls[#api.calls].method == "getUpdates" and poll.form.offset == 0
    and poll.form.timeout == 0)
check("only messages and callbacks", poll.form.allowed_updates == "message,callback_query")
check("the tick succeeds", got and got.err == nil)
local msgs = env.emitsOf("telegram:message")
check("each message emitted", #msgs == 3 and msgs[1].data.text == "Dzień dobry" and msgs[1].data.chatId == 111222333
    and msgs[1].data.from.username == "tytus" and msgs[1].data.messageId == 1000)
local cmds = env.emitsOf("telegram:command")
check("command with args", cmds[1] and cmds[1].data.command == "/swiatlo" and cmds[1].data.args == "salon on")
check("command without args", cmds[2] and cmds[2].data.command == "/start" and cmds[2].data.args == nil)
local cbs = env.emitsOf("telegram:callback")
check("inline button", #cbs == 1 and cbs[1].data.data == "brama:open" and cbs[1].data.callbackId == "cbq-9"
    and cbs[1].data.chatId == 111222333)
check("offset kept past the last update", env.kv.polling_offset == 104)
env.tick("updates")
check("the next poll asks from there", env.http[#env.http].form.offset == 104)
check("received count", tg:getStats().messagesReceived == 3)

env.clearEmits()
api.updates = { message(104, 555, "obcy"), message(105, 111222333, "swój") }
env.tick("updates")
check("any chat gets through: filtering is the module's", #env.emitsOf("telegram:message") == 2
    and env.emitsOf("telegram:message")[1].data.chatId == 555)

-- an update that breaks processing does not stop the batch
env.clearEmits()
api.updates = { message(106, 111222333, "/"), message(107, 111222333, "po") }
_, got = env.tick("updates")
check("a bad update does not stop the batch", got and got.err == nil and env.kv.polling_offset == 108
    and env.emitsOf("telegram:message")[#env.emitsOf("telegram:message")].data.text == "po")

env.clearEmits()
api.fail.getUpdates = { status = 502, json = nil }
_, got = env.tick("updates")
check("API down: the tick fails for the poller to back off", got and got.err == "HTTP 502")
check("API down: offset unchanged", env.kv.polling_offset == 108)
api.fail.getUpdates = { status = 409, json = { ok = false, error_code = 409,
    description = "Conflict: terminated by other getUpdates request" } }
_, got = env.tick("updates")
check("another bot instance: an error", got and got.err ~= nil and #env.emitsOf("telegram:error") == 2)
api.fail.getUpdates = nil
env.pollers.updates.onError("HTTP 502", {})
check("poller errors are a warning", env.log[#env.log] == "warn: Polling error: HTTP 502")

--------------------------------------------------------------------------------
-- The token
--------------------------------------------------------------------------------

local leaks = {}
local function scan(where, v, seen)
    seen = seen or {}
    if type(v) == "string" and v:find("ABCdefGHIjkl", 1, true) then leaks[#leaks + 1] = where end
    if type(v) == "table" and not seen[v] then
        seen[v] = true
        for k, x in pairs(v) do scan(where, k, seen) scan(where, x, seen) end
    end
end
scan("log", env.log)
scan("emits", env.emits)
scan("objects", env.objects)
scan("kv", env.kv)
scan("sensors", env.sensors)
check("the token is not in logs, events, objects or kv", #leaks == 0)
local allRedacted = true
for _, req in ipairs(env.http) do
    if not (req.log and req.log.redact == true) then allRedacted = false end
end
check("every request asks for a redacted log", allRedacted)

--------------------------------------------------------------------------------
-- Bugs found and fixed in 1.4.1
--------------------------------------------------------------------------------

-- The runtime turns a non-2xx answer into resp.err = "HTTP <status>"; with parseJson
-- "always" the JSON is still there, and Telegram's description wins.
api.fail.sendMessage = { status = 400, json = { ok = false, error_code = 400, description = "Bad Request: chat not found" } }
tg:send("x", nil, function(_, e) failErr = e end)
check("HTTP 400 gives Telegram's description", failErr == "Bad Request: chat not found")
api.fail.sendMessage = nil
tg:send("x")
check("a success clears the last error", tg:getLastError() == nil)

-- A network error carrying the URL does not carry the token on
env.clearEmits()
api.fail.sendMessage = { err = 'Post "https://api.telegram.org/bot' .. TOKEN .. '/sendMessage": EOF' }
tg:send("x", nil, function(_, e) failErr = e end)
check("the token is cut out of a network error", not failErr:find(TOKEN, 1, true)
    and failErr == 'Post "https://api.telegram.org/bot<token>/sendMessage": EOF'
    and not env.emitsOf("telegram:error")[1].data.error:find(TOKEN, 1, true))
api.fail.sendMessage = nil

-- 429: a send waits retry_after once, then goes through
env.clearEmits()
api.fail.sendMessage = { status = 429, json = { ok = false, error_code = 429,
    description = "Too Many Requests: retry after 3", parameters = { retry_after = 3 } } }
local rlRes, rlErr, rlCalls = nil, nil, 0
tg:send("za szybko", nil, function(r, e) rlCalls = rlCalls + 1; rlRes, rlErr = r, e end)
local timer = env.timers[next(env.timers)]
check("429: no error yet, a retry after retry_after", rlCalls == 0 and env.pendingTimers() == 1
    and timer.ms == 3000 and #env.emitsOf("telegram:error") == 0)
api.fail.sendMessage = nil
env.runTimers()
check("429: the retry sends it", rlCalls == 1 and rlRes and rlErr == nil and last().form.text == "za szybko"
    and #env.emitsOf("telegram:sent") == 1)

api.fail.sendMessage = { status = 429, json = { ok = false, error_code = 429,
    description = "Too Many Requests: retry after 3", parameters = { retry_after = 3 } } }
rlCalls = 0
tg:send("dalej za szybko", nil, function(_, e) rlCalls = rlCalls + 1; rlErr = e end)
env.runTimers()
check("429 twice: one retry, then the error", rlCalls == 1 and rlErr == "Too Many Requests: retry after 3"
    and env.pendingTimers() == 0 and env.emitsOf("telegram:error")[1].data.retryAfter == 3)

api.fail.sendMessage = { status = 429, json = { ok = false, error_code = 429,
    description = "Too Many Requests: retry after 3600", parameters = { retry_after = 3600 } } }
tg:send("ban", nil, function(_, e) rlErr = e end)
check("429 with a long ban: an error, no waiting", rlErr == "Too Many Requests: retry after 3600"
    and env.pendingTimers() == 0)
api.fail.sendMessage = nil

-- A command addressed to the bot in a group, /cmd@bot args, keeps its args
env.clearEmits()
api.updates = {
    message(200, -1001234567890, "/swiatlo@madry_dom_bot salon on", { chat = { id = -1001234567890, type = "group" } }),
    message(201, -1001234567890, "/start@Madry_Dom_Bot", { chat = { id = -1001234567890, type = "group" } }),
    message(202, -1001234567890, "/start@inny_bot", { chat = { id = -1001234567890, type = "group" } }),
}
env.tick("updates")
local gc = env.emitsOf("telegram:command")
check("/cmd@bot keeps its args", gc[1] and gc[1].data.command == "/swiatlo" and gc[1].data.args == "salon on")
check("/cmd@Bot without args", gc[2] and gc[2].data.command == "/start" and gc[2].data.args == nil)
check("/cmd@other_bot is not ours: a message only", #gc == 2 and #env.emitsOf("telegram:message") == 3)

-- A lone "/" is a message, not a command
env.clearEmits()
api.updates = { message(203, 111222333, "/") }
env.tick("updates")
check("a lone slash is still a message", #env.emitsOf("telegram:message") == 1
    and #env.emitsOf("telegram:command") == 0)

-- alert() escapes title and message; send() still takes HTML as it is
tg:alert("Czujnik", "CO2 < 800 & okno")
check("alert escapes the text", last().form.text == "<b>Czujnik</b>\nCO2 &lt; 800 &amp; okno")
tg:warning("a > b")
check("warning escapes too", last().form.text == "<b>Warning</b>\na &gt; b")

--------------------------------------------------------------------------------
-- Cleanup, restart, other configs
--------------------------------------------------------------------------------

tg._cleanup()
check("cleanup stops polling", env.pollers.updates.started == false)

local env2 = harness.install({
    http = function(req)
        if req.url:find("/getMe$") then return { status = 200, json = { ok = true, result = { username = "madry_dom_bot" } } } end
        return { status = 200, json = { ok = true, result = {} } }
    end
})
env2.kv.polling_offset = 5000
local tg2 = dofile(here .. "/init.lua")
tg2.config = { botToken = TOKEN, proxyUrl = "https://user:pass@proxy.example.com/telegram" }
tg2._init(tg2.config)
check("through the proxy", env2.http[1].url == "https://user:pass@proxy.example.com/telegram/bot" .. TOKEN .. "/getMe")
env2.tick("updates")
check("offset restored after a restart", env2.http[2].form.offset == 5000)

local env3 = harness.install({ http = function() return { status = 401, json = { ok = false, error_code = 401, description = "Unauthorized" } } end })
local tg3 = dofile(here .. "/init.lua")
tg3.config = { botToken = "123:wrong" }
tg3._init(tg3.config)
check("a wrong token: not ready, no polling", not tg3:isReady() and env3.pollers.updates == nil)

local env4 = harness.install()
local tg4 = dofile(here .. "/init.lua")
tg4.config = { botToken = "" }
tg4._init(tg4.config)
check("no token: nothing asked", #env4.http == 0 and env4.log[1] == "error: botToken is required")

local env5 = harness.install({ http = function() return { status = 200, json = { ok = true, result = { username = "b" } } } end })
local tg5 = dofile(here .. "/init.lua")
tg5.config = { botToken = TOKEN, enablePolling = false }
tg5._init(tg5.config)
check("polling off: send only", tg5:isReady() and env5.pollers.updates == nil)
tg5.config.chatId = "1"
tg5:send("bez formatu")
check("no defaultParseMode in config: HTML", env5.http[#env5.http].form.parse_mode == "HTML")

local env6 = harness.install({ http = function() return { status = 200, json = { ok = true, result = { username = "b" } } } end })
local tg6 = dofile(here .. "/init.lua")
tg6.config = { botToken = TOKEN, chatId = "1", defaultParseMode = "MarkdownV2", enablePolling = false }
tg6._init(tg6.config)
tg6:send("*x*")
check("defaultParseMode from config", env6.http[#env6.http].form.parse_mode == "MarkdownV2")

--------------------------------------------------------------------------------
-- Notification channel (vclu's Notify)
--------------------------------------------------------------------------------

local env7 = harness.install({ http = function(req)
    if req.url:find("/getMe$") then return { status = 200, json = { ok = true, result = { username = "b" } } } end
    if req.form and req.form.chat_id == "-1009" then return { status = 400, json = { ok = false, error_code = 400, description = "chat not found" } } end
    return { status = 200, json = { ok = true, result = { message_id = 1 } } }
end })
local tg7 = dofile(here .. "/init.lua")
local ch = env7.channels.telegram
check("offers a channel with a chat id address", ch and ch.label == "Telegram" and ch.address.label == "Chat id"
    and ("-100123"):match(ch.address.pattern) and not ("@kanal"):match(ch.address.pattern))
local ok, why = ch.send({ id = "n1", title = "Pralka", body = "Gotowe" }, "42")
check("not connected yet: false and why", ok == false and why == "bot not connected")
tg7.config = { botToken = TOKEN, chatId = "1", enablePolling = false }
tg7._init(tg7.config)
ok = ch.send({ id = "n2", title = "Brama <otwarta>", body = "A & B", priority = "high", link = "/d/brama" }, "42")
local sent = env7.http[#env7.http].form
check("sends to the person's chat, not the default one", ok == true and sent.chat_id == "42")
check("title bold, text escaped, no link without linkBase", sent.text == "<b>Brama &lt;otwarta&gt;</b>\nA &amp; B" and sent.parse_mode == "HTML")
tg7.config.linkBase = "http://192.168.1.10:8080/"
ch.send({ id = "n3", title = "Brama", link = "/d/brama" }, "42")
check("a link with linkBase", env7.http[#env7.http].form.text == '<b>Brama</b>\n<a href="http://192.168.1.10:8080/d/brama">Otwórz</a>')
tg7.config.linkBase = 'javascript:alert(1)"'
ch.send({ id = "n4", title = "Brama", link = "/d/brama" }, "42")
check("a linkBase that is not http(s) is left out", env7.http[#env7.http].form.text == "<b>Brama</b>")
ch.send({ id = "n5", title = "x" }, "-1009")
check("a Telegram refusal is logged with the notification's id", env7.log[#env7.log]:find("notification n5 not delivered: chat not found", 1, true) ~= nil)

os.exit(harness.report())
