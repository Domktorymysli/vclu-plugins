--[[
    Devices for vclu: dashboard widgets for home devices, drawn as scenes. Each widget shows
    what it is given and acts only through the user's functions in opts.actions; the plugin
    reads the house and never writes to it. No permissions, no configuration in the panel.

        local reku = _:get('CLU212345678.DOU0001')

        Dashboard.new('dom'):section('Wentylacja', 'fan')
          :widget('devices.recuperator', 'reku', 'Rekuperator', {
              speed  = reku,
              supply = _:get('CLU212345678.ONE0001'),
          }, {
              actions = { set_speed = function(v) reku:set(0, v) end },
          })
        :build()

    The file has two parts: the kit (the look every device shares: header, readings, buttons,
    sliders, mode pills) and one section per device. A new device is a new section built from
    the kit; see "Adding a device" in README.md.
]]

local plugin = Plugin:new("devices", {
    name = "Urządzenia",
    version = "1.2.0",
    description = "Dashboard widgets for home devices: heat recovery, heat pump, air conditioner, roller blind, PV, EV charger, energy meter, alarm, gate, media player, clock"
})
-- plugin:widget came with vclu 1.15
if type(plugin.widget) ~= "function" then
    error("@vclu/devices needs vclu 1.15 or newer", 0)
end

--------------------------------------------------------------------------------
-- KIT: the shared look. Only theme tokens, so light, dark and theme packs fit.
--------------------------------------------------------------------------------

local W = 400
local TEMP = "%.1f °C"

-- Translations of the kit's strings; each device adds its own
local EN = {
    ["%.1f °C"] = "%.1f °C",
    ["%d W"] = "%d W",
    ["Nastawa"] = "Set point",
    ["Zmniejsz nastawę"] = "Lower the set point",
    ["Zwiększ nastawę"] = "Raise the set point",
    ["Tryb"] = "Mode",
    ["Na zewnątrz"] = "Outdoor",
    ["Bieg %d"] = "Speed %d",
    ["%d%%"] = "%d%%",
    ["Moc"] = "Power",
    ["%.1f kW"] = "%.1f kW",
    ["%.1f kWh"] = "%.1f kWh",
    ["pobór"] = "import",
    ["oddawanie"] = "export",
}

-- Modes a device may offer: the pill's text and what a screen reader says
local MODES = {
    off = { "Wył.", "Tryb: wyłączony" },
    heat = { "Grzanie", "Tryb: grzanie" },
    cool = { "Chłodzenie", "Tryb: chłodzenie" },
    auto = { "Auto", "Tryb: automatyczny" },
    dhw = { "CWU", "Tryb: ciepła woda" },
    dry = { "Osuszanie", "Tryb: osuszanie" },
    fan = { "Wentylacja", "Tryb: wentylacja" },
}
local MODES_EN = {
    ["Wył."] = "Off", ["Tryb: wyłączony"] = "Mode: off",
    ["Grzanie"] = "Heat", ["Tryb: grzanie"] = "Mode: heat",
    ["Chłodzenie"] = "Cool", ["Tryb: chłodzenie"] = "Mode: cool",
    ["Auto"] = "Auto", ["Tryb: automatyczny"] = "Mode: auto",
    ["CWU"] = "Hot water", ["Tryb: ciepła woda"] = "Mode: hot water",
    ["Osuszanie"] = "Dry", ["Tryb: osuszanie"] = "Mode: dry",
    ["Wentylacja"] = "Fan", ["Tryb: wentylacja"] = "Mode: fan",
}
for k, v in pairs(MODES_EN) do EN[k] = v end

-- A reading as a number, nil when it is none
local function num(v)
    v = tonumber(v)
    if v == nil or v ~= v or v == math.huge or v == -math.huge then return nil end
    return v
end

-- On/off: true, a number other than 0, "on"
local function on(v)
    return v == true or (type(v) == "number" and v ~= 0) or v == "on"
end

-- On/off, but nil while there is no reading yet: a widget does not show off before it knows
local function on3(v)
    if v == nil then return nil end
    return on(v)
end

-- A mode name as text, lower case
local function word(v)
    if type(v) ~= "string" then return nil end
    return v:lower()
end

-- An action nobody mapped answers with how to map it
local function hint(name)
    return function()
        return "Podpowiedź: akcja " .. name .. " nie jest podłączona: opts.actions = { " .. name .. " = function(v) ... end }"
    end
end

-- The device's icon and its name, top left; right of it, room for a state
local GLYPHS, glyph
local function header(s, icon, title, titleW)
    if GLYPHS[icon] then
        glyph(s:group{ x = 26, y = 24 }, icon, "$accent", 0.9)
    else
        s:icon{ x = 26, y = 24, name = icon, size = 20, fill = "$accent" }
    end
    s:text{ x = 44, y = 24, text = title, size = 15, weight = 600, align = "left", maxW = titleW or 200 }
end

local function status(s, text, right)
    s:text{ x = right or W - 16, y = 24, text = text, size = 11, fill = "$text2", align = "right", maxW = 150 }
end

-- A small label over a value; text is a binding (a format or a map)
local function reading(s, x, y, label, text, w)
    s:text{ x = x, y = y, text = label, size = 10.5, fill = "$text2", align = "left", maxW = w }
    s:text{ x = x, y = y + 18, text = text, size = 18, weight = 700, align = "left", maxW = w }
end

-- Readings the user gave, packed into a grid of cols columns from x, y
local function readings(s, list, x, y, cols, colW, rowH)
    local i = 0
    for _, r in ipairs(list) do
        if r.shown then
            local cx = x + (i % cols) * colW
            local cy = y + math.floor(i / cols) * rowH
            reading(s, cx, cy, r.label, r.text, colW - 8)
            i = i + 1
        end
    end
    return math.ceil(i / cols)
end

-- Shapes the icon set has none of, on a 24 grid around 0: strokes, fills (fill) and dots (e)
GLYPHS = {
    up = { { d = "M-6 3 L0 -3 L6 3" } },
    down = { { d = "M-6 -3 L0 3 L6 -3" } },
    plus = { { d = "M-6 0 H6 M0 -6 V6" } },
    minus = { { d = "M-6 0 H6" } },
    play = { { d = "M-4 -7 L7 0 L-4 7Z", fill = true } },
    pause = { { d = "M-4 -6 V6 M4 -6 V6", sw = 3.2 } },
    next = { { d = "M-6 -6 L3 0 L-6 6Z", fill = true }, { d = "M6 -6 V6", sw = 2.6 } },
    prev = { { d = "M6 -6 L-3 0 L6 6Z", fill = true }, { d = "M-6 -6 V6", sw = 2.6 } },
    note = { { d = "M-2 6 V-7 L7 -9 V4", sw = 2 }, { e = { -4.5, 6, 3, 2.4 } }, { e = { 4.5, 4, 3, 2.4 } } },
}

function glyph(g, name, ink, scale)
    local gg = g:group{ scale = scale or 1 }
    for _, part in ipairs(GLYPHS[name]) do
        if part.e then
            gg:ellipse{ cx = part.e[1], cy = part.e[2], rx = part.e[3], ry = part.e[4], fill = ink }
        elseif part.fill then
            gg:path{ d = part.d, fill = ink }
        else
            gg:path{ d = part.d, stroke = ink, sw = part.sw or 2.4, cap = "round" }
        end
    end
end

-- A colour while variable key equals when, another else (also while it is not read yet).
-- Lit things are drawn over a constant base: "$accent/00" leaves the base.
local function lit(key, when, onFill, offFill, tween)
    if not key then return offFill end
    return Draw.bind(key, { map = { [when] = onFill, ["else"] = offFill }, tween = tween })
end

-- A round button: t = { x, y, r, action, arg, label, state, icon | glyph, key, when }
local function button(s, t)
    local r = t.r or 18
    local g = s:group{ x = t.x, y = t.y, press = 0.9,
        tap = { action = t.action, arg = t.arg, label = t.label, state = t.state, area = { -r - 4, -r - 4, 2 * r + 8, 2 * r + 8 } } }
    local ink = lit(t.key, t.when, "$onAccent", "$text")
    g:ellipse{ rx = r, ry = r, fill = "$raised", stroke = "$border", sw = 1 }
    if t.key then g:ellipse{ rx = r, ry = r, fill = lit(t.key, t.when, "$accent", "$accent/00", 200) } end
    if t.icon then
        g:icon{ name = t.icon, size = math.floor(r * 1.1), fill = ink }
    elseif t.glyph == "stop" then
        g:rect{ x = -r * 0.28, y = -r * 0.28, w = r * 0.56, h = r * 0.56, r = 1.5, fill = ink }
    else
        glyph(g, t.glyph, ink, r / 18)
    end
end

-- A pill with text: t = { x, y, w, h, action, arg, label, state, text, size, key, when }
local function pillButton(s, t)
    s:group{ x = t.x, y = t.y, press = 0.94, tap = { action = t.action, arg = t.arg, label = t.label, state = t.state, area = { 0, 0, t.w, t.h } } }
        :rect{ w = t.w, h = t.h, r = t.h / 2, fill = "$raised" }
        :rect{ w = t.w, h = t.h, r = t.h / 2, fill = lit(t.key, t.when, "$accent", "$accent/00", 200) }
        :text{ x = t.w / 2, y = t.h / 2, text = t.text, size = t.size or 12, weight = 600, maxW = t.w - 6,
            fill = lit(t.key, t.when, "$onAccent", "$text") }
end

