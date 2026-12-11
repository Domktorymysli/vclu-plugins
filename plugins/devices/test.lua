--- Tests for the devices plugin.
--
-- Run from the repository root:
--   lua plugins/devices/test.lua

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local function check(name, cond, detail)
    if not cond and detail ~= nil then print("    " .. tostring(detail)) end
    harness.check(name, cond)
end

local env = harness.install()
dofile(here .. "/init.lua")

local source = io.open(here .. "/init.lua"):read("a")
check("no setmetatable", source:find("setmetatable%s*%(") == nil)
check("no fixed colours: theme tokens only", source:find("[\"']#%x%x%x") == nil)

local NAMES = { "recuperator", "heatpump", "aircon", "roller", "pv", "charger", "meter", "alarm", "gate", "player", "clock" }
for _, name in ipairs(NAMES) do
    check("defines " .. name, env.widgets[name] ~= nil)
end

-- keys whose text is no string a viewer reads
local SKIP = { d = true, kind = true, action = true, arg = true, name = true, type = true, axis = true, align = true, cap = true }

-- Every node of a drawing: taps and drags with their actions, bound variables, strings and colours
local function walk(nodes, out)
    out = out or { count = 0, taps = {}, drags = {}, binds = {}, strings = {}, colors = {}, unlabelled = 0 }
    local function value(v)
        if type(v) == "string" then
            if v:sub(1, 1) == "$" or v:sub(1, 1) == "#" then out.colors[#out.colors + 1] = v
            else out.strings[v] = true end
        elseif type(v) == "table" then
            if v.bind then
                out.binds[v.bind] = true
                for _, x in pairs((v.opts or {}).map or {}) do value(x) end
                for _, x in ipairs((v.opts or {}).colors or {}) do value(x) end
                if (v.opts or {}).format then out.strings[v.opts.format] = true end
            else
                for k, x in pairs(v) do
                    if not SKIP[k] then value(x) end
                end
            end
        end
    end
    for _, n in ipairs(nodes) do
        out.count = out.count + 1
        local a = n.a or {}
        if a.tap then
            out.taps[#out.taps + 1] = a.tap
            if a.tap.label == nil then out.unlabelled = out.unlabelled + 1 end
        end
        if a.drag then
            out.drags[#out.drags + 1] = a.drag
            if a.drag.label == nil then out.unlabelled = out.unlabelled + 1 end
            out.binds[a.drag.bind] = true
        end
        for k, v in pairs(a) do
            if not SKIP[k] then value(v) end
        end
        if n.children then walk(n.children, out) end
    end
    return out
end

local function actionsOf(w)
    local set = {}
    for _, t in ipairs(w.taps) do set[t.action] = (set[t.action] or 0) + 1 end
    for _, d in ipairs(w.drags) do set[d.action] = (set[d.action] or 0) + 1 end
    return set
end

local function draw(name, options, unread)
    local nodes, err = env.drawWidget(name, options, unread)
    if not nodes then return nil, err end
    return walk(nodes), env.drawn
end

-- What every drawing shares: labels, tokens, translations, limits
local function common(name, w, drawn, what, own)
    check(name .. " " .. what .. ": every region has a label", w.unlabelled == 0)
    check(name .. " " .. what .. ": 400 wide, 90-400 high", drawn.size and drawn.size[1] == 400 and drawn.size[2] >= 90 and drawn.size[2] <= 400,
        drawn.size and (drawn.size[1] .. "x" .. drawn.size[2]))
    check(name .. " " .. what .. ": well under 2000 nodes", w.count < 300, w.count)
    local bad = {}
    for _, c in ipairs(w.colors) do
        if not c:match("^%$%a%w*$") and not c:match("^%$%a%w*/%x%x$") then bad[#bad + 1] = c end
    end
    check(name .. " " .. what .. ": colours are theme tokens", #bad == 0, table.concat(bad, " "))
    local en = env.widgets[name].strings.en
    local missing = {}
    for str in pairs(w.strings) do
        if str:find("[%aąćęłńóśźżĄĆĘŁŃÓŚŹŻ]") and not en[str] and not (own and own[str]) then missing[#missing + 1] = str end
    end
    table.sort(missing)
    check(name .. " " .. what .. ": every Polish string has an English one", #missing == 0, table.concat(missing, " | "))
    for _, t in ipairs(w.taps) do
        check(name .. " " .. what .. ": " .. t.action .. " is an action of the widget", (env.widgets[name].actions or {})[t.action] ~= nil)
    end
end

--------------------------------------------------------------------------------
-- Recuperator

local reku = env.widgets.recuperator
local w, drawn = draw("recuperator", { speed = 2 })
check("recuperator: draws with only the speed", w ~= nil, drawn)
common("recuperator", w, drawn, "bare")
check("recuperator bare: one control, the speed", #w.taps == 0 and #w.drags == 1 and w.drags[1].action == "set_speed")
check("recuperator bare: speed 0..4 by 1", w.drags[1].range[1] == 0 and w.drags[1].range[2] == 4 and w.drags[1].step == 1)
check("recuperator bare: no temperatures bound", not w.binds.supply and not w.binds.outdoor and not w.binds.filter)

w, drawn = draw("recuperator", { speed = 1, max = 6, outdoor = -2, supply = 19, extract = 22, exhaust = 3, bypass = 1, filter = true })
common("recuperator", w, drawn, "full")
check("recuperator full: all readings and flags bound",
    w.binds.outdoor and w.binds.supply and w.binds.extract and w.binds.exhaust and w.binds.bypass and w.binds.filter)
check("recuperator full: max 6", w.drags[1].range[2] == 6)
w = draw("recuperator", { speed = 1 }, { "supply", "filter" })
check("recuperator: unread readings still drawn", w.binds.supply and w.binds.filter)

for what, opts in pairs({ ["max 0"] = { speed = 1, max = 0 }, ["max 11"] = { speed = 1, max = 11 }, ["max 2.5"] = { speed = 1, max = 2.5 } }) do
    local n, e = env.drawWidget("recuperator", opts)
    check("recuperator refused: " .. what, n == nil and tostring(e):find("max") ~= nil, e)
end
check("recuperator: speed is required", reku.options.speed.required == true)

local v = reku.values({ speed = "3", supply = 19.5, outdoor = "x", bypass = 1, filter = "on" })
check("recuperator values", v.speed == 3 and v.supply == 19.5 and v.outdoor == nil and v.bypass == true and v.filter == true)
v = reku.values({ speed = 0 / 0 })
check("recuperator values: NaN is no reading, flags not known yet", v.speed == nil and v.bypass == nil and v.filter == nil)
check("recuperator values: flags off", reku.values({ speed = 1, bypass = 0, filter = false }).bypass == false)

--------------------------------------------------------------------------------
-- Heat pump

local hp = env.widgets.heatpump
w, drawn = draw("heatpump", {})
check("heatpump: draws with nothing", w ~= nil, drawn)
common("heatpump", w, drawn, "bare")
check("heatpump bare: no controls", #w.taps == 0 and #w.drags == 0)

w, drawn = draw("heatpump", { mode = "heat", modes = { "heat", "dhw", "off" }, flow = 35, outdoor = 2, dhw = 48, setpoint = 40,
    running = true, compressor = 1, defrost = 0, power = 1800 })
common("heatpump", w, drawn, "full")
local acts = actionsOf(w)
check("heatpump full: three mode pills, the set point slider, - and +", acts.set_mode == 3 and acts.set_temp == 1 and acts.step_temp == 2)
local args = {}
for _, t in ipairs(w.taps) do if t.action == "set_mode" then args[#args + 1] = t.arg end end
check("heatpump full: pills send the mapped modes in order", table.concat(args, ",") == "heat,dhw,off")
check("heatpump full: state bound", w.binds.status and w.binds.compressor and w.binds.defrost)
local slider
for _, d in ipairs(w.drags) do slider = d end
check("heatpump: set point 20..55 by 0.5", slider.range[1] == 20 and slider.range[2] == 55 and slider.step == 0.5)

-- - and + send a fixed step, never a value bound to the poll: the core takes only these two
local steps = {}
for _, t in ipairs(w.taps) do
    if t.action == "step_temp" then steps[#steps + 1] = t.arg end
end
check("heatpump: - and + send -step and +step", #steps == 2 and steps[1] == -0.5 and steps[2] == 0.5)
local boundArgs = 0
for _, t in ipairs(w.taps) do if type(t.arg) == "table" then boundArgs = boundArgs + 1 end end
check("heatpump: no tap sends a bound value", boundArgs == 0)

w = draw("heatpump", { mode = "dhw" })
check("heatpump: the mode without buttons is a reading", #w.taps == 0 and w.binds.mode)

for what, opts in pairs({
    ["unknown mode"] = { modes = { "heat", "boost" } },
    ["a mode twice"] = { modes = { "heat", "heat" } },
    ["modes not a list"] = { modes = { heat = true } },
    ["range falls"] = { setpoint_range = { 50, 30 } },
    ["step 0"] = { step = 0 },
}) do
    local n, e = env.drawWidget("heatpump", opts)
    check("heatpump refused: " .. what, n == nil, e)
end
local _, e = env.drawWidget("heatpump", { modes = { "fan" } })
check("heatpump: an unknown mode names the valid ones", tostring(e):find("auto, cool, dhw, heat, off") ~= nil, e)

v = hp.values({ mode = "HEAT", running = 1, compressor = 0, defrost = false, power = "1500" })
check("heatpump values", v.mode == "heat" and v.status == "running" and v.power == 1500)
check("heatpump status: defrost first", hp.values({ running = 1, compressor = 1, defrost = 1 }).status == "defrost")
check("heatpump status: compressor", hp.values({ running = 1, compressor = 1 }).status == "compressor")
check("heatpump status: idle", hp.values({ running = 0 }).status == "idle")
check("heatpump status: none without state", hp.values({}).status == nil)
check("heatpump values: a mode that is no text is none", hp.values({ mode = 2 }).mode == nil)

--------------------------------------------------------------------------------
-- Air conditioner

local ac = env.widgets.aircon
check("aircon: on is required", ac.options.on.required == true)
w, drawn = draw("aircon", { on = false })
common("aircon", w, drawn, "bare")
check("aircon bare: only the power button", #w.taps == 1 and w.taps[1].action == "power" and #w.drags == 0)
local power = w.taps[1]
check("aircon: power sends the other state, nothing while unknown",
    power.arg.bind == "power" and power.arg.opts.map.on == false and power.arg.opts.map.off == true and power.arg.opts.map["else"] == nil)
check("aircon: power is a switch for screen readers", power.state and power.state.bind == "on")

w, drawn = draw("aircon", { on = true, mode = "cool", modes = { "cool", "heat", "dry", "fan", "auto" }, setpoint = 22, room = 25, fan = 2, fan_max = 4 })
common("aircon", w, drawn, "full")
acts = actionsOf(w)
check("aircon full: power, five modes, set point, fan", acts.power == 1 and acts.set_mode == 5 and acts.set_temp == 1 and acts.step_temp == 2 and acts.set_fan == 1)
local fanDrag
for _, d in ipairs(w.drags) do if d.action == "set_fan" then fanDrag = d end end
check("aircon: fan 0 (auto) .. 4", fanDrag.range[1] == 0 and fanDrag.range[2] == 4)
check("aircon: set point 16..30", w.drags[1].range[1] == 16 and w.drags[1].range[2] == 30)
w = draw("aircon", { on = 1, mode = "heat" })
check("aircon: the mode without buttons is shown, not switched", w.binds.mode and actionsOf(w).set_mode == nil)
check("aircon refused: fan_max 8", env.drawWidget("aircon", { on = 1, fan_max = 8 }) == nil)
check("aircon refused: a heat pump's mode", env.drawWidget("aircon", { on = 1, modes = { "dhw" } }) == nil)

v = ac.values({ on = 1, mode = "Cool", setpoint = "21.5", room = 24, fan = 0 })
check("aircon values", v.on == true and v.mode == "cool" and v.setpoint == 21.5 and v.room == 24 and v.fan == 0)
check("aircon values: off", ac.values({ on = 0 }).on == false and ac.values({ on = 0 }).power == "off")
v = ac.values({ mode = "heat" })
check("aircon values: before the first reading neither on nor off", v.on == nil and v.power == "unknown" and v.air == nil)
v = ac.values({ on = true, mode = "heat" })
check("aircon values: air in the mode's colour while on", v.power == "on" and v.air == "heat")
check("aircon values: no air while off", ac.values({ on = false, mode = "cool" }).air == nil)
w = draw("aircon", { on = true, mode = "cool" })
local airElse = false
local function airMaps(nodes)
    for _, n in ipairs(nodes) do
        local st = n.a and n.a.stroke
        if type(st) == "table" and st.bind == "air" and st.opts.map["else"] ~= nil then airElse = true end
        if n.children then airMaps(n.children) end
    end
end
airMaps(env.drawn.nodes)
check("aircon: the air has no else colour, so none is drawn before the first reading", not airElse)

--------------------------------------------------------------------------------
-- Roller blind

local roller = env.widgets.roller
w, drawn = draw("roller", {})
common("roller", w, drawn, "bare")
acts = actionsOf(w)
check("roller bare: up, stop, down, no drag", acts.open == 1 and acts.stop == 1 and acts.close == 1 and #w.drags == 0)

w, drawn = draw("roller", { position = 40, state = 0, tilt = 30 })
common("roller", w, drawn, "full")
local pos, tilt
for _, d in ipairs(w.drags) do
    if d.action == "set_position" then pos = d end
    if d.action == "set_tilt" then tilt = d end
end
check("roller: the top of the window is open (100), the bottom closed (0)",
    pos and pos.axis == "y" and pos.track[1] < pos.track[2] and pos.range[1] == 100 and pos.range[2] == 0 and pos.step == 1)
check("roller: slats 0 (open) .. 90 (closed)", tilt and tilt.range[1] == 0 and tilt.range[2] == 90)
check("roller: buttons lit by the movement", w.binds.state)
w = draw("roller", { position = 40 })
check("roller: no tilt, no slat slider", #w.drags == 1)
w = draw("roller", {}, { "position" })
check("roller: an unread position still draws the drag", #w.drags == 1)
-- the blind moves with a group's y inside a fixed clip: no reading leaves y at 0, closed
local blindY
local function findBlind(nodes)
    for _, n in ipairs(nodes) do
        if n.kind == "group" and n.a.clip then
            for _, c in ipairs(n.children) do if c.kind == "group" then blindY = c.a.y end end
        end
        if n.children then findBlind(n.children) end
    end
end
findBlind(env.drawn.nodes)
check("roller: the blind is moved by y, closed (0) at no value", type(blindY) == "table" and blindY.bind == "position"
    and blindY.opts.to[1] == 0 and blindY.opts.to[2] == -152)
check("roller: the drag is a narrow handle, not the window", w.drags[1].area[3] <= 30)

v = roller.values({ position = "55", state = 2, tilt = 90 })
check("roller values", v.position == 55 and v.state == 2 and v.tilt == 90)

--------------------------------------------------------------------------------
-- PV

local pv = env.widgets.pv
w, drawn = draw("pv", {})
common("pv", w, drawn, "bare")
check("pv bare: no streams, no controls", #w.taps == 0 and #w.drags == 0 and not w.binds.grid)
w, drawn = draw("pv", { pv = 4000, load = 1200, grid = -2000, battery = 800, soc = 60, yield = 12 })
common("pv", w, drawn, "full")
check("pv full: every stream bound", w.binds.pv and w.binds.load and w.binds.grid and w.binds.battery and w.binds.soc and w.binds.yield)
check("pv full: view only", #w.taps == 0 and #w.drags == 0)
-- a stream's dashes run by the sign of its power: speed bound from -max..max to -150..150
local speeds = {}
local function flows(nodes)
    for _, n in ipairs(nodes) do
        local f = n.a and n.a.flow
        if f and type(f.speed) == "table" then speeds[f.speed.bind] = f.speed.opts end
        if n.children then flows(n.children) end
    end
end
flows(env.drawn.nodes)
check("pv: the grid stream runs both ways", speeds.grid and speeds.grid.range[1] == -10 and speeds.grid.to[1] == -150 and speeds.grid.to[2] == 150)
check("pv: the battery stream runs both ways", speeds.battery and speeds.battery.range[1] == -10)
check("pv refused: max 0", env.drawWidget("pv", { max = 0 }) == nil)
v = pv.values({ pv = 4200, load = "1300", grid = -2100, battery = -500, soc = 64 })
check("pv values in kW", v.pv == 4.2 and v.load == 1.3 and v.grid == -2.1 and v.battery == -0.5 and v.soc == 64)
check("pv values: export and discharge", v.grid_dir == "export" and v.bat_dir == "discharge")
v = pv.values({ grid = 900, battery = 300 })
check("pv values: import and charge", v.grid_dir == "import" and v.bat_dir == "charge")
check("pv values: none near 0", pv.values({ grid = 2 }).grid_dir == "none" and pv.values({}).grid_dir == nil)

--------------------------------------------------------------------------------
-- EV charger

local charger = env.widgets.charger
w, drawn = draw("charger", {})
common("charger", w, drawn, "bare")
acts = actionsOf(w)
check("charger: start and stop", acts.start == 1 and acts.stop == 1 and #w.drags == 0)
w, drawn = draw("charger", { charging = true, connected = true, power = 7400, energy = 12.3, off_at = 30 })
common("charger", w, drawn, "full")
check("charger full: bound", w.binds.charging and w.binds.connected and w.binds.power and w.binds.energy and w.binds.off_at and w.binds.status)
v = charger.values({ charging = 1, connected = 1, power = 7400, energy = "12.3", off_at = 44.6 })
check("charger values", v.charging == true and v.status == "charging" and v.power == 7.4 and v.energy == 12.3 and v.off_at == "45 min")
check("charger values: plugged in", charger.values({ charging = 0, connected = true }).status == "connected")
check("charger values: free", charger.values({ connected = false }).status == "idle")
check("charger values: no state", charger.values({}).status == nil)
v = charger.values({})
check("charger values: charging and plugged in unknown before the first reading", v.charging == nil and v.connected == nil)
check("charger values: off is off", charger.values({ charging = 0 }).charging == false)
check("charger values: a time as text", charger.values({ off_at = "22:30" }).off_at == "22:30")

--------------------------------------------------------------------------------
-- Energy meter

local meter = env.widgets.meter
w, drawn = draw("meter", {})
common("meter", w, drawn, "bare")
check("meter: view only", #w.taps == 0 and #w.drags == 0)
w, drawn = draw("meter", { power = 3000, today = 10, month = 300, exported = 50, price = 0.4 }, nil)
common("meter", w, drawn, "full", { ["%.2f zł"] = true })
check("meter full: bound", w.binds.power and w.binds.today and w.binds.month and w.binds.exported and w.binds.worth)
w = draw("meter", { exported = 50 })
check("meter: no worth without a price", not w.binds.worth)
w = draw("meter", { exported = 50, price = 0.4, currency = "EUR" })
check("meter: the currency in the worth", w.strings["%.2f EUR"] == true)
check("meter refused: max 0", env.drawWidget("meter", { max = 0 }) == nil)
check("meter refused: a long currency", env.drawWidget("meter", { currency = "złotych polskich" }) == nil)
v = meter.values({ power = -1800, max = 6, exported = 10, price = "0.5" })
check("meter values", v.power == -1.8 and v.dir == "export" and v.max_kw == 6 and v.worth == 5)
check("meter values: import", meter.values({ power = 2000, max = 10 }).dir == "import")
check("meter values: no worth without both", meter.values({ exported = 10, max = 10 }).worth == nil)
check("meter refused: % in the currency", env.drawWidget("meter", { currency = "%d" }) == nil)

--------------------------------------------------------------------------------
-- Alarm

local alarm = env.widgets.alarm
check("alarm: zones are required", alarm.options.zones.required == true)
check("alarm: view only, no actions", next(alarm.actions) == nil)
local names = { ["Parter"] = true, ["Piętro"] = true, ["Garaż"] = true }
w, drawn = draw("alarm", { zones = { "Parter", "Piętro", "Garaż" }, zone1 = "armed", zone2 = 0, zone3 = 2, last = "Garaż" })
common("alarm", w, drawn, "three zones", names)
check("alarm: no taps or drags", #w.taps == 0 and #w.drags == 0)
check("alarm: zones and the last violation bound", w.binds.zone1 and w.binds.zone3 and w.binds.last and w.binds.overall)
local _, d8 = draw("alarm", { zones = { "1", "2", "3", "4", "5", "6", "7", "8" } })
check("alarm: eight zones fit", d8.size[2] <= 400, d8.size[2])
for what, opts in pairs({
    ["no zones"] = { zones = {} },
    ["nine zones"] = { zones = { "1", "2", "3", "4", "5", "6", "7", "8", "9" } },
    ["a zone not text"] = { zones = { 5 } },
    ["zones not a list"] = { zones = { a = "x" } },
    ["a state for a zone with no name"] = { zones = { "Dom" }, zone2 = 1 },
}) do
    local n, e = env.drawWidget("alarm", opts)
    check("alarm refused: " .. what, n == nil, e)
end
v = alarm.values({ zone1 = "armed", zone2 = "ALARM", zone3 = false, zone4 = 1, last = "Okno" })
check("alarm values", v.zone1 == "armed" and v.zone2 == "alarm" and v.zone3 == "disarmed" and v.zone4 == "armed" and v.last == "Okno")
check("alarm overall: an alarm wins", v.overall == "alarm")
check("alarm overall: all armed", alarm.values({ zone1 = true, zone2 = "on" }).overall == "armed")
check("alarm overall: partly", alarm.values({ zone1 = true, zone2 = 0 }).overall == "partly")
check("alarm overall: disarmed", alarm.values({ zone1 = "disarmed" }).overall == "disarmed")
check("alarm overall: nothing read", alarm.values({}).overall == nil)
check("alarm values: an unknown text is no state", alarm.values({ zone1 = "maybe" }).zone1 == nil)

--------------------------------------------------------------------------------
-- Gate

local gate = env.widgets.gate
w, drawn = draw("gate", {})
common("gate", w, drawn, "bare")
acts = actionsOf(w)
check("gate: open, stop, close", acts.open == 1 and acts.stop == 1 and acts.close == 1 and #w.drags == 0)
w, drawn = draw("gate", { state = "opening", position = 30, opened_at = 0 })
common("gate", w, drawn, "garage")
check("gate garage: bound", w.binds.open and w.binds.state and w.binds.open_min)
w, drawn = draw("gate", { kind = "sliding", state = "closed" })
common("gate", w, drawn, "sliding")
check("gate refused: another kind", env.drawWidget("gate", { kind = "swing" }) == nil)
v = gate.values({ state = "Closing" })
check("gate values: openness from the state", v.state == "closing" and v.open == 40)
v = gate.values({ state = "open", position = 80 })
check("gate values: the position wins", v.open == 80)
check("gate values: an unknown state is none", gate.values({ state = "ajar" }).state == nil)
v = gate.values({ state = "open", opened_at = os.time() - 125 })
check("gate values: open for 2 min", v.open_min == 2)
v = gate.values({ state = "closed", opened_at = os.time() - 600 })
check("gate values: closed is not open for", v.open_min == nil and v.open_shown == false)
check("gate values: open for is shown while open", gate.values({ state = "open", opened_at = os.time() - 60 }).open_shown == true)
w = draw("gate", { state = "closed", opened_at = 0 })
local shownBy
local function openFor(nodes)
    for _, n in ipairs(nodes) do
        if n.kind == "text" and type(n.a.text) == "table" and n.a.text.bind == "open_min" then shownBy = n.a.opacity end
        if n.children then openFor(n.children) end
    end
end
openFor(env.drawn.nodes)
check("gate: \"open for\" is hidden by open_shown, not drawn as a dash", shownBy and shownBy.bind == "open_shown"
    and shownBy.opts.map[true] == 1 and shownBy.opts.map["else"] == 0)

--------------------------------------------------------------------------------
-- Media player

local player = env.widgets.player
w, drawn = draw("player", {})
common("player", w, drawn, "bare")
acts = actionsOf(w)
check("player bare: prev, play/pause, next, no volume", acts.prev == 1 and acts.play_pause == 1 and acts.next == 1 and #w.drags == 0)
w, drawn = draw("player", { playing = true, track = "Utwór", artist = "Zespół", cover = "media:okladka", volume = 30, volume_max = 60, source = "Radio", zone = "Salon" })
common("player", w, drawn, "full")
local vol = w.drags[1]
check("player: volume knob 0..volume_max by 1", vol.action == "set_volume" and vol.axis == "angle" and vol.range[2] == 60 and vol.step == 1)
local cover = false
local function images(nodes)
    for _, n in ipairs(nodes) do
        if n.kind == "image" and type(n.a.href) == "table" and n.a.href.bind == "cover" then cover = true end
        if n.children then images(n.children) end
    end
end
images(env.drawn.nodes)
check("player: the cover is an image bound to cover", cover)
local pp
for _, t in ipairs(w.taps) do if t.action == "play_pause" then pp = t end end
check("player: play/pause sends the other state, nothing while unknown",
    pp.arg.bind == "play" and pp.arg.opts.map.playing == false and pp.arg.opts.map.paused == true and pp.arg.opts.map["else"] == nil)
w = draw("player", { track = "A" })
for _, t in ipairs(w.taps) do if t.action == "play_pause" then pp = t end end
check("player: without playing, play/pause sends nothing (the function toggles)", pp.arg == nil and pp.state == nil and type(pp.label) == "string")
check("player refused: volume_max 0", env.drawWidget("player", { volume_max = 0 }) == nil)
v = player.values({ playing = "play", track = "A", volume = "40", cover = "media:okladka", zone = 3 })
check("player values", v.playing == true and v.track == "A" and v.volume == 40 and v.cover == "media:okladka" and v.zone == "3")
check("player values: paused", player.values({ playing = "pause" }).playing == false and player.values({ playing = "pause" }).play == "paused")
v = player.values({ track = "A" })
check("player values: before the first reading neither playing nor paused", v.playing == nil and v.play == "unknown")
check("player values: a cover outside the media library is none", player.values({ cover = "https://example.com/a.jpg" }).cover == nil)

--------------------------------------------------------------------------------
-- Clock

local clock = env.widgets.clock
local function texts(nodes, out)
    out = out or {}
    for _, n in ipairs(nodes) do
        if n.kind == "text" and type(n.a.text) == "string" then out[#out + 1] = n.a.text end
        if n.children then texts(n.children, out) end
    end
    return out
end
local function hands(nodes, out)
    out = out or {}
    for _, n in ipairs(nodes) do
        if n.kind == "group" and type(n.a.rotate) == "table" then out[n.a.rotate.bind] = n end
        if n.children then hands(n.children, out) end
    end
    return out
end

w, drawn = draw("clock", {})
check("clock: draws with nothing", w ~= nil, drawn)
common("clock", w, drawn, "bare")
check("clock bare: only a view, no taps or drags", #w.taps == 0 and #w.drags == 0 and next(clock.actions or {}) == nil)
check("clock bare: no digits, no date", #texts(env.drawn.nodes) == 0 and not w.binds.wday and not w.binds.day)
local hs = hands(env.drawn.nodes)
check("clock: hour and minute hands turned by h and m without a tween, no second hand",
    hs.h and hs.m and hs.h.a.rotate.opts == nil and hs.m.a.rotate.opts == nil and not hs.s)
check("clock: the hands show only with a reading",
    hs.h.children[1].a.show.bind == "hands" and hs.m.children[1].a.show.bind == "hands")

w, drawn = draw("clock", { numbers = "quarters", date = true, title = "Kraków", timezone = "Europe/Warsaw" })
common("clock", w, drawn, "full", { ["Kraków"] = true })
local tx = table.concat(texts(env.drawn.nodes), ",")
check("clock full: 12, 3, 6, 9 and the title", tx == "3,6,9,12,Kraków", tx)
check("clock full: weekday and day bound", w.binds.wday and w.binds.day)
w = draw("clock", { numbers = "all" })
check("clock: all twelve digits", #texts(env.drawn.nodes) == 12)
check("clock: empty numbers and timezone are none", draw("clock", { numbers = "", timezone = "" }) ~= nil)

for what, opts in pairs({ ["an unknown zone"] = { timezone = "Mars/Base" }, ["UTC+15"] = { timezone = "UTC+15" },
        ["UTC+5:60"] = { timezone = "UTC+5:60" }, ["UTC+14:30"] = { timezone = "UTC+14:30" }, ["utc+2"] = { timezone = "utc+2" },
        ["numbers 'some'"] = { numbers = "some" } }) do
    local n, e = env.drawWidget("clock", opts)
    local name = what:match("^numbers") and "numbers" or "timezone"
    check("clock refused: " .. what, n == nil and tostring(e):find(name) ~= nil, e)
end

-- time from datetime as vclu gives it: the house's zone and its offset now
local function at(utc, offset, house)
    _G.datetime = {
        now = function() return { timestamp = utc, tzOffset = offset } end,
        timezone = function() return house or "" end,
    }
end
-- the time the hands give, on 12 hours: the hour from h, the minute from m
local function hm(v)
    check("clock values: angles within a turn", v.h >= 0 and v.h < 360 and v.m >= 0 and v.m < 360)
    return string.format("%02d:%02d", math.floor(v.h / 30 + 1e-9) % 12, math.floor(v.m / 6 + 1e-9))
end

at(1796992200, 3600, "Europe/Warsaw") -- 2026-12-11 12:30 UTC
v = clock.values({})
check("clock values: the house's time", hm(v) == "01:30" and v.hands == true and v.wday == nil, hm(v))
check("clock values: the house's zone by name uses its offset", hm(clock.values({ timezone = "Europe/Warsaw" })) == "01:30")
check("clock values: New York in winter", hm(clock.values({ timezone = "America/New_York" })) == "07:30")
check("clock values: Tokyo", hm(clock.values({ timezone = "Asia/Tokyo" })) == "09:30")
check("clock values: UTC+5:30", hm(clock.values({ timezone = "UTC+5:30" })) == "06:00")
check("clock values: UTC-3", hm(clock.values({ timezone = "UTC-3" })) == "09:30")
v = clock.values({ date = true })
check("clock values: Friday the 11th", v.wday == 5 and v.day == 11, tostring(v.wday) .. " " .. tostring(v.day))
check("clock values: the hour hand between the hours", math.abs(v.h - 45) < 1e-9 and math.abs(v.m - 180) < 1e-9)
check("clock values: half an hour offset", math.abs(clock.values({ timezone = "UTC+5:30" }).h - 180) < 1e-9)
w = draw("clock", { date = true })
local wmap
local function findWday(nodes)
    for _, n in ipairs(nodes) do
        if n.kind == "text" and type(n.a.text) == "table" and n.a.text.bind == "wday" then wmap = n.a.text.opts.map end
        if n.children then findWday(n.children) end
    end
end
findWday(env.drawn.nodes)
check("clock: the weekday map takes values' wday", wmap and wmap[tostring(v.wday)] == "pt")

at(1782901800, 0, "UTC") -- 2026-07-01 10:30 UTC
check("clock values: Warsaw in summer from a house in UTC", hm(clock.values({ timezone = "Europe/Warsaw" })) == "00:30")
check("clock values: Los Angeles in summer", hm(clock.values({ timezone = "America/Los_Angeles" })) == "03:30")
check("clock values: Phoenix keeps winter time", hm(clock.values({ timezone = "America/Phoenix" })) == "03:30")

-- summer time starts and ends on the hour
at(1774746000 - 1, 0, "UTC") -- 2026-03-29 00:59:59 UTC
check("clock values: Warsaw before summer time", hm(clock.values({ timezone = "Europe/Warsaw" })) == "01:59")
at(1774746000, 0, "UTC")
check("clock values: Warsaw at summer time", hm(clock.values({ timezone = "Europe/Warsaw" })) == "03:00")
at(1792890000 - 1, 0, "UTC") -- 2026-10-25 00:59:59 UTC
check("clock values: Warsaw before winter time", hm(clock.values({ timezone = "Europe/Warsaw" })) == "02:59")
at(1792890000, 0, "UTC")
check("clock values: Warsaw at winter time", hm(clock.values({ timezone = "Europe/Warsaw" })) == "02:00")
at(1772953200 - 1, 0, "UTC") -- 2026-03-08 06:59:59 UTC
check("clock values: New York before summer time", hm(clock.values({ timezone = "America/New_York" })) == "01:59")
at(1772953200, 0, "UTC")
check("clock values: New York at summer time", hm(clock.values({ timezone = "America/New_York" })) == "03:00")
at(1793512800 - 1, 0, "UTC") -- 2026-11-01 05:59:59 UTC
check("clock values: New York before winter time", hm(clock.values({ timezone = "America/New_York" })) == "01:59")
at(1793512800, 0, "UTC")
check("clock values: New York at winter time", hm(clock.values({ timezone = "America/New_York" })) == "01:00")

at(1798759800, 3600, "Europe/Warsaw") -- 2026-12-31 23:30 UTC
v = clock.values({ date = true })
check("clock values: the new year in the zone", v.wday == 5 and v.day == 1 and hm(v) == "00:30")
v = clock.values({ date = true, timezone = "UTC" })
check("clock values: still Thursday the 31st in UTC", v.wday == 4 and v.day == 31)

at(1796992200 + 1800 - 1, 3600, "Europe/Warsaw") -- 13:59:59
v = clock.values({})
check("clock values: just before the hour", hm(v) == "01:59" and v.m > 359 and v.hands == true)
_G.datetime = nil
check("clock values: without datetime, os.time", type(clock.values({}).m) == "number")

--------------------------------------------------------------------------------
-- Titles and actions nobody mapped

w, drawn = draw("roller", { title = "Salon, okno" })
local titled = false
for _, n in ipairs(env.drawn.nodes) do if n.kind == "text" and n.a.text == "Salon, okno" then titled = true end end
check("the title is the user's", titled)

for _, name in ipairs(NAMES) do
    for action, fn in pairs(env.widgets[name].actions or {}) do
        local msg = type(fn) == "function" and fn({}, nil)
        check(name .. "." .. action .. ": unmapped, it says how to map it",
            type(msg) == "string" and msg:find("^Podpowiedź") ~= nil and msg:find(action, 1, true) ~= nil)
    end
end

os.exit(harness.report())
