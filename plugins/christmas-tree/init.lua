--[[
    Choinka for vclu: a dashboard widget drawing a Christmas tree that lives with the house. Its
    lights go dark while the real tree is off, and up to three buttons next to it show and switch
    what they are tied to (the tree, its lights, a star). Under the tree, how many days are left
    to Christmas Eve. Needs no permissions and no configuration in the panel: everything is the
    widget's options, on the user's dashboard.

        local choinka = _:get('CLU212345678.DOU0001')
        local lampki  = _:get('CLU212345678.DOU0002')

        Dashboard.new('dom'):section('Salon', 'house')
          :widget('christmas-tree.tree', 'choinka', 'Choinka', {
              tree   = choinka,               -- a button, and the drawn lights follow it
              lights = lampki,
              mode   = 'twinkle',
          }, {
              actions = {
                  toggle_tree   = function() choinka:switch() end,
                  toggle_lights = function() lampki:switch() end,
              },
          })
        :build()

    Every option may be left out: without tree, lights or star no button for it and the drawn
    lights are always on. A button switches through the user's own function in opts.actions
    (the plugin never writes to the house); buttons = false draws none.
]]

local plugin = Plugin:new("christmas-tree", {
    name = "Choinka",
    version = "1.0.0",
    description = "A Christmas tree widget for dashboards: its lights and buttons tied to the house"
})
-- plugin:widget came with vclu 1.15
if type(plugin.widget) ~= "function" then
    error("@vclu/christmas-tree needs vclu 1.15 or newer", 0)
end

local W, H = 300, 400
local MAX_BAUBLES = 16
local MAX_LABEL = 24

local PALETTES = {
    warm = { "#ffc56b" },
    cold = { "#dcf2ff" },
    multi = { "#ff4d5e", "#ffc23d", "#4da3ff", "#4fd67a", "#ff7ad9" },
    red = { "#ff4d5e" },
    gold = { "#ffcf4d" },
    blue = { "#4da3ff" },
}
-- an unlit bulb: its colour dimmed towards grey glass, never black
local function unlit(c)
    local hex = c:match("^#(%x%x%x%x%x%x)")
    local out = "#"
    for i = 1, 5, 2 do
        local v = tonumber(hex:sub(i, i + 1), 16) * 0.3 + 0x74 * 0.7
        out = out .. string.format("%02x", math.floor(v * 0.85 + 0.5))
    end
    return out
end
local MODES = { steady = true, twinkle = true, chase = true }
local TOPPERS = { star = true, tip = true, none = true }
local DEFAULT_LABELS = { "Choinka", "Lampki", "Gwiazda" }
local DEFAULT_BAUBLES = { "#d62839", "#f2b544", "#2f7de1", "#e9edf5" }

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
local function p(x, y) return round(x) .. " " .. round(y) end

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

local function isColor(c)
    if type(c) ~= "string" then return false end
    local hex = c:match("^#(%x+)$")
    if hex then return #hex == 3 or #hex == 4 or #hex == 6 or #hex == 8 end
    return c:match("^%$%a[%w_]*$") ~= nil or c:match("^%$%a[%w_]*/%x%x$") ~= nil
end

-- a value of the moment as on/off: true, a number other than 0, "on"; nil before a first report
local function on3(v)
    if v == nil then return nil end
    return v == true or (type(v) == "number" and v ~= 0) or v == "on"
end

