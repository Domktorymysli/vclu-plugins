--- Tests for the skylight plugin. Run from the repository root:
--   lua plugins/skylight/test.lua

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

-- A lamp as two real Hyperbars answer (H-BAR FXS 1.8.2, FXL 1.7.5): an unknown command
-- repeats the previous answer. What it does on commands follows the two HA integrations.
local function newLamp(led, schedule, clock)
    return { mode = 1, led = led, schedule = schedule, clock = clock, last = "", down = false, deaf = false }
end
local small = newLamp("19000\t921\t454\t0\t866\t92\t59\t970", "6;45;0;27;0:7;45;0;3;95:16;30;0;6;95:18;0;0;27;0:",
    "1\t2026\t12\t27\t14\t08\t20")
local big = newLamp("19000\t474\t709\t628\t229\t100\t59\t1032",
    "10;0;0;3;0:11;0;0;6;55:11;30;0;6;90:15;0;0;56;90:17;0;0;56;40:18;15;0;56;0:22;0;0;56;0:",
    "1\t2026\t12\t27\t14\t08\t20")
local hosts = { ["192.168.1.60"] = small, ["192.168.1.61"] = big }
-- State shared with callbacks sits in a table: on gopher-lua a pcall that catches an error
-- detaches the locals captured before it. refuse: a query pattern answered with a network error
local T = {}

local function answer(l, q)
    if q == "ctrl=g0" then return "4400F3004201\t48002D004200410052002000460058005300\t34CDB0000001\t1\t\t0" end
    if q == "ctrl=g1" then return "\n" .. l.clock end
    if q == "ctrl=g2" then return "\n" .. l.led end
    if q == "ctrl=g30" then return "\n" .. l.mode .. "\t1\t5\t2" end
    if q == "ctrl=g31" then return l.schedule end
    if l.deaf then return l.last end
    if q == "params=9" then l.mode = 0 return "Lamp is turned off." end
    if q == "params=a" then l.mode = 1 return "Lamp is turned on." end
    local colour, brightness = q:match("^ctrl=74.*k(%d+)l([%d%.]+)m$")
    if colour then
        l.mode = 2
        l.led = l.led:gsub("\t[^\t]+\t[^\t]+(\t[^\t]+)$", "\t" .. brightness .. "\t" .. colour .. "%1")
        return "LED_PWM all channels diagnostic."
    end
    return l.last
end

local env = harness.install({
    http = function(req)
        local ip, q = req.url:match("^http://([^/]+)/scheduleSettings%?(.*)$")
        local l = hosts[ip]
        if not l or l.down or (T.refuse and q:find(T.refuse)) then return { err = "timeout" } end
        l.last = answer(l, q)
        return { status = 200, body = l.last }
    end
})
local plugin = dofile(here .. "/init.lua")

