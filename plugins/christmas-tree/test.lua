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
check("400x280", env.drawn.size and env.drawn.size[1] == 400 and env.drawn.size[2] == 280)
check("no buttons without tree, lights or star", #bare.taps == 0)
check("lights and the countdown bound", bare.binds.lit and bare.binds.star_lit and bare.binds.days and bare.binds.phase)
check("nothing of the house bound", not bare.binds.tree and not bare.binds.lights and not bare.binds.star)
check("two snowfalls", bare.behave.emit == 2)
check("twinkle by default: five pulsing groups, the sky's three and the star's glow", bare.behave.pulse == 5 + 3 + 1)
check("well under vclu's 2000 nodes", bare.count < 400, bare.count)
check("well under vclu's 5000 drawn", bare.drawn < 1000, bare.drawn)

-- the fullest tree stays within the limits too
local full = draw({ density = 3, baubles = 16, tree = 1, lights = 1, star = 1 })
check("density 3, 16 baubles, 3 buttons: under the limits", full.count < 500 and full.drawn < 1000, full.count .. "/" .. full.drawn)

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
local function treeX(o)
    local nodes = env.drawWidget("tree", o)
    for _, n in ipairs(nodes) do
        if n.kind == "rect" and n.a.fill == "#5a3a22" then return n.a.x + 9 end
    end
end
check("the tree moves left for the buttons", treeX({ tree = 1 }) == 140 and treeX({}) == 200 and treeX({ tree = 1, buttons = false }) == 200)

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
check("density gives more lights", countLights({ density = 1 }) < countLights({ density = 2 }) and countLights({ density = 2 }) < countLights({ density = 3 }))
check("steady: no pulsing lights", draw({ mode = "steady" }).behave.pulse == 3 + 1)
check("chase: three groups in turn", draw({ mode = "chase" }).behave.pulse == 3 + 3 + 1)
check("no topper: no glow", draw({ topper = "none" }).behave.pulse == 5 + 3)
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
    ["17 baubles"] = { baubles = 17 },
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
        if x.kind == "ellipse" and x.a.rx == 6 and type(x.a.fill) == "table" and x.a.fill.radial then out[#out + 1] = x.a.cx .. ":" .. x.a.cy end
    end
    return table.concat(out, ",")
end
check("8 baubles by default", select(2, baublesOf(1):gsub(":", "")) == 8)
check("the same seed draws the same", baublesOf(3) == baublesOf(3))
check("another seed draws another", baublesOf(3) ~= baublesOf(4))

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
