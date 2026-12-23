# Zadania

Household jobs, one-off and repeating, that the whole family ticks off on one screen. The interface
and the texts it understands are Polish. No permissions; the jobs are kept in
the house, and with `:remote()` below the vclu app and its voice reach them through the vclu cloud.

Needs vclu 1.15 or newer.

## Dashboard

Whoever sets the house up pastes this module once; the household then does everything in the vclu app.
(A plugin cannot put its own scenes on its own dashboard yet.)

```lua
local zadania = Plugin.getPlugin("@vclu/zadania")

Dashboard.new("zadania"):name("Zadania"):icon("check2-square"):poll(2):remote()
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

zadania:action("*"):remote()    -- voice in the app
```

- **zadania.dzis**: late and today's jobs, what was done today, then what comes. The circle ticks a
  job off (a second tap takes it back), *Jutro* puts it off, its name opens it in the editor.
  Option `rows` (3 to 12, default 6).
- **zadania.edytor**: ready jobs to add with one tap; with a job open, blocks for the day, the
  repetition and the time of day, delete. The field below adds a ready job, or renames
  the open one. *Do gotowych* keeps the open job as a ready one,
  *Zmień* takes ready ones off. Option `ready`: the ready jobs to start with, 1 to 8 texts as typed in
  the field, until somebody changes them on the screen.

One job is open in the editor at a time, on every screen; it closes after 3 minutes without a touch.
A tap always changes the job its screen showed, also when another phone has opened a different one.

## What it understands

| Text | Job |
|---|---|
| `kupić żarówkę` | today |
| `dentysta Ania jutro 15` | tomorrow, 15:00 |
| `podlać kwiaty co niedziela rano` | every Sunday, in the morning |
| `co wtorek i piątek wynieść szkło`, `w soboty odkurzyć` | every week on these days |
| `zmień pościel co 2 tygodnie` | every two weeks from today |
| `wymień filtr co 3 miesiące` | first in three months |
| `co miesiąc 10. zapłacić czynsz` | every month on the 10th |
| `choinka 24 grudnia`, `serwis za 3 dni`, `odkurzyć w sobotę` | on that day |

Words it does not know stay in the name; the message and the editor show what was understood. A job not done stays on the list as late; a repeating one
comes back on its next day once it is done.

## Voice

With the last line of the module, voice in the vclu app has the actions `add`, `done`, `postpone`, `list`
and `remove` (asks first): "dodaj zadanie podlać kwiaty co niedziela", "podlałem kwiaty", "co mam dziś do
zrobienia". A name that fits only in part ("podlałem ogród" for *Podlej kwiaty*) changes nothing and is
answered with the similar jobs; `remove` wants the name or a part of it. Agents have them through vclu's MCP. The microphone of the phone's keyboard works in the text
field too.

## From the house

A job of the same name is not added twice, so a module may repeat itself:

```lua
zadania:add("Wyjmij pranie")                    -- the washing machine has finished
zadania:done("Wyjmij pranie")                   -- its door was opened
local r = zadania:pending()                     -- { items, count, text } for today
local off = zadania:onChange(function(items) end)
```

Also `postpone(name, "w sobotę")`, `remove(name)` and `items()`. `add`, `done`, `postpone` and
`remove` return a table with `text`, or `nil, error`. The plugin does not send reminders.
