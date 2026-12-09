--[[
    Akwarium for vclu: a dashboard widget drawing an aquarium that lives with the house. The fish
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
    version = "1.0.0",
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
        out[#out + 1] = { color = f.color or "#f2b544", count = count, size = size }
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
            fishShape(g, f.color, f.size)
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

return plugin
