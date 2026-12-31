--- Tests for the aquarium plugin.
--
-- Run from the repository root:
--   lua plugins/aquarium/test.lua

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

local env = harness.install({ dashboards = { zbiornik = "Akwarium (pokaz)" } })
dofile(here .. "/init.lua")
local spec = env.widgets.aquarium

check("no setmetatable", io.open(here .. "/init.lua"):read("a"):find("setmetatable%s*%(") == nil)
check("defines the aquarium widget", spec ~= nil)

-- every node of a drawing, groups included, with the behaviour types and the tap actions
local function walk(nodes, out)
    out = out or { count = 0, behave = {}, taps = {}, binds = {} }
    for _, n in ipairs(nodes) do
        out.count = out.count + 1
        local a = n.a or {}
        if a.behave then out.behave[a.behave.type] = (out.behave[a.behave.type] or 0) + 1 end
        if a.tap then out.taps[#out.taps + 1] = a.tap.action end
        for _, v in pairs(a) do
            if type(v) == "table" and v.bind then out.binds[v.bind] = true end
        end
        if a.behave then
            for _, v in pairs(a.behave) do
                if type(v) == "table" and v.bind then out.binds[v.bind] = true end
            end
        end
        if n.children then walk(n.children, out) end
    end
    return out
end

--------------------------------------------------------------------------------
-- An aquarium without options: water, plants and the default fish, nothing of the house

local nodes, err = env.drawWidget("aquarium", {})
check("draws with no options", nodes ~= nil, err)
local bare = walk(nodes or {})
check("400x240", env.drawn.size and env.drawn.size[1] == 400 and env.drawn.size[2] == 240)
check("no buttons without light or pump", #bare.taps == 0)
check("nothing bound without the house", next(bare.binds) == nil)
check("a school and one fish alone", bare.behave.school == 1 and bare.behave.wander == 1)
check("12 swaying plants and the fish's tails", bare.behave.sway == 12 + 2)
check("well under vclu's 2000 nodes", bare.count < 400)

--------------------------------------------------------------------------------
-- Tied to the house: buttons, bound values

nodes = env.drawWidget("aquarium", { temp = 25, light = 1, pump = 0, heater = true })
local full = walk(nodes)
check("a button for the light and the pump", #full.taps == 2 and full.taps[1] == "toggle_light" and full.taps[2] == "toggle_pump")
check("binds temp, light, pump and heater", full.binds.temp and full.binds.light and full.binds.pump and full.binds.heater)
nodes = env.drawWidget("aquarium", {}, { "temp", "light", "pump", "heater" })
local unread = walk(nodes)
check("objects not read yet still draw the thermometer and the buttons",
    #unread.taps == 2 and unread.binds.temp and unread.binds.heater)
nodes = env.drawWidget("aquarium", { light = 1, buttons = false })
check("buttons = false draws none", #walk(nodes).taps == 0)
nodes = env.drawWidget("aquarium", { pump = 1 })
check("only the pump: one button", #walk(nodes).taps == 1)

--------------------------------------------------------------------------------
-- Options

nodes = env.drawWidget("aquarium", { fish = { { color = "#ffd166", count = 30 }, { count = 10 } } })
local f = walk(nodes)
check("40 fish in two schools", f.behave.school == 2 and f.behave.wander == nil)
for what, fish in pairs({
    ["41 fish"] = { { count = 30 }, { count = 11 } },
    ["count 0"] = { { count = 0 } },
    ["count 2.5"] = { { count = 2.5 } },
    ["size 5"] = { { size = 5 } },
    ["not a table"] = { "red" },
    ["colour a number"] = { { color = 5 } },
    ["colour a name"] = { { color = "red" } },
    ["one group without the list"] = { color = "#ffffff", count = 3 },
}) do
    local n, e = env.drawWidget("aquarium", { fish = fish })
    check("refused: " .. what, n == nil and e:find("fish") ~= nil)
end
check("fish = {} is an aquarium without fish", walk((env.drawWidget("aquarium", { fish = {} }))).behave.school == nil)
check("tokens and #rgba are colours", env.drawWidget("aquarium", { fish = { { color = "$accent" }, { color = "#fa08" } } }) ~= nil)
check("plants 0 is allowed", env.drawWidget("aquarium", { plants = 0 }) ~= nil)
check("plants 17 is refused", env.drawWidget("aquarium", { plants = 17 }) == nil)
check("temp_range must rise", env.drawWidget("aquarium", { temp_range = { 30, 18 } }) == nil)

-- the same seed, the same aquarium; another, another one
local function plantsOf(seed)
    local n = env.drawWidget("aquarium", { seed = seed })
    local out = {}
    for _, x in ipairs(n) do
        if x.kind == "group" and x.a.behave and x.a.behave.type == "sway" then out[#out + 1] = x.a.x end
    end
    return table.concat(out, ",")
end
check("the same seed draws the same", plantsOf(3) == plantsOf(3))
check("another seed draws another", plantsOf(3) ~= plantsOf(4))
check("seeds 0, 1 and -1 differ", plantsOf(0) ~= plantsOf(1) and plantsOf(1) ~= plantsOf(-1))

local water = env.drawWidget("aquarium", { water = "#803030" })[1].a.fill.stops
check("water colour in the middle, lighter and darker around it",
    water[2][2] == "#803030" and water[1][2] ~= "#803030" and water[3][2] ~= "#803030")
check("#rgb water too", env.drawWidget("aquarium", { water = "#833" })[1].a.fill.stops[1][2]:match("^#%x%x%x%x%x%x$") ~= nil)

--------------------------------------------------------------------------------
-- Values and actions

local v = spec.values({ temp = 24.5, light = 1, pump = 0, heater = true })
check("values: temp and on/off", v.temp == 24.5 and v.light == true and v.pump == false and v.heater == true)
v = spec.values({ light = "on", pump = 2 })
check("on is 'on' or a number other than 0", v.light == true and v.pump == true and v.temp == nil and v.heater == false)
local msg = spec.actions.toggle_light({}, nil)
check("an unmapped action says how to map it", type(msg) == "string" and msg:find("^Podpowiedź") ~= nil and msg:find("opts.actions") ~= nil)

--------------------------------------------------------------------------------
-- aquarium.tank

local tank = env.widgets.tank
check("defines the tank widget", tank ~= nil)
nodes, err = env.drawWidget("tank", {})
check("a tank draws with no options", nodes ~= nil, err)
local t = walk(nodes or {})
check("the default tank: a school of neons, no buttons", t.behave.school == 1 and #t.taps == 0)
check("no status bar without a light", not t.binds.known)

-- every use names a symbol that is there; all nodes counted, symbols' too
local function sizeOf(list)
    local total, missing = 0, nil
    local function go(ns)
        for _, x in ipairs(ns) do
            total = total + 1
            if x.kind == "use" and not env.drawn.symbols[x.a.symbol] then missing = x.a.symbol end
            if x.children then go(x.children) end
        end
    end
    go(list)
    for _, sym in pairs(env.drawn.symbols or {}) do go(sym) end
    return total, missing
end

-- the lawn is drawn after the ground, which would cover it
nodes = env.drawWidget("tank", { scape = { { type = "lawn", x = { 0, 100 } } } })
local soilAt, lawnAt
for i, x in ipairs(nodes) do
    if x.kind == "path" and x.a.d:sub(1, 7) == "M22 238" then soilAt = i end
    if x.kind == "group" and x.a.clip and #x.children > 3 then lawnAt = i end
end
check("the lawn grows on the ground, not under it", soilAt and lawnAt and lawnAt > soilAt)

local scape = {}
for i = 1, 16 do scape[i] = { type = "stems", x = { 0, 100 }, leaf = "short", density = 2 } end
nodes, err = env.drawWidget("tank", { scape = scape, light = 1, controls = false, status = "x", temp = 25, co2 = true })
local total, missing = sizeOf(nodes or {})
check("the fullest tank stays under vclu's 2000 nodes", nodes ~= nil and total < 2000 and missing == nil, err or total)
t = walk(nodes)
check("the lamp and the button open the controls", #t.taps == 2 and t.taps[1] == "toggle_controls")
nodes = env.drawWidget("tank", {}, { "light", "controls" })
check("a light not read yet still has its bar and button", #walk(nodes).taps == 2 and walk(nodes).binds.known)

for _, e in ipairs({
    { type = "stems", x = 40, leaf = "broad", height = 70 }, { type = "stems", x = { 0, 30 }, leaf = "long", height = { 90, 60, 80 } },
    { type = "stems", x = { 0, 100 }, leaf = "moss", color = "#123", tip = "#456789" },
    { type = "rock", x = 70 }, { type = "rock", x = 40, shape = 2, moss = true, color = "#a8695f", width = 10, height = 30 },
    { type = "bush", x = 30 }, { type = "lawn", x = { 20, 100 } }, { type = "gravel", x = { 0, 25 } },
}) do
    local got, e2 = env.drawWidget("tank", { scape = { e } })
    local whole = true
    local function go(ns)
        for _, x in ipairs(ns) do
            if x.kind == "path" and (type(x.a.d) ~= "string" or x.a.d:find("nan") or x.a.d:find("inf") or x.a.d:sub(1, 1) ~= "M") then whole = false end
            if x.children then go(x.children) end
        end
    end
    go(got or {})
    check("draws " .. e.type .. " " .. tostring(e.leaf or e.shape or ""), got ~= nil and whole, e2)
end
for what, e in pairs({
    ["an unknown type"] = { type = "tree", x = 5 }, ["a key of another type"] = { type = "lawn", x = { 0, 9 }, height = 5 },
    ["x outside"] = { type = "rock", x = 120 }, ["x reversed"] = { type = "lawn", x = { 90, 10 } }, ["no x"] = { type = "stems" },
    ["height 0"] = { type = "bush", x = 5, height = 0 }, ["an empty height"] = { type = "stems", x = 5, height = {} },
    ["leaf"] = { type = "stems", x = 5, leaf = "oak" }, ["shape 3"] = { type = "rock", x = 5, shape = 3 },
    ["a colour's name"] = { type = "rock", x = 5, color = "red" }, ["not a table"] = "lawn",
}) do
    local got, e2 = env.drawWidget("tank", { scape = { e } })
    check("scape refused: " .. what, got == nil and e2:find("scape[1]", 1, true) ~= nil, e2)
end
check("17 entries are refused", env.drawWidget("tank", { scape = (function() scape[17] = scape[1] return scape end)() }) == nil)
check("scape = {} is an empty tank", env.drawWidget("tank", { scape = {} }) ~= nil)
check("a neon swims in the old aquarium too", env.drawWidget("aquarium", { fish = { { kind = "neon", count = 5 } } }) ~= nil)
check("another kind is refused", env.drawWidget("aquarium", { fish = { { kind = "shark" } } }) == nil)

v = tank.values({ wall = "#8e70ce", light = 0.66, light_color = "#ffc9e3", controls = true, status = "auto" })
check("values: a dimmer's level, the lamp's colour", v.level == 66 and v.glow == "#ffc9e3" and v.open == true and v.known and v.status == "auto")
check("the wall takes some of the lamp's colour", v.wall == "#81669c")
v = tank.values({ wall = "#fff", light = false })
check("off: 0, a dark wall, no glow", v.level == 0 and v.glow == "$dim" and v.wall == "#383838")
v = tank.values({ wall = "$accent" })
check("no light: lit, nothing to show; a token stays", v.level == 100 and v.known == false and v.wall == "$accent")
check("a relay and 'on' are full", tank.values({ wall = "#fff", light = 1 }).level == 100 and tank.values({ wall = "#fff", light = "on" }).level == 100)
check("a colour that is none is white", tank.values({ wall = "#fff", light = 1, light_color = "pink" }).glow == "#ffffff")

--------------------------------------------------------------------------------
-- The plugin's own dashboard: the tank under a lamp that follows the day, nothing of the house
_G.datetime = { now = function() return { hour = 12, minute = 5 } end } -- the house's clock
local d = env.dashboards.aquarium_zbiornik
check("own dashboard built", d ~= nil and d.built)
local w = d and d.widgets.zbiornik
check("the tank on it, by its short name", w ~= nil and w.type == "widget" and w.widget == "tank")
check("no object and no actions on it", w and w.opts.actions == nil and type(w.options.light) == "function")
local lvl, color, status = w.options.light(), w.options.light_color(), w.options.status()
check("the lamp's level is 0..1", type(lvl) == "number" and lvl >= 0 and lvl <= 1)
check("the lamp's colour is #rrggbb", type(color) == "string" and color:match("^#%x%x%x%x%x%x$") ~= nil)
check("the status names the time", type(status) == "string" and status:match("%d%d:%d%d") ~= nil)
check("the tank draws with these values", tank.values({ wall = "#8e88a8", light = lvl, light_color = color }).level ~= nil)
local clock = datetime
_G.datetime = { now = function() return { hour = 8, minute = 0 } end }
check("the day follows the house's clock", w.options.status() == "świt, 08:00" and w.options.light() == 0.5)
_G.datetime = { now = function() return { hour = 23, minute = 30 } end }
check("dark at night", w.options.status() == "noc, 23:30" and w.options.light() == 0)
_G.datetime = clock
local fastBtn = d.widgets.szybko
check("speeding up the day says so", fastBtn.onTap() == "Doba w 2 minuty" and w.options.status():find("szybko") ~= nil)
check("tapping again goes back to the clock", fastBtn.onTap() == "Zegar domu" and w.options.status():find("szybko") == nil)

os.exit(harness.report())
