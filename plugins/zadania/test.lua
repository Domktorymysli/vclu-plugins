--- Tests for the zadania plugin.
--
-- Run from the repository root:
--   lua plugins/zadania/test.lua

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

-- The clock: Tuesday 22 December 2026, 18:00
local realDate, realTime = os.date, os.time
local clock = realTime({ year = 2026, month = 12, day = 22, hour = 18 })
os.time = function(t) if t then return realTime(t) end return clock end
os.date = function() error("os.date is in the server's zone") end
-- The house's zone; os.date is the server's (UTC on many), an hour behind: the plugin does not use it
_G.datetime = {
    now = function()
        local t = realDate("*t", clock)
        return { year = t.year, month = t.month, day = t.day, time = realDate("%H:%M:%S", clock) }
    end,
}
local function at(y, m, d, h) clock = realTime({ year = y, month = m, day = d, hour = h or 12 }) end

local TASK = { type = "string", required = true }
local env = harness.install({ actions = {
    add = { params = { task = TASK } }, done = { params = { task = TASK } }, list = {},
    postpone = { params = { task = TASK, to = { type = "string" } } },
    remove = { params = { task = TASK }, confirm = true },
} })
local plugin = dofile(here .. "/init.lua")
plugin._init({})

local function reset()
    for _, t in ipairs(plugin:items()) do plugin:remove(t.label) end
    env.kv.finished = {}
    plugin._init({})
end
-- "Podlej kwiaty @5 co niedzielę rano"
local function one(text)
    reset()
    local r, err = plugin:add(text)
    if not r then return err end
    local t = plugin:items()[1]
    return t.label .. " @" .. t.day .. (t.rule and (" " .. t.rule) or "") .. (t.time and (" " .. t.time) or "")
end

