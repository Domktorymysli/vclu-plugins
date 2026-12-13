--- Tests for the android plugin.
--
-- Run from the repository root:
--   lua plugins/android/test.lua
--
-- plugin:phone() is faked by the harness: the battery answers from `battery`
-- below, and a test can make it fail.

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

local battery = { percentage = 76, charging = true, plugged = "PLUGGED_AC", status = "CHARGING",
                  health = "GOOD", temperature = 27.46 }
local batteryErr = nil
local smsSent = {}

-- as plugin.json declares them
local STR = { type = "string", required = true }
local env = harness.install({
    actions = { sms = { params = { number = STR, text = STR }, confirm = true }, speak = { params = { text = STR } } },
    phone = {
        battery = function()
            if batteryErr then return nil, batteryErr end
            local copy = {}
            for k, v in pairs(battery) do copy[k] = v end
            return copy
        end,
        sms = function(number, text)
            smsSent[#smsSent + 1] = { number = number, text = text }
            return true
        end,
        speak = function() return true end
    }
})

local plugin = dofile(here .. "/init.lua")
plugin._init({})

-- Runs only the pending timers set for ms milliseconds.
local function runTimersOf(ms)
    local ids = {}
    for id, t in pairs(env.timers) do
        if t.ms == ms then ids[#ids + 1] = id end
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local t = env.timers[id]
        env.timers[id] = nil
        if t then t.fn() end
    end
    return #ids
end

local function unplug()
    battery.charging, battery.plugged, battery.status = false, "UNPLUGGED", "DISCHARGING"
end
local function plugIn()
    battery.charging, battery.plugged, battery.status = true, "PLUGGED_AC", "CHARGING"
end

check("no setmetatable", io.open(here .. "/init.lua"):read("a"):find("setmetatable%s*%(") == nil)

--------------------------------------------------------------------------------
-- FACTORY AND DEVICES
--------------------------------------------------------------------------------

local tel = plugin:create({ id = "tel", powerLossDelay = 120 })
check("create returns an object", type(tel) == "table")
for _, name in ipairs({ "battery", "isCharging", "temperature", "powerLost", "chargerOff", "sensor", "on", "getState" }) do
    check("method " .. name .. " is on the instance", type(rawget(tel, name)) == "function")
end
check("a duplicate id returns the same phone", plugin:create({ id = "tel" }) == tel and #plugin:getInstances() == 1)
check("four sensors from the id", env.sensors.tel_battery and env.sensors.tel_charging
    and env.sensors.tel_temperature and env.sensors.tel_power_loss and #env.clobbered == 0)
check("the minute poller", env.pollers.android_tel ~= nil and env.pollers.android_tel.started)

local ok, got = env.tick("android_tel")
check("a read succeeds", ok and got.err == nil)
check("battery level", tel:battery() == 76 and env.sensors.tel_battery:get() == 76)
check("charging", tel:isCharging() == true and env.sensors.tel_charging:get() == true)
check("temperature rounded to 0.1", tel:temperature() == 27.5 and env.sensors.tel_temperature:get() == 27.5)
check("no power loss", tel:powerLost() == false and env.sensors.tel_power_loss:get() == false)

battery.percentage = 75
env.tick("android_tel")
check("a new level updates the sensor", env.sensors.tel_battery:get() == 75)

--------------------------------------------------------------------------------
-- POWER LOSS
--------------------------------------------------------------------------------

local lost, restored = 0, 0
local offLost = tel:on("power_loss", function() lost = lost + 1 end)
tel:on("power_restored", function() restored = restored + 1 end)
check("on() returns an unsubscribe function", type(offLost) == "function")

unplug()
env.tick("android_tel")
check("unplugged: not charging", tel:isCharging() == false)
check("unplugged: no power loss before the delay", tel:powerLost() == false and lost == 0)
check("a countdown and a fast read are set", tel:getState().countdown and env.pendingTimers() == 2)

runTimersOf(15000)
check("a fast read keeps polling during the countdown", tel:powerLost() == false and env.pendingTimers() == 2)

runTimersOf(120000)
check("power loss after the delay", tel:powerLost() == true and env.sensors.tel_power_loss:get() == true)
check("the power_loss handler ran once", lost == 1)
check("no timers left after the loss", env.pendingTimers() == 0)

env.tick("android_tel")
check("still unplugged: no second loss", lost == 1)

plugIn()
env.tick("android_tel")
check("charging back clears the loss", tel:powerLost() == false and env.sensors.tel_power_loss:get() == false)
check("the power_restored handler ran", restored == 1)

-- charging back before the delay: no loss
unplug()
env.tick("android_tel")
plugIn()
runTimersOf(15000)
check("charging back during the countdown cancels it", not tel:getState().countdown and env.pendingTimers() == 0)
check("no loss when charging came back in time", tel:powerLost() == false and lost == 1)

-- a phone started on battery has not lost power
local tel2 = plugin:create({ id = "tel2", polling = false })
unplug()
tel2:_read()
check("starting unplugged is not a power loss", tel2:powerLost() == false and not tel2:getState().countdown)
plugIn()

--------------------------------------------------------------------------------
-- CHARGER SWITCHED OFF ON PURPOSE
--------------------------------------------------------------------------------

env.tick("android_tel")
tel:chargerOff(true)
unplug()
env.tick("android_tel")
check("charger off on purpose: no countdown", not tel:getState().countdown and env.pendingTimers() == 0)
tel:chargerOff(false)
check("charger back on: waits for charging", tel:getState().countdown)
runTimersOf(120000)
check("no charging after switching it on: power loss", tel:powerLost() == true and lost == 2)
plugIn()
env.tick("android_tel")
check("and back", tel:powerLost() == false)

--------------------------------------------------------------------------------
-- BATTERY ERRORS
--------------------------------------------------------------------------------

batteryErr = "not available: not Termux"
local okTick, _, res = pcall(env.tick, "android_tel")
check("a battery error does not crash", okTick)
check("the poller gets the error", res and res.err == batteryErr)
check("values stay as they were", tel:battery() == 75 and tel:isCharging() == true)
check("the error is kept", tel:getState().lastError == batteryErr)
local warns = 0
for _, l in ipairs(env.log) do if l:find("battery: not available", 1, true) then warns = warns + 1 end end
env.tick("android_tel")
local warns2 = 0
for _, l in ipairs(env.log) do if l:find("battery: not available", 1, true) then warns2 = warns2 + 1 end end
check("the same error is logged once", warns == 1 and warns2 == 1)
batteryErr = nil

-- without the user's grant the call raises; the plugin takes it as an error
local realPhone = Plugin.phone
Plugin.phone = function() return { battery = function() error("phone: not allowed") end } end
okTick, _, res = pcall(env.tick, "android_tel")
check("a refused permission does not crash", okTick and res and tostring(res.err):find("not allowed") ~= nil)
Plugin.phone = realPhone
env.tick("android_tel")
check("a later read clears the error", tel:getState().lastError == nil)

--------------------------------------------------------------------------------
-- SMS AND SPEECH
--------------------------------------------------------------------------------

local r, err = env.callAction("sms", { number = "+48600100200", text = "Brak prądu" })
check("sms asks for confirmation", r == nil and err == "asks for confirmation" and #smsSent == 0)
r, err = env.callAction("sms", { number = "+48600100200", text = "Brak prądu w domku" }, true)
check("the sms action answers", r ~= nil and err == nil)
check("number and text passed through", #smsSent == 1 and smsSent[1].number == "+48600100200"
    and smsSent[1].text == "Brak prądu w domku")
r, err = env.callAction("sms", { number = "+48 600-100-200", text = "x" }, true)
check("spaces and dashes in the number are dropped", smsSent[2] and smsSent[2].number == "+48600100200")
r, err = env.callAction("sms", { number = "600; rm -rf /", text = "x" }, true)
check("a number that is not digits is refused", r == nil and err ~= nil and #smsSent == 2)
r, err = env.callAction("sms", { number = "+48600100200", text = string.rep("ż", 161) }, true)
check("a text over 160 characters is refused", r == nil and err ~= nil and #smsSent == 2)
r = env.callAction("sms", { number = "+48600100200", text = string.rep("ż", 160) }, true)
check("160 Polish letters pass", r ~= nil and #smsSent == 3)

local answer
check("plugin:sms from a module", plugin:sms("+48600100200", "test", function(a) answer = a end) == true and answer == true)

r = env.callAction("speak", { text = "Brak prądu" })
local last = env.phone[#env.phone]
check("speak passes the text", r ~= nil and last.op == "speak" and last.args[1] == "Brak prądu")
r, err = env.callAction("speak", { text = "   " })
check("speak refuses an empty text", r == nil and err ~= nil)

--------------------------------------------------------------------------------
-- CLEANUP
--------------------------------------------------------------------------------

unplug()
env.tick("android_tel")
plugin._cleanup()
check("cleanup stops pollers and timers", not env.pollers.android_tel.started and env.pendingTimers() == 0)
check("cleanup empties the list", #plugin:getInstances() == 0)

os.exit(harness.report())