-- Up, stop and down around cx; up and down lit while variable key is up or down
local function motionButtons(s, cx, y, key, up, down, labels)
    button(s, { x = cx - 60, y = y, r = 20, glyph = "up", action = "open", label = labels[1], key = key, when = up })
    button(s, { x = cx, y = y, r = 20, glyph = "stop", action = "stop", label = labels[2] })
    button(s, { x = cx + 60, y = y, r = 20, glyph = "down", action = "close", label = labels[3], key = key, when = down })
end

-- A slider: title and value over a track; dragging or tapping it sends action with the value
local function slider(s, t)
    s:text{ x = t.x, y = t.y - 18, text = t.title, size = 10.5, fill = "$text2", align = "left", maxW = t.w / 2 }
    s:text{ x = t.x + t.w, y = t.y - 18, text = Draw.bind(t.key, { format = t.fmt }), size = 13, weight = 700, align = "right" }
    local at = Draw.bind(t.key, { range = { t.min, t.max }, to = { 0, t.w }, tween = 150 })
    local g = s:group{ x = t.x, y = t.y, drag = { bind = t.key, action = t.action, axis = "x", track = { 0, t.w },
        range = { t.min, t.max }, step = t.step, label = t.label, value = t.fmt, area = { -10, -16, t.w + 20, 32 } } }
    g:rect{ y = -3, w = t.w, h = 6, r = 3, fill = "$dim" }
    g:rect{ y = -3, w = at, h = 6, r = 3, fill = Draw.bind(t.key, { range = { t.min, t.max }, colors = { "$accent", "$accent" } }) }
    -- the knob only once the value is known
    local known = Draw.bind(t.key, { range = { t.min, t.max }, colors = { "$text", "$text" } })
    g:group{ x = at }:ellipse{ rx = 9, ry = 9, fill = known, sw = 2,
        stroke = Draw.bind(t.key, { range = { t.min, t.max }, colors = { "$surface", "$surface" } }) }
end

-- A set point: the slider between - and +; the buttons send stepAction with -step or +step
local function setpoint(s, t)
    local lo, hi, step = t.min, t.max, t.step
    button(s, { x = t.x + 16, y = t.y, r = 16, glyph = "minus", action = t.stepAction, label = "Zmniejsz nastawę", arg = -step })
    button(s, { x = t.x + t.w - 16, y = t.y, r = 16, glyph = "plus", action = t.stepAction, label = "Zwiększ nastawę", arg = step })
    slider(s, { x = t.x + 46, y = t.y, w = t.w - 92, key = t.key, action = t.action, min = lo, max = hi, step = step,
        title = t.title or "Nastawa", label = t.label, fmt = t.fmt or TEMP })
end

-- Levels from..to as segments, lit up to the value; tapping or dragging sends the level.
-- names: a segment's own text ({ [0] = "Auto" }); the first one is lit only at its value.
local function levels(s, t)
    local n = t.to - t.from + 1
    local gap = 4
    local sw = (t.w - gap * (n - 1)) / n
    local g = s:group{ x = t.x, y = t.y, drag = { bind = t.key, action = t.action, axis = "x", track = { sw / 2, t.w - sw / 2 },
        range = { t.from, t.to }, step = 1, label = t.label, value = t.fmt, area = { 0, -4, t.w, t.h + 8 } } }
    for i = t.from, t.to do
        local x = (i - t.from) * (sw + gap)
        local fill, ink
        if i == t.from then
            fill = lit(t.key, i, "$accent", "$accent/00", 200)
            ink = lit(t.key, i, "$onAccent", "$text2")
        else
            fill = Draw.bind(t.key, { range = { i - 1, i }, colors = { "$accent/00", "$accent" }, tween = 200 })
            ink = Draw.bind(t.key, { range = { i - 1, i }, colors = { "$onAccent/00", "$onAccent" } })
        end
        local text = (t.names and t.names[i]) or tostring(i)
        g:rect{ x = x, w = sw, h = t.h, r = 6, fill = "$raised" }
        g:rect{ x = x, w = sw, h = t.h, r = 6, fill = fill }
        if i ~= t.from then
            g:text{ x = x + sw / 2, y = t.h / 2, text = text, size = 12, weight = 600, fill = "$text2", maxW = sw - 4 }
        end
        g:text{ x = x + sw / 2, y = t.h / 2, text = text, size = 12, weight = 600, fill = ink, maxW = sw - 4 }
    end
end

-- Mode pills, one per mode in list; the current one is lit, a tap sends its name
local function pills(s, t)
    local n = #t.list
    local gap = 6
    local pw = (t.w - gap * (n - 1)) / n
    for i, m in ipairs(t.list) do
        pillButton(s, { x = t.x + (i - 1) * (pw + gap), y = t.y, w = pw, h = t.h, action = t.action, arg = m,
            label = MODES[m][2], state = lit(t.key, m, true, false), text = MODES[m][1], size = n > 4 and 11 or 12, key = t.key, when = m })
    end
end

-- The mode as text, for a device whose modes are shown but not switched here
local function modeText(list)
    local map = {}
    for name, m in pairs(MODES) do
        if list[name] then map[name] = m[1] end
    end
    return Draw.bind("mode", { map = map })
end

-- A flag that shows while its variable is true; every colour is bound, so nothing shows
-- before the first reading
local function chip(s, x, y, w, key, text, tone, icon)
    local function c(col) return lit(key, true, col, tone .. "/00", 300) end
    local g = s:group{ x = x, y = y }
    g:rect{ w = w, h = 22, r = 11, fill = c(tone .. "/22"), stroke = c(tone), sw = 1 }
    if icon then
        g:group{ x = 13, y = 11, behave = { type = "pulse", scale = { 1, 1.15 }, period = 1.4 } }
            :icon{ name = icon, size = 13, fill = c(tone) }
        g:text{ x = 24, y = 11, text = text, size = 10.5, weight = 600, fill = c(tone), align = "left", maxW = w - 30 }
    else
        g:text{ x = w / 2, y = 11, text = text, size = 10.5, weight = 600, fill = c(tone), maxW = w - 12 }
    end
end

-- A fan of radius r; speed is a binding to revolutions per second
local BLADE = "M0 0 C9 -7 10 -19 2 -25 C-6 -19 -6 -8 0 0Z"
local function fan(s, x, y, r, speed)
    local g = s:group{ x = x, y = y }
    g:ellipse{ rx = r, ry = r, fill = "$surface2", stroke = "$border", sw = 1.5 }
    local blades = g:group{ behave = { type = "spin", speed = speed } }:group{ scale = r / 30 }
    for i = 0, 4 do
        blades:group{ rotate = i * 72 }:path{ d = BLADE, fill = "$text2" }
    end
    g:ellipse{ rx = r * 0.16, ry = r * 0.16, fill = "$text", stroke = "$surface2", sw = 1.5 }
end

-- Checks shared by devices; a problem is the tile's error, naming the option
local function checkRange(o, name)
    local r = o[name]
    if not (r[1] < r[2]) then error(name .. " is { lowest, highest }, the first lower", 0) end
    if not (o.step > 0) or o.step > r[2] - r[1] then error("step is above 0 and at most the width of " .. name, 0) end
end

