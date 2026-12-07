--- Tests for the time-sync plugin: WorldTimeAPI sync, the running clock and time helpers.
--
-- Run from the repository root:
--   lua plugins/time-sync/test.lua
--
-- os.time is a fake clock and HTTP answers come from the tables below.

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

local realTime, realDate = os.time, os.date
-- Saturday 2026-12-05 23:30:00 in Warsaw (22:30 UTC); hours follow the zone, not the host
local TS = 1796509800
local now = TS - 5   -- the local clock is 5 s behind the server
os.time = function(t) if t then return realTime(t) end return now end

-- /api/timezone/Europe/Warsaw as WorldTimeAPI returns it
local function worldtime(ts)
    return {
        abbreviation = "CET", client_ip = "203.0.113.7",
        datetime = realDate("!%Y-%m-%dT%H:%M:%S", ts + 3600) .. ".123456+01:00",
        day_of_week = 6, day_of_year = 339, dst = false, dst_from = nil, dst_offset = 0, dst_until = nil,
        raw_offset = 3600, timezone = "Europe/Warsaw", unixtime = ts,
        utc_datetime = realDate("!%Y-%m-%dT%H:%M:%S", ts) .. ".123456+00:00",
        utc_offset = "+01:00", week_number = 49
    }
end

local answer = { status = 200, json = worldtime(TS) }
local env = harness.install({ http = function() return answer end })

local pollerOpts = {}
local basePoller = Plugin.poller
Plugin.poller = function(self, name, o) pollerOpts[name] = o return basePoller(self, name, o) end

local timeSync = dofile(here .. "/init.lua")

--------------------------------------------------------------------------------
-- BEFORE THE FIRST SYNC
--------------------------------------------------------------------------------

local config = {}
timeSync.config = config
timeSync._init(config)
local cur = env.objects.current
check("registry object with the default timezone", cur and cur.ready == false and cur.timezone == "Europe/Warsaw")
check("poller started, hourly, at once", env.pollers.sync.started and pollerOpts.sync.interval == 3600000
    and pollerOpts.sync.immediate == true)
check("not ready", timeSync:isReady() == false)
check("unsynced clock is the local one", timeSync:getTimestamp() == now)
check("placeholders until synced", timeSync:getFormatted() == "--:--:--" and timeSync:getFormattedDate() == "----/--/--")
check("no hour and no range", timeSync:getHour() == 0 and timeSync:isBetween(0, 0, 23, 59) == false)

--------------------------------------------------------------------------------
-- SYNC
--------------------------------------------------------------------------------

local _, got = env.tick("sync")
check("sync succeeds", got and got.err == nil)
check("asks WorldTimeAPI for the zone", env.http[1].url == "http://worldtimeapi.org/api/timezone/Europe/Warsaw"
    and env.http[1].parseJson == "success")
check("zone data", timeSync:getTimezone() == "Europe/Warsaw" and timeSync:getUtcOffset() == "+01:00"
    and timeSync:isDst() == false and timeSync:getWeekNumber() == 49 and timeSync:getDayOfWeek() == 6)
check("drift is server minus local", timeSync:getDrift() == 5)
check("sync count and time", timeSync:getSyncCount() == 1 and timeSync:getLastSync() == now)
cur = env.objects.current
check("registry updated", cur.ready == true and cur.timestamp == TS and cur.drift == 5 and cur.utcOffset == "+01:00"
    and cur.datetime:sub(1, 19) == "2026-12-05T23:30:00")
