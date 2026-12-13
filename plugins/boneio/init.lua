--[[
    boneIO for vclu: everything a boneIO Black controller announces, over MQTT.

    boneIO announces each of its entities for Home Assistant (homeassistant/<type>/<serial>/<id>/config):
    outputs, groups, covers, inputs, buttons, sensors, Modbus devices, thermostats, schedules,
    virtual switches. The plugin reads those announcements and gives an object for each, with
    the state from its topic and its commands; it keeps them, so the objects are there when a
    module starts, before the broker hands the announcements over again.

    vclu's MQTT client (Integrations → MQTT → Client) must be on the controller's broker. The
    wizard (Plugins → Configure) lists the entities and writes the module. By hand:

        local boneio = Plugin.getPlugin("@vclu/boneio")
        local black = boneio:device("blk8c7df0")              -- boneio/<serial>
        expose(black:entity("salon_sufit"), "light", { path = "boneio.salon_sufit", name = "Salon" })
        black:entity("przycisk_salon"):onEvent(function(kind) end)   -- single, double, long

        -- or everything the plugin maps, in a loop
        for _, e in ipairs(boneio:entities()) do
            if e.type then expose(e.object, e.type, { path = e.path, name = e.name, area = e.area, readonly = e.readonly, kinds = e.kinds }) end
        end
]]

local plugin = Plugin:new("boneio", {
    name = "boneIO",
    version = "0.4.0",
    description = "boneIO Black controllers over MQTT"
})
-- an older vclu may not read "requires" in plugin.json: say what is missing instead of failing later
if type(plugin.has) ~= "function" or not plugin:has("mqttConnected") then
    error("@vclu/boneio needs vclu 1.14 or newer", 0)
end

local ROOT = "boneio"
local DISCOVERY = "homeassistant/+/+/+/config"
local CATALOG_KEY = "catalog"

-- Fields of an announcement the plugin uses: the rest (device names, icons) is not kept
local KEEP = {
    "name", "state_topic", "command_topic", "value_template", "state_value_template",
    "payload_on", "payload_off", "payload_open", "payload_close", "payload_stop",
    "state_open", "state_closed", "state_opening", "state_closing",
    "position_topic", "position_template", "set_position_topic", "tilt_command_topic",
    "current_temperature_topic", "current_temperature_template",
    "temperature_state_topic", "temperature_state_template", "temperature_command_topic",
    "mode_state_topic", "mode_state_template", "mode_command_topic", "modes",
    "action_topic", "action_template",
    "unit_of_measurement", "device_class", "state_class", "entity_category",
    "min", "max", "step", "min_temp", "max_temp", "event_types",
}

