--- Tests for the influx-metrics plugin: collectors, the write request, batching.
--
-- Run from the repository root:
--   lua plugins/influx-metrics/test.lua
--
-- Float vs integer fields are covered in test/influx_fields_test.lua. No request
-- leaves the machine: the server is the responder below.

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

-- The server answers 204 unless a test sets `reply`.
local reply = nil
local env = harness.install({
    http = function() return reply or { status = 204 } end
})

-- The harness has setTimeout only; collectors flush on an interval.
env.intervals = {}
local nextInterval = 1000
function Plugin:setInterval(ms, fn)
    nextInterval = nextInterval + 1
    env.intervals[nextInterval] = { ms = ms, fn = fn }
    return nextInterval
end
function Plugin:clearTimer(id)
    env.timers[id] = nil
    env.intervals[id] = nil
end
local function onlyInterval()
    local id, t = next(env.intervals)
    if next(env.intervals, id) then return nil end
    return t
end

local function logged(level, text)
    for _, l in ipairs(env.log) do
        if l:sub(1, #level + 1) == level .. ":" and l:find(text, 1, true) then return true end
    end
    return false
end

local function lines(body)
    local out = {}
    for l in (body .. "\n"):gmatch("(.-)\n") do out[#out + 1] = l end
    return out
end

local metrics = dofile(here .. "/init.lua")
metrics._init({})

-- Config
check("url is required", metrics:create({ interval = 0 }) == nil and logged("error", "url is required"))
check("no url, no timer", next(env.intervals) == nil)

local URL = "http://influx:8086/api/v2/write?org=dom&bucket=energia&precision=s"
local m = metrics:create({ url = URL, token = "t0k3n", tags = { host = "vclu", room = "global" } })
local iv = onlyInterval()
check("flush every 60 s by default", iv and iv.ms == 60000)
check("an empty buffer sends nothing", (function() m:flush() return #env.http == 0 end)())

-- The write request
m:gauge("temperature", 21.5, { room = "salon" })
m:fields("power", { l1 = 230.5, l2 = 229.75, on = true, mode = 'eco "night"' })
m:write("energy", 12.25, nil, 1792800000)
check("below batch size nothing is sent", #env.http == 0 and m:stats().buffered == 3)
iv.fn()
local req = env.http[1] or {}
check("timer flushes once", #env.http == 1)
check("POST to the configured url", req.method == "POST" and req.url == URL)
check("plain text body", req.headers and req.headers["Content-Type"] == "text/plain")
check("InfluxDB 2 token header", req.headers and req.headers["Authorization"] == "Token t0k3n")
check("default timeout 10 s", req.timeout == 10000)
local body = lines(req.body or "")
check("one line per point, no trailing newline", #body == 3 and not (req.body or ""):find("\n$"))
check("metric tag overrides a global one, tags sorted", body[1] == "temperature,host=vclu,room=salon value=21.5")
check("several fields sorted, bool and quoted string",
    body[2] == 'power,host=vclu,room=global l1=230.5,l2=229.75,mode="eco \\"night\\"",on=true')
check("timestamp in seconds", body[3] == "energy,host=vclu,room=global value=12.25 1792800000")
check("buffer empty after flush", m:stats().buffered == 0)
check("sent counted", m:stats().sent == 3 and m:stats().failed == 0 and m:stats().lastFlush > 0)

-- Names and tags in line protocol
local n = metrics:create({ url = "http://vm:8428/write", interval = 0 })
check("interval 0 means no timer", onlyInterval() == iv)
n:gauge("living room/temp", 20, { ["floor no."] = "1", name = "Pokój dzienny, okno=N" })
n:counter("door_opened")
n:gauge("", 1)
n:fields("empty", { ["!!"] = 1 })
n:flush()
req = env.http[#env.http]
body = lines(req.body)
check("no token, no Authorization", req.headers["Authorization"] == nil)
check("measurement and tag keys slugified", body[1]:find("^living_room_temp,floor_no=1,") ~= nil)
check("tag value escaped", body[1]:find("name=Pokój\\ dzienny\\,\\ okno\\=N value=20", 1, true) ~= nil)
check("counter defaults to 1i", body[2] == "door_opened value=1i")
check("invalid measurement dropped", #body == 2 and logged("warn", "Invalid measurement name"))
check("no valid field dropped", logged("warn", "No valid fields for measurement: empty"))
-- InfluxDB rejects an empty tag value ("missing tag value") and the whole batch
n:gauge("t", 1, { room = "" }); n:flush()
check("empty tag value left out", env.http[#env.http].body == "t value=1")
n:write("t", 2, { room = "", floor = "1" }, 1792800000); n:flush()
check("rest of the point still written", env.http[#env.http].body == "t,floor=1 value=2 1792800000")

-- Timestamp precision
local p = metrics:create({ url = "http://x/write", interval = 0, precision = "ms" })
p:write("t", 1, nil, 1792800000.25)
p:flush()
check("timestamp in ms", env.http[#env.http].body == "t value=1 1792800000250")
p = metrics:create({ url = "http://x/write", interval = 0, precision = "ns" })
p:write("t", 1, nil, 1792800000)
p:flush()
check("timestamp in ns", env.http[#env.http].body == "t value=1 1792800000000000000")

-- Batching: a full batch goes out at once, with a custom timeout
local before = #env.http
local b = metrics:create({ url = "http://x/write", interval = 0, batchSize = 3, timeout = 2 })
b:gauge("a", 1); b:gauge("a", 2)
check("two of three: waiting", #env.http == before)
b:gauge("a", 3)
check("third point flushes the batch", #env.http == before + 1 and #lines(env.http[#env.http].body) == 3)
check("custom timeout in ms", env.http[#env.http].timeout == 2000)

-- Full buffer drops new points
local f = metrics:create({ url = "http://x/write", interval = 0, maxBuffer = 2 })
f:gauge("a", 1); f:gauge("a", 2); f:gauge("a", 3)
check("full buffer drops the point", f:stats().buffered == 2 and f:stats().dropped == 1
    and logged("warn", "Buffer full"))

-- Failures
reply = { err = "connection refused" }
local e = metrics:create({ url = "http://down/write", interval = 0 })
e:gauge("a", 1); e:gauge("a", 2)
e:flush()
check("transport error counted", e:stats().failed == 2 and e:stats().sent == 0
    and e:stats().lastError == "connection refused" and logged("error", "Flush failed: connection refused"))
check("a failed batch is not kept", e:stats().buffered == 0)
reply = { status = 400 }
e:gauge("a", 3)
e:flush()
check("HTTP error counted", e:stats().failed == 3 and e:stats().lastError == "HTTP 400")
reply = nil
e:gauge("a", 4)
e:flush()
check("sends again after a failure", e:stats().sent == 1 and env.http[#env.http].body == "a value=4")

-- One request at a time: while one is in flight, points wait in the buffer
local pending = {}
local realRequest = Plugin.httpRequest
function Plugin:httpRequest(reqOpts, cb)
    env.http[#env.http + 1] = reqOpts
    pending[#pending + 1] = cb
    return true
end
local c = metrics:create({ url = "http://slow/write", interval = 0 })
c:gauge("a", 1)
c:flush()
c:gauge("a", 2)
before = #env.http
c:flush()
check("no second request while one is in flight", #env.http == before and c:stats().buffered == 1)
pending[1]({ status = 204 })
c:flush()
check("next flush after the reply", #env.http == before + 1 and env.http[#env.http].body == "a value=2")
pending[2]({ status = 204 })
Plugin.httpRequest = realRequest

-- Named collectors and cleanup
local k1 = metrics:create({ url = "http://x/write", interval = 30 }, "kitchen")
local k2 = metrics:create({ url = "http://x/write", interval = 30 }, "garage")
check("get by id", metrics:get("kitchen") == k1 and metrics:get("garage") == k2)
local ids = metrics:list()
table.sort(ids)
check("list ids", #ids == 2 and ids[1] == "garage" and ids[2] == "kitchen")
check("interval from config", k1._timer and env.intervals[k1._timer].ms == 30000)
k1:gauge("a", 1)
before = #env.http
metrics:remove("kitchen")
check("remove flushes what is left", #env.http == before + 1 and env.http[#env.http].body == "a value=1")
check("remove stops the timer and forgets the id", metrics:get("kitchen") == nil
    and k1._timer == nil and #metrics:list() == 1)
local garageTimer = k2._timer
k2:gauge("b", 2)
m:gauge("c", 3)
f._buffer = {}
before = #env.http
metrics._cleanup()
check("cleanup flushes named collectors", #env.http == before + 2 and env.http[#env.http].body == "b value=2")
check("cleanup flushes a collector without an id",
    env.http[before + 1].body == "c,host=vclu,room=global value=3")
check("cleanup stops their timers", env.intervals[garageTimer] == nil and #metrics:list() == 0)
check("cleanup stops a collector without an id", m._timer == nil and next(env.intervals) == nil)

os.exit(harness.report())