local synced = env.emitsOf("time:synced")
check("time:synced, throttled", #synced == 1 and synced[1].data.drift == 5 and synced[1].opts.throttle == 60000)
check("no hourChanged on the first sync", #env.emitsOf("time:hourChanged") == 0)

--------------------------------------------------------------------------------
-- THE CLOCK RUNS FROM THE SYNC
--------------------------------------------------------------------------------

now = now + 90
check("timestamp moves with the local clock", timeSync:getTimestamp() == TS + 90)
check("formatted time and date", timeSync:getFormatted() == "23:31:30" and timeSync:getFormattedDate() == "2026-12-05")
check("custom format", timeSync:getFormatted("%H:%M") == "23:31")
check("hour, minute, second", timeSync:getHour() == 23 and timeSync:getMinute() == 31 and timeSync:getSecond() == 30)
check("night range across midnight", timeSync:isBetween(22, 0, 6, 0) == true)
check("day range", timeSync:isBetween(8, 0, 22, 0) == false)
check("start is in, end is out", timeSync:isBetween(23, 31, 23, 45) == true and timeSync:isBetween(22, 0, 23, 31) == false)
check("minutes are optional", timeSync:isBetween(23, nil, 0) == true)
check("Saturday is weekend", timeSync:isWeekend() == true and timeSync:isWeekday() == false)

--------------------------------------------------------------------------------
-- NEXT SYNCS
--------------------------------------------------------------------------------

answer = { status = 200, json = worldtime(TS + 3600) }
now = TS + 3600
answer.json.day_of_week = 0
env.tick("sync")
local hc = env.emitsOf("time:hourChanged")
check("a new hour emits hourChanged", #hc == 1 and hc[1].data.hour == 0
    and hc[1].data.timestamp == TS + 3600)
check("no drift now", timeSync:getDrift() == 0)

answer = { status = 200, json = worldtime(TS + 3700) }
answer.json.day_of_week = 1
now = TS + 3700
env.tick("sync")
check("same hour, no second hourChanged", #env.emitsOf("time:hourChanged") == 1)
check("Monday is a weekday", timeSync:isWeekday() == true and timeSync:isWeekend() == false)
local data = timeSync:getData()
check("getData", data.ready and data.syncCount == 3 and data.syncedTimestamp == TS + 3700
    and data.timestamp == TS + 3700 and data.lastError == nil)

--------------------------------------------------------------------------------
-- ERRORS
--------------------------------------------------------------------------------

answer = { status = 503, json = { error = "Service Unavailable" } }
_, got = env.tick("sync")
check("HTTP error goes to done", got and got.err == "HTTP 503")
check("a failed sync changes nothing", timeSync:getSyncCount() == 3 and timeSync:getTimestamp() == TS + 3700)
env.pollers.sync.onError(got.err)
check("onError keeps the error and emits time:error", timeSync:getLastError() == "HTTP 503"
    and env.emitsOf("time:error")[1].data.error == "HTTP 503")

answer = { status = 200, json = { error = "unknown location" } }
_, got = env.tick("sync")
check("an error in the body", got and got.err == "unknown location")

answer = { status = 200, json = { timezone = "Europe/Warsaw", datetime = "2026-12-05T23:30:00+01:00" } }
_, got = env.tick("sync")
check("no unixtime", got and got.err == "Missing unixtime")

answer = { status = 200, body = "<html>502 Bad Gateway</html>" }
_, got = env.tick("sync")
check("not JSON", got and got.err == "Invalid JSON")

answer = { status = 200, json = worldtime(TS + 3800) }
env.tick("sync")
check("a good sync clears the error", timeSync:getLastError() == nil and timeSync:getSyncCount() == 4)

--------------------------------------------------------------------------------
-- MANUAL SYNC, TIMEZONE, CLEANUP
--------------------------------------------------------------------------------

local before = #env.http
timeSync:sync()
check("sync() asks again", #env.http == before + 1)

timeSync:setTimezone("Europe/London")
check("setTimezone stores, logs and syncs", config.timezone == "Europe/London" and #env.http == before + 2
    and env.log[#env.log - 1] == "info: Timezone changed to: Europe/London")
check("setTimezone asks for the new zone", env.http[#env.http].url == "http://worldtimeapi.org/api/timezone/Europe/London")

timeSync._cleanup()
check("cleanup stops the poller", env.pollers.sync.started == false)

--------------------------------------------------------------------------------
-- CONFIG (fresh plugin)
--------------------------------------------------------------------------------

env = harness.install({ http = function() return { status = 200, json = worldtime(TS) } end })
pollerOpts = {}
basePoller = Plugin.poller
Plugin.poller = function(self, name, o) pollerOpts[name] = o return basePoller(self, name, o) end
timeSync = dofile(here .. "/init.lua")
timeSync._init({ timezone = "America/New_York", interval = 600, autoSync = false })
check("autoSync off: no sync at start", pollerOpts.sync.immediate == false and pollerOpts.sync.interval == 600000)
env.tick("sync")
check("configured zone in the URL", env.http[1].url == "http://worldtimeapi.org/api/timezone/America/New_York")

-- interval 0 = manual sync only (the runtime would clamp 0 to 10 ms)
env = harness.install({ http = function() return { status = 200, json = worldtime(TS) } end })
timeSync = dofile(here .. "/init.lua")
timeSync._init({ interval = 0, autoSync = false })
check("interval 0 starts no timer", not env.pollers.sync.started and #env.http == 0)
timeSync:sync()
check("interval 0: manual sync works", #env.http == 1 and timeSync:isReady())

env = harness.install({ http = function() return { status = 200, json = worldtime(TS) } end })
timeSync = dofile(here .. "/init.lua")
timeSync._init({ interval = 0 })
check("interval 0 with autoSync: one sync at start, no timer", not env.pollers.sync.started and #env.http == 1)

env = harness.install()
pollerOpts = {}
basePoller = Plugin.poller
Plugin.poller = function(self, name, o) pollerOpts[name] = o return basePoller(self, name, o) end
timeSync = dofile(here .. "/init.lua")
timeSync._init({ interval = 5, autoSync = false })
check("interval below a minute is raised to 60 s", env.pollers.sync.started and pollerOpts.sync.interval == 60000)

-- Hours in the configured zone, also on a UTC host (Docker without /etc/localtime)
os.date = function(f, t) f = f or "%c" if f:sub(1, 1) ~= "!" then f = "!" .. f end return realDate(f, t) end
env = harness.install({ http = function() return { status = 200, json = worldtime(1796481000) } end })
timeSync = dofile(here .. "/init.lua")
timeSync._init({})
env.tick("sync")
check("hour in the configured zone", timeSync:getHour() == 15 and timeSync:getFormatted("%H:%M") == "15:30")
check("range in the configured zone", timeSync:isBetween(15, 0, 16, 0) == true and timeSync:isBetween(14, 0, 15, 0) == false)
os.date = realDate

-- Offset from raw_offset + dst_offset when utc_offset is missing
local summer = worldtime(1796481000)
summer.utc_offset, summer.raw_offset, summer.dst_offset = nil, 3600, 3600
env = harness.install({ http = function() return { status = 200, json = summer } end })
timeSync = dofile(here .. "/init.lua")
timeSync._init({})
env.tick("sync")
check("offset from raw_offset + dst_offset", timeSync:getHour() == 16)

-- New York zone: 14:30 UTC is 09:30 EST
local ny = worldtime(1796481000)
ny.utc_offset, ny.timezone = "-05:00", "America/New_York"
env = harness.install({ http = function() return { status = 200, json = ny } end })
timeSync = dofile(here .. "/init.lua")
timeSync._init({ timezone = "America/New_York" })
env.tick("sync")
check("negative offset", timeSync:getHour() == 9 and timeSync:getMinute() == 30)

os.exit(harness.report())
