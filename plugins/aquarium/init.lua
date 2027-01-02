--[[
    Akwarium for vclu. The main widget is aquarium.tank: a whole tank seen from the front, planted by
    a list (scape), under the house's own lamp; every option may be left out, see the README.

        :widget('aquarium.tank', 'akwa', 'Akwarium', {})

    aquarium.aquarium is a simpler, smaller one that lives with the house. The fish
    swim faster in warmer water, the light and the air pump show and switch what they are tied to,
    the heater glows while it heats. Needs no permissions and no configuration in the panel:
    everything is the widget's options, on the user's dashboard.

        local lampa = _:get('CLU212345678.DOU7401')
        local pompa = _:get('CLU212345678.DOU7402')

        Dashboard.new('dom'):section('Salon', 'house')
          :widget('aquarium.aquarium', 'akwa', 'Akwarium', {
              temp   = _:get('CLU212345678.ONE7401'), -- the water's temperature
              light  = lampa,                   -- shown, and a button when mapped below
              pump   = pompa,
              heater = _:get('CLU212345678.DOU7403'),
              fish   = { { color = '#3fa9f5', count = 8 }, { color = '#f2545b', size = 1.7 } },
          }, {
              actions = {
                  toggle_light = function() lampa:switch() end,
                  toggle_pump  = function() pompa:switch() end,
              },
          })
        :build()

    Every option may be left out: without temp no thermometer and the fish swim at one speed,
    without light or pump no button for it. A button switches through the user's own function in
    opts.actions (the plugin never writes to the house); buttons = false draws none.
]]

local plugin = Plugin:new("aquarium", {
    name = "Akwarium",
    version = "1.2.0",
    description = "An aquarium widget for dashboards, tied to the house"
})
-- plugin:widget came with vclu 1.15
if type(plugin.widget) ~= "function" then
    error("@vclu/aquarium needs vclu 1.15 or newer", 0)
end

local W, H = 400, 240
local MAX_FISH = 40           -- all groups together
local MAX_PLANTS = 16

-- the fish of the default aquarium: a school and one that wanders alone
local DEFAULT_FISH = { { color = "#3fa9f5", count = 8 }, { color = "#f2545b", count = 1, size = 1.7 } }

-- the same layout for the same seed: a deterministic generator, not math.random
local function rng(seed)
    local s = (math.floor(seed or 1) * 7919 + 12345) % 2147483647
    if s == 0 then s = 1 end
    return function(a, b)
        s = (s * 16807) % 2147483647
        local r = (s - 1) / 2147483646
        if a then return a + r * (b - a) end
        return r
    end
end

local function round(x) return math.floor(x * 10 + 0.5) / 10 end

-- #rgb or #rrggbb towards white (t > 0) or black (t < 0); anything else as it is
local function shade(color, t)
    local hex = type(color) == "string" and color:match("^#(%x+)$")
    if hex and #hex == 3 then hex = hex:gsub(".", "%0%0") end
    if not hex or #hex ~= 6 then return color end
    local out = "#"
    for i = 1, 5, 2 do
        local c = tonumber(hex:sub(i, i + 1), 16)
        c = t > 0 and c + (255 - c) * t or c * (1 + t)
        out = out .. string.format("%02x", math.floor(c + 0.5))
    end
    return out
end

-- a value of the moment as on/off: true, a number other than 0, "on"
local function on(v)
    return v == true or (type(v) == "number" and v ~= 0) or v == "on"
end

local function blade(r, base)
    local h = r(45, 90)
    local lean = r(-16, 16)
    local w = r(2.5, 4)
    local function p(x, y) return round(x) .. " " .. round(y) end
    return "M" .. p(base - w, 0) ..
        " C" .. p(base - w - 5 + lean * 0.2, -h * 0.35) .. " " .. p(base - w + lean * 0.7, -h * 0.7) .. " " .. p(base + lean, -h) ..
        " C" .. p(base + lean * 0.7 + w + 4, -h * 0.65) .. " " .. p(base + lean * 0.2 + w + 2, -h * 0.3) .. " " .. p(base + w, 0) .. "Z", h
end

local function plants(s, r, n, y, z, top)
    for i = 1, n do
        local x = round((i - 0.5) * W / n + r(-14, 14))
        local g = s:group{ x = x, y = y, z = z, behave = { type = "sway", amp = round(r(3, 6)), period = round(r(3.5, 6)) } }
        for b = 1, math.floor(r(3, 6)) do
            local d, h = blade(r, (b - 2.5) * 3)
            g:path{ d = d, fill = { linear = { 0, 0, 0, -round(h) }, stops = { { 0, "#14402c" }, { 1, top } } } }
        end
    end
end

local function fishShape(g, color, size)
    local f = g:group{ scale = size }
    f:group{ x = -7, behave = { type = "sway", amp = 20, period = 0.45 } }
        :path{ d = "M0 0 L-8 -5 L-8 5Z", fill = color }
    f:ellipse{ rx = 9, ry = 4.2, fill = color }
    f:ellipse{ cx = 1, cy = 1.6, rx = 6, ry = 1.8, fill = "#ffffff30" }
    f:ellipse{ cx = 4.6, cy = -1, rx = 1, ry = 1, fill = "#0b1a20" }
end

