--[[
    Skylight Hyperbar for vclu: aquarium lamps over the HTTP API the SLcontrol app uses.

        local skylight = Plugin.getPlugin("@vclu/skylight")
        local lamp = skylight:create({ id = "akwarium", ip = "192.168.1.60", name = "Akwarium" })

        lamp:auto()              -- run the schedule stored in the lamp
        lamp:manual("B5", 60)    -- colour of the SLcontrol palette, brightness in %
        lamp:off()
        expose(lamp, "dimmer", { path = "skylight.akwarium", name = "Akwarium", area = "Salon" })

    On a dashboard, with the colour palette and the day's schedule:

        :widget("skylight.lamp", "akwarium", "Akwarium", { lamp = "akwarium" })

    The schedule stored in the lamp is only read, never written.

    Protocol and colour table after (both MIT):
      https://github.com/b3cksy/skylight-local            (c) 2026 b3cksy
      https://github.com/witold-gren/home-assistant-skylight-lamp (c) 2026 Witold Greń
]]

local plugin = Plugin:new("skylight", {
    name = "Skylight Hyperbar",
    version = "0.1.0",
    description = "Skylight Hyperbar aquarium lamps over their local HTTP API"
})
-- plugin:widget came with vclu 1.15
if type(plugin.widget) ~= "function" then
    error("@vclu/skylight needs vclu 1.15 or newer", 0)
end

local MODES = { [0] = "off", [1] = "auto", [2] = "manual", [3] = "demo" }
local SETTLE_MS = 500 -- from a command to reading its effect

-- Share of the four LED channels in each colour, A1..A10, B1..B10, ... F10 (index 0..59)
local COLOURS = {
    { 1, 0, 0, .15 }, { 1, .25, 0, .3 }, { 1, .5, 0, .5 }, { 1, .88, 0, .78 }, { 1, 1, 0, .7 },
    { .95, .95, 0, .95 }, { 1, .35, 0, 1 }, { .75, 0, 0, 1 }, { .2, .2, .05, 1 }, { .2, 0, .1, 1 },
    { 1, .5, 0, .1 }, { 1, .5, 0, .2 }, { 1, 1, 0, .35 }, { 1, 1, .1, .7 }, { .93, .93, .2, .9 },
    { .9, .9, .38, .92 }, { .8, .44, .38, 1 }, { .5, .25, .35, 1 }, { .25, .1, .35, 1 }, { .15, .05, .35, 1 },
    { 1, 1, 0, .05 }, { 1, 1, 0, .1 }, { 1, 1, 0, .2 }, { 1, 1, .3, .5 }, { .9, .9, .52, .72 },
    { .9, .9, .48, .78 }, { .65, .65, .78, .93 }, { .4, .4, .75, .9 }, { .2, .2, .75, .9 }, { .08, .08, .75, .9 },
    { 1, 1, .05, 0 }, { 1, 1, .1, 0 }, { 1, 1, .2, 0 }, { 1, 1, .42, .22 }, { .9, .9, .66, .46 },
    { .9, .9, .69, .44 }, { .6, .6, .91, .76 }, { .4, .4, .9, .75 }, { .2, .2, .9, .75 }, { .08, .08, .95, .75 },
    { .5, 1, 0, 0 }, { .5, 1, .2, 0 }, { 1, 1, .35, 0 }, { 1, 1, .48, .05 }, { .85, .85, .8, .2 },
    { .8, .8, .85, .3 }, { .4, .8, .9, .35 }, { .25, .5, .9, .35 }, { .1, .25, .9, .35 }, { .05, .1, .9, .35 },
    { 0, 1, 0, 0 }, { .25, 1, .3, 0 }, { .5, 1, .5, 0 }, { .65, 1, .6, 0 }, { .85, .85, .85, 0 },
    { .75, .75, .9, .15 }, { .35, .9, .9, 0 }, { 0, .75, .9, 0 }, { 0, .35, .9, 0 }, { 0, .1, .9, 0 },
}

