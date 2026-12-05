--- Tests for the frigate plugin: camera stats, detection events (HTTP and MQTT), detect switch.
--
-- Run from the repository root:
--   lua plugins/frigate/test.lua
--
-- A fake Frigate at 192.168.0.50:5000 with three cameras; no request leaves the machine.

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

local NOW = 1796484600
local realTime = os.time
os.time = function(t) if t then return realTime(t) end return NOW end

-- /api/stats as Frigate 0.14 returns it (cameras under "cameras")
local function stats014()
    return {
        cameras = {
            front_door = { camera_fps = 5.0, process_fps = 5.0, skipped_fps = 0.0, detection_fps = 1.2,
                           detection_enabled = true, pid = 101, capture_pid = 102, ffmpeg_pid = 103,
                           audio_dBFS = -62.5, audio_rms = 0.0 },
            garage = { camera_fps = 0.0, process_fps = 0.0, skipped_fps = 0.0, detection_fps = 0.0,
                       detection_enabled = false, pid = 104, capture_pid = 105, ffmpeg_pid = 106 },
            garden = { camera_fps = 5.1, process_fps = 5.1, skipped_fps = 0.2, detection_fps = 0.4,
                       detection_enabled = true, pid = 107, capture_pid = 108, ffmpeg_pid = 109 }
        },
        detectors = { coral = { inference_speed = 8.47, detection_start = 0.0, pid = 99 } },
        cpu_usages = { ["1"] = { cpu = "2.0", mem = "0.1" } },
        service = { uptime = 86400, version = "0.14.1-f4f3cfa", latest_version = "0.14.1" }
    }
end

-- /api/events in the format with the score at the top (Frigate up to 0.12)
local function event(id, camera, label, score, zones)
    return { id = id, camera = camera, label = label, top_score = score, zones = zones or {},
             start_time = NOW - 20.5, end_time = NOW - 3.1, has_clip = true, has_snapshot = true,
             false_positive = false, sub_label = nil, thumbnail = "/9j/4AAQSkZJRg..." }
end

local answers = {}
answers.stats = { status = 200, json = stats014() }
answers.version = { status = 200, body = "0.14.1-f4f3cfa" }
answers.events = { status = 200, json = {} }
answers.detect = { status = 200, json = { success = true, message = "Detection disabled" } }

local env = harness.install({
    http = function(req)
        local url = tostring(req.url)
        if not url:find("^http://192%.168%.0%.50:5000/") then return { err = "unexpected " .. url } end
        if url:find("/api/stats$") then return answers.stats end
        if url:find("/api/version$") then return answers.version end
        if url:find("/api/events%?") then return answers.events end
        if url:find("/detect/") then return answers.detect end
        return { status = 404, json = { message = "Not found" } }
    end
})

-- the harness poller keeps only onTick; keep the options too
local pollerOpts = {}
local basePoller = Plugin.poller
Plugin.poller = function(self, name, o) pollerOpts[name] = o return basePoller(self, name, o) end