local state = {
    subscribed = false,
    saveTimer = nil,
}
local catalog = {}   -- "<serial>/<id>" -> announcement (KEEP fields + component, serial, id, deviceName, area, availability)
local entities = {}  -- "<serial>/<id>" -> object
local devices = {}   -- serial -> device
local last = {}      -- topic -> payload, the last one (a button's click is not kept)
local subs = {}      -- "<serial>/<id>" -> { sig, offs }: the entity's topics on the broker
local followed = {}  -- availability topic -> true

-- Diagnostics: what boneIO sent lately and what it did not answer, in memory only
local HISTORY = 20        -- messages kept per entity
local INPUT_HISTORY = 50  -- per input: presses are what one counts
local CONFIRM_MS = 3000   -- a command boneIO does not answer within this is unconfirmed
local INPUTS = { event = true, binary_sensor = true }
local diag = {}

local function resetDiag()
    diag = {
        started = os.time(),
        history = {},     -- "<serial>/<id>" -> { { t, v } }, oldest first
        heard = {},       -- "<serial>/<id>" -> messages heard
        seen = {},        -- serial -> time of its last message
        info = {},        -- serial -> boneio/<serial>/discovery/device, decoded
        drops = {},       -- serial -> { count, last }: went offline while vclu listened
        offline = {},     -- serial -> since when
        unconfirmed = {}, -- { t, entity, payload }, oldest first
        pending = {},     -- "<serial>/<id>" -> commands still waiting for an answer
    }
end
resetDiag()

local function push(list, item, max)
    list[#list + 1] = item
    if #list > max then table.remove(list, 1) end
end

local function decode(payload)
    if type(payload) ~= "string" or payload:sub(1, 1) ~= "{" then return nil end
    local t = plugin:decodeJson(payload)
    if type(t) == "table" then return t end
    return nil
end

local function noteHeard(key, payload, json)
    local cfg = catalog[key]
    if not cfg then return end
    diag.heard[key] = (diag.heard[key] or 0) + 1
    diag.seen[cfg.serial] = os.time()
    local v = json and json.event_type or payload
    v = tostring(v)
    if #v > 80 then v = v:sub(1, 80) .. "..." end
    local h = diag.history[key] or {}
    diag.history[key] = h
    push(h, { t = os.time(), v = v }, INPUTS[cfg.component] and INPUT_HISTORY or HISTORY)
end

-- a command boneIO answers with a state; none within CONFIRM_MS is kept as unconfirmed
-- (two quick commands want two answers)
local function expectAnswer(key, payload)
    diag.pending[key] = (diag.pending[key] or 0) + 1
    local need, at = (diag.heard[key] or 0) + diag.pending[key], os.time()
    local d = diag
    plugin:setTimeout(CONFIRM_MS, function()
        if d ~= diag then return end
        diag.pending[key] = diag.pending[key] - 1
        if (diag.heard[key] or 0) < need then
            push(diag.unconfirmed, { t = at, entity = key, payload = tostring(payload) }, HISTORY)
        end
    end)
end

-- {{ value_json.field }} or {{ value_json.field | round(n) }}; nil without a template,
-- false for one this plugin does not read
local function templateOf(t)
    if type(t) ~= "string" or t == "" then return nil end
    local field, rest = t:match("^%s*{{%s*value_json%.([%w_]+)%s*(.-)}}%s*$")
    if not field then return false end
    if rest:match("^%s*$") then return { field = field } end
    local digits = rest:match("^|%s*round%((%d+)%)%s*$")
    if digits then return { field = field, round = tonumber(digits) } end
    return false
end

-- The value a template takes from a payload (json: the payload decoded, when it is JSON)
local function valueOf(template, payload, json)
    if template == nil then return payload end
    if not template or not json then return nil end
    local v = json[template.field]
    if template.round and type(v) == "number" then
        local m = 10 ^ template.round
        v = math.floor(v * m + 0.5) / m
    end
    return v
end

--------------------------------------------------------------------------------
-- Objects
--------------------------------------------------------------------------------

local CLICK_EVENTS = { OnClick = "single", OnDoubleClick = "double", OnLongPress = "long" }

local function newObject(key)
    local obj = { _key = key, _value = nil, _cbs = {}, _events = {} }

    function obj:get() return self._value end
    function obj:getValue() return self._value end
    function obj:onChange(cb)
        local cbs = self._cbs
        cbs[#cbs + 1] = cb
        return function()
            for i, c in ipairs(cbs) do
                if c == cb then table.remove(cbs, i) return end
            end
        end
    end
    --- true when vclu has the broker and its controller (and a Modbus device) says online
    function obj:isOnline()
        local cfg = catalog[self._key]
        if not cfg or not plugin:mqttConnected() then return false end
        for _, topic in ipairs(cfg.availability or {}) do
            if last[topic] ~= "online" then return false end
        end
        return true
    end
    function obj:getKind() return catalog[self._key] and catalog[self._key].component end
    --- { unit = "kWh" }: the unit boneIO announced, which expose takes for a meter
    function obj:getMeta()
        local cfg = catalog[self._key] or {}
        return { unit = cfg.unit_of_measurement }
    end
    function obj:_update(v)
        if v == nil or v == self._value then return end
        local old = self._value
        self._value = v
        for _, cb in ipairs(self._cbs) do
            local ok, err = pcall(cb, v, old)
            if not ok then plugin:log("warn", self._key .. ": onChange: " .. tostring(err)) end
        end
    end
    -- already: the entity is where the command takes it, and boneIO does not answer that
    local function send(topic, payload, already)
        if not topic then
            plugin:log("warn", key .. ": boneIO takes no command here")
            return false
        end
        local ok = plugin:mqttPublish(topic, tostring(payload))
        if not plugin:mqttConnected() then
            push(diag.unconfirmed, { t = os.time(), entity = key, payload = tostring(payload), offline = true }, HISTORY)
        elseif not already then
            expectAnswer(key, payload)
        end
        return ok
    end

    -- on/off: light, switch, valve, group, schedule, virtual switch
    function obj:switchOn()
        local cfg = catalog[self._key] or {}
        send(cfg.command_topic, cfg.payload_on or cfg.payload_open or "ON")
    end
    function obj:switchOff()
        local cfg = catalog[self._key] or {}
        send(cfg.command_topic, cfg.payload_off or cfg.payload_close or "OFF")
    end
    function obj:toggle()
        if self._value == 1 then self:switchOff() else self:switchOn() end
    end
    function obj:isOn() return self._value == 1 end

    -- cover: the value is the position, 0 = closed .. 100 = open (boneIO's scale is vclu's)
    function obj:getPosition() return self._value end
    --- Movement as a Grenton roller's: 0 stopped, 1 up, 2 down
    function obj:getState() return self._movement end
    function obj:setPosition(p)
        p = tonumber(p)
        if not p then error("setPosition(p): p is 0 to 100", 2) end
        local cfg = catalog[self._key] or {}
        p = math.floor(math.max(0, math.min(100, p)) + 0.5)
        send(cfg.set_position_topic, p, self._value == p and self._movement == 0)
    end
    function obj:open()
        local cfg = catalog[self._key] or {}
        send(cfg.command_topic, cfg.payload_open or "OPEN", self._value == 100 and self._movement == 0)
    end
    function obj:close()
        local cfg = catalog[self._key] or {}
        send(cfg.command_topic, cfg.payload_close or "CLOSE", self._value == 0 and self._movement == 0)
    end
    function obj:stop()
        local cfg = catalog[self._key] or {}
        send(cfg.command_topic, cfg.payload_stop or "STOP", self._movement == 0)
    end
    function obj:up() self:open() end
    function obj:down() self:close() end

    -- climate: the value is the room temperature
    function obj:getTarget() return self._target end
    function obj:setSetpoint(t)
        local cfg = catalog[self._key] or {}
        send(cfg.temperature_command_topic, tonumber(t))
    end
    function obj:getMode() return self._mode end
    function obj:setMode(mode)
        local cfg = catalog[self._key] or {}
        send(cfg.mode_command_topic, mode)
    end
    function obj:getAction() return self._action end

    -- button: onEvent(cb(kind, duration)), kind single, double, long ...; or as vclu's other
    -- objects, onEvent("OnClick" | "OnDoubleClick" | "OnLongPress", cb), which expose "click" uses
    function obj:onEvent(name, cb)
        if cb == nil then
            cb = name
        else
            local want = CLICK_EVENTS[name]
            if not want then error("onEvent(name, fn): OnClick, OnDoubleClick or OnLongPress", 2) end
            local fn = cb
            cb = function(kind) if kind == want then fn() end end
        end
        local cbs = self._events
        cbs[#cbs + 1] = cb
        return function()
            for i, c in ipairs(cbs) do
                if c == cb then table.remove(cbs, i) return end
            end
        end
    end

    -- number, and the common set(_, v) of a written value
    function obj:set(_, v)
        local kind = self:getKind()
        if kind == "cover" then return self:setPosition(v) end
        if kind == "climate" then return self:setSetpoint(v) end
        if kind == "number" then
            local cfg = catalog[self._key] or {}
            return send(cfg.command_topic, tonumber(v))
        end
        if v == 1 or v == true or v == "ON" then self:switchOn() else self:switchOff() end
    end
    function obj:setValue(v) return self:set(nil, v) end
    return obj
end

--------------------------------------------------------------------------------
-- What a message on a topic means for the entity announced with it
--------------------------------------------------------------------------------

local function onOffOf(cfg, v)
    if v == nil then return nil end
    local on = cfg.state_open or cfg.payload_on or "ON"
    local off = cfg.state_closed or cfg.payload_off or "OFF"
    if v == on or v == true then return 1 end
    if v == off or v == false then return 0 end
    if type(v) == "number" then
        if v ~= 0 then return 1 end
        return 0
    end
    return nil
end

local MOVEMENT = { open = 0, closed = 0, stopped = 0, opening = 1, closing = 2 }

-- handlers(cfg, obj) -> { [topic] = fn(payload, json) }
local HANDLERS = {}

local function onOff(cfg, obj)
    local tpl = templateOf(cfg.state_value_template or cfg.value_template)
    return { [cfg.state_topic] = function(payload, json)
        obj:_update(onOffOf(cfg, valueOf(tpl, payload, json)))
    end }
end
HANDLERS.light = onOff
HANDLERS.switch = onOff
HANDLERS.valve = onOff
HANDLERS.binary_sensor = onOff

function HANDLERS.sensor(cfg, obj)
    local tpl = templateOf(cfg.value_template)
    return { [cfg.state_topic] = function(payload, json)
        local v = valueOf(tpl, payload, json)
        obj:_update(tonumber(v) or v)
    end }
end
HANDLERS.number = HANDLERS.sensor

function HANDLERS.cover(cfg, obj)
    local tpl = templateOf(cfg.position_template)
    local states = {}
    for k, name in pairs({ state_open = "open", state_closed = "closed", state_opening = "opening", state_closing = "closing" }) do
        states[cfg[k] or name] = name
    end
    local h = {}
    h[cfg.state_topic] = function(payload)
        local s = states[payload]
        if s then obj._movement = MOVEMENT[s] end
    end
    if cfg.position_topic then
        local prev = h[cfg.position_topic]
        h[cfg.position_topic] = function(payload, json)
            if prev then prev(payload, json) end
            obj:_update(tonumber(valueOf(tpl, payload, json)))
        end
    end
    return h
end

function HANDLERS.climate(cfg, obj)
    local fields = {
        { cfg.current_temperature_topic, cfg.current_temperature_template, function(v) obj:_update(tonumber(v)) end },
        { cfg.temperature_state_topic, cfg.temperature_state_template, function(v) obj._target = tonumber(v) end },
        { cfg.mode_state_topic, cfg.mode_state_template, function(v) obj._mode = v end },
        { cfg.action_topic, cfg.action_template, function(v) obj._action = v end },
    }
    local h = {}
    for _, f in ipairs(fields) do
        local topic, tpl, apply = f[1], templateOf(f[2]), f[3]
        if topic then
            local prev = h[topic]
            h[topic] = function(payload, json)
                if prev then prev(payload, json) end
                local v = valueOf(tpl, payload, json)
                if v ~= nil then apply(v) end
            end
        end
    end
    return h
end

function HANDLERS.event(cfg, obj)
    return { [cfg.state_topic] = function(_, json)
        if not (json and type(json.event_type) == "string") then return end
        for _, cb in ipairs(obj._events) do
            local ok, err = pcall(cb, json.event_type, tonumber(json.duration))
            if not ok then plugin:log("warn", obj._key .. ": onEvent: " .. tostring(err)) end
        end
    end }
end

-- What a payload decodes to, once per message however many entities read it
local decoded = {}
local function decodeOnce(topic, payload)
    local d = decoded[topic]
    if not d or d.payload ~= payload then
        d = { payload = payload, json = decode(payload) }
        decoded[topic] = d
    end
    return d.json
end

local function keep(topic, payload)
    local serial = topic:match("^" .. ROOT .. "/([^/]+)/state$")
    if serial and payload ~= last[topic] then
        if payload == "offline" then
            diag.offline[serial] = os.time()
            if last[topic] == "online" then
                local d = diag.drops[serial] or { count = 0 }
                d.count, d.last = d.count + 1, os.time()
                diag.drops[serial] = d
            end
        else
            diag.offline[serial] = nil
        end
    end
    last[topic] = payload
end

-- An availability topic: its last payload, for isOnline
local function follow(topic)
    if followed[topic] or not state.subscribed then return end
    local ok, err = pcall(plugin.mqttSubscribe, plugin, topic, keep)
    if ok then followed[topic] = true else plugin:log("warn", "MQTT " .. topic .. ": " .. tostring(err)) end
end

-- A controller: its state and what it says about itself (name, firmware, address)
local function followController(serial)
    follow(ROOT .. "/" .. serial .. "/state")
    local topic = ROOT .. "/" .. serial .. "/discovery/device"
    if followed[topic] or not state.subscribed then return end
    local ok = pcall(plugin.mqttSubscribe, plugin, topic, function(_, payload) diag.info[serial] = decode(payload) end)
    if ok then followed[topic] = true end
end

local function unsubscribe(key)
    local s = subs[key]
    if not s then return end
    for _, off in ipairs(s.offs) do off() end
    subs[key] = nil
end

-- The fields that make an entity's handlers: the same ones again need no new subscription
local function signature(cfg)
    local parts = { cfg.component, table.concat(cfg.availability or {}, ",") }
    for _, k in ipairs(KEEP) do
        local v = cfg[k]
        if type(v) == "table" then v = table.concat(v, ",") end
        parts[#parts + 1] = tostring(v)
    end
    return table.concat(parts, "\0")
end

-- The entity's topics on the broker, each to its handler; a topic other entities read too
-- gives its last payload at once, as the broker gives a retained one only to the first
local function subscribeEntity(key)
    local cfg, obj = catalog[key], entities[key]
    local handlers = obj and cfg and cfg.state_topic and HANDLERS[cfg.component]
    if not handlers or not state.subscribed then
        unsubscribe(key)
        return
    end
    local sig = signature(cfg)
    if subs[key] and subs[key].sig == sig then return end
    unsubscribe(key)
    for _, topic in ipairs(cfg.availability or {}) do follow(topic) end
    local offs = {}
    for topic, fn in pairs(handlers(cfg, obj)) do
        local ok, off = pcall(plugin.mqttSubscribe, plugin, topic, function(t, payload)
            local json = decodeOnce(t, payload)
            -- a click is not kept: it would be replayed to an entity subscribed later
            if not (json and json.event_type) then last[t] = payload end
            noteHeard(key, payload, json)
            fn(payload, json)
        end)
        if ok then
            offs[#offs + 1] = off
            if last[topic] ~= nil then fn(last[topic], decodeOnce(topic, last[topic])) end
        else
            plugin:log("warn", "MQTT " .. topic .. ": " .. tostring(off))
        end
    end
    subs[key] = { sig = sig, offs = offs }
end

--------------------------------------------------------------------------------
-- Entities: what a module gets
--------------------------------------------------------------------------------

local function object(serial, id)
    local key = serial .. "/" .. id
    if not entities[key] then
        entities[key] = newObject(key)
        subscribeEntity(key)
    end
    return entities[key]
end

local function slug(s)
    return (tostring(s):lower():gsub("[^%w]", "_"):gsub("_+", "_"):gsub("^_", ""):gsub("_$", ""))
end

-- Meters, with the units vclu takes for them (the same Home Assistant takes)
local METERS = {
    power = { W = true, kW = true },
    energy = { kWh = true, Wh = true, MWh = true },
    voltage = { V = true, mV = true, kV = true },
    current = { A = true, mA = true },
}
-- the state class a meter type gets by itself
local METER_STATE_CLASS = { power = "measurement", energy = "total_increasing", voltage = "measurement", current = "measurement" }

-- A button's kinds vclu's click type takes (single, double, long), for expose's kinds
local CLICK_KINDS = { single = true, double = true, long = true }
local function clickKinds(cfg)
    if cfg.component ~= "event" or type(cfg.event_types) ~= "table" then return nil end
    local kinds = {}
    for _, k in ipairs(cfg.event_types) do
        if CLICK_KINDS[k] then kinds[#kinds + 1] = k end
    end
    if #kinds == 0 then return nil end
    return kinds
end

-- What vclu exposes an entity as, nil for one it does not (a diagnostic, a text)
local function exposeTypeOf(cfg)
    if cfg.entity_category == "diagnostic" or cfg.entity_category == "config" then return nil end
    local c = cfg.component
    if c == "light" then return "light" end
    if c == "switch" or c == "valve" then
        if cfg.command_topic then return "switch" end
        return "binary_sensor"
    end
    if c == "cover" then return "cover" end
    if c == "binary_sensor" then return "binary_sensor" end
    if c == "climate" then return "climate" end
    if c == "number" then return "number" end
    if c == "event" and clickKinds(cfg) then return "click" end
    if c == "sensor" then
        local dc = cfg.device_class
        if dc == "temperature" or dc == "humidity" or dc == "illuminance" then return dc end
        if METERS[dc] and METERS[dc][cfg.unit_of_measurement] then return dc end
        if dc == "timestamp" or dc == "enum" then return nil end
        if cfg.unit_of_measurement or cfg.state_class then return "number" end
    end
    return nil
end

local function nameOf(cfg)
    local name = cfg.name
    if type(name) ~= "string" or name == "" then
        return cfg.deviceName or cfg.id
    elseif cfg.manufacturer and cfg.manufacturer ~= "boneIO" and cfg.deviceName then
        -- a Modbus device's entity: "Temperature" alone would be one of many
        return cfg.deviceName .. " " .. name
    end
    return name
end

local function describe(key)
    local cfg = catalog[key]
    local t = exposeTypeOf(cfg)
    local readonly = nil
    if t == "number" and not cfg.command_topic then readonly = true end
    return {
        serial = cfg.serial,
        id = cfg.id,
        kind = cfg.component,
        type = t,
        path = "boneio." .. slug(cfg.serial .. "_" .. cfg.id),
        name = nameOf(cfg),
        device = cfg.deviceName,
        area = cfg.area,
        readonly = readonly,
        unit = cfg.unit_of_measurement,
        -- only where it is not the type's own: an energy meter counting both ways is "total"
        state_class = METERS[t] and cfg.state_class ~= METER_STATE_CLASS[t] and cfg.state_class or nil,
        kinds = clickKinds(cfg),
        diagnostic = cfg.entity_category == "diagnostic" or nil,
        object = object(cfg.serial, cfg.id),
    }
end

local function sortedKeys(serial)
    local keys = {}
    for key, cfg in pairs(catalog) do
        if not serial or cfg.serial == serial then keys[#keys + 1] = key end
    end
    table.sort(keys)
    return keys
end

--- Everything the controllers announced: { serial, id, kind, type, path, name, area, readonly, unit, object }.
-- type is what vclu exposes it as, nil for a diagnostic or a text; kinds a button's clicks.
-- @param serial string|nil Only one controller
function plugin:entities(serial)
    local list = {}
    for _, key in ipairs(sortedKeys(serial)) do list[#list + 1] = describe(key) end
    return list
end

local function newDevice(serial)
    local dev = { _serial = serial }
    --- The object of an entity by its boneIO id (an output's, a cover's ... "salon_sufit")
    function dev:entity(id)
        if type(id) ~= "string" or not id:match("^[%w_%-]+$") then
            error("entity(id): the boneIO id, e.g. \"out_01\" or \"salon_sufit\"", 2)
        end
        return object(serial, id)
    end
    function dev:entities() return plugin:entities(serial) end
    --- true online, false offline (its last will, or vclu without the broker), nil not heard from yet
    function dev:isOnline()
        if not plugin:mqttConnected() then return false end
        local s = last[ROOT .. "/" .. serial .. "/state"]
        if s == nil then return nil end
        return s == "online"
    end
    function dev:getSerial() return serial end
    return dev
end

--- A boneIO Black controller by its serial (boneio/<serial>/...); the same serial gives the same device.
function plugin:device(serial)
    if type(serial) == "table" then serial = serial.serial end
    if type(serial) ~= "string" or not serial:match("^[%w_%-]+$") then
        error("device(\"blk8c7df0\"): the serial from the controller's topics boneio/<serial>", 2)
    end
    if not devices[serial] then
        devices[serial] = newDevice(serial)
        followController(serial)
    end
    return devices[serial]
end

--------------------------------------------------------------------------------
-- MQTT
--------------------------------------------------------------------------------

local function save()
    state.saveTimer = nil
    plugin:kvSet(CATALOG_KEY, catalog)
end

local function saveSoon()
    if state.saveTimer then return end
    state.saveTimer = plugin:setTimeout(2000, save)
end

-- homeassistant/<component>/<serial>/<id>/config, a boneIO's when its state topic is under boneio/<serial>/
local function onDiscovery(topic, payload)
    local component, serial, id = topic:match("^homeassistant/([^/]+)/([^/]+)/([^/]+)/config$")
    if not component then return end
    local removed = payload == nil or payload == ""
    local cfg = not removed and decode(payload)
    -- another device's announcement never renames or removes a boneIO entity
    if not removed and not (cfg and type(cfg.state_topic) == "string"
        and cfg.state_topic:sub(1, #ROOT + #serial + 2) == ROOT .. "/" .. serial .. "/") then return end
    -- boneIO may announce one id twice (a Modbus register as binary_sensor and number): the
    -- component first in the alphabet keeps the id, the other is <id>_<component>
    local key = serial .. "/" .. id
    local other = catalog[key]
    if other and other.component ~= component then
        if component > other.component then
            id = id .. "_" .. component
            key = serial .. "/" .. id
        elseif not removed then
            local moved = other.id .. "_" .. other.component
            other.id = moved
            catalog[serial .. "/" .. moved] = other
            catalog[key] = nil
            unsubscribe(key)
            if entities[serial .. "/" .. moved] then subscribeEntity(serial .. "/" .. moved) end
        end
    end
    if removed then
        -- only an entity accepted as boneIO's, under this very topic
        if catalog[key] and catalog[key].component == component then
            catalog[key] = nil
            unsubscribe(key)
            saveSoon()
        end
        return
    end
    local entry = { component = component, serial = serial, id = id }
    for _, k in ipairs(KEEP) do entry[k] = cfg[k] end
    local device = type(cfg.device) == "table" and cfg.device or {}
    entry.deviceName = device.name
    entry.manufacturer = device.manufacturer
    entry.area = device.suggested_area
    entry.availability = {}
    for _, a in ipairs(type(cfg.availability) == "table" and cfg.availability or {}) do
        if type(a) == "table" and type(a.topic) == "string" then table.insert(entry.availability, a.topic) end
    end
    local known = catalog[key] ~= nil
    catalog[key] = entry
    followController(serial)
    subscribeEntity(key)
    -- inputs are heard without a module, so diagnose shows their presses
    if INPUTS[component] and not entities[key] then object(serial, id) end
    saveSoon()
    if not known and state.started then
        state.fresh = (state.fresh or 0) + 1
        if not state.freshTimer then
            state.freshTimer = plugin:setTimeout(3000, function()
                plugin:log("info", state.fresh .. " new boneIO entities; a module exposes them after a reload")
                state.fresh, state.freshTimer = 0, nil
            end)
        end
    end
end

local function subscribe()
    if state.subscribed then return end
    local ok, err = pcall(plugin.mqttSubscribe, plugin, DISCOVERY, onDiscovery)
    if ok then
        state.subscribed = true
        -- what was kept from before, and objects a module asked for without MQTT
        local serials = {}
        for _, cfg in pairs(catalog) do serials[cfg.serial] = true end
        for serial in pairs(devices) do serials[serial] = true end
        for serial in pairs(serials) do followController(serial) end
        for key in pairs(entities) do subscribeEntity(key) end
        for key, cfg in pairs(catalog) do
            if INPUTS[cfg.component] and not entities[key] then object(cfg.serial, cfg.id) end
        end
    else
        plugin:log("warn", "MQTT: " .. tostring(err) .. "; is the MQTT client set up (Integrations → MQTT → Client)?")
    end
end

plugin:onInit(function()
    -- what was announced before: the objects are there before the broker sends it again
    local kept = plugin:kvGet(CATALOG_KEY)
    if type(kept) == "table" then
        for key, cfg in pairs(kept) do
            if type(cfg) == "table" and cfg.serial and cfg.id then catalog[key] = cfg end
        end
    end
    subscribe()
    state.started = true
end)

plugin:onCleanup(function()
    if state.saveTimer then plugin:clearTimer(state.saveTimer) save() end
    if state.freshTimer then plugin:clearTimer(state.freshTimer) state.freshTimer = nil end
    catalog, entities, devices, last, subs, followed, decoded = {}, {}, {}, {}, {}, {}, {}
    resetDiag()
    state.subscribed, state.started = false, false
end)

--------------------------------------------------------------------------------
-- Diagnosis: for an agent (MCP) or the panel, what boneIO sent and what went wrong
--------------------------------------------------------------------------------

local function when(t) return t and os.date("%Y-%m-%d %H:%M:%S", t) or nil end

local function historyOf(key, n)
    local out, h = {}, diag.history[key] or {}
    for i = math.max(1, #h - (n or #h) + 1), #h do out[#out + 1] = when(h[i].t) .. " " .. h[i].v end
    return out
end

local UPPER_PL = { ["Ą"] = "ą", ["Ć"] = "ć", ["Ę"] = "ę", ["Ł"] = "ł", ["Ń"] = "ń", ["Ó"] = "ó", ["Ś"] = "ś", ["Ź"] = "ź", ["Ż"] = "ż" }
local function lowerPl(s)
    local out = tostring(s):lower():gsub("\196[\132\134\152]", UPPER_PL):gsub("\197[\129\131\154\185\187]", UPPER_PL)
    return (out:gsub("\195\147", UPPER_PL))
end

-- an entity by its boneIO id, "<serial>/<id>" or its name, case aside; looking subscribes nothing
local function findEntity(q)
    if catalog[q] then return q end
    local lq, byName = lowerPl(q), nil
    for _, key in ipairs(sortedKeys()) do
        local cfg = catalog[key]
        if cfg.id == q then return key end
        if not byName and (lowerPl(cfg.name or "") == lq or lowerPl(nameOf(cfg)) == lq) then byName = key end
    end
    return byName
end

local function diagnose(params)
    local problems = {}
    local function problem(fmt, ...) problems[#problems + 1] = string.format(fmt, ...) end
    local connected = plugin:mqttConnected()
    if not connected then
        problem("vclu nie jest połączone z brokerem MQTT: sprawdź Integracje → MQTT → Klient (adres, port, login i hasło)")
    elseif next(catalog) == nil then
        problem("vclu jest połączone z brokerem, ale żaden boneIO się nie ogłosił: boneIO musi publikować na ten sam broker, "
            .. "z włączonym HA Discovery (prefiks homeassistant), a prefiks tematów w kliencie MQTT vclu musi być pusty")
    end

    local serials, controllers = {}, {}
    for _, cfg in pairs(catalog) do serials[cfg.serial] = true end
    for serial in pairs(devices) do serials[serial] = true end
    local list = {}
    for serial in pairs(serials) do list[#list + 1] = serial end
    table.sort(list)
    for _, serial in ipairs(list) do
        local st, info, drops = last[ROOT .. "/" .. serial .. "/state"], diag.info[serial] or {}, diag.drops[serial]
        if connected and st == "offline" then
            problem("Sterownik %s jest offline od %s", serial, when(diag.offline[serial]))
        elseif connected and st == nil then
            problem("Sterownik %s nie zgłosił stanu (%s/%s/state) od startu pluginu", serial, ROOT, serial)
        end
        if drops then
            problem("Sterownik %s rozłączał się od startu pluginu (rozłączenia: %d, ostatnie %s): sprawdź zasilanie i sieć sterownika",
                serial, drops.count, when(drops.last))
        end
        controllers[#controllers + 1] = {
            serial = serial,
            name = info.name,
            firmware = info.firmware,
            ip = info.ip,
            online = connected and st == "online",
            offline_since = when(diag.offline[serial]),
            disconnects = drops and drops.count or 0,
            last_message = when(diag.seen[serial]),
        }
    end

    local unconfirmed, lost = {}, 0
    for _, u in ipairs(diag.unconfirmed) do
        if u.offline then lost = lost + 1 end
        unconfirmed[#unconfirmed + 1] = string.format("%s %s ← %s%s", when(u.t), u.entity, u.payload,
            u.offline and " (bez połączenia z brokerem)" or "")
    end
    if #unconfirmed > lost then
        problem("Komendy bez odpowiedzi boneIO w ciągu %d s: %d (ostatnia: %s): wyjście mogło się nie przełączyć albo sterownik nie odpowiada",
            math.floor(CONFIRM_MS / 1000), #unconfirmed - lost, unconfirmed[#unconfirmed])
    end
    if lost > 0 then
        problem("Komendy wysłane, gdy vclu nie miało połączenia z brokerem: %d; nie dotarły do boneIO "
            .. "(na przykład komenda w module wysłana od razu przy starcie, zanim vclu połączy się z brokerem)", lost)
    end

    local out = {
        since = when(diag.started),
        connected = connected,
        controllers = controllers,
        problems = problems,
        unconfirmed = unconfirmed,
    }
    local q = params and params.entity
    if type(q) == "string" and q ~= "" then
        local key = findEntity(q)
        if not key then return nil, "nie ma encji boneIO „" .. q .. "”: podaj id z boneIO (np. salon_sufit) albo nazwę" end
        local watched = entities[key] ~= nil
        local e, obj = describe(key), entities[key]
        if INPUTS[e.kind] and not diag.heard[key] then
            problem("Z wejścia %s nie przyszła żadna wiadomość od %s: naciśnij je i sprawdź jeszcze raz; jeśli dalej nic, "
                .. "boneIO nie wysyła z niego zdarzeń", e.id, when(diag.started))
        end
        out.entity = {
            id = e.id, serial = e.serial, kind = e.kind, type = e.type, name = e.name, path = e.path,
            value = obj and obj:getValue(),
            online = obj and obj:isOnline(),
            messages = diag.heard[key] or 0,
            history = historyOf(key),
        }
        if not watched then
            out.entity.note = "żaden moduł nie używa tej encji, więc vclu słucha jej dopiero od teraz: zapytaj jeszcze raz za chwilę"
        end
    else
        local inputs = {}
        for _, key in ipairs(sortedKeys()) do
            local cfg = catalog[key]
            if INPUTS[cfg.component] and diag.history[key] then
                inputs[#inputs + 1] = { id = cfg.id, serial = cfg.serial, name = nameOf(cfg),
                    messages = diag.heard[key], history = historyOf(key, 10) }
            end
        end
        out.inputs = inputs
    end
    return out
end
plugin._diagnose = diagnose

if type(plugin.action) == "function" then plugin:action("diagnose", diagnose) end

--------------------------------------------------------------------------------
-- Wizard step 2: what the controllers announced
--------------------------------------------------------------------------------

local ORDER = { light = 1, switch = 2, valve = 3, cover = 4, climate = 5, binary_sensor = 6, event = 7, number = 8, sensor = 9 }

-- every entity vclu can expose or listen to, with the suggestion for each
local function listRows()
    local rows = {}
    for _, key in ipairs(sortedKeys()) do
        local e = describe(key)
        if ORDER[e.kind] then
            rows[#rows + 1] = {
                id = slug(e.serial .. "_" .. e.id),
                serial = e.serial,
                entity = e.id,
                kind = e.kind,
                name = e.name,
                area = e.area,
                expose = e.type or "none",
            }
        end
    end
    table.sort(rows, function(a, b)
        if a.serial ~= b.serial then return a.serial < b.serial end
        if a.kind ~= b.kind then return ORDER[a.kind] < ORDER[b.kind] end
        return a.entity < b.entity
    end)
    return rows
end

plugin:discover(function(_, done)
    subscribe()
    local rows = listRows()
    if #rows == 0 then
        done(nil, "no boneIO announced itself: is vclu's MQTT client on the controller's broker, "
            .. "with HA Discovery on in boneIO (prefix homeassistant)?")
        return
    end
    done(rows)
end)

--------------------------------------------------------------------------------
-- Wizard step 3: the module
--------------------------------------------------------------------------------

local BIND_HELPER = [[
-- Keeps a boneIO output and a Grenton DOUT (or a VirtualSwitch) the same, both ways.
-- At the start the object decides: the output follows it.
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
    light = { light = true, switch = true },
    switch = { switch = true, light = true, binary_sensor = true },
    valve = { switch = true, binary_sensor = true },
    cover = { cover = true },
    binary_sensor = { binary_sensor = true },
    climate = { climate = true },
    number = { number = true },
    sensor = { number = true, temperature = true, humidity = true, illuminance = true,
        power = true, energy = true, voltage = true, current = true },
    event = { click = true },
}
local ON_OFF = { light = true, switch = true, valve = true }
local READ_ONLY = { binary_sensor = true, temperature = true, humidity = true, illuminance = true }

plugin:moduleCode(function(cfg, rows)
    local out = {
        "local boneio = Plugin.getPlugin(" .. q(plugin.id) .. ")",
        "if not boneio then return end",
        "",
    }
    if cfg.mode == "all" then
        -- every entity on its own line: comment out what you do not want
        rows = listRows()
        out[#out + 1] = "-- Everything boneIO announced; a new entity: run the wizard again"
    end
    for _, r in ipairs(rows) do
        if ON_OFF[r.kind] and r.bind and r.bind ~= "" then
            out[#out + 1] = BIND_HELPER
            break
        end
    end

    -- binds go last: the object one binds to may be exposed further down
    local devVar, devCount, seen, binding = {}, 0, {}, {}
    for i, r in ipairs(rows) do
        local serial, entity = tostring(r.serial or ""), tostring(r.entity or "")
        local kinds = EXPOSABLE[r.kind]
        if kinds and serial:match("^[%w_%-]+$") and entity:match("^[%w_%-]+$") then
            local id = slug(r.id)
            if id == "" or seen[id] then id = id .. "_" .. i end
            seen[id] = true
            if not devVar[serial] then
                devCount = devCount + 1
                devVar[serial] = "black" .. devCount
                out[#out + 1] = string.format("local %s = boneio:device(%s)", devVar[serial], q(serial))
            end
            local d = devVar[serial]
            local name = tostring(r.name or entity):gsub("%s+", " ")
            local kindsOf = clickKinds(catalog[serial .. "/" .. entity] or {})
            if r.kind == "event" and not (r.expose == "click" and kindsOf) then
                out[#out + 1] = string.format("-- %s: %s:entity(%s):onEvent(function(kind, duration) end)%s",
                    name, d, q(entity), kindsOf and ("  -- " .. table.concat(kindsOf, ", ")) or "")
            else
                local as = r.expose
                local binds = ON_OFF[r.kind] and r.bind and r.bind ~= ""
                -- a local only for an entity that binds: a function has at most 200
                local v = string.format("%s:entity(%s)", d, q(entity))
                if binds then
                    local var = slug(entity)
                    if var:match("^%d") then var = "e_" .. var end
                    out[#out + 1] = string.format("local %s = %s -- %s", var, v, name)
                    v = var
                end
                local cfgOf = catalog[serial .. "/" .. entity] or {}
                if METERS[as] and not METERS[as][cfgOf.unit_of_measurement] then
                    out[#out + 1] = string.format("-- %s: %s is not a unit of %s", name, tostring(cfgOf.unit_of_measurement), as)
                elseif as and kinds[as] then
                    local area = (r.area and r.area ~= "") and (", area = " .. q(r.area)) or ""
                    local extra = ""
                    if READ_ONLY[as] or (as == "number" and r.kind == "sensor") then extra = ", readonly = true" end
                    local sc = METERS[as] and cfgOf.state_class ~= METER_STATE_CLASS[as] and cfgOf.state_class
                    if sc then extra = extra .. ", state_class = " .. q(sc) end
                    if as == "click" then
                        local ks = {}
                        for _, k in ipairs(kindsOf) do ks[#ks + 1] = q(k) end
                        extra = extra .. ", kinds = { " .. table.concat(ks, ", ") .. " }"
                    end
                    out[#out + 1] = string.format("expose(%s, %q, { path = %s, name = %s%s%s })",
                        v, as, q("boneio." .. id), q(r.name), area, extra)
                end
                if binds then binding[#binding + 1] = string.format("bind(%s, %s)", v, q(r.bind)) end
            end
        end
    end
    if #binding > 0 then
        out[#out + 1] = ""
        for _, b in ipairs(binding) do out[#out + 1] = b end
    end
    return table.concat(out, "\n") .. "\n"
end)

return plugin