local function sent(from)
    local out = {}
    for i = from + 1, #env.http do
        local q = env.http[i].url:match("%?(.*)$")
        if not q:find("^ctrl=g") then out[#out + 1] = q end
    end
    return table.concat(out, " ")
end

-- Factory
check("create without ip is an error", not pcall(function() plugin:create({}) end))
local dol = plugin:create({ id = "dol", ip = "192.168.1.60", name = "Dół" })
local gora = plugin:create({ id = "gora", ip = "192.168.1.61" })
check("a duplicate id returns the same lamp", plugin:create({ id = "dol", ip = "192.168.1.99" }) == dol)
check("two lamps, polling each", #plugin:getLamps() == 2 and env.pollers.skylight_dol.started
    and env.pollers.skylight_gora.started)
check("methods are on the instance", type(rawget(dol, "manual")) == "function")
local src = io.open(here .. "/init.lua"):read("*a")
check("plugin does not call setmetatable", src:find("setmetatable%s*%(") == nil)
check("the pages that answer with the Wi-Fi password are not read",
    src:find("ctrl=g4", 1, true) == nil and src:find("/statusPage", 1, true) == nil)
check("not seeded before the first reading", dol._seeded == false)

-- Reading
local _, got = env.tick("skylight_dol")
env.tick("skylight_gora")
local s = dol:getState()
check("a poll ends without an error", got.err == nil)
check("model and MAC", s.model == "H-BAR FXS" and s.mac == "34CDB0000001")
check("text outside ASCII is decoded", dol._info.name == "Dół")
check("on the schedule", s.mode == "auto" and s.brightness == 95 and dol:isOn() and dol._seeded)
check("colour of the nearer point", s.colour == "A7" and gora:getColour() == "F7")
check("channels in percent of the full PWM", s.channels[1] == 94.9 and s.channels[4] == 89.3)
check("the schedule is readable", s.schedule[2].time == "07:45" and s.schedule[2].colour == "A4")

small.clock = "1\t2026\t12\t27\t07\t15\t00"
env.tick("skylight_dol")
check("brightness rises between points", dol:getBrightness() == 48)
small.clock = "1\t2026\t12\t27\t23\t00\t00"
env.tick("skylight_dol")
check("night on the schedule is off", not dol:isOn() and dol:getMode() == "auto")
small.clock = "1\t2026\t12\t27\t14\t08\t20"
env.tick("skylight_dol")

-- Commands
local changes = {}
local unsubscribe = dol:onChange(function(v, old) changes[#changes + 1] = { v, old } end)
local n = #env.http
dol:manual("B5", 60, function(st, err) T.res = st T.fault = err end)
env.runTimers()
check("manual stops the schedule, then sets the channels",
    sent(n) == "params=9 ctrl=7455.8h55.8i12j54k14l60m")
check("manual is confirmed by reading", T.res and T.res.mode == "manual" and T.res.colour == "B5"
    and T.res.brightness == 60 and T.fault == nil)
check("onChange gets 0..1", #changes == 1 and changes[1][1] == 0.6 and changes[1][2] == 0.95)

n = #env.http
dol:setBrightness(30)
env.runTimers()
check("in manual only the levels go out, colour kept", sent(n) == "ctrl=7427.9h27.9i6j27k14l30m")

n = #env.http
dol:setBrightness(31)
dol:manual(nil, 32, function(_, err) T.replaced = err end)
dol:setBrightness(33)
for _ = 1, 3 do env.runTimers() end
check("only the newest waiting command goes out", T.replaced == "replaced by a newer command"
    and not sent(n):find("l32m") and sent(n):find("l33m") and dol:getBrightness() == 33)

n = #env.http
dol:switchOn()
check("on right after a brightness keeps it", sent(n) == "")
dol._manualAt = os.time() - 10
dol:switchOn()
env.runTimers()
check("on is the schedule", sent(n) == "params=a" and dol:getMode() == "auto")
n = #env.http
dol:switchOff()
env.runTimers()
check("off", sent(n) == "params=9" and dol:getMode() == "off" and dol:getValue() == 0)
dol:auto()
env.runTimers()
n = #env.http
dol:setValue(0.5)
env.runTimers()
check("dimming the schedule keeps its colour", sent(n):find("k6l50m$"))
dol:setBrightness(0)
env.runTimers()
check("brightness 0 is off", dol:getMode() == "off")

unsubscribe()
local count = #changes
dol:auto()
env.runTimers()
check("onChange unsubscribes", #changes == count)

for _, bad in ipairs({ "G1", "A11", "A0", 60, -1, 1.5 }) do
    check("colour " .. tostring(bad) .. " is refused", not pcall(function() dol:manual(bad, 50) end))
end
check("a brightness that is not a number is refused", not pcall(function() dol:manual("B5", "x") end))

-- Dashboard widget
local spec = env.widgets.lamp
local function values() return spec.values({ lamp = "dol" }) end
local nodes = env.drawWidget("lamp", { lamp = "dol" })
check("the widget draws", nodes ~= nil and #nodes > 60)
local _, missing = env.drawWidget("lamp", { lamp = "x" })
check("a widget of an unknown lamp says so", missing and missing:find("no lamp"))
local v = values()
local total
check("colours are the ones SLcontrol shows, in sRGB", v.colour == "#e8ffd1" and dol:getState().hex == "#e8ffd1" and v.c2_1 == "#e1f6ff")
check("the day is drawn from the lamp's schedule", v.s0 and v.s4 and not v.s5 and v.y2 < v.y1 and v.now > 40)
spec.actions.colour({ lamp = "dol" }, 14)
v = values()
check("a tapped colour shows at once, brightness kept", v.mode == "manual" and v.index == 14 and v.level == 95)
spec.actions.step({ lamp = "dol" }, -5)
spec.actions.step({ lamp = "dol" }, -5)
check("quick taps on minus add up", values().level == 85)
for _ = 1, 3 do env.runTimers() end
check("and reach the lamp", dol:getBrightness() == 85 and dol:getColour() == "B5" and dol._target == nil)
spec.actions.mode({ lamp = "dol" }, "off")
env.runTimers()
spec.actions.mode({ lamp = "dol" }, "manual")
env.runTimers()
check("manual after off comes back as it was", dol:getBrightness() == 85 and dol:getColour() == "B5")
spec.actions.mode({ lamp = "dol" }, "auto")
env.runTimers()
check("back on the schedule", values().mode == "auto" and values().status == "auto")

-- Failures
T.refuse = "^ctrl=74"
n = #env.http
T.fault = nil
dol:manual("B5", 60, function(_, err) T.fault = err end)
check("a colour that fails is reported", small.mode == 0 and T.fault == "timeout" and env.kv["restore:dol"])
T.refuse = nil
dol:refresh()
env.runTimers()
check("and the next reading puts the schedule back", small.mode == 1 and dol:getMode() == "auto"
    and env.kv["restore:dol"] == nil)
dol:off()
env.runTimers()
dol:refresh()
check("a lamp switched off on purpose stays off", small.mode == 0)
dol:auto()
env.runTimers()
check("and the next command works", dol:isOnline())

small.deaf = true
T.fault = nil
dol:off(function(_, err) T.fault = err end)
env.runTimers()
dol._refusedSeen = values().status == "refused"
check("a command the lamp ignores is reported", T.fault and T.fault:find("did not take")
    and dol._refusedSeen)
small.deaf = false
dol:refresh()
check("the next good reading clears it", values().status == "auto" and dol:getBrightness() == 95)

T.clock = small.clock
small.clock = "0\t1970\t1\t1\t0\t5\t0"
dol:refresh()
check("a lamp without the time still works", dol:isOnline() and dol:getMode() == "auto"
    and dol:getBrightness() == 95 and not values().known and not values().now)
small.clock = T.clock
dol:refresh()

dol:toggle()
check("off is reported at once", not dol:isOn() and dol:getValue() == 0)
dol:toggle()
for _ = 1, 3 do env.runTimers() end
check("two quick toggles come back on", dol:isOn() and small.mode == 1)

dol:off()
env.runTimers()
n = #env.http
spec.actions.step({ lamp = "dol" }, -5)
check("minus does not light a lamp that is off", sent(n) == "")
dol:auto()
env.runTimers()

T.schedule = small.schedule
small.schedule = ""
for h = 0, 34 do
    small.schedule = small.schedule .. math.floor(h / 2) .. ";" .. (h % 2 * 30) .. ";0;14;50:"
end
dol:refresh()
total = 0
for _ in pairs(values()) do total = total + 1 end
check("a very long schedule stays under vclu's 500 values", total < 480 and values().s29 and not values().s30)
small.schedule = T.schedule
dol:refresh()

small.down = true
_, got = env.tick("skylight_dol")
check("a lamp that does not answer is offline", got.err == "timeout" and not dol:isOnline()
    and values().status == "offline")
check("the other lamp is not affected", gora:isOnline())
small.down = false
small.led = "1\t2026\t12\t27\t14\t08\t20"
_, got = env.tick("skylight_dol")
check("a repeated answer is not taken for a reading", got.err and got.err:find("unexpected answer"))

big.mode = 0
env.kv["restore:znowu"] = true
local again = plugin:create({ id = "znowu", ip = "192.168.1.61" })
env.tick("skylight_znowu")
env.runTimers()
check("a change cut by a restart: the schedule is put back after it", big.mode == 1
    and again:getMode() == "auto" and env.kv["restore:znowu"] == nil)

plugin._cleanup()
check("cleanup stops the pollers", not env.pollers.skylight_dol.started and #plugin:getLamps() == 0)

os.exit(harness.report())
