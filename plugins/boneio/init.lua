--[[
    boneIO for vclu: boneIO Black controllers over MQTT.

    vclu's MQTT client (Integrations → MQTT → Client) must reach the broker the controller
    publishes to: the one built into boneIO (account "mqtt") or a shared one. The wizard
    (Plugins → Configure) lists what the controllers announce for Home Assistant and writes
    the module with the calls below. By hand:

        local boneio = Plugin.getPlugin("@vclu/boneio")
        local black = boneio:device("blk8c7df0")          -- the serial from boneio/<serial>
        expose(black:output("out01"), "light", { path = "boneio.salon", name = "Salon" })
        expose(black:cover("cover01"), "cover", { path = "boneio.roleta", name = "Roleta" })
        black:input("in01"):onEvent(function(kind, duration)   -- single, double, long, ...
            if kind == "double" then black:output("out02"):toggle() end
        end)
]]

local plugin = Plugin:new("boneio", {
    name = "boneIO",
    version = "0.1.0",
    description = "boneIO Black controllers over MQTT"
})
-- vclu 1.12 does not read "requires" in plugin.json: say what is missing instead of failing later
if type(plugin.has) ~= "function" then
    error("@vclu/boneio needs vclu 1.13 or newer", 0)
end

local ROOT = "boneio"
local DISCOVERY = "homeassistant/+/+/+/config"

local devices = {}  -- serial -> device
local last = {}     -- serial -> { [subtopic] = payload }: states that came before their object
local catalog = {}  -- discovery topic -> row for the wizard
local subscribed = { ok = false }

local function decode(payload)
    if type(payload) ~= "string" or payload:sub(1, 1) ~= "{" then return nil end
    local t = plugin:decodeJson(payload)
    return type(t) == "table" and t or nil
end

--------------------------------------------------------------------------------
-- Objects for expose: get, set, onChange returning an unsubscribe
--------------------------------------------------------------------------------

