--- Telegram Notifications Plugin for vCLU
-- Send and receive messages via Telegram Bot API
-- @module plugins.telegram

--------------------------------------------------------------------------------
-- PLUGIN REGISTRATION
--------------------------------------------------------------------------------

local telegram = Plugin:new("telegram", {
    name = "Telegram Notifications",
    version = "1.5.0",
    description = "Telegram Bot - send and receive messages"
})

--------------------------------------------------------------------------------
-- CONSTANTS
--------------------------------------------------------------------------------

local DEFAULT_API_BASE = "https://api.telegram.org/bot"
-- 429 retry_after up to this is waited out once; a longer flood ban is an error
local MAX_RETRY_AFTER = 60

--------------------------------------------------------------------------------
-- STATE
--------------------------------------------------------------------------------

local state = {
    ready = false,
    lastUpdate = 0,
    lastError = nil,
    botUsername = "",
    -- Stats
    messagesSent = 0,
    messagesReceived = 0,
    lastMessageTime = 0
}

local apiBase = DEFAULT_API_BASE
local pollingOffset = 0
local updatePoller = nil
local defaultParseMode = "HTML"

--------------------------------------------------------------------------------
-- HELPERS
--------------------------------------------------------------------------------

-- Network errors can carry the request URL, and with it the token
local function scrub(err)
    local token = telegram.config.botToken
    err = tostring(err)
    if token and token ~= "" then
        local i, j = err:find(token, 1, true)
        while i do
            err = err:sub(1, i - 1) .. "<token>" .. err:sub(j + 1)
            i, j = err:find(token, i + 7, true)
        end
    end
    return err
end

local function escapeHtml(s)
    s = tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
    return s
end

local function apiRequest(method, params, callback, retried)
    local url = apiBase .. telegram.config.botToken .. "/" .. method

    telegram:httpRequest({
        method = "POST",
        url = url,
        form = params,
        timeout = 10000,
        parseJson = "always",
        log = { redact = true }
    }, function(resp)
        -- A non-2xx answer still has Telegram's JSON: its description beats "HTTP <status>"
        local json = resp.json
        if resp.err and not (type(json) == "table" and json.ok == false) then
            local err = scrub(resp.err)
            state.lastError = err
            telegram:log("error", "API error: " .. err)
            telegram:emit("telegram:error", { error = err, method = method })
            if callback then callback(nil, err) end
            return
        end

        if type(json) ~= "table" then
            local err = "Invalid JSON response"
            state.lastError = err
            if callback then callback(nil, err) end
            return
        end

        if json.ok then
            state.lastError = nil
            if callback then callback(json.result, nil) end
            return
        end

        local err = json.description or resp.err or "Unknown error"
        -- Sends wait out a short 429 once; getUpdates leaves it to the poller's backoff
        local wait = tonumber(json.parameters and json.parameters.retry_after)
        if json.error_code == 429 and wait and wait <= MAX_RETRY_AFTER and not retried and method ~= "getUpdates" then
            telegram:log("warn", "Rate limited on " .. method .. ", retry in " .. wait .. "s")
            telegram:setTimeout(math.max(wait, 1) * 1000, function()
                apiRequest(method, params, callback, true)
            end)
            return
        end

        state.lastError = err
        telegram:log("error", "Telegram API: " .. err)
        telegram:emit("telegram:error", { error = err, method = method, retryAfter = wait })
        if callback then callback(nil, err) end
    end)
end

local function processUpdate(update)
    if update.message then
        local msg = update.message
        local data = {
            messageId = msg.message_id,
            chatId = msg.chat and msg.chat.id,
            chatType = msg.chat and msg.chat.type,
            from = {
                id = msg.from and msg.from.id,
                username = msg.from and msg.from.username,
                firstName = msg.from and msg.from.first_name,
                lastName = msg.from and msg.from.last_name,
                isBot = msg.from and msg.from.is_bot
            },
            text = msg.text,
            date = msg.date,
            replyTo = msg.reply_to_message and msg.reply_to_message.message_id
        }

        -- /cmd, /cmd args, /cmd@bot args; a lone "/" is just a message
        local command, bot, rest = (msg.text or ""):match("^(/[%w_]+)@?([%w_]*)(.*)$")
        local forUs = command and (bot == "" or state.botUsername == "" or bot:lower() == state.botUsername:lower())
        if forUs then
            data.command = command
            data.args = rest:match("^%s+(.-)%s*$")
            if data.args == "" then data.args = nil end

            telegram:log("debug", "Command: " .. command .. " from " .. (data.from.username or tostring(data.from.id)))
            telegram:emit("telegram:command", data)
        end

        state.messagesReceived = state.messagesReceived + 1
        telegram:log("debug", "Message from " .. (data.from.username or tostring(data.from.id)) .. ": " .. (msg.text or "[non-text]"):sub(1, 50))
        telegram:emit("telegram:message", data)
    end

    if update.callback_query then
        local cb = update.callback_query
        local data = {
            callbackId = cb.id,
            messageId = cb.message and cb.message.message_id,
            chatId = cb.message and cb.message.chat and cb.message.chat.id,
            from = {
                id = cb.from and cb.from.id,
                username = cb.from and cb.from.username,
                firstName = cb.from and cb.from.first_name
            },
            data = cb.data
        }

        telegram:log("debug", "Callback: " .. (cb.data or ""))
        telegram:emit("telegram:callback", data)
    end
