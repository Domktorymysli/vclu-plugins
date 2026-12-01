--- Tests for the boneio plugin.
--
-- Run from the repository root:
--   lua plugins/boneio/test.lua
--
-- A fake broker: blk8c7df0 announces two outputs, a cover, a binary input, a button
-- and a sensor the way boneIO Black 1.6 does (topics from its app_black source).

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

local env = harness.install({})
local plugin = dofile(here .. "/init.lua")
plugin._init({})

check("subscribes to boneio and to the discovery", env.subscriptions["boneio/#"] ~= nil
    and env.subscriptions["homeassistant/+/+/+/config"] ~= nil)

local S = "blk8c7df0"
local P = "boneio/" .. S
local DEVICE = '"device":{"identifiers":["' .. P .. '"],"manufacturer":"boneIO","model":"boneIO Black 32x10","name":"boneIO Black"'

local function announce(component, id, stateTopic, extra, area)
    local dev = DEVICE .. (area and (',"suggested_area":"' .. area .. '"') or "") .. "}"
    env.mqttSend("homeassistant/" .. component .. "/" .. S .. "/" .. id .. "/config",
        '{"name":' .. (extra or ('"' .. id .. '"')) .. ',"state_topic":"' .. stateTopic .. '",' .. dev .. '}')
end

-- retained, as the broker hands them over on subscribe
env.mqttSend(P .. "/state", "online")
env.mqttSend(P .. "/output/out01", '{"state": "ON"}')
env.mqttSend(P .. "/output/out02", '{"state": "OFF"}')
env.mqttSend(P .. "/cover/cover01/state", "closed")
env.mqttSend(P .. "/cover/cover01/pos", '{"position": 0}')
env.mqttSend(P .. "/input/in05", "pressed")
env.mqttSend(P .. "/sensor/temp1", '{"state": 21.5}')
announce("light", "out01", P .. "/output/out01", '"Salon sufit"', "Salon")
announce("switch", "out02", P .. "/output/out02", '"Gniazdko"')
announce("cover", "cover01", P .. "/cover/cover01/state", '"Roleta salon"', "Salon")
announce("binary_sensor", "in05", P .. "/input/in05", '"Kontaktron"')
announce("event", "in01", P .. "/input/in01", "null")
announce("sensor", "temp1", P .. "/sensor/temp1", '"Temperatura"')
-- someone else's announcement on the same broker
env.mqttSend("homeassistant/switch/0x1234/relay/config",
    '{"name":"Z2M","state_topic":"zigbee2mqtt/x","device":{"manufacturer":"IKEA"}}')
-- a click left on the broker before vclu started
env.mqttSend(P .. "/input/in01", '{"event_type": "single"}')

--------------------------------------------------------------------------------
-- Factory and states
--------------------------------------------------------------------------------

local black = plugin:device(S)
check("same serial, same device", plugin:device({ serial = S }) == black)
check("bad serial is an error", not pcall(plugin.device, plugin, "boneio/x y"))
check("bad id is an error", not pcall(black.output, black, "out 1"))
check("no setmetatable", io.open(here .. "/init.lua"):read("a"):find("setmetatable%s*%(") == nil)
check("online from its state topic", black:isOnline() == true)

local lamp, plug = black:output("out01"), black:output("out02")
check("same output, same object", black:output("out01") == lamp)
check("retained state reaches an object created later", lamp:getValue() == 1 and plug:getValue() == 0)