local function newValue(dev)
    local obj = { _dev = dev, _value = nil, _cbs = {} }

    function obj:get() return self._value end
    function obj:getValue() return self._value end
    function obj:isOnline() return self._dev._online end
    function obj:onChange(cb)
        local cbs = self._cbs
        cbs[#cbs + 1] = cb
        return function()
            for i, c in ipairs(cbs) do
                if c == cb then table.remove(cbs, i) return end
            end
        end
    end
    function obj:_update(v)
        if v == nil or v == self._value then return end
        local old = self._value
        self._value = v
        for _, cb in ipairs(self._cbs) do
            local ok, err = pcall(cb, v, old)
            if not ok then plugin:log("warn", self._dev._serial .. ": onChange: " .. tostring(err)) end
        end
    end
    return obj
end

local function newOutput(dev, id)
    local out = newValue(dev)
    local topic = dev._prefix .. "/cmd/output/" .. id .. "/set"

    -- the state comes back from the controller: nothing is assumed before it does
    function out:switchOn() plugin:mqttPublish(topic, "ON") end
    function out:switchOff() plugin:mqttPublish(topic, "OFF") end
    function out:toggle() plugin:mqttPublish(topic, "TOGGLE") end
    function out:isOn() return self._value == 1 end
    function out:set(_, v)
        if v == 1 or v == true or v == "ON" then self:switchOn() else self:switchOff() end
    end
    function out:_message(sub, payload)
        if sub ~= "" then return end
        local t = decode(payload)
        local s = t and t.state or payload
        if s == "ON" then self:_update(1) elseif s == "OFF" then self:_update(0) end
    end
    return out
end

-- boneIO's position is vclu's: 0 = closed .. 100 = open
local MOVEMENT = { open = 0, closed = 0, opening = 1, closing = 2 }

local function newCover(dev, id)
    local cover = newValue(dev)
    cover._hasPosition = true
    cover._movement = nil
    local base = dev._prefix .. "/cmd/cover/" .. id

    function cover:getPosition() return self._value end
    --- Movement as a Grenton roller's: 0 stopped, 1 up, 2 down
    function cover:getState() return self._movement end
    function cover:setPosition(p)
        p = tonumber(p)
        if not p then error("setPosition(p): p is 0 to 100", 2) end
        plugin:mqttPublish(base .. "/pos", tostring(math.floor(math.max(0, math.min(100, p)) + 0.5)))
    end
    function cover:open() plugin:mqttPublish(base .. "/set", "OPEN") end
    function cover:close() plugin:mqttPublish(base .. "/set", "CLOSE") end
    function cover:stop() plugin:mqttPublish(base .. "/set", "STOP") end
    function cover:up() self:open() end
    function cover:down() self:close() end
    function cover:set(_, v) self:setPosition(v) end
    function cover:_message(sub, payload)
        if sub == "/state" then
            self._movement = MOVEMENT[payload]
        elseif sub == "/pos" then
            local t = decode(payload)
            self:_update(t and tonumber(t.position))
        end
    end
    return cover
end

-- A button sends events (single, double, long ...), a binary input pressed/released
local function newInput(dev, id)
    local input = newValue(dev)
    input._events = {}

    --- cb(kind, duration): kind single, double, triple, long, double_then_long ...
    function input:onEvent(cb)
        local cbs = self._events
        cbs[#cbs + 1] = cb
        return function()
            for i, c in ipairs(cbs) do
                if c == cb then table.remove(cbs, i) return end
            end
        end
    end
    function input:isOn() return self._value == 1 end
    function input:_message(sub, payload, live)
        if sub ~= "" then return end
        if payload == "pressed" then self:_update(1) return end
        if payload == "released" then self:_update(0) return end
        local t = decode(payload)
        -- an event kept by the broker is not a click that happened now
        if not (t and type(t.event_type) == "string" and live) then return end
        for _, cb in ipairs(self._events) do
            local ok, err = pcall(cb, t.event_type, tonumber(t.duration))
            if not ok then plugin:log("warn", dev._serial .. ": " .. id .. " onEvent: " .. tostring(err)) end
        end
    end
    return input
end

-- A sensor's value is its JSON "state", or the payload when it is a plain number
local function newSensor(dev, id)
    local sensor = newValue(dev)
    function sensor:_message(sub, payload)
        if sub ~= "" then return end
        local t = decode(payload)
        local v = t and t.state
        if v == nil then v = payload end
        self:_update(tonumber(v))
    end
    return sensor
end

local KINDS = { output = newOutput, cover = newCover, input = newInput, sensor = newSensor }

--------------------------------------------------------------------------------
-- Device: one per controller, objects by kind and id
--------------------------------------------------------------------------------

local function newDevice(serial)
    local dev = { _serial = serial, _prefix = ROOT .. "/" .. serial, _online = nil, _objects = {} }
    local state = (last[serial] or {}).state
    if state then dev._online = state == "online" end

    local function object(kind, id)
        if type(id) ~= "string" or not id:match("^[%w_%-]+$") then
            error(kind .. "(id): id is the boneIO id, e.g. \"" .. (kind == "cover" and "cover01" or "out01") .. "\"", 3)
        end
        local key = kind .. "/" .. id
        local obj = dev._objects[key]
        if obj then return obj end
        obj = KINDS[kind](dev, id)
        dev._objects[key] = obj
        -- what the broker kept (retained) came before the module asked for the object
        for sub, payload in pairs(last[serial] or {}) do
            if sub == key or sub:sub(1, #key + 1) == key .. "/" then
                obj:_message(sub:sub(#key + 1), payload, false)
            end
        end
        return obj
    end

    function dev:output(id) return object("output", id) end
    function dev:cover(id) return object("cover", id) end
    function dev:input(id) return object("input", id) end
    function dev:sensor(id) return object("sensor", id) end
    --- true online, false offline (its last will), nil not heard from yet
    function dev:isOnline() return self._online end
    function dev:getSerial() return self._serial end
    return dev
end

--- A boneIO Black controller by its serial (boneio/<serial>/...); the same serial gives the same device.
function plugin:device(serial)
    if type(serial) == "table" then serial = serial.serial end
    if type(serial) ~= "string" or not serial:match("^[%w_%-]+$") then
        error("device(\"blk8c7df0\"): the serial from the controller's topics boneio/<serial>", 2)
    end
    if not devices[serial] then devices[serial] = newDevice(serial) end
    return devices[serial]
end

function plugin:getDevices()
    local list = {}
    for _, d in pairs(devices) do list[#list + 1] = d end
    return list
end

--------------------------------------------------------------------------------
-- MQTT
--------------------------------------------------------------------------------

-- boneio/<serial>/<kind>/<id>[/<rest>]: kept for objects created later, handed to the existing one
local function onState(topic, payload)
    local serial, rest = topic:match("^" .. ROOT .. "/([^/]+)/(.+)$")
    if not serial then return end
    if rest == "state" then
        if devices[serial] then devices[serial]._online = payload == "online" end
        last[serial] = last[serial] or {}
        last[serial].state = payload
        return
    end
    local kind, id, sub = rest:match("^(%a+)/([^/]+)(.*)$")
    if not KINDS[kind] then return end
    local key = kind .. "/" .. id
    last[serial] = last[serial] or {}
    -- a click is not kept: it would be replayed to an object created later
    if not (kind == "input" and decode(payload)) then last[serial][key .. sub] = payload end
    local dev = devices[serial]
    local obj = dev and dev._objects[key]
    if obj then obj:_message(sub, payload, true) end
end

-- What the state topic of an announced entity says it is: kind, serial, id
local function entityOf(stateTopic)
    local serial, kind, id = tostring(stateTopic):match("^" .. ROOT .. "/([^/]+)/(%a+)/([^/]+)")
    if serial and KINDS[kind] then return serial, kind, id end
end

local EXPOSE = { switch = "switch", valve = "switch", light = "light", cover = "cover",
    binary_sensor = "binary_sensor", sensor = "number" }

local function onDiscovery(topic, payload)
    if payload == nil or payload == "" then catalog[topic] = nil return end
    local cfg = decode(payload)
    local device = cfg and type(cfg.device) == "table" and cfg.device or nil
    if not device or device.manufacturer ~= "boneIO" then return end
    local serial, kind, id = entityOf(cfg.state_topic)
    if not serial then return end
    local component = topic:match("^homeassistant/([^/]+)/")
    if component == "event" then kind = "button" end
    local name = cfg.name
    if type(name) ~= "string" or name == "" then name = device.name or id end
    catalog[topic] = {
        serial = serial,
        kind = kind,
        entity = id,
        name = name,
        area = type(device.suggested_area) == "string" and device.suggested_area or nil,
        expose = EXPOSE[component] or "none",
        unit = cfg.unit_of_measurement,
    }
end

local function subscribe()
    if subscribed.ok then return end
    local ok, err = pcall(function()
        plugin:mqttSubscribe(ROOT .. "/#", onState)
        plugin:mqttSubscribe(DISCOVERY, onDiscovery)
    end)
    if ok then
        subscribed.ok = true
    else
        plugin:log("warn", "MQTT: " .. tostring(err) .. "; is the MQTT client set up (Integrations → MQTT → Client)?")
    end
end

plugin:onInit(function() subscribe() end)

plugin:onCleanup(function()
    devices, last, catalog = {}, {}, {}
    subscribed.ok = false
end)

--------------------------------------------------------------------------------
-- Wizard step 2: what the controllers announced for Home Assistant
--------------------------------------------------------------------------------

local function slug(s)
    return (tostring(s):lower():gsub("[^%w]", "_"):gsub("_+", "_"):gsub("^_", ""):gsub("_$", ""))
end

plugin:discover(function(_, done)
    subscribe()
    local rows = {}
    for _, e in pairs(catalog) do
        rows[#rows + 1] = {
            id = slug(e.serial .. "_" .. e.entity),
            serial = e.serial,
            kind = e.kind,
            entity = e.entity,
            name = e.name,
            area = e.area,
            expose = e.expose,
        }
    end
    if #rows == 0 then
        done(nil, "no boneIO announced itself: is vclu's MQTT client on the controller's broker, "
            .. "with HA Discovery on in boneIO (prefix homeassistant)?")
        return
    end
    local order = { output = 1, cover = 2, input = 3, button = 4, sensor = 5 }
    table.sort(rows, function(a, b)
        if a.serial ~= b.serial then return a.serial < b.serial end
        if a.kind ~= b.kind then return order[a.kind] < order[b.kind] end
        return a.entity < b.entity
    end)
    done(rows)
end)

--------------------------------------------------------------------------------
-- Wizard step 3: the module
--------------------------------------------------------------------------------

local BIND_HELPER = [[
-- Keeps a boneIO output and a Grenton DOUT (or a VirtualSwitch) the same, both ways.
-- At the start the object decides: the output follows it after its first state.
local function bind(output, path)
    local obj = _:get(path)
    if not obj then
        Logger:warn("boneIO: no object " .. path .. " to bind")
        return
    end
    local function apply(target, v)
        if v == 1 then target:switchOn() else target:switchOff() end
    end
    obj:onChange(function(v)
        if output:getValue() ~= nil and output:getValue() ~= v then apply(output, v) end
    end)
    output:onChange(function(v, old)
        local want = obj:getValue()
        if old == nil then
            if want ~= nil and want ~= v then apply(output, want) end
        elseif want ~= v then
            apply(obj, v)
        end
    end)
    if output:getValue() ~= nil and obj:getValue() ~= nil and output:getValue() ~= obj:getValue() then
        apply(output, obj:getValue())
    end
end
]]

local function q(s) return string.format("%q", tostring(s)) end

-- what each kind may be exposed as
local EXPOSABLE = {
    output = { switch = true, light = true },
    cover = { cover = true },
    input = { binary_sensor = true },
    sensor = { number = true },
    button = {},
}

plugin:moduleCode(function(_, rows)
    local out = {
        "local boneio = Plugin.getPlugin(" .. q(plugin.id) .. ")",
        "if not boneio then return end",
        "",
    }
    for _, r in ipairs(rows) do
        if r.kind == "output" and r.bind and r.bind ~= "" then
            out[#out + 1] = BIND_HELPER
            break
        end
    end

    local devVar, devCount, seen = {}, 0, {}
    for i, r in ipairs(rows) do
        local kind = r.kind
        if not KINDS[kind] and kind ~= "button" then kind = nil end
        local serial = tostring(r.serial or "")
        local entity = tostring(r.entity or "")
        if kind and serial:match("^[%w_%-]+$") and entity:match("^[%w_%-]+$") then
            local id = slug(r.id)
            if id == "" or seen[id] then id = id .. "_" .. i end
            seen[id] = true
            if not devVar[serial] then
                devCount = devCount + 1
                devVar[serial] = "black" .. devCount
                out[#out + 1] = string.format("local %s = boneio:device(%s)", devVar[serial], q(serial))
            end
            local d = devVar[serial]
            local v = slug(r.kind .. "_" .. entity)
            local name = tostring(r.name or entity):gsub("%s+", " ")
            local area = (r.area and r.area ~= "") and (", area = " .. q(r.area)) or ""
            if kind == "button" then
                out[#out + 1] = string.format("-- %s: %s:input(%s):onEvent(function(kind, duration) end)  -- single, double, long",
                    name, d, q(entity))
            else
                out[#out + 1] = string.format("local %s = %s:%s(%s) -- %s", v, d, kind, q(entity), name)
                local as = r.expose
                if as and as ~= "none" and EXPOSABLE[kind][as] then
                    local extra = ""
                    if as == "binary_sensor" or as == "number" then extra = ", readonly = true" end
                    out[#out + 1] = string.format("expose(%s, %q, { path = %s, name = %s%s%s })",
                        v, as, q("boneio." .. id), q(r.name), area, extra)
                end
                if kind == "output" and r.bind and r.bind ~= "" then
                    out[#out + 1] = string.format("bind(%s, %s)", v, q(r.bind))
                end
            end
            out[#out + 1] = ""
        end
    end
    return table.concat(out, "\n")
end)

return plugin