local function keys(t)
    local out = {}
    for k in pairs(t) do out[#out + 1] = "'" .. k .. "'" end
    table.sort(out)
    return table.concat(out, ", ")
end

local function oneOf(name, v, set)
    if not set[v] then error(name .. " is one of " .. keys(set) .. ", got " .. tostring(v), 0) end
    return v
end

--------------------------------------------------------------------------------
-- The date, for the countdown: days since 1970-01-01 and back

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

-- today in the house's time zone
local function today()
    if datetime and datetime.now then
        local ok, now = pcall(datetime.now)
        if ok and type(now) == "table" and now.year and now.month and now.day then
            return now.year, now.month, now.day
        end
    end
    return civil(math.floor(os.time() / 86400))
end

-- days to 24 December and what to say: "many", "one" (tomorrow), "eve", "xmas" (25-26 December)
local function countdown(y, m, d)
    if m == 12 and d == 24 then return 0, "eve" end
    if m == 12 and (d == 25 or d == 26) then return 0, "xmas" end
    local now, eve = daysOf(y, m, d), daysOf(y, 12, 24)
    if now > eve then eve = daysOf(y + 1, 12, 24) end
    local n = eve - now
    return n, n == 1 and "one" or "many"
end

--------------------------------------------------------------------------------
-- Drawing

-- The tiers of the tree, top to bottom: { yt, yb, wt, wb } (top and bottom, half widths)
local function tiers(n, top, bottom)
    local out = {}
    for i = 1, n do
        local t = i / n
        local yb = top + (bottom - top) * t
        local wb = 24 + 106 * t
        local yt, wt = top, 0
        if i > 1 then
            local prev = out[i - 1]
            yt = prev.yb - (yb - prev.yb) * 0.6
            wt = prev.wb * 0.42
        end
        out[i] = { yt = yt, yb = yb, wt = wt, wb = wb }
    end
    return out
end

-- a tier's outline: curved sides, a scalloped bottom edge
local function tierPath(cx, t)
    local d = "M" .. p(cx - t.wt, t.yt)
    if t.wt > 0 then d = d .. " L" .. p(cx + t.wt, t.yt) end
    d = d .. " Q" .. p(cx + (t.wt + t.wb) / 2 + 7, (t.yt + t.yb) / 2 + 6) .. " " .. p(cx + t.wb, t.yb)
    local k = math.max(3, math.floor(t.wb / 18))
    local step = 2 * t.wb / k
    for j = 1, k do
        local x1 = cx + t.wb - j * step
        d = d .. " Q" .. p(x1 + step / 2, t.yb + 7) .. " " .. p(x1, t.yb)
    end
    return d .. " Q" .. p(cx - (t.wt + t.wb) / 2 - 7, (t.yt + t.yb) / 2 + 6) .. " " .. p(cx - t.wt, t.yt) .. "Z"
end

-- the half width of a tier at y
local function widthAt(t, y)
    return t.wt + (t.wb - t.wt) * (y - t.yt) / (t.yb - t.yt)
end

local function star(r, inner)
    local pts = {}
    for i = 0, 9 do
        local a = math.rad(i * 36)
        local rr = i % 2 == 0 and r or inner
        pts[#pts + 1] = p(math.sin(a) * rr, -math.cos(a) * rr)
    end
    return "M" .. table.concat(pts, " L") .. "Z"
end

local function topper(s, kind, x, y)
    local g = s:group{ x = x, y = y }
    local glow = g:group{ behave = { type = "pulse", period = 2.6, scale = { 0.85, 1.15 }, when = Draw.bind("star_lit") },
        opacity = Draw.bind("star_lit", { map = { [true] = 1, ["else"] = 0 }, tween = 500 }) }
    if kind == "star" then
        glow:ellipse{ cy = -3, rx = 26, ry = 26, fill = { radial = { 0, -3, 26 }, stops = { { 0, "#ffe08a90" }, { 1, "#ffe08a00" } } } }
        g:path{ d = star(14, 6), fill = Draw.bind("star_lit", { map = { [true] = "#ffd54a", ["else"] = "#8c7b45" }, tween = 500 }),
            stroke = "#fff2b0", sw = 0.8 }
    else
        glow:ellipse{ cy = -14, rx = 24, ry = 24, fill = { radial = { 0, -14, 24 }, stops = { { 0, "#ffd0d880" }, { 1, "#ffd0d800" } } } }
        local fill = Draw.bind("star_lit", { map = { [true] = "#e8394f", ["else"] = "#7a2a35" }, tween = 500 })
        g:path{ d = "M-4 -8 C-2 -15 -1 -24 0 -36 C1 -24 2 -15 4 -8Z", fill = fill }
        g:ellipse{ cy = -4, rx = 6.5, ry = 6.5, fill = fill }
        g:ellipse{ cx = -2, cy = -6, rx = 2, ry = 2, fill = "#ffffff70" }
    end
end

local function present(s, x, y, w, h, color, ribbon)
    local g = s:group{ x = x, y = y }
    g:rect{ x = -w / 2, y = -h, w = w, h = h, r = 2, fill = color }
    g:rect{ x = -2.5, y = -h, w = 5, h = h, fill = ribbon }
    g:rect{ x = -w / 2, y = -h * 0.55 - 2, w = w, h = 4, fill = ribbon }
    g:path{ d = "M0 " .. round(-h) .. " C-9 " .. round(-h - 10) .. " -11 " .. round(-h - 1) .. " 0 " .. round(-h) ..
        " C11 " .. round(-h - 1) .. " 9 " .. round(-h - 10) .. " 0 " .. round(-h) .. "Z", fill = ribbon }
end

local function snowfall(s, size, speed, rate, max, alpha)
    s:group{ behave = { type = "emit", from = { 0, -6, W }, vel = { 0, speed }, drift = 9, life = round((H - 40) / speed),
            rate = rate, max = max } }
        :ellipse{ rx = size, ry = size, fill = "#ffffff" .. alpha }
end

-- a small pill on the snow; its touch area a little larger than the drawing
local function button(s, x, y, w, key, action, icon, label)
    local fg = Draw.bind(key, { map = { [true] = "#2b1d00", ["else"] = "$text" } })
    s:group{ x = x, y = y, press = 0.95, tap = { action = action, label = label, state = Draw.bind(key), area = { 0, -4, w, 34 } } }
        :rect{ w = w, h = 26, r = 13, fill = Draw.bind(key, { map = { [true] = "#f2c94c", ["else"] = "$surface" }, tween = 250 }),
            stroke = Draw.bind(key, { map = { [true] = "#d9a92a", ["else"] = "$border" } }), sw = 1 }
        :icon{ x = 14, y = 13, name = icon, size = 13, fill = fg }
        :text{ x = 25, y = 13.5, text = label, size = 11, weight = 600, align = "left", maxW = w - 31, fill = fg }
end

-- a placed widget whose user did not map the action has no button; this answers a stale page
local function unmapped(name)
    return function()
        return "Podpowiedź: akcja " .. name .. " nie jest podłączona: opts.actions = { " .. name .. " = function() ... end }"
    end
end

local function colorList(name, list, default)
    if list == nil then return default end
    if #list == 0 then error(name .. " is a list of colours: { '#d62839', '#f2b544' }", 0) end
    for i, c in ipairs(list) do
        if not isColor(c) then error(name .. "[" .. i .. "] is a colour like '#d62839', got " .. tostring(c), 0) end
    end
    return list
end

local function labelList(list)
    local out = {}
    for i = 1, 3 do
        local l = list and list[i]
        if l == nil then l = DEFAULT_LABELS[i] end
        if type(l) ~= "string" or l == "" or #l > MAX_LABEL then
            error("labels[" .. i .. "] is a text of 1-" .. MAX_LABEL .. " bytes, got " .. tostring(l), 0)
        end
        out[i] = l
    end
    if list and #list > 3 then error("labels has 3 texts at most: { 'Choinka', 'Lampki', 'Gwiazda' }", 0) end
    return out
end

local BUTTONS = {
    { key = "tree", action = "toggle_tree", icon = "power" },
    { key = "lights", action = "toggle_lights", icon = "bulb" },
    { key = "star", action = "toggle_star", icon = "sun" },
}

plugin:widget("tree", {
    options = {
        tree = { type = "value" },                  -- the real tree: on/off
        lights = { type = "value" },                -- its lights, when they switch apart
        star = { type = "value" },                  -- the topper, when it switches apart
        labels = { type = "list" },                 -- the buttons' texts
        buttons = { type = "bool", default = true },
        density = { type = "number", default = 2 }, -- 1-3
        light_color = { type = "string", default = "warm" },
        mode = { type = "string", default = "twinkle" },
        baubles = { type = "number", default = 8 }, -- 0 is none
        bauble_colors = { type = "list" },
        topper = { type = "string", default = "star" },
        garland = { type = "bool", default = true },
        presents = { type = "bool", default = true },
        snow = { type = "bool", default = true },
        countdown = { type = "bool", default = true },
        sky = { type = "color", default = "#1b2f57" },
        seed = { type = "number", default = 1 },    -- another layout of the baubles
    },

    draw = function(s, o, given)
        local density = o.density
        if density ~= 1 and density ~= 2 and density ~= 3 then error("density is 1, 2 or 3, got " .. tostring(density), 0) end
        local palette = PALETTES[o.light_color]
        if not palette then error("light_color is one of " .. keys(PALETTES) .. ", got " .. tostring(o.light_color), 0) end
        local mode = oneOf("mode", o.mode, MODES)
        local top = oneOf("topper", o.topper, TOPPERS)
        local nBaubles = o.baubles
        if nBaubles < 0 or nBaubles > MAX_BAUBLES or nBaubles % 1 ~= 0 then
            error("baubles is a whole number 0-" .. MAX_BAUBLES, 0)
        end
        local bColors = colorList("bauble_colors", o.bauble_colors, DEFAULT_BAUBLES)
        local labels = labelList(o.labels)
        local r = rng(o.seed)
        local function has(k) return o[k] ~= nil or (given ~= nil and given[k] == true) end
        local shown = {}
        if o.buttons then
            for i, b in ipairs(BUTTONS) do
                if has(b.key) then shown[#shown + 1] = { b = b, label = labels[i] } end
            end
        end

        s:size(W, H)
        local cx = W / 2
        local topY, botY, groundY = 46, 296, 316

        -- the night sky and a few stars
        s:rect{ w = W, h = H, fill = { linear = { 0, 0, 0, H }, stops = { { 0, shade(o.sky, -0.35) }, { 1, shade(o.sky, 0.2) } } } }
        for g = 0, 2 do
            local sky = s:group{ behave = { type = "pulse", period = 2.2 + g * 0.7, phase = g / 3, opacity = { 1, 0.3 } } }
            for _ = 1, 4 do
                local x, y = round(r(8, W - 8)), round(r(8, 160))
                sky:ellipse{ cx = x, cy = y, rx = 1.1, ry = 1.1, fill = "#ffffffc0" }
            end
        end
        if o.snow then snowfall(s, 1.2, 11, 2, 30, "90") end

        -- the tree
        local n = density + 2
        local ts = tiers(n, topY, botY)
        s:rect{ x = cx - 9, y = botY - 4, w = 18, h = groundY - botY + 8, r = 2, fill = "#5a3a22" }
        for i = n, 1, -1 do
            local t = ts[i]
            local d = tierPath(cx, t)
            local k = (i - 1) / math.max(1, n - 1)
            s:path{ d = d, fill = { linear = { cx - t.wb, 0, cx + t.wb, 0 },
                stops = { { 0, shade("#0f5a33", -0.25 * k) }, { 0.45, shade("#22994f", -0.2 * k) }, { 1, shade("#0b4227", -0.25 * k) } } } }
            if o.snow then s:path{ d = d, stroke = "#ffffff45", sw = 1.6 } end
        end

        -- garland: a chain of beads swagging across each tier
        if o.garland then
            local d = {}
            for _, t in ipairs(ts) do
                local y = t.yt + (t.yb - t.yt) * 0.34
                local w = widthAt(t, y) * 0.95
                d[#d + 1] = "M" .. p(cx - w, y) .. " Q" .. p(cx, y + 22) .. " " .. p(cx + w, y + 4)
            end
            s:path{ d = table.concat(d, " "), stroke = "#f4d77a", sw = 3, cap = "round", dash = { 0.1, 5.5 } }
        end

        -- baubles, placed apart by the seed
        local placed = {}
        for b = 1, nBaubles do
            for _ = 1, 16 do
                local i = math.floor(r(1, n + 0.999))
                local t = ts[i]
                local y = r(t.yt + (t.yb - t.yt) * (i == 1 and 0.6 or 0.4), t.yb - 4)
                local x = cx + r(-0.75, 0.75) * widthAt(t, y)
                local ok = true
                for _, q in ipairs(placed) do
                    if (q[1] - x) ^ 2 + (q[2] - y) ^ 2 < 17 ^ 2 then ok = false break end
                end
                if ok then
                    x, y = round(x), round(y)
                    placed[#placed + 1] = { x, y }
                    local c = bColors[(b - 1) % #bColors + 1]
                    s:ellipse{ cx = x, cy = y, rx = 7, ry = 7, fill = { radial = { x - 2, y - 2, 9 },
                        stops = { { 0, shade(c, 0.55) }, { 1, c } } } }
                    break
                end
            end
        end

        -- the lights: swagging across each tier
        local total = ({ 16, 26, 38 })[density]
        local sumW = 0
        for _, t in ipairs(ts) do sumW = sumW + t.wb end
        local bulbs = {}
        for _, t in ipairs(ts) do
            local y = t.yt + (t.yb - t.yt) * 0.66
            local w = widthAt(t, y) * 0.9
            local k = math.max(2, math.floor(total * t.wb / sumW + 0.5))
            for j = 1, k do
                local u = (j - 0.5) / k * 2 - 1
                bulbs[#bulbs + 1] = { round(cx + u * w), round(y + 8 * (1 - u * u)) }
            end
        end
        local groups = {}
        local nGroups = mode == "steady" and 1 or (mode == "chase" and 3 or 5)
        for g = 1, nGroups do
            local behave
            if mode == "twinkle" then
                behave = { type = "pulse", period = round(1.4 + g * 0.45), phase = round((g - 1) / nGroups * 10) / 10,
                    opacity = { 1, 0.25 }, when = Draw.bind("lit") }
            elseif mode == "chase" then
                behave = { type = "pulse", period = 1.2, phase = round((g - 1) / 3 * 100) / 100, opacity = { 1, 0.12 }, when = Draw.bind("lit") }
            end
            groups[g] = s:group{ behave = behave }
        end
        local glow = Draw.bind("lit", { map = { [true] = 1, ["else"] = 0 }, tween = 400 })
        for i, b in ipairs(bulbs) do
            local c = palette[(i - 1) % #palette + 1]
            local g = mode == "twinkle" and groups[math.floor(r(1, nGroups + 0.999))] or groups[(i - 1) % nGroups + 1]
            g:ellipse{ cx = b[1], cy = b[2], rx = 7.5, ry = 7.5, fill = { radial = { b[1], b[2], 7.5 }, stops = { { 0, c .. "aa" }, { 1, c .. "00" } } },
                opacity = glow }
            g:ellipse{ cx = b[1], cy = b[2], rx = 3.2, ry = 3.2, fill = Draw.bind("lit", { map = { [true] = c, ["else"] = unlit(c) }, tween = 400 }) }
        end

        if top ~= "none" then topper(s, top, cx, topY + 2) end

        -- the ground, presents and the snow in front
        s:path{ d = "M0 " .. groundY .. " C70 " .. (groundY - 10) .. " 170 " .. (groundY + 6) .. " " .. W .. " " .. (groundY - 6) ..
            " L" .. W .. " " .. H .. " L0 " .. H .. "Z", fill = { linear = { 0, groundY - 10, 0, H }, stops = { { 0, "#eef4fa" }, { 1, "#bfd0e2" } } } }
        if o.presents then
            present(s, cx - 46, groundY + 4, 32, 24, "#c62f3d", "#f2c94c")
            present(s, cx + 42, groundY + 6, 38, 28, "#2f6fd6", "#eef4fa")
            present(s, cx + 76, groundY + 8, 22, 16, "#f2b544", "#c62f3d")
        end
        if o.snow then snowfall(s, 2, 16, 2.5, 30, "e0") end

        if o.countdown then
            local cy = #shown > 0 and 340 or 362
            s:rect{ x = cx - 92, y = cy - 12, w = 184, h = 24, r = 12, fill = "#ffffffb8" }
            s:text{ x = cx, y = cy, text = Draw.bind("days", { format = "%d dni do Wigilii" }), size = 13, weight = 600,
                fill = "#1d2f45", maxW = 172, show = Draw.bind("phase", { map = { many = true, ["else"] = false } }) }
            s:text{ x = cx, y = cy, size = 13, weight = 600, fill = "#1d2f45", maxW = 172,
                text = Draw.bind("phase", { map = { one = "Jutro Wigilia!", eve = "Wigilia!", xmas = "Wesołych Świąt!" } }),
                show = Draw.bind("phase", { map = { many = false, ["else"] = true } }) }
        end

        -- the buttons in a row along the bottom
        if #shown > 0 then
            local bw = math.min(96, math.floor((W - 24 - 8 * (#shown - 1)) / #shown))
            local x = round((W - (#shown * bw + (#shown - 1) * 8)) / 2)
            local y = o.countdown and 362 or 356
            for _, b in ipairs(shown) do
                button(s, x, y, bw, b.b.key, b.b.action, b.b.icon, b.label)
                x = x + bw + 8
            end
        end
    end,

    values = function(o)
        local tree, lights, star = on3(o.tree), on3(o.lights), on3(o.star)
        local lit = tree ~= false and lights ~= false
        local v = { tree = tree, lights = lights, star = star, lit = lit }
        if star ~= nil then v.star_lit = star else v.star_lit = lit end
        if o.countdown then v.days, v.phase = countdown(today()) end
        return v
    end,

    -- the house is switched by the user's own functions in opts.actions; these only answer
    -- when none is mapped
    actions = {
        toggle_tree = unmapped("toggle_tree"),
        toggle_lights = unmapped("toggle_lights"),
        toggle_star = unmapped("toggle_star"),
    },

    strings = { en = {
        ["Choinka"] = "Tree",
        ["Lampki"] = "Lights",
        ["Gwiazda"] = "Star",
        ["%d dni do Wigilii"] = "%d days to Christmas Eve",
        ["Jutro Wigilia!"] = "Christmas Eve tomorrow!",
        ["Wigilia!"] = "Christmas Eve!",
        ["Wesołych Świąt!"] = "Merry Christmas!",
    } },
})

return plugin