end

--------------------------------------------------------------------------------
-- INITIALIZATION
--------------------------------------------------------------------------------

telegram:onInit(function(config)
    if not config.botToken or config.botToken == "" then
        telegram:log("error", "botToken is required")
        return
    end

    defaultParseMode = telegram:coerceString(config.defaultParseMode, "HTML")
    local enablePolling = telegram:coerceBool(config.enablePolling, true)
    local pollingInterval = telegram:coerceNumber(config.pollingInterval, 5)

    -- Restore polling offset from persistent storage
    pollingOffset = telegram:kvGet("polling_offset", 0)
    if pollingOffset > 0 then
        telegram:log("info", "Restored polling offset: " .. pollingOffset)
    end

    -- Setup proxy if configured
    if config.proxyUrl and config.proxyUrl ~= "" then
        local proxyBase = config.proxyUrl
        if not proxyBase:match("/$") then
            proxyBase = proxyBase .. "/"
        end
        if not proxyBase:match("/bot$") then
            proxyBase = proxyBase .. "bot"
        end
        apiBase = proxyBase
        telegram:logSafe("info", "Using proxy", { url = config.proxyUrl })
    else
        apiBase = DEFAULT_API_BASE
    end

    telegram:log("info", "Initializing" .. (config.chatId and (" with chat_id: " .. config.chatId) or ""))

    -- Test connection
    apiRequest("getMe", {}, function(result, err)
        if result then
            state.ready = true
            state.botUsername = result.username or ""
            telegram:log("info", "Bot connected: @" .. state.botUsername)

            -- Start polling if enabled
            if enablePolling then
                updatePoller = telegram:poller("updates", {
                    interval = pollingInterval * 1000,
                    immediate = true,
                    timeout = pollingInterval * 1000 + 5000,

                    onTick = function(done)
                        apiRequest("getUpdates", {
                            offset = pollingOffset,
                            timeout = 0,
                            allowed_updates = "message,callback_query"
                        }, function(updates, err)
                            if err then
                                done(nil, err)
                                return
                            end

                            if updates and #updates > 0 then
                                local prevOffset = pollingOffset
                                for _, update in ipairs(updates) do
                                    if update.update_id >= pollingOffset then
                                        pollingOffset = update.update_id + 1
                                    end
                                    local ok, procErr = pcall(processUpdate, update)
                                    if not ok then
                                        telegram:log("error", "Update processing error: " .. tostring(procErr))
                                    end
                                end
                                -- Persist offset if changed
                                if pollingOffset ~= prevOffset then
                                    telegram:kvSet("polling_offset", pollingOffset)
                                end
                            end

                            done()
                        end)
                    end,

                    onError = function(err, stats)
                        telegram:log("warn", "Polling error: " .. tostring(err))
                    end
                })

                updatePoller:start()
                telegram:log("info", "Polling started (interval: " .. pollingInterval .. "s)")
            end
        else
            telegram:log("error", "Failed to connect: " .. tostring(err))
        end
    end)
end)

telegram:onCleanup(function()
    if updatePoller then
        updatePoller:stop()
    end
    telegram:log("info", "Telegram plugin stopped")
end)

--------------------------------------------------------------------------------
-- PUBLIC API - SENDING
--------------------------------------------------------------------------------

function telegram:send(text, options, callback)
    options = options or {}

    local chatId = options.chatId or self.config.chatId
    if not chatId then
        telegram:log("error", "No chat ID specified")
        if callback then callback(nil, "No chat ID") end
        return
    end

    local params = {
        chat_id = chatId,
        text = text,
        parse_mode = options.parseMode or defaultParseMode,
        disable_notification = options.silent and "true" or nil,
        reply_to_message_id = options.replyTo
    }

    apiRequest("sendMessage", params, function(result, err)
        if result then
            state.messagesSent = state.messagesSent + 1
            state.lastMessageTime = os.time()
            telegram:log("debug", "Sent: " .. text:sub(1, 50))
            telegram:emit("telegram:sent", { text = text, messageId = result.message_id })
        end
        if callback then callback(result, err) end
    end)
end