local function neonShape(g, size)
    local f = g:group{ scale = size }
    f:group{ x = -6.2, behave = { type = "sway", amp = 18, period = 0.5 } }
        :path{ d = "M0.6 0L-3.6 -2.5L-2.7 0L-3.6 2.5Z", fill = "#e0344acc" }
    f:path{ d = "M-6.8 0C-3 -2.6 3 -3 6.6 0C3 2.8 -3 2.4 -6.8 0Z", fill = "#3c4660" }
    f:path{ d = "M-6.8 0.2C-4 1.9 0 2.4 2.4 2.1L1 0.4Z", fill = "#f0293f" }
    f:path{ d = "M-5.6 -0.6C-2 -1.7 3 -1.6 6 -0.3L5.6 0.4C2 -0.2 -2 -0.1 -5.6 0.2Z", fill = "#39dcff" }
    f:ellipse{ cx = 4.7, cy = -0.3, rx = 0.85, fill = "#0a1018" }
end

local function drawFish(g, f)
    if f.kind == "neon" then neonShape(g, f.size) else fishShape(g, f.color, f.size) end
end

local function isColor(c)
    local hex = c:match("^#(%x+)$")
    if hex then return #hex == 3 or #hex == 4 or #hex == 6 or #hex == 8 end
    return c:match("^%$%a[%w_]*$") ~= nil or c:match("^%$%a[%w_]*/%x%x$") ~= nil
end

