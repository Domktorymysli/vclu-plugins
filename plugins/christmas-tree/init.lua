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

    Every option may be left out: without tree, lights or star no button for it. The drawn lights
    follow lights, else tree, else are always on; the topper follows star, else the lights. A button switches through the user's own function in opts.actions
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
local MAX_BAUBLES = 24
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

-- Needle colours, from the shade near the trunk to the fresh tips
local NEEDLES = { "#0a2f1d", "#11452a", "#1a5d35", "#2a7442", "#468f55" }

-- the tree's half width at y: narrow at the top, widest over the trunk
local function envelope(y, top, bottom)
    local k = math.max(0, (y - top) / (bottom - top))
    return 5 + 125 * k ^ 0.92
end

-- A spruce from branches: each a curve with short needle strokes along it, in colour layers
-- (one path per layer, so thousands of needles stay a few nodes). Returns the layers, the
-- branch axes, snow on the tips and spots along the branches for lights and baubles.
local function spruce(r, cx, top, bottom, density, light)
    local layers = {}
    for i = 1, #NEEDLES do layers[i] = {} end
    local axes, frost, spots, outer = {}, {}, {}, {}
    local step = ({ 4.4, 3.6, 3 })[density]
    local levels = ({ 11, 15, 19 })[density]

    local function bezier(x0, y0, x1, y1, x2, y2, t)
        local u = 1 - t
        return u * u * x0 + 2 * u * t * x1 + t * t * x2, u * u * y0 + 2 * u * t * y1 + t * t * y2,
            2 * u * (x1 - x0) + 2 * t * (x2 - x1), 2 * u * (y1 - y0) + 2 * t * (y2 - y1)
    end

    local function branch(x0, y0, x1, y1, x2, y2, len, shade0, keep)
        axes[#axes + 1] = "M" .. p(x0, y0) .. "Q" .. p(x1, y1) .. " " .. p(x2, y2)
        local n = math.max(3, math.floor(math.sqrt((x2 - x0) ^ 2 + (y2 - y0) ^ 2) / step))
        for j = 1, n do
            local t = j / n
            local bx, by, tx, ty = bezier(x0, y0, x1, y1, x2, y2, t)
            local tl = math.sqrt(tx * tx + ty * ty)
            if tl == 0 then tl = 1 end
            tx, ty = tx / tl, ty / tl
            local layer = layers[math.min(#NEEDLES, shade0 + math.floor(t * 3.2))]
            -- a pair of needles as one V: from one tip to the twig and out to the other
            local v = {}
            for side = -1, 1, 2 do
                local a = math.rad(r(36, 64)) * side
                local nl = len * (1 - 0.4 * t) * r(0.75, 1.2)
                v[#v + 1] = (tx * math.cos(a) - ty * math.sin(a)) * nl
                v[#v + 1] = (tx * math.sin(a) + ty * math.cos(a) + 0.35) * nl
            end
            layer[#layer + 1] = "M" .. p(bx + v[1], by + v[2]) .. "l" .. p(-v[1], -v[2]) .. " " .. p(v[3], v[4])
            if t > 0.65 and r() < 0.12 then
                frost[#frost + 1] = "M" .. p(bx - tx * 1.5, by - 1.4) .. "l" .. p(tx * 3, ty * 3)
            end
            if keep and t > 0.4 and j % 2 == 0 then spots[#spots + 1] = { round(bx), round(by) } end
        end
    end

    -- the leader at the top
    branch(cx, top + 30, cx + r(-1, 1), top + 14, cx, top - 2, 4, 3, false)
    for k = 1, levels do
        local y = top + 8 + (bottom - top - 8) * (k / levels) ^ 1.05
        local w = envelope(y, top, bottom)
        local rel = (y - top) / (bottom - top)
        local len = 4.5 + 4 * rel
        for side = -1, 1, 2 do
            -- the lowest levels reach a little less far: the outline tapers into the skirt
            local low = math.max(0, (k / levels - 0.62) / 0.38)
            local L = w * r(0.82, 1.06) * (1 - 0.16 * low)
            local x0, y0 = cx + side * 1.5, y
            local x1, y1 = cx + side * L * 0.5, y + r(-5, 1)
            local x2, y2 = cx + side * L, y + 3 + L * r(0.1, 0.22)
            branch(x0, y0, x1, y1, x2, y2, len, 1, true)
            if k > levels * 0.62 then outer[#outer + 1] = { x0, y0, x1, y1, x2, y2, len, L } end
            -- side twigs off the branch, one up and out, one down
            for _, at in ipairs({ 0.38, 0.62, 0.82 }) do
                if L > 18 then
                    local bx, by, tx, ty = bezier(x0, y0, x1, y1, x2, y2, at)
                    local tl = math.sqrt(tx * tx + ty * ty)
                    tx, ty = tx / tl, ty / tl
                    -- low down the twigs follow the branch's droop, all the same way
                    local a = low > 0 and math.rad(r(12, 22)) * (tx >= 0 and 1 or -1)
                        or math.rad(r(22, 40)) * (r() < 0.5 and -1 or 1)
                    local dx, dy = tx * math.cos(a) - ty * math.sin(a), tx * math.sin(a) + ty * math.cos(a)
                    local tw = L * (low > 0 and 0.24 or 0.3) * (1 - at * 0.45)
                    branch(bx, by, bx + dx * tw * 0.5, by + dy * tw * 0.5, bx + dx * tw, by + dy * tw + tw * 0.15,
                        len * 0.85, 2, false)
                end
            end
        end
        -- sprays in front, lighter: the tree is round, not flat
        for _ = 1, ({ 3, 4, 5 })[density] do
            if w > 14 then
                local xs = cx + r(-0.65, 0.65) * w
                local side = xs >= cx and 1 or -1
                local L = w * r(0.25, 0.42)
                local ys = y + r(-4, 8)
                -- never past the outline
                L = math.min(L, w * 0.85 - math.abs(xs - cx))
                if L > 6 then branch(xs, ys, xs + side * L * 0.5, ys - r(0, 3), xs + side * L, ys + L * r(0.15, 0.3), len * 0.9, 3, true) end
            end
        end
    end
    -- a few short sprays in the middle third catching light, in the two lightest greens; their own
    -- generator, so the rest of the tree stays as it was
    r = light
    for k = 2, levels do
        local y = top + 8 + (bottom - top - 8) * (k / levels) ^ 1.05
        local w = envelope(y, top, bottom)
        for _ = 1, ({ 3, 3, 4 })[density] do
            local xs = cx + r(-0.33, 0.33) * w
            local side = r() < 0.5 and -1 or 1
            local L = w * r(0.14, 0.24) + 4
            local ys = y + r(-2, 8)
            branch(xs, ys, xs + side * L * 0.5, ys - r(0, 2), xs + side * L, ys + L * r(0.15, 0.3),
                3.5 + 3 * (y - top) / (bottom - top), 4, false)
        end
    end
    -- the long lower branches: more twigs along their outer part, so their ends are as full as
    -- the shorter ones above (same generator as the middle, after it)
    for _, b in ipairs(outer) do
        local x0, y0, x1, y1, x2, y2, len, L = b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8]
        local n = math.floor(L * 0.5 / 7)
        for j = 0, n do
            local at = 0.45 + 0.43 * j / math.max(1, n)
            local bx, by, tx, ty = bezier(x0, y0, x1, y1, x2, y2, at)
            local tl = math.sqrt(tx * tx + ty * ty)
            tx, ty = tx / tl, ty / tl
            -- parallel to the droop, shorter towards the tip
            local a = math.rad(r(10, 22)) * (tx >= 0 and 1 or -1)
            local dx, dy = tx * math.cos(a) - ty * math.sin(a), tx * math.sin(a) + ty * math.cos(a)
            local tw = L * r(0.08, 0.12) * (1.1 - at * 0.6) + 3
            branch(bx, by, bx + dx * tw * 0.5, by + dy * tw * 0.5, bx + dx * tw, by + dy * tw + tw * 0.2, len * 0.8, 2, false)
        end
    end
    for i, l in ipairs(layers) do layers[i] = table.concat(l) end
    return layers, table.concat(axes), table.concat(frost), spots
end

-- a silhouette behind the branches: darkness between them, not sky
local function shadow(r, cx, top, bottom)
    local left, right = {}, {}
    for k = 0, 16 do
        local y = top + 6 + (bottom - top - 2) * k / 16
        local w = envelope(y, top, bottom) * 0.78
        left[#left + 1] = p(cx - w * r(0.85, 1), y + r(0, 6))
        right[#right + 1] = p(cx + w * r(0.85, 1), y + r(0, 6))
    end
    local d = "M" .. p(cx, top + 4)
    for _, q in ipairs(right) do d = d .. "L" .. q end
    for i = #left, 1, -1 do d = d .. "L" .. left[i] end
    return d .. "Z"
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

local function bow(g, h, ribbon, size)
    local k = size or 1
    g:path{ d = "M0 " .. round(-h) .. " C" .. round(-9 * k) .. " " .. round(-h - 10 * k) .. " " .. round(-11 * k) .. " " .. round(-h - k)
        .. " 0 " .. round(-h) .. " C" .. round(11 * k) .. " " .. round(-h - k) .. " " .. round(9 * k) .. " " .. round(-h - 10 * k)
        .. " 0 " .. round(-h) .. "Z", fill = ribbon }
end

-- a present standing on x, y (its bottom): a box, or a round one (kind "round")
local function present(s, x, y, w, h, color, ribbon, kind)
    local g = s:group{ x = x, y = y }
    if kind == "round" then
        local ry = round(w * 0.17)
        g:ellipse{ cy = 0, rx = w / 2, ry = ry, fill = shade(color, -0.25) }
        g:rect{ x = -w / 2, y = -h, w = w, h = h, fill = { linear = { -w / 2, 0, w / 2, 0 },
            stops = { { 0, shade(color, -0.2) }, { 0.45, shade(color, 0.12) }, { 1, shade(color, -0.3) } } } }
        g:rect{ x = -w / 2, y = -h * 0.5 - 2, w = w, h = 4, fill = ribbon }
        g:ellipse{ cy = -h, rx = w / 2, ry = ry, fill = shade(color, 0.2) }
        bow(g, h, ribbon, 0.8)
        return
    end
    g:rect{ x = -w / 2, y = -h, w = w, h = h, r = 2, fill = color }
    g:rect{ x = -w / 2, y = -h, w = w * 0.18, h = h, r = 2, fill = shade(color, 0.12) }
    g:rect{ x = -2.5, y = -h, w = 5, h = h, fill = ribbon }
    g:rect{ x = -w / 2, y = -h * 0.55 - 2, w = w, h = 4, fill = ribbon }
    bow(g, h, ribbon, math.min(1, w / 26))
end

local GIFT_COLORS = { "#8e2a33", "#2a4470", "#b0873e", "#3d6b4f", "#6b3f6e", "#c9c2b2", "#7d2530", "#2f5a6b" }
local GIFT_RIBBONS = { "#c9a54a", "#d5dae2", "#e0b84f", "#e2475a", "#f2d16b", "#7d2530", "#4f8fd9" }
-- where presents go, in the order they are added: { x from the trunk, row (1 back, 2 front, 3 on top) }
local GIFT_SLOTS = { { -38, 1 }, { 40, 1 }, { -58, 2 }, { 18, 2 }, { 74, 1 }, { -38, 3 }, { 58, 2 }, { -74, 1 }, { -16, 2 }, { 74, 3 } }

-- the presents option: true is the default pile, false none, or a count 0-10
local function giftCount(v)
    if v == nil or v == true then return 7 end
    if v == false then return 0 end
    if type(v) ~= "number" or v < 0 or v > 10 or v % 1 ~= 0 then
        error("presents is true, false or a whole number 0-10, got " .. tostring(v), 0)
    end
    return v
end

-- a seeded pile: back row, stacked ones, then the front row
local function presents(s, n, cx, ground, r)
    local placed = {}
    for i = 1, n do
        local slot = GIFT_SLOTS[i]
        local kind = r()
        local w, h
        if slot[2] == 3 then w, h = r(16, 20), r(11, 14)
        elseif kind < 0.3 then w, h = r(22, 28), r(28, 34)       -- tall
        elseif kind < 0.6 then w, h = r(32, 40), r(13, 17)       -- flat
        else w, h = r(26, 32), r(20, 26) end
        placed[i] = { x = cx + slot[1] + r(-3, 3), row = slot[2], w = round(w), h = round(h),
            color = GIFT_COLORS[math.floor(r(1, #GIFT_COLORS + 0.999))],
            ribbon = GIFT_RIBBONS[math.floor(r(1, #GIFT_RIBBONS + 0.999))] }
    end
    -- one round present in a pile of five or more
    if n >= 5 then placed[4].kind, placed[4].w, placed[4].h = "round", 24, 26 end
    local base = {}
    for _, row in ipairs({ 1, 3, 2 }) do
        for i, g in ipairs(placed) do
            if g.row == row then
                local y = row == 2 and ground + 8 or ground + 1
                if row == 3 then
                    -- on the back present under it
                    for _, q in ipairs(placed) do
                        if q.row == 1 and math.abs(q.x - g.x) < 10 then y = base[q] - q.h + 1 end
                    end
                end
                base[g] = y
                present(s, round(g.x), round(y), g.w, g.h, g.color, g.ribbon, g.kind)
            end
        end
    end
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
        baubles = { type = "number", default = 16 }, -- 0 is none
        bauble_colors = { type = "list" },
        topper = { type = "string", default = "star" },
        garland = { type = "bool", default = true },
        presents = { type = "value" },               -- true (the default pile), false, or 0-10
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
        s:rect{ x = cx - 7, y = botY - 30, w = 14, h = groundY - botY + 34, r = 2,
            fill = { linear = { cx - 7, 0, cx + 7, 0 }, stops = { { 0, "#3a2416" }, { 0.5, "#5c3b24" }, { 1, "#2e1c10" } } } }
        s:path{ d = shadow(r, cx, topY, botY), fill = "#082419" }
        local layers, axes, frost, spots = spruce(r, cx, topY, botY, density, rng(o.seed + 7919))
        s:path{ d = axes, stroke = "#0e3522", sw = 0.9, cap = "round" }
        for i, d in ipairs(layers) do
            if d ~= "" then s:path{ d = d, stroke = NEEDLES[i], sw = i == 1 and 1.3 or 1.1, cap = "round" } end
        end
        if o.snow and frost ~= "" then s:path{ d = frost, stroke = "#eef5fb99", sw = 1.4, cap = "round" } end

        -- garland: a chain of beads swagging around the tree
        if o.garland then
            local d, m = {}, ({ 4, 5, 6 })[density]
            for j = 1, m do
                local y = topY + (botY - topY) * (j - 0.35) / (m + 0.1)
                local w0, w1 = envelope(y, topY, botY) * 0.8, envelope(y + 16, topY, botY) * 0.8
                d[#d + 1] = "M" .. p(cx - w0, y) .. " Q" .. p(cx, y + 26) .. " " .. p(cx + w1, y + 16)
            end
            s:path{ d = table.concat(d, " "), stroke = "#f4d77a", sw = 2.6, cap = "round", dash = { 0.1, 5 } }
        end

        -- spots along the branches, shuffled by the seed: lights first, baubles between them
        for i = #spots, 2, -1 do
            local j = math.floor(r(1, i + 0.999))
            spots[i], spots[j] = spots[j], spots[i]
        end
        local function free(list, x, y, d)
            for _, q in ipairs(list) do
                if (q[1] - x) ^ 2 + (q[2] - y) ^ 2 < d * d then return false end
            end
            return true
        end
        local total = ({ 28, 42, 60 })[density]
        local apart = ({ 11, 10, 9 })[density]
        local bulbs, balls = {}, {}
        for _, q in ipairs(spots) do
            if #bulbs < total and q[2] > topY + 14 and free(bulbs, q[1], q[2], apart) then bulbs[#bulbs + 1] = q end
        end
        -- one bauble per band of height, the bands narrower lower down where the tree is wider
        local function ok(q, y, d)
            return y > topY + 30 and math.abs(q[1] - cx) < envelope(y, topY, botY) * 0.8 and free(balls, q[1], y, d) and free(bulbs, q[1], y, 8)
        end
        for b = 1, nBaubles do
            local y0 = topY + 30 + (botY - topY - 34) * math.sqrt((b - 1) / nBaubles)
            local y1 = topY + 30 + (botY - topY - 34) * math.sqrt(b / nBaubles)
            local pick
            for _, q in ipairs(spots) do
                local y = q[2] + 4
                if y >= y0 and y < y1 and ok(q, y, 14) then pick = { q[1], y } break end
            end
            if not pick then
                for _, q in ipairs(spots) do
                    if ok(q, q[2] + 4, 12) then pick = { q[1], q[2] + 4 } break end
                end
            end
            if pick then balls[#balls + 1] = pick end
        end
        for b, q in ipairs(balls) do
            local c = bColors[(b - 1) % #bColors + 1]
            -- mixed sizes, every third a small one
            local rb = round((b % 3 == 0 and 4 or 5.2) * r(0.9, 1.15))
            s:ellipse{ cx = q[1], cy = q[2], rx = rb, ry = rb, fill = { radial = { q[1] - rb * 0.3, q[2] - rb * 0.3, round(rb * 1.25) },
                stops = { { 0, shade(c, 0.45) }, { 0.7, c }, { 1, shade(c, -0.35) } } } }
            s:ellipse{ cx = q[1] - rb * 0.35, cy = q[2] - rb * 0.37, rx = round(rb * 0.29), ry = round(rb * 0.21), fill = "#ffffffd0" }
        end
        table.sort(bulbs, function(a, b) return a[2] < b[2] or (a[2] == b[2] and a[1] < b[1]) end)

        local groups = {}
        local nGroups = mode == "steady" and 1 or (mode == "chase" and 3 or 7)
        for g = 1, nGroups do
            local behave
            if mode == "twinkle" then
                -- each group its own rhythm, 0.9 to 2.4 s, down to a tenth of its light
                behave = { type = "pulse", period = round(0.9 + (g * 3 % 7) * 0.25), phase = round((g - 1) / nGroups * 100) / 100,
                    opacity = { 1, 0.1 }, when = Draw.bind("lit") }
            elseif mode == "chase" then
                behave = { type = "pulse", period = 1.2, phase = round((g - 1) / 3 * 100) / 100, opacity = { 1, 0.05 }, when = Draw.bind("lit") }
            end
            groups[g] = s:group{ behave = behave }
        end
        local glow = Draw.bind("lit", { map = { [true] = 1, ["else"] = 0 }, tween = 400 })
        for i, b in ipairs(bulbs) do
            local c = palette[(i - 1) % #palette + 1]
            local g = mode == "twinkle" and groups[math.floor(r(1, nGroups + 0.999))] or groups[(i - 1) % nGroups + 1]
            -- blinking bulbs get a larger glow and a white-hot core, so the blink reads on a phone
            local blink = mode ~= "steady"
            local hr = blink and 10 or 7
            g:ellipse{ cx = b[1], cy = b[2], rx = hr, ry = hr, fill = { radial = { b[1], b[2], hr },
                stops = { { 0, c .. (blink and "dd" or "aa") }, { 0.35, c .. (blink and "77" or "66") }, { 1, c .. "00" } } }, opacity = glow }
            g:ellipse{ cx = b[1], cy = b[2], rx = 2.8, ry = 2.8, fill = Draw.bind("lit", { map = { [true] = c, ["else"] = unlit(c) }, tween = 400 }) }
            if blink then g:ellipse{ cx = b[1], cy = b[2], rx = 1.2, ry = 1.2, fill = "#ffffffd0", opacity = glow } end
        end

        if top ~= "none" then topper(s, top, cx, topY + 2) end

        -- the ground, presents and the snow in front
        s:path{ d = "M0 " .. groundY .. " C70 " .. (groundY - 10) .. " 170 " .. (groundY + 6) .. " " .. W .. " " .. (groundY - 6) ..
            " L" .. W .. " " .. H .. " L0 " .. H .. "Z", fill = { linear = { 0, groundY - 10, 0, H }, stops = { { 0, "#eef4fa" }, { 1, "#bfd0e2" } } } }
        local nGifts = giftCount(o.presents)
        if nGifts > 0 then presents(s, nGifts, cx, groundY, rng(o.seed + 31)) end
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
        -- the drawn lights follow the lights when they report, else the tree; knowing neither, they glow
        local lit
        if lights ~= nil then lit = lights else lit = tree ~= false end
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
