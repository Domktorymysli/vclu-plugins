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
            :input("gotowe", "Nowe gotowe zadanie", "plus-lg", function(text) return zadania:addReady(text) end,
                { placeholder = "wyprowadzić psa codziennie rano", visible = function() return not zadania:editing() end })
            :input("nazwa", "Nowa nazwa zadania", "pencil", function(text) return zadania:rename(text) end,
                { visible = function() return zadania:editing() end })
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
local MAX_TEXT = 300    -- characters read from a sentence
local MAX_TASKS = 200
local MAX_READY = 24    -- tiles of ready jobs
local TILES = 8         -- of them on one page
local EDIT_IDLE = 180   -- seconds without a touch after which the editor closes
local VIEW_IDLE = 90    -- and the list goes back to today: the view is one for every screen

-- Changed in place, never reassigned: gopher-lua can lose a reassigned upvalue after a pcall
local tasks = {}        -- { id, label, due, anchor, every, n, days, dom, part, time }
local finished = {}     -- { id, day, at, task, after }: done today, the task as it was and its next day
local state = { next = 1, edit = nil, editAt = 0, sure = nil,
    ownReady = false, tidy = false, tidyAt = 0, view = "dzis", page = 1, viewAt = 0, tilePage = 1,
    gone = nil, unclear = nil }
local ready = {}        -- { label, every, n, days, dom, onDay, part, time }: the tiles once changed on the phone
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

