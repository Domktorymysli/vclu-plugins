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
    env.kv.tasks, env.kv.finished = {}, {}
    plugin._init({})
    env.widgets.dzis.actions.view({}, "dzis")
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
    ["co weekend odkurzyć"] = "Odkurzyć @4 co sobotę",
    ["w weekendy odkurzyć"] = "Odkurzyć @4 co sobotę",
    ["kupić jedzenie na weekend"] = "Kupić jedzenie na weekend @0",
    ["raz w tygodniu odkurzyć"] = "Odkurzyć @0 co wtorek",
    ["raz w miesiącu filtr"] = "Filtr @31 co miesiąc",
    ["raz na 2 tygodnie pościel"] = "Pościel @0 co 2 tygodnie, we wtorek",
    ["raz dziennie leki"] = "Leki @0 codziennie",
    ["co drugi wtorek szkło"] = "Szkło @0 co 2 tygodnie, we wtorek",
    ["co drugą sobotę szkło"] = "Szkło @4 co 2 tygodnie, w sobotę",
    ["w przyszły piątek dentysta"] = "Dentysta @10",
    ["w ten piątek dentysta"] = "Dentysta @3",
    ["w przyszłym tygodniu dentysta"] = "Dentysta @6",
    ["wizyta 15.01"] = "Wizyta @24",
    ["wizyta 15.01.2028 o 9"] = "Wizyta @389 09:00",
    ["wizyta jutro 15.10"] = "Wizyta @1 15:10",
    -- found in review
    ["Śmieci co poniedziałek"] = "Śmieci @6 co poniedziałek",
    ["dentysta jutro o 7 wieczorem"] = "Dentysta @1 19:00",
    ["zadzwonić o 3 po południu"] = "Zadzwonić @0 15:00",
    ["leki o 7 rano"] = "Leki @0 07:00",
    ["paszport 5 stycznia 2028"] = "Paszport @379",
    ["paszport 5 stycznia 2028 roku o 9"] = "Paszport @379 09:00",
    ["raport 5 stycznia 2020"] = "Raport 5 stycznia 2020 @0",
    ["co poniedziałek, środę i piątek siłownia"] = "Siłownia @1 co poniedziałek, środę i piątek",
    ["w poniedziałki, środy i piątki siłownia"] = "Siłownia @1 co poniedziałek, środę i piątek",
    ["co tydzień w poniedziałek i czwartek podlać"] = "Podlać @2 co poniedziałek i czwartek",
    ["w poniedziałek i czwartek podlać co 2 tygodnie"] = "Podlać @2 co 2 tygodnie, w poniedziałek i czwartek",
    ["we wtorek i piątek wynieść szkło"] = "Wynieść szkło @0 co wtorek i piątek",
    ["w niedziele odkurzyć"] = "Odkurzyć @5 co niedzielę",
    ["w niedzielę odkurzyć"] = "Odkurzyć @5",
    ["w każdą sobotę odkurzyć"] = "Odkurzyć @4 co sobotę",
    ["co miesiąc 10 zapłacić czynsz"] = "Zapłacić czynsz @19 co miesiąc",
    ["zapłacić czynsz co miesiąc 10."] = "Zapłacić czynsz @19 co miesiąc",
    ["czynsz 10 każdego miesiąca"] = "Czynsz @19 co miesiąc",
    ["co miesiąc 2 książki przeczytać"] = "2 książki przeczytać @31 co miesiąc",
    ["zapytać o 5 rzeczy"] = "Zapytać o 5 rzeczy @0",
    ["zadzwonić o 15 do babci"] = "Zadzwonić do babci @0 15:00",
    ["przypomnij mi o 8 wziąć tabletkę"] = "Wziąć tabletkę @0 08:00",
    ["tort na 24 grudnia"] = "Tort @2",
    ["oddać książkę do 5 stycznia"] = "Oddać książkę @14",
    ["ze strychu przynieść bombki"] = "Ze strychu przynieść bombki @0",
    ["przypomnij mi, że jutro dentysta"] = "Dentysta @1",
    -- the second review
    ["dentysta w piątek 15.01"] = "Dentysta @24",
    ["dentysta w piątek 15.01 o 9"] = "Dentysta @24 09:00",
    ["dentysta 15.01 w piątek"] = "Dentysta @24",
    ["we wtorek 29.12 fryzjer"] = "Fryzjer @7",
    ["dentysta w piątek 15.10"] = "Dentysta @3 15:10",
    ["jutro 15.30 dentysta"] = "Dentysta @1 15:30",
    ["dentysta w sobotę za tydzień"] = "Dentysta @11",
    ["dentysta za tydzień w sobotę"] = "Dentysta @11",
    ["kino za 2 tygodnie w piątek"] = "Kino @17",
    ["kino w przyszłym tygodniu w piątek"] = "Kino @10",
    ["siłownia co sobotę od 1 stycznia"] = "Siłownia @11 co sobotę",
    ["tabletka co rano"] = "Tabletka @0 codziennie rano",
    ["co wieczór tabletka"] = "Tabletka @0 codziennie wieczorem",
    ["od jutra codziennie tabletka"] = "Tabletka @1 codziennie",
    ["przegląd co pół roku"] = "Przegląd @182 co 6 miesięcy",
    ["filtr co kwartał"] = "Filtr @90 co 3 miesiące",
    ["filtr raz na pół roku"] = "Filtr @182 co 6 miesięcy",
    ["przegląd za pół roku"] = "Przegląd @182",
    ["zapłacić za kwartał"] = "Zapłacić za kwartał @0",
    ["wizyta 5 styczeń"] = "Wizyta @14",
    ["co sobotę i co niedzielę spacer"] = "Spacer @4 co sobotę i niedzielę",
    ["kupić 2.5 kg mąki"] = "Kupić 2.5 kg mąki @0",
    ["przypomnij mi, żeby zadzwonić do administracji w sprawie cieknącego kranu w łazience na piętrze pojutrze o 15"]
        = "Zadzwonić do administracji w sprawie cieknącego kranu w łazience na piętrze @2 15:00",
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
today.actions.toggle({}, v.r1_arg)
v = values()
check("a tap does it, it stays crossed off", v.r1_kind == "done" and v.r1_sub == "zrobione 18:00" and v.clear and v.part == 1)
today.actions.toggle({}, v.r1_arg)
check("a second tap takes it back", values().r1_kind == "open" and values().r1_label == "Wystaw plastik")
today.actions.toggle({}, v.r2_arg)
v = values()
check("a repeating one done early is not twice due", v.r2_kind == "done" and plugin:items()[2].when == "3 stycznia 2027")
today.actions.toggle({}, v.r2_arg)
check("and comes back to its day", plugin:items()[2].day == 5)
today.actions.tomorrow({}, values().r1_id)
check("put off to tomorrow", values().r1_sub == "jutro" and values().clear)
at(2026, 12, 25)
v = values()
check("late jobs say since when", v.r1_kind == "late" and v.r1_sub == "od 2 dni")
check("an id that is gone does nothing", today.actions.toggle({}, "999") == nil and today.actions.toggle({}, true) == nil
    and today.actions.edit({}, "999") == nil and #plugin:items() == 2)
check("rows that do not fit are on the next page", (function()
    for i = 1, 5 do plugin:add("z" .. i) end
    local p = values(3)
    if p.pages ~= "1 z 2" or p.next ~= "dzis:2" or p.prev ~= "" then return false end
    today.actions.page({}, p.next)
    local q = values(3)
    today.actions.view({}, "dzis")
    return q.pages == "2 z 2" and q.r1_on and q.next == "" and q.prev == "dzis:1"
end)())

at(2026, 12, 22, 18)
reset()
local act = editor.actions
local OPT = { ready = { "Odkurz co sobota", "Zmień pościel co 2 tygodnie" } }
local function ev() return editor.values(OPT) end
-- Taps as a phone sends them: with what its screen shows
local function tap(name, value) return act[name](OPT, ev().id .. ":" .. value) end
local function tile(i) return act.ready(OPT, ev()["q" .. i .. "_arg"]) end
local function keep() return act.keep(OPT, ev().keep) end
local function remove() return act.remove(OPT, ev().rm) end
check("the editor is closed", ev().editing == false and act.when({}, "999:today") == "Tego zadania już nie ma")
check("the text field adds and opens it", plugin:submit("podlać kwiaty co niedziela") == "Dodano: Podlać kwiaty, co niedzielę, najbliżej w niedzielę."
    and ev().label == "Podlać kwiaty" and ev().d7 == true and ev().rep == "week")
tap("day", "3")
check("weekly: a day more", plugin:items()[1].rule == "co środę i niedzielę" and plugin:items()[1].day == 1)
tap("day", "7")
tap("day", "3")
check("weekly: a day less, the last stays", plugin:items()[1].rule == "co środę")
tap("rep", "month")
tap("hour", "wieczor")
check("monthly, in the evening", plugin:items()[1].rule == "co miesiąc" and plugin:items()[1].time == "wieczorem")
tap("rep", "once")
tap("day", "5")
check("once, on Friday", plugin:items()[1].rule == nil and plugin:items()[1].day == 3 and ev().d5 == true)
tap("when", "weekend")
check("at the weekend", ev().when == "weekend" and plugin:items()[1].day == 4)
check("rename through its own field", plugin:rename("podlać storczyki") == "„Podlać kwiaty” to teraz „Podlać storczyki”"
    and #plugin:items() == 1 and ev().label == "Podlać storczyki")
remove()
check("delete asks", #plugin:items() == 1 and ev().sure == true)
tap("when", "today")
check("another tap forgets the question", ev().sure == false)
remove()
remove()
check("then deletes", #plugin:items() == 0 and ev().editing == false)
tile(1)
check("a ready job in one tap, open to change", plugin:items()[1].rule == "co sobotę" and ev().editing)
clock = clock + 181
check("the editor closes by itself", ev().editing == false)

v = ev()
check("ready jobs from the option", v.q1_label == "Odkurz" and v.q1_sub == "co sobotę" and v.q2_sub == "co 2 tygodnie" and v.q3_on == false)
tile(1)
check("an added tile is kept ready as it is", ev().kept == "same")
tap("hour", "rano")
check("changed: the tile can follow", ev().kept == "other" and keep() == "Zmieniono w gotowych" and ev().kept == "same")
plugin:submit("tabletka dla psa codziennie")
check("an own job becomes a tile", ev().kept == "no" and keep() == "Dodano do gotowych")
tap("close", "close")
v = ev()
check("the tiles changed on the phone", v.q1_sub == "co sobotę · rano" and v.q3_label == "Tabletka dla psa" and v.q3_sub == "codziennie")
act.tidy(OPT, "on")
tile(2)
check("tidying takes a tile off and adds no job", ev().q2_label == "Tabletka dla psa" and #plugin:items() == 2 and ev().tidy)
act.tidy(OPT, "off")
plugin._init({})
check("tiles kept over a restart", ev().q2_label == "Tabletka dla psa" and ev().q3_on == false)
act.ready(OPT, "add:9:Nic")
for i = 1, 22 do plugin:submit("k" .. i) keep() end
plugin:submit("k23")
check("24 at most", (keep() or ""):find("Jest już 24") ~= nil)
tap("close", "close")
act.tidy(OPT, "on")
for _ = 1, 24 do tile(1) end
check("all taken off stay off", ev().noready == true)
act.tidy(OPT, "off")
for i = 1, 23 do plugin:remove("k" .. i) end
plugin:remove("tabletka")

check("done as it is said", (function()
    plugin:add("podlej kwiaty")
    plugin:add("wystaw śmieci")
    return plugin:done("podlałem kwiaty").done == "Podlej kwiaty" and plugin:done("wyrzuciłem śmieci").done == "Wystaw śmieci"
        and plugin:done("kupiłem mleko") == nil
end)())

--------------------------------------------------------------------------------
-- Several people, and names nearly right (found in review)
--------------------------------------------------------------------------------

at(2026, 12, 27, 12)
reset()
plugin:add("wystaw śmieci co niedziela")
local seenArg = values().r1_arg
today.actions.toggle({}, seenArg)
today.actions.toggle({}, seenArg)
check("two phones tick the same job: one occurrence", plugin:items()[1].day == 7)
check("said twice: once", plugin:done("śmieci").text:find("Już zrobione") ~= nil and plugin:items()[1].day == 7)
reset()
plugin:add("a codziennie")
seenArg = values().r1_arg
plugin:postpone("a", "za 2 dni")
check("a tap on a day changed meanwhile says so", today.actions.toggle({}, seenArg) == "Termin się zmienił: A, pojutrze"
    and plugin:items()[1].day == 2)

for _, c in ipairs({
    { "kupić żarówkę", "kupiłem mleko" }, { "podlej kwiaty co niedziela", "podlałem ogród" }, { "zrób pranie", "zrobiłem zakupy" },
    { "zadzwonić do babci", "zadzwoniłem do dentysty" }, { "wymień filtr co 3 miesiące", "wymieniłem żarówkę" },
    { "oddać klasówkę", "las" }, { "ozdoby świąteczne", "kartki świąteczne" }, { "zrób przegląd", "przedszkole" },
    { "daj kotu leki", "dałem psu leki" },
}) do
    reset()
    plugin:add(c[1])
    local before = plugin:items()[1].day
    local r = plugin:done(c[2])
    check("not ticked off: " .. c[1] .. " / " .. c[2], r == nil and #plugin:items() == 1 and plugin:items()[1].day == before)
end
reset()
plugin:add("kupić żarówkę")
check("a near name is named", select(2, plugin:done("kupiłem mleko")) == "nie ma zadania „kupiłem mleko”, podobne: Kupić żarówkę")
check("remove wants the name", plugin:remove("kupić mleko") == nil and plugin:remove("kupiłem żarówki") == nil
    and plugin:remove("żarówkę").removed == "Kupić żarówkę")
for said, name in pairs({ ["zadzwoniłam do babci"] = "zadzwonić do babci", ["odkurzyłem"] = "odkurz", ["kwiaty podlane"] = "podlane kwiaty",
    ["ŁAZIENKĘ"] = "Łazienkę umyć", ["już wyrzuciłem śmieci"] = "wyrzuć śmieci" }) do
    reset()
    plugin:add(name)
    check("done: " .. said, plugin:done(said) ~= nil)
end

reset()
plugin:submit("zapłacić rachunek")
local bill = ev()
plugin:submit("kupić mleko jutro")
check("a new job never becomes a name", #plugin:items() == 2 and plugin:items()[2].label == "Kupić mleko" and plugin:items()[2].day == 1)
act.when(OPT, bill.id .. ":week")
check("a tap changes the job it was drawn for", plugin:items()[2].label == "Zapłacić rachunek" and plugin:items()[2].day == 7
    and plugin:items()[1].day == 1)
act.remove(OPT, bill.rm)
act.remove(OPT, bill.rm)
check("delete needs the tap on the question", #plugin:items() == 2 and ev().rm == bill.id .. ":yes")
tap("close", "close")
check("a name without an open job", plugin:rename("x") == false)
check("values off the screen are refused", act.day(OPT, bill.id .. ":9") == nil and act.rep(OPT, bill.id .. ":x") == nil
    and act.hour(OPT, true) ~= nil and #plugin:items() == 2)

local function afterHour(text, y, m, d, before)
    at(2026, 12, 22, 18)
    reset()
    plugin:add(text)
    at(y, m, d)
    if before then before() end
    today.actions.edit({}, plugin:items()[1].id)
    tap("hour", "rano")
    plugin:done(plugin:items()[1].label)
    return plugin:items()[1].when
end
at(2027, 1, 31)
reset()
plugin:add("a 31 stycznia co miesiąc")
plugin:done("a")
at(2027, 2, 28)
today.actions.edit({}, plugin:items()[1].id)
tap("hour", "rano")
plugin:done("a")
check("the time of day leaves the 31st", plugin:items()[1].when == "31 marca" and plugin:items()[1].time == "rano")
check("the time of day leaves the rhythm of two weeks", afterHour("a 3 stycznia co 2 tygodnie", 2027, 1, 3, function()
    plugin:postpone("a")
    at(2027, 1, 4)
end) == "17 stycznia")

at(2026, 12, 22, 18)
reset()
plugin:add("a codziennie")
today.actions.toggle({}, values().r1_arg)
local doneArg = values().r1_arg
check("done shows first", doneArg:sub(1, 1) == "f")
plugin:postpone("a", "za 5 dni")
today.actions.toggle({}, doneArg)
check("undo leaves a day changed since", plugin:items()[1].day == 5 and values().r1_kind == "later")
reset()
plugin:add("pranie")
today.actions.toggle({}, values().r1_arg)
plugin:add("pranie")
today.actions.toggle({}, values().r2_id)
check("undo makes no second job of a name", #plugin:items() == 1 and values().r2_on == false)
reset()
plugin:add("a co wtorek")
plugin:done("a")
plugin:postpone("a", "dziś")
plugin:done("a")
v = values()
today.actions.toggle({}, v.r2_id)
today.actions.toggle({}, v.r1_id)
check("two undone, the older first: back on the first day", plugin:items()[1].day == 0 and values().r2_on == false)

reset()
env.kv.ready = nil
plugin._init({})
ev()
act.tidy(OPT, "on")
check("a ready job typed in", plugin:editing() == false and plugin:addReady("wyprowadzić psa codziennie rano") == "Dodano do gotowych: Wyprowadzić psa"
    and ev().q3_label == "Wyprowadzić psa" and ev().q3_sub == "codziennie · rano" and ev().tidy == false and #plugin:items() == 0)
check("typed again it changes", plugin:addReady("Wyprowadzić psa co sobotę") == "Zmieniono w gotowych: Wyprowadzić psa"
    and ev().q3_sub == "co sobotę" and ev().q4_on == false)
check("one date makes no ready job", plugin:addReady("choinka 24 grudnia") == false and plugin:addReady(" ") == false)
plugin._init({})
tile(3)
check("kept, added with a tap, open to rename", plugin:items()[1].label == "Wyprowadzić psa" and plugin:editing() == true)
tap("close", "close")
for i = 1, 21 do plugin:addReady("g" .. i) end
check("24 typed at most, the new one on the screen", plugin:addReady("g22") == false and plugin:addReady("g21 co wtorek") ~= false
    and ev().tilepage == "3/3" and ev().q8_label == "G21")
act.tiles(OPT, ev().turn)
check("the pages of tiles go round", ev().tilepage == "1/3")
reset()
env.kv.ready = nil
plugin._init({})
OPT = { ready = { "Odkurz w sobotę", "Pranie", "Czynsz co miesiąc 10." } }
local add = ev().q2_arg
act.tidy(OPT, "on")
act.ready(OPT, add)
check("a tile drawn to add adds", plugin:items()[1].label == "Pranie" and ev().editing)
tap("close", "close")
local del = ev().q2_arg
check("a tile taken off says so, once", act.ready(OPT, del) == "Usunięto z gotowych: Pranie" and act.ready(OPT, del) == nil
    and ev().q2_label == "Czynsz" and ev().q3_on == false)
act.tidy(OPT, "off")
plugin._init({})
tile(1)
tap("close", "close")
tile(2)
check("tiles keep their day over a restart", plugin:items()[2].day == 4 and plugin:items()[3].day == 19)
tap("close", "close")
env.kv.ready = nil
at(2026, 12, 22, 18)
reset()

--------------------------------------------------------------------------------
-- Everything from the phone: views, what is not understood, two of a name, undo
--------------------------------------------------------------------------------

plugin:submit("wyprowadzić psa codziennie rano")
plugin:submit("odkurzyć co sobota")
plugin:submit("wymienić filtr za 5 dni")
v = values()
check("a new job is shown where it is", v.view == "pozniej" and v.r1_label == "Odkurzyć" and v.r2_label == "Wymienić filtr" and v.tab2 == "Później · 2")
today.actions.view({}, "stale")
v = values()
check("the standing jobs", v.tab3 == "Stałe · 2" and v.r1_label == "Wyprowadzić psa" and v.r1_sub == "rano · codziennie" and v.r2_label == "Odkurzyć"
    and v.r3_on == false)
today.actions.toggle({}, v.r1_arg)
check("ticked there too", values().r1_sub == "jutro · rano · codziennie")
check("and shown as done", values().r1_kind == "done" and values().r1_arg:sub(1, 1) == "f")
today.actions.toggle({}, values().r1_arg)
check("a second tap there takes it back", values().r1_kind == "open" and plugin:items()[1].day == 0)
today.actions.toggle({}, values().r1_arg)
today.actions.view({}, "pozniej")
check("tomorrow's is not done today as well", today.actions.toggle({}, values().r1_arg) == "Już zrobione: Wyprowadzić psa. Następnym razem jutro"
    and plugin:items()[1].day == 1)
clock = clock + 60
today.actions.toggle({}, "999")
clock = clock + 60
check("a tap keeps the view", values().view == "pozniej")
today.actions.view({}, true)
check("a view that is not there", values().view == "pozniej")
clock = clock + 91
v = values()
check("the list goes back to today", v.view == "dzis" and v.r1_kind == "done" and v.r2_kind == "later")
today.actions.page({}, "inne:2")
today.actions.page({}, "")
check("a page that is not there", values().view == "dzis" and values().pages == "1 z 1")

reset()
for _, text in ipairs({ "tabletka 2 razy dziennie", "codziennie o 7 i 19 leki", "urlop od 5 do 10 stycznia", "raport 31 lutego",
    "w ostatni piątek miesiąca raport", "kino w sobotę albo niedzielę", "dentysta w piątek 16.01", "wizyta 15.1", "wizyta 31.04",
    "wizyta 15.01.2026", "urlop 5-10 stycznia", "przegląd w przyszłym roku", "leki codziennie rano i wieczorem",
    "szkło 5 stycznia i 19 stycznia", "leki o 7 i o 19", "wizyta 29.02", "krople co 2 godziny", "oddać książkę za kilka dni" }) do
    local ok, why = plugin:submit(text)
    check("not guessed: " .. text, ok == false and why:find("Nie rozumiem terminu") ~= nil and #plugin:items() == 0)
end
check("nor by voice, nor as a tile", env.callAction("add", { task = "raport 32 stycznia" }) == nil and plugin:addReady("tabletka 3 razy dziennie") == false)
check("nor postponed to", plugin:add("a") and plugin:postpone("a", "5 stycznia i 19 stycznia") == nil and plugin:remove("a") ~= nil)
plugin:submit("plan tygodnia: dzień tygodniu")
check("sent again it is a name", plugin:submit("plan tygodnia: dzień tygodniu") ~= false and #plugin:items() == 1)
for _, text in ipairs({ "dzieci mają lekcje", "obiad na tydzień", "Dzień Babci kwiaty", "zapłacić za prąd", "kupić od sąsiada jajka", "kupić 2 kg jabłek" }) do
    check("a plain name: " .. text, plugin:submit(text) ~= false)
end

reset()
plugin:add("dentysta 15 stycznia")
check("a second one of the name on another day", plugin:add("dentysta za tydzień").added and #plugin:items() == 2)
check("not on the same day, nor without one", plugin:add("dentysta 15 stycznia").added == false and plugin:add("dentysta").added == false
    and plugin:add("dentysta co wtorek").added == false)
check("remove does not choose", plugin:remove("dentysta") == nil and #plugin:items() == 2)
check("done takes the sooner", plugin:done("dentysta") ~= nil and plugin:items()[1].when == "15 stycznia 2027" and #plugin:items() == 1)
today.actions.view({}, "dzis")
today.actions.toggle({}, values().r1_id)
check("and undo brings it back beside the other", #plugin:items() == 2)

reset()
for _, x in ipairs({ "a", "b", "c" }) do plugin:add(x .. " codziennie") end
today.actions.view({}, "stale")
today.actions.toggle({}, values().r1_arg)
v = values()
check("a ticked standing job stays in its place", v.r1_label == "A" and v.r1_kind == "done" and v.r2_label == "B" and v.r3_label == "C")

at(2026, 12, 24)
reset()
plugin:add("dentysta 25 grudnia")
at(2026, 12, 27)
check("a late one does not block a new day", plugin:add("dentysta 15 stycznia").added)
at(2027, 12, 22)
check("29 February of the next year", one("wizyta 29.02") == "Wizyta @69")
at(2026, 12, 22, 18)

reset()
plugin:add("dentysta dziś")
plugin:add("dentysta jutro")
local first = values().r1_arg
today.actions.toggle({}, first)
plugin:postpone("dentysta", "dziś")
today.actions.toggle({}, values().r2_arg)
check("undo does not lose a job that met another of its name", #plugin:items() == 2 and values().r3_on == false)

reset()
plugin:add("pies codziennie")
today.actions.toggle({}, values().r1_arg)
local ticked = values().r1_arg
today.actions.edit({}, plugin:items()[1].id)
plugin:rename("kot")
remove()
remove()
today.actions.toggle({}, ticked)
act.undo(OPT, ev().undo)
check("two brought back are two jobs", #plugin:items() == 2 and plugin:items()[1].id ~= plugin:items()[2].id)

reset()
plugin:submit("umyć okna co miesiąc")
remove()
remove()
v = ev()
check("a deleted job can come back", v.undone == "Umyć okna" and act.undo(OPT, v.undo) == "Przywrócono: Umyć okna"
    and plugin:items()[1].rule == "co miesiąc" and ev().undo == "" and act.undo(OPT, v.undo) == nil and #plugin:items() == 1)
env.kv.ready = nil
plugin._init({})
act.tidy(OPT, "on")
tile(1)
v = ev()
check("so can a tile, in its place", v.q1_label ~= "Odkurz" and act.undo(OPT, v.undo) ~= nil and ev().q1_label == "Odkurz")
act.tidy(OPT, "off")
clock = clock + 181
check("nothing to take back later", ev().undo == "")
env.kv.ready = nil
at(2026, 12, 22, 18)
reset()

--------------------------------------------------------------------------------
-- The store
--------------------------------------------------------------------------------

plugin:add("jutro kot 7:30")
plugin:add("odkurz co sobota")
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
