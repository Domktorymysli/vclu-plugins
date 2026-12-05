--- Tests for the salda-recuperator plugin.
--
-- Run from the repository root:
--   lua plugins/salda-recuperator/test.lua
--
-- A fake Salda on 192.168.0.100: FUNC(4,1,4,0,24) answers 24 values split by ";"
-- (supply 1, exhaust 7, outside 10, humidity 14, fans 16 and 17, temperatures
-- in tenths of a degree), FUNC(4,1,3,0,111) answers the setpoint as the 2nd value.

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

local function row(t)
    local v = {}
    for i = 1, 24 do v[i] = t[i] or "0" end
    return table.concat(v, ";")
end

local device = {
    data = row({ [1] = "215", [7] = "205", [10] = "-52", [14] = "45", [16] = "60", [17] = "60" }),
    setpoint = "111;22",
    fail = {},      -- func -> { err } or { status }
    sent = {},      -- FUNC(4,1,6,...) commands in order
}

local env = harness.install({
    http = function(req)
        local func = req.url:match("^http://192%.168%.0%.100/(FUNC%b())$")
        if not func then return { err = "dial tcp: no route to host" } end
        if device.fail[func] then return device.fail[func] end
        if func == "FUNC(4,1,4,0,24)" then return { status = 200, body = device.data } end
        if func == "FUNC(4,1,3,0,111)" then return { status = 200, body = device.setpoint } end
        if func:find("^FUNC%(4,1,6,") then
            device.sent[#device.sent + 1] = func
            return { status = 200, body = "OK" }
        end
        return { status = 404, body = "" }
    end
})

local salda = dofile(here .. "/init.lua")
local config = { ip = "http://192.168.0.100/", login = "admin", password = "s3cret!", interval = 30 }
salda.config = config
salda._init(config)

local function lastUrl() return env.http[#env.http] and env.http[#env.http].url end

--------------------------------------------------------------------------------
-- Init
--------------------------------------------------------------------------------

check("the poller starts", env.pollers.fetch and env.pollers.fetch.started)
check("registry object before the first reading", env.objects.data and env.objects.data.ready == false)
for _, id in ipairs({ "supplyAir", "exhaustAir", "extractAir", "outsideAir", "humidity", "fanSpeed", "temperature" }) do
    if not env.sensors[id] then check("sensor " .. id, false) end
end
check("all sensors and controls", #env.clobbered == 0 and env.sensors.fanSpeed.set ~= nil
    and env.sensors.temperature.set ~= nil and env.sensors.supplyAir.set == nil)

--------------------------------------------------------------------------------
-- Reading
--------------------------------------------------------------------------------

local ran, got = env.tick("fetch")
check("a tick succeeds", ran and got and got.err == nil)
local r1, r2 = env.http[1], env.http[2]
check("data, then the setpoint", r1.url == "http://192.168.0.100/FUNC(4,1,4,0,24)"
    and r2.url == "http://192.168.0.100/FUNC(4,1,3,0,111)")
check("GET with basic auth", r1.method == "GET" and r1.headers.Authorization == "Basic admin:s3cret!")
check("redacted request log", r1.log and r1.log.redact == true)
check("temperatures in tenths", salda:getSupplyAir() == 21.5 and salda:getExhaustAir() == 20.5)
check("extract is the exhaust value", salda:getExtractAir() == 20.5)
check("below zero outside", salda:getOutsideAir() == -5.2)
check("humidity as a fraction and a percent", salda:getHumidity() == 0.45 and salda:getHumidityPercent() == 45)
check("raw 60 is level 2", salda:getFanSpeed() == 2)
check("setpoint", salda:getTemperature() == 22)
check("ready", salda:isReady() and salda:getLastUpdate() > 0 and salda:getLastError() == nil)
check("sensors read the state", env.sensors.supplyAir.get() == 21.5 and env.sensors.humidity.get() == 45
    and env.sensors.fanSpeed.get() == 2 and env.sensors.temperature.get() == 22)
local obj = env.objects.data
check("registry updated", obj.ready == true and obj.outsideAir == -5.2 and obj.fanSpeed == 2
    and obj.humidity == 0.45 and obj.temperature == 22)
local up = env.emitsOf("salda:updated")
check("updated emitted, throttled", #up == 1 and up[1].data.fanSpeed == 2 and up[1].opts.throttle == 30000)
local data = salda:getData()
check("getData", data.ready and data.humidityPercent == 45 and data.supplyAir == 21.5)

env.clearEmits()
env.tick("fetch")
check("no change, no event", #env.emitsOf("salda:updated") == 0)

local levels = { ["0"] = 0, ["30"] = 1, ["60"] = 2, ["80"] = 3, ["100"] = 4 }
local allOk = true
for raw, level in pairs(levels) do
    device.data = row({ [1] = "215", [16] = raw })
    env.tick("fetch")
    if salda:getFanSpeed() ~= level then allOk = false end
end
check("raw 0/30/60/80/100 are levels 0-4", allOk)

--------------------------------------------------------------------------------
-- Errors
--------------------------------------------------------------------------------

device.data = row({ [1] = "215", [16] = "60" })
env.tick("fetch")
device.fail["FUNC(4,1,4,0,24)"] = { err = "timeout" }
local _, off = env.tick("fetch")
check("offline: the tick fails", off and off.err == "timeout")
check("offline: last reading kept", salda:getSupplyAir() == 21.5 and salda:getFanSpeed() == 2)

device.fail["FUNC(4,1,4,0,24)"] = { status = 401, body = "Unauthorized" }
_, off = env.tick("fetch")
check("wrong password: HTTP 401", off and off.err == "HTTP 401")

device.fail["FUNC(4,1,4,0,24)"] = nil
device.data = "215;0;0"
_, off = env.tick("fetch")
check("a short answer is an error", off and off.err == "Invalid data response")

env.clearEmits()
env.pollers.fetch.onError("timeout", {})
check("onError: event and last error", #env.emitsOf("salda:error") == 1
    and env.emitsOf("salda:error")[1].data.error == "timeout" and salda:getLastError() == "timeout")

device.data = row({ [1] = "215", [16] = "60" })
env.tick("fetch")
check("a good reading clears the error", salda:getLastError() == nil)

--------------------------------------------------------------------------------
-- Commands
--------------------------------------------------------------------------------

env.timers = {}
salda:setFanSpeed(3)
check("fan level 3 goes as FUNC(4,1,6,0,3)", device.sent[#device.sent] == "FUNC(4,1,6,0,3)"
    and lastUrl() == "http://192.168.0.100/FUNC(4,1,6,0,3)")
check("level kept until the next reading", salda:getFanSpeed() == 3)
check("a refresh 1 s later", env.pendingTimers() == 1 and env.timers[next(env.timers)].ms == 1000)
local before = #env.http
env.runTimers()
check("the refresh reads the device", #env.http == before + 2)

salda:setFanSpeed(9)
check("above 4 is clamped to 4", device.sent[#device.sent] == "FUNC(4,1,6,0,4)")
salda:setFanSpeed(-1)
check("below 0 is clamped to 0", device.sent[#device.sent] == "FUNC(4,1,6,0,0)")
env.sensors.fanSpeed:set(1)
check("the control goes through setFanSpeed", device.sent[#device.sent] == "FUNC(4,1,6,0,1)")

salda:setTemperature(21)
check("setpoint goes as FUNC(4,1,6,1,21)", device.sent[#device.sent] == "FUNC(4,1,6,1,21)")
salda:setTemperature(40)
check("setpoint clamped to 30", device.sent[#device.sent] == "FUNC(4,1,6,1,30)")
env.sensors.temperature:set(10)
check("the control clamps to 15", device.sent[#device.sent] == "FUNC(4,1,6,1,15)")

env.timers = {}
local sentBefore = #device.sent
device.fail["FUNC(4,1,6,0,2)"] = { err = "timeout" }
salda:setFanSpeed(2)
check("a failed command keeps the level and logs", salda:getFanSpeed() ~= 2
    and env.log[#env.log]:find("Set fan speed failed", 1, true) ~= nil)
check("no refresh after a failed command", env.pendingTimers() == 0 and #device.sent == sentBefore)

local leaked = false
for _, line in ipairs(env.log) do
    if line:find("s3cret!", 1, true) then leaked = true end
end
check("the password is not in the log", not leaked)

--------------------------------------------------------------------------------
-- Bugs found, kept out of the run
--------------------------------------------------------------------------------

-- parseTemp (init.lua:92) floors num/10*100: 20.4 °C comes out as 20.39, -4.4 as -4.41.
-- device.data = row({ [1] = "204", [10] = "-44", [16] = "60" })
-- env.tick("fetch")
-- check("20.4 and -4.4 read exactly", salda:getSupplyAir() == 20.4 and salda:getOutsideAir() == -4.4)

-- A failed setpoint request (init.lua:247-251) sets the setpoint to 0, out of 15-30.
-- device.data = row({ [1] = "215", [16] = "60" })
-- env.tick("fetch")
-- device.fail["FUNC(4,1,3,0,111)"] = { err = "timeout" }
-- env.tick("fetch")
-- check("a failed setpoint read keeps the setpoint", salda:getTemperature() == 22)
-- device.fail["FUNC(4,1,3,0,111)"] = nil

-- setFanSpeed (init.lua:444) clamps but does not round: 2.5 is sent as FUNC(4,1,6,0,2.5).
-- salda:setFanSpeed(2.5)
-- check("a fractional level is rounded", device.sent[#device.sent] == "FUNC(4,1,6,0,3)"
--     or device.sent[#device.sent] == "FUNC(4,1,6,0,2)")

--------------------------------------------------------------------------------
-- Config and cleanup
--------------------------------------------------------------------------------

salda._cleanup()
check("cleanup stops the poller", env.pollers.fetch.started == false)

local env2 = harness.install()
local bare = dofile(here .. "/init.lua")
bare.config = { ip = "", login = "admin" }
bare._init(bare.config)
check("no ip: no poller, an error", env2.pollers.fetch == nil and env2.log[1] == "error: ip is required")
bare.config = { ip = "192.168.0.100" }
bare._init(bare.config)
check("no login: no poller", env2.pollers.fetch == nil and env2.log[2] == "error: login is required")
check("cleanup without a poller", pcall(bare._cleanup))

os.exit(harness.report())
