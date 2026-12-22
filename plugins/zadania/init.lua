--[[
    Zadania for vclu: the household's jobs, one-off and repeating, kept in the plugin's KV store.
    Two dashboard widgets drawn as scenes, a text that is understood ("podlać kwiaty co niedziela"),
    actions for voice and agents, an API for modules. Needs no permissions.

        local zadania = Plugin.getPlugin("@vclu/zadania")

        Dashboard.new("zadania"):name("Zadania"):icon("check2-square"):poll(2)
          :section("Dziś", "check2-square")
            :input("nowe", "Co trzeba zrobić?", "plus-lg", function(text) return zadania:submit(text) end,
                { placeholder = "podlać kwiaty co niedziela" })
            :widget("zadania.dzis", "dzis", "Dziś")
            :widget("zadania.edytor", "edytor", "Zadanie")
        :build()

    The house adds and ticks off jobs itself:  zadania:add("Wyjmij pranie")  zadania:done("Wyjmij pranie")
]]

local plugin = Plugin:new("zadania", {
    name = "Zadania",
    version = "1.0.0",
    description = "Household jobs, one-off and repeating: dashboard widgets, voice and agent actions"
})
if type(plugin.widget) ~= "function" then
    error("@vclu/zadania needs vclu 1.15 or newer", 0)
end

local MAX_LABEL = 80    -- characters
local MAX_TASKS = 200
local MAX_READY = 8     -- tiles of ready jobs
local EDIT_IDLE = 180   -- seconds without a touch after which the editor closes

-- Changed in place, never reassigned: gopher-lua can lose a reassigned upvalue after a pcall
local tasks = {}        -- { id, label, due, anchor, every, n, days, dom, part, time }
local finished = {}     -- { id, day, at, task }: done today, with the task as it was, for undo
local state = { next = 1, edit = nil, editAt = 0, rename = false, sure = false,
    ownReady = false, tidy = false, tidyAt = 0 }
local ready = {}        -- { label, every, n, days, part, time }: the tiles once changed on the phone
local listeners = {}

local function clear(t)
    for i = #t, 1, -1 do t[i] = nil end
end

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end

--------------------------------------------------------------------------------
-- Days: whole numbers since 1970-01-01, so summer time never moves a date
--------------------------------------------------------------------------------