-- How SLcontrol shows each colour (sRGB), same order
local HEX = {
    "#b7c5ff", "#c5d8ff", "#d1e8ff", "#e1f6ff", "#effff6", "#e9ffe5", "#e8ffd1", "#e6ffc1", "#e3ff89", "#cfff21",
    "#bab7ff", "#c5c9ff", "#d1d8ff", "#e5ecff", "#ffffff", "#fbffeb", "#f9ffd5", "#fbffc1", "#fcff89", "#e7ff01",
    "#bba3ff", "#cac1ff", "#d8d1ff", "#eee5ff", "#fff3fc", "#fff5eb", "#fff9c9", "#fff2c1", "#fff189", "#ffff00",
    "#ca8fff", "#cdb7ff", "#dec5ff", "#f2ddff", "#ffe7f9", "#ffede2", "#ffeac9", "#ffe4c1", "#ffe389", "#ffed01",
    "#d881ff", "#d5abff", "#e4bdff", "#f5d1ff", "#ffd8ff", "#ffe1eb", "#ffd9d1", "#ffd5cd", "#ffd69f", "#ffd501",
    "#e164ff", "#e696ff", "#f5b4ff", "#ffc3ff", "#ffcdff", "#ffd1f5", "#ffc9e3", "#ffc5d8", "#ffc6af", "#ffc000",
}

--------------------------------------------------------------------------------
-- Parsing
--------------------------------------------------------------------------------

local function colourIndex(c)
    if type(c) == "string" then
        local row, col = c:upper():match("^([A-F])(%d%d?)$")
        col = tonumber(col)
        if row and col >= 1 and col <= 10 then return (row:byte() - 65) * 10 + col - 1 end
        return nil
    end
    if type(c) == "number" and c % 1 == 0 and COLOURS[c + 1] then return c end
    return nil
end

local function colourName(i)
    if not i or not COLOURS[i + 1] then return nil end
    return string.char(65 + math.floor(i / 10)) .. (i % 10 + 1)
end

local function trim(s) return tostring(s or ""):match("^%s*(.-)%s*$") end