local function normalize(s, max)
    s = tostring(s or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return (cut(s, max or MAX_LABEL):gsub(" $", ""))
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
    local b = s:byte(1)
    if b and b >= 97 and b <= 122 then return s:sub(1, 1):upper() .. s:sub(2) end
    return s -- upper() of half a letter breaks it in gopher-lua ("Śmieci")
end

-- Every form a day is said in; plural ones ("w piątki") repeat every week
local DAY_WORD = {
    poniedzialek = 1, poniedzialku = 1, wtorek = 2, wtorku = 2, sroda = 3, srode = 3, srody = 3,
    czwartek = 4, czwartku = 4, piatek = 5, piatku = 5, sobota = 6, sobote = 6, soboty = 6,
    niedziela = 7, niedziele = 7, niedzieli = 7, weekend = 6, weekendu = 6,
}
local DAYS_WORD = { poniedzialki = 1, wtorki = 2, srody = 3, czwartki = 4, piatki = 5, soboty = 6, weekendy = 6 }
local MONTH_WORD = {}
for i, m in ipairs(MONTH_GEN) do MONTH_WORD[fold(m)] = i end
for i, m in ipairs({ "styczen", "luty", "marzec", "kwiecien", "maj", "czerwiec", "lipiec", "sierpien", "wrzesien", "pazdziernik",
    "listopad", "grudzien" }) do MONTH_WORD[m] = i end -- "5 styczeń"
local NUMBER = { dwa = 2, dwie = 2, drugi = 2, druga = 2, trzy = 3, trzeci = 3, trzecia = 3, cztery = 4, piec = 5, szesc = 6, siedem = 7,
    osiem = 8, dziewiec = 9, dziesiec = 10 }
local UNIT = {
    dzien = "day", dni = "day", tydzien = "week", tygodnie = "week", tygodni = "week", tygodniu = "week",
    miesiac = "month", miesiace = "month", miesiecy = "month", miesiacu = "month", rok = "year", roku = "year", lata = "year", lat = "year",
    kwartal = "quarter", kwartale = "quarter", kwartaly = "quarter",
}
local UNIT_MONTHS = { quarter = 3, year = 12 }
local DAYTIME = { rano = "rano", ranek = "rano", ranka = "rano", wieczor = "wieczor", wieczora = "wieczor" }
-- After "2.5" these say it is an amount, not a date
local MEASURE = {}
for w in ("zl kg g dag l ml m mm cm km kw litra litry metra metry kilo cala"):gmatch("%S+") do MEASURE[w] = true end
local EACH = { co = true, kazdy = true, kazda = true, kazde = true, kazdego = true }
local IN = { w = true, we = true }
local NEXT = { przyszly = true, przyszla = true, nastepny = true, nastepna = true, przyszlym = true, nastepnym = true }
local THIS = { ten = true, te = true, najblizszy = true, najblizsza = true }
local BEFORE_DATE = { w = true, we = true, na = true, ["do"] = true, od = true, dnia = true }
local NEAR_DAY = { dzis = 0, dzisiaj = 0, jutro = 1, pojutrze = 2 }
-- After "o 15" these say it is an hour: "o 15 do babci", not "o 5 rzeczy"
local AFTER_HOUR = { ["do"] = true, w = true, we = true, na = true, z = true, ze = true, u = true, i = true, zeby = true }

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

-- More days after the one before word j: "i piątek", ", środę", "i w piątek"; returns the next word's number
local function moreDays(w, raw, j, days)
    while true do
        local k = j
        if w[k] == "i" or w[k] == "oraz" then k = k + 1 elseif not raw[j - 1]:match(",$") then return j end
        if IN[w[k]] or EACH[w[k]] then k = k + 1 end
        local d = DAY_WORD[w[k] or ""] or DAYS_WORD[w[k] or ""]
        if not d then return j end
        insertDay(days, d)
        j = k + 1
    end
end

local function infinitive(word) return word ~= nil and word:match("ć[,%.!;]*$") ~= nil end

-- "10" or "10-go" as a day of the month
local function dayNumber(word)
    local d = tonumber((word or ""):match("^(%d%d?)$") or (word or ""):match("^(%d%d?)%-?go$") or "")
    if d and d >= 1 and d <= 31 then return d end
end

-- How much time from word j on: "3 miesiące", "tydzień", "pół roku": number, unit (day, week, month), words taken
local function amount(w, j)
    local a, b = w[j] or "", w[j + 1] or ""
    if a == "pol" and b == "roku" then return 6, "month", 2 end
    local n, unit, used = 1, UNIT[a], 1
    if not unit then n, unit, used = tonumber(a) or NUMBER[a], UNIT[b], 2 end
    if not (unit and n and n >= 1 and n <= 365 and n % 1 == 0) then return nil end
    if UNIT_MONTHS[unit] then return n * UNIT_MONTHS[unit], "month", used end
    return n, unit, used
end

-- The coming day of this month and number, nil when neither this year nor the next has it ahead
local function dateOf(m, d, year)
    local this = civil(today())
    for y = year or this, year or this + 1 do
        if m >= 1 and m <= 12 and d >= 1 and d <= monthDays(y, m) and dayOf(y, m, d) >= today() then return dayOf(y, m, d) end
    end
end

-- One phrase at word i: how many words it takes, 0 when none; r collects the meaning.
-- w: words folded, raw: as typed, near: the word before belonged to a phrase
local function phrase(w, raw, i, r, near)
    local a, b, c = w[i], w[i + 1] or "", w[i + 2] or ""
    local now = today()

    if a == "codziennie" then r.every, r.n = "day", 1 return 1 end
    if EACH[a] then
        if DAY_WORD[b] then
            r.every, r.n, r.days = "week", 1, r.days or {}
            insertDay(r.days, DAY_WORD[b])
            return moreDays(w, raw, i + 2, r.days) - i
        end
        if b == "dnia" then r.every, r.n = "day", 1 return 2 end
        if DAYTIME[b] then r.every, r.n, r.part = "day", 1, DAYTIME[b] return 2 end -- "co rano"
        local n, unit, used = amount(w, i + 1)
        if n then
            r.every, r.n = unit, n
            used = used + 1
            -- "co miesiąc 10. zapłacić", not "co miesiąc 2 książki"
            local j = i + used
            local dom = unit == "month" and dayNumber(w[j])
            if dom and (raw[j]:match("%.$") or w[j]:match("go$") or not w[j + 1] or infinitive(raw[j + 1])) then
                r.dom = dom
                used = used + 1
            end
            return used
        end
        n = tonumber(b) or NUMBER[b]
        if n and n >= 2 and n <= 52 and n % 1 == 0 and DAY_WORD[c] then -- "co drugi wtorek"
            r.every, r.n, r.days = "week", n, { DAY_WORD[c] }
            return moreDays(w, raw, i + 3, r.days) - i
        end
        return 0
    end
    if a == "raz" then -- "raz w tygodniu", "raz na 2 miesiące", "raz dziennie"
        if b == "dziennie" then r.every, r.n = "day", 1 return 2 end
        if b ~= "w" and b ~= "na" then return 0 end
        local n, unit, used = amount(w, i + 2)
        if not n then return 0 end
        r.every, r.n = unit, n
        return used + 2
    end
    if IN[a] and NEXT[b] then -- of the next week, Monday to Sunday
        local monday = 7 * (weekOf(now) + 1) - 3
        if DAY_WORD[c] then r.due = monday + DAY_WORD[c] - 1 return 3 end
        if c == "tygodniu" then r.due, r.monday = monday, monday return 3 end
        if c == "miesiacu" then r.due = addMonths(now, 1, 1) return 3 end
        return 0
    end
    if IN[a] and THIS[b] and DAY_WORD[c] then r.onDay = DAY_WORD[c] return 3 end
    if IN[a] and EACH[b] and b ~= "co" then -- "w każdą sobotę"
        local used = phrase(w, raw, i + 1, r, near)
        return used > 0 and used + 1 or 0
    end

    if NEAR_DAY[a] then r.due = now + NEAR_DAY[a] return 1 end
    if a == "rano" then r.part = "rano" return 1 end
    if a == "wieczorem" then r.part = "wieczor" return 1 end
    if a == "po" and b == "poludniu" then r.part = "popoludniu" return 2 end
    if a == "za" then
        local n, unit, used = amount(w, i + 1)
        if not n or UNIT[b] == "quarter" then return 0 end -- "zapłacić za kwartał"
        if unit == "day" then r.due = now + n
        elseif unit == "week" then r.due, r.weeks = now + 7 * n, n
        else r.due = addMonths(now, n) end
        return used + 1
    end
    if (a == "od" or a == "do") and b == "jutra" then r.due = now + 1 return 2 end
    if BEFORE_DATE[a] and (NEAR_DAY[b] or b:match("^%d")) then -- "na 24 grudnia", "do jutro"
        local used = phrase(w, raw, i + 1, r, near)
        return used > 0 and used + 1 or 0
    end
    if IN[a] and (DAYS_WORD[b] or DAY_WORD[b]) then
        local plural_ = DAYS_WORD[b] or raw[i + 1]:match("iedziele[,%.!;]*$") -- "niedziele", not "niedzielę"
        local days = { DAYS_WORD[b] or DAY_WORD[b] }
        local after = moreDays(w, raw, i + 2, days)
        if plural_ or #days > 1 then
            r.every, r.n, r.days = "week", r.every == "week" and r.n or 1, r.days or {}
            for _, d in ipairs(days) do insertDay(r.days, d) end
        else
            r.onDay = days[1]
        end
        return after - i
    end
    if (a == "do" or a == "na" and b ~= "weekend") and DAY_WORD[b] then
        r.onDay = DAY_WORD[b]
        return 2
    end
    if a == "o" and clock(b) then
        if b:find("[:%.]") or near or i == 1 or c == "" or AFTER_HOUR[c] or raw[i + 1]:match(",$")
            or infinitive(raw[i + 2]) or phrase(w, raw, i + 2, {}) > 0 then
            r.time = clock(b)
            local two = c == "i" and w[i + 3] or raw[i + 1]:match(",$") and c
            if two and clock(two) then r.unclear = "o " .. b .. " i " .. two end
            return 2
        end
        return 0
    end
    local dd, mm, yy = a:match("^(%d%d?)%.(%d%d)%.?(%d*)$") -- "15.01", "15.01.2027"
    if dd and (yy == "" or yy:match("^2%d%d%d$")) and not MEASURE[b] then
        mm = tonumber(mm)
        local due = dateOf(mm, tonumber(dd), tonumber(yy))
        -- after a day "15.10" is an hour, "15.01" is not
        local that = due and (r.due == due or r.onDay == weekday(due))
        local hour = (r.due or r.onDay) and yy == "" and clock(a) and (mm % 10 == 0 or mm % 5 == 0 and not that)
        if due and not hour then r.due = due return 1 end
    end
    if a:match("^%d%d?:%d%d$") and clock(a) then r.time = clock(a) return 1 end
    local d = dayNumber(a)
    if d and MONTH_WORD[b] then
        local said = c:match("^2%d%d%d$")
        local due = dateOf(MONTH_WORD[b], d, tonumber(said))
        if not due then return 0 end
        r.due = due
        if not said then return 2 end
        local e = w[i + 3]
        return (e == "roku" or e == "r") and 4 or 3
    end
    if d then -- "10 każdego miesiąca", "10. dnia każdego miesiąca"
        local j = b == "dnia" and i + 2 or i + 1
        if EACH[w[j] or ""] and (w[j + 1] == "miesiaca" or w[j + 1] == "miesiac") then
            r.every, r.n, r.dom = "month", 1, d
            return j + 2 - i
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
    while #kept > 1 and (first() == "zeby" or kept[1] == "że" or kept[1] == "Że" or first() == "trzeba") do drop() end
end

-- Words about time that stayed in the name: the date was not understood
local function leftover(kept)
    for i, raw in ipairs(kept) do
        local w, before = fold(raw):gsub("[,%.!;]+$", ""), fold(kept[i - 1] or "")
        local days = DAY_WORD[w] or DAYS_WORD[w] or UNIT[w] == "week" or UNIT[w] == "month" or w == "miesiaca" or w == "dziennie"
        if days and before ~= "na" and before ~= "caly" then return before ~= "" and (kept[i - 1] .. " " .. raw) or raw end
        if MONTH_WORD[w] and before:match("^%d") or w == "roku" and NEXT[before]
            or UNIT[w] == "day" and (before == "kilka" or before == "pare") then return kept[i - 1] .. " " .. raw end
        if w:match("^godzin") and (before == "co" or fold(kept[i - 2] or "") == "co") then return "co … " .. raw end
        local d, m = w:match("^(%d%d?)%.(%d%d?)$")
        if not d then d, m = w:match("^(%d%d?)%.(%d%d?)%.2%d%d%d$") end
        if not d then d, m = w:match("^%d%d?%-(%d%d?)%.(%d%d?)$") end
        d, m = tonumber(d), tonumber(m)
        if d and d >= 1 and d <= 31 and m >= 1 and m <= 12 and not MEASURE[fold(kept[i + 1] or "")] then return raw end -- "31.04", "15.1"
        if w == "od" and (kept[i + 1] or ""):match("^%d") then return raw .. " " .. kept[i + 1] end
    end
end

local function parse(text)
    local words, plain = {}, {}
    for raw in normalize(text, MAX_TEXT):gmatch("%S+") do
        words[#words + 1] = raw
        plain[#plain + 1] = (fold(raw):gsub("[,%.!;]+$", ""))
    end
    local r, kept = {}, {}
    local i, near, afterDay = 1, false, false
    while i <= #words do
        local had = { due = r.due, onDay = r.onDay, time = r.time, part = r.part, every = r.every }
        local used = phrase(plain, words, i, r, near)
        if used > 0 then
            for k, v in pairs(had) do -- said twice: "rano i wieczorem", "5 stycznia i 19 stycznia"
                if r[k] ~= v then r.unclear = r.unclear or table.concat(words, " ", i, i + used - 1) end
            end
            i, near = i + used, true
            afterDay = r.due ~= nil or r.onDay ~= nil
        elseif afterDay and (i == #words or plain[i]:find("%.")) and not r.time and clock(plain[i]) then
            r.time = clock(plain[i]) -- "jutro 15", "jutro 15.30 dentysta"
            i = i + 1
        else
            kept[#kept + 1] = words[i]
            i, near, afterDay = i + 1, false, false
        end
    end
    if r.onDay and r.due and r.every ~= "week" and not r.unclear then
        if r.weeks then -- "w sobotę za tydzień": a week after the coming one
            r.due, r.onDay = nextWeekday(today() - 1, r.onDay) + 7 * r.weeks, nil
        elseif r.monday then -- "w przyszłym tygodniu w piątek"
            r.due, r.onDay = r.monday + r.onDay - 1, nil
        elseif weekday(r.due) ~= r.onDay then
            local _, m, d = civil(r.due)
            r.unclear = onDay(r.onDay) .. ", " .. d .. " " .. MONTH_GEN[m]
        end
    end
    -- two times that do not agree: neither is taken
    if r.unclear then return { label = capital(normalize(text)), unclear = r.unclear } end
    dropOpening(kept)
    local label = normalize(table.concat(kept, " ")):gsub("[,;%s]+$", "")
    if label == "" then return { label = capital(normalize(text)) } end -- only a date: it is the name
    r.label = capital(label)
    r.unclear = leftover(kept)
    if r.time then
        local h, m = r.time:match("^(%d+):(%d+)$")
        h = tonumber(h)
        if h < 12 and (r.part == "popoludniu" or r.part == "wieczor") then r.time = clock((h + 12) .. ":" .. m) end -- "o 7 wieczorem"
        r.part = nil
    end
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
    if r.every == "week" then
        t.due = r.due or now -- "co sobotę od 1 stycznia": the first Saturday from then
        while not hasDay(t.days, weekday(t.due)) do t.due = t.due + 1 end
    elseif r.due then
        t.due = r.due
    elseif r.onDay then
        t.due = nextWeekday(now - 1, r.onDay)
    elseif r.every == "month" and r.dom then
        local y, m = civil(now)
        t.due = dayOf(y, m, math.min(r.dom, monthDays(y, m)))
        if t.due < now then t.due = addMonths(t.due, 1, r.dom) end
    elseif r.every == "month" then
        t.due = addMonths(now, r.n) -- "filtr co 3 miesiące": the first one in three months
    else
        t.due = now
    end
    if t.every == "month" then
        local _, _, d = civil(t.due)
        t.dom = not r.due and r.dom or d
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
            finished[#finished + 1] = { id = tostring(f.id), day = tonumber(f.day), at = tostring(f.at or ""), task = t,
                after = whole(f.after, 0, 100000) }
        end
    end
    clear(ready)
    local own = plugin:kvGet("ready", nil)
    state.ownReady = type(own) == "table"
    for _, it in ipairs(state.ownReady and own or {}) do
        local t = type(it) == "table" and #ready < MAX_READY and sane({ id = 0, due = 0, label = it.label, every = it.every,
            n = it.n, days = it.days, part = it.part, time = it.time })
        if t then ready[#ready + 1] = { label = t.label, every = t.every, n = t.n, days = t.days, part = t.part, time = t.time,
            dom = whole(it.dom, 1, 31), onDay = whole(it.onDay, 1, 7) } end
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

-- The soonest first; due: other days to sort by, by id
local function sorted(due)
    local now, out = today(), {}
    due = due or {}
    for i, t in ipairs(tasks) do out[i] = t end
    table.sort(out, function(a, b)
        local da, db = math.max(due[a.id] or a.due, now), math.max(due[b.id] or b.due, now)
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

-- A job of this name; with due only one that would stand for the same job
local function byKey(k, due)
    for _, t in ipairs(tasks) do
        if key(t.label) == k and (not due or t.every or t.due == due) then return t end
    end
end

local function wordsOf(k)
    local out = {}
    for w in k:gmatch("%w+") do out[#out + 1] = w end
    return out
end

-- The same word in another form: "kwiaty" and "kwiatki", not "przegląd" and "przedszkole"
local function sameWord(a, b)
    if a == b then return true end
    local short, n = math.min(#a, #b), 0
    while n < short and a:byte(n + 1) == b:byte(n + 1) do n = n + 1 end
    return n >= 4 and n >= short - 3
end

-- Said in passing, not a part of the name
local FILLER = { juz = true, dzis = true, dzisiaj = true, wlasnie = true, zadanie = true, gotowe = true, dla = true }
local function verb(w) return w:match("l[ea]m$") or w:match("l[iy]smy$") or w:match("c$") end

-- The soonest job of this name: one-off ones may share it ("dentysta" twice)
local function soonest(k)
    local found, n = nil, 0
    for _, t in ipairs(tasks) do
        if key(t.label) == k then
            n = n + 1
            if not found or t.due < found.due then found = t end
        end
    end
    return found, n
end

-- "podlałem kwiaty" for "Podlej kwiaty": "yes" when everything but the verb is in the name,
-- "near" when only some words are ("podlałem ogród")
local function fits(k, label)
    local q, have = wordsOf(k), wordsOf(key(label))
    local any, object, all = false, false, true
    for i, w in ipairs(q) do
        local hit = false
        for j, h in ipairs(have) do
            if sameWord(w, h) then
                hit = true
                if #w >= 4 then any = true end
                if #w >= 3 and (j > 1 or #have == 1) then object = true end
            end
        end
        if not hit and #w >= 3 and not FILLER[w] and not (i == 1 and #q > 1 and verb(w)) then all = false end
    end
    return (all and object and "yes") or (any and "near") or nil
end

-- A task by what was said: the same name, else the only one starting with it, else the only one
-- with a word starting so, else (not when strict) the one named with another form of its words
local function find(text, strict)
    if type(text) ~= "string" or key(text) == "" then return nil, "podaj nazwę zadania" end
    local k = key(text)
    local exact, n = soonest(k)
    if exact and n > 1 and strict then
        return nil, "są " .. n .. " zadania „" .. exact.label .. "”: usuń właściwe na liście"
    end
    if exact then return exact end
    local starts, has, near = {}, {}, {}
    local plain = table.concat(wordsOf(k), " ")
    for _, t in ipairs(tasks) do
        local at = plain ~= "" and (" " .. table.concat(wordsOf(key(t.label)), " ")):find(" " .. plain, 1, true)
        if at == 1 then starts[#starts + 1] = t end
        if at then has[#has + 1] = t end
    end
    local hits = #starts > 0 and starts or has
    if #hits == 0 then
        for _, t in ipairs(tasks) do
            local how = fits(k, t.label)
            if how == "yes" and not strict then hits[#hits + 1] = t elseif how then near[#near + 1] = t end
        end
    end
    local one = #hits > 0
    for _, t in ipairs(hits) do one = one and key(t.label) == key(hits[1].label) end
    if one and (#hits == 1 or not strict) then return (soonest(key(hits[1].label))) end
    local names = {}
    for i, t in ipairs(#hits > 0 and hits or near) do
        if i <= 5 then names[i] = t.label end
    end
    if #hits == 0 then
        return nil, "nie ma zadania „" .. normalize(text) .. "”" .. (#names > 0 and (", podobne: " .. table.concat(names, ", ")) or "")
    end
    return nil, "„" .. normalize(text) .. "” pasuje do kilku: " .. table.concat(names, ", ")
end

local function openEditor(id)
    state.edit, state.editAt, state.sure = id, os.time(), nil
end

local function closeEditor()
    state.edit, state.sure = nil, nil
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

-- A text from a person: with a time in it that is not understood it is refused once, sent again it is a name
local function understood(text)
    local r = parse(text)
    local k = fold(normalize(text, MAX_TEXT))
    local again = state.unclear and state.unclear.k == k and os.time() - state.unclear.at < 300
    state.unclear = r.unclear and not again and { k = k, at = os.time() } or nil
    if state.unclear then
        return nil, "Nie rozumiem terminu „" .. r.unclear .. "”. Napisz np. „co sobotę”, „jutro o 15” albo „5 stycznia”. "
            .. "Jeśli to część nazwy, wyślij jeszcze raz"
    end
    return r
end

-- Shows the list where the job is: a new one is not lost on another page
local function showJob(t)
    state.view, state.page, state.viewAt = t.due <= today() and "dzis" or "pozniej", 1, os.time()
    state.showId = t.id
end

-- What was just deleted, for "Cofnij"
local function gone(kind, item, at)
    state.goneNo = (state.goneNo or 0) + 1
    state.gone = { no = state.goneNo, kind = kind, item = copy(item), index = at, at = os.time() }
end

--- Add a job from a text: "podlać kwiaty co niedziela", "dentysta jutro o 15", "filtr co 3 miesiące".
-- Without a day it is for today. A job of the same name is not added twice, except one-off ones on other days.
-- @return table { id, added, text } or nil, error
function plugin:add(text)
    if type(text) ~= "string" or normalize(text) == "" then return nil, "podaj, co trzeba zrobić" end
    local r = parse(text)
    return addNew(r.label, r)
end

-- A job named label, set as r (from parse or a tile)
function addNew(label, r)
    local new = { label = label }
    schedule(new, copy(r))
    local dated = not r.every and (r.due or r.onDay) -- "dentysta za tydzień" beside "dentysta 15 stycznia"
    for _, t in ipairs(tasks) do
        if key(t.label) == key(label) and (not dated or t.every or t.due == new.due) then
            return { id = t.id, added = false, text = "Już jest: " .. said(t) .. "." }
        end
    end
    if #tasks >= MAX_TASKS then return nil, "za dużo zadań (" .. MAX_TASKS .. ")" end
    local t = new
    t.id = newId()
    tasks[#tasks + 1] = t
    changed()
    return { id = t.id, added = true, text = "Dodano: " .. said(t) .. "." }
end

local function complete(t)
    local _, i = byId(t.id)
    prune()
    local f = { id = newId(), day = today(), at = datetime.now().time:sub(1, 5), task = copy(t) }
    finished[#finished + 1] = f
    if t.every then
        t.due = nextDue(t)
        t.anchor = t.due
        f.after = t.due
    else
        table.remove(tasks, i)
    end
    if state.edit == t.id then closeEditor() end
    changed()
end

-- A repeating job somebody did today, waiting for its next day
local function doneToday(t)
    if not t.every or t.due <= today() then return nil end
    for i = #finished, 1, -1 do
        local f = finished[i]
        if f.task.id == t.id and f.day == today() then return f end
    end
end

-- A deleted or done job back on the list
local function bring(item)
    local t = copy(item)
    if byId(t.id) then t.id = newId() end
    tasks[#tasks + 1] = t
end

--- Tick a job off, by name; a repeating one comes back on its next day, and is not done twice a day.
-- @return table { done, text } or nil, error
function plugin:done(text)
    local t, err = find(text)
    if not t then return nil, err end
    if doneToday(t) then return { done = t.label, text = "Już zrobione: " .. t.label .. ". Następnym razem " .. dayWhen(t.due) .. "." } end
    complete(t)
    return { done = t.label, text = "Zrobione: " .. t.label .. (t.every and (". Następnym razem " .. dayWhen(t.due)) or "") .. "." }
end

-- Takes back a job done today
local function undo(id)
    for i, f in ipairs(finished) do
        if f.id == tostring(id) then
            local t = byId(f.task.id)
            table.remove(finished, i)
            if t then
                -- done again since: that one now goes back to this one's day
                for _, g in ipairs(finished) do
                    if g.task.id == t.id and f.after and g.task.due == f.after then
                        g.task.due, g.task.anchor = f.task.due, f.task.anchor
                    end
                end
                if t.due == f.after then t.due, t.anchor = f.task.due, f.task.anchor end -- else changed since: it stays
            else
                -- added again since: that one stands for it; one that was there before does not
                local same = byKey(key(f.task.label), f.task.due)
                if not same or tonumber(same.id) < tonumber(f.id) then bring(f.task) end
            end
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
        if not r.onDay and r.days and #r.days == 1 then r.onDay = r.days[1] end -- "w niedziele" typed without ę
        if r.unclear or not (r.due or r.onDay) then return nil, "nie wiem, na kiedy: „" .. normalize(to) .. "”" end
    end
    t.due = r.due or (r.onDay and nextWeekday(today(), r.onDay)) or math.max(today(), t.due) + 1
    if r.part or r.time then t.part, t.time = r.part, r.time end
    changed()
    return { text = "Odłożone: " .. t.label .. ", " .. dayWhen(t.due) .. "." }
end

--- Remove a job for good, a repeating one with all its days.
-- Only by its name or a part of it, not by another form of its words.
-- @return table { removed, text } or nil, error
function plugin:remove(text)
    local t, err = find(text, true)
    if not t then return nil, err end
    local _, i = byId(t.id)
    table.remove(tasks, i)
    gone("job", t)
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
-- can be corrected.
-- @return string the toast, or false, error
function plugin:submit(text)
    if type(text) ~= "string" or normalize(text) == "" then return false, "Wpisz, co trzeba zrobić" end
    local r, err = understood(text)
    if r then r, err = addNew(r.label, r) end
    if not r then return false, err end
    openEditor(r.id)
    showJob(byId(r.id))
    return r.text
end

--- What the dashboard's name field sends: a new name for the job open in the editor. A field of its
-- own, so a job somebody else is adding never becomes a name.
-- @return string the toast, or false, error
function plugin:rename(text)
    if type(text) ~= "string" or normalize(text) == "" then return false, "Wpisz nową nazwę" end
    local t = edited()
    if not t then return false, "Najpierw dotknij zadania na liście" end
    local label = capital(normalize(text))
    local other = byKey(key(label))
    if other and other ~= t then return false, "Jest już zadanie „" .. other.label .. "”" end
    local old = t.label
    t.label = label
    openEditor(t.id)
    changed()
    return "„" .. old .. "” to teraz „" .. label .. "”"
end

--------------------------------------------------------------------------------
-- Actions for agents and voice (declared in plugin.json)
--------------------------------------------------------------------------------

plugin:action("add", function(p)
    if normalize(p.task) == "" then return nil, "podaj, co trzeba zrobić" end
    local r, err = understood(p.task)
    if not r then return nil, err end
    return addNew(r.label, r)
end)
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

-- A tap in the editor carries the job it was drawn for: another phone may have opened another one
local function forJob(value) return Draw.bind("id", { format = "%s:" .. value }) end

-- list = { { text, value, label }, ... } across the width
local function chips(s, y, h, list, c)
    local gap = 6
    local w = (W - 2 * PAD - gap * (#list - 1)) / #list
    for i, it in ipairs(list) do
        chip(s, { x = PAD + (i - 1) * (w + gap), y = y, w = w, h = h, text = it[1], arg = forJob(it[2]), label = it[3],
            action = c.action, name = c.names and c.names[i] or c.name, when = c.names and true or it[2], size = c.size })
    end
end

--------------------------------------------------------------------------------
-- zadania.dzis: today's jobs as cards, then what is done, then what comes
--------------------------------------------------------------------------------

local ROW, TOP = 58, 112
local VIEWS = { "dzis", "pozniej", "stale" }

local function drawToday(s, o)
    local rows = o.rows
    if rows % 1 ~= 0 or rows < 3 or rows > 12 then error("rows is a whole number from 3 to 12", 0) end
    local H = TOP + rows * ROW + 42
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
    none:text{ y = 56, size = 16, weight = 600, text = Draw.bind("view",
        { map = { pozniej = "Nic na później", stale = "Brak stałych obowiązków", ["else"] = "Nic do zrobienia" } }) }
    none:text{ y = 78, size = 12, fill = "$text2", text = pick("view", "stale", "Wpisz np. „wyprowadzić psa codziennie rano”",
        "Wpisz zadanie albo wybierz gotowe") }

    local tw = (W - 2 * PAD - 12) / 3
    for i, name in ipairs(VIEWS) do
        chip(s, { x = PAD + (i - 1) * (tw + 6), y = 70, w = tw, h = 32, action = "view", arg = name, text = Draw.bind("tab" .. i),
            name = "view", when = name })
    end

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
        local c = g:group{ x = 26, y = (ROW - 8) / 2, press = 0.85, tap = { action = "toggle", arg = Draw.bind(k .. "arg"),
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
    local pager = s:group{ y = H - 38, show = Draw.bind("paged") }
    for _, b in ipairs({ { PAD, "prev", "Poprzednia strona", "M4 -6 L-3 0 L4 6" }, { W - PAD - 90, "next", "Następna strona", "M-4 -6 L3 0 L-4 6" } }) do
        local g = pager:group{ x = b[1], press = 0.94, opacity = pick(b[2], "", 0.3, 1), tap = { action = "page", arg = Draw.bind(b[2]),
            label = b[3], area = { 0, -4, 90, 38 } } }
        g:rect{ w = 90, h = 30, r = 15, fill = "$raised" }
        g:group{ x = 45, y = 15 }:path{ d = b[4], stroke = "$text", sw = 2.2, cap = "round" }
    end
    pager:text{ x = W / 2, y = 15, text = Draw.bind("pages"), size = 12.5, fill = "$text2" }
end

local function todayValues(o)
    prune()
    local now, list = today(), sorted()
    local _, m, d = civil(now)
    if math.abs(os.time() - state.viewAt) > VIEW_IDLE then state.view, state.page = "dzis", 1 end
    local rows, later, fixed, left = {}, {}, {}, 0
    local byTask, place = {}, {}
    for _, t in ipairs(list) do
        local late = t.due < now
        local row = { id = t.id, due = t.due, label = t.label, open = true, wait = t.due <= now,
            kind = late and "late" or t.due > now and "later" or "open",
            sub = joined(t.due ~= now and dayText(t.due) or nil, hourText(t), repeatText(t)) }
        if t.due <= now then
            left = left + 1
            rows[#rows + 1] = row
        else
            later[#later + 1] = row
        end
        if t.every then
            byTask[t.id] = copy(row)
            local f = doneToday(t) -- ticked here too, in its place: a second tap takes it back
            if f then
                byTask[t.id].kind, byTask[t.id].arg = "done", "f" .. f.id
                place[t.id] = f.task.due
            end
        end
    end
    for _, t in ipairs(sorted(place)) do
        if t.every then fixed[#fixed + 1] = byTask[t.id] end
    end
    for i = #finished, 1, -1 do
        local f = finished[i]
        rows[#rows + 1] = { id = "f" .. f.id, label = f.task.label, kind = "done", sub = "zrobione " .. f.at }
    end
    local view = state.view
    if view == "pozniej" then rows = later elseif view == "stale" then rows = fixed end
    -- today with room left shows what comes
    for _, x in ipairs(later) do
        if view ~= "dzis" or #rows >= o.rows then break end
        rows[#rows + 1] = x
    end
    if state.showId then -- a job just added
        for i, x in ipairs(rows) do
            if x.id == state.showId then state.page = math.ceil(i / o.rows) end
        end
        state.showId = nil
    end
    local pages = math.max(1, math.ceil(#rows / o.rows))
    local page = math.min(state.page, pages)

    local total = left + #finished
    local v = {
        date = WD_TITLE[weekday(now)] .. ", " .. d .. " " .. MONTH_GEN[m],
        left = left, any = #finished > 0, clear = left == 0, none = #rows == 0,
        part = total > 0 and #finished / total or 0,
        sum = left == 0 and "Na dziś wszystko"
            or (plural(left, "Została ", "Zostały ", "Zostało ") .. left .. " " .. plural(left, "sprawa", "sprawy", "spraw")),
        view = view, paged = pages > 1, pages = page .. " z " .. pages,
        prev = page > 1 and (view .. ":" .. page - 1) or "", next = page < pages and (view .. ":" .. page + 1) or "",
        tab1 = "Dziś", tab2 = "Później" .. (#later > 0 and " · " .. #later or ""), tab3 = "Stałe" .. (#fixed > 0 and " · " .. #fixed or ""),
    }
    local e = edited()
    for i = 1, o.rows do
        local k, r = "r" .. i .. "_", rows[(page - 1) * o.rows + i]
        v[k .. "on"] = r ~= nil
        if r then
            v[k .. "id"], v[k .. "label"], v[k .. "kind"] = r.id, r.label, r.kind
            v[k .. "arg"] = r.arg or r.due and (r.id .. ":" .. r.due) or r.id
            v[k .. "sub"] = r.sub ~= "" and r.sub or "dziś"
            v[k .. "open"], v[k .. "wait"] = r.open == true, r.wait == true
            v[k .. "sel"] = e ~= nil and e.id == r.id
        end
    end
    return v
end

plugin:widget("dzis", {
    options = { rows = { type = "number", default = 6 } },
    draw = drawToday,
    values = todayValues,
    actions = {
        view = function(_, name)
            for _, x in ipairs(VIEWS) do
                if x == name then state.view, state.page, state.viewAt = name, 1, os.time() end
            end
        end,
        page = function(_, arg)
            local name, n = tostring(arg):match("^(%a+):(%d+)$")
            n = whole(n, 1, MAX_TASKS)
            if not n then return end
            for _, x in ipairs(VIEWS) do
                if x == name then state.view, state.page, state.viewAt = name, n, os.time() end
            end
        end,
        toggle = function(_, id)
            state.viewAt = os.time()
            local fin = type(id) == "string" and id:match("^f(%d+)$")
            if fin then
                undo(fin)
                return
            end
            -- the day seen on the screen: a second tap must not do the next one too
            local tid, due = tostring(id):match("^(%d+):(%d+)$")
            local t = byId(tid)
            if not t then return end -- gone meanwhile: the next poll shows it
            if t.every and t.due ~= tonumber(due) then
                if doneToday(t) then return end
                return "Termin się zmienił: " .. t.label .. ", " .. dayWhen(t.due)
            end
            if doneToday(t) then return "Już zrobione: " .. t.label .. ". Następnym razem " .. dayWhen(t.due) end
            complete(t)
        end,
        edit = function(_, id)
            state.viewAt = os.time()
            if byId(id) then openEditor(tostring(id)) end
        end,
        tomorrow = function(_, id)
            state.viewAt = os.time()
            local t = byId(id)
            if not t or t.due > today() then return end
            t.due = today() + 1
            changed()
        end,
    },
    strings = { en = {
        ["Nic do zrobienia"] = "Nothing to do",
        ["Wpisz zadanie albo wybierz gotowe"] = "Type a job or pick a ready one",
        ["Nic na później"] = "Nothing later", ["Brak stałych obowiązków"] = "No repeating jobs",
        ["Wpisz np. „wyprowadzić psa codziennie rano”"] = "Type e.g. \"wyprowadzić psa codziennie rano\"",
        ["Poprzednia strona"] = "Previous page", ["Następna strona"] = "Next page",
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
    state.texts = o.ready
    local out = {}
    for i, text in ipairs(o.ready) do
        local r = parse(text)
        out[i] = { label = r.label, every = r.every, n = r.n, days = r.days, part = r.part, time = r.time,
            dom = r.dom, onDay = r.onDay }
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

--- What the dashboard's field under the ready jobs sends: a new tile, or a tile's new day, time and
-- repetition. No job is added.
-- @return string the toast, or false, error
function plugin:addReady(text)
    if type(text) ~= "string" or normalize(text) == "" then return false, "Wpisz zadanie" end
    local list = tiles({ ready = state.texts or READY })
    local r = parse(text)
    if r.unclear then
        local ok, err = understood(text)
        if not ok then return false, err end
    end
    if r.due then return false, "Gotowe zadanie nie ma jednej daty. Napisz np. „co sobotę” albo samą nazwę" end
    local at
    for i, q in ipairs(list) do
        if key(q.label) == key(r.label) then at = i end
    end
    if not at and #list >= MAX_READY then return false, "Jest już " .. MAX_READY .. " gotowych. Najpierw usuń któreś przez „Zmień”" end
    list[at or #list + 1] = { label = r.label, every = r.every, n = r.n, days = r.days, dom = r.dom, onDay = r.onDay,
        part = r.part, time = r.time }
    keepTiles(list)
    state.tidy, state.tilePage = false, math.ceil((at or #list) / TILES) -- the new tile is there to be tapped
    return (at and "Zmieniono w gotowych: " or "Dodano do gotowych: ") .. r.label
end

--- Whether a job is open in the editor: for the visible of the two fields under it.
function plugin:editing()
    return edited() ~= nil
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
    idle:text{ x = PAD, y = 45, show = pick("undo", "", true, false), text = pick("tidy", true, "Dotknij, żeby usunąć z gotowych", "Dotknij, żeby dodać"), size = 12,
        fill = pick("tidy", true, "$danger", "$text2"), align = "left" }
    chip(idle, { x = W - PAD - 84, y = 14, w = 84, h = 30, action = "tidy", arg = pick("tidy", true, "off", "on"), text = pick("tidy", true, "Koniec", "Zmień"),
        label = "Zmień gotowe zadania", name = "tidy", when = true, size = 12 })
    local back = idle:group{ x = PAD, y = 34, press = 0.96, show = pick("undo", "", false, true), tap = { action = "undo", arg = Draw.bind("undo"),
        label = Draw.bind("undone", { format = "Cofnij usunięcie: %s" }), area = { 0, 0, 200, 24 } } }
    back:text{ y = 12, text = Draw.bind("undone", { format = "Cofnij: %s" }), size = 13, weight = 600, fill = "$accent", align = "left", maxW = 200 }
    local turn = idle:group{ x = W - PAD - 84 - 74, y = 14, press = 0.94, show = Draw.bind("tiled"), tap = { action = "tiles",
        arg = Draw.bind("turn"), label = "Następne gotowe", area = { 0, -3, 66, 36 } } }
    turn:rect{ w = 66, h = 30, r = 15, fill = "$raised" }
    turn:text{ x = 26, y = 15, text = Draw.bind("tilepage"), size = 12, weight = 600 }
    turn:path{ d = "M49 10.5 L54 15 L49 19.5", stroke = "$text2", sw = 1.8, cap = "round" }
    idle:text{ x = W / 2, y = 180, text = "Wpisz gotowe zadanie w polu poniżej", size = 13, fill = "$text2",
        show = Draw.bind("noready") }
    local cw = (W - 2 * PAD - 8) / 2
    for i = 1, TILES do
        local k = "q" .. i .. "_"
        local g = idle:group{ x = PAD + ((i - 1) % 2) * (cw + 8), y = 64 + math.floor((i - 1) / 2) * 66, press = 0.96,
            show = Draw.bind(k .. "on"), tap = { action = "ready", arg = Draw.bind(k .. "arg"), label = Draw.bind(k .. "say"), area = { 0, 0, cw, 58 } } }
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
    chip(e, { x = W - PAD - 116, y = 10, w = 116, h = 30, action = "keep", arg = Draw.bind("keep"), name = "kept", when = "same", size = 12,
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

    chip(e, { x = PAD, y = 298, w = 183, h = 32, action = "remove", arg = Draw.bind("rm"), label = "Usuń zadanie", text = pick("sure", true, "Na pewno?", "Usuń"),
        fill = "$danger/22", ink = "$danger" })
    chip(e, { x = PAD + 189, y = 298, w = 183, h = 32, action = "close", arg = forJob("close"), text = "Gotowe", fill = "$accent", ink = "$onAccent" })
end

local function editorValues(o)
    local t = edited()
    local list = tiles(o)
    if not t then
        local pages = math.max(1, math.ceil(#list / TILES))
        local page = math.min(state.tilePage, pages)
        local g = state.gone
        if g and os.time() - g.at > EDIT_IDLE then g = nil end
        local v = { editing = false, tidy = tidying(), noready = #list == 0, tiled = pages > 1, turn = page % pages + 1,
            tilepage = page .. "/" .. pages, undo = g and tostring(g.no) or "", undone = g and g.item.label or "" }
        for n = 1, TILES do
            local i = (page - 1) * TILES + n
            local k, q = "q" .. n .. "_", list[i]
            v[k .. "on"] = q ~= nil
            if q then
                local rule = repeatText({ every = q.every, n = q.n, days = q.days or { 1 } }) or "raz"
                if q.every == "week" and not q.days then rule = rule:gsub(",.*$", "") end -- its day is the day of the tap
                v[k .. "label"], v[k .. "sub"] = q.label, joined(rule, hourText(q))
                v[k .. "arg"] = (v.tidy and "del:" or "add:") .. i .. ":" .. q.label
                v[k .. "say"] = (v.tidy and "Usuń z gotowych: " or "Dodaj: ") .. q.label
            end
        end
        return v
    end
    local at, same = tileOf(list, t)
    local diff = t.due - today()
    local v = { editing = true, id = t.id, label = t.label, sure = state.sure == t.id,
        kept = at and (same and "same" or "other") or "no" }
    v.keep, v.rm = t.id .. ":" .. v.kept, t.id .. (v.sure and ":yes" or ":ask")
    v.sum = joined(dayText(t.due), hourText(t), repeatText(t))
    v.when = (diff <= 0 and "today") or (diff == 1 and "tomorrow") or (diff == 7 and "week")
        or (diff < 7 and weekday(t.due) == 6 and "weekend") or ""
    v.rep = (not t.every and "once") or (t.n == 1 and t.every) or ""
    for i = 1, 7 do
        if t.every == "week" then v["d" .. i] = hasDay(t.days, i) else v["d" .. i] = weekday(t.due) == i end
    end
    v.hour = (t.time and "") or t.part or "any"
    return v
end

local GONE = "Tego zadania już nie ma"

-- The job a tap was drawn for, open in the editor from now on, and the tap's value
local function tapped(arg)
    local id, value = tostring(arg):match("^(%d+):(.+)$")
    local t = byId(id)
    if not t then return nil end
    local sure = state.sure
    openEditor(t.id)
    return t, value, sure == t.id
end

-- A change of a job to one of values; one that keeps its days does not move the rhythm
local function edit(values, fn, keepsDays)
    local allowed = {}
    for _, v in ipairs(values) do allowed[v] = true end
    return function(_, arg)
        local t, value = tapped(arg)
        if not t then return GONE end
        if not allowed[value] then return end
        fn(t, value)
        if not keepsDays then
            if t.every == "month" then
                local _, _, d = civil(t.due)
                t.dom = d
            end
            t.anchor = t.due
        end
        changed()
    end
end

plugin:widget("edytor", {
    options = { ready = { type = "list", default = READY } },
    draw = drawEditor,
    values = editorValues,
    actions = {
        -- "add:2:Odkurz" or "del:2:Odkurz": what the screen showed, whatever the others switched since
        ready = function(o, arg)
            local mode, i, label = tostring(arg):match("^(%a+):(%d+):(.*)$")
            local list = tiles(o)
            i = tonumber(i)
            if i and not (list[i] and list[i].label == label) then
                i = nil
                for j, q in ipairs(list) do
                    if q.label == label then i = j end
                end
            end
            local q = i and list[i]
            if not q then return end
            if mode == "del" then
                table.remove(list, i)
                keepTiles(list)
                gone("tile", q, i)
                state.tidyAt = os.time()
                return "Usunięto z gotowych: " .. label
            end
            local t, err = addNew(q.label, q)
            if not t then return err end
            openEditor(t.id)
            showJob(byId(t.id))
            return t.text
        end,
        tiles = function(_, page)
            state.tilePage = whole(page, 1, MAX_READY) or 1
        end,
        undo = function(o, no)
            local g = state.gone
            if not g or tostring(g.no) ~= tostring(no) then return end
            state.gone = nil
            if g.kind == "job" then
                if byKey(key(g.item.label), g.item.due) or #tasks >= MAX_TASKS then return end
                bring(g.item)
                changed()
                return "Przywrócono: " .. g.item.label
            end
            local list = tiles(o)
            for _, q in ipairs(list) do
                if key(q.label) == key(g.item.label) then return end
            end
            if #list >= MAX_READY then return end
            table.insert(list, math.min(g.index, #list + 1), copy(g.item))
            keepTiles(list)
            return "Przywrócono: " .. g.item.label
        end,
        tidy = function(_, to)
            state.tidy, state.tidyAt = to == "on", os.time()
        end,
        -- the job as a tile: added, changed to how it is set now, or taken off when the screen said "same"
        keep = function(o, arg)
            local t, kept = tapped(arg)
            if not t then return GONE end
            local list = tiles(o)
            local at = tileOf(list, t)
            if kept == "same" then
                if not at then return end
                table.remove(list, at)
                keepTiles(list)
                return "Usunięto z gotowych"
            end
            if not at and #list >= MAX_READY then return "Jest już " .. MAX_READY .. " gotowych. Najpierw usuń któreś przez „Zmień”" end
            list[at or #list + 1] = { label = t.label, every = t.every, n = t.n, days = t.days, part = t.part, time = t.time }
            keepTiles(list)
            return at and "Zmieniono w gotowych" or "Dodano do gotowych"
        end,
        when = edit({ "today", "tomorrow", "weekend", "week" }, function(t, w)
            local now = today()
            t.due = (w == "tomorrow" and now + 1) or (w == "weekend" and nextWeekday(now - 1, 6)) or (w == "week" and now + 7) or now
            if t.every == "week" and #t.days == 1 then t.days = { weekday(t.due) } end
        end),
        rep = edit({ "once", "day", "week", "month" }, function(t, r)
            t.every, t.n, t.days, t.dom = nil, nil, nil, nil
            if r == "once" then return end
            t.every, t.n = r, 1
            if r == "week" then t.days = { weekday(t.due) } end
        end),
        -- with a weekly job days are switched on and off, otherwise the next such day is picked
        day = edit({ "1", "2", "3", "4", "5", "6", "7" }, function(t, d)
            d = tonumber(d)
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
        hour = edit({ "any", "rano", "popoludniu", "wieczor" }, function(t, h)
            t.part, t.time = PART_TEXT[h] and h or nil, nil
        end, true),
        remove = function(_, arg)
            local t, value, sure = tapped(arg)
            if not t then return end
            if value ~= "yes" or not sure then
                state.sure = t.id
                return
            end
            local _, i = byId(t.id)
            table.remove(tasks, i)
            gone("job", t)
            closeEditor()
            changed()
            return "Usunięto: " .. t.label
        end,
        close = function(_, arg)
            if state.edit == tostring(arg):match("^(%d+):") then closeEditor() end
        end,
    },
    strings = { en = {
        ["Gotowe zadania"] = "Ready jobs", ["Dotknij, żeby usunąć z gotowych"] = "Tap to take off", ["Zmień"] = "Change", ["Koniec"] = "Finish",
        ["Zmień gotowe zadania"] = "Change the ready jobs", ["Wpisz gotowe zadanie w polu poniżej"] = "Type a ready job in the field below",
        ["Cofnij: %s"] = "Undo: %s", ["Cofnij usunięcie: %s"] = "Undo deleting: %s", ["Następne gotowe"] = "More ready jobs",
        ["Do gotowych"] = "Keep ready", ["W gotowych"] = "Kept ready", ["Zapisz zmianę"] = "Save change", ["Dotknij, żeby dodać"] = "Tap to add",
        ["KIEDY"] = "WHEN", ["Dziś"] = "Today", ["Jutro"] = "Tomorrow", ["Weekend"] = "Weekend", ["Za tydzień"] = "In a week",
        ["POWTARZAJ"] = "REPEAT", ["Raz"] = "Once", ["Codziennie"] = "Daily", ["Co tydzień"] = "Weekly", ["Co miesiąc"] = "Monthly",
        ["DZIEŃ"] = "DAY", ["Pn"] = "Mo", ["Wt"] = "Tu", ["Śr"] = "We", ["Cz"] = "Th", ["Pt"] = "Fr", ["So"] = "Sa", ["Nd"] = "Su",
        ["Poniedziałek"] = "Monday", ["Wtorek"] = "Tuesday", ["Środa"] = "Wednesday", ["Czwartek"] = "Thursday",
        ["Piątek"] = "Friday", ["Sobota"] = "Saturday", ["Niedziela"] = "Sunday",
        ["PORA"] = "TIME", ["Dowolna"] = "Any", ["Rano"] = "Morning", ["Po południu"] = "Afternoon", ["Wieczór"] = "Evening",
        ["Usuń"] = "Delete", ["Usuń zadanie"] = "Delete the job", ["Na pewno?"] = "Sure?", ["Gotowe"] = "Done",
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
