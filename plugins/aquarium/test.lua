--- Tests for the aquarium plugin.
--
-- Run from the repository root:
--   lua plugins/aquarium/test.lua

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

local env = harness.install()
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

os.exit(harness.report())