-- Exactly `count` numbers separated by tabs, or nil. The lamp answers a command it does
-- not know with its previous answer, so the shape is always checked.
local function numbers(body, count)
    local out = {}
    local line = trim(body) .. "\t"
    for field in line:gmatch("([^\t]*)\t") do
        local n = tonumber(field)
        if not n then return nil end
        out[#out + 1] = n
    end
    if #out ~= count then return nil end
    return out
end

-- Text sent as hex of UTF-16LE
local function decodeText(hex)
    if #hex % 4 ~= 0 or hex:find("%X") then return hex end
    local out = {}
    for lo, hi in hex:gmatch("(%x%x)(%x%x)") do
        local c = tonumber(hi .. lo, 16)
        if c == 0 then break end
        if c < 0x80 then
            out[#out + 1] = string.char(c)
        elseif c < 0x800 then
            out[#out + 1] = string.char(0xC0 + math.floor(c / 64), 0x80 + c % 64)
        else
            out[#out + 1] = string.char(0xE0 + math.floor(c / 4096), 0x80 + math.floor(c / 64) % 64, 0x80 + c % 64)
        end
    end
    return table.concat(out)
end

local function parseInfo(body)
    local name, model, mac = tostring(body):match("^[\r\n]*(%x*)\t(%x+)\t(%x+)") -- the name may be empty
    if not mac or #mac ~= 12 then return nil end
    return { name = decodeText(name), model = decodeText(model), mac = mac:upper() }
end

local function parseMode(body)
    local f = numbers(body, 4)
    return f and MODES[f[1]]
end

local function parseLed(body)
    local f = numbers(body, 8)
    if not f or f[8] <= 0 then return nil end
    local channels = {}
    for i = 1, 4 do channels[i] = math.floor(f[i + 1] * 1000 / f[8] + 0.5) / 10 end
    return { channels = channels, brightness = f[6], colour = f[7] }
end

-- Seconds since midnight; false when the lamp does not know the time (after a power cut)
local function parseClock(body)
    local f = numbers(body, 7)
    if not f then return nil end
    if f[2] < 2020 then return false end
    return f[5] * 3600 + f[6] * 60 + f[7]
end

-- "h;m;s;colour;brightness:" for each point; an empty schedule is an empty list
local function parseSchedule(body)
    body = trim(body)
    local points = {}
    if body == "" then return points end
    for item in body:gmatch("([^:]+)") do
        local h, m, s, c, b = item:match("^(%d+);(%d+);(%d+);(%d+);([%d%.]+)$")
        if not h then return nil end
        points[#points + 1] = { time = h * 3600 + m * 60 + s, colour = tonumber(c), brightness = tonumber(b) }
    end
    table.sort(points, function(a, b2) return a.time < b2.time end)
    return points
end

-- Brightness the schedule asks for at `now`, and the colour of the nearer point
local function scheduleAt(points, now)
    if not points or #points == 0 or not now then return nil end
    local prev = points[1]
    if now <= prev.time then return prev.brightness, prev.colour end
    for i = 2, #points do
        local nxt = points[i]
        if now < nxt.time then
            local part = (now - prev.time) / (nxt.time - prev.time)
            return prev.brightness + (nxt.brightness - prev.brightness) * part,
                part < 0.5 and prev.colour or nxt.colour
        end
        prev = nxt
    end
    return prev.brightness, prev.colour
end

local function level(n)
    n = math.floor(math.max(0, math.min(100, n)) * 100 + 0.5) / 100
    return (string.format("%.2f", n):gsub("0+$", ""):gsub("%.$", ""))
end

local function manualQuery(colour, brightness)
    local c = COLOURS[colour + 1]
    return "ctrl=74" .. level(c[1] * brightness) .. "h" .. level(c[2] * brightness) .. "i"
        .. level(c[3] * brightness) .. "j" .. level(c[4] * brightness) .. "k" .. colour .. "l" .. level(brightness) .. "m"
end

--------------------------------------------------------------------------------
-- Lamp. The sandbox has no setmetatable: methods are copied onto each instance.
--------------------------------------------------------------------------------

local Lamp = {}

function Lamp:_get(query, cb)
    plugin:httpRequest({
        url = "http://" .. self._ip .. "/scheduleSettings?" .. query,
        timeout = 5000,
        parseJson = "never",
        retry = { attempts = 2, backoff = 500 }, -- its Wi-Fi power saving drops a packet now and then
    }, function(resp)
        if resp.err then cb(nil, resp.err) else cb(resp.body or "") end
    end)
end

-- The lamp handles one request at a time: jobs run one after another
function Lamp:_enqueue(job)
    self._jobs[#self._jobs + 1] = job
    if not self._busy then self:_nextJob() end
end

function Lamp:_nextJob()
    local job = table.remove(self._jobs, 1)
    if not job then self._busy = false return end
    self._busy = true
    local ended = false
    job(function()
        if ended then return end
        ended = true
        self:_nextJob()
    end)
end

function Lamp:_fail(err, cb)
    self._online = false
    self._lastError = err
    cb(nil, err)
end

-- Ask for one thing and parse it
function Lamp:_ask(query, parse, cb)
    self:_get(query, function(body, err)
        if not body then cb(nil, err) return end
        local value = parse(body)
        if value == nil then cb(nil, "unexpected answer to " .. query) return end
        cb(value)
    end)
end

function Lamp:_read(cb)
    local function fail(err) self:_fail(err, cb) end
    local function readState()
        self:_ask("ctrl=g30", parseMode, function(mode, err)
            if not mode then fail(err) return end
            self:_ask("ctrl=g2", parseLed, function(led, err2)
                if not led then fail(err2) return end
                self:_ask("ctrl=g31", parseSchedule, function(points, err3)
                    if not points then fail(err3) return end
                    self:_ask("ctrl=g1", parseClock, function(now, err4)
                        if now == nil then fail(err4) return end
                        self:_apply(mode, led, points, now)
                        cb(self:getState())
                    end)
                end)
            end)
        end)
    end
    if self._info then readState() return end
    self:_ask("ctrl=g0", parseInfo, function(info, err)
        if not info then fail(err) return end
        self._info = info
        plugin:log("info", self._name .. ": " .. info.model .. " @ " .. self._ip)
        readState()
    end)
end

function Lamp:_apply(mode, led, points, now)
    self._online = true
    self._lastError = nil
    self._mode = mode
    self._channels = led.channels
    self._schedule = points
    self._clock = now or nil
    self._refused = false
    if led.brightness > 0 then self._lastBrightness = math.min(100, led.brightness) end
    local planned, plannedColour = scheduleAt(points, now)
    self._plannedColour = plannedColour
    local brightness
    local colour
    if mode == "off" then brightness = 0 end
    if mode == "manual" then
        brightness = led.brightness
        colour = led.colour
        self._manualColour = led.colour
    elseif mode == "auto" then
        brightness = planned
        colour = plannedColour
    end
    if not brightness then -- demo, or a schedule without the time: what the channels give
        brightness = 0
        for _, c in ipairs(led.channels) do brightness = math.max(brightness, c) end
    end
    self._colour = colour
    self._readLevel = math.floor(brightness + 0.5)
    if not self._waiting then self:_setLevel(self._readLevel) end
    -- a switch to manual that broke off half way left the schedule stopped
    if self._restore and not self._waiting and not self._busyCommand then
        if mode == "off" then self:auto() else self:_setRestore(false) end
    end
end

-- Kept over a reload: the schedule was stopped only to change to manual
function Lamp:_setRestore(on)
    if self._restore == on then return end
    self._restore = on
    if on then plugin:kvSet("restore:" .. self._id, true) else plugin:kvDelete("restore:" .. self._id) end
end

function Lamp:_setLevel(v)
    local old = self._level
    if v == old then return end
    self._level = v
    self._seeded = true
    -- a copy: a callback may unsubscribe itself
    local cbs = {}
    for i, cb in ipairs(self._cbs) do cbs[i] = cb end
    for _, cb in ipairs(cbs) do
        local ok, err = pcall(cb, v / 100, (old or 0) / 100)
        if not ok then plugin:log("warn", self._name .. ": onChange: " .. tostring(err)) end
    end
end

-- Runs send(done(err)), then reads the lamp and compares it with took(mode, level, colour). Only the
-- newest waiting command goes out, so a dragged slider does not queue up.
-- target { mode, brightness, colour }: shown on the dashboard until the lamp is read again.
function Lamp:_command(name, target, send, took, cb)
    cb = cb or function() end
    self._target = target
    self._refused = false
    local waiting = self._waiting
    self._waiting = { name = name, send = send, took = took, cb = cb }
    if waiting then
        waiting.cb(nil, "replaced by a newer command")
    else
        self:_enqueue(function(done) self:_runCommand(done) end)
    end
    -- reported at once, so an opposite command right after is not taken for a repeat
    if self._seeded and self._target == target then self:_setLevel(target.brightness) end
end

function Lamp:_runCommand(done)
    local cmd = self._waiting
    self._waiting = nil
    self._busyCommand = true
    local function finish(state, err, refused)
        self._busyCommand = false
        if not self._waiting then
            if err then self._manualAt = nil end
            self._target = nil
            self._refused = refused == true
            if err and self._readLevel then self:_setLevel(self._readLevel) end
        end
        if err then plugin:log("warn", self._name .. ": " .. cmd.name .. ": " .. tostring(err)) end
        -- the schedule stopped half way: look soon, the reading puts it back
        if err and self._restore then plugin:setTimeout(3000, function() self:refresh() end) end
        done()
        cmd.cb(state, err)
    end
    cmd.send(function(err)
        if err then self:_fail(err, finish) return end
        plugin:setTimeout(SETTLE_MS, function()
            self:_read(function(state, readErr)
                if state and not cmd.took(self._mode, self._readLevel, self._colour) then
                    finish(nil, "the lamp did not take the command (mode " .. tostring(state.mode) .. ")", true)
                else
                    finish(state, readErr)
                end
            end)
        end)
    end)
end

--- Run the schedule stored in the lamp.
function Lamp:auto(cb)
    local brightness, colour = scheduleAt(self._schedule, self._clock)
    local target = { mode = "auto", brightness = math.floor((brightness or 0) + 0.5), colour = colour }
    self:_command("auto", target, function(done)
        self:_get("params=a", function(_, err)
            if not err then self:_setRestore(false) end
            done(err)
        end)
    end, function(mode) return mode == "auto" end, cb)
end

--- Off, until auto() or manual(): the schedule does not run meanwhile.
function Lamp:off(cb)
    self._manualAt = nil
    self:_command("off", { mode = "off", brightness = 0 }, function(done)
        self:_setRestore(false)
        self:_get("params=9", function(_, err) done(err) end)
    end, function(mode) return mode == "off" end, cb)
end

--- Manual colour ("A1".."F10" or 0..59) and brightness 0-100 %; nil keeps the current one.
function Lamp:manual(colour, brightness, cb)
    local index = colourIndex(colour == nil and self:_currentColour() or colour)
    if not index then error("skylight: colour is \"A1\" to \"F10\" or 0 to 59", 2) end
    if brightness == nil then
        local _, shown = self:_shown()
        brightness = shown > 0 and shown or self._lastBrightness or 50
    end
    brightness = tonumber(brightness)
    if not brightness or brightness ~= brightness then error("skylight: brightness is 0 to 100", 2) end
    brightness = math.floor(math.max(0, math.min(100, brightness)) + 0.5)
    if brightness == 0 then self:off(cb) return end

    self._manualColour = index
    self._manualAt = os.time()
    local query = manualQuery(index, brightness)
    self:_command("manual " .. colourName(index) .. " " .. brightness .. "%",
        { mode = "manual", brightness = brightness, colour = index }, function(done)
        if self._mode == "manual" then
            self:_get(query, function(_, err) done(err) end)
            return
        end
        -- the schedule is stopped first; if the change breaks off, a later reading puts it back
        if self._mode == "auto" then self:_setRestore(true) end
        self:_get("params=9", function(_, err)
            if err then done(err) return end
            self:_get(query, function(_, err2)
                if not err2 then self:_setRestore(false) end
                done(err2)
            end)
        end)
    end, function(mode, readLevel, readColour)
        return mode == "manual" and readColour == index and readLevel == brightness
    end, cb)
end

-- Mode, brightness and colour index: of the command on its way, else as last read
function Lamp:_shown()
    local t = self._target
    if t then return t.mode, t.brightness, t.colour end
    return self._mode, self._level or 0, self._colour
end

function Lamp:_currentColour()
    if self._target and self._target.colour then return self._target.colour end
    if self._mode == "auto" then return self._plannedColour or self._manualColour or 14 end
    return self._manualColour or self._plannedColour or 14 -- 14 = B5, neutral white
end

function Lamp:setColour(colour, cb) self:manual(colour, nil, cb) end

function Lamp:refresh(cb)
    self:_enqueue(function(done)
        self:_read(function(state, err)
            done()
            if cb then cb(state, err) end
        end)
    end)
end

-- What expose() and the dashboard use: a dimmer, value 0..1
function Lamp:getValue() return (self._level or 0) / 100 end
function Lamp:get() return self:getValue() end
function Lamp:setValue(v) self:setBrightness((tonumber(v) or 0) * 100) end
function Lamp:set(_, v) self:setValue(v) end
function Lamp:getBrightness() return self._level or 0 end
function Lamp:setBrightness(percent) self:manual(nil, tonumber(percent) or 0) end
function Lamp:isOn() return (self._level or 0) > 0 end
function Lamp:switchOff() self:off() end

--- On is the schedule. Apple Home and Home Assistant send "on" together with a
-- brightness: that one stays.
function Lamp:switchOn()
    if self._manualAt and os.time() - self._manualAt <= 2 then return end
    self:auto()
end

function Lamp:toggle()
    local _, brightness = self:_shown()
    if brightness > 0 then self:switchOff() else self:switchOn() end
end

function Lamp:onChange(cb)
    local cbs = self._cbs
    cbs[#cbs + 1] = cb
    return function()
        for i, c in ipairs(cbs) do
            if c == cb then table.remove(cbs, i) return end
        end
    end
end

function Lamp:getId() return self._id end
function Lamp:getMode() return self._mode end
function Lamp:getColour() return colourName(self._colour) end
function Lamp:isOnline() return self._online end

function Lamp:getState()
    local info = self._info or {}
    local schedule = {}
    for i, p in ipairs(self._schedule or {}) do
        schedule[i] = {
            time = string.format("%02d:%02d", math.floor(p.time / 3600), math.floor(p.time / 60) % 60),
            colour = colourName(p.colour), brightness = p.brightness
        }
    end
    return {
        id = self._id, name = self._name, ip = self._ip, model = info.model, mac = info.mac,
        mode = self._mode, brightness = self._level, colour = colourName(self._colour),
        hex = HEX[(self._colour or -1) + 1], -- the colour as SLcontrol shows it
        channels = self._channels, schedule = schedule,
        online = self._online, lastError = self._lastError
    }
end

--------------------------------------------------------------------------------
-- Factory
--------------------------------------------------------------------------------

local lamps = {}

plugin:onInit(function() end)

plugin:onCleanup(function()
    for _, lamp in ipairs(lamps) do lamp._poller:stop() end
    lamps = {}
end)

--- A lamp: { id, ip, name, pollInterval = 30 (s) }, or just its ip.
function plugin:create(options)
    if type(options) == "string" then options = { ip = options } end
    options = options or {}
    if type(options.ip) ~= "string" or options.ip == "" then error("skylight:create needs ip", 2) end
    local id = options.id or options.ip
    for _, l in ipairs(lamps) do
        if l._id == id then
            plugin:log("error", "duplicate id '" .. id .. "', returning the existing lamp")
            return l
        end
    end

    local lamp = {
        _id = id, _ip = options.ip, _name = options.name or id,
        _restore = plugin:kvGet("restore:" .. id, false) == true,
        _online = false, _seeded = false, _busy = false, _jobs = {}, _cbs = {}
    }
    for name, fn in pairs(Lamp) do lamp[name] = fn end
    lamps[#lamps + 1] = lamp

    lamp._poller = plugin:poller("skylight_" .. id, {
        interval = math.max(5, tonumber(options.pollInterval) or 30) * 1000,
        immediate = true,
        timeout = 60000,
        onTick = function(done) lamp:refresh(function(_, err) done(nil, err) end) end,
        onError = function(err)
            plugin:log("warn", lamp._name .. ": no answer (" .. tostring(err) .. ")")
        end
    })
    lamp._poller:start()
    return lamp
end

function plugin:getLamps() return lamps end

--------------------------------------------------------------------------------
-- Dashboard widget: modes, palette, brightness and the day, laid out as in SLcontrol
--------------------------------------------------------------------------------

local W, H = 400, 548
local PAL = { x = 24, y = 112, w = 36.8, h = 32 }          -- palette cells
local TRACK = { x = 62, y = 346, w = 276, h = 14 }         -- brightness
local DAY = { x = 40, y = 412, w = 340, h = 104 }          -- schedule chart
local MAX_POINTS = 30 -- of the schedule on the chart
local STEPS = 8       -- colours along one line of the chart

local function lampOf(o)
    for _, l in ipairs(lamps) do
        if l._id == o.lamp then return l end
    end
    error("no lamp \"" .. tostring(o.lamp) .. "\": create it with skylight:create({ id = ... }) above the dashboard", 0)
end

local function when(key, value, a, b)
    return Draw.bind(key, { map = { [value] = a, ["else"] = b } })
end

local function mixHex(a, b, k)
    local out = "#"
    for i = 2, 6, 2 do
        local x = tonumber(a:sub(i, i + 1), 16)
        local y = tonumber(b:sub(i, i + 1), 16)
        out = out .. string.format("%02x", math.floor(x + (y - x) * k + 0.5))
    end
    return out
end

local function chartX(time) return DAY.w * time / 86400 end
local function chartY(brightness) return DAY.h * (1 - math.max(0, math.min(100, brightness)) / 100) end

local function modeButton(s, x, w, mode, text, label)
    s:group{ x = x, y = 52, press = 0.95, tap = { action = "mode", arg = mode, label = label,
            state = when("mode", mode, true, false), area = { 0, 0, w, 36 } } }
        :rect{ w = w, h = 36, r = 8, fill = "$raised" }
        :rect{ w = w, h = 36, r = 8, fill = when("mode", mode, "$accent", "$accent/00") }
        :text{ x = w / 2, y = 18, text = text, size = 13, weight = 600, maxW = w - 8,
            fill = when("mode", mode, "$onAccent", "$text") }
end

local function stepButton(s, x, d, arg, label)
    s:group{ x = x, y = TRACK.y + TRACK.h / 2, press = 0.88,
            tap = { action = "step", arg = arg, label = label, area = { -22, -22, 44, 44 } } }
        :ellipse{ rx = 15, ry = 15, fill = "$raised", stroke = "$text2", sw = 1.5 }
        :path{ d = d, stroke = "$text", sw = 2.4, cap = "round" }
end

plugin:widget("lamp", {
    options = {
        lamp = { type = "string", required = true }, -- the id given to create()
        title = { type = "string" },
    },

    draw = function(s, o)
        local lamp = lampOf(o)
        s:size(W, H)

        -- header
        s:rect{ w = W, h = 42, fill = "$surface2" }
        s:ellipse{ cx = 23, cy = 21, rx = 8, fill = Draw.bind("colour"), stroke = "$text2", sw = 1.5 }
        s:text{ x = 42, y = 21, text = o.title or lamp._name, size = 16, weight = 700, align = "left", maxW = 190 }
        s:text{ x = W - 14, y = 21, size = 12, align = "right", maxW = 160,
            fill = Draw.bind("status", { map = { offline = "$danger", refused = "$warn", ["else"] = "$text2" } }),
            text = Draw.bind("status", { map = { offline = "Brak połączenia", refused = "Nie przyjęła polecenia",
                auto = "Według harmonogramu", manual = "Sterowanie ręczne", off = "Harmonogram stoi", demo = "Pokaz" } }) }

        modeButton(s, 12, 134, "auto", "Harmonogram", "Tryb: harmonogram")
        modeButton(s, 152, 112, "manual", "Ręczny", "Tryb: ręczny")
        modeButton(s, 270, 118, "off", "Wyłączona", "Tryb: wyłączona")

        -- palette
        for col = 1, 10 do
            s:text{ x = PAL.x + (col - 0.5) * PAL.w, y = PAL.y - 9, text = tostring(col), size = 10, fill = "$text2" }
        end
        for i = 0, 59 do
            local row = math.floor(i / 10)
            if i % 10 == 0 then
                s:text{ x = PAL.x - 11, y = PAL.y + (row + 0.5) * PAL.h, text = string.char(65 + row), size = 10, fill = "$text2" }
            end
            s:group{ x = PAL.x + (i % 10) * PAL.w, y = PAL.y + row * PAL.h, press = 0.9,
                    tap = { action = "colour", arg = i, label = colourName(i),
                        state = when("index", i, true, false), area = { 0, 0, PAL.w, PAL.h } } }
                :rect{ x = 0.5, y = 0.5, w = PAL.w - 1, h = PAL.h - 1, fill = HEX[i + 1] }
                :rect{ x = 3, y = 3, w = PAL.w - 6, h = PAL.h - 6, r = 3, fill = "#00000000", sw = 2.6,
                    stroke = when("index", i, "#10161c", "#10161c00") }
        end

        -- brightness
        s:text{ x = W / 2, y = 326, text = Draw.bind("level", { format = "Jasność: %d%%" }), size = 14, weight = 600 }
        stepButton(s, 32, "M-6 0 H6", -5, "Ciemniej")
        stepButton(s, W - 32, "M-6 0 H6 M0 -6 V6", 5, "Jaśniej")
        local at = Draw.bind("level", { range = { 0, 100 }, to = { 0, TRACK.w }, tween = 150 })
        local track = s:group{ x = TRACK.x, y = TRACK.y, drag = { bind = "level", action = "brightness", axis = "x",
            track = { 0, TRACK.w }, range = { 1, 100 }, step = 1, label = "Jasność", value = "%d%%",
            area = { -8, -15, TRACK.w + 16, 44 } } }
        track:rect{ w = TRACK.w, h = TRACK.h, r = TRACK.h / 2, stroke = "$text2", sw = 1,
            fill = { linear = { 0, 0, TRACK.w, 0 }, stops = { { 0, "#0c0c0c" }, { 1, "#fafafa" } } } }
        track:group{ x = at }
            :rect{ x = -5, y = -7, w = 10, h = 28, r = 3, stroke = "#10161c", sw = 1.5,
                fill = { linear = { 0, -7, 0, 21 }, stops = { { 0, "#f4f7f9" }, { 1, "#8d9aa5" } } } }

        -- the day; dimmed while the schedule does not run
        s:rect{ y = 380, w = W, h = 1, fill = "$border" }
        s:text{ x = W / 2, y = 396, text = "Harmonogram dnia", size = 12, weight = 600 }
        local day = s:group{ x = DAY.x, y = DAY.y,
            opacity = Draw.bind("mode", { map = { auto = 1, ["else"] = 0.4 }, tween = 300 }) }
        for _, b in ipairs({ 0, 50, 100 }) do
            day:rect{ y = chartY(b), w = DAY.w, h = 1, fill = "$border" }
            day:text{ x = -6, y = chartY(b), text = b .. "%", size = 9, fill = "$text2", align = "right" }
        end
        for h = 0, 24, 4 do
            day:text{ x = DAY.w * h / 24, y = DAY.h + 18, text = h .. ":00", size = 9, fill = "$text2" }
        end
        local long = DAY.w + DAY.h
        for i = 0, MAX_POINTS do
            local line = day:group{ x = Draw.bind("x" .. i), y = Draw.bind("y" .. i), rotate = Draw.bind("a" .. i),
                show = Draw.bind("s" .. i) }
            -- an outline: pale colours on a light theme
            line:rect{ x = -1, y = -4.5, h = 9, r = 4.5, fill = "$text2",
                w = Draw.bind("l" .. i, { range = { 0, long }, to = { 2, long + 2 } }) }
            -- each step starts under the previous one's end, so no gap shows between them
            for j = STEPS, 1, -1 do
                line:rect{ y = -3.5, h = 7, r = 3.5, fill = Draw.bind("c" .. i .. "_" .. j),
                    w = Draw.bind("l" .. i, { range = { 0, long }, to = { 0, long * j / STEPS } }) }
            end
        end
        for i = 1, MAX_POINTS do
            day:ellipse{ cx = Draw.bind("x" .. i), cy = Draw.bind("y" .. i), rx = 5.5, show = Draw.bind("s" .. i),
                fill = Draw.bind("c" .. i .. "_1"), stroke = "#5b6670", sw = 1.5 }
        end
        local now = s:group{ x = Draw.bind("now"), y = DAY.y, show = Draw.bind("known") }
        now:rect{ x = -0.75, y = -4, w = 1.5, h = DAY.h + 4, fill = "$ok" }
        now:path{ d = "M-5 -8 H5 L0 -1Z", fill = "$ok" }
    end,

    values = function(o)
        local lamp = lampOf(o)
        local mode, brightness, colour = lamp:_shown()
        local v = { mode = mode, status = mode, known = lamp._clock ~= nil }
        if not lamp._online then
            v.status = "offline"
        elseif lamp._refused then
            v.status = "refused"
        end
        if not mode then return v end
        v.level = brightness
        v.index = colour
        v.colour = brightness > 0 and colour and HEX[colour + 1] or "$dim"
        if lamp._clock then v.now = DAY.x + chartX(lamp._clock) end

        -- lines from midnight through the points to midnight
        local points = lamp._schedule
        local n = math.min(#points, MAX_POINTS)
        if n == 0 then return v end
        for i = 0, #points > n and n - 1 or n do
            local a = points[math.max(i, 1)]
            local b = points[math.min(i + 1, n)]
            local x1 = i == 0 and 0 or chartX(a.time)
            local x2 = i == n and DAY.w or chartX(b.time)
            local y1 = chartY(a.brightness)
            local y2 = chartY(b.brightness)
            v["x" .. i] = x1
            v["y" .. i] = y1
            v["s" .. i] = true
            v["a" .. i] = math.deg(math.atan((y2 - y1) / math.max(x2 - x1, 0.001)))
            v["l" .. i] = math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
            local from = HEX[a.colour + 1] or "#ffffff"
            local to = HEX[b.colour + 1] or "#ffffff"
            for j = 1, STEPS do
                v["c" .. i .. "_" .. j] = mixHex(from, to, (j - 1) / (STEPS - 1))
            end
        end
        return v
    end,

    actions = {
        mode = function(o, mode)
            local lamp = lampOf(o)
            if mode == "auto" then lamp:auto()
            elseif mode == "off" then lamp:off()
            elseif mode == "manual" then lamp:manual() end
        end,
        colour = function(o, index) lampOf(o):manual(index) end,
        brightness = function(o, percent) lampOf(o):manual(nil, math.max(1, percent)) end,
        step = function(o, by)
            local lamp = lampOf(o)
            local _, brightness = lamp:_shown()
            if brightness == 0 and by < 0 then return end
            lamp:manual(nil, math.max(1, math.min(100, brightness + by)))
        end,
    },

    strings = { en = {
        ["Brak połączenia"] = "No connection", ["Nie przyjęła polecenia"] = "Command not taken",
        ["Według harmonogramu"] = "On schedule", ["Sterowanie ręczne"] = "Manual control",
        ["Harmonogram stoi"] = "Schedule stopped", ["Pokaz"] = "Demo",
        ["Harmonogram"] = "Schedule", ["Ręczny"] = "Manual", ["Wyłączona"] = "Off",
        ["Tryb: harmonogram"] = "Mode: schedule", ["Tryb: ręczny"] = "Mode: manual", ["Tryb: wyłączona"] = "Mode: off",
        ["Jasność: %d%%"] = "Brightness: %d%%", ["Jasność"] = "Brightness", ["%d%%"] = "%d%%",
        ["Ciemniej"] = "Dimmer", ["Jaśniej"] = "Brighter", ["Harmonogram dnia"] = "The day's schedule",
    } },
})

return plugin
