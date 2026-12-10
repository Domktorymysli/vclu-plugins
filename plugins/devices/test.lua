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

local NAMES = { "recuperator", "heatpump", "aircon", "roller" }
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
local function common(name, w, drawn, what)
    check(name .. " " .. what .. ": every region has a label", w.unlabelled == 0)
    check(name .. " " .. what .. ": 400 wide, 120-300 high", drawn.size and drawn.size[1] == 400 and drawn.size[2] >= 120 and drawn.size[2] <= 300,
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
        if str:find("[%aąćęłńóśźżĄĆĘŁŃÓŚŹŻ]") and not en[str] then missing[#missing + 1] = str end
    end
    table.sort(missing)
    check(name .. " " .. what .. ": every Polish string has an English one", #missing == 0, table.concat(missing, " | "))
    for _, t in ipairs(w.taps) do
        check(name .. " " .. what .. ": " .. t.action .. " is an action of the widget", env.widgets[name].actions[t.action] ~= nil)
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
-- Titles and actions nobody mapped

w, drawn = draw("roller", { title = "Salon, okno" })
local titled = false
for _, n in ipairs(env.drawn.nodes) do if n.kind == "text" and n.a.text == "Salon, okno" then titled = true end end
check("the title is the user's", titled)

for _, name in ipairs(NAMES) do
    for action, fn in pairs(env.widgets[name].actions) do
        local msg = type(fn) == "function" and fn({}, nil)
        check(name .. "." .. action .. ": unmapped, it says how to map it",
            type(msg) == "string" and msg:find("^Podpowiedź") ~= nil and msg:find(action, 1, true) ~= nil)
    end
end

os.exit(harness.report())