local function dayOf(y, m, d)
    if m <= 2 then y = y - 1 end
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local mp = (m + 9) % 12
    local doy = math.floor((153 * mp + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

local function civil(day)
    local z = day + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp < 10 and mp + 3 or mp - 9
    local y = yoe + era * 400
    if m <= 2 then y = y + 1 end
    return y, m, d
end

-- The house's day: os.date counts in the server's zone, often UTC
local function today()
    local t = datetime.now()
    return dayOf(t.year, t.month, t.day)
end

-- 1 Monday .. 7 Sunday (1970-01-01 was a Thursday)
local function weekday(day) return (day + 3) % 7 + 1 end
local function weekOf(day) return math.floor((day + 3) / 7) end

local function monthDays(y, m)
    local ny, nm = y, m + 1
    if nm > 12 then ny, nm = y + 1, 1 end
    return dayOf(ny, nm, 1) - dayOf(y, m, 1)
end

-- n months after day, on day-of-month dom (the month's last day when it is shorter)
local function addMonths(day, n, dom)
    local y, m, d = civil(day)
    local total = y * 12 + (m - 1) + n
    y, m = math.floor(total / 12), total % 12 + 1
    return dayOf(y, m, math.min(dom or d, monthDays(y, m)))
end

-- The first day after base that is weekday wd
local function nextWeekday(base, wd)
    return base + (wd - weekday(base) - 1) % 7 + 1
end

--------------------------------------------------------------------------------
-- Names of days, in Polish
--------------------------------------------------------------------------------

local WD_NAME = { "poniedziałek", "wtorek", "środa", "czwartek", "piątek", "sobota", "niedziela" }
local WD_ACC = { "poniedziałek", "wtorek", "środę", "czwartek", "piątek", "sobotę", "niedzielę" }
local WD_TITLE = { "Poniedziałek", "Wtorek", "Środa", "Czwartek", "Piątek", "Sobota", "Niedziela" }
local WD_SHORT = { "Pn", "Wt", "Śr", "Cz", "Pt", "So", "Nd" }
local MONTH_GEN = { "stycznia", "lutego", "marca", "kwietnia", "maja", "czerwca", "lipca", "sierpnia",
    "września", "października", "listopada", "grudnia" }

-- 1 sprawa, 2 sprawy, 5 spraw
local function plural(n, one, few, many)
    if n == 1 then return one end
    local d, h = n % 10, n % 100
    if d >= 2 and d <= 4 and (h < 12 or h > 14) then return few end
    return many
end

local function dayText(day)
    local diff = day - today()
    if diff == 0 then return "dziś" end
    if diff == 1 then return "jutro" end
    if diff == 2 then return "pojutrze" end
    if diff == -1 then return "od wczoraj" end
    if diff < 0 then return "od " .. -diff .. " dni" end
    if diff < 7 then return WD_NAME[weekday(day)] end
    local y, m, d = civil(day)
    local text = d .. " " .. MONTH_GEN[m]
    if y ~= civil(today()) then text = text .. " " .. y end
    return text
end

-- The same in a sentence: "w niedzielę", "we wtorek"
local function onDay(d) return (d == 2 and "we " or "w ") .. WD_ACC[d] end
local function dayWhen(day)
    local diff = day - today()
    if diff > 2 and diff < 7 then return onDay(weekday(day)) end
    return dayText(day)
end

local PART_TEXT = { rano = "rano", popoludniu = "po południu", wieczor = "wieczorem" }
local PART_ORDER = { rano = 8 * 60, popoludniu = 14 * 60, wieczor = 19 * 60 }

local function repeatText(t)
    local n = t.n or 1
    if t.every == "day" then
        return n == 1 and "codziennie" or ("co " .. n .. " dni")
    elseif t.every == "week" then
        local names = {}
        for i, d in ipairs(t.days) do names[i] = WD_ACC[d] end
        local list = table.concat(names, ", ", 1, math.max(1, #names - 1)) .. (#names > 1 and (" i " .. names[#names]) or "")
        if n == 1 then return #names == 7 and "codziennie" or ("co " .. list) end
        return "co " .. n .. " " .. plural(n, "tydzień", "tygodnie", "tygodni") .. ", " .. (t.days[1] == 2 and "we " or "w ") .. list
    elseif t.every == "month" then
        if n == 12 then return "co rok" end
        return n == 1 and "co miesiąc" or ("co " .. n .. " " .. plural(n, "miesiąc", "miesiące", "miesięcy"))
    end
end

local function hourText(t)
    if t.time then return t.time end
    return t.part and PART_TEXT[t.part] or nil
end

local function joined(...)
    local out = {}
    for i = 1, select("#", ...) do
        local p = select(i, ...)
        if p then out[#out + 1] = p end
    end
    return table.concat(out, " · ")
end

--------------------------------------------------------------------------------
-- Text: "podlać kwiaty co niedziela rano" -> what, when, how often
--------------------------------------------------------------------------------

local function cut(s, n)
    local chars = 0
    for i = 1, #s do
        local b = s:byte(i)
        if b < 128 or b >= 192 then
            chars = chars + 1
            if chars > n then return s:sub(1, i - 1) end
        end
    end
    return s
end

local function normalize(s)
    s = tostring(s or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return (cut(s, MAX_LABEL):gsub(" $", ""))
end

local FOLD = {
    ["ą"] = "a", ["ć"] = "c", ["ę"] = "e", ["ł"] = "l", ["ń"] = "n", ["ó"] = "o", ["ś"] = "s", ["ź"] = "z", ["ż"] = "z",
    ["Ą"] = "a", ["Ć"] = "c", ["Ę"] = "e", ["Ł"] = "l", ["Ń"] = "n", ["Ó"] = "o", ["Ś"] = "s", ["Ź"] = "z", ["Ż"] = "z",
}
local UPPER = { ["ą"] = "Ą", ["ć"] = "Ć", ["ę"] = "Ę", ["ł"] = "Ł", ["ń"] = "Ń", ["ó"] = "Ó", ["ś"] = "Ś", ["ź"] = "Ź", ["ż"] = "Ż" }

local function fold(s)
    return (tostring(s or ""):gsub("[\195\196\197][\128-\191]", FOLD):lower())
end

local function key(s) return fold(normalize(s)) end

local function capital(s)
    local two = s:sub(1, 2)
    if UPPER[two] then return UPPER[two] .. s:sub(3) end
    return s:sub(1, 1):upper() .. s:sub(2)
end

-- Every form a day is said in; plural ones ("w piątki") repeat every week
local DAY_WORD = {
    poniedzialek = 1, poniedzialku = 1, wtorek = 2, wtorku = 2, sroda = 3, srode = 3, srody = 3,
    czwartek = 4, czwartku = 4, piatek = 5, piatku = 5, sobota = 6, sobote = 6, soboty = 6,
    niedziela = 7, niedziele = 7, niedzieli = 7,
}
local DAYS_WORD = { poniedzialki = 1, wtorki = 2, srody = 3, czwartki = 4, piatki = 5, soboty = 6 }
local MONTH_WORD = {}
for i, m in ipairs(MONTH_GEN) do MONTH_WORD[fold(m)] = i end
local NUMBER = { dwa = 2, dwie = 2, drugi = 2, trzy = 3, trzeci = 3, cztery = 4, piec = 5, szesc = 6, siedem = 7,
    osiem = 8, dziewiec = 9, dziesiec = 10 }
local UNIT = {
    dzien = "day", dni = "day", tydzien = "week", tygodnie = "week", tygodni = "week",
    miesiac = "month", miesiace = "month", miesiecy = "month", rok = "year", roku = "year", lata = "year", lat = "year",
}
local EACH = { co = true, kazdy = true, kazda = true, kazde = true }

local function clock(w)
    local h, m = w:match("^(%d%d?)[:%.](%d%d)$")
    if not h then h, m = w:match("^(%d%d?)$"), "0" end
    if not h then return nil end
    h, m = tonumber(h), tonumber(m)
    if h < 24 and m < 60 then return string.format("%02d:%02d", h, m) end
end

local function insertDay(days, d)
    for _, x in ipairs(days) do
        if x == d then return end
    end
    days[#days + 1] = d
    table.sort(days)
end

-- One phrase at word i: how many words it takes, 0 when none; r collects the meaning
local function phrase(w, i, r)
    local a, b, c = w[i], w[i + 1] or "", w[i + 2] or ""
    local now = today()

    if a == "codziennie" then r.every, r.n = "day", 1 return 1 end
    if EACH[a] or a == "kazdego" then
        if DAY_WORD[b] then
            r.every, r.n, r.days = "week", 1, r.days or {}
            insertDay(r.days, DAY_WORD[b])
            local used = 2
            while w[i + used] == "i" and DAY_WORD[w[i + used + 1] or ""] do
                insertDay(r.days, DAY_WORD[w[i + used + 1]])
                used = used + 2
            end
            return used
        end
        local n, unit, used = 1, UNIT[b] or (b == "dnia" and "day"), 2
        if not unit then n, unit, used = tonumber(b) or NUMBER[b], UNIT[c], 3 end
        if unit and n and n >= 1 and n <= 365 and n % 1 == 0 then
            if unit == "year" then unit, n = "month", n * 12 end
            r.every, r.n = unit, n
            return used
        end
        return 0
    end

    if a == "dzis" or a == "dzisiaj" then r.due = now return 1 end
    if a == "jutro" then r.due = now + 1 return 1 end
    if a == "pojutrze" then r.due = now + 2 return 1 end
    if a == "rano" then r.part = "rano" return 1 end
    if a == "wieczorem" then r.part = "wieczor" return 1 end
    if a == "po" and b == "poludniu" then r.part = "popoludniu" return 2 end
    if a == "za" then
        local n, unit, used = 1, UNIT[b], 2
        if not unit then n, unit, used = tonumber(b) or NUMBER[b], UNIT[c], 3 end
        if unit and n and n >= 1 and n <= 365 and n % 1 == 0 then
            if unit == "day" then r.due = now + n
            elseif unit == "week" then r.due = now + 7 * n
            else r.due = addMonths(now, unit == "year" and 12 * n or n) end
            return used
        end
        return 0
    end
    if (a == "w" or a == "we") and DAYS_WORD[b] then
        r.every, r.n, r.days = "week", 1, r.days or {}
        insertDay(r.days, DAYS_WORD[b])
        local used = 2
        while w[i + used] == "i" and DAYS_WORD[w[i + used + 1] or ""] do
            insertDay(r.days, DAYS_WORD[w[i + used + 1]])
            used = used + 2
        end
        return used
    end
    if (a == "w" or a == "we" or a == "do" or a == "na") and DAY_WORD[b] then
        r.onDay = DAY_WORD[b]
        return 2
    end
    if a == "w" and b == "weekend" then r.onDay = 6 return 2 end
    if a == "o" and clock(b) then r.time = clock(b) return 2 end
    if a:match("^%d%d?:%d%d$") and clock(a) then r.time = clock(a) return 1 end
    local digits = a:match("^(%d%d?)$")
    local d = digits and tonumber(digits)
    if d and MONTH_WORD[b] then
        local y = civil(now)
        local m = MONTH_WORD[b]
        if d >= 1 and d <= monthDays(y, m) then
            r.due = dayOf(y, m, d)
            if r.due < now then r.due = addMonths(r.due, 12, d) end
            return 2
        end
    end
    return 0
end

-- How a spoken job begins: "przypomnij mi jutro, żeby...", "dodaj zadanie ..."
local function dropOpening(kept)
    local function first() return (fold(kept[1] or ""):gsub("[,%.!;:]+$", "")) end
    local function drop() table.remove(kept, 1) end
    if first() == "dodaj" and fold(kept[2] or ""):match("^zadani[ea]") then drop() drop() end
    if first() == "przypomnij" and #kept > 1 then
        drop()
        if first() == "mi" or first() == "nam" then drop() end
    end
    while #kept > 1 and (first() == "zeby" or first() == "ze" or first() == "trzeba") do drop() end
end

local function parse(text)
    local words, plain = {}, {}
    for raw in normalize(text):gmatch("%S+") do
        words[#words + 1] = raw
        plain[#plain + 1] = (fold(raw):gsub("[,%.!;]+$", ""))
    end
    local r, kept = {}, {}
    local i, afterDay = 1, false
    while i <= #words do
        local used = phrase(plain, i, r)
        if used > 0 then
            i = i + used
            afterDay = r.due ~= nil or r.onDay ~= nil
        elseif afterDay and i == #words and not r.time and clock(plain[i]) then
            r.time = clock(plain[i]) -- "jutro 15"
            i = i + 1
        else
            kept[#kept + 1] = words[i]
            i, afterDay = i + 1, false
        end
    end
    dropOpening(kept)
    local label = normalize(table.concat(kept, " ")):gsub("[,;%s]+$", "")
    if label == "" then return { label = capital(normalize(text)) } end -- only a date: it is the name
    r.label = capital(label)
    return r
end

--------------------------------------------------------------------------------
-- When a job is due
--------------------------------------------------------------------------------

local function hasDay(days, d)
    for _, x in ipairs(days or {}) do
        if x == d then return true end
    end
    return false
end

-- Sets the rule and the first day from what parse understood
local function schedule(t, r)
    local now = today()
    t.every, t.n, t.days, t.dom = r.every, r.every and r.n or nil, nil, nil
    if r.every == "week" then
        t.days = r.days or { r.onDay or weekday(r.due or now) }
    end
    if r.due then
        t.due = r.due
    elseif r.every == "week" then
        t.due = now
        while not hasDay(t.days, weekday(t.due)) do t.due = t.due + 1 end
    elseif r.onDay then
        t.due = nextWeekday(now - 1, r.onDay)
    elseif r.every == "month" then
        t.due = addMonths(now, r.n) -- "filtr co 3 miesiące": the first one in three months
    else
        t.due = now
    end
    if t.every == "month" then
        local _, _, d = civil(t.due)
        t.dom = d
    end
    t.anchor = t.due
    t.part, t.time = r.part, r.time
end

-- The next day of a repeating job done now; counted from its own day when done early
local function nextDue(t)
    local base = math.max(today(), t.due)
    if t.every == "day" then return base + t.n end
    if t.every == "week" then
        local day = base + 1
        for _ = 1, 7 * t.n + 7 do
            if hasDay(t.days, weekday(day)) and (weekOf(day) - weekOf(t.anchor)) % t.n == 0 then return day end
            day = day + 1
        end
        return base + 7 * t.n
    end
    local k = t.n
    local day = addMonths(t.anchor, k, t.dom)
    while day <= base do
        k = k + t.n
        day = addMonths(t.anchor, k, t.dom)
    end
    return day
end

--------------------------------------------------------------------------------
-- The tasks
--------------------------------------------------------------------------------

local function whole(v, lo, hi)
    v = tonumber(v)
    if v and v % 1 == 0 and v >= lo and v <= hi then return v end
end

-- A task read from the store, nil when it is not one
local function sane(it)
    if type(it) ~= "table" or it.id == nil or type(it.label) ~= "string" then return nil end
    local due = whole(it.due, 0, 100000)
    if not due then return nil end
    local t = { id = tostring(it.id), label = it.label, due = due, anchor = whole(it.anchor, 0, 100000) or due,
        part = PART_TEXT[it.part] and it.part or nil, time = type(it.time) == "string" and clock(it.time) or nil }
    local n = whole(it.n, 1, 4380)
    if it.every == "day" and n then
        t.every, t.n = "day", n
    elseif it.every == "week" and n and type(it.days) == "table" then
        t.days = {}
        for _, d in ipairs(it.days) do
            if whole(d, 1, 7) then insertDay(t.days, tonumber(d)) end
        end
        if #t.days > 0 then t.every, t.n = "week", n else t.days = nil end
    elseif it.every == "month" and n then
        local _, _, d = civil(t.anchor)
        t.every, t.n, t.dom = "month", n, whole(it.dom, 1, 31) or d
    end
    return t
end

local function restore()
    clear(tasks)
    clear(finished)
    local saved = plugin:kvGet("tasks", {})
    for _, it in ipairs(type(saved) == "table" and saved or {}) do
        local t = sane(it)
        if t then tasks[#tasks + 1] = t end
    end
    local done = plugin:kvGet("finished", {})
    for _, f in ipairs(type(done) == "table" and done or {}) do
        local t = type(f) == "table" and sane(f.task)
        if t and f.id ~= nil and tonumber(f.day) then
            finished[#finished + 1] = { id = tostring(f.id), day = tonumber(f.day), at = tostring(f.at or ""), task = t }
        end
    end
    clear(ready)
    local own = plugin:kvGet("ready", nil)
    state.ownReady = type(own) == "table"
    for _, it in ipairs(state.ownReady and own or {}) do
        local t = type(it) == "table" and #ready < MAX_READY and sane({ id = 0, due = 0, label = it.label, every = it.every,
            n = it.n, days = it.days, part = it.part, time = it.time })
        if t then ready[#ready + 1] = { label = t.label, every = t.every, n = t.n, days = t.days, part = t.part, time = t.time } end
    end
    state.next = whole(plugin:kvGet("nextId", 1), 1, 2 ^ 50) or 1
end

local function newId()
    local id = tostring(state.next)
    state.next = state.next + 1
    return id
end

-- Yesterday's done jobs go at midnight
local function prune()
    local now = today()
    for i = #finished, 1, -1 do
        if finished[i].day < now then table.remove(finished, i) end
    end
end

local function describe(t)
    return { id = t.id, label = t.label, day = t.due - today(), when = dayText(t.due),
        rule = repeatText(t), time = hourText(t) }
end

local function minutes(t)
    if t.time then
        local h, m = t.time:match("^(%d+):(%d+)$")
        return tonumber(h) * 60 + tonumber(m)
    end
    return t.part and PART_ORDER[t.part] or 0
end

local function sorted()
    local now, out = today(), {}
    for i, t in ipairs(tasks) do out[i] = t end
    table.sort(out, function(a, b)
        local da, db = math.max(a.due, now), math.max(b.due, now)
        if da ~= db then return da < db end
        local ma, mb = minutes(a), minutes(b)
        if ma ~= mb then return ma < mb end
        return tonumber(a.id) < tonumber(b.id)
    end)
    return out
end

local function changed()
    prune()
    plugin:kvSet("tasks", copy(tasks))
    plugin:kvSet("finished", copy(finished))
    plugin:kvSet("nextId", state.next)
    if #listeners == 0 then return end
    local list = plugin:items()
    for _, cb in ipairs(listeners) do
        local ok, err = pcall(cb, list)
        if not ok then plugin:log("warn", "onChange: " .. tostring(err)) end
    end
end

local function byId(id)
    for i, t in ipairs(tasks) do
        if t.id == tostring(id) then return t, i end
    end
end

local function byKey(k)
    for _, t in ipairs(tasks) do
        if key(t.label) == k then return t end
    end
end

-- Words two texts share, by their first four letters: "podlałem kwiaty" and "Podlej kwiaty" share one
local function shared(a, b)
    local stems, n = {}, 0
    for w in a:gmatch("%w+") do
        if #w >= 4 then stems[w:sub(1, 4)] = true end
    end
    for w in b:gmatch("%w+") do
        if #w >= 4 and stems[w:sub(1, 4)] then n = n + 1 end
    end
    return n
end

-- A task by what was said: the same name, else the only one starting with it, else the only one
-- having it, else the one sharing the most words with it
local function find(text)
    if type(text) ~= "string" or key(text) == "" then return nil, "podaj nazwę zadania" end
    local k = key(text)
    local exact = byKey(k)
    if exact then return exact end
    local starts, has = {}, {}
    for _, t in ipairs(tasks) do
        local at = key(t.label):find(k, 1, true)
        if at == 1 then starts[#starts + 1] = t end
        if at then has[#has + 1] = t end
    end
    local hits = #starts > 0 and starts or has
    if #hits == 0 then
        local best = 1
        for _, t in ipairs(tasks) do
            local n = shared(k, key(t.label))
            if n > best then best, hits = n, {} end
            if n == best then hits[#hits + 1] = t end
        end
    end
    if #hits == 1 then return hits[1] end
    if #hits == 0 then return nil, "nie ma zadania „" .. normalize(text) .. "”" end
    local names = {}
    for i, t in ipairs(hits) do names[i] = t.label end
    return nil, "„" .. normalize(text) .. "” pasuje do kilku: " .. table.concat(names, ", ")
end

local function openEditor(id)
    state.edit, state.editAt, state.rename, state.sure = id, os.time(), false, false
end

local function closeEditor()
    state.edit, state.rename, state.sure = nil, false, false
end

-- The task in the editor, nil when none; it closes by itself after a while
local function edited()
    if not state.edit then return nil end
    local t = byId(state.edit)
    if not t or os.time() - state.editAt > EDIT_IDLE then
        closeEditor()
        return nil
    end
    return t
end

local function said(t)
    local rule = repeatText(t)
    local when = dayWhen(t.due)
    local hour = hourText(t)
    if hour then when = when .. (t.time and " o " or " ") .. hour end
    return t.label .. ", " .. (rule and (rule .. ", najbliżej " .. when) or when)
end

local addNew

--- Add a job from a text: "podlać kwiaty co niedziela", "dentysta jutro o 15", "filtr co 3 miesiące".
-- Without a day it is for today. A job of the same name is not added twice.
-- @return table { id, added, text } or nil, error
function plugin:add(text)
    if type(text) ~= "string" or normalize(text) == "" then return nil, "podaj, co trzeba zrobić" end
    local r = parse(text)
    return addNew(r.label, r)
end

-- A job named label, set as r (from parse or a tile)
function addNew(label, r)
    local t = byKey(key(label))
    if t then return { id = t.id, added = false, text = "Już jest: " .. said(t) .. "." } end
    if #tasks >= MAX_TASKS then return nil, "za dużo zadań (" .. MAX_TASKS .. ")" end
    t = { id = newId(), label = label }
    schedule(t, copy(r))
    tasks[#tasks + 1] = t
    changed()
    return { id = t.id, added = true, text = "Dodano: " .. said(t) .. "." }
end

local function complete(t)
    local _, i = byId(t.id)
    prune()
    finished[#finished + 1] = { id = newId(), day = today(), at = datetime.now().time:sub(1, 5), task = copy(t) }
    if t.every then
        t.due = nextDue(t)
        t.anchor = t.due
    else
        table.remove(tasks, i)
    end
    if state.edit == t.id then closeEditor() end
    changed()
end

--- Tick a job off, by name; a repeating one comes back on its next day.
-- @return table { done, text } or nil, error
function plugin:done(text)
    local t, err = find(text)
    if not t then return nil, err end
    complete(t)
    return { done = t.label, text = "Zrobione: " .. t.label .. (t.every and (". Następnym razem " .. dayWhen(t.due)) or "") .. "." }
end

-- Takes back a job done today
local function undo(id)
    for i, f in ipairs(finished) do
        if f.id == tostring(id) then
            local _, at = byId(f.task.id)
            if at then tasks[at] = copy(f.task) else tasks[#tasks + 1] = copy(f.task) end
            table.remove(finished, i)
            changed()
            return true
        end
    end
    return false
end

--- Put a job off: to a day said as in add ("jutro", "w sobotę", "za 3 dni"), tomorrow without one.
-- @return table { text } or nil, error
function plugin:postpone(text, to)
    local t, err = find(text)
    if not t then return nil, err end
    local r = {}
    if type(to) == "string" and normalize(to) ~= "" then
        r = parse("x " .. to)
        if DAY_WORD[fold(normalize(to))] then r = { onDay = DAY_WORD[fold(normalize(to))] } end
        if not (r.due or r.onDay) then return nil, "nie wiem, na kiedy: „" .. normalize(to) .. "”" end
    end
    t.due = r.due or (r.onDay and nextWeekday(today(), r.onDay)) or math.max(today(), t.due) + 1
    if r.part or r.time then t.part, t.time = r.part, r.time end
    changed()
    return { text = "Odłożone: " .. t.label .. ", " .. dayWhen(t.due) .. "." }
end

--- Remove a job for good, a repeating one with all its days.
-- @return table { removed, text } or nil, error
function plugin:remove(text)
    local t, err = find(text)
    if not t then return nil, err end
    local _, i = byId(t.id)
    table.remove(tasks, i)
    changed()
    return { removed = t.label, text = "Usunięto: " .. t.label .. "." }
end

--- Every job, the soonest first: { id, label, day (0 today, 1 tomorrow, -1 yesterday), when, rule, time }
function plugin:items()
    local out = {}
    for i, t in ipairs(sorted()) do out[i] = describe(t) end
    return out
end

--- What is left for today, late jobs included: { items, count, text }
function plugin:pending()
    local now, list, names = today(), {}, {}
    for _, t in ipairs(sorted()) do
        if t.due <= now then
            list[#list + 1] = describe(t)
            names[#names + 1] = t.label .. (hourText(t) and (" " .. (t.time and "o " or "") .. hourText(t)) or "")
        end
    end
    return { items = list, count = #list,
        text = #list == 0 and "Na dziś wszystko zrobione." or ("Na dziś (" .. #list .. "): " .. table.concat(names, ", ") .. ".") }
end

--- cb(items) after every change, items as from plugin:items(). Returns a function that unsubscribes.
function plugin:onChange(cb)
    if type(cb) ~= "function" then error("onChange(fn): fn is a function", 2) end
    listeners[#listeners + 1] = cb
    return function()
        for i, c in ipairs(listeners) do
            if c == cb then table.remove(listeners, i) return end
        end
    end
end

--- What the dashboard's text field sends: a new job, opened in the editor so what was understood
-- can be corrected; after "Zmień nazwę" the edited job's new name.
-- @return string the toast, or false, error
function plugin:submit(text)
    if type(text) ~= "string" or normalize(text) == "" then return false, "Wpisz, co trzeba zrobić" end
    local t = edited()
    if t and state.rename then
        local label = capital(normalize(text))
        local other = byKey(key(label))
        if other and other ~= t then return false, "Jest już zadanie „" .. other.label .. "”" end
        t.label = label
        openEditor(t.id)
        changed()
        return "Nowa nazwa: " .. label
    end
    local r, err = plugin:add(text)
    if not r then return false, err end
    openEditor(r.id)
    return r.text
end

--------------------------------------------------------------------------------
-- Actions for agents and voice (declared in plugin.json)
--------------------------------------------------------------------------------

plugin:action("add", function(p) return plugin:add(p.task) end)
plugin:action("done", function(p) return plugin:done(p.task) end)
plugin:action("postpone", function(p) return plugin:postpone(p.task, p.to) end)
plugin:action("remove", function(p) return plugin:remove(p.task) end)
plugin:action("list", function()
    local r = plugin:pending()
    r.later = {}
    for _, it in ipairs(plugin:items()) do
        if it.day > 0 and #r.later < 20 then r.later[#r.later + 1] = it end
    end
    return r
end)

--------------------------------------------------------------------------------
-- Drawing: theme tokens only, so light, dark and theme packs fit
--------------------------------------------------------------------------------

local W, PAD = 400, 14
local CHECK = "M-6 0.5 L-2 5 L6.5 -4.5"

local function pick(name, when, a, b, tween)
    return Draw.bind(name, { map = { [when] = a, ["else"] = b }, tween = tween })
end

-- A pill sending action with arg, lit while variable name is when
local function chip(s, c)
    local ink, state_ = "$text", nil
    local g
    if c.name then
        ink = pick(c.name, c.when, "$onAccent", "$text", 150)
        state_ = pick(c.name, c.when, true, false)
    end
    g = s:group{ x = c.x, y = c.y, press = 0.94,
        tap = { action = c.action, arg = c.arg, label = c.label or c.text, state = state_, area = { 0, -3, c.w, c.h + 6 } } }
    g:rect{ w = c.w, h = c.h, r = c.h / 2, fill = c.fill or "$raised" }
    if c.name then g:rect{ w = c.w, h = c.h, r = c.h / 2, fill = pick(c.name, c.when, "$accent", "$accent/00", 150) } end
    g:text{ x = c.w / 2, y = c.h / 2, text = c.text, size = c.size or 13, weight = 600, fill = c.ink or ink, maxW = c.w - 10 }
end

-- list = { { text, arg, label }, ... } across the width
local function chips(s, y, h, list, c)
    local gap = 6
    local w = (W - 2 * PAD - gap * (#list - 1)) / #list
    for i, it in ipairs(list) do
        chip(s, { x = PAD + (i - 1) * (w + gap), y = y, w = w, h = h, text = it[1], arg = it[2], label = it[3],
            action = c.action, name = c.names and c.names[i] or c.name, when = c.names and true or it[2], size = c.size })
    end
end

--------------------------------------------------------------------------------
-- zadania.dzis: today's jobs as cards, then what is done, then what comes
--------------------------------------------------------------------------------

local ROW, TOP = 58, 74

local function drawToday(s, o)
    local rows = o.rows
    if rows % 1 ~= 0 or rows < 3 or rows > 12 then error("rows is a whole number from 3 to 12", 0) end
    local H = TOP + rows * ROW + 24
    s:size(W, H)

    s:text{ x = PAD, y = 25, text = Draw.bind("date"), size = 19, weight = 700, align = "left", maxW = 300 }
    s:text{ x = PAD, y = 49, text = Draw.bind("sum"), size = 13, align = "left", maxW = 300,
        fill = pick("clear", true, "$ok", "$text2", 300) }
    -- how much of today is done
    local ring = s:group{ x = W - 38, y = 36 }
    ring:ellipse{ rx = 20, ry = 20, stroke = "$dim", sw = 5 }
    ring:ellipse{ rx = 20, ry = 20, arc = { 0, Draw.bind("part", { range = { 0, 1 }, to = { 0, 360 }, tween = 500 }) },
        stroke = pick("clear", true, "$ok", "$accent", 300), sw = 5, cap = "round", show = Draw.bind("any") }
    ring:text{ text = Draw.bind("left", { format = "%d" }), size = 15, weight = 700, show = pick("clear", true, false, true) }
    ring:path{ d = CHECK, stroke = "$ok", sw = 3, cap = "round", show = Draw.bind("clear") }

    -- nothing at all: a calm picture instead of an empty tile
    local none = s:group{ x = W / 2, y = TOP + rows * ROW / 2 - 14, show = Draw.bind("none") }
    none:group{ behave = { type = "pulse", scale = { 1, 1.08 }, period = 3 } }
        :ellipse{ rx = 34, ry = 34, fill = "$ok/22" }
    none:group{ scale = 2.2 }:path{ d = CHECK, stroke = "$ok", sw = 2.4, cap = "round" }
    none:text{ y = 56, text = "Nic do zrobienia", size = 16, weight = 600 }
    none:text{ y = 78, text = "Wpisz zadanie albo wybierz gotowe", size = 12, fill = "$text2" }

    for i = 1, rows do
        local k = "r" .. i .. "_"
        local g = s:group{ x = PAD, y = TOP + (i - 1) * ROW, show = Draw.bind(k .. "on") }
        local w = W - 2 * PAD
        g:rect{ w = w, h = ROW - 8, r = 13, fill = "$surface2", stroke = pick(k .. "sel", true, "$accent", "$border", 150), sw = 1 }
        g:rect{ w = w, h = ROW - 8, r = 13, fill = "$warn/18", show = pick(k .. "kind", "late", true, false) }
        -- the name: opens the editor
        g:group{ show = Draw.bind(k .. "open"), tap = { action = "edit", arg = Draw.bind(k .. "id"),
            label = Draw.bind(k .. "label", { format = "Zmień: %s" }), area = { 50, 0, w - 130, ROW - 8 } } }
        g:text{ x = 54, y = 18, text = Draw.bind(k .. "label"), size = 15, weight = 600, align = "left", maxW = w - 142,
            fill = pick(k .. "kind", "done", "$text2", "$text", 200) }
        g:text{ x = 54, y = 36, text = Draw.bind(k .. "sub"), size = 11.5, align = "left", maxW = w - 142,
            fill = pick(k .. "kind", "late", "$warn", "$text2") }
        -- the circle: done, and back
        local c = g:group{ x = 26, y = (ROW - 8) / 2, press = 0.85, tap = { action = "toggle", arg = Draw.bind(k .. "id"),
            label = Draw.bind(k .. "label", { format = "Zrobione: %s" }), state = pick(k .. "kind", "done", true, false),
            area = { -26, -25, 50, 50 } } }
        c:ellipse{ rx = 13, ry = 13, fill = pick(k .. "kind", "done", "$ok", "$ok/00", 250), sw = 2,
            stroke = Draw.bind(k .. "kind", { map = { done = "$ok", late = "$warn", later = "$text2/88", ["else"] = "$accent" }, tween = 250 }) }
        c:path{ d = CHECK, stroke = "$onAccent", sw = 2.6, cap = "round", show = pick(k .. "kind", "done", true, false) }
        -- today's and late jobs can wait until tomorrow
        local p = g:group{ x = w - 76, y = 10, press = 0.92, show = Draw.bind(k .. "wait"), tap = { action = "tomorrow",
            arg = Draw.bind(k .. "id"), label = Draw.bind(k .. "label", { format = "Odłóż na jutro: %s" }), area = { -2, -10, 78, ROW - 8 } } }
        p:rect{ w = 66, h = 30, r = 15, fill = "$raised" }
        p:text{ x = 28, y = 15, text = "Jutro", size = 12, weight = 600 }
        p:path{ d = "M51 11 L55 15 L51 19", stroke = "$text2", sw = 1.8, cap = "round" }
    end
    s:text{ x = W / 2, y = H - 14, text = Draw.bind("more"), size = 12, fill = "$text2" }
end

local function todayValues(o)
    prune()
    local now, list = today(), sorted()
    local _, m, d = civil(now)
    local rows, later, left = {}, {}, 0
    for _, t in ipairs(list) do
        local late = t.due < now
        if t.due <= now then
            left = left + 1
            rows[#rows + 1] = { id = t.id, label = t.label, kind = late and "late" or "open", wait = true, open = true,
                sub = joined(late and dayText(t.due) or nil, hourText(t), repeatText(t)) }
        else
            later[#later + 1] = { id = t.id, label = t.label, kind = "later", open = true,
                sub = joined(dayText(t.due), hourText(t), repeatText(t)) }
        end
    end
    for i = #finished, 1, -1 do
        local f = finished[i]
        rows[#rows + 1] = { id = "f" .. f.id, label = f.task.label, kind = "done", sub = "zrobione " .. f.at }
    end
    for _, r in ipairs(later) do rows[#rows + 1] = r end

    local total = left + #finished
    local v = {
        date = WD_TITLE[weekday(now)] .. ", " .. d .. " " .. MONTH_GEN[m],
        left = left, any = #finished > 0, clear = left == 0, none = #rows == 0,
        part = total > 0 and #finished / total or 0,
        sum = left == 0 and "Na dziś wszystko"
            or (plural(left, "Została ", "Zostały ", "Zostało ") .. left .. " " .. plural(left, "sprawa", "sprawy", "spraw")),
        more = "",
    }
    local e = edited()
    for i = 1, o.rows do
        local k, r = "r" .. i .. "_", rows[i]
        v[k .. "on"] = r ~= nil
        if r then
            v[k .. "id"], v[k .. "label"], v[k .. "kind"] = r.id, r.label, r.kind
            v[k .. "sub"] = r.sub ~= "" and r.sub or "dziś"
            v[k .. "open"], v[k .. "wait"] = r.open == true, r.wait == true
            v[k .. "sel"] = e ~= nil and e.id == r.id
        end
    end
    local hidden = #rows - o.rows
    if hidden > 0 then v.more = "i jeszcze " .. hidden end
    return v
end

plugin:widget("dzis", {
    options = { rows = { type = "number", default = 6 } },
    draw = drawToday,
    values = todayValues,
    actions = {
        toggle = function(_, id)
            local fin = type(id) == "string" and id:match("^f(%d+)$")
            if fin then
                undo(fin)
                return
            end
            local t = byId(id)
            if t then complete(t) end -- gone meanwhile: the next poll shows it
        end,
        edit = function(_, id)
            if byId(id) then openEditor(tostring(id)) end
        end,
        tomorrow = function(_, id)
            local t = byId(id)
            if not t or t.due > today() then return end
            t.due = today() + 1
            changed()
        end,
    },
    strings = { en = {
        ["Nic do zrobienia"] = "Nothing to do",
        ["Wpisz zadanie albo wybierz gotowe"] = "Type a job or pick a ready one",
        ["Jutro"] = "Tomorrow",
        ["Zmień: %s"] = "Edit: %s",
        ["Zrobione: %s"] = "Done: %s",
        ["Odłóż na jutro: %s"] = "Put off to tomorrow: %s",
    } },
})

--------------------------------------------------------------------------------
-- zadania.edytor: ready jobs to tap; with a job open, blocks to set it
--------------------------------------------------------------------------------

local READY = { "Podlej kwiaty co niedziela", "Wystaw śmieci co środa wieczorem", "Odkurz co sobota",
    "Zmień pościel co 2 tygodnie", "Wstaw pranie", "Zrób zakupy", "Umyj łazienkę co sobota", "Wymień filtr co 3 miesiące" }

-- The tiles: the ones kept from the phone, until then the option's texts
local function tiles(o)
    if state.ownReady then return ready end
    local out = {}
    for i, text in ipairs(o.ready) do
        local r = parse(text)
        out[i] = { label = r.label, every = r.every, n = r.n, days = r.days, part = r.part, time = r.time,
            onDay = r.onDay }
    end
    return out
end

local function keepTiles(list)
    local own = copy(list)
    clear(ready)
    for i, t in ipairs(own) do ready[i] = t end
    state.ownReady = true
    plugin:kvSet("ready", copy(ready))
end

-- The tile of the same name as job t and whether it is set the same
local function tileOf(list, t)
    for i, q in ipairs(list) do
        if key(q.label) == key(t.label) then
            local same = q.every == t.every and (q.n or 1) == (t.n or 1) and q.part == t.part and q.time == t.time
                and table.concat(q.days or t.days or {}, ",") == table.concat(t.days or {}, ",")
            return i, same
        end
    end
end

local function tidying()
    if state.tidy and os.time() - state.tidyAt > EDIT_IDLE then state.tidy = false end
    return state.tidy
end

local function drawEditor(s, o)
    if #o.ready < 1 or #o.ready > MAX_READY then error("ready is a list of 1 to " .. MAX_READY .. " texts", 0) end
    for i, text in ipairs(o.ready) do
        if type(text) ~= "string" or normalize(text) == "" then error("ready[" .. i .. "] is a text, as typed in the field", 0) end
    end
    s:size(W, 344)

    local idle = s:group{ show = pick("editing", true, false, true) }
    idle:text{ x = PAD, y = 24, text = "Gotowe zadania", size = 17, weight = 700, align = "left" }
    idle:text{ x = PAD, y = 45, text = pick("tidy", true, "Dotknij, żeby usunąć z gotowych", "Dotknij, żeby dodać"), size = 12,
        fill = pick("tidy", true, "$danger", "$text2"), align = "left" }
    chip(idle, { x = W - PAD - 84, y = 14, w = 84, h = 30, action = "tidy", text = pick("tidy", true, "Koniec", "Zmień"),
        label = "Zmień gotowe zadania", name = "tidy", when = true, size = 12 })
    idle:text{ x = W / 2, y = 180, text = "Otwórz zadanie i dotknij „Do gotowych”", size = 13, fill = "$text2",
        show = Draw.bind("noready") }
    local cw = (W - 2 * PAD - 8) / 2
    for i = 1, MAX_READY do
        local k = "q" .. i .. "_"
        local g = idle:group{ x = PAD + ((i - 1) % 2) * (cw + 8), y = 64 + math.floor((i - 1) / 2) * 66, press = 0.96,
            show = Draw.bind(k .. "on"), tap = { action = "ready", arg = i, label = Draw.bind(k .. "say"), area = { 0, 0, cw, 58 } } }
        g:rect{ w = cw, h = 58, r = 13, fill = "$surface2", stroke = pick("tidy", true, "$danger/88", "$border"), sw = 1 }
        g:text{ x = 14, y = 21, text = Draw.bind(k .. "label"), size = 14, weight = 600, align = "left", maxW = cw - 44 }
        g:text{ x = 14, y = 40, text = Draw.bind(k .. "sub"), size = 11, fill = "$text2", align = "left", maxW = cw - 44 }
        g:group{ x = cw - 19, y = 29, show = pick("tidy", true, false, true) }
            :path{ d = "M-6 0 H6 M0 -6 V6", stroke = "$accent", sw = 2.4, cap = "round" }
        g:group{ x = cw - 19, y = 29, show = Draw.bind("tidy") }
            :path{ d = "M-5 -5 L5 5 M5 -5 L-5 5", stroke = "$danger", sw = 2.4, cap = "round" }
    end

    local e = s:group{ show = Draw.bind("editing") }
    e:text{ x = PAD, y = 24, text = Draw.bind("label"), size = 18, weight = 700, align = "left", maxW = 244 }
    chip(e, { x = W - PAD - 116, y = 10, w = 116, h = 30, action = "keep", name = "kept", when = "same", size = 12,
        text = Draw.bind("kept", { map = { same = "W gotowych", other = "Zapisz zmianę", ["else"] = "Do gotowych" } }) })
    e:text{ x = PAD, y = 47, text = Draw.bind("sum"), size = 13, fill = "$accent", align = "left", maxW = W - 2 * PAD }

    local function title(y, text)
        e:text{ x = PAD, y = y, text = text, size = 10.5, weight = 600, fill = "$text2", align = "left" }
    end
    title(72, "KIEDY")
    chips(e, 82, 32, { { "Dziś", "today" }, { "Jutro", "tomorrow" }, { "Weekend", "weekend" }, { "Za tydzień", "week" } },
        { action = "when", name = "when" })
    title(130, "POWTARZAJ")
    chips(e, 140, 32, { { "Raz", "once" }, { "Codziennie", "day" }, { "Co tydzień", "week" }, { "Co miesiąc", "month" } },
        { action = "rep", name = "rep" })
    title(188, "DZIEŃ")
    local days = {}
    for i = 1, 7 do days[i] = { WD_SHORT[i], i, WD_TITLE[i] } end
    chips(e, 198, 32, days, { action = "day", names = { "d1", "d2", "d3", "d4", "d5", "d6", "d7" } })
    title(246, "PORA")
    chips(e, 256, 32, { { "Dowolna", "any" }, { "Rano", "rano" }, { "Po południu", "popoludniu" }, { "Wieczór", "wieczor" } },
        { action = "hour", name = "hour" })

    chip(e, { x = PAD, y = 298, w = 96, h = 32, action = "remove", label = "Usuń zadanie", text = pick("sure", true, "Na pewno?", "Usuń"),
        fill = "$danger/22", ink = "$danger" })
    chip(e, { x = PAD + 102, y = 298, w = 128, h = 32, action = "rename", text = "Zmień nazwę", name = "rename", when = true })
    chip(e, { x = PAD + 236, y = 298, w = W - 2 * PAD - 236, h = 32, action = "close", text = "Gotowe", fill = "$accent", ink = "$onAccent" })
end

local function editorValues(o)
    local t = edited()
    local list = tiles(o)
    if not t then
        local v = { editing = false, tidy = tidying(), noready = #list == 0 }
        for i = 1, MAX_READY do
            local k, q = "q" .. i .. "_", list[i]
            v[k .. "on"] = q ~= nil
            if q then
                local rule = repeatText({ every = q.every, n = q.n, days = q.days or { 1 } }) or "raz"
                if q.every == "week" and not q.days then rule = rule:gsub(",.*$", "") end -- its day is the day of the tap
                v[k .. "label"], v[k .. "sub"] = q.label, joined(rule, hourText(q))
                v[k .. "say"] = (v.tidy and "Usuń z gotowych: " or "Dodaj: ") .. q.label
            end
        end
        return v
    end
    local at, same = tileOf(list, t)
    local diff = t.due - today()
    local v = { editing = true, label = t.label, sure = state.sure, rename = state.rename,
        kept = at and (same and "same" or "other") or "no" }
    v.sum = state.rename and "Wpisz nową nazwę w polu tekstowym"
        or joined(dayText(t.due), hourText(t), repeatText(t))
    v.when = (diff <= 0 and "today") or (diff == 1 and "tomorrow") or (diff == 7 and "week")
        or (diff < 7 and weekday(t.due) == 6 and "weekend") or ""
    v.rep = (not t.every and "once") or (t.n == 1 and t.every) or ""
    for i = 1, 7 do
        if t.every == "week" then v["d" .. i] = hasDay(t.days, i) else v["d" .. i] = weekday(t.due) == i end
    end
    v.hour = (t.time and "") or t.part or "any"
    return v
end

-- A change to the open job; nothing happens when it closed meanwhile
local function edit(fn)
    return function(_, value)
        local t = edited()
        if not t then return end
        state.editAt, state.sure, state.rename = os.time(), false, false
        fn(t, value)
        if t.every == "month" then
            local _, _, d = civil(t.due)
            t.dom = d
        end
        t.anchor = t.due
        changed()
    end
end

plugin:widget("edytor", {
    options = { ready = { type = "list", default = READY } },
    draw = drawEditor,
    values = editorValues,
    actions = {
        ready = function(o, i)
            local list = tiles(o)
            local q = list[i]
            if not q then return end
            if tidying() then
                table.remove(list, i)
                keepTiles(list)
                state.tidyAt = os.time()
                return
            end
            local t, err = addNew(q.label, q)
            if not t then return err end
            openEditor(t.id)
            return t.text
        end,
        tidy = function()
            state.tidy, state.tidyAt = not tidying(), os.time()
        end,
        -- the open job as a tile: added, changed to how it is set now, or taken off
        keep = function(o)
            local t = edited()
            if not t then return end
            state.editAt, state.sure = os.time(), false
            local list = tiles(o)
            local at, same = tileOf(list, t)
            if at and same then
                table.remove(list, at)
                keepTiles(list)
                return "Usunięto z gotowych"
            end
            if not at and #list >= MAX_READY then return "Jest już " .. MAX_READY .. " gotowych. Najpierw usuń któreś przez „Zmień”" end
            list[at or #list + 1] = { label = t.label, every = t.every, n = t.n, days = t.days, part = t.part, time = t.time }
            keepTiles(list)
            return at and "Zmieniono w gotowych" or "Dodano do gotowych"
        end,
        when = edit(function(t, w)
            local now = today()
            t.due = (w == "tomorrow" and now + 1) or (w == "weekend" and nextWeekday(now - 1, 6)) or (w == "week" and now + 7) or now
            if t.every == "week" and #t.days == 1 then t.days = { weekday(t.due) } end
        end),
        rep = edit(function(t, r)
            t.every, t.n, t.days, t.dom = nil, nil, nil, nil
            if r == "once" then return end
            t.every, t.n = r, 1
            if r == "week" then t.days = { weekday(t.due) } end
        end),
        -- with a weekly job days are switched on and off, otherwise the next such day is picked
        day = edit(function(t, d)
            if t.every ~= "week" then
                t.due = nextWeekday(today() - 1, d)
                return
            end
            local days = {}
            for _, x in ipairs(t.days) do
                if x ~= d then days[#days + 1] = x end
            end
            if #days == #t.days then insertDay(days, d) end
            if #days == 0 then return end -- the last one stays
            t.days = days
            t.due = today()
            while not hasDay(days, weekday(t.due)) do t.due = t.due + 1 end
        end),
        hour = edit(function(t, h)
            t.part, t.time = PART_TEXT[h] and h or nil, nil
        end),
        remove = function()
            local t = edited()
            if not t then return end
            if not state.sure then
                state.sure, state.editAt = true, os.time()
                return
            end
            local _, i = byId(t.id)
            table.remove(tasks, i)
            closeEditor()
            changed()
            return "Usunięto: " .. t.label
        end,
        rename = function()
            if not edited() then return end
            state.rename, state.sure, state.editAt = not state.rename, false, os.time()
        end,
        close = function() closeEditor() end,
    },
    strings = { en = {
        ["Gotowe zadania"] = "Ready jobs", ["Dotknij, żeby usunąć z gotowych"] = "Tap to take off", ["Zmień"] = "Change", ["Koniec"] = "Finish",
        ["Zmień gotowe zadania"] = "Change the ready jobs", ["Otwórz zadanie i dotknij „Do gotowych”"] = "Open a job and tap \"Keep ready\"",
        ["Do gotowych"] = "Keep ready", ["W gotowych"] = "Kept ready", ["Zapisz zmianę"] = "Save change", ["Dotknij, żeby dodać"] = "Tap to add",
        ["KIEDY"] = "WHEN", ["Dziś"] = "Today", ["Jutro"] = "Tomorrow", ["Weekend"] = "Weekend", ["Za tydzień"] = "In a week",
        ["POWTARZAJ"] = "REPEAT", ["Raz"] = "Once", ["Codziennie"] = "Daily", ["Co tydzień"] = "Weekly", ["Co miesiąc"] = "Monthly",
        ["DZIEŃ"] = "DAY", ["Pn"] = "Mo", ["Wt"] = "Tu", ["Śr"] = "We", ["Cz"] = "Th", ["Pt"] = "Fr", ["So"] = "Sa", ["Nd"] = "Su",
        ["Poniedziałek"] = "Monday", ["Wtorek"] = "Tuesday", ["Środa"] = "Wednesday", ["Czwartek"] = "Thursday",
        ["Piątek"] = "Friday", ["Sobota"] = "Saturday", ["Niedziela"] = "Sunday",
        ["PORA"] = "TIME", ["Dowolna"] = "Any", ["Rano"] = "Morning", ["Po południu"] = "Afternoon", ["Wieczór"] = "Evening",
        ["Usuń"] = "Delete", ["Usuń zadanie"] = "Delete the job", ["Na pewno?"] = "Sure?", ["Zmień nazwę"] = "Rename", ["Gotowe"] = "Done",
    } },
})

plugin:onInit(function()
    restore() -- plugins start before modules/init.lua sets the house's zone: nothing here asks for the day
    plugin:log("info", #tasks .. " tasks")
end)

plugin:onCleanup(function()
    clear(listeners)
end)

return plugin
