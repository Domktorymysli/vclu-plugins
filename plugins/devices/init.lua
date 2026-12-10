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
    version = "1.0.0",
    description = "Dashboard widgets for home devices: heat recovery, heat pump, air conditioner, roller blind"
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
        ["Moc"] = "Power",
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

return plugin