-- the fish option checked: a list of { color, count, size }, MAX_FISH at most together; {} is none
local function fishList(list)
    list = list or DEFAULT_FISH
    if next(list) ~= nil and #list == 0 then
        error("fish is a list of groups: { { color = '#3fa9f5', count = 8 } }", 0)
    end
    local out, total = {}, 0
    for i, f in ipairs(list) do
        local where = "fish[" .. i .. "]"
        if type(f) ~= "table" then error(where .. " is { color = '#rrggbb', count = 1-30, size = 0.5-3 }", 0) end
        local count = f.count or 1
        if type(count) ~= "number" or count < 1 or count > 30 or count % 1 ~= 0 then
            error(where .. ".count is a whole number 1-30", 0)
        end
        local size = f.size or 1
        if type(size) ~= "number" or size < 0.5 or size > 3 then error(where .. ".size is a number 0.5-3", 0) end
        if f.color ~= nil and (type(f.color) ~= "string" or not isColor(f.color)) then
            error(where .. ".color is a colour like '#3fa9f5', got " .. tostring(f.color), 0)
        end
        total = total + count
        if total > MAX_FISH then error("at most " .. MAX_FISH .. " fish together", 0) end
        if f.kind ~= nil and f.kind ~= "neon" then error(where .. ".kind is 'neon' or left out", 0) end
        out[#out + 1] = { color = f.color or "#f2b544", count = count, size = size, kind = f.kind }
    end
    return out
end

local function button(s, x, key, action, icon, labelOff, labelOn)
    s:group{ x = x, y = 25, press = 0.86, tap = { action = action,
            label = Draw.bind(key, { map = { [false] = labelOff, [true] = labelOn } }),
            state = Draw.bind(key), area = { -18, -18, 36, 36 } } }
        :ellipse{ rx = 16, ry = 16, fill = Draw.bind(key, { map = { [false] = "$surface/c0", [true] = "#f2b544" }, tween = 250 }) }
        :icon{ name = icon, size = 18, fill = Draw.bind(key, { map = { [false] = "$text", [true] = "#141a21" } }) }
end

-- a placed widget whose user did not map the action has no button; this answers a stale page
local function unmapped(name)
    return function()
        return "Podpowiedź: akcja " .. name .. " nie jest podłączona: opts.actions = { " .. name .. " = function() ... end }"
    end
end

plugin:widget("aquarium", {
    options = {
        temp = { type = "value" },                  -- °C
        light = { type = "value" },                 -- on/off
        pump = { type = "value" },
        heater = { type = "value" },
        water = { type = "color", default = "#14505a" },
        fish = { type = "list" },
        plants = { type = "number", default = 12 },
        temp_range = { type = "numbers", count = 2, default = { 18, 30 } },  -- slowest .. fastest fish
        seed = { type = "number", default = 1 },    -- another layout of the plants and shoals
        buttons = { type = "bool", default = true },
    },

    -- given: the options the user passed; a home object not read yet is nil in o but given
    draw = function(s, o, given)
        local fish = fishList(o.fish)
        local nPlants = math.floor(o.plants)
        if nPlants < 0 or nPlants > MAX_PLANTS then error("plants is 0-" .. MAX_PLANTS, 0) end
        local lo, hi = o.temp_range[1], o.temp_range[2]
        if not (lo < hi) then error("temp_range is { slowest, fastest }, the first lower", 0) end
        local r = rng(o.seed)
        local function has(k) return o[k] ~= nil or (given ~= nil and given[k] == true) end
        local hasTemp, hasLight, hasPump, hasHeater = has("temp"), has("light"), has("pump"), has("heater")

        s:size(W, H)
        s:fog(shade(o.water, 0.06))
        s:i18n{ en = {
            ["Napowietrzanie, wyłączone"] = "Aeration, off",
            ["Napowietrzanie, włączone"] = "Aeration, on",
            ["Światło w akwarium, wyłączone"] = "Aquarium light, off",
            ["Światło w akwarium, włączone"] = "Aquarium light, on",
        } }
        s:rect{ w = W, h = H, fill = { linear = { 0, 0, 0, H },
            stops = { { 0, shade(o.water, 0.35) }, { 0.5, o.water }, { 1, shade(o.water, -0.45) } } } }

        -- light from above, fading with the lamp
        local rays = s:group{ opacity = hasLight and Draw.bind("light", { map = { [false] = 0, [true] = 1 }, tween = 800 }) or 1 }
        rays:path{ d = "M60 0 L112 0 L172 240 L78 240Z", fill = "#ffffff12" }
        rays:path{ d = "M190 0 L226 0 L268 240 L200 240Z", fill = "#ffffff0e" }
        rays:path{ d = "M300 0 L330 0 L364 240 L302 240Z", fill = "#ffffff0b" }

        local back = math.ceil(nPlants / 2)
        plants(s, r, back, 212, 0.7, "#3f9a62")

        local speed = function(slow, fast)
            if not hasTemp then return round((slow + fast) / 2) end
            return Draw.bind("temp", { range = { lo, hi }, to = { slow, fast } })
        end
        for i, f in ipairs(fish) do
            local z = round(0.1 + 0.2 * ((i - 1) % 3))
            local bx, by = round(r(30, 60)), round(r(45, 70))
            local g
            if f.count > 1 then
                g = s:group{ z = z, behave = { type = "school", bounds = { bx, by, 300, round(r(100, 130)) }, count = f.count,
                    speed = speed(0.35, 1.5), spread = { 42, 20 } } }
            else
                g = s:group{ z = z, behave = { type = "wander", bounds = { bx, by, 290, 100 }, speed = speed(0.3, 1.1) } }
            end
            drawFish(g, f)
        end

        plants(s, r, nPlants - back, 230, 0, "#4cc27a")

        if hasHeater then
            s:group{ x = 14, y = 38 }
                :rect{ w = 9, h = 112, r = 4.5, fill = "#ffffff1c", stroke = "#ffffff40", sw = 1 }
                :rect{ x = 2.5, y = 8, w = 4, h = 96, r = 2, fill = Draw.bind("heater", { map = { [false] = "#55606b", [true] = "#ff7a45" }, tween = 600 }) }
        end

        -- bubbles: with the pump while it runs, without one always a few
        s:rect{ x = 350, y = 214, w = 20, h = 6, r = 3, fill = "#2a3441" }
        s:group{ behave = { type = "emit", drift = 5, from = { 352, 212, 16 }, life = 4.6, max = 40, vel = { 0, -45 },
                rate = hasPump and Draw.bind("pump", { map = { [false] = 0, [true] = 6 } }) or 3 } }
            :ellipse{ rx = 2.4, ry = 2.4, fill = "#ffffff22", stroke = "#ffffffaa", sw = 0.8 }
        s:path{ d = "M0 6 C50 2 100 10 150 6 S250 2 300 6 S380 10 400 6", stroke = "#ffffff55", sw = 1.5, cap = "round",
            flow = { dash = { 30, 14 }, speed = 12 } }

        if hasLight then
            s:rect{ w = W, h = H, fill = "#04121a", opacity = Draw.bind("light", { map = { [false] = 0.6, [true] = 0 }, tween = 800 }) }
        end

        if hasTemp then
            s:rect{ x = 10, y = 10, w = 104, h = 30, r = 15, fill = "$surface/c0" }
            s:icon{ x = 27, y = 25, name = "thermo", size = 16,
                fill = hasHeater and Draw.bind("heater", { map = { [false] = "$text", [true] = "$warn" } }) or "$text" }
            s:text{ x = 40, y = 25.5, text = Draw.bind("temp", { format = "%.1f °C" }), size = 14, weight = 600, align = "left" }
        end

        if o.buttons then
            local x = 374
            if hasLight then
                button(s, x, "light", "toggle_light", "bulb", "Światło w akwarium, wyłączone", "Światło w akwarium, włączone")
                x = x - 38
            end
            if hasPump then
                button(s, x, "pump", "toggle_pump", "drop", "Napowietrzanie, wyłączone", "Napowietrzanie, włączone")
            end
        end
    end,

    values = function(o)
        local temp = tonumber(o.temp)
        return { temp = temp, light = on(o.light), pump = on(o.pump), heater = on(o.heater) }
    end,

    -- the house is switched by the user's own functions in opts.actions; these only answer
    -- when none is mapped
    actions = {
        toggle_light = unmapped("toggle_light"),
        toggle_pump = unmapped("toggle_pump"),
    },
})

--------------------------------------------------------------------------------
-- aquarium.tank: the whole tank from the front, the lamp above it, planted by a list
--------------------------------------------------------------------------------

local TW, TH = 400, 300
local GLASS = "M2 106H378L352 300H27Z"
local WATER = "M5 107H376L352 300H29Z"
local SURFACE, DEPTH = 107, 131      -- a height of 100 reaches from the ground to the surface
local MAX_SCAPE = 16
local MAX_STEMS, ALL_STEMS = 60, 750 -- in one entry, in the tank
local SCAPE_KEYS = {
    stems = { x = true, height = true, leaf = true, color = true, tip = true, density = true },
    rock = { x = true, width = true, height = true, color = true, shape = true, moss = true },
    bush = { x = true, width = true, height = true, color = true, tip = true },
    lawn = { x = true, color = true, tip = true },
    gravel = { x = true, color = true },
}
local LEAVES = {
    long = { step = 7, len = 23, wide = 2.3, wild = 34, gap = 9, color = "#3f6129", tip = "#9a9560" },
    short = { step = 3.8, len = 8, wide = 1.2, wild = 26, gap = 5, color = "#1b3620", tip = "#7a9350" },
    moss = { step = 3.6, len = 10.5, wide = 1.8, wild = 26, gap = 5.5, color = "#0d2116", tip = "#33592f" },
    broad = { step = 9, len = 22, wide = 4.2, wild = 14, gap = 16, color = "#6d2430", tip = "#c8384a" },
}
local DEFAULT_SCAPE = {
    { type = "stems", x = { 30, 95 }, height = { 60, 65, 90, 95 }, leaf = "short" },
    { type = "stems", x = { 2, 28 }, height = { 95, 80 }, leaf = "long" },
    { type = "bush", x = 32, width = 20, height = 34 },
    { type = "rock", x = 72, width = 15, height = 54 },
    { type = "lawn", x = { 24, 100 } },
}

local function n1(x) return string.format("%.1f", x) end

-- a leaf from x, y at a degrees off the vertical
local function leaf(x, y, a, len, wide)
    local rad = math.rad(a)
    local dx, dy = math.sin(rad), -math.cos(rad)
    local mx, my = x + dx * len * 0.45, y + dy * len * 0.45
    return "M" .. n1(x) .. " " .. n1(y) ..
        "Q" .. n1(mx - dy * wide) .. " " .. n1(my + dx * wide) .. " " .. n1(x + dx * len) .. " " .. n1(y + dy * len) ..
        "Q" .. n1(mx + dy * wide) .. " " .. n1(my - dx * wide) .. " " .. n1(x) .. " " .. n1(y) .. "Z"
end

-- a stem 100 high: pairs of leaves, steeper towards the top
local function stemSymbol(s, r, name, kind, color, tip)
    local bend = r(-11, 11)
    local d = {}
    local y = -4
    while y > -100 do
        local k = -y / 100
        for side = -1, 1, 2 do
            if r(0, 1) > 0.12 then
                d[#d + 1] = leaf(bend * k * k, y - r(0, kind.step * 0.6), side * (74 - 40 * k + r(-kind.wild, kind.wild)),
                    kind.len * (1 - 0.35 * k) * r(0.55, 1.2), kind.wide * r(0.75, 1.15))
            end
        end
        y = y - kind.step * r(0.8, 1.2)
    end
    for a = -27, 27, 27 do
        d[#d + 1] = leaf(bend, -98, a + r(-14, 14), kind.len * r(0.4, 0.6), kind.wide * 0.8)
    end
    s:symbol(name)
        :path{ d = "M0 0Q0 -50 " .. n1(bend) .. " -100", stroke = shade(color, -0.1), sw = 1, cap = "round" }
        :path{ d = table.concat(d), fill = { linear = { 0, 0, 0, -100 }, stops = { { 0, color }, { 1, tip } } } }
end

-- 0-100 across the tank at the ground
local function across(x) return 24 + x * 3.28 end

-- the ground: a gentle hill towards the right
local function ground(x)
    if x < 230 then return 238 - math.max(0, x - 140) * 0.15 end
    return 224.5 + math.max(0, x - 300) * 0.28
end

-- list's value at k (0..1), its items evenly spread
local function along(list, k)
    if #list == 1 then return list[1] end
    local at = k * (#list - 1)
    local i = math.min(math.floor(at), #list - 2)
    return list[i + 1] + (list[i + 2] - list[i + 1]) * (at - i)
end

local function stems(s, water, r, e, i, most)
    local kind = LEAVES[e.leaf]
    local names = {}
    for v = 1, 3 do
        names[v] = "stem" .. i .. "_" .. v
        stemSymbol(s, r, names[v], kind, shade(e.color, (v - 2) * 0.12), shade(e.tip, (v - 2) * 0.16))
    end
    local x0, x1 = across(e.x[1]), across(e.x[2])
    local x, k = x0, 0
    -- too dense for the limit: spread wider, never cut short of the right end
    local gap = math.max(kind.gap / e.density, (x1 - x0) / (most * 0.85))
    while x <= x1 and k < most do
        k = k + 1
        local tall = along(e.height, x1 > x0 and (x - x0) / (x1 - x0) or 0) / 100 * DEPTH
        tall = math.max(8, tall * (x1 > x0 and r(0.86, 1.04) or 1))
        water:group{ x = round(x), y = round(ground(x)), rotate = round(r(-5, 5)),
                behave = { type = "sway", amp = round(r(0.8, 2)), period = round(r(4.5, 7.5)) } }
            :use{ symbol = names[k % 3 + 1], scale = math.floor(tall) / 100 }
        x = x + gap * r(0.7, 1.3)
    end
end

-- Rocks drawn on 100 x 100, y up from the foot: outline, light faces, cracks, a hollow
local ROCKS = {
    { edge = "M46 100L60 99L74 86L82 71L86 52L94 32L100 10L94 0L4 0L0 17L4 37L2 60L14 72L24 88Z",
        faces = { "M4 40L20 47L34 35L40 2L8 0L0 17Z", "M46 32L64 41L82 32L88 5L48 2Z", "M52 96L66 85L72 65L62 55L52 72Z" },
        cracks = "M42 82L46 62L34 50L44 35L40 2M68 77L76 57L68 42M16 52L22 37L14 20M60 37L66 20L60 4M80 37L86 17",
        hollow = "M26 67L52 72L62 60L46 49L22 52Z" },
    { edge = "M44 100L62 93L76 76L91 54L100 25L94 0L0 0L9 29L26 44L38 65Z",
        faces = { "M47 95L62 71L56 51L70 29L64 2L82 0L94 25L82 55L68 78Z" },
        cracks = "M38 62L47 40L32 22L41 2M65 84L74 62L65 47M18 33L26 11" },
}

local function rock(s, r, e)
    local x, foot = across(e.x), ground(across(e.x)) + 13
    local w, h = e.width * 3.28, e.height / 100 * DEPTH
    local function fit(d)
        local out = d:gsub("([%d.]+) ([%d.]+)", function(a, b)
            return n1(x + (tonumber(a) / 100 - 0.5) * w) .. " " .. n1(foot - tonumber(b) / 100 * h)
        end)
        return out
    end
    local shape = ROCKS[e.shape]
    s:path{ d = fit(shape.edge), fill = { linear = { round(x - w / 2), round(foot - h), round(x + w / 2), round(foot) },
        stops = { { 0, shade(e.color, 0.12) }, { 0.5, e.color }, { 1, shade(e.color, -0.4) } } } }
    for _, d in ipairs(shape.faces) do s:path{ d = fit(d), fill = shade(e.color, 0.38), opacity = 0.65 } end
    s:path{ d = fit(shape.cracks), stroke = shade(e.color, -0.75), sw = 1.6, cap = "round", opacity = 0.8 }
    if shape.hollow then s:path{ d = fit(shape.hollow), fill = shade(e.color, -0.8), opacity = 0.7 } end
    if e.moss then
        local d = {}
        for _ = 1, 26 do
            d[#d + 1] = leaf(x + r(-0.24, 0.2) * w, foot - r(0.5, 0.95) * h, r(-90, 90), r(4, 8), 1.6)
        end
        s:path{ d = table.concat(d), fill = "#37602fd0" }
    end
end

local function bush(s, r, e)
    local x = across(e.x)
    local rx, ry = e.width * 1.64, e.height / 100 * DEPTH / 2
    local cy = ground(x) + 6 - ry
    local d, tips = {}, {}
    for _ = 1, 95 do
        local a, q = r(0, 6.28), math.sqrt(r(0, 1))
        d[#d + 1] = leaf(x + math.cos(a) * q * rx, cy + math.sin(a) * q * ry, r(-110, 110), r(9, 17), r(3, 5))
    end
    for _ = 1, 5 do tips[#tips + 1] = leaf(x + r(-0.8, 0.8) * rx, cy + r(-0.8, 0.5) * ry, r(30, 85), r(9, 14), r(4, 5.5)) end
    s:ellipse{ cx = round(x), cy = round(cy + 4), rx = round(rx), ry = round(ry), fill = shade(e.color, -0.7) }
    s:path{ d = table.concat(d), stroke = shade(e.color, -0.75), sw = 0.5,
        fill = { linear = { 0, round(cy - ry), 0, round(cy + ry) }, stops = { { 0, e.color }, { 1, shade(e.color, -0.6) } } } }
    s:path{ d = table.concat(tips), fill = e.tip }
end

local function grass(r, count, x0, x1, top, low, high)
    local d = {}
    for _ = 1, count do
        local x = r(x0, x1)
        local y = top(x)
        local h, lean = r(6, high), r(-6, 6)
        d[#d + 1] = "M" .. n1(x) .. " " .. n1(y + r(0, 1) * (low - y)) .. "q" .. n1(lean * 0.2) .. " " .. n1(-h * 0.7) ..
            " " .. n1(lean) .. " " .. n1(-h)
    end
    return table.concat(d)
end

local function lawn(s, r, e)
    local x0, x1 = across(e.x[1]), across(e.x[2])
    local w = x1 - x0
    -- rounded off at the left end, where the ground shows in front of it
    local function top(x) return ground(x) + 6 + math.max(0, 1 - (x - x0) / 40) * 12 end
    local d = "M" .. n1(x0) .. " 262"
    for i = 0, 10 do d = d .. "L" .. n1(x0 + w * i / 10) .. " " .. n1(top(x0 + w * i / 10)) end
    s:path{ d = d .. "L" .. n1(x1 - 4) .. " 266Q" .. n1(x0 + w / 2) .. " 284 " .. n1(x0) .. " 262Z",
        fill = { linear = { 0, 224, 0, 276 }, stops = { { 0, shade(e.color, -0.25) }, { 1, shade(e.color, -0.75) } } } }
    s:path{ d = grass(r, math.floor(w), x0 + 2, x1, top, 268, 13), stroke = shade(e.color, -0.35), sw = 0.9, cap = "round" }
    s:path{ d = grass(r, math.floor(w), x0 + 2, x1, top, 264, 15), stroke = e.color, sw = 0.8, cap = "round" }
    s:path{ d = grass(r, math.floor(w / 2), x0 + 4, x1, top, 258, 17), stroke = e.tip, sw = 0.6, cap = "round" }
    for i = 0, math.floor(w / 27) - 1 do
        local x = x0 + 18 + i * 27
        s:group{ x = round(x), y = round(top(x) + 8), behave = { type = "sway", amp = 5, period = round(r(4, 6)) } }
            :path{ d = "M0 0q-1 -9 -6 -15M0 0q0 -10 1 -18M1 0q2 -9 6 -14M-1 0q-3 -6 -9 -9", stroke = e.tip, sw = 0.7, cap = "round" }
    end
end

local function gravel(s, r, e)
    local x0, x1 = across(e.x[1]), across(e.x[2])
    local d = {}
    for _ = 1, math.floor((x1 - x0) * 1.2) do
        local x = r(x0, x1)
        d[#d + 1] = "M" .. n1(x) .. " " .. n1(r(ground(x) + 6, 268)) .. "h0.1"
    end
    s:path{ d = table.concat(d), stroke = e.color, sw = 1.8, cap = "round", opacity = 0.65 }
end

local function inRange(v, lo, hi) return type(v) == "number" and v >= lo and v <= hi end

-- { from, to } across the tank; one number is a single place when single
local function span(v, where, single)
    if single and inRange(v, 0, 100) then return { v, v } end
    if type(v) == "table" and inRange(v[1], 0, 100) and inRange(v[2], 0, 100) and v[1] <= v[2] then return { v[1], v[2] } end
    error(where .. ".x is { from, to }, 0-100 from the left" .. (single and ", or one number" or ""), 0)
end

-- the scape option checked, with defaults
local function scapeList(list)
    list = list or DEFAULT_SCAPE
    if next(list) ~= nil and #list == 0 then
        error("scape is a list: { { type = 'lawn', x = { 20, 100 } } }", 0)
    end
    if #list > MAX_SCAPE then error("scape: at most " .. MAX_SCAPE .. " entries", 0) end
    local out = {}
    for i, e in ipairs(list) do
        local where = "scape[" .. i .. "]"
        local keys = type(e) == "table" and SCAPE_KEYS[e.type]
        if not keys then error(where .. ".type is 'stems', 'rock', 'bush', 'lawn' or 'gravel'", 0) end
        for k in pairs(e) do
            if k ~= "type" and not keys[k] then error(where .. ": " .. e.type .. " has no " .. tostring(k), 0) end
        end
        for _, k in ipairs({ "color", "tip" }) do
            local c = e[k]
            if c ~= nil and (type(c) ~= "string" or not (c:match("^#%x%x%x$") or c:match("^#%x%x%x%x%x%x$"))) then
                error(where .. "." .. k .. " is a colour like '#3f6129'", 0)
            end
        end
        local function size(k, default)
            local v = e[k] or default
            if not inRange(v, 3, 100) then error(where .. "." .. k .. " is 3-100", 0) end
            return v
        end
        local c = { type = e.type, color = e.color, tip = e.tip }
        if e.type == "stems" then
            local kind = LEAVES[e.leaf or "short"]
            if not kind then error(where .. ".leaf is 'long', 'short', 'moss' or 'broad'", 0) end
            c.leaf, c.x = e.leaf or "short", span(e.x, where, true)
            c.height = type(e.height) == "table" and e.height or { e.height or 80 }
            if #c.height == 0 then error(where .. ".height is 3-100 or a list of them", 0) end
            for _, h in ipairs(c.height) do
                if not inRange(h, 3, 100) then error(where .. ".height is 3-100 or a list of them", 0) end
            end
            c.density = e.density or 1
            if not inRange(c.density, 0.3, 2) then error(where .. ".density is 0.3-2", 0) end
            c.color, c.tip = e.color or kind.color, e.tip or (e.color and shade(e.color, 0.35)) or kind.tip
        elseif e.type == "rock" or e.type == "bush" then
            if not inRange(e.x, 0, 100) then error(where .. ".x is its middle, 0-100 from the left", 0) end
            c.x, c.width, c.height = e.x, size("width", 15), size("height", 40)
            if e.type == "rock" then
                c.shape, c.moss, c.color = e.shape or 1, e.moss == true, e.color or "#8f8a86"
                if not ROCKS[c.shape] then error(where .. ".shape is 1 or 2", 0) end
            else
                c.color, c.tip = e.color or "#2f6b33", e.tip or "#5fce3e"
            end
        else
            c.x = span(e.x, where)
            if e.type == "lawn" then c.color, c.tip = e.color or "#3f8f33", e.tip or "#83c95a"
            else c.color = e.color or "#7d5557" end
        end
        out[i] = c
    end
    return out
end

-- 0..100 of what light reads: a dimmer's 0..1, a relay's 0 or 1, true, "on"
local function levelOf(v)
    if type(v) == "number" then return math.floor(math.max(0, math.min(1, v)) * 100 + 0.5) end
    return on(v) and 100 or 0
end

-- base and the lamp's colour mixed on the wall, darker under a dimmed lamp
local function wallColor(base, light, level)
    local b, l = shade(base, 1e-9), shade(light, 1e-9)
    if not (b:match("^#%x%x%x%x%x%x$") and l:match("^#%x%x%x%x%x%x$")) then return base end
    local k = 0.22 + 0.78 * level / 100
    local out = "#"
    for i = 2, 6, 2 do
        local c = tonumber(b:sub(i, i + 1), 16) * 0.7 + tonumber(l:sub(i, i + 1), 16) * 0.3
        out = out .. string.format("%02x", math.floor(c * k + 0.5))
    end
    return out
end

local function lampColor(c)
    if type(c) == "string" and (c:match("^#%x%x%x%x%x%x$") or c:match("^#%x%x%x$")) then return c end
    return "#ffffff"
end

plugin:widget("tank", {
    options = {
        light = { type = "value" },                 -- a dimmer's 0..1, or on/off
        light_color = { type = "value" },           -- "#rrggbb" of the moment
        light_name = { type = "string", default = "Światło" },
        status = { type = "value" },                -- a text beside the brightness
        controls = { type = "value" },              -- whether the light's controls are open: gives the button
        temp = { type = "value" },
        temp_range = { type = "numbers", count = 2, default = { 18, 30 } },
        fish = { type = "list" },
        scape = { type = "list" },
        wall = { type = "color", default = "#8e88a8" },
        soil = { type = "color", default = "#4a3034" },
        pipes = { type = "bool", default = true },
        co2 = { type = "bool", default = false },
        seed = { type = "number", default = 1 },
    },

    strings = { en = {
        ["Światło"] = "Light", ["Steruj światłem"] = "Light controls", ["Zamknij"] = "Close",
        ["Sterowanie światłem, zamknięte"] = "Light controls, closed",
        ["Sterowanie światłem, otwarte"] = "Light controls, open",
    } },

    draw = function(s, o, given)
        local fish, scape = fishList(o.fish or { { kind = "neon", count = 11 } }), scapeList(o.scape)
        local lo, hi = o.temp_range[1], o.temp_range[2]
        if not (lo < hi) then error("temp_range is { slowest, fastest }, the first lower", 0) end
        local r = rng(o.seed)
        local function has(k) return o[k] ~= nil or (given ~= nil and given[k] == true) end
        local hasLight = has("light")
        local lit = Draw.bind("level", { range = { 0, 100 }, to = { 0, 1 }, tween = 800 })
        local glow = Draw.bind("glow", { tween = 800 })
        local wall = Draw.bind("wall", { tween = 800 })

        s:size(TW, TH)
        -- the wall in the lamp's light, a dark room on the left
        s:rect{ w = TW, h = TH, fill = "#17141f" }
        s:path{ d = "M58 0H400V300H62Z", fill = wall }
        s:path{ d = "M330 0H400V300H330Z", fill = "#1a102c70" }
        s:path{ d = "M58 0H400V52L330 48L58 58Z", fill = { linear = { 0, 0, 0, 58 },
            stops = { { 0, "#120c20d8" }, { 0.75, "#1a123066" }, { 1, "#1a123000" } } } }
        s:rect{ y = 100, w = TW, h = 200, fill = { linear = { 0, 100, 0, 300 }, stops = { { 0, "#1a123000" }, { 1, "#0d0a16b0" } } } }
        s:path{ d = "M62 37L318 40L372 106L62 104Z", opacity = lit,
            fill = { linear = { 0, 37, 0, 106 }, stops = { { 0, "#ffffff50" }, { 1, "#ffffff08" } } } }
        s:path{ d = GLASS, fill = "#c9d6ff18" }

        -- stems behind the fish, nothing above the surface
        local water = s:group{ clip = { kind = "path", d = WATER } }
        local rows = 0
        for _, e in ipairs(scape) do if e.type == "stems" then rows = rows + 1 end end
        local most = math.min(MAX_STEMS, math.floor(ALL_STEMS / math.max(rows, 1)))
        for i, e in ipairs(scape) do
            if e.type == "stems" then stems(s, water, r, e, i, most) end
        end
        local speed = has("temp") and Draw.bind("temp", { range = { lo, hi }, to = { 0.3, 1.1 } }) or 0.55
        for _, f in ipairs(fish) do
            if f.count > 1 then
                drawFish(s:group{ behave = { type = "school", bounds = { round(r(110, 140)), 135, 150, 50 }, count = f.count,
                    speed = speed, spread = { 40, 20 } } }, f)
            else
                drawFish(s:group{ behave = { type = "wander", bounds = { 80, 130, 220, 75 }, speed = speed } }, f)
            end
        end

        s:path{ d = "M22 238C50 234 80 238 106 246L352 236L346 300H29Z", fill = { linear = { 0, 236, 0, 300 },
            stops = { { 0, o.soil }, { 0.45, shade(o.soil, -0.5) }, { 1, shade(o.soil, -0.85) } } } }
        local front = s:group{ clip = { kind = "path", d = WATER } }
        for _, e in ipairs(scape) do
            if e.type == "bush" then bush(front, r, e)
            elseif e.type == "rock" then rock(front, r, e)
            elseif e.type == "lawn" then lawn(front, r, e)
            elseif e.type == "gravel" then gravel(front, r, e) end
        end

        if o.co2 then
            s:path{ d = "M334 182C329 180 330 172 337 172C345 172 346 180 345 187", stroke = "#dff2f4b0", sw = 1.8, cap = "round" }
            s:ellipse{ cx = 333, cy = 180, rx = 4.5, ry = 4, fill = "#2f7d5490", stroke = "#e6f6f8b0", sw = 1 }
            s:ellipse{ cx = 350, cy = 180, rx = 2, ry = 5, fill = "#e8dfe6a0" }
            s:group{ behave = { type = "emit", from = { 330, 175, 5 }, rate = 4, life = 4, max = 20, vel = { 0, -16 }, drift = 3 } }
                :ellipse{ rx = 0.9, fill = "#ffffff70" }
        end

        -- dusk in the water under a dimmed lamp
        s:path{ d = GLASS, fill = "#070510", opacity = Draw.bind("level", { range = { 0, 70 }, to = { 0.72, 0 }, tween = 800 }) }
        s:path{ d = GLASS, opacity = lit, fill = { linear = { 0, 106, 0, 190 }, stops = { { 0, "#ffffff26" }, { 1, "#ffffff00" } } } }

        if o.pipes then
            s:path{ d = "M102 95V84C102 75 110 75 111 84V97", stroke = "#6f7486", sw = 4, cap = "round" }
            s:path{ d = "M101.5 94V84C102 77 108 76 110 83", stroke = "#d5d8e6a0", sw = 1, cap = "round" }
        end
        s:path{ d = "M0 91L380 96L376 107H4Z", fill = "#d9d2ff30" }
        s:path{ d = "M4 104C60 101 110 106 170 103S300 101 376 106", stroke = "#ffffff70", sw = 1, cap = "round",
            flow = { dash = { 26, 12 }, speed = 9 } }
        s:path{ d = "M4 107C80 105 150 109 230 107S330 106 377 107", stroke = "#2a2338b0", sw = 1.6 }
        s:path{ d = "M0 91L380 96", stroke = "#f1ecffa0", sw = 1 }
        if o.pipes then
            local arch = "M362 96V77C362 58 328 58 327 78L325 98C324 106 320 110 313 114"
            s:path{ d = arch, stroke = "#3a3a46", sw = 7.5, cap = "round" }
            s:path{ d = arch, stroke = "#8f92a3", sw = 4.5, cap = "round" }
            s:path{ d = "M360.8 94V77C360 61 330 61 328.6 78L326.6 97", stroke = "#f4f4ffc0", sw = 1.2, cap = "round" }
            s:rect{ x = 344, y = 93, w = 30, h = 4, r = 1.5, fill = "#e8e4ff70" }
        end
        s:path{ d = "M1 92L27 300M380 97L353 300", stroke = "#9fc4d8b0", sw = 2.2 }
        s:path{ d = "M4 92L30 300", stroke = "#ffffff40", sw = 0.8 }

        -- the lamp
        s:path{ d = "M50 0V24M327 0V28", stroke = "#0b0a10", sw = 1 }
        s:path{ d = "M54 31L318 36L314 41L60 37Z", fill = "#3b3547" }
        s:path{ d = "M54 31L318 36L314 41L60 37Z", fill = glow, opacity = lit }
        s:path{ d = "M40 21L338 26C340 26 341 28 341 30V35L52 31L40 30Z", fill = "#0e0c13" }
        s:path{ d = "M41 22L338 27", stroke = "#4c465c", sw = 0.8 }

        if has("temp") then
            s:rect{ x = 8, y = 50, w = 78, h = 24, r = 12, fill = "#0b0910c8" }
            s:icon{ x = 21, y = 62, name = "thermo", size = 13, fill = "#ffffff" }
            s:text{ x = 31, y = 62.5, text = Draw.bind("temp", { format = "%.1f °C" }), size = 12, weight = 600, align = "left", fill = "#ffffff" }
        end

        if not hasLight and not has("controls") then return end
        s:rect{ y = 268, w = TW, h = 32, fill = "#0b0910c8" }
        if hasLight then
            s:ellipse{ cx = 18, cy = 284, rx = 6, fill = glow, stroke = "#ffffff80", sw = 1 }
            s:text{ x = 31, y = 284, text = o.light_name, size = 12, weight = 700, align = "left", maxW = 76, fill = "#ffffff" }
            s:text{ x = 112, y = 284, show = Draw.bind("known"), text = Draw.bind("level", { format = "%d%%" }), size = 12, weight = 600, align = "left", fill = "#ffffff" }
            if has("status") then
                s:text{ x = 150, y = 284, text = Draw.bind("status"), size = 11, align = "left", maxW = 110, fill = "#c9c3d8" }
            end
        end
        if has("controls") then
            local function tap(area)
                return { action = "toggle_controls", state = Draw.bind("open"), area = area, label = Draw.bind("open",
                    { map = { [true] = "Sterowanie światłem, otwarte", [false] = "Sterowanie światłem, zamknięte" } }) }
            end
            local ink = Draw.bind("open", { map = { [true] = "#ffffff", [false] = "$onAccent" } })
            s:group{ tap = tap({ 40, 8, 302, 42 }) }
            s:group{ x = 266, y = 268, press = 0.95, tap = tap({ 0, 0, 132, 32 }) }
                :rect{ x = 2, y = 4, w = 126, h = 24, r = 12, fill = Draw.bind("open", { map = { [true] = "#4a4358", [false] = "$accent" }, tween = 200 }) }
                :icon{ x = 17, y = 16, name = "bulb", size = 14, fill = ink }
                :text{ x = 74, y = 16, size = 12, weight = 600, maxW = 98, fill = ink,
                    text = Draw.bind("open", { map = { [true] = "Zamknij", [false] = "Steruj światłem" } }) }
        end
    end,

    -- without a light, or before its first report, the tank is lit and no percentage is shown
    values = function(o)
        local level = o.light == nil and 100 or levelOf(o.light)
        local color = lampColor(o.light_color)
        return {
            level = level, glow = level > 0 and color or "$dim", wall = wallColor(o.wall, color, level),
            known = o.light ~= nil, open = on(o.controls), temp = tonumber(o.temp),
            status = o.status ~= nil and tostring(o.status) or nil,
        }
    end,

    actions = { toggle_controls = unmapped("toggle_controls") },
})

--------------------------------------------------------------------------------
-- The plugin's own dashboard (vclu 1.17): a planted tank under a lamp of its own that follows the
-- day, there right after install. It touches nothing in the house; a real lamp goes on your dashboard.

-- the lamp's day: { from minute, to minute, level from, level to, colour, what it is }
local DAY = {
    { 0, 420, 0, 0, "#6d8cff", "noc" },
    { 420, 540, 0, 1, "#ffb36b", "świt" },
    { 540, 1140, 1, 1, "#f4f8ff", "dzień" },
    { 1140, 1260, 1, 0.25, "#ff9a52", "zmierzch" },
    { 1260, 1320, 0.25, 0, "#6d8cff", "księżyc" },
    { 1320, 1440, 0, 0, "#6d8cff", "noc" },
}
local FAST_MIN = 2 -- a whole day in 2 minutes while sped up

local fast = { since = nil } -- os.time() when the day was sped up, nil at the real time

-- the minute of the lamp's day: the clock's, or the sped-up day's
local function minuteOfDay()
    if fast.since then
        return math.floor(((os.time() - fast.since) / (FAST_MIN * 60) * 1440 + 420) % 1440)
    end
    local t = datetime.now() -- the house's zone; os.date is the server's, often UTC
    return t.hour * 60 + t.minute
end

local function phase()
    local m = minuteOfDay()
    for _, p in ipairs(DAY) do
        if m >= p[1] and m < p[2] then
            local k = (m - p[1]) / (p[2] - p[1])
            return p[3] + (p[4] - p[3]) * k, p[5], p[6], m
        end
    end
    return 0, "#6d8cff", "noc", m
end

if plugin:has("dashboard:widget") then
    plugin:dashboard("zbiornik"):name("Akwarium (pokaz)"):icon("water"):poll(2)
        :section("Akwarium", "water")
            :widget("tank", "zbiornik", "Akwarium", {
                light = function() return (phase()) end,
                light_color = function() local _, c = phase() return c end,
                light_name = "Lampa",
                status = function()
                    local _, _, what, m = phase()
                    return string.format("%s, %02d:%02d%s", what, math.floor(m / 60), m % 60, fast.since and " (szybko)" or "")
                end,
                co2 = true,
                fish = { { kind = "neon", count = 11, size = 1.3 }, { kind = "neon", size = 1.4 } },
            })
            :button("szybko", "Doba w 2 minuty", "fast-forward", function()
                fast.since = not fast.since and os.time() or nil
                return fast.since and "Doba w 2 minuty" or "Zegar domu"
            end)
        :build()
end

return plugin
