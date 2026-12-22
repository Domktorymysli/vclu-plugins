# Zadania

Household jobs, one-off and repeating, that the whole family ticks off on one screen. The interface
and the texts it understands are Polish. No permissions, nothing leaves the house.

Needs vclu 1.15 or newer.

## Dashboard

A plugin cannot put its own scenes on its own dashboard yet, so paste this module:

```lua
local zadania = Plugin.getPlugin("@vclu/zadania")

Dashboard.new("zadania"):name("Zadania"):icon("check2-square"):poll(2)
  :section("Dziś", "check2-square")
    :input("nowe", "Co trzeba zrobić?", "plus-lg", function(text) return zadania:submit(text) end,
        { placeholder = "podlać kwiaty co niedziela" })
    :widget("zadania.dzis", "dzis", "Dziś")
    :widget("zadania.edytor", "edytor", "Zadanie")
:build()
```

- **zadania.dzis**: late and today's jobs, what was done today, then what comes. The circle ticks a
  job off (a second tap takes it back), *Jutro* puts it off, its name opens it in the editor.
  Option `rows` (3 to 12, default 6).
- **zadania.edytor**: ready jobs to add with one tap; with a job open, blocks for the day, the
  repetition and the time of day, a new name, delete. Option `ready`: 1 to 8 texts, as typed in the field:
  `{ ready = { "Podlej kwiaty co niedziela", "Wystaw śmieci co środa wieczorem" } }`.

One job is open in the editor at a time, on every screen; it closes after 3 minutes without a touch.

## What it understands

| Text | Job |
|---|---|
| `kupić żarówkę` | today |
| `dentysta Ania jutro 15` | tomorrow, 15:00 |
| `podlać kwiaty co niedziela rano` | every Sunday, in the morning |
| `co wtorek i piątek wynieść szkło` | twice a week |
| `zmień pościel co 2 tygodnie` | every two weeks from today |
| `wymień filtr co 3 miesiące` | first in three months |
| `choinka 24 grudnia`, `serwis za 3 dni`, `odkurzyć w sobotę` | on that day |

Words it does not know stay in the name. A job not done stays on the list as late; a repeating one
comes back on its next day once it is done.

## Voice

Typing by voice works at once: the microphone of the phone's keyboard in the text field. Assistants
and agents have the actions `add`, `done`, `postpone`, `list` and `remove` (asks first): on the home
network through vclu's MCP. To let the vclu app's voice use them, allow it in a module:

```lua
Plugin.getPlugin("@vclu/zadania"):action("*"):remote()
```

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