local seen = {}
local off = plug:onChange(function(v, old) seen[#seen + 1] = { v, old } end)
plug:switchOn()
local last = env.published[#env.published]
check("switchOn publishes ON to cmd/output/<id>/set", last.topic == P .. "/cmd/output/out02/set" and last.payload == "ON")
check("and does not assume the state", plug:getValue() == 0)
env.mqttSend(P .. "/output/out02", '{"state": "ON"}')
check("the state comes back", plug:isOn() and seen[1][1] == 1 and seen[1][2] == 0)
plug:toggle()
check("toggle", env.published[#env.published].payload == "TOGGLE")
plug:set(nil, 0)
check("set(_, 0) switches off", env.published[#env.published].payload == "OFF")
off()
env.mqttSend(P .. "/output/out02", '{"state": "OFF"}')
check("unsubscribed callback is quiet", #seen == 1)

local cover = black:cover("cover01")
check("cover position from retained pos", cover:getPosition() == 0 and cover:getValue() == 0 and cover:getState() == 0)
cover:setPosition(42.4)
last = env.published[#env.published]
check("setPosition publishes to cmd/cover/<id>/pos", last.topic == P .. "/cmd/cover/cover01/pos" and last.payload == "42")
cover:setPosition(150)
check("position clamped", env.published[#env.published].payload == "100")
cover:stop()
last = env.published[#env.published]
check("stop publishes STOP", last.topic == P .. "/cmd/cover/cover01/set" and last.payload == "STOP")
env.mqttSend(P .. "/cover/cover01/state", "opening")
check("movement up while opening", cover:getState() == 1)
env.mqttSend(P .. "/cover/cover01/pos", '{"position": 60}')
env.mqttSend(P .. "/cover/cover01/state", "open")
check("position and stop", cover:getPosition() == 60 and cover:getState() == 0)

local contact = black:input("in05")
check("binary input from retained pressed", contact:getValue() == 1)
env.mqttSend(P .. "/input/in05", "released")
check("released", contact:getValue() == 0)

local button = black:input("in01")
local clicks = {}
button:onEvent(function(kind, duration) clicks[#clicks + 1] = { kind, duration } end)
check("a click left on the broker is not replayed", #clicks == 0)
env.mqttSend(P .. "/input/in01", '{"event_type": "long", "duration": 1.2}')
check("a live click reaches onEvent", clicks[1] and clicks[1][1] == "long" and clicks[1][2] == 1.2)

check("sensor value from JSON state", black:sensor("temp1"):getValue() == 21.5)
env.mqttSend(P .. "/sensor/temp1", "22")
check("or a plain number", black:sensor("temp1"):getValue() == 22)

env.mqttSend(P .. "/state", "offline")
check("its last will marks it offline", black:isOnline() == false and lamp:isOnline() == false)

--------------------------------------------------------------------------------
-- Wizard: discover from the announcements
--------------------------------------------------------------------------------

local rows, err
plugin._discover({}, function(r, e) rows, err = r, e end)
check("discover answers", rows ~= nil and err == nil)
check("only boneIO's entities", rows and #rows == 6)
local byId = {}
for _, r in ipairs(rows or {}) do byId[r.id] = r end
local r1 = byId["blk8c7df0_out01"]
check("a light output with its name and room", r1 and r1.kind == "output" and r1.expose == "light"
    and r1.name == "Salon sufit" and r1.area == "Salon")
check("a cover", byId["blk8c7df0_cover01"] and byId["blk8c7df0_cover01"].expose == "cover")
check("an event input is a button, named after the device", byId["blk8c7df0_in01"]
    and byId["blk8c7df0_in01"].kind == "button" and byId["blk8c7df0_in01"].name == "boneIO Black")
check("a sensor", byId["blk8c7df0_temp1"] and byId["blk8c7df0_temp1"].expose == "number")
check("outputs first", rows[1].kind == "output")

env.mqttSend("homeassistant/sensor/" .. S .. "/temp1/config", "")
plugin._discover({}, function(r) rows = r end)
check("a removed announcement is gone", #rows == 5)

-- a fresh plugin with nothing announced says where to look
plugin._cleanup()
local none, noneErr
plugin._discover({}, function(r, e) none, noneErr = r, e end)
check("nothing announced says why", none == nil and tostring(noneErr):find("MQTT", 1, true) ~= nil)

--------------------------------------------------------------------------------
-- Module code: loads and runs against a stub runtime
--------------------------------------------------------------------------------

env = harness.install({})
plugin = dofile(here .. "/init.lua")
plugin._init({})
env.mqttSend(P .. "/output/out01", '{"state": "OFF"}')

local mrows = {
    { id = "blk8c7df0_out01", serial = S, kind = "output", entity = "out01", name = 'Salon "sufit"\n]]', area = "Salon",
      expose = "light", bind = "CLU221000002.DOU0001" },
    { id = "blk8c7df0_cover01", serial = S, kind = "cover", entity = "cover01", name = "Roleta", expose = "cover" },
    { id = "blk8c7df0_in05", serial = S, kind = "input", entity = "in05", name = "Kontaktron", expose = "binary_sensor" },
    { id = "blk8c7df0_in01", serial = S, kind = "button", entity = "in01", name = "Przycisk", expose = "none" },
    { id = "blk8c7df0_cover01", serial = S, kind = "cover", entity = "cover01", name = "Roleta", expose = "light" },
    { id = "evil", serial = 'x") os.exit() --', kind = "output", entity = "out1", name = "x", expose = "switch" },
}
local code = plugin._moduleCode({}, mrows)
check("one device per serial", select(2, code:gsub("boneio:device", "")) == 1)
check("the bind helper when an output binds", code:find("local function bind") ~= nil)
check("a button is a hint, not code", code:find('%-%- Przycisk: black1:input%("in01"%)') ~= nil)
check("a serial that is not one is left out", code:find("os.exit", 1, true) == nil)

local dout = { _v = 1, _cbs = {} }
function dout:getValue() return self._v end
function dout:onChange(cb) self._cbs[#self._cbs + 1] = cb end
function dout:switchOn() self._v = 1 for _, cb in ipairs(self._cbs) do cb(1) end end
function dout:switchOff() self._v = 0 for _, cb in ipairs(self._cbs) do cb(0) end end

local exposed = {}
local sandbox = {
    Plugin = { getPlugin = function(id) return id == plugin.id and plugin or nil end },
    _ = { get = function(_, p) return p == "CLU221000002.DOU0001" and dout or nil end },
    expose = function(obj, kind, o) exposed[#exposed + 1] = { obj = obj, kind = kind, opts = o } end,
    Logger = { warn = function() end },
    string = string, tostring = tostring,
}
local fn, loadErr = load(code, "module", "t", sandbox)
check("the module compiles", fn ~= nil)
if not fn then print(loadErr) print(code) end
local ok, runErr = pcall(fn)
check("the module runs", ok)
if not ok then print(runErr) print(code) end
check("light, cover and contact exposed; a cover is never a light", #exposed == 3 and exposed[1].kind == "light"
    and exposed[2].kind == "cover" and exposed[3].kind == "binary_sensor" and exposed[3].opts.readonly == true)
check("a quote and a newline in a name come out as typed", exposed[1].opts.name == mrows[1].name)
check("path from the row id", exposed[1].opts.path == "boneio.blk8c7df0_out01")

-- bind: the output was off (retained), the DOUT on: the DOUT decides at the start
last = env.published[#env.published]
check("at the start the output follows the DOUT", last and last.topic == P .. "/cmd/output/out01/set" and last.payload == "ON")
env.mqttSend(P .. "/output/out01", '{"state": "ON"}')
local n = #env.published
dout:switchOff()
check("the DOUT switches the output", #env.published == n + 1 and env.published[#env.published].payload == "OFF")
env.mqttSend(P .. "/output/out01", '{"state": "OFF"}')
env.mqttSend(P .. "/output/out01", '{"state": "ON"}')   -- the wall button on boneIO
check("the output switches the DOUT", dout:getValue() == 1)

os.exit(harness.report())
