--[[
    Android dla vCLU

    Telefon, na którym vclu działa w Termuksie: bateria, ładowanie, sygnał
    zaniku zasilania, SMS i mowa (Termux:API).

    Użycie:
        local android = Plugin.getPlugin("@vclu/android")

        local tel = android:create({ id = "telefon", powerLossDelay = 120 })

        tel:battery()       -- % baterii
        tel:isCharging()    -- true / false
        tel:powerLost()     -- true po zaniku zasilania dłuższym niż powerLossDelay s
        tel:on("power_loss", function() android:sms("+48600100200", "Brak prądu") end)

        expose(tel:sensor("battery"), "number", { name = "Bateria telefonu", unit = "%" })
]]

--------------------------------------------------------------------------------
-- PLUGIN REGISTRATION
--------------------------------------------------------------------------------

local plugin = Plugin:new("android", {
    name = "Android",
    version = "0.1.0",
    description = "The phone vclu runs on: battery, power loss, SMS, speech"
})

local READ_S = 60          -- battery read interval
local FAST_S = 15          -- read interval while a power-loss countdown runs
local DEFAULT_DELAY_S = 120
local SMS_MAX = 160
local EVENTS = { power_loss = true, power_restored = true }
local SENSORS = { battery = true, charging = true, temperature = true, power_loss = true }

--------------------------------------------------------------------------------
-- PHONE CALLS
--------------------------------------------------------------------------------

-- Without the user's grant a phone call raises; cb gets the error instead, once.
local function guarded(cb, fn)
    local called = false
    local function once(a, b)
        if called then return end
        called = true
        cb(a, b)
    end
    local ok, err = pcall(fn, once)
    if not ok then once(nil, tostring(err)) end
end

-- Characters, not bytes: Polish letters are two bytes in UTF-8.
local function charCount(s)
    return #s - select(2, s:gsub("[\128-\191]", ""))
end

--------------------------------------------------------------------------------
-- PHONE CLASS
--------------------------------------------------------------------------------

-- Method table copied onto each instance. The plugin sandbox exposes no
-- setmetatable, so inheritance through __index is not available here.
local Phone = {}

function Phone:new(options)
    local obj = {
        _id = options.id or "telefon",
        _delay = math.max(10, plugin:coerceNumber(options.powerLossDelay, DEFAULT_DELAY_S)),
        _percentage = nil,
        _charging = nil,
        _plugged = nil,
        _temperature = nil,
        _lost = false,
        _chargerHeld = false,   -- the charger is switched off on purpose
        _lossTimer = nil,
        _fastTimer = nil,
        _lastError = nil,
        _lastUpdate = 0,
        _handlers = { power_loss = {}, power_restored = {} },
        _sensors = {},
        _poller = nil
    }
    for name, fn in pairs(Phone) do obj[name] = fn end

    local id = obj._id
    obj._sensors.battery = plugin:sensor(id .. "_battery", function() return obj._percentage end)
    obj._sensors.charging = plugin:sensor(id .. "_charging", function() return obj._charging end)
    obj._sensors.temperature = plugin:sensor(id .. "_temperature", function() return obj._temperature end)
    obj._sensors.power_loss = plugin:sensor(id .. "_power_loss", function() return obj._lost end)

    if options.polling ~= false then obj:_start() end
    return obj
end

function Phone:_notify()
    for _, s in pairs(self._sensors) do
        if s._notify then s:_notify() end
    end
end

function Phone:_fire(event)
    -- a copy: a handler may remove itself while it runs
    local list = {}
    for i, fn in ipairs(self._handlers[event]) do list[i] = fn end
    for _, fn in ipairs(list) do
        local ok, err = pcall(fn, self:getState())
        if not ok then plugin:log("error", "android " .. event .. " handler: " .. tostring(err)) end
    end
end

--- Reads the battery; done(err) after the state is updated.
function Phone:_read(done)
    guarded(function(info, err)
        if not info then
            if err ~= self._lastError then
                plugin:log("warn", "android " .. self._id .. ": battery: " .. tostring(err))
            end
            self._lastError = err or "no answer"
            if done then done(self._lastError) end
            return
        end
        self._lastError = nil
        self:_apply(info)
        if done then done() end
    end, function(cb) plugin:phone():battery(cb) end)
end

function Phone:_apply(info)
    local was = self._charging
    self._percentage = tonumber(info.percentage)
    self._charging = info.charging == true
    self._plugged = info.plugged
    local t = tonumber(info.temperature)
    self._temperature = t and math.floor(t * 10 + 0.5) / 10 or nil
    self._lastUpdate = os.time()

    if self._charging then
        self:_cancelCountdown()
        if self._lost then
            self._lost = false
            plugin:log("info", "android " .. self._id .. ": power is back")
            self:_notify()
            self:_fire("power_restored")
        end
    elseif was == true and not self._chargerHeld then
        self:_startCountdown()
    end
    self:_notify()
end

-- Charging stopped: a power loss once it stays off for the delay.
function Phone:_startCountdown()
    if self._lossTimer or self._lost then return end
    self._lossTimer = plugin:setTimeout(self._delay * 1000, function()
        self._lossTimer = nil
        self:_stopFast()
        self:_read(function()
            if self._charging ~= false or self._chargerHeld or self._lost or self._lossTimer then return end
            self._lost = true
            plugin:log("warn", "android " .. self._id .. ": power loss, not charging for " .. self._delay .. " s")
            self:_notify()
            self:_fire("power_loss")
        end)
    end)
    self:_scheduleFast()
end

-- Faster reads only while the countdown runs, to see charging come back.
function Phone:_scheduleFast()
    self._fastTimer = plugin:setTimeout(FAST_S * 1000, function()
        self._fastTimer = nil
        if not self._lossTimer then return end
        self:_read(function()
            if self._lossTimer and not self._fastTimer then self:_scheduleFast() end
        end)
    end)