local function urls(pattern)
    local out = {}
    for _, r in ipairs(env.http) do if tostring(r.url):find(pattern) then out[#out + 1] = r end end
    return out
end

local frigate = dofile(here .. "/init.lua")

--------------------------------------------------------------------------------
-- INIT
--------------------------------------------------------------------------------

frigate._init({})
check("no host: an error and nothing started", env.log[#env.log] == "error: host is required"
    and next(env.pollers) == nil and next(env.sensors) == nil)

frigate._init({ host = "http://192.168.0.50/", cameras = " front_door , garage ,", interval = 60 })
check("sensors and the detection control", env.sensors.cameraCount and env.sensors.totalDetections
    and env.sensors.detection and env.sensors.detection.set ~= nil)
check("stats object before the first poll", env.objects.stats and env.objects.stats.ready == false)
check("polling mode starts both pollers", env.pollers.stats.started and env.pollers.events.started)
check("intervals from config, in ms", pollerOpts.stats.interval == 60000 and pollerOpts.stats.immediate == true
    and pollerOpts.events.interval == 10000)

--------------------------------------------------------------------------------
-- STATS
--------------------------------------------------------------------------------

local _, got = env.tick("stats")
check("stats tick succeeds", got and got.err == nil)
check("scheme and trailing slash dropped from host", urls("^http://192%.168%.0%.50:5000/api/stats$")[1] ~= nil)
check("the filter keeps two of three cameras", frigate:getCameraCount() == 2 and env.sensors.cameraCount.get() == 2
    and frigate:getCamera("garden") == nil)
local cam = frigate:getCamera("front_door")
check("camera stats parsed", cam and cam.fps == 5.0 and cam.detectionFps == 1.2 and cam.detectionEnabled == true
    and cam.audioDbs == -62.5)
check("missing audio is 0", frigate:getCamera("garage").audioDbs == 0)
check("version from the text endpoint", frigate:getVersion() == "0.14.1-f4f3cfa")
local obj = env.objects.stats
check("registry object filled", obj.ready == true and obj.cameraCount == 2 and obj.lastUpdate == NOW
    and obj.detectors.coral.inferenceSpeed == 8.47 and obj.detectors.coral.pid == 99)
local upd = env.emitsOf("frigate:updated")
check("frigate:updated, throttled", #upd == 1 and upd[1].data.cameraCount == 2 and upd[1].opts.throttle == 30000)
check("ready", frigate:isReady())

env.tick("stats")
check("version asked only once", #urls("/api/version$") == 1)

-- before 0.14 the cameras were at the top level, next to "detectors" and "service"
answers.stats = { status = 200, json = { front_door = { camera_fps = 4.0, detection_fps = 0.5, detection_enabled = true },
                                         detectors = { cpu1 = { inference_speed = 60.1, pid = 50 } },
                                         service = { version = "0.12.1" } } }
env.tick("stats")
check("old stats layout: cameras at the top", frigate:getCameraCount() == 1 and frigate:getCamera("front_door").fps == 4.0)

answers.stats = { status = 500, json = { message = "Internal Server Error" } }
_, got = env.tick("stats")
check("HTTP error goes to done", got and got.err == "HTTP 500")
check("cameras kept after a failed poll", frigate:getCameraCount() == 1)
env.pollers.stats.onError(got.err)
check("onError keeps the error and emits frigate:error", frigate:getLastError() == "HTTP 500"
    and env.emitsOf("frigate:error")[1].data.error == "HTTP 500")

answers.stats = { status = 200, body = "<html>Frigate is starting</html>" }
_, got = env.tick("stats")
check("not JSON is an invalid response", got and got.err == "Invalid stats response")

answers.stats = { status = 200, json = stats014() }
env.tick("stats")
check("a good poll clears the error", frigate:getLastError() == nil and frigate:getCameraCount() == 2)

--------------------------------------------------------------------------------
-- EVENTS (polling)
--------------------------------------------------------------------------------

answers.events = { status = 200, json = {
    event("1796484580.1-a1b2c3", "front_door", "person", 0.82, { "porch" }),
    event("1796484581.2-d4e5f6", "front_door", "car", 0.41),
    event("1796484582.3-0a0b0c", "garden", "dog", 0.9),
    { camera = "front_door", label = "person", top_score = 0.9 },
} }
env.clearEmits()
_, got = env.tick("events")
check("events tick succeeds", got and got.err == nil)
check("events asked for the last minute", urls("/api/events%?after=" .. (NOW - 60) .. "&limit=20$")[1] ~= nil)
local det = env.emitsOf("frigate:detection")
check("one detection: low score, filtered camera and no id are skipped", #det == 1)
local d = det[1] and det[1].data or {}
check("detection payload", d.id == "1796484580.1-a1b2c3" and d.camera == "front_door" and d.label == "person"
    and d.score == 0.82 and d.zones[1] == "porch" and d.startTime == NOW - 20.5)
check("thumbnail and snapshot links", d.thumbnail == "http://192.168.0.50:5000/api/events/1796484580.1-a1b2c3/thumbnail.jpg"
    and d.snapshot == "http://192.168.0.50:5000/api/events/1796484580.1-a1b2c3/snapshot.jpg")
check("counter and sensor", frigate:getTotalDetections() == 1 and env.sensors.totalDetections.get() == 1)

env.tick("events")
check("the same event is not emitted twice", #env.emitsOf("frigate:detection") == 1)

answers.events = { status = 200, json = { event("1796484590.0-ffffff", "garage", "person", 0.5) } }
env.tick("events")
check("score 0.5 counts", frigate:getTotalDetections() == 2)

answers.events = { err = "connection refused" }
_, got = env.tick("events")
check("events HTTP error goes to done", got and got.err == "connection refused")

-- Frigate 0.13+ keeps the score in event.data ("top_score": null at the top)
answers.events = { status = 200, json = { { id = "1796484599.0-new014", camera = "front_door", label = "person",
    top_score = nil, zones = { "porch" }, start_time = NOW - 5, end_time = nil,
    data = { type = "object", score = 0.79, top_score = 0.83, box = { 0.4, 0.3, 0.1, 0.4 }, attributes = {} } } } }
env.clearEmits()
env.tick("events")
det = env.emitsOf("frigate:detection")
check("0.14 event: top_score from data", frigate:getTotalDetections() == 3 and det[1] and det[1].data.score == 0.83)
answers.events = { status = 200, json = { { id = "1796484599.5-new014b", camera = "garage", label = "car",
    data = { type = "object", score = 0.66 } } } }
env.tick("events")
det = env.emitsOf("frigate:detection")
check("0.14 event without top_score: data.score", frigate:getTotalDetections() == 4 and det[2] and det[2].data.score == 0.66)
answers.events = { status = 200, json = { { id = "1796484599.9-new014c", camera = "garage", label = "car",
    data = { type = "object", score = 0.3, top_score = 0.35 } } } }
env.tick("events")
check("0.14 event: low score in data is skipped", frigate:getTotalDetections() == 4)

--------------------------------------------------------------------------------
-- DETECT SWITCH
--------------------------------------------------------------------------------

local before = #env.http
frigate:setCameraDetection("front_door", false)
local req = env.http[before + 1]
check("disable is a POST to /detect/disable", req and req.method == "POST"
    and req.url == "http://192.168.0.50:5000/api/front_door/detect/disable")
check("a stats refresh one second later", env.pendingTimers() == 1)
env.runTimers()
check("the refresh asks for stats", tostring(env.http[#env.http].url):find("/api/stats$") ~= nil)

answers.detect = { status = 500, json = { success = false } }
env.log = {}
frigate:setCameraDetection("garage", true)
check("a failed switch logs and refreshes nothing", env.pendingTimers() == 0
    and env.log[#env.log]:find("^error: Set detection failed for garage") ~= nil)
answers.detect = { status = 200, json = { success = true } }

before = #env.http
env.sensors.detection:set(false)
local posted = {}
for i = before + 1, #env.http do posted[#posted + 1] = env.http[i].url:match("/api/([%w_]+)/detect/disable$") end
table.sort(posted)
check("the control switches every tracked camera", #posted == 2 and posted[1] == "front_door" and posted[2] == "garage")
check("and reads back off", env.sensors.detection.get() == false and frigate:getData().detectionEnabled == false)

-- HomeKit and Grenton send numbers: 0 is off, not a truthy value
for _, off in ipairs({ 0, "0" }) do
    env.sensors.detection:set(true)
    before = #env.http
    env.sensors.detection:set(off)
    local last = tostring(env.http[before + 1] and env.http[before + 1].url)
    check("the control: " .. type(off) .. " 0 is off", env.sensors.detection.get() == false
        and last:find("/detect/disable$") ~= nil)
end
before = #env.http
env.sensors.detection:set(1)
check("the control: 1 is on", env.sensors.detection.get() == true
    and tostring(env.http[before + 1].url):find("/detect/enable$") ~= nil)
env.timers = {}

--------------------------------------------------------------------------------
-- LINKS AND CLEANUP
--------------------------------------------------------------------------------

check("snapshot link", frigate:getSnapshotUrl("garage") == "http://192.168.0.50:5000/api/garage/latest.jpg")
check("snapshot with boxes and height", frigate:getSnapshotUrl("garage", { bbox = true, h = 480 })
    == "http://192.168.0.50:5000/api/garage/latest.jpg?bbox=1&h=480")
local u = frigate:getCameraUrls("front_door")
check("rtsp, web and mjpeg links", u.rtsp == "rtsp://192.168.0.50:8554/front_door" and u.web == "http://192.168.0.50:8555/front_door"
    and u.mjpeg == "http://192.168.0.50:5000/api/front_door/latest.jpg?h=360"
    and frigate:getStreamUrl("front_door") == u.rtsp and frigate:getWebStreamUrl("front_door") == u.web)
check("thumbnail link", frigate:getThumbnailUrl("abc") == "http://192.168.0.50:5000/api/events/abc/thumbnail.jpg")

frigate._cleanup()
check("cleanup stops both pollers", not env.pollers.stats.started and not env.pollers.events.started)

--------------------------------------------------------------------------------
-- MQTT MODE (fresh plugin)
--------------------------------------------------------------------------------

env = harness.install({ http = function(req)
    if tostring(req.url):find("/api/stats$") then return { status = 200, json = stats014() } end
    return { status = 200, body = "0.14.1" }
end })
local subs = {}
Plugin.mqttSubscribe = function(_, topic, cb) subs[topic] = cb return function() end end
frigate = dofile(here .. "/init.lua")
frigate._init({ host = "nvr.local", port = 5001, mode = "mqtt", mqttPrefix = "nvr" })
check("mqtt mode: no events poller", env.pollers.events == nil and env.pollers.stats.started)
check("subscribes to events and person counts", subs["nvr/events"] ~= nil and subs["nvr/+/person"] ~= nil)

-- frigate/events as Frigate publishes it: before/after with the tracked object
local function mqttEvent(kind, id, camera, label, score, zones)
    local after = { id = id, camera = camera, label = label, top_score = score, score = score,
                    current_zones = zones or {}, entered_zones = zones or {}, start_time = NOW - 2,
                    end_time = kind == "end" and NOW or nil, has_snapshot = true, stationary = false }
    return { type = kind, before = { id = id, camera = camera, label = label }, after = after }
end
local payloads = {}
local function publish(ev)
    local raw = string.format('{"type":"%s","after":{"id":"%s"}}', ev.type, ev.after.id)
    payloads[raw] = ev
    subs["nvr/events"]("nvr/events", raw)
end

-- plugin:decodeJson as in vclu (PluginHelpers.decodeJson): nil, nil for empty, nil and an error
-- for bad JSON, it does not throw
Plugin.decodeJson = function(_, s)
    if not s or s == "" then return nil, nil end
    if payloads[s] then return payloads[s], nil end
    return nil, "bad json"
end

publish(mqttEvent("new", "1796484600.0-mq0", "front_door", "person", 0.9))
check("an MQTT event becomes a detection", #env.emitsOf("frigate:detection") == 1)
env.clearEmits()

publish(mqttEvent("new", "1796484600.1-mq1", "front_door", "person", 0.42, { "porch" }))
check("a weak new event waits", #env.emitsOf("frigate:detection") == 0)
publish(mqttEvent("update", "1796484600.1-mq1", "front_door", "person", 0.86, { "porch", "driveway" }))
local md = env.emitsOf("frigate:detection")
check("the update that crosses 0.5 is the detection", #md == 1 and md[1].data.score == 0.86
    and md[1].data.zones[2] == "driveway")
check("links use the configured port", md[1] and md[1].data.snapshot == "http://nvr.local:5001/api/events/1796484600.1-mq1/snapshot.jpg")
publish(mqttEvent("update", "1796484600.1-mq1", "front_door", "person", 0.91))
publish(mqttEvent("end", "1796484600.2-mq2", "garage", "car", 0.95))
check("later updates and end events add nothing", #env.emitsOf("frigate:detection") == 1)

local okBad = pcall(subs["nvr/events"], "nvr/events", "{not json")
local okEmpty = pcall(subs["nvr/events"], "nvr/events", "")
check("bad and empty payloads are ignored", okBad and okEmpty and #env.emitsOf("frigate:detection") == 1)

env.log = {}
subs["nvr/+/person"]("nvr/garage/person", "2")
check("person count logged", env.log[1] == "debug: garage: 2 person(s) in frame")

-- the prefix is plain text, not a Lua pattern ("-" is a quantifier there)
env = harness.install({ http = function() return { status = 200, body = "0.14.1" } end })
subs = {}
Plugin.mqttSubscribe = function(_, topic, cb) subs[topic] = cb return function() end end
frigate = dofile(here .. "/init.lua")
frigate._init({ host = "x", mode = "mqtt", mqttPrefix = "frigate-nvr" })
subs["frigate-nvr/+/person"]("frigate-nvr/garage/person", "1")
check("a prefix with a dash", env.log[#env.log] == "debug: garage: 1 person(s) in frame")

os.exit(harness.report())
