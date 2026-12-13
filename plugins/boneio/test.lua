--- Tests for the boneio plugin.
--
-- Run from the repository root:
--   lua plugins/boneio/test.lua
--
-- testdata/boneio-1.6.6.txt is what boneIO Black 1.6.6 (app_black, run off-device) published
-- on its broker: its Home Assistant announcements and states, with fake Modbus devices
-- (SDM630, SHT30, Thessla Green) from its BONEIO_DEV API. One "topic payload" per line.

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

local capture = {}
for line in io.lines(here .. "/testdata/boneio-1.6.6.txt") do
    local topic, payload = line:match("^(%S+) (.*)$")
    if topic then capture[#capture + 1] = { topic, payload } end
end

-- as plugin.json declares them
local ACTIONS = { diagnose = { params = { entity = { type = "string" } } } }
local env = harness.install({ actions = ACTIONS })
-- as the broker keeps them: everything but a click
local function sendKept(m) env.mqttSend(m[1], m[2], not m[2]:find('"event_type"', 1, true)) end
local plugin = dofile(here .. "/init.lua")
plugin._init({})
check("subscribes to the announcements, not to everything under boneio", env.subscriptions["boneio/#"] == nil
    and env.subscriptions["homeassistant/+/+/+/config"] ~= nil)
-- someone else's announcement on the same broker
env.mqttSend("homeassistant/switch/0x1234/relay/config", '{"name":"Z2M","state_topic":"zigbee2mqtt/x/state"}')
for _, m in ipairs(capture) do sendKept(m) end

local S = "blk5100a1"
local P = "boneio/" .. S
local function lastPublish() return env.published[#env.published] or {} end

--------------------------------------------------------------------------------
-- Everything announced, mapped
--------------------------------------------------------------------------------

local all = plugin:entities()
local byId, types = {}, {}
for _, e in ipairs(all) do
    byId[e.id] = e
    types[e.type or "-"] = (types[e.type or "-"] or 0) + 1
end
check("every boneIO announcement, nobody else's", #all == 75 and byId["relay"] == nil)
check("lights (outputs and a group)", byId.salon_sufit.type == "light" and byId.salon_wszystko.type == "light")
check("a switch, a valve, a schedule, a virtual switch", byId.gniazdko.type == "switch" and byId.grzejnik_salon.type == "switch"
    and byId.podlewanie_rano.type == "switch" and byId.tryb_goscie.type == "switch")
check("a cover, a thermostat, an input", byId.roleta_salon.type == "cover" and byId.termostat_salon.type == "climate"
    and byId.kontaktron_taras.type == "binary_sensor")
check("Modbus: meter, sensor, recuperator", byId["125_sdm630_voltagephase1"].type == "voltage"
    and byId["125_sht30_temperature"].type == "temperature" and byId["125_thessla_manualspeedstatus"].type == "number")
check("one id announced twice keeps both", byId["125_thessla_operationmode"].kind == "binary_sensor"
    and byId["125_thessla_operationmode_number"].kind == "number")
-- a device that is not boneIO announcing under a boneIO serial and id
env.mqttSend("homeassistant/binary_sensor/" .. S .. "/salon_sufit/config", '{"name":"Z2M","state_topic":"zigbee2mqtt/x/state"}')
env.mqttSend("homeassistant/binary_sensor/" .. S .. "/salon_sufit/config", "")
check("another device's announcement does not rename a boneIO entity", (function()
    for _, e in ipairs(plugin:entities(S)) do
        if e.id == "salon_sufit" then return e.kind == "light" end
    end
end)() and #plugin:entities() == 75)
env.mqttSend("homeassistant/sensor/" .. S .. "/salon_sufit/config", "")
check("nor does its removal remove one", #plugin:entities() == 75)
check("a Modbus switch without a command is read-only", byId["125_thessla_wintersummermodestatus"].type == "binary_sensor")
check("a sensor that is not a number is not exposed", byId["podlewanie_rano_next_fire"] == nil
    or byId["podlewanie_rano_next_fire"].type == nil)
check("a button is a click, diagnostics are not exposed", byId.przycisk_salon.type == "click"
    and byId.cpu_usage.type == nil and byId.security_alert.type == nil and byId.security_event.type == nil)
check("names, rooms, paths", byId.salon_sufit.name == "Salon sufit" and byId.salon_sufit.area == "Salon"
    and byId.salon_sufit.path == "boneio.blk5100a1_salon_sufit")
check("a Modbus entity is named with its device", byId["125_sht30_temperature"].name:find("SHT30", 1, true) ~= nil
    and byId.salon_sufit.name == "Salon sufit")
check("a read-only number", byId["125_sht30_temperature"].readonly == nil and byId["125_sdm630_totalpowerva"].readonly == true)
check("meters as power, energy, voltage, current", byId["125_sdm630_totalpowerwatt"].type == "power"
    and byId["125_sdm630_importenergykwhtotal"].type == "energy" and byId["125_sdm630_currentphase1"].type == "current"
    and byId["125_sdm630_voltagephase1"].readonly == nil)
check("without a class, or in a unit vclu does not take, a number", byId["125_sdm630_totalpowerva"].type == "number"
    and byId["125_sdm630_linetoneutralavgvolts"].type == "number")
check("a meter's state class only where it is not the type's own", byId["125_sdm630_importenergykwhtotal"].state_class == nil)
check("the unit for expose", byId["125_sdm630_importenergykwhtotal"].object:getMeta().unit == "kWh")

--------------------------------------------------------------------------------
-- States and commands
--------------------------------------------------------------------------------

local black = plugin:device(S)
check("same serial, same device", plugin:device({ serial = S }) == black)
check("bad serial or id is an error", not pcall(plugin.device, plugin, "a b") and not pcall(black.entity, black, "x y"))
check("no setmetatable", io.open(here .. "/init.lua"):read("a"):find("setmetatable%s*%(") == nil)
check("online", black:isOnline() == true and black:entity("salon_sufit"):isOnline())

local lamp = black:entity("salon_sufit")
check("same entity, same object", black:entity("salon_sufit") == lamp and byId.salon_sufit.object == lamp)
check("light state from its topic", lamp:getValue() == 0)
lamp:switchOn()
check("switchOn publishes payload_on to its command topic", lastPublish().topic == P .. "/cmd/output/salon_sufit/set"
    and lastPublish().payload == "ON")
check("and waits for the state", lamp:getValue() == 0)
local seen = {}
lamp:onChange(function(v, old) seen[#seen + 1] = { v, old } end)
env.mqttSend(P .. "/output/salon_sufit", '{"state": "ON"}')
check("the state comes back", lamp:isOn() and seen[1][1] == 1 and seen[1][2] == 0)

black:entity("salon_wszystko"):switchOff()
check("a group has its own command", lastPublish().topic == P .. "/cmd/group/salon_wszystko/set")
check("the valve's state", black:entity("grzejnik_salon"):getValue() == 0)
black:entity("tryb_goscie"):toggle()
check("toggle of a virtual switch", lastPublish().topic == P .. "/cmd/virtual_switch/tryb_goscie/set" and lastPublish().payload == "ON")

local cover = black:entity("roleta_salon")
check("cover position and movement", cover:getPosition() == 100 and cover:getState() == 0)
cover:setPosition(30.4)
check("setPosition", lastPublish().topic == P .. "/cmd/cover/roleta_salon/pos" and lastPublish().payload == "30")
cover:stop()
check("stop", lastPublish().topic == P .. "/cmd/cover/roleta_salon/set"
    and tostring(lastPublish().payload):upper() == "STOP")
env.mqttSend(P .. "/cover/roleta_salon/state", "closing")
env.mqttSend(P .. "/cover/roleta_salon/pos", '{"position": 85}')
check("moving down", cover:getState() == 2 and cover:getValue() == 85)

local thermostat = black:entity("termostat_salon")
check("thermostat: room temperature, target, mode", thermostat:getValue() == 21.5 and thermostat:getTarget() == 21
    and thermostat:getMode() == "heat" and thermostat:getAction() == "idle")
thermostat:setSetpoint(22.5)
check("setSetpoint", lastPublish().topic == P .. "/cmd/climate/termostat_salon/temperature/set" and lastPublish().payload == "22.5")
thermostat:setMode("off")
check("setMode", lastPublish().topic == P .. "/cmd/climate/termostat_salon/mode/set" and lastPublish().payload == "off")

local duration = black:entity("pompa_ogrod_duration")
check("a number", duration:getValue() == 300)
duration:setValue(600)
check("a number is written", lastPublish().topic == P .. "/cmd/output/pompa_ogrod/set_duration" and lastPublish().payload == "600")

local volts = black:entity("125_sdm630_voltagephase1")
check("a Modbus value from its field, rounded", type(volts:getValue()) == "number"
    and volts:getValue() == math.floor(volts:getValue() * 100 + 0.5) / 100)
env.mqttSend(P .. "/modbus/125_sdm630/0", '{"voltage_phase1": 231.456, "voltage_phase2": 230.1}')
check("one topic, many entities", volts:getValue() == 231.46 and black:entity("125_sdm630_voltagephase2"):getValue() == 230.1)
check("a Modbus device has its own availability", volts:isOnline())
env.mqttSend(P .. "/modbus/125_sdm630/state", "offline")
check("and goes offline alone", not volts:isOnline() and lamp:isOnline())
env.mqttConnect(false)
check("without the broker nothing is online", not lamp:isOnline() and black:isOnline() == false)
env.mqttConnect(true)
check("and back with it", lamp:isOnline() and black:isOnline() == true)

local modbus = env.subscriptions[P .. "/modbus/125_sdm630/0"]
local fields = modbus and #modbus or 0
check("one subscription for a Modbus register, a callback per entity", fields > 5)
for _, m in ipairs(capture) do sendKept(m) end
check("the same announcements again subscribe nothing more", #env.subscriptions[P .. "/modbus/125_sdm630/0"] == fields)
env.mqttSend("homeassistant/sensor/" .. S .. "/125_sdm630_voltagephase2/config", "", true)
check("a removed entity lets its topic go", #env.subscriptions[P .. "/modbus/125_sdm630/0"] == fields - 1)
env.mqttSend("homeassistant/sensor/" .. S .. "/gone/config", '{"name":"Gone","state_topic":"' .. P .. '/gone"}', true)
env.mqttSend(P .. "/gone", "7", true)
local gone = black:entity("gone")
check("a new entity gets its topic's retained value", gone:getValue() == 7)
env.mqttSend("homeassistant/sensor/" .. S .. "/gone/config", "", true)
check("and lets it go when removed", env.subscriptions[P .. "/gone"] == nil)
for _, m in ipairs(capture) do sendKept(m) end

local contact = black:entity("kontaktron_taras")
check("binary input", contact:getValue() == 0)
env.mqttSend(P .. "/input/kontaktron_taras", "pressed")
check("pressed", contact:getValue() == 1)

local clicks = {}
black:entity("przycisk_salon"):onEvent(function(kind, d) clicks[#clicks + 1] = { kind, d } end)
env.mqttSend(P .. "/input/przycisk_salon", '{"event_type": "long", "duration": 1.2}')
check("a live click reaches onEvent", clicks[1] and clicks[1][1] == "long" and clicks[1][2] == 1.2)
local named = {}
black:entity("przycisk_salon"):onEvent("OnDoubleClick", function() named[#named + 1] = "double" end)
env.mqttSend(P .. "/input/przycisk_salon", '{"event_type": "single"}')
env.mqttSend(P .. "/input/przycisk_salon", '{"event_type": "double"}')
check("onEvent by name, as expose click asks", #named == 1 and #clicks == 3)
check("a named event vclu does not know is refused", not pcall(black:entity("przycisk_salon").onEvent,
    black:entity("przycisk_salon"), "OnHold", function() end))
check("a button's kinds", (function()
    for _, e in ipairs(plugin:entities(S)) do
        if e.id == "przycisk_salon" then return table.concat(e.kinds or {}, ",") == "single,double,long" end
    end
end)())

env.mqttSend(P .. "/state", "offline")
check("its last will", black:isOnline() == false and not lamp:isOnline())

--------------------------------------------------------------------------------
-- Kept across a restart: the objects are there before the broker sends anything
--------------------------------------------------------------------------------

env.runTimers()
check("the announcements are kept", type(env.kv.catalog) == "table" and env.kv.catalog[S .. "/salon_sufit"] ~= nil)
env.mqttSend("homeassistant/switch/" .. S .. "/gniazdko/config", "")
env.runTimers()
check("a removed one is dropped", env.kv.catalog[S .. "/gniazdko"] == nil)

local kept = env.kv.catalog
plugin._cleanup()
env = harness.install({ actions = ACTIONS })
env.kv.catalog = kept
plugin = dofile(here .. "/init.lua")
plugin._init({})
check("after a restart, before any message", #plugin:entities() == 74)
local lamp2 = plugin:device(S):entity("salon_sufit")
check("no value yet", lamp2:getValue() == nil)
env.mqttSend(P .. "/output/salon_sufit", '{"state": "ON"}')
check("the first state fills it", lamp2:getValue() == 1)

--------------------------------------------------------------------------------
-- Wizard
--------------------------------------------------------------------------------

for _, m in ipairs(capture) do sendKept(m) end
local rows, err
plugin._discover({}, function(r, e) rows, err = r, e end)
check("discover answers", rows ~= nil and err == nil)
local rowById = {}
for _, r in ipairs(rows or {}) do rowById[r.entity] = r end
check("every kind the wizard knows, without the update entity", rows and #rows == 74 and rowById.firmware == nil)
check("lights first", rows[1].kind == "light")
check("a suggestion per row", rowById.salon_sufit.expose == "light" and rowById.przycisk_salon.expose == "click"
    and rowById.cpu_usage.expose == "none")

plugin._cleanup()
local none, noneErr
plugin._discover({}, function(r, e) none, noneErr = r, e end)
check("nothing announced says why", none == nil and tostring(noneErr):find("MQTT", 1, true) ~= nil)

--------------------------------------------------------------------------------
-- Module code: loads and runs against a stub runtime
--------------------------------------------------------------------------------

env = harness.install({ actions = ACTIONS })
plugin = dofile(here .. "/init.lua")
plugin._init({})
for _, m in ipairs(capture) do sendKept(m) end

local function run(code, dout)
    local exposed = {}
    local sandbox = {
        Plugin = { getPlugin = function(id) return id == plugin.id and plugin or nil end },
        _ = { get = function(_, p) return p == "CLU221000002.DOU0001" and dout or nil end },
        expose = function(obj, kind, o) exposed[#exposed + 1] = { obj = obj, kind = kind, opts = o } end,
        Logger = { warn = function() end },
        ipairs = ipairs, string = string, tostring = tostring,
    }
    local fn, loadErr = load(code, "module", "t", sandbox)
    if not fn then print(loadErr) print(code) return nil end
    local ok, runErr = pcall(fn)
    if not ok then print(runErr) print(code) return nil end
    return exposed
end

local everything = run(plugin._moduleCode({ mode = "all" }, {}))
check("mode all: one expose per entity that has a type", everything and #everything == types.light + types.switch
    + types.cover + types.climate + types.binary_sensor + types.number + (types.temperature or 0) + (types.humidity or 0)
    + types.power + types.energy + types.voltage + types.current + types.click)
local allCode = plugin._moduleCode({ mode = "all" }, {})
check("mode all: written out, no loop", not allCode:find("entities()", 1, true)
    and allCode:find('expose(black1:entity("salon_sufit"), "light"', 1, true) ~= nil)
check("mode all: a button with its kinds", (function()
    for _, x in ipairs(everything or {}) do
        if x.kind == "click" then return table.concat(x.opts.kinds or {}, ",") == "single,double,long" end
    end
end)())

local mrows = {
    { id = "blk5100a1_salon_sufit", serial = S, kind = "light", entity = "salon_sufit", name = 'Salon "sufit"\n]]',
      area = "Salon", expose = "light", bind = "CLU221000002.DOU0001" },
    { id = "blk5100a1_roleta_salon", serial = S, kind = "cover", entity = "roleta_salon", name = "Roleta", expose = "cover" },
    { id = "blk5100a1_125_sht30_temperature", serial = S, kind = "sensor", entity = "125_sht30_temperature",
      name = "Temperatura", expose = "temperature" },
    { id = "blk5100a1_przycisk_salon", serial = S, kind = "event", entity = "przycisk_salon", name = "Przycisk", expose = "none" },
    { id = "blk5100a1_roleta_salon", serial = S, kind = "cover", entity = "roleta_salon", name = "Roleta", expose = "light" },
    { id = "evil", serial = 'x") os.exit() --', kind = "light", entity = "a", name = "x", expose = "light" },
}
-- a meter counting both ways, and a unit vclu does not take for power
env.mqttSend("homeassistant/sensor/" .. S .. "/net/config", '{"name":"Net","state_topic":"' .. P
    .. '/net","device_class":"energy","unit_of_measurement":"kWh","state_class":"total"}', true)
check("a state class that is not the type's own is kept", plugin:device(S):entity("net") and (function()
    for _, e in ipairs(plugin:entities(S)) do if e.id == "net" then return e.state_class == "total" end end
end)())
mrows[#mrows + 1] = { id = "net", serial = S, kind = "sensor", entity = "net", name = "Net", expose = "energy" }
mrows[#mrows + 1] = { id = "va", serial = S, kind = "sensor", entity = "125_sdm630_totalpowerva", name = "VA", expose = "power" }
local code = plugin._moduleCode({ mode = "each" }, mrows)
check("the state class in the module", code:find('expose(black1:entity("net"), "energy", { path = "boneio.net", name = "Net", state_class = "total" })', 1, true) ~= nil)
check("power in VA is a comment, not an expose that fails", code:find("-- VA: VA is not a unit of power", 1, true) ~= nil
    and code:find('"125_sdm630_totalpowerva"', 1, true) == nil)
check("one device per serial", select(2, code:gsub("boneio:device", "")) == 1)
check("a button not exposed is a hint, not code, with the kinds it sends", code:find('%-%- Przycisk: black1:entity%("przycisk_salon"%)[^\n]*%-%- single, double, long\n') ~= nil)
local clickCode = plugin._moduleCode({ mode = "each" }, {
    { id = "k", serial = S, kind = "event", entity = "przycisk_kuchnia", name = "Kuchnia", expose = "click" },
    { id = "s", serial = S, kind = "event", entity = "security_event", name = "S", expose = "click" },
})
check("a button exposed as a click, with its kinds", clickCode:find('expose(black1:entity("przycisk_kuchnia"), "click", '
    .. '{ path = "boneio.k", name = "Kuchnia", kinds = { "single", "double", "long" } })', 1, true) ~= nil)
check("an event without clicks stays a hint", clickCode:find('-- S: black1:entity("security_event")', 1, true) ~= nil)
check("a bind comes after every expose", code:find("bind%(salon_sufit") > code:find('expose%(black1:entity%("125_sht30_temperature"%)'))
check("a serial that is not one is left out", code:find("os.exit", 1, true) == nil)
check("no local per entity, only for one that binds", select(2, code:gsub("\nlocal [%w_]+ =", "")) == 2
    and code:find('expose(black1:entity("roleta_salon"), "cover"', 1, true) ~= nil)

local dout = { _v = 1, _cbs = {} }
function dout:getValue() return self._v end
function dout:onChange(cb) self._cbs[#self._cbs + 1] = cb end
function dout:switchOn() self._v = 1 for _, cb in ipairs(self._cbs) do cb(1) end end
function dout:switchOff() self._v = 0 for _, cb in ipairs(self._cbs) do cb(0) end end
local n = #env.published
local exposed = run(code, dout)
check("light, cover, temperature, energy; a cover is never a light", exposed and #exposed == 4 and exposed[1].kind == "light"
    and exposed[2].kind == "cover" and exposed[3].kind == "temperature" and exposed[3].opts.readonly == true)
check("a quote and a newline in a name come out as typed", exposed and exposed[1].opts.name == mrows[1].name)
check("bind: the light (off) follows the DOUT (on) at the start", #env.published == n + 1
    and lastPublish().topic == P .. "/cmd/output/salon_sufit/set" and lastPublish().payload == "ON")
env.mqttSend(P .. "/output/salon_sufit", '{"state": "ON"}')
dout:switchOff()
check("the DOUT switches the light", lastPublish().payload == "OFF")
env.mqttSend(P .. "/output/salon_sufit", '{"state": "OFF"}')
env.mqttSend(P .. "/output/salon_sufit", '{"state": "ON"}')   -- the wall button on boneIO
check("the light switches the DOUT", dout:getValue() == 1)

--------------------------------------------------------------------------------
-- Diagnosis
--------------------------------------------------------------------------------

env = harness.install({ actions = ACTIONS })
plugin = dofile(here .. "/init.lua")
plugin._init({})
for _, m in ipairs(capture) do sendKept(m) end
local function joined(t) return table.concat(t or {}, "\n") end

-- nobody asked for the inputs (no module, no wizard): they are heard anyway
env.mqttSend(P .. "/input/przycisk_kuchnia", '{"event_type": "single"}')
env.mqttSend(P .. "/input/przycisk_kuchnia", '{"event_type": "double"}')
local d = env.callAction("diagnose", {})
check("diagnose: a controller with its firmware and address", d and d.connected == true and #d.controllers == 1
    and d.controllers[1].serial == S and d.controllers[1].firmware == "1.6.6" and d.controllers[1].ip == "192.0.2.10"
    and d.controllers[1].online == true and d.controllers[1].disconnects == 0)
check("diagnose: nothing wrong", d and #d.problems == 0, joined(d and d.problems))
check("diagnose: an input's presses without a module", (function()
    for _, i in ipairs(d and d.inputs or {}) do
        if i.id == "przycisk_kuchnia" then
            return i.messages == 2 and i.history[1]:find(" single$") ~= nil and i.history[2]:find(" double$") ~= nil
        end
    end
end)())

local one = env.callAction("diagnose", { entity = "Przycisk kuchnia" })
check("diagnose: one entity by its name", one and one.entity and one.entity.id == "przycisk_kuchnia"
    and one.entity.messages == 2 and #one.entity.history == 2 and one.inputs == nil)
local quiet = env.callAction("diagnose", { entity = "przycisk_salon" })
check("diagnose: an input nothing came from is a problem", quiet and quiet.entity.messages == 0
    and joined(quiet.problems):find("przycisk_salon", 1, true) ~= nil)
local function subscribed()
    local n = 0
    for _ in pairs(env.subscriptions) do n = n + 1 end
    return n
end
local before = subscribed()
local none, noneErr = env.callAction("diagnose", { entity = "nie_ma" })
check("diagnose: an unknown entity says so", none == nil and tostring(noneErr):find("nie_ma", 1, true) ~= nil)
check("diagnose: looking for it subscribes nothing", subscribed() == before)
env.mqttSend("homeassistant/switch/" .. S .. "/lazienka_lustro/config", '{"name": "Łazienka lustro", '
    .. '"state_topic": "' .. P .. '/output/lazienka_lustro", "command_topic": "' .. P .. '/cmd/output/lazienka_lustro/set", '
    .. '"device": {"identifiers": ["boneio/' .. S .. '"], "manufacturer": "boneIO", "name": "boneIO Sim"}}', true)
local mirror = env.callAction("diagnose", { entity = "ŁAZIENKA LUSTRO" })
check("diagnose: a name with Polish capitals", mirror and mirror.entity and mirror.entity.id == "lazienka_lustro")
check("diagnose: an entity no module used says vclu listens from now", mirror and mirror.entity.note ~= nil
    and env.callAction("diagnose", { entity = "lazienka_lustro" }).entity.note == nil)

for _ = 1, 60 do env.mqttSend(P .. "/input/przycisk_kuchnia", '{"event_type": "single"}') end
check("diagnose: an input keeps its last 50", #env.callAction("diagnose", { entity = "przycisk_kuchnia" }).entity.history == 50)

-- a command boneIO answers, and one it does not
env.runTimers()
local lamp = plugin:device(S):entity("salon_sufit")
lamp:switchOn()
env.mqttSend(P .. "/output/salon_sufit", '{"state": "ON"}')
env.runTimers()
check("diagnose: an answered command is fine", #env.callAction("diagnose", {}).unconfirmed == 0)
local blinds = plugin:device(S):entity("roleta_salon")
blinds:open()
env.runTimers()
check("diagnose: opening an open cover waits for no answer", blinds:getPosition() == 100 and #env.callAction("diagnose", {}).unconfirmed == 0)
lamp:switchOff()
env.runTimers()
d = env.callAction("diagnose", {})
check("diagnose: a command without an answer", #d.unconfirmed == 1 and d.unconfirmed[1]:find("salon_sufit", 1, true) ~= nil
    and joined(d.problems):find("bez odpowiedzi", 1, true) ~= nil)

-- two quick commands, one answer
lamp:switchOff()
lamp:switchOn()
env.mqttSend(P .. "/output/salon_sufit", '{"state": "ON"}')
env.runTimers()
check("diagnose: two commands want two answers", #env.callAction("diagnose", {}).unconfirmed == 2)

env.mqttSend(P .. "/state", "offline")
d = env.callAction("diagnose", {})
check("diagnose: the controller offline and its disconnect", d.controllers[1].online == false
    and d.controllers[1].disconnects == 1 and d.controllers[1].offline_since ~= nil
    and joined(d.problems):find("offline", 1, true) ~= nil and joined(d.problems):find("rozłączenia: 1", 1, true) ~= nil)
env.mqttSend(P .. "/state", "online")
check("diagnose: back online", env.callAction("diagnose", {}).controllers[1].offline_since == nil)

env.mqttUp = false
lamp:switchOn()
d = env.callAction("diagnose", {})
check("diagnose: without the broker", joined(d.problems):find("Klient", 1, true) ~= nil and d.controllers[1].online == false)
check("diagnose: a command sent without the broker", d.unconfirmed[#d.unconfirmed]:find("bez połączenia", 1, true) ~= nil
    and joined(d.problems):find("nie miało połączenia z brokerem: 1", 1, true) ~= nil)
env.mqttUp = true

lamp:switchOff()
plugin._cleanup()
plugin._init({})
env.runTimers()
d = env.callAction("diagnose", {})
check("diagnose: a cleanup forgets the history and a command still waiting", d and #d.unconfirmed == 0 and #(d.inputs or {}) == 0)

env = harness.install({ actions = ACTIONS })
plugin = dofile(here .. "/init.lua")
plugin._init({})
check("diagnose: nobody announced", joined(env.callAction("diagnose", {}).problems):find("HA Discovery", 1, true) ~= nil)

os.exit(harness.report())
