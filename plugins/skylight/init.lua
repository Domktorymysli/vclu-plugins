--[[
    Skylight Hyperbar for vclu: aquarium lamps over the HTTP API the SLcontrol app uses.

        local skylight = Plugin.getPlugin("@vclu/skylight")
        local lamp = skylight:create({ id = "akwarium", ip = "192.168.1.60", name = "Akwarium" })

        lamp:auto()              -- run the schedule stored in the lamp
        lamp:manual("B5", 60)    -- colour of the SLcontrol palette, brightness in %
        lamp:off()
        expose(lamp, "dimmer", { path = "skylight.akwarium", name = "Akwarium", area = "Salon" })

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
if type(plugin.has) ~= "function" then
    error("@vclu/skylight needs vclu 1.13 or newer", 0)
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
    local name, model, mac = trim(body):match("^(%x*)\t(%x+)\t(%x+)")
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

local function parseClock(body)
    local f = numbers(body, 7)
    if not f or f[2] < 2000 then return nil end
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
                        if not now then fail(err4) return end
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
    local planned, plannedColour = scheduleAt(points, now)
    self._plannedColour = plannedColour
    local brightness = 0
    local colour
    if mode == "manual" then
        brightness = led.brightness
        colour = led.colour
        self._manualColour = led.colour
    elseif mode == "auto" then
        brightness = planned or 0
        colour = plannedColour
    elseif mode == "demo" then
        for _, c in ipairs(led.channels) do brightness = math.max(brightness, c) end
    end
    self._colour = colour
    self:_setLevel(math.floor(brightness + 0.5))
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

-- Runs send(done(err)), then reads the lamp and compares it with took(state). Only the
-- newest waiting command goes out, so a dragged slider does not queue up.
function Lamp:_command(name, send, took, cb)
    cb = cb or function() end
    local waiting = self._waiting
    self._waiting = { name = name, send = send, took = took, cb = cb }
    if waiting then
        waiting.cb(nil, "replaced by a newer command")
        return
    end
    self:_enqueue(function(done)
        local cmd = self._waiting
        self._waiting = nil
        local function finish(state, err)
            if err then plugin:log("warn", self._name .. ": " .. cmd.name .. ": " .. tostring(err)) end
            done()
            cmd.cb(state, err)
        end
        cmd.send(function(err)
            if err then self:_fail(err, finish) return end
            plugin:setTimeout(SETTLE_MS, function()
                self:_read(function(state, readErr)
                    if state and not cmd.took(state) then
                        finish(nil, "the lamp did not take the command (mode " .. tostring(state.mode) .. ")")
                    else
                        finish(state, readErr)
                    end
                end)
            end)
        end)
    end)
end

--- Run the schedule stored in the lamp.
function Lamp:auto(cb)
    self:_command("auto", function(done)
        self:_get("params=a", function(_, err) done(err) end)
    end, function(s) return s.mode == "auto" end, cb)
end

--- Off, until auto() or manual(): the schedule does not run meanwhile.
function Lamp:off(cb)
    self._manualAt = nil
    self:_command("off", function(done)
        self:_get("params=9", function(_, err) done(err) end)
    end, function(s) return s.mode == "off" end, cb)
end

--- Manual colour ("A1".."F10" or 0..59) and brightness 0-100 %; nil keeps the current one.
function Lamp:manual(colour, brightness, cb)
    local index = colourIndex(colour == nil and self:_currentColour() or colour)
    if not index then error("skylight: colour is \"A1\" to \"F10\" or 0 to 59", 2) end
    if brightness == nil then
        brightness = (self._level or 0) > 0 and self._level or 100
    end
    brightness = tonumber(brightness)
    if not brightness or brightness ~= brightness then error("skylight: brightness is 0 to 100", 2) end
    brightness = math.floor(math.max(0, math.min(100, brightness)) + 0.5)
    if brightness == 0 then self:off(cb) return end

    self._manualColour = index
    self._manualAt = os.time()
    local query = manualQuery(index, brightness)
    self:_command("manual " .. colourName(index) .. " " .. brightness .. "%", function(done)
        if self._mode == "manual" then
            self:_get(query, function(_, err) done(err) end)
            return
        end
        -- the schedule is stopped first; if the colour then fails, it is put back
        local before = self._mode
        self:_get("params=9", function(_, err)
            if err then done(err) return end
            self:_get(query, function(_, err2)
                if err2 and before == "auto" then
                    self:_get("params=a", function() done(err2) end)
                    return
                end
                done(err2)
            end)
        end)
    end, function(s)
        return s.mode == "manual" and s.colour == colourName(index) and s.brightness == brightness
    end, cb)
end

function Lamp:_currentColour()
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
    if self:isOn() then self:switchOff() else self:switchOn() end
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

return plugin