local function checkModes(list, allowed, where)
    list = list or {}
    if next(list) ~= nil and #list == 0 then error("modes is a list: { 'heat', 'cool' }", 0) end
    if #list > 6 then error("modes: at most 6", 0) end
    local seen, out = {}, {}
    for i, m in ipairs(list) do
        if type(m) ~= "string" or not allowed[m] then
            local names = {}
            for k in pairs(allowed) do names[#names + 1] = k end
            table.sort(names)
            error("modes[" .. i .. "]: " .. tostring(m) .. " is not a mode of " .. where .. " (" .. table.concat(names, ", ") .. ")", 0)
        end
        if seen[m] then error("modes: " .. m .. " twice", 0) end
        seen[m] = true
        out[#out + 1] = m
    end
    return out
end

local function whole(o, name, lo, hi)
    local v = o[name]
    if v % 1 ~= 0 or v < lo or v > hi then error(name .. " is a whole number " .. lo .. "-" .. hi, 0) end
    return v
end

-- given: whether the user gave the option (a home object may read nil before its first report)
local function giver(o, given)
    return function(k) return o[k] ~= nil or (given ~= nil and given[k] == true) end
end

-- Registers a device: its strings join the kit's
local function device(name, spec)
    local en = {}
    for k, v in pairs(EN) do en[k] = v end
    for k, v in pairs(spec.en or {}) do en[k] = v end
    spec.en = nil
    spec.strings = { en = en }
    plugin:widget(name, spec)
end

--------------------------------------------------------------------------------
-- RECUPERATOR: heat recovery ventilation
--------------------------------------------------------------------------------

device("recuperator", {
    options = {
        title = { type = "string", default = "Rekuperator" },
        speed = { type = "value", required = true },   -- fan level 0..max
        max = { type = "number", default = 4 },
        outdoor = { type = "value" },                  -- °C, the air taken in
        supply = { type = "value" },                   -- °C, into the rooms
        extract = { type = "value" },                  -- °C, from the rooms
        exhaust = { type = "value" },                  -- °C, thrown out
        bypass = { type = "value" },                   -- on/off
        filter = { type = "value" },                   -- on: the filter needs replacing
    },

    draw = function(s, o, given)
        local max = whole(o, "max", 1, 10)
        local has = giver(o, given)

        header(s, "fan", o.title)
        fan(s, 88, 102, 50, Draw.bind("speed", { range = { 0, max }, to = { 0, 1.6 }, tween = 1500 }))
        s:text{ x = 88, y = 166, text = Draw.bind("speed", { format = "Bieg %d" }), size = 12, weight = 600, fill = "$text2" }

        local rows = readings(s, {
            { shown = has("outdoor"), label = "Czerpnia", text = Draw.bind("outdoor", { format = TEMP }) },
            { shown = has("supply"), label = "Nawiew", text = Draw.bind("supply", { format = TEMP }) },
            { shown = has("extract"), label = "Wywiew", text = Draw.bind("extract", { format = TEMP }) },
            { shown = has("exhaust"), label = "Wyrzutnia", text = Draw.bind("exhaust", { format = TEMP }) },
        }, 172, 52, 2, 110, 48)

        local cx = 172
        local cy = 52 + math.max(rows, 1) * 48 + 4
        if has("bypass") then
            chip(s, cx, cy, 80, "bypass", "Bypass", "$accent")
            cx = cx + 88
        end
        if has("filter") then chip(s, cx, cy, 116, "filter", "Wymień filtr", "$warn", "filter") end

        levels(s, { x = 16, y = 186, w = W - 32, h = 32, key = "speed", action = "set_speed", from = 0, to = max,
            label = "Bieg wentylatora", fmt = "Bieg %d" })
        s:size(W, 230)
    end,

    values = function(o)
        return {
            speed = num(o.speed),
            outdoor = num(o.outdoor), supply = num(o.supply), extract = num(o.extract), exhaust = num(o.exhaust),
            bypass = on3(o.bypass), filter = on3(o.filter),
        }
    end,

    actions = { set_speed = hint("set_speed") },

    en = {
        ["Rekuperator"] = "Heat recovery",
        ["Czerpnia"] = "Outdoor air",
        ["Nawiew"] = "Supply",
        ["Wywiew"] = "Extract",
        ["Wyrzutnia"] = "Exhaust",
        ["Bypass"] = "Bypass",
        ["Wymień filtr"] = "Replace filter",
        ["Bieg wentylatora"] = "Fan speed",
    },
})

--------------------------------------------------------------------------------
-- HEAT PUMP
--------------------------------------------------------------------------------

local HEATPUMP_MODES = { off = true, heat = true, cool = true, auto = true, dhw = true }

device("heatpump", {
    options = {
        title = { type = "string", default = "Pompa ciepła" },
        mode = { type = "value" },                     -- off, heat, cool, auto or dhw
        modes = { type = "list" },                     -- the mode buttons, e.g. { 'heat', 'dhw', 'off' }
        flow = { type = "value" },                     -- °C, the water it gives
        outdoor = { type = "value" },                  -- °C
        dhw = { type = "value" },                      -- °C, the hot water tank
        setpoint = { type = "value" },                 -- °C
        setpoint_range = { type = "numbers", count = 2, default = { 20, 55 } },
        step = { type = "number", default = 0.5 },
        running = { type = "value" },                  -- on/off
        compressor = { type = "value" },               -- on/off
        defrost = { type = "value" },                  -- on/off
        power = { type = "value" },                    -- W
    },

    draw = function(s, o, given)
        local modes = checkModes(o.modes, HEATPUMP_MODES, "a heat pump")
        checkRange(o, "setpoint_range")
        local has = giver(o, given)
        local hasState = has("running") or has("compressor") or has("defrost")

        header(s, "flame", o.title, hasState and 190 or 300)
        if hasState then
            status(s, Draw.bind("status", { map = {
                defrost = "Odszranianie", compressor = "Sprężarka pracuje", running = "Pracuje", idle = "Postój" } }))
        end

        -- the outdoor unit: its fan turns while the compressor (else the pump) runs
        s:rect{ x = 16, y = 44, w = 140, h = 96, r = 10, fill = "$surface2", stroke = "$border", sw = 1 }
        s:path{ d = "M118 60 H144 M118 70 H144 M118 80 H144 M118 90 H144 M118 100 H144 M118 110 H144 M118 120 H144",
            stroke = "$border", sw = 2, cap = "round" }
        local turning = has("compressor") and "compressor" or (has("running") and "running" or nil)
        fan(s, 64, 92, 38, turning and Draw.bind(turning, { map = { [true] = 1.2, ["else"] = 0 }, tween = 1200 }) or 0)
        if has("defrost") then
            s:group{ x = 131, y = 128, opacity = Draw.bind("defrost", { map = { [true] = 1, ["else"] = 0 } }),
                    behave = { type = "pulse", opacity = { 1, 0.35 }, period = 1.2 } }
                :icon{ name = "drop", size = 14, fill = "$accent" }
        end

        local modeShown = has("mode") and #modes == 0
        local rows = readings(s, {
            { shown = has("flow"), label = "Woda", text = Draw.bind("flow", { format = TEMP }) },
            { shown = has("outdoor"), label = "Na zewnątrz", text = Draw.bind("outdoor", { format = TEMP }) },
            { shown = has("dhw"), label = "CWU", text = Draw.bind("dhw", { format = TEMP }) },
            { shown = has("power"), label = "Moc", text = Draw.bind("power", { format = "%d W" }) },
            { shown = modeShown, label = "Tryb", text = modeText(HEATPUMP_MODES) },
        }, 176, 50, 2, 104, 46)

        local y = math.max(152, 50 + rows * 46 + 6)
        if has("setpoint") then
            setpoint(s, { x = 16, y = y + 30, w = W - 32, key = "setpoint", action = "set_temp", stepAction = "step_temp",
                min = o.setpoint_range[1], max = o.setpoint_range[2], step = o.step,
                title = "Nastawa wody", label = "Pompa ciepła, nastawa wody" })
            y = y + 52
        end
        if #modes > 0 then
            pills(s, { x = 16, y = y + 4, w = W - 32, h = 30, key = "mode", action = "set_mode", list = modes })
            y = y + 42
        end
        s:size(W, y + 6)
    end,

    values = function(o)
        local status
        if o.running ~= nil or o.compressor ~= nil or o.defrost ~= nil then
            if on(o.defrost) then status = "defrost"
            elseif on(o.compressor) then status = "compressor"
            elseif on(o.running) then status = "running"
            else status = "idle" end
        end
        return {
            mode = word(o.mode), flow = num(o.flow), outdoor = num(o.outdoor), dhw = num(o.dhw),
            setpoint = num(o.setpoint), power = num(o.power),
            running = on(o.running), compressor = on(o.compressor), defrost = on(o.defrost), status = status,
        }
    end,

    actions = { set_mode = hint("set_mode"), set_temp = hint("set_temp"), step_temp = hint("step_temp") },

    en = {
        ["Pompa ciepła"] = "Heat pump",
        ["Odszranianie"] = "Defrosting",
        ["Sprężarka pracuje"] = "Compressor running",
        ["Pracuje"] = "Running",
        ["Postój"] = "Idle",
        ["Woda"] = "Water",
        ["Nastawa wody"] = "Water set point",
        ["Pompa ciepła, nastawa wody"] = "Heat pump, water set point",
    },
})

--------------------------------------------------------------------------------
-- AIR CONDITIONER
--------------------------------------------------------------------------------

local AIRCON_MODES = { cool = true, heat = true, dry = true, fan = true, auto = true }

device("aircon", {
    options = {
        title = { type = "string", default = "Klimatyzator" },
        on = { type = "value", required = true },     -- on/off
        mode = { type = "value" },                     -- cool, heat, dry, fan or auto
        modes = { type = "list" },                     -- the mode buttons, e.g. { 'cool', 'heat', 'auto' }
        setpoint = { type = "value" },                 -- °C
        setpoint_range = { type = "numbers", count = 2, default = { 16, 30 } },
        step = { type = "number", default = 0.5 },
        room = { type = "value" },                     -- °C
        fan = { type = "value" },                      -- 0 auto, 1..fan_max
        fan_max = { type = "number", default = 3 },
    },

    draw = function(s, o, given)
        local modes = checkModes(o.modes, AIRCON_MODES, "an air conditioner")
        checkRange(o, "setpoint_range")
        local fanMax = whole(o, "fan_max", 1, 7)
        local has = giver(o, given)

        header(s, "thermo", o.title, 180)
        if has("mode") and #modes == 0 then status(s, modeText(AIRCON_MODES), W - 54) end
        -- sends the state to switch to; nothing (nil) before the first reading
        button(s, { x = W - 28, y = 26, r = 16, icon = "power", action = "power", key = "on", when = true,
            arg = Draw.bind("power", { map = { on = false, off = true } }), state = Draw.bind("on"),
            label = Draw.bind("power", { map = { on = "Klimatyzator, włączony", off = "Klimatyzator, wyłączony",
                unknown = "Klimatyzator, włącz albo wyłącz" } }) })

        -- the indoor unit, air flowing out in the mode's colour while it is on
        s:rect{ x = 16, y = 48, w = 170, h = 42, r = 10, fill = "$surface2", stroke = "$border", sw = 1 }
        s:path{ d = "M30 80 H172", stroke = "$border", sw = 3, cap = "round" }
        s:ellipse{ cx = 172, cy = 60, rx = 3, ry = 3, fill = "$dim" }
        s:ellipse{ cx = 172, cy = 60, rx = 3, ry = 3, fill = lit("on", true, "$accent", "$accent/00") }
        -- air: the mode while it is on, nothing while off or not read yet
        -- (a map's else would also colour a variable that is not there)
        local air = Draw.bind("air", { map = { heat = "$warn", cool = "$accent", dry = "$accent", fan = "$accent", auto = "$accent", on = "$accent" } })
        for i = 0, 3 do
            local x = 46 + i * 36
            s:path{ d = "M" .. x .. " 96 C" .. (x + 10) .. " 106 " .. (x - 10) .. " 118 " .. x .. " 130",
                stroke = air, sw = 2, cap = "round",
                flow = { dash = { 6, 8 }, speed = 18 } }
        end

        if has("setpoint") then
            s:text{ x = 296, y = 70, text = Draw.bind("setpoint", { format = "%.1f°" }), size = 32, weight = 700 }
        end
        if has("room") then
            s:text{ x = 296, y = 104, text = Draw.bind("room", { format = "W pokoju %.1f °C" }), size = 11, fill = "$text2", maxW = 180 }
        end

        local y = 140
        if has("setpoint") then
            setpoint(s, { x = 16, y = y + 30, w = W - 32, key = "setpoint", action = "set_temp", stepAction = "step_temp",
                min = o.setpoint_range[1], max = o.setpoint_range[2], step = o.step, label = "Klimatyzator, nastawa" })
            y = y + 52
        end
        if has("fan") then
            s:text{ x = 16, y = y + 12, text = "Wentylator", size = 10.5, fill = "$text2", align = "left" }
            levels(s, { x = 16, y = y + 24, w = W - 32, h = 28, key = "fan", action = "set_fan", from = 0, to = fanMax,
                names = { [0] = "Auto" }, label = "Klimatyzator, wentylator", fmt = "Bieg %d" })
            y = y + 58
        end
        if #modes > 0 then
            pills(s, { x = 16, y = y + 4, w = W - 32, h = 30, key = "mode", action = "set_mode", list = modes })
            y = y + 42
        end
        s:size(W, y + 6)
    end,

    values = function(o)
        local isOn = on3(o.on)
        local mode = word(o.mode)
        return {
            on = isOn, mode = mode, setpoint = num(o.setpoint), room = num(o.room), fan = num(o.fan),
            power = isOn == nil and "unknown" or (isOn and "on" or "off"),
            air = isOn and (AIRCON_MODES[mode or ""] and mode or "on") or nil,
        }
    end,

    actions = { power = hint("power"), set_mode = hint("set_mode"), set_temp = hint("set_temp"), step_temp = hint("step_temp"),
        set_fan = hint("set_fan") },

    en = {
        ["Klimatyzator"] = "Air conditioner",
        ["Klimatyzator, włączony"] = "Air conditioner, on",
        ["Klimatyzator, wyłączony"] = "Air conditioner, off",
        ["Klimatyzator, włącz albo wyłącz"] = "Air conditioner, switch on or off",
        ["Klimatyzator, nastawa"] = "Air conditioner, set point",
        ["Klimatyzator, wentylator"] = "Air conditioner, fan",
        ["%.1f°"] = "%.1f°",
        ["W pokoju %.1f °C"] = "Room %.1f °C",
        ["Wentylator"] = "Fan",
    },
})

--------------------------------------------------------------------------------
-- ROLLER BLIND: position 100 is open, 0 closed (as Grenton and vclu's cover widget);
-- slat tilt 0 is open, 90 closed
--------------------------------------------------------------------------------

device("roller", {
    options = {
        title = { type = "string", default = "Roleta" },
        position = { type = "value" },                 -- 0 closed .. 100 open
        state = { type = "value" },                    -- 0 stopped, 1 going up, 2 going down
        tilt = { type = "value" },                     -- 0 open .. 90 closed
    },

    draw = function(s, o, given)
        local has = giver(o, given)
        header(s, "sun", o.title)

        -- the window and its blind in a fixed clip; the blind moves up as it opens, so before
        -- the first reading it is drawn closed
        local wx = 110
        local wy = 136
        local win = s:group{ x = wx, y = wy }
        win:rect{ x = -86, y = -84, w = 172, h = 168, r = 6, fill = "$raised", stroke = "$border", sw = 1 }
        win:rect{ x = -78, y = -76, w = 156, h = 152, fill = { linear = { 0, -76, 0, 76 }, stops = { { 0, "$accent/40" }, { 1, "$accent/10" } } } }
        win:path{ d = "M-78 0 H78 M0 -76 V76", stroke = "$raised", sw = 4 }
        local up = has("position") and Draw.bind("position", { range = { 0, 100 }, to = { 0, -152 }, tween = 250 }) or -92
        local blind = win:group{ clip = { kind = "rect", x = -78, y = -76, w = 156, h = 152 } }:group{ y = up }
        blind:rect{ x = -78, y = -76, w = 156, h = 152, fill = "$surface2" }
        local d = {}
        for y = -70, 76, 8 do d[#d + 1] = "M-78 " .. y .. " H78" end
        blind:path{ d = table.concat(d, " "), stroke = "$border",
            sw = has("tilt") and Draw.bind("tilt", { range = { 0, 90 }, to = { 1.2, 5 }, tween = 250 }) or 1.5 }
        blind:rect{ x = -78, y = 70, w = 156, h = 6, r = 2, fill = "$text2" }
        win:rect{ x = -88, y = -92, w = 176, h = 12, r = 4, fill = "$dim" }

        -- a narrow handle beside the window sets the position, so the page still scrolls over the window
        if has("position") then
            local h = s:group{ x = wx + 104, y = wy, drag = { bind = "position", action = "set_position", axis = "y", track = { -76, 76 },
                range = { 100, 0 }, step = 1, label = "Roleta, otwarcie", value = "%d%%", area = { -14, -84, 28, 168 } } }
            h:rect{ x = -2, y = -76, w = 4, h = 152, r = 2, fill = "$dim" }
            h:group{ y = Draw.bind("position", { range = { 0, 100 }, to = { 76, -76 }, tween = 250 }) }
                :rect{ x = -9, y = -6, w = 18, h = 12, r = 4, sw = 1.5,
                    stroke = Draw.bind("position", { range = { 0, 100 }, colors = { "$surface", "$surface" } }),
                    fill = Draw.bind("position", { range = { 0, 100 }, colors = { "$text", "$text" } }) }
        end

        -- the position and the buttons; a button is lit while the blind moves its way
        local cx = 310
        if has("position") then
            s:text{ x = cx, y = 66, text = Draw.bind("position", { format = "%d%%" }), size = 30, weight = 700 }
            s:text{ x = cx, y = 92, text = "Otwarcie", size = 11, fill = "$text2" }
        end
        motionButtons(s, cx, 134, has("state") and "state" or nil, 1, 2, { "Podnieś roletę", "Zatrzymaj roletę", "Opuść roletę" })
        if has("tilt") then
            slider(s, { x = 248, y = 204, w = 136, key = "tilt", action = "set_tilt", min = 0, max = 90, step = 5,
                title = "Lamele", label = "Roleta, nachylenie lamel", fmt = "%d°" })
        end
        s:size(W, 232)
    end,

    values = function(o)
        return { position = num(o.position), state = num(o.state), tilt = num(o.tilt) }
    end,

    actions = {
        open = hint("open"), stop = hint("stop"), close = hint("close"),
        set_position = hint("set_position"), set_tilt = hint("set_tilt"),
    },

    en = {
        ["Roleta"] = "Blind",
        ["Roleta, otwarcie"] = "Blind, open",
        ["Otwarcie"] = "Open",
        ["Podnieś roletę"] = "Raise the blind",
        ["Zatrzymaj roletę"] = "Stop the blind",
        ["Opuść roletę"] = "Lower the blind",
        ["Lamele"] = "Slats",
        ["Roleta, nachylenie lamel"] = "Blind, slat tilt",
        ["%d°"] = "%d°",
    },
})

--------------------------------------------------------------------------------
-- PV: panels, home, grid and battery around the inverter. Powers in W: grid + is
-- taken from the grid, - given to it; battery + charging, - discharging.
--------------------------------------------------------------------------------

-- A stream between two points: dashes move the way the power flows (by its sign), faster with more
local function stream(s, d, key, scale, color)
    s:path{ d = d, stroke = "$border", sw = 4, cap = "round" }
    s:path{ d = d, stroke = color, sw = 4, cap = "round",
        flow = { dash = { 1, 11 }, idle = 0.5, speed = Draw.bind(key, { range = { -scale, scale }, to = { -150, 150 } }) } }
end

-- A round node with an icon and a name under it (or left of it, side = true); a ring bound
-- to a variable not read yet leaves the base ring
local function node(s, x, y, icon, name, ring, side)
    local g = s:group{ x = x, y = y }
    g:ellipse{ rx = 28, ry = 28, fill = "$surface2", stroke = "$border", sw = 2 }
    g:ellipse{ rx = 28, ry = 28, stroke = ring, sw = 2 }
    if icon then
        g:icon{ name = icon, size = 24, fill = "$text2" }
        g:icon{ name = icon, size = 24, fill = ring }
    end
    if side then
        g:text{ x = -38, text = name, size = 11, fill = "$text2", align = "right" }
    else
        g:text{ y = 41, text = name, size = 11, fill = "$text2" }
    end
    return g
end

device("pv", {
    options = {
        title = { type = "string", default = "Fotowoltaika" },
        pv = { type = "value" },                       -- W from the panels
        load = { type = "value" },                     -- W the home uses
        grid = { type = "value" },                     -- W, + from the grid, - to it
        battery = { type = "value" },                  -- W, + charging, - discharging
        soc = { type = "value" },                      -- battery %, 0-100
        yield = { type = "value" },                    -- kWh made today
        max = { type = "number", default = 10 },       -- kW at which the streams run fastest
    },

    draw = function(s, o, given)
        if not (o.max > 0) then error("max is the power in kW at which the streams run fastest, above 0", 0) end
        local has = giver(o, given)
        local kw = o.max
        local hasBattery = has("battery") or has("soc")
        header(s, "sun", o.title)
        if has("yield") then status(s, Draw.bind("yield", { format = "Dziś %.1f kWh" })) end

        local cx = 200
        local cy = 150
        local gridColor = Draw.bind("grid", { range = { -0.05, 0.05 }, colors = { "$ok", "$warn" } })
        if has("pv") then stream(s, "M200 92 V138", "pv", kw, "$warn") end
        if has("grid") then stream(s, "M80 150 H186", "grid", kw, gridColor) end
        if has("load") then stream(s, "M214 150 H320", "load", kw, "$accent") end
        if has("battery") then stream(s, "M200 162 V214", "battery", kw, "$accent") end
        s:group{ x = cx, y = cy, behave = { type = "pulse", scale = { 1, 1.3 }, period = 2 } }
            :ellipse{ rx = 6, ry = 6, fill = "$text" }

        if has("pv") then
            local g = node(s, 200, 64, nil, "Panele", "$warn", true)
            g:group{ behave = { type = "spin", speed = Draw.bind("pv", { range = { 0, kw }, to = { 0, 0.12 } }) } }
                :icon{ name = "sun", size = 24, fill = "$warn" }
            s:text{ x = 212, y = 114, text = Draw.bind("pv", { format = "%.1f kW", abs = true }), size = 12, weight = 700, align = "left" }
        end
        if has("grid") then
            node(s, 50, 150, "pylon", "Sieć", gridColor)
            s:text{ x = 133, y = 137, text = Draw.bind("grid", { format = "%.1f kW", abs = true }), size = 12, weight = 700 }
            s:text{ x = 133, y = 165, text = Draw.bind("grid_dir", { map = { import = "pobór", export = "oddawanie" } }), size = 10.5, fill = "$text2" }
        end
        if has("load") then
            node(s, 350, 150, "home", "Dom", "$accent")
            s:text{ x = 267, y = 137, text = Draw.bind("load", { format = "%.1f kW", abs = true }), size = 12, weight = 700 }
        end
        if hasBattery then
            local g = node(s, 200, 244, nil, "Magazyn", "$accent")
            g:rect{ x = -4, y = -16, w = 8, h = 3, r = 1, fill = "$text2" }
            g:rect{ x = -9, y = -13, w = 18, h = 26, r = 3, stroke = "$text2", sw = 2 }
            if has("soc") then
                g:rect{ x = -6, y = Draw.bind("soc", { range = { 0, 100 }, to = { 10, -10 }, tween = 600 }), w = 12,
                    h = Draw.bind("soc", { range = { 0, 100 }, to = { 0, 20 }, tween = 600 }), r = 1.5,
                    fill = Draw.bind("soc", { range = { 0, 100 }, colors = { "$danger", "$warn", "$accent", "$accent", "$accent" }, tween = 600 }) }
                s:text{ x = 246, y = 244, text = Draw.bind("soc", { format = "%d%%" }), size = 15, weight = 700, align = "left" }
            end
            if has("battery") then
                s:text{ x = 212, y = 180, text = Draw.bind("battery", { format = "%.1f kW", abs = true }), size = 12, weight = 700, align = "left" }
                s:text{ x = 212, y = 195, text = Draw.bind("bat_dir", { map = { charge = "ładowanie", discharge = "rozładowanie" } }),
                    size = 10.5, fill = "$text2", align = "left" }
            end
        end
        s:size(W, hasBattery and 296 or 214)
    end,

    values = function(o)
        local function kw(v) v = num(v) return v and v / 1000 end
        local grid = kw(o.grid)
        local bat = kw(o.battery)
        return {
            pv = kw(o.pv), load = kw(o.load), grid = grid, battery = bat, soc = num(o.soc), yield = num(o.yield),
            grid_dir = grid and (grid > 0.005 and "import" or (grid < -0.005 and "export" or "none")) or nil,
            bat_dir = bat and (bat > 0.005 and "charge" or (bat < -0.005 and "discharge" or "none")) or nil,
        }
    end,

    en = {
        ["Fotowoltaika"] = "Solar",
        ["Dziś %.1f kWh"] = "Today %.1f kWh",
        ["Panele"] = "Panels",
        ["Sieć"] = "Grid",
        ["Dom"] = "Home",
        ["Magazyn"] = "Battery",
        ["ładowanie"] = "charging",
        ["rozładowanie"] = "discharging",
    },
})

--------------------------------------------------------------------------------
-- EV CHARGER
--------------------------------------------------------------------------------

device("charger", {
    options = {
        title = { type = "string", default = "Ładowarka" },
        charging = { type = "value" },                 -- on while it charges (the contactor)
        connected = { type = "value" },                -- on while a car is plugged in
        power = { type = "value" },                    -- W
        energy = { type = "value" },                   -- kWh this session
        off_at = { type = "value" },                   -- when it turns off: minutes left, or a text such as "22:30"
    },

    draw = function(s, o, given)
        local has = giver(o, given)
        header(s, "power", o.title, 190)
        if has("charging") or has("connected") then
            status(s, Draw.bind("status", { map = { charging = "Ładuje", connected = "Podłączony", idle = "Wolny" } }))
        end

        -- the wallbox, its ring lit while it charges, the cable to the car flowing
        local box = s:group{ x = 30, y = 46 }
        box:rect{ w = 70, h = 104, r = 12, fill = "$surface2", stroke = "$border", sw = 1 }
        box:ellipse{ cx = 35, cy = 40, rx = 18, ry = 18, fill = "$surface", stroke = "$dim", sw = 4 }
        if has("charging") then
            box:group{ x = 35, y = 40, opacity = Draw.bind("charging", { map = { [true] = 1, ["else"] = 0 }, tween = 400 }),
                    behave = { type = "pulse", opacity = { 1, 0.45 }, period = 1.6 } }
                :ellipse{ rx = 18, ry = 18, stroke = "$accent", sw = 4 }
        end
        box:icon{ x = 35, y = 40, name = "power", size = 16, fill = lit(has("charging") and "charging", true, "$accent", "$text2") }
        local cable = "M100 120 C140 120 140 150 176 150"
        s:path{ d = cable, stroke = "$border", sw = 4, cap = "round" }
        if has("charging") then
            s:path{ d = cable, stroke = "$accent", sw = 4, cap = "round",
                flow = { dash = { 1, 10 }, idle = 0.5, speed = Draw.bind("charging", { map = { [true] = 40, ["else"] = 0 } }) } }
        end
        -- the car, drawn when nothing says it is not there
        local car = s:group{ x = 176, y = 120,
            opacity = has("connected") and Draw.bind("connected", { map = { [true] = 1, ["else"] = 0.35 }, tween = 300 }) or 1 }
        car:path{ d = "M0 30 V18 L14 4 H46 L62 18 H72 Q78 18 78 24 V30 Z", fill = "$raised", stroke = "$border", sw = 1 }
        car:path{ d = "M17 8 H30 V18 H8 Z M34 8 H44 L55 18 H34 Z", fill = "$surface2" }
        car:ellipse{ cx = 18, cy = 32, rx = 7, ry = 7, fill = "$text2" }
        car:ellipse{ cx = 60, cy = 32, rx = 7, ry = 7, fill = "$text2" }

        readings(s, {
            { shown = has("power"), label = "Moc", text = Draw.bind("power", { format = "%.1f kW" }) },
            { shown = has("energy"), label = "W tej sesji", text = Draw.bind("energy", { format = "%.1f kWh" }) },
        }, 270, 52, 1, 120, 44)
        if has("off_at") then
            s:text{ x = 270, y = 148, text = Draw.bind("off_at", { format = "Wyłączenie %s" }), size = 11, fill = "$text2", align = "left", maxW = 120 }
        end

        local key = has("charging") and "charging" or nil
        local y = 182
        pillButton(s, { x = 16, y = y, w = 178, h = 34, action = "start", label = "Zacznij ładowanie", text = "Start", size = 13, key = key, when = true })
        pillButton(s, { x = 206, y = y, w = 178, h = 34, action = "stop", label = "Zatrzymaj ładowanie", text = "Stop", size = 13 })
        s:size(W, y + 46)
    end,

    values = function(o)
        local status
        if o.charging ~= nil or o.connected ~= nil then
            if on(o.charging) then status = "charging"
            elseif on(o.connected) then status = "connected"
            else status = "idle" end
        end
        local off = o.off_at
        if type(off) == "number" then off = math.floor(off + 0.5) .. " min"
        elseif type(off) ~= "string" then off = nil end
        local p = num(o.power)
        return { charging = on3(o.charging), connected = on3(o.connected), status = status,
            power = p and p / 1000, energy = num(o.energy), off_at = off }
    end,

    actions = { start = hint("start"), stop = hint("stop") },

    en = {
        ["Ładowarka"] = "EV charger",
        ["Ładuje"] = "Charging",
        ["Podłączony"] = "Plugged in",
        ["Wolny"] = "Free",
        ["W tej sesji"] = "This session",
        ["Wyłączenie %s"] = "Turns off %s",
        ["Zacznij ładowanie"] = "Start charging",
        ["Zatrzymaj ładowanie"] = "Stop charging",
        ["Start"] = "Start",
        ["Stop"] = "Stop",
    },
})

--------------------------------------------------------------------------------
-- ENERGY METER: power on a gauge (negative is given to the grid), today and this
-- month, and what the energy given to the grid is worth at a price per kWh
--------------------------------------------------------------------------------

device("meter", {
    options = {
        title = { type = "string", default = "Licznik energii" },
        power = { type = "value" },                    -- W, - when energy goes to the grid
        max = { type = "number", default = 10 },       -- kW at the end of the gauge
        today = { type = "value" },                    -- kWh
        month = { type = "value" },                    -- kWh
        exported = { type = "value" },                 -- kWh given to the grid
        price = { type = "value" },                    -- what one kWh given to the grid is worth
        currency = { type = "string", default = "zł" },
    },

    draw = function(s, o, given)
        if not (o.max > 0) then error("max is the power in kW at the end of the gauge, above 0", 0) end
        if #o.currency > 8 or o.currency:find("%", 1, true) then error("currency is up to 8 characters, without %", 0) end
        local has = giver(o, given)
        header(s, "pylon", o.title)

        local g = s:group{ x = 104, y = 128 }
        g:ellipse{ rx = 78, ry = 78, arc = { -135, 135 }, stroke = "$dim", sw = 10, cap = "round" }
        if has("power") then
            local to = Draw.bind("power", { range = { 0, o.max }, to = { -135, 135 }, abs = true, tween = 600 })
            g:ellipse{ rx = 78, ry = 78, arc = { -135, to }, sw = 10, cap = "round",
                stroke = Draw.bind("dir", { map = { export = "$ok", import = "$accent", none = "$accent/00" } }) }
            g:text{ y = -4, text = Draw.bind("power", { format = "%.1f kW", abs = true }), size = 24, weight = 700 }
            g:text{ y = 22, text = Draw.bind("dir", { map = { import = "pobór", export = "oddawanie", none = "" } }), size = 11, fill = "$text2" }
        end
        g:text{ x = -58, y = 72, text = "0", size = 10.5, fill = "$text2" }
        g:text{ x = 58, y = 72, text = Draw.bind("max_kw", { format = "%.1f kW" }), size = 10.5, fill = "$text2" }

        local worth = has("exported") and has("price")
        readings(s, {
            { shown = has("today"), label = "Dziś", text = Draw.bind("today", { format = "%.1f kWh" }) },
            { shown = has("month"), label = "Ten miesiąc", text = Draw.bind("month", { format = "%.0f kWh" }) },
            { shown = has("exported"), label = "Oddane", text = Draw.bind("exported", { format = "%.1f kWh" }) },
            { shown = worth, label = "Wartość oddanej", text = Draw.bind("worth", { format = "%.2f " .. o.currency }) },
        }, 216, 58, 1, 170, 44)
        s:size(W, 232)
    end,

    values = function(o)
        local p = num(o.power)
        local exported = num(o.exported)
        local price = num(o.price)
        local dir
        if p then dir = p > 5 and "import" or (p < -5 and "export" or "none") end
        return { power = p and p / 1000, dir = dir, max_kw = num(o.max),
            today = num(o.today), month = num(o.month), exported = exported,
            worth = exported and price and exported * price or nil }
    end,

    en = {
        ["Licznik energii"] = "Energy meter",
        ["%.0f kWh"] = "%.0f kWh",
        ["Dziś"] = "Today",
        ["Ten miesiąc"] = "This month",
        ["Oddane"] = "Exported",
        ["Wartość oddanej"] = "Exported worth",
        ["%.2f zł"] = "%.2f zł",
    },
})

--------------------------------------------------------------------------------
-- ALARM: zones and their state, to look at; nothing is armed or disarmed here
--------------------------------------------------------------------------------

local MAX_ZONES = 8

-- A zone's state: armed, disarmed or alarm, from text, true/false or 0/1/2
local function zoneState(v)
    if v == nil then return nil end
    if v == 2 then return "alarm" end
    if type(v) == "string" then
        v = v:lower()
        if v == "armed" or v == "on" then return "armed" end
        if v == "disarmed" or v == "off" then return "disarmed" end
        if v == "alarm" then return "alarm" end
        return nil
    end
    return on(v) and "armed" or "disarmed"
end

local alarmOptions = {
    title = { type = "string", default = "Alarm" },
    zones = { type = "list", required = true },        -- the zones' names, in order
    last = { type = "value" },                          -- the last violation, as text
}
for i = 1, MAX_ZONES do alarmOptions["zone" .. i] = { type = "value" } end

device("alarm", {
    options = alarmOptions,

    draw = function(s, o, given)
        local zones = o.zones
        if next(zones) ~= nil and #zones == 0 then error("zones is a list of names: { 'Parter', 'Garaż' }", 0) end
        if #zones < 1 or #zones > MAX_ZONES then error("zones: 1 to " .. MAX_ZONES .. " names", 0) end
        for i, z in ipairs(zones) do
            if type(z) ~= "string" or z == "" or #z > 60 then error("zones[" .. i .. "] is a name up to 60 characters", 0) end
        end
        local has = giver(o, given)
        for i = #zones + 1, MAX_ZONES do
            if has("zone" .. i) then error("zone" .. i .. " has no name in zones", 0) end
        end

        header(s, "shield", o.title, 200)
        status(s, Draw.bind("overall", { map = { alarm = "Alarm!", armed = "Uzbrojony", partly = "Częściowo uzbrojony", disarmed = "Rozbrojony" } }))
        local y = 50
        local rh = #zones > 5 and 30 or 36
        for i, name in ipairs(zones) do
            local key = "zone" .. i
            local row = s:group{ x = 16, y = y }
            row:rect{ w = W - 32, h = rh, r = 10, fill = "$surface2" }
            row:group{ opacity = Draw.bind(key, { map = { alarm = 1, ["else"] = 0 } }),
                    behave = { type = "pulse", opacity = { 1, 0.3 }, period = 0.9 } }
                :rect{ w = W - 32, h = rh, r = 10, fill = "$danger/30", stroke = "$danger", sw = 1.5 }
            row:icon{ x = 22, y = rh / 2, size = 18, name = Draw.bind(key, { map = { disarmed = "unlock", armed = "lock", alarm = "lock" } }),
                fill = Draw.bind(key, { map = { armed = "$accent", alarm = "$danger", disarmed = "$text2" } }) }
            row:text{ x = 42, y = rh / 2, text = name, size = 13, weight = 600, align = "left", maxW = 200 }
            row:text{ x = W - 46, y = rh / 2, text = Draw.bind(key, { map = { armed = "uzbrojona", disarmed = "rozbrojona", alarm = "ALARM" } }),
                size = 12, weight = 600, align = "right",
                fill = Draw.bind(key, { map = { armed = "$accent", alarm = "$danger", disarmed = "$text2" } }) }
            y = y + rh + 6
        end
        if has("last") then
            s:text{ x = 16, y = y + 10, text = "Ostatnie naruszenie", size = 10.5, fill = "$text2", align = "left" }
            s:text{ x = 16, y = y + 28, text = Draw.bind("last"), size = 12, align = "left", maxW = W - 32 }
            y = y + 42
        end
        s:size(W, y + 6)
    end,

    values = function(o)
        local out = { last = type(o.last) == "string" and o.last or nil }
        local armed, total, alarm = 0, 0, false
        for i = 1, MAX_ZONES do
            local st = zoneState(o["zone" .. i])
            out["zone" .. i] = st
            if st then
                total = total + 1
                if st == "alarm" then alarm = true end
                if st == "armed" then armed = armed + 1 end
            end
        end
        if alarm then out.overall = "alarm"
        elseif total > 0 then out.overall = armed == total and "armed" or (armed > 0 and "partly" or "disarmed") end
        return out
    end,

    actions = {},

    en = {
        ["Alarm"] = "Alarm",
        ["Alarm!"] = "Alarm!",
        ["Uzbrojony"] = "Armed",
        ["Częściowo uzbrojony"] = "Partly armed",
        ["Rozbrojony"] = "Disarmed",
        ["uzbrojona"] = "armed",
        ["rozbrojona"] = "disarmed",
        ["ALARM"] = "ALARM",
        ["Ostatnie naruszenie"] = "Last violation",
    },
})

--------------------------------------------------------------------------------
-- GATE: a garage door going up or a sliding gate, by its state or position
-- (100 open, 0 closed), with open, stop and close
--------------------------------------------------------------------------------

local GATE_STATES = { open = 100, opening = 60, closed = 0, closing = 40, stopped = 50 }

device("gate", {
    options = {
        title = { type = "string", default = "Brama" },
        kind = { type = "string", default = "garage" }, -- "garage" (goes up) or "sliding"
        state = { type = "value" },                     -- open, opening, closed, closing or stopped
        position = { type = "value" },                  -- 0 closed .. 100 open
        opened_at = { type = "value" },                 -- os.time() it opened at: shows for how long
    },

    draw = function(s, o, given)
        if o.kind ~= "garage" and o.kind ~= "sliding" then error("kind is 'garage' or 'sliding'", 0) end
        local has = giver(o, given)
        header(s, "home", o.title, 190)
        if has("state") then
            status(s, Draw.bind("state", { map = { open = "Otwarta", opening = "Otwiera się", closed = "Zamknięta",
                closing = "Zamyka się", stopped = "Zatrzymana" } }))
        end

        -- openness 0..100 from the position, else from the state
        local shown = has("position") or has("state")
        local open = function(lo, hi) return shown and Draw.bind("open", { range = { 0, 100 }, to = { lo, hi }, tween = 900 }) or lo end
        local fx, fy, fw, fh = 24, 48, 180, 150
        s:rect{ x = fx, y = fy, w = fw, h = fh, r = 6, fill = "$bg", stroke = "$border", sw = 2 }
        if o.kind == "garage" then
            -- panels rolling up into the lintel
            -- panels in a fixed clip, moved up as it opens: closed before the first reading
            local door = s:group{ clip = { kind = "rect", x = fx + 6, y = fy + 6, w = fw - 12, h = fh - 12 } }:group{ y = open(0, -(fh - 12)) }
            door:rect{ x = fx + 6, y = fy + 6, w = fw - 12, h = fh - 12, fill = "$raised" }
            local d = {}
            for y = fy + 6 + 23, fy + fh - 8, 23 do d[#d + 1] = "M" .. (fx + 6) .. " " .. y .. " H" .. (fx + fw - 6) end
            door:path{ d = table.concat(d, " "), stroke = "$border", sw = 2 }
            s:rect{ x = fx - 4, y = fy - 6, w = fw + 8, h = 10, r = 3, fill = "$dim" }
        else
            -- a leaf sliding to the left, its bars
            local leaf = s:group{ clip = { kind = "rect", x = fx + 2, y = fy, w = fw - 4, h = fh }, }
            local g = leaf:group{ x = open(0, -(fw - 20)) }
            g:rect{ x = fx + 6, y = fy + 30, w = fw - 12, h = fh - 36, r = 3, fill = "$raised", stroke = "$border", sw = 1 }
            local d = {}
            for x = fx + 22, fx + fw - 12, 16 do d[#d + 1] = "M" .. x .. " " .. (fy + 36) .. " V" .. (fy + fh - 12) end
            g:path{ d = table.concat(d, " "), stroke = "$border", sw = 2.5 }
            s:rect{ x = fx - 4, y = fy + fh - 4, w = fw + 8, h = 6, r = 2, fill = "$dim" }
        end
        -- an arrow pulsing while it moves
        if has("state") then
            s:group{ x = fx + fw / 2, y = fy + fh / 2, opacity = Draw.bind("state", { map = { opening = 1, closing = 1, ["else"] = 0 } }),
                    rotate = o.kind == "garage" and Draw.bind("state", { map = { closing = 180, ["else"] = 0 } })
                        or Draw.bind("state", { map = { closing = 90, ["else"] = 270 } }),
                    behave = { type = "pulse", scale = { 1, 1.25 }, opacity = { 1, 0.4 }, period = 0.9 } }
                :ellipse{ rx = 20, ry = 20, fill = "$surface/c0" }
                :group{ scale = 1.4 }:path{ d = GLYPHS.up[1].d, stroke = "$accent", sw = 2.6, cap = "round" }
        end

        local cx = 310
        if has("position") then
            s:text{ x = cx, y = 66, text = Draw.bind("open", { format = "%d%%" }), size = 26, weight = 700 }
            s:text{ x = cx, y = 90, text = "Otwarcie", size = 11, fill = "$text2" }
        end
        if has("opened_at") then
            s:text{ x = cx, y = 112, text = Draw.bind("open_min", { format = "otwarta od %d min" }), size = 11, fill = "$text2",
                opacity = Draw.bind("open_shown", { map = { [true] = 1, ["else"] = 0 } }) }
        end
        motionButtons(s, cx, 158, has("state") and "state" or nil, "opening", "closing", { "Otwórz bramę", "Zatrzymaj bramę", "Zamknij bramę" })
        s:size(W, 214)
    end,

    values = function(o)
        local st = word(o.state)
        if st and GATE_STATES[st] == nil then st = nil end
        local pos = num(o.position)
        local open = pos
        if open == nil and st then open = GATE_STATES[st] end
        local mins
        local at = num(o.opened_at)
        if at and st ~= "closed" and (pos == nil or pos > 0) then mins = math.max(0, math.floor((os.time() - at) / 60)) end
        return { state = st, open = open, open_min = mins, open_shown = mins ~= nil }
    end,

    actions = { open = hint("open"), stop = hint("stop"), close = hint("close") },

    en = {
        ["Brama"] = "Gate",
        ["Otwarta"] = "Open",
        ["Otwiera się"] = "Opening",
        ["Zamknięta"] = "Closed",
        ["Zamyka się"] = "Closing",
        ["Zatrzymana"] = "Stopped",
        ["Otwarcie"] = "Open",
        ["otwarta od %d min"] = "open for %d min",
        ["Otwórz bramę"] = "Open the gate",
        ["Zatrzymaj bramę"] = "Stop the gate",
        ["Zamknij bramę"] = "Close the gate",
    },
})

--------------------------------------------------------------------------------
-- MEDIA PLAYER: cover, title and artist, play/pause, previous and next, a volume knob
--------------------------------------------------------------------------------

device("player", {
    options = {
        title = { type = "string", default = "Muzyka" },
        playing = { type = "value" },                   -- on while it plays ("play" counts as on)
        track = { type = "value" },                     -- text
        artist = { type = "value" },                    -- text
        cover = { type = "value" },                     -- "media:<name>" from the media library
        volume = { type = "value" },                    -- 0..volume_max
        volume_max = { type = "number", default = 100 },
        source = { type = "value" },                    -- text
        zone = { type = "value" },                      -- text
    },

    draw = function(s, o, given)
        if not (o.volume_max >= 1 and o.volume_max <= 1000 and o.volume_max % 1 == 0) then
            error("volume_max is a whole number 1-1000", 0)
        end
        local has = giver(o, given)
        header(s, "note", o.title, 220)
        if has("zone") then status(s, Draw.bind("zone")) end

        -- the cover, or a note on a plain square while there is none
        s:rect{ x = 16, y = 46, w = 112, h = 112, r = 10, fill = "$surface2", stroke = "$border", sw = 1 }
        glyph(s:group{ x = 72, y = 102 }, "note", "$dim", 2.6)
        if has("cover") then s:image{ x = 16, y = 46, w = 112, h = 112, href = Draw.bind("cover") } end

        if has("track") then
            s:text{ x = 142, y = 62, text = Draw.bind("track"), size = 15, weight = 700, align = "left", maxW = 150 }
        end
        if has("artist") then
            s:text{ x = 142, y = 84, text = Draw.bind("artist"), size = 12, fill = "$text2", align = "left", maxW = 150 }
        end
        if has("source") then
            s:text{ x = 142, y = 104, text = Draw.bind("source"), size = 10.5, fill = "$text2", align = "left", maxW = 150 }
        end

        -- with playing given, the button sends the state to switch to (nothing before the first
        -- reading); without it, nothing: the user's function toggles
        local key = has("playing") and "playing" or nil
        button(s, { x = 162, y = 140, r = 16, glyph = "prev", action = "prev", label = "Poprzedni utwór" })
        s:group{ x = 212, y = 140, press = 0.9, tap = { action = "play_pause", area = { -26, -26, 52, 52 },
                arg = key and Draw.bind("play", { map = { playing = false, paused = true } }) or nil,
                state = key and Draw.bind("playing") or nil,
                label = key and Draw.bind("play", { map = { playing = "Pauza", paused = "Odtwarzaj", unknown = "Odtwarzaj albo pauza" } })
                    or "Odtwarzaj albo pauza" } }
            :ellipse{ rx = 22, ry = 22, fill = "$accent" }
            :group{ opacity = key and Draw.bind("playing", { map = { [true] = 0, ["else"] = 1 } }) or 1 }
                :group{ x = 1 }:path{ d = GLYPHS.play[1].d, fill = "$onAccent" }
        if key then
            s:group{ x = 212, y = 140, opacity = Draw.bind("playing", { map = { [true] = 1, ["else"] = 0 } }) }
                :path{ d = GLYPHS.pause[1].d, stroke = "$onAccent", sw = 3.2, cap = "round" }
        end
        button(s, { x = 262, y = 140, r = 16, glyph = "next", action = "next", label = "Następny utwór" })

        -- the volume knob: drag around it
        if has("volume") then
            local vmax = o.volume_max
            local angle = Draw.bind("volume", { range = { 0, vmax }, to = { -135, 135 }, tween = 150 })
            local k = s:group{ x = 344, y = 108, drag = { bind = "volume", action = "set_volume", axis = "angle", center = { 0, 0 },
                angles = { -135, 135 }, range = { 0, vmax }, step = 1, label = "Głośność", value = "%d", area = { -44, -44, 88, 88 } } }
            k:ellipse{ rx = 40, ry = 40, fill = "$surface2", stroke = "$border", sw = 1 }
            k:ellipse{ rx = 32, ry = 32, arc = { -135, 135 }, stroke = "$dim", sw = 5, cap = "round" }
            k:ellipse{ rx = 32, ry = 32, arc = { -135, angle }, sw = 5, cap = "round",
                stroke = Draw.bind("volume", { range = { 0, vmax }, colors = { "$accent", "$accent" } }) }
            k:group{ rotate = angle }:ellipse{ cy = -32, rx = 5, ry = 5, sw = 1.5,
                fill = Draw.bind("volume", { range = { 0, vmax }, colors = { "$text", "$text" } }) }
            k:text{ y = 0, text = Draw.bind("volume", { format = "%d" }), size = 16, weight = 700 }
            s:text{ x = 344, y = 162, text = "Głośność", size = 10.5, fill = "$text2" }
        end
        s:size(W, 176)
    end,

    values = function(o)
        local function text(v)
            if type(v) == "number" then return tostring(v) end
            if type(v) ~= "string" then return nil end
            return v
        end
        local p = o.playing
        local playing
        if p ~= nil then playing = p == "play" or p == "playing" or (p ~= "pause" and p ~= "stop" and on(p)) end
        local cover = type(o.cover) == "string" and o.cover:match("^media:[%w_%-%.]+$") and o.cover or nil
        return { playing = playing, play = playing == nil and "unknown" or (playing and "playing" or "paused"),
            track = text(o.track), artist = text(o.artist), source = text(o.source), zone = text(o.zone),
            cover = cover, volume = num(o.volume) }
    end,

    actions = { play_pause = hint("play_pause"), next = hint("next"), prev = hint("prev"), set_volume = hint("set_volume") },

    en = {
        ["Muzyka"] = "Music",
        ["Poprzedni utwór"] = "Previous track",
        ["Następny utwór"] = "Next track",
        ["Pauza"] = "Pause",
        ["Odtwarzaj"] = "Play",
        ["Odtwarzaj albo pauza"] = "Play or pause",
        ["Głośność"] = "Volume",
        ["%d"] = "%d",
    },
})

--------------------------------------------------------------------------------
-- CLOCK: an analog clock in the house's zone or one given
--------------------------------------------------------------------------------

-- Zones by name: { standard offset in hours, summer time rule (eu, us or none) }
local ZONES = {}
local function zones(rule, off, names)
    for name in names:gmatch("%S+") do ZONES[name] = { off, rule } end
end
zones("eu", 0, "Europe/London Europe/Dublin Europe/Lisbon Atlantic/Canary")
zones("eu", 1, "Europe/Warsaw Europe/Berlin Europe/Paris Europe/Madrid Europe/Rome Europe/Amsterdam Europe/Brussels "
    .. "Europe/Vienna Europe/Prague Europe/Bratislava Europe/Budapest Europe/Copenhagen Europe/Oslo Europe/Stockholm "
    .. "Europe/Zurich Europe/Luxembourg Europe/Ljubljana Europe/Zagreb Europe/Belgrade")
zones("eu", 2, "Europe/Helsinki Europe/Kyiv Europe/Kiev Europe/Riga Europe/Tallinn Europe/Vilnius Europe/Athens "
    .. "Europe/Bucharest Europe/Sofia")
zones("us", -5, "America/New_York America/Toronto")
zones("us", -6, "America/Chicago")
zones("us", -7, "America/Denver")
zones("us", -8, "America/Los_Angeles America/Vancouver")
zones("us", -9, "America/Anchorage")
zones("none", 0, "UTC Etc/UTC")
zones("none", 2, "Africa/Johannesburg")
zones("none", 3, "Europe/Moscow Europe/Istanbul Europe/Minsk")
zones("none", 4, "Asia/Dubai")
zones("none", 5.5, "Asia/Kolkata")
zones("none", 7, "Asia/Bangkok")
zones("none", 8, "Asia/Shanghai Asia/Singapore Asia/Hong_Kong")
zones("none", 9, "Asia/Tokyo Asia/Seoul")
zones("none", -3, "America/Sao_Paulo")
zones("none", -7, "America/Phoenix")
zones("none", -10, "Pacific/Honolulu")

-- Days since 1970-01-01 of a date, and back (proleptic Gregorian)
local function daysOf(y, m, d)
    if m <= 2 then y = y - 1 end
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local doy = math.floor((153 * (m > 2 and m - 3 or m + 9) + 2) / 5) + d - 1
    return era * 146097 + yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy - 719468
end

local function civil(days)
    local z = days + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local m = mp < 10 and mp + 3 or mp - 9
    return yoe + era * 400 + (m <= 2 and 1 or 0), m, doy - math.floor((153 * mp + 2) / 5) + 1
end

-- 1 Monday .. 7 Sunday
local function weekday(days) return (days + 3) % 7 + 1 end

-- The day of the n-th Sunday of a month; n = -1 the last one
local function sunday(y, m, n)
    if n < 0 then
        local last = (m == 12 and daysOf(y + 1, 1, 1) or daysOf(y, m + 1, 1)) - 1
        return last - weekday(last) % 7
    end
    local first = daysOf(y, m, 1)
    return first + (7 - weekday(first)) % 7 + 7 * (n - 1)
end

-- "UTC", "UTC+2", "UTC-3:30": the offset in hours; nil for another text
local function fixedOffset(name)
    if name == "UTC" then return 0 end
    local sign, h, mm = name:match("^UTC([%+%-])(%d%d?)$")
    if not sign then sign, h, mm = name:match("^UTC([%+%-])(%d%d?):(%d%d)$") end
    if not sign then return nil end
    local off = tonumber(h) + (tonumber(mm) or 0) / 60
    if off > 14 or (tonumber(mm) or 0) >= 60 then return nil end
    return sign == "-" and -off or off
end

local function zoneKnown(name) return ZONES[name] ~= nil or fixedOffset(name) ~= nil end

-- The zone's offset in seconds at utc (Unix seconds)
local function zoneOffset(name, utc)
    local fixed = fixedOffset(name)
    if fixed then return fixed * 3600 end
    local z = ZONES[name]
    local off = z[1] * 3600
    local y = civil(math.floor(utc / 86400))
    local from, to
    if z[2] == "eu" then
        -- last Sunday of March to last Sunday of October, 01:00 UTC
        from, to = sunday(y, 3, -1) * 86400 + 3600, sunday(y, 10, -1) * 86400 + 3600
    elseif z[2] == "us" then
        -- second Sunday of March to first Sunday of November, 02:00 local time
        from, to = sunday(y, 3, 2) * 86400 + 7200 - off, sunday(y, 11, 1) * 86400 + 3600 - off
    end
    if from and utc >= from and utc < to then off = off + 3600 end
    return off
end

-- Local time in seconds since 1970-01-01 00:00 of the zone (the house's without one)
local function clockTime(name)
    local utc, off = os.time(), 0
    if datetime and datetime.now then
        local now = datetime.now()
        utc, off = now.timestamp, now.tzOffset or 0
    end
    local house = datetime and datetime.timezone and datetime.timezone() or ""
    if name and name ~= "" and name ~= house then off = zoneOffset(name, utc) end
    return utc + off
end

local WEEKDAYS = { "pn", "wt", "śr", "cz", "pt", "sb", "nd" }

device("clock", {
    options = {
        timezone = { type = "string" },                -- e.g. 'Europe/Warsaw'; without it the house's
        numbers = { type = "string" },                 -- 'quarters' (12, 3, 6, 9) or 'all'
        title = { type = "string" },                   -- under the centre, e.g. a city
        date = { type = "bool", default = false },     -- weekday and day in a window
    },

    draw = function(s, o)
        if o.timezone ~= nil and o.timezone ~= "" and not zoneKnown(o.timezone) then
            error("timezone: " .. o.timezone .. " is not a zone the clock knows; give one such as 'Europe/Warsaw' or 'UTC+2'", 0)
        end
        if o.numbers == "" then o.numbers = nil end
        if o.numbers ~= nil and o.numbers ~= "quarters" and o.numbers ~= "all" then
            error("numbers is 'quarters' (12, 3, 6, 9) or 'all'", 0)
        end
        local R = 124
        local f = s:group{ x = W / 2, y = 140 }
        f:ellipse{ rx = R, ry = R, fill = "$surface2", stroke = "$border", sw = 1.5 }

        local minor, major = {}, {}
        for i = 0, 59 do
            local a = math.rad(i * 6)
            local dx, dy = math.sin(a), -math.cos(a)
            local inner = i % 5 == 0 and R - 22 or R - 14
            local list = i % 5 == 0 and major or minor
            list[#list + 1] = string.format("M%.2f %.2f L%.2f %.2f", dx * (R - 9), dy * (R - 9), dx * inner, dy * inner)
        end
        f:path{ d = table.concat(minor, " "), stroke = "$text2", sw = 1.2, cap = "round" }
        f:path{ d = table.concat(major, " "), stroke = "$text", sw = 3, cap = "round" }

        if o.numbers then
            for h = 1, 12 do
                if o.numbers == "all" or h % 3 == 0 then
                    local a = math.rad(h * 30)
                    f:text{ x = math.sin(a) * (R - 38), y = -math.cos(a) * (R - 38), text = tostring(h), size = 17, weight = 600 }
                end
            end
        end
        if o.date then
            local g = f:group{ x = 26, y = 0 }
            g:rect{ y = -11, w = 46, h = 22, r = 5, fill = "$raised", stroke = "$border", sw = 1 }
            local map = {}
            for i, d in ipairs(WEEKDAYS) do map[tostring(i)] = d end
            g:text{ x = 14, y = 0, text = Draw.bind("wday", { map = map }), size = 10.5, weight = 600, fill = "$text2", maxW = 22 }
            g:text{ x = 34, y = 0, text = Draw.bind("day", { format = "%d" }), size = 12, weight = 700, fill = "$text", maxW = 20 }
        end
        if o.title and o.title ~= "" then
            f:text{ y = R * 0.42, text = o.title, size = 13, weight = 600, fill = "$text2", maxW = 140 }
        end

        -- hands: turned by the angles of each reading (a tween would spin them on a wrap or a return)
        local function hand(key, len, tail, width)
            f:group{ rotate = Draw.bind(key) }
                :path{ d = string.format("M0 %d L0 %.1f", tail, -len), stroke = "$text", sw = width, cap = "round",
                    show = Draw.bind("hands") }
        end
        hand("h", R * 0.52, 12, 7)
        hand("m", R * 0.8, 16, 4.5)
        f:ellipse{ rx = 6, ry = 6, fill = "$accent", stroke = "$surface2", sw = 2 }
        s:size(W, 280)
    end,

    values = function(o)
        local t = clockTime(o.timezone)
        local v = { h = t % 43200 / 120, m = t % 3600 / 10, hands = true }
        if o.date then
            local days = math.floor(t / 86400)
            local _, _, d = civil(days)
            v.wday, v.day = weekday(days), d
        end
        return v
    end,

    en = {
        ["pn"] = "Mon", ["wt"] = "Tue", ["śr"] = "Wed", ["cz"] = "Thu", ["pt"] = "Fri", ["sb"] = "Sat", ["nd"] = "Sun",
        ["%d"] = "%d",
    },
})

return plugin
