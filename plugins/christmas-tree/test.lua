--- Tests for the christmas-tree plugin.
--
-- Run from the repository root:
--   lua plugins/christmas-tree/test.lua

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

local env = harness.install()
dofile(here .. "/init.lua")
local spec = env.widgets.tree

check("no setmetatable", io.open(here .. "/init.lua"):read("a"):find("setmetatable%s*%(") == nil)
check("defines the tree widget", spec ~= nil)

-- every node of a drawing, groups included, with the behaviours, taps and bound variables;
-- drawn counts a group's children once per particle, as vclu's limit does
local function walk(nodes, out, times)
    out = out or { count = 0, drawn = 0, behave = {}, taps = {}, labels = {}, binds = {}, kinds = {} }
    times = times or 1
    for _, n in ipairs(nodes) do
        out.count = out.count + 1
        out.drawn = out.drawn + times
        out.kinds[n.kind] = (out.kinds[n.kind] or 0) + 1
        local a = n.a or {}
        if a.behave then out.behave[a.behave.type] = (out.behave[a.behave.type] or 0) + 1 end
        if a.tap then
            out.taps[#out.taps + 1] = a.tap.action
            out.labels[#out.labels + 1] = a.tap.label
        end
        for _, v in pairs(a) do
            if type(v) == "table" and v.bind then out.binds[v.bind] = true end
        end
        if a.behave then
            for _, v in pairs(a.behave) do
                if type(v) == "table" and v.bind then out.binds[v.bind] = true end
            end
        end
        if n.children then
            local k = a.behave and a.behave.type == "emit" and (a.behave.max or 40) or 1
            walk(n.children, out, times * k)
        end
    end
    return out
end

local function draw(o, unread)
    local nodes, err = env.drawWidget("tree", o, unread)
    return nodes and walk(nodes) or nil, err
end

--------------------------------------------------------------------------------
-- A tree without options: lights, star, garland, baubles, presents, snow, countdown

local bare, err = draw({})
check("draws with no options", bare ~= nil, err)
check("300x400, portrait", env.drawn.size and env.drawn.size[1] == 300 and env.drawn.size[2] == 400)
check("no buttons without tree, lights or star", #bare.taps == 0)
check("lights and the countdown bound", bare.binds.lit and bare.binds.star_lit and bare.binds.days and bare.binds.phase)
check("nothing of the house bound", not bare.binds.tree and not bare.binds.lights and not bare.binds.star)
check("two snowfalls", bare.behave.emit == 2)
check("twinkle by default: seven pulsing groups, the sky's three and the star's glow", bare.behave.pulse == 7 + 3 + 1)
print(string.format("       nodes %d, drawn per frame %d (defaults)", bare.count, bare.drawn))
check("well under vclu's 2000 nodes", bare.count < 400, bare.count)
check("well under vclu's 5000 drawn", bare.drawn < 1000, bare.drawn)

-- needles: thousands of strokes in a few paths, the scene's JSON far under vclu's 1 MiB
local function pathBytes(o)
    local n, bytes = 0, 0
    local function go(list)
        for _, x in ipairs(list) do
            if x.kind == "path" then n = n + 1; bytes = bytes + #x.a.d end
            if x.children then go(x.children) end
        end
    end
    go(env.drawWidget("tree", o))
    return n, bytes
end
local p1, b1 = pathBytes({ density = 1 })
local p3, b3 = pathBytes({ density = 3 })
print(string.format("       paths %d / %d, path data %d / %d bytes (density 1 / 3)", p1, p3, b1, b3))
local function emptyPaths(list)
    for _, x in ipairs(list) do
        if x.kind == "path" and (type(x.a.d) ~= "string" or not x.a.d:match("^M")) then return true end
        if x.children and emptyPaths(x.children) then return true end
    end
    return false
end
local anyEmpty = false
for _, o in ipairs({ { density = 1 }, { density = 2 }, { density = 3, snow = false }, { seed = 7 } }) do
    if emptyPaths(env.drawWidget("tree", o)) then anyEmpty = true end
end
check("every path has data starting with M", not anyEmpty)
check("needles in a handful of paths", p3 < 20)
check("density 3 is fuller than 1", b3 > b1 * 1.5)
check("path data under 200 KB", b3 < 200 * 1024)

-- the fullest tree stays within the limits too
local full = draw({ density = 3, baubles = 24, tree = 1, lights = 1, star = 1 })
print(string.format("       nodes %d, drawn per frame %d (density 3, 24 baubles, 3 buttons)", full.count, full.drawn))
check("density 3, 24 baubles, 3 buttons: under the limits", full.count < 500 and full.drawn < 1000, full.count .. "/" .. full.drawn)

--------------------------------------------------------------------------------
-- Buttons

local b = draw({ tree = 1, lights = 0, star = true })
check("three buttons in order", #b.taps == 3 and b.taps[1] == "toggle_tree" and b.taps[2] == "toggle_lights" and b.taps[3] == "toggle_star")
check("default labels", b.labels[1] == "Choinka" and b.labels[2] == "Lampki" and b.labels[3] == "Gwiazda")
check("buttons bound to their objects", b.binds.tree and b.binds.lights and b.binds.star)
b = draw({}, { "tree" })
check("an object not read yet still has its button", #b.taps == 1 and b.taps[1] == "toggle_tree")
b = draw({ lights = 1, labels = { "Drzewko", "Światełka" } })
check("only lights: one button with its own label", #b.taps == 1 and b.labels[1] == "Światełka")
check("buttons = false draws none", #draw({ tree = 1, buttons = false }).taps == 0)
-- the buttons: small pills in a row along the bottom, within the scene
local function buttonsOf(o)
    local out = {}
    for _, n in ipairs(env.drawWidget("tree", o)) do
        if n.kind == "group" and n.a.tap then out[#out + 1] = n end
    end
    return out
end
local row = buttonsOf({ tree = 1, lights = 1, star = 1 })
local same, inside = true, true
for _, n in ipairs(row) do
    local w = n.children[1].a.w
    if n.a.y ~= row[1].a.y then same = false end
    if n.a.x < 0 or n.a.x + w > 300 or n.a.y + 26 > 400 or n.children[1].a.h > 30 then inside = false end
end
check("three buttons in one row", #row == 3 and same and row[1].a.x < row[2].a.x and row[2].a.x < row[3].a.x)
check("small, at the bottom, inside the scene", inside and row[1].a.y > 330)
check("one button sits in the middle", math.abs(buttonsOf({ tree = 1 })[1].a.x + 48 - 150) <= 1)

-- unlit bulbs: their colour dimmed, never black or one dark grey
local function unlitOf(o)
    local out = {}
    local function go(list)
        for _, x in ipairs(list) do
            if x.kind == "ellipse" and type(x.a.fill) == "table" and x.a.fill.bind == "lit" then out[#out + 1] = x.a.fill.opts.map["else"] end
            if x.children then go(x.children) end
        end
    end
    go(env.drawWidget("tree", o))
    return out
end
local dim, distinct, light = unlitOf({ light_color = "multi" }), {}, true
for _, c in ipairs(dim) do
    distinct[c] = true
    local r, g, bl = tonumber(c:sub(2, 3), 16), tonumber(c:sub(4, 5), 16), tonumber(c:sub(6, 7), 16)
    if r + g + bl < 3 * 0x50 then light = false end
end
local nd = 0
for _ in pairs(distinct) do nd = nd + 1 end
check("unlit multicolour bulbs keep five dim colours", nd == 5 and light)
check("no wire under the bulbs", (function()
    for _, x in ipairs(env.drawWidget("tree", {})) do
        if x.kind == "path" and x.a.stroke == "#0a2416" then return false end
    end
    return true
end)())

--------------------------------------------------------------------------------
-- Options

local function countLights(o)
    local nodes = env.drawWidget("tree", o)
    local n = 0
    local function go(list)
        for _, x in ipairs(list) do
            if x.kind == "ellipse" and type(x.a.fill) == "table" and x.a.fill.bind == "lit" then n = n + 1 end
            if x.children then go(x.children) end
        end
    end
    go(nodes)
    return n
end
local l1, l2, l3 = countLights({ density = 1 }), countLights({ density = 2 }), countLights({ density = 3 })
print(string.format("       lights %d / %d / %d (density 1 / 2 / 3)", l1, l2, l3))
check("density gives more lights: about 28, 42, 60", l1 >= 25 and l2 >= 38 and l3 >= 54 and l1 < l2 and l2 < l3)
check("steady: no pulsing lights", draw({ mode = "steady" }).behave.pulse == 3 + 1)
check("chase: three groups in turn", draw({ mode = "chase" }).behave.pulse == 3 + 3 + 1)
check("no topper: no glow", draw({ topper = "none" }).behave.pulse == 7 + 3)
check("tip draws", draw({ topper = "tip" }) ~= nil)
check("no snow: no snowfall", draw({ snow = false }).behave.emit == nil)
check("no countdown: days not bound", not draw({ countdown = false }).binds.days)
local plain = draw({ garland = false, presents = false, baubles = 0, snow = false, countdown = false, topper = "none" })
check("everything off draws less", plain.count < bare.count - 30)

local multi = env.drawWidget("tree", { light_color = "multi" })
local seen = {}
local function colours(list)
    for _, x in ipairs(list) do
        if x.kind == "ellipse" and type(x.a.fill) == "table" and x.a.fill.bind == "lit" then seen[x.a.fill.opts.map["true"] or x.a.fill.opts.map[true]] = true end
        if x.children then colours(x.children) end
    end
end
colours(multi)
local nColours = 0
for _ in pairs(seen) do nColours = nColours + 1 end
check("multicolour lights have five colours", nColours == 5)

for what, o in pairs({
    ["density 4"] = { density = 4 },
    ["density 1.5"] = { density = 1.5 },
    ["light colour green"] = { light_color = "green" },
    ["mode blink"] = { mode = "blink" },
    ["topper angel"] = { topper = "angel" },
    ["25 baubles"] = { baubles = 25 },
    ["-1 baubles"] = { baubles = -1 },
    ["bauble colour a name"] = { bauble_colors = { "red" } },
    ["bauble colours empty"] = { bauble_colors = {} },
    ["four labels"] = { labels = { "a", "b", "c", "d" } },
    ["an empty label"] = { labels = { "" } },
    ["a label too long"] = { labels = { string.rep("x", 25) } },
}) do
    local n, e = env.drawWidget("tree", o)
    check("refused: " .. what, n == nil and type(e) == "string")
end
check("tokens are bauble colours", env.drawWidget("tree", { bauble_colors = { "$accent", "#fa08" } }) ~= nil)
check("sky takes a token", env.drawWidget("tree", { sky = "$surface2" }) ~= nil)

-- the same seed, the same baubles; another, others
local function baublesOf(seed)
    local out = {}
    for _, x in ipairs(env.drawWidget("tree", { seed = seed })) do
        if x.kind == "ellipse" and x.a.rx >= 3.5 and x.a.rx <= 6.5 and type(x.a.fill) == "table" and x.a.fill.radial then out[#out + 1] = x.a.cx .. ":" .. x.a.cy end
    end
    return table.concat(out, ",")
end
check("16 baubles by default", select(2, baublesOf(1):gsub(":", "")) == 16)
-- spread from top to bottom: some in each third of the tree
local thirds = { 0, 0, 0 }
for y in baublesOf(1):gmatch(":([%d%.]+)") do
    local i = math.min(3, math.floor((tonumber(y) - 46) / ((296 - 46) / 3)) + 1)
    thirds[i] = thirds[i] + 1
end
check("baubles in every third, most low down", thirds[1] >= 1 and thirds[2] >= 2 and thirds[3] >= thirds[1])
check("the same seed draws the same", baublesOf(3) == baublesOf(3))
check("another seed draws another", baublesOf(3) ~= baublesOf(4))

-- presents: a pile of 7 by default, true/false or a count
local function giftsOf(o)
    local n, low = 0, 0
    for _, x in ipairs(env.drawWidget("tree", o)) do
        if x.kind == "group" and not x.a.tap and type(x.a.y) == "number" and x.a.y >= 260 then
            n = n + 1
            if x.a.y > low then low = x.a.y end
        end
    end
    return n, low
end
check("7 presents by default", giftsOf({}) == 7)
check("presents = true is the default pile", giftsOf({ presents = true }) == 7)
check("presents = false, none", giftsOf({ presents = false }) == 0)
check("presents = 10", giftsOf({ presents = 10 }) == 10)
check("presents = 3", giftsOf({ presents = 3 }) == 3)
check("presents stand above the countdown", select(2, giftsOf({ presents = 10 })) <= 326)
for _, bad in ipairs({ 11, -1, 2.5, "dużo" }) do
    check("refused: presents = " .. tostring(bad), env.drawWidget("tree", { presents = bad }) == nil)
end

--------------------------------------------------------------------------------
-- Values: the drawn lights follow the house

local v = spec.values({ countdown = false })
check("nothing mapped: always lit", v.lit == true and v.star_lit == true and v.days == nil)
v = spec.values({ tree = 0, countdown = false })
check("the tree off: lights and star dark", v.lit == false and v.star_lit == false and v.tree == false)
v = spec.values({ tree = 1, lights = "on", countdown = false })
check("tree and lights on: lit", v.lit == true and v.tree == true and v.lights == true)
v = spec.values({ tree = 1, lights = 0, countdown = false })
check("lights off: dark", v.lit == false)
v = spec.values({ tree = 0, lights = 1, countdown = false })
check("lights on, the tree's socket off: the lights glow", v.lit == true and v.star_lit == true)
v = spec.values({ lights = 0, countdown = false })
check("only lights, off: dark", v.lit == false)
v = spec.values({ tree = 0, star = 1, countdown = false })
check("a star of its own follows its object", v.lit == false and v.star_lit == true)
v = spec.values({ tree = nil, countdown = false })
check("no reading yet: lit, the button off", v.lit == true and v.tree == nil)

-- the countdown, on given days
local function on(y, m, d)
    _G.datetime = { now = function() return { year = y, month = m, day = d, timestamp = 0, tzOffset = 0 } end }
    local r = spec.values({ countdown = true })
    _G.datetime = nil
    return r.days, r.phase
end
local days, phase = on(2026, 12, 19)
check("19.12: 5 days", days == 5 and phase == "many")
days, phase = on(2026, 12, 23)
check("23.12: tomorrow", days == 1 and phase == "one")
check("24.12: Christmas Eve", select(2, on(2026, 12, 24)) == "eve")
check("25.12 and 26.12: Christmas", select(2, on(2026, 12, 25)) == "xmas" and select(2, on(2026, 12, 26)) == "xmas")
days = on(2026, 12, 27)
check("27.12: a year to go", days == 362)
days = on(2028, 1, 1)
check("over a leap year", days == 358)
check("without datetime: from os.time", type(spec.values({ countdown = true }).days) == "number")

--------------------------------------------------------------------------------
-- Actions and strings

local msg = spec.actions.toggle_tree({}, nil)
check("an unmapped action says how to map it", type(msg) == "string" and msg:find("^Podpowiedź") ~= nil and msg:find("opts.actions") ~= nil)
check("every action answers", type(spec.actions.toggle_lights()) == "string" and type(spec.actions.toggle_star()) == "string")
local en = spec.strings.en
check("English for the labels and the countdown", en["Choinka"] and en["%d dni do Wigilii"] and en["Wesołych Świąt!"])

os.exit(harness.report())