end

function Phone:_stopFast()
    if self._fastTimer then
        plugin:clearTimer(self._fastTimer)
        self._fastTimer = nil
    end
end

function Phone:_cancelCountdown()
    if self._lossTimer then
        plugin:clearTimer(self._lossTimer)
        self._lossTimer = nil
    end
    self:_stopFast()
end

function Phone:_start()
    if self._poller then return end
    self._poller = plugin:poller("android_" .. self._id, {
        interval = READ_S * 1000,
        immediate = true,
        timeout = 20000,
        onTick = function(done)
            self:_read(function(err)
                if err then done(nil, err) else done() end
            end)
        end
    })
    self._poller:start()
end

function Phone:_stop()
    if self._poller then
        self._poller:stop()
        self._poller = nil
    end
    self:_cancelCountdown()
end

--------------------------------------------------------------------------------
-- PUBLIC API
--------------------------------------------------------------------------------

function Phone:battery() return self._percentage end
function Phone:isCharging() return self._charging end
function Phone:temperature() return self._temperature end
function Phone:powerLost() return self._lost end
function Phone:getId() return self._id end

--- The charger is switched off on purpose (a charge limit): no power-loss countdown.
-- chargerOff(false) expects charging back within the delay, or it is a power loss.
function Phone:chargerOff(off)
    self._chargerHeld = off == true
    if self._chargerHeld then
        self:_cancelCountdown()
    elseif self._charging == false and not self._lost then
        self:_startCountdown()
    end
    return self
end

--- Sensor for expose(): "battery", "charging", "temperature" or "power_loss".
function Phone:sensor(name)
    if not SENSORS[name] then error("android: unknown sensor '" .. tostring(name) .. "'") end
    return self._sensors[name]
end

--- Calls fn(state) on "power_loss" or "power_restored"; returns a function that removes it.
function Phone:on(event, fn)
    if not EVENTS[event] then error("android: unknown event '" .. tostring(event) .. "'") end
    if type(fn) ~= "function" then error("android: on() needs a function") end
    local list = self._handlers[event]
    list[#list + 1] = fn
    return function()
        for i, f in ipairs(list) do
            if f == fn then
                table.remove(list, i)
                return
            end
        end
    end
end

function Phone:refresh()
    if self._poller then self._poller:poll() end
end

function Phone:getState()
    return {
        id = self._id,
        battery = self._percentage,
        charging = self._charging,
        plugged = self._plugged,
        temperature = self._temperature,
        powerLoss = self._lost,
        chargerOff = self._chargerHeld,
        countdown = self._lossTimer ~= nil,
        lastUpdate = self._lastUpdate,
        lastError = self._lastError
    }
end

--------------------------------------------------------------------------------
-- SMS AND SPEECH
--------------------------------------------------------------------------------

--- Sends an SMS; nil, err at once for a bad number or text, cb(ok, err) when sent.
function plugin:sms(number, text, cb)
    -- new locals: reassigning a parameter from gsub breaks gopher-lua
    local num = (tostring(number or ""):gsub("[%s%-]", ""))
    if not num:match("^%+?%d+$") or #num < 3 or #num > 16 then
        return nil, "numer telefonu to cyfry, np. +48600100200"
    end
    local body = tostring(text or "")
    if body:match("^%s*$") then return nil, "pusta treść SMS-a" end
    if charCount(body) > SMS_MAX then return nil, "SMS ma najwyżej " .. SMS_MAX .. " znaków" end
    guarded(function(ok, err)
        if ok then
            plugin:log("info", "SMS sent to " .. num)
        else
            plugin:log("warn", "SMS to " .. num .. ": " .. tostring(err))
        end
        if type(cb) == "function" then cb(ok, err) end
    end, function(done) plugin:phone():sms(num, body, done) end)
    return true
end

--- Says text aloud; cb(ok, err) when done.
function plugin:speak(text, cb)
    local body = tostring(text or "")
    if body:match("^%s*$") then return nil, "nie ma czego powiedzieć" end
    guarded(function(ok, err)
        if not ok then plugin:log("warn", "speak: " .. tostring(err)) end
        if type(cb) == "function" then cb(ok, err) end
    end, function(done) plugin:phone():speak(body, done) end)
    return true
end

-- plugin.json "actions" declares them; sms asks for confirmation
plugin:action("sms", function(p)
    local ok, err = plugin:sms(p.number, p.text)
    if not ok then return nil, err end
    return { text = "Wysyłam SMS do " .. tostring(p.number) .. "." }
end)

plugin:action("speak", function(p)
    local ok, err = plugin:speak(p.text)
    if not ok then return nil, err end
    return { text = "Mówię." }
end)

--------------------------------------------------------------------------------
-- PLUGIN FACTORY
--------------------------------------------------------------------------------

local phones = {}

plugin:onInit(function()
    plugin:log("info", "Android factory ready")
end)

plugin:onCleanup(function()
    for _, p in ipairs(phones) do p:_stop() end
    phones = {}
    plugin:log("info", "Android cleanup")
end)

--- Creates the phone's devices.
-- @param options table { id = "telefon", powerLossDelay = 120 (s), polling = true }
function plugin:create(options)
    options = type(options) == "table" and options or {}
    local id = options.id or "telefon"
    for _, p in ipairs(phones) do
        if p._id == id then
            plugin:log("error", "android: duplicate id '" .. id .. "', returning the existing one")
            return p
        end
    end
    local p = Phone:new(options)
    phones[#phones + 1] = p
    plugin:log("info", "Created: " .. id .. ", power loss after " .. p._delay .. " s")
    return p
end

function plugin:getInstances()
    return phones
end

return plugin