--------------------------------------------------------------------------------
-- NOTIFICATION CHANNEL (vclu's Notify: the user routes people here, with their chat id)
--------------------------------------------------------------------------------

-- The notification as HTML: title in bold, body, and a link when linkBase is set
local function notificationText(msg)
    local text = "<b>" .. escapeHtml(msg.title) .. "</b>"
    if type(msg.body) == "string" and msg.body ~= "" then
        text = text .. "\n" .. escapeHtml(msg.body)
    end
    local base = telegram.config.linkBase
    if type(msg.link) == "string" and type(base) == "string" and base:match("^https?://[^%s\"'<>]+$") then
        local url = (base:gsub("/+$", "")) .. msg.link
        text = text .. '\n<a href="' .. escapeHtml(url) .. '">Otwórz</a>'
    end
    return text
end

telegram:notifyChannel("telegram", {
    label = "Telegram",
    address = { label = "Chat id", pattern = "^-?%d+$" },
    send = function(msg, chatId)
        if not state.ready then return false, "bot not connected" end
        telegram:send(notificationText(msg), { chatId = chatId, parseMode = "HTML" }, function(_, err)
            if err then telegram:log("warn", "notification " .. tostring(msg.id) .. " not delivered: " .. tostring(err)) end
        end)
        return true
    end,
})

function telegram:sendMessage(text, options, callback)
    self:send(text, options, callback)
end

function telegram:reply(originalMsg, text, callback)
    self:send(text, {
        chatId = originalMsg.chatId,
        replyTo = originalMsg.messageId
    }, callback)
end

function telegram:sendSilent(text, options, callback)
    options = options or {}
    options.silent = true
    self:send(text, options, callback)
end

function telegram:alert(title, message, callback)
    local text = "<b>" .. escapeHtml(title) .. "</b>\n" .. escapeHtml(message)
    self:send(text, { parseMode = "HTML" }, callback)
end

function telegram:warning(message, callback)
    self:alert("Warning", message, callback)
end

function telegram:error(message, callback)
    self:alert("Error", message, callback)
end

function telegram:success(message, callback)
    self:alert("Success", message, callback)
end

function telegram:sendPhoto(photoUrl, options, callback)
    options = options or {}

    local params = {
        chat_id = options.chatId or self.config.chatId,
        photo = photoUrl,
        caption = options.caption,
        parse_mode = options.parseMode or defaultParseMode
    }

    apiRequest("sendPhoto", params, function(result, err)
        if result then
            state.messagesSent = state.messagesSent + 1
            state.lastMessageTime = os.time()
            telegram:emit("telegram:sent", { type = "photo", messageId = result.message_id })
        end
        if callback then callback(result, err) end
    end)
end

function telegram:sendLocation(latitude, longitude, options, callback)
    options = options or {}

    local params = {
        chat_id = options.chatId or self.config.chatId,
        latitude = tostring(latitude),
        longitude = tostring(longitude)
    }

    apiRequest("sendLocation", params, function(result, err)
        if result then
            state.messagesSent = state.messagesSent + 1
            state.lastMessageTime = os.time()
        end
        if callback then callback(result, err) end
    end)
end

function telegram:sendDocument(documentUrl, options, callback)
    options = options or {}

    local params = {
        chat_id = options.chatId or self.config.chatId,
        document = documentUrl,
        caption = options.caption
    }

    apiRequest("sendDocument", params, callback)
end

function telegram:sendTyping(chatId, callback)
    local params = {
        chat_id = chatId or self.config.chatId,
        action = "typing"
    }
    apiRequest("sendChatAction", params, callback)
end

function telegram:answerCallback(callbackId, options, callback)
    options = options or {}

    local params = {
        callback_query_id = callbackId,
        text = options.text,
        show_alert = options.showAlert and "true" or nil
    }

    apiRequest("answerCallbackQuery", params, callback)
end

--------------------------------------------------------------------------------
-- PUBLIC API - POLLING CONTROL
--------------------------------------------------------------------------------

function telegram:startPolling()
    if updatePoller then
        updatePoller:start()
    end
end

function telegram:stopPolling()
    if updatePoller then
        updatePoller:stop()
    end
end

function telegram:isPolling()
    return updatePoller and updatePoller:stats().running or false
end

function telegram:setPollingInterval(seconds)
    if updatePoller then
        updatePoller:stop()
        -- Recreate poller with new interval would require re-init
        telegram:log("warn", "Changing interval requires plugin restart")
    end
end

--------------------------------------------------------------------------------
-- PUBLIC API - INFO
--------------------------------------------------------------------------------

function telegram:getMe(callback)
    apiRequest("getMe", {}, callback)
end

function telegram:isReady()
    return state.ready
end

function telegram:getLastError()
    return state.lastError
end

function telegram:getBotUsername()
    return state.botUsername
end

function telegram:getStats()
    return {
        ready = state.ready,
        messagesSent = state.messagesSent,
        messagesReceived = state.messagesReceived,
        lastMessageTime = state.lastMessageTime,
        lastError = state.lastError,
        pollingEnabled = self:isPolling(),
        botUsername = state.botUsername
    }
end

function telegram:setChatId(chatId)
    self.config.chatId = chatId
end

return telegram