check("no setmetatable", io.open(here .. "/init.lua"):read("a"):find("setmetatable%s*%(") == nil)
check("starts empty", #plugin:items() == 0 and plugin:pending().text == "Na dziś wszystko zrobione.")

--------------------------------------------------------------------------------
-- Text
--------------------------------------------------------------------------------

for text, want in pairs({
    ["kupić żarówkę"] = "Kupić żarówkę @0",
    ["podlać kwiaty co niedziela"] = "Podlać kwiaty @5 co niedzielę",
    ["podlać kwiaty co niedzielę rano"] = "Podlać kwiaty @5 co niedzielę rano",
    ["co wtorek i piątek wynieść szkło"] = "Wynieść szkło @0 co wtorek i piątek",
    ["w soboty odkurzyć"] = "Odkurzyć @4 co sobotę",
    ["dentysta Ania jutro 15"] = "Dentysta Ania @1 15:00",
    ["dentysta w piątek o 9:30"] = "Dentysta @3 09:30",
    ["filtr reku co 3 miesiące"] = "Filtr reku @90 co 3 miesiące",
    ["zmień pościel co 2 tygodnie"] = "Zmień pościel @0 co 2 tygodnie, we wtorek",
    ["tabletka dla psa codziennie wieczorem"] = "Tabletka dla psa @0 codziennie wieczorem",
    ["podlać co drugi dzień"] = "Podlać @0 co 2 dni",
    ["przegląd pieca co rok"] = "Przegląd pieca @365 co rok",
    ["zadzwonić do serwisu za 3 dni po południu"] = "Zadzwonić do serwisu @3 po południu",
    ["choinka 24 grudnia"] = "Choinka @2",
    ["urodziny Oli 5 stycznia"] = "Urodziny Oli @14",
    ["śmieci w weekend"] = "Śmieci @4",
    ["kupić 2 żarówki"] = "Kupić 2 żarówki @0",
    ["zadzwonić do babci"] = "Zadzwonić do babci @0",
    ["co kupić Oli"] = "Co kupić Oli @0",
    ["żelazko oddać"] = "Żelazko oddać @0",
    ["jutro"] = "Jutro @0",
    ["przypomnij mi jutro, żeby podlać kwiaty"] = "Podlać kwiaty @1",
    ["dodaj zadanie wystaw śmieci w środę wieczorem"] = "Wystaw śmieci @1 wieczorem",
    ["trzeba umyć okna w sobotę"] = "Umyć okna @4",
    ["raport 31 lutego"] = "Raport 31 lutego @0",
}) do
    local got = one(text)
    check(text .. (got == want and "" or " -> " .. got), got == want)
end
check("empty text is an error", plugin:add("  ") == nil and plugin:add(nil) == nil)
reset()
plugin:add(string.rep("ż", 150))
check("a name is cut to 80 characters, not mid-letter", #plugin:items()[1].label == 160)

--------------------------------------------------------------------------------
-- Repeating
--------------------------------------------------------------------------------

local function doneOn(text, y, m, d)
    at(2026, 12, 22, 18)
    reset()
    plugin:add(text)
    local label = plugin:items()[1].label
    at(y, m, d)
    plugin:done(label)
    return plugin:items()[1].day
end
check("weekly, on its day: the next week", doneOn("a co niedziela", 2026, 12, 27) == 7)
check("weekly, a day early: skips the one just done", doneOn("a co niedziela", 2026, 12, 26) == 8)
check("weekly, two days late: the coming one", doneOn("a co niedziela", 2026, 12, 29) == 5)
check("two days a week", doneOn("a co wtorek i piątek", 2026, 12, 22) == 3)
check("every 2 weeks keeps its week when late", doneOn("a co 2 tygodnie", 2026, 12, 30) == 6)
check("every 3 days counts from when it was done", doneOn("a co 3 dni", 2026, 12, 25) == 3)
check("monthly on the 31st: the last day of a shorter month", (function()
    at(2027, 1, 31)
    reset()
    plugin:add("a 31 stycznia co miesiąc")
    plugin:done("a")
    local feb = plugin:items()[1].when
    at(2027, 2, 28)
    plugin:done("a")
    return feb == "28 lutego" and plugin:items()[1].when == "31 marca"
end)())
check("summer time does not move a day", (function()
    at(2027, 3, 27)
    reset()
    plugin:add("a codziennie")
    plugin:done("a")
    at(2027, 3, 28, 23)
    return plugin:items()[1].day == 0
end)())

--------------------------------------------------------------------------------
-- By name: done, postpone, remove; actions
--------------------------------------------------------------------------------

at(2026, 12, 22, 18)
reset()
plugin:add("podlej kwiaty co niedziela")
plugin:add("wyjmij pranie")
plugin:add("wyrzuć śmieci")
check("a repeated add changes nothing", plugin:add("Wyjmij pranie").added == false and #plugin:items() == 3)
check("a part of the name is enough", plugin:done("PRANIE").done == "Wyjmij pranie" and #plugin:items() == 2)
plugin:add("wytrzyj kurze")
local _, err = plugin:done("w")
plugin:remove("wytrzyj")
check("ambiguous or missing names are errors", err == "„w” pasuje do kilku: Wyrzuć śmieci, Wytrzyj kurze" and select(2, plugin:done("kot")) == "nie ma zadania „kot”")
check("postpone: tomorrow by default", plugin:postpone("smieci").text == "Odłożone: Wyrzuć śmieci, jutro.")
check("postpone to a day", plugin:postpone("smieci", "w sobotę").text == "Odłożone: Wyrzuć śmieci, w sobotę."
    and plugin:postpone("smieci", "sobota").text == "Odłożone: Wyrzuć śmieci, w sobotę.")
check("postpone to nonsense", plugin:postpone("smieci", "kiedyś") == nil)
check("a postponed weekly job keeps its rule", plugin:postpone("kwiaty") and plugin:done("kwiaty").text
    == "Zrobione: Podlej kwiaty. Następnym razem 3 stycznia 2027.")
check("actions", env.callAction("add", { task = "zapłać rachunek" }).added
    and env.callAction("list").text == "Na dziś (1): Zapłać rachunek."
    and #env.callAction("list").later == 2
    and env.callAction("remove", { task = "rachunek" }) == nil
    and env.callAction("remove", { task = "rachunek" }, true).removed == "Zapłać rachunek")

local seen = 0
local off = plugin:onChange(function(list) seen = #list end)
plugin:add("x")
off()
plugin:add("y")
check("onChange, until unsubscribed", seen == 3)

--------------------------------------------------------------------------------
-- Widgets
--------------------------------------------------------------------------------

local today, editor = env.widgets.dzis, env.widgets.edytor
local function values(rows) return today.values({ rows = rows or 6 }) end

at(2026, 12, 22, 18)
reset()
check("both draw", env.drawWidget("dzis") ~= nil and env.drawWidget("edytor") ~= nil)
check("options are checked", env.drawWidget("dzis", { rows = 2 }) == nil and env.drawWidget("edytor", { ready = {} }) == nil
    and env.drawWidget("edytor", { ready = { 5 } }) == nil)
check("nothing to do", values().none == true and values().clear == true)

plugin:add("wystaw plastik")
plugin:add("podlej kwiaty co niedziela")
local v = values()
check("today first, then later", v.r1_label == "Wystaw plastik" and v.r1_kind == "open" and v.r2_kind == "later"
    and v.r2_sub == "niedziela · co niedzielę" and v.r3_on == false and v.sum == "Została 1 sprawa")
check("the date", v.date == "Wtorek, 22 grudnia")
today.actions.toggle({}, v.r1_id)
v = values()
check("a tap does it, it stays crossed off", v.r1_kind == "done" and v.r1_sub == "zrobione 18:00" and v.clear and v.part == 1)
today.actions.toggle({}, v.r1_id)
check("a second tap takes it back", values().r1_kind == "open" and values().r1_label == "Wystaw plastik")
today.actions.toggle({}, v.r2_id)
v = values()
check("a repeating one done early is not twice due", v.r2_kind == "done" and plugin:items()[2].when == "3 stycznia 2027")
today.actions.toggle({}, v.r2_id)
check("and comes back to its day", plugin:items()[2].day == 5)
today.actions.tomorrow({}, values().r1_id)
check("put off to tomorrow", values().r1_sub == "jutro" and values().clear)
at(2026, 12, 25)
v = values()
check("late jobs say since when", v.r1_kind == "late" and v.r1_sub == "od 2 dni")
check("an id that is gone does nothing", today.actions.toggle({}, "999") == nil and today.actions.toggle({}, true) == nil
    and today.actions.edit({}, "999") == nil and #plugin:items() == 2)
check("rows that do not fit are counted", (function()
    for i = 1, 5 do plugin:add("z" .. i) end
    return values(3).more == "i jeszcze 4"
end)())

at(2026, 12, 22, 18)
reset()
local act = editor.actions
local OPT = { ready = { "Odkurz co sobota", "Zmień pościel co 2 tygodnie" } }
local function ev() return editor.values(OPT) end
check("the editor is closed", ev().editing == false and act.when({}, "today") == nil)
check("the text field adds and opens it", plugin:submit("podlać kwiaty co niedziela") == "Dodano: Podlać kwiaty, co niedzielę, najbliżej w niedzielę."
    and ev().label == "Podlać kwiaty" and ev().d7 == true and ev().rep == "week")
act.day({}, 3)
check("weekly: a day more", plugin:items()[1].rule == "co środę i niedzielę" and plugin:items()[1].day == 1)
act.day({}, 7)
act.day({}, 3)
check("weekly: a day less, the last stays", plugin:items()[1].rule == "co środę")
act.rep({}, "month")
act.hour({}, "wieczor")
check("monthly, in the evening", plugin:items()[1].rule == "co miesiąc" and plugin:items()[1].time == "wieczorem")
act.rep({}, "once")
act.day({}, 5)
check("once, on Friday", plugin:items()[1].rule == nil and plugin:items()[1].day == 3 and ev().d5 == true)
act.when({}, "weekend")
check("at the weekend", ev().when == "weekend" and plugin:items()[1].day == 4)
act.rename({})
check("rename through the text field", plugin:submit("podlać storczyki") == "Nowa nazwa: Podlać storczyki"
    and #plugin:items() == 1 and ev().rename == false)
act.remove({})
check("delete asks", #plugin:items() == 1 and ev().sure == true)
act.when({}, "today")
check("another tap forgets the question", ev().sure == false)
act.remove({})
act.remove({})
check("then deletes", #plugin:items() == 0 and ev().editing == false)
act.ready(OPT, 1)
check("a ready job in one tap, open to change", plugin:items()[1].rule == "co sobotę" and ev().editing)
clock = clock + 181
check("the editor closes by itself", ev().editing == false)

v = ev()
check("ready jobs from the option", v.q1_label == "Odkurz" and v.q1_sub == "co sobotę" and v.q2_sub == "co 2 tygodnie" and v.q3_on == false)
act.ready(OPT, 1)
check("an added tile is kept ready as it is", ev().kept == "same")
act.hour({}, "rano")
check("changed: the tile can follow", ev().kept == "other" and act.keep(OPT) == "Zmieniono w gotowych" and ev().kept == "same")
plugin:submit("tabletka dla psa codziennie")
check("an own job becomes a tile", ev().kept == "no" and act.keep(OPT) == "Dodano do gotowych")
act.close({})
v = ev()
check("the tiles changed on the phone", v.q1_sub == "co sobotę · rano" and v.q3_label == "Tabletka dla psa" and v.q3_sub == "codziennie")
act.tidy({})
act.ready(OPT, 2)
check("tidying takes a tile off and adds no job", ev().q2_label == "Tabletka dla psa" and #plugin:items() == 2 and ev().tidy)
act.tidy({})
plugin._init({})
check("tiles kept over a restart", ev().q2_label == "Tabletka dla psa" and ev().q3_on == false)
act.ready(OPT, 9)
for i = 1, 6 do plugin:submit("k" .. i) act.keep(OPT) end
plugin:submit("k7")
check("eight at most", act.keep(OPT):find("Jest już 8") ~= nil)
act.close({})
act.tidy({})
for _ = 1, 8 do act.ready(OPT, 1) end
check("all taken off stay off", ev().noready == true)
act.tidy({})
for i = 1, 7 do plugin:remove("k" .. i) end
plugin:remove("tabletka")

check("done as it is said", (function()
    plugin:add("podlej kwiaty")
    plugin:add("wystaw śmieci")
    return plugin:done("podlałem kwiaty").done == "Podlej kwiaty" and plugin:done("wyrzuciłem śmieci").done == "Wystaw śmieci"
        and plugin:done("kupiłem mleko") == nil
end)())

--------------------------------------------------------------------------------
-- The store
--------------------------------------------------------------------------------

plugin:add("jutro kot 7:30")
plugin:done("odkurz")
plugin._init({})
check("kept over a restart", #plugin:items() == 2 and plugin:items()[1].time == "07:30" and values().r1_kind == "done")
at(2026, 12, 23, 1)
check("yesterday's done go at midnight", values().r1_kind == "open")
env.kv.tasks = { { id = 1, label = "ok", due = 20000 }, { id = 2 }, "x", { id = 3, label = "bez dnia" },
    { id = 4, label = "zly", due = 20000, every = "week", n = 1, days = {} } }
plugin._init({})
check("broken entries are left out, a broken rule becomes once", #plugin:items() == 2 and plugin:items()[2].rule == nil)

os.exit(harness.report())
