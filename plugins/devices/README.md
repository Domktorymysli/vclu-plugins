# Devices

Dashboard widgets for home devices, drawn as scenes in vclu's look: a heat recovery unit, a heat pump, an air conditioner, a roller blind, solar with a battery, an EV charger, an energy meter, alarm zones, a gate, a media player and a clock. Each widget draws what you give it and leaves out the rest. It never switches anything itself: every button, slider and knob calls your own function in `opts.actions`. The plugin has no configuration in the panel and needs no permissions.

Requires vclu 1.15 or newer. [Polski](README.pl.md)

The widgets use only the app's theme colours, so they follow light and dark mode and fit next to the other tiles. Texts are Polish with English translations; the panel shows the viewer's language.

## How a widget is placed

```lua
:widget('devices.<widget>', id, label, options, { actions = { ... } })
```

- **Options** are readings and settings. A reading is a home object (`_:get('CLU212345678.ONE0001')`), a function returning the value, or a constant. vclu checks the options at your line.
- **Actions** are your functions. A tap or a drag calls the function of its action with a value (a number, a mode name, true/false). The widget decides what it sends; your function decides what the house does, and checks the value it gets.
- An action you did not map does nothing and answers with a hint on how to map it.
- **Your function checks the value itself**: rounds it to what the device takes, clamps it to the range and ignores anything else, as the examples do. vclu passes on what the scene can send, but a tap that sends a value read from the house (the on/off state) may carry any value.
- `title` changes the name drawn at the top of the tile (the label is what clients without scenes show).

Object paths are the CLU serial number and the object ID, as on the object list in the vclu panel (the ones below are examples).

## Heat recovery unit: `recuperator`

A fan that turns faster with each speed, the four air temperatures, bypass and filter flags, and a speed bar you tap or drag.

Here the speed is a user feature of the CLU (`reku_bieg`), as it often is when the unit is read over Modbus:

```lua
local CLU = 'CLU212345678'

Dashboard.new('dom'):section('Wentylacja', 'fan')
  :widget('devices.recuperator', 'reku', 'Rekuperator', {
      speed   = Wire.variable(CLU, 'reku_bieg'),
      max     = 3,
      outdoor = _:get('CLU212345678.ONE0001'),
      supply  = _:get('CLU212345678.ONE0002'),
      extract = _:get('CLU212345678.ONE0003'),
      exhaust = _:get('CLU212345678.ONE0004'),
      bypass  = _:get('CLU212345678.DIN0001'),
      filter  = _:get('CLU212345678.DIN0002'),
  }, {
      actions = {
          set_speed = function(v)
              v = tonumber(v)
              if not v then return end
              Wire.setVariable(CLU, 'reku_bieg', math.max(0, math.min(3, math.floor(v + 0.5))))()
          end,
      },
  })
:build()
```

| Option | What it is | Default |
|--------|------------|---------|
| `speed` | Fan speed, 0 to `max` (required) | |
| `max` | The highest speed, 1-10 | 4 |
| `outdoor`, `supply`, `extract`, `exhaust` | Temperatures in °C: outdoor air taken in, supply to the rooms, extract from the rooms, exhaust thrown out. Each one is drawn only when given | none |
| `bypass` | On (true, a number other than 0, `"on"`): a "Bypass" flag | none |
| `filter` | On: a "Replace filter" warning | none |
| `title` | The name at the top | `Rekuperator` |

| Action | Value |
|--------|-------|
| `set_speed` | The speed tapped or dragged to, 0 to `max`. Your function rounds and clamps it itself, as in the example |

The fan stands still at speed 0. With reduced motion turned on in the system, nothing turns.

## Heat pump: `heatpump`

The outdoor unit with its fan turning while the compressor runs, water, outdoor and hot water temperatures, power, the state (running, compressor, defrosting, idle), the set point and buttons for the modes you list.

The mode is kept as a number in a user feature here (0 off, 1 heating, 2 hot water), so the functions translate it:

```lua
local CLU = 'CLU212345678'
local tryb = Wire.variable(CLU, 'pc_tryb')
local nastawa = Wire.variable(CLU, 'pc_nastawa')
local NAMES = { [0] = 'off', [1] = 'heat', [2] = 'dhw' }
local CODES = { off = 0, heat = 1, dhw = 2 }

-- the set point rounded to 0.5 and kept within 20-55
local function ustaw(v)
    v = tonumber(v)
    if not v then return end
    Wire.setVariable(CLU, 'pc_nastawa', math.max(20, math.min(55, math.floor(v * 2 + 0.5) / 2)))()
end

Dashboard.new('dom'):section('Ogrzewanie', 'fire')
  :widget('devices.heatpump', 'pc', 'Pompa ciepła', {
      mode       = function() return NAMES[tryb()] end,
      modes      = { 'heat', 'dhw', 'off' },
      flow       = _:get('CLU212345678.ONE0101'),
      outdoor    = _:get('CLU212345678.ONE0102'),
      dhw        = _:get('CLU212345678.ONE0103'),
      setpoint   = nastawa,
      compressor = Wire.variable(CLU, 'pc_sprezarka'),
      defrost    = Wire.variable(CLU, 'pc_odszranianie'),
      power      = Wire.variable(CLU, 'pc_moc'),
  }, {
      actions = {
          set_mode  = function(m) if CODES[m] then Wire.setVariable(CLU, 'pc_tryb', CODES[m])() end end,
          set_temp  = ustaw,
          step_temp = function(d)
              local v = tonumber(nastawa())
              if v and (d == 0.5 or d == -0.5) then ustaw(v + d) end
          end,
      },
  })
:build()
```

| Option | What it is | Default |
|--------|------------|---------|
| `mode` | The current mode as text: `off`, `heat`, `cool`, `auto` or `dhw` (hot water) | none |
| `modes` | Mode buttons, in this order, e.g. `{ 'heat', 'dhw', 'off' }`. Without it the mode is shown as a reading | none |
| `flow` | Water (flow) temperature, °C | none |
| `outdoor` | Outdoor temperature, °C | none |
| `dhw` | Hot water tank temperature, °C | none |
| `setpoint` | Set point, °C: a slider with − and + | none |
| `setpoint_range` | The set point's lowest and highest value | `{ 20, 55 }` |
| `step` | The set point's step | 0.5 |
| `running`, `compressor`, `defrost` | On/off states; the header shows the most important one | none |
| `power` | Power in W | none |
| `title` | The name at the top | `Pompa ciepła` |

| Action | Value |
|--------|-------|
| `set_mode` | The mode tapped: one of `modes`. Your function checks it is one it knows |
| `set_temp` | The set point dragged to, within `setpoint_range`. Your function clamps and rounds it itself |
| `step_temp` | − and +: `-step` or `step`. Your function adds it to the current set point and clamps the result, as in the example |

## Air conditioner: `aircon`

The indoor unit with air flowing while it is on (in the warning colour when heating), the set point large, the room temperature, an on/off button, the fan speed and the mode buttons.

The unit's state is in user features of the CLU here, the mode as text (`'cool'`, `'heat'`, ...):

```lua
local CLU = 'CLU212345678'
local nastawa = Wire.variable(CLU, 'klima_nastawa')
local MODES = { cool = true, heat = true, dry = true, fan = true, auto = true }

local function ustaw(v)
    v = tonumber(v)
    if not v then return end
    Wire.setVariable(CLU, 'klima_nastawa', math.max(16, math.min(30, math.floor(v * 2 + 0.5) / 2)))()
end

Dashboard.new('dom'):section('Sypialnia', 'snow')
  :widget('devices.aircon', 'klima', 'Klimatyzator', {
      on       = Wire.variable(CLU, 'klima_wl'),
      mode     = Wire.variable(CLU, 'klima_tryb'),
      modes    = { 'cool', 'heat', 'dry', 'fan', 'auto' },
      setpoint = nastawa,
      room     = _:get('CLU212345678.ONE0201'),
      fan      = Wire.variable(CLU, 'klima_wentylator'),
  }, {
      actions = {
          power     = function(v) if type(v) == 'boolean' then Wire.setVariable(CLU, 'klima_wl', v)() end end,
          set_mode  = function(m) if MODES[m] then Wire.setVariable(CLU, 'klima_tryb', m)() end end,
          set_temp  = ustaw,
          step_temp = function(d)
              local v = tonumber(nastawa())
              if v and (d == 0.5 or d == -0.5) then ustaw(v + d) end
          end,
          set_fan   = function(v)
              v = tonumber(v)
              if v then Wire.setVariable(CLU, 'klima_wentylator', math.max(0, math.min(3, math.floor(v + 0.5))))() end
          end,
      },
  })
:build()
```

| Option | What it is | Default |
|--------|------------|---------|
| `on` | On/off (required) | |
| `mode` | The current mode: `cool`, `heat`, `dry`, `fan` or `auto` | none |
| `modes` | Mode buttons, in this order. Without it the mode is shown next to the on/off button | none |
| `setpoint` | Set point, °C | none |
| `setpoint_range` | The set point's lowest and highest value | `{ 16, 30 }` |
| `step` | The set point's step | 0.5 |
| `room` | Room temperature, °C | none |
| `fan` | Fan speed: 0 is auto, then 1 to `fan_max` | none |
| `fan_max` | The highest fan speed, 1-7 | 3 |
| `title` | The name at the top | `Klimatyzator` |

| Action | Value |
|--------|-------|
| `power` | The state to switch to: `false` when it is on, `true` when it is off, nothing (`nil`) before the first reading. Your function checks it is true or false |
| `set_mode` | The mode tapped: one of `modes`. Your function checks it |
| `set_temp`, `step_temp` | As for the heat pump |
| `set_fan` | The fan speed, 0 (auto) to `fan_max`. Your function rounds and clamps it |

## Roller blind: `roller`

A window with the blind covering it from the top, the position, up, stop and down buttons, and the slat tilt.

**Position 100 is fully open, 0 fully closed**, as in Grenton and vclu's cover widget. Slat tilt 0 is open, 90 closed. A device counting the other way is turned around in your functions: `position = function() return 100 - r:getPosition() end` and `set_position = function(v) r:setPosition(100 - v) end`.

```lua
local roleta = _:get('CLU212345678.ROL0001')

Dashboard.new('dom'):section('Salon', 'house')
  :widget('devices.roller', 'roleta', 'Roleta', {
      title    = 'Salon, okno',
      position = function() return roleta:getPosition() end,
  }, {
      actions = {
          open         = function() roleta:open() end,
          stop         = function() roleta:stop() end,
          close        = function() roleta:close() end,
          set_position = function(v)
              v = tonumber(v)
              if v then roleta:setPosition(math.max(0, math.min(100, math.floor(v + 0.5)))) end
          end,
      },
  })
:build()
```

`state` and `tilt` come from your blind in the same way when it reports them; with a function you can give any reading.

| Option | What it is | Default |
|--------|------------|---------|
| `position` | 0 (closed) to 100 (open). Set it by dragging the handle beside the window (a narrow strip, so the page still scrolls over the window). Before the first reading the blind is drawn closed | none |
| `state` | The movement: 0 stopped, 1 going up, 2 going down. Lights the button of the movement | none |
| `tilt` | Slat tilt, 0 (open) to 90 (closed): a slider, and the slats drawn wider as they close | none |
| `title` | The name at the top | `Roleta` |

| Action | Value |
|--------|-------|
| `open`, `stop`, `close` | none |
| `set_position` | 0 to 100, as dragged (the top of the handle is 100). Your function rounds and clamps it |
| `set_tilt` | 0 to 90, in steps of 5. Your function clamps it |

## Solar: `pv`

Panels, home, grid and battery around the inverter, with streams whose dashes move the way the power flows and faster with more of it. The grid's stream is green while energy goes to the grid. Only the parts you give are drawn. The widget only shows: it has no actions.

Powers are in W, with a sign: **grid** positive is taken from the grid, negative given to it; **battery** positive is charging, negative discharging. A device counting the other way is turned around in a function: `grid = function() return -x:getValue() end`.

```lua
local CLU = 'CLU212345678'

Dashboard.new('dom'):section('Energia', 'lightning')
  :widget('devices.pv', 'pv', 'Fotowoltaika', {
      pv      = Wire.variable(CLU, 'pv_moc'),
      load    = Wire.variable(CLU, 'dom_moc'),
      grid    = Wire.variable(CLU, 'siec_moc'),
      battery = Wire.variable(CLU, 'magazyn_moc'),
      soc     = Wire.variable(CLU, 'magazyn_soc'),
      yield   = Wire.variable(CLU, 'pv_dzis'),
  })
:build()
```

| Option | What it is | Default |
|--------|------------|---------|
| `pv` | Power from the panels, W | none |
| `load` | Power the home uses, W | none |
| `grid` | Grid power, W: + taken, − given | none |
| `battery` | Battery power, W: + charging, − discharging | none |
| `soc` | Battery charge, % | none |
| `yield` | Energy made today, kWh | none |
| `max` | The power in kW at which the streams run fastest | 10 |
| `title` | The name at the top | `Fotowoltaika` |

## EV charger: `charger`

A wallbox with its ring lit while it charges, the cable to the car flowing, power, the energy of this session, when it turns off, and Start and Stop.

```lua
local CLU = 'CLU212345678'
local stycznik = _:get('CLU212345678.DOU0005')

Dashboard.new('dom'):section('Garaż', 'car-front')
  :widget('devices.charger', 'ev', 'Ładowarka', {
      charging = stycznik,
      power    = Wire.variable(CLU, 'ev_moc'),
      energy   = Wire.variable(CLU, 'ev_energia'),
      off_at   = Wire.variable(CLU, 'ev_wylaczenie'),
  }, {
      actions = {
          start = function() stycznik:switchOn() end,
          stop  = function() stycznik:switchOff() end,
      },
      remote = { confirm = true },
  })
:build()
```

| Option | What it is | Default |
|--------|------------|---------|
| `charging` | On while it charges (the contactor) | none |
| `connected` | On while a car is plugged in; without it the car is always drawn | none |
| `power` | Charging power, W | none |
| `energy` | Energy of this session, kWh | none |
| `off_at` | When charging turns off: minutes left (a number) or a text such as `"22:30"` | none |
| `title` | The name at the top | `Ładowarka` |

| Action | Value |
|--------|-------|
| `start`, `stop` | none |

Starting a charge costs money, so the example asks before each tap (`remote = { confirm = true }`, for viewers through the cloud); a dashboard with `:auth('pin')` asks for the PIN as well.

## Energy meter: `meter`

The power on a gauge, energy today and this month, energy given to the grid and what it is worth at a price per kWh you give (for example the market price your energy is settled at). The widget only shows: it has no actions.

```lua
local CLU = 'CLU212345678'

Dashboard.new('dom'):section('Energia', 'lightning')
  :widget('devices.meter', 'licznik', 'Licznik', {
      power    = Wire.variable(CLU, 'licznik_moc'),
      max      = 12,
      today    = Wire.variable(CLU, 'licznik_dzis'),
      month    = Wire.variable(CLU, 'licznik_miesiac'),
      exported = Wire.variable(CLU, 'oddane_miesiac'),
      price    = Wire.variable(CLU, 'cena_oddanej'),
  })
:build()
```

| Option | What it is | Default |
|--------|------------|---------|
| `power` | Power, W; negative when energy goes to the grid (the gauge turns green) | none |
| `max` | The power at the end of the gauge, kW (as `pv`'s `max`) | 10 |
| `today`, `month` | Energy today and this month, kWh | none |
| `exported` | Energy given to the grid, kWh | none |
| `price` | What one kWh given to the grid is worth; with `exported`, the worth is shown | none |
| `currency` | Written after the worth, up to 8 characters, without `%` | `zł` |
| `title` | The name at the top | `Licznik energii` |

## Alarm: `alarm`

Alarm zones and their state (armed, disarmed, alarm), the state of the whole, and the last violation. To look at only: nothing is armed or disarmed from this widget.

```lua
local CLU = 'CLU212345678'

Dashboard.new('dom'):section('Bezpieczeństwo', 'shield')
  :widget('devices.alarm', 'alarm', 'Alarm', {
      zones = { 'Parter', 'Piętro', 'Garaż' },
      zone1 = Wire.variable(CLU, 'strefa_parter'),
      zone2 = Wire.variable(CLU, 'strefa_pietro'),
      zone3 = Wire.variable(CLU, 'strefa_garaz'),
      last  = Wire.variable(CLU, 'ostatnie_naruszenie'),
  })
:build()
```

| Option | What it is | Default |
|--------|------------|---------|
| `zones` | The zones' names, 1 to 8 (required) | |
| `zone1` ... `zone8` | Each zone's state: `'armed'`, `'disarmed'`, `'alarm'`, or true/false, or 0 (disarmed), 1 (armed), 2 (alarm) | none |
| `last` | The last violation, as text | none |
| `title` | The name at the top | `Alarm` |

## Gate: `gate`

A garage door rolling up or a sliding gate moving aside, by its state or position, an arrow while it moves, how long it has been open, and open, stop and close.

```lua
local CLU = 'CLU212345678'

Dashboard.new('dom'):section('Garaż', 'car-front')
  :widget('devices.gate', 'garaz', 'Brama', {
      title     = 'Brama garażowa',
      state     = Wire.variable(CLU, 'brama_stan'),
      opened_at = Wire.variable(CLU, 'brama_otwarta_od'),
  }, {
      actions = {
          open  = Wire.script(CLU, 'brama_otworz'),
          stop  = Wire.script(CLU, 'brama_stop'),
          close = Wire.script(CLU, 'brama_zamknij'),
      },
      remote = { confirm = true },
  })
:build()
```

| Option | What it is | Default |
|--------|------------|---------|
| `kind` | `'garage'` (a door going up) or `'sliding'` | `'garage'` |
| `state` | `'open'`, `'opening'`, `'closed'`, `'closing'` or `'stopped'` | none |
| `position` | 0 (closed) to 100 (open); drawn instead of the state's | none |
| `opened_at` | When it opened, as `os.time()`: shows "open for N min" until it closes | none |
| `title` | The name at the top | `Brama` |

| Action | Value |
|--------|-------|
| `open`, `stop`, `close` | none |

A gate moves something heavy: the example asks before each tap (`remote = { confirm = true }`), and `:auth('pin')` on the dashboard adds a PIN. Taps of a drawn widget cannot ask for a held press yet; when the gate must be held to open, use vclu's own `section:gate` with `opts.hold` instead.

## Media player: `player`

The cover, title and artist, the source and the zone, previous, play/pause and next, and a volume knob you turn by dragging around it. The example uses the [musiccast](../musiccast/) plugin; any player works through your functions.

```lua
local salon = Plugin.getPlugin('@vclu/musiccast'):create({ id = 'salon', ip = '192.168.1.50' })
local function track() return salon:getTrack() or {} end

Dashboard.new('dom'):section('Salon', 'house')
  :widget('devices.player', 'muzyka', 'Muzyka', {
      playing = function() return salon:getState().playback end,
      track   = function() return track().title end,
      artist  = function() return track().artist end,
      source  = function() return salon:getInput() end,
      volume  = function() return salon:getVolume() end,
      cover   = 'media:salon',
  }, {
      actions = {
          play_pause = function(v)
              if v == true then salon:play() elseif v == false then salon:pause() end
          end,
          next       = function() salon:next() end,
          prev       = function() salon:previous() end,
          set_volume = function(v)
              v = tonumber(v)
              if v then salon:setVolume(math.max(0, math.min(100, math.floor(v + 0.5)))) end
          end,
      },
  })
:build()
```

| Option | What it is | Default |
|--------|------------|---------|
| `playing` | On while it plays (`'play'` counts as on, `'pause'` and `'stop'` as off) | none |
| `track`, `artist` | Texts | none |
| `cover` | A picture from vclu's media library as `'media:<name>'`; a picture's web address is not shown | none |
| `volume` | Volume, 0 to `volume_max` | none |
| `volume_max` | The highest volume, 1-1000 | 100 |
| `source`, `zone` | Texts: the source under the artist, the zone at the top | none |
| `title` | The name at the top | `Muzyka` |

| Action | Value |
|--------|-------|
| `play_pause` | With `playing` given: `false` while it plays (pause), `true` while it does not (play), nothing (`nil`) before the first reading. Without `playing`: nothing, so your function toggles |
| `next`, `prev` | none |
| `set_volume` | 0 to `volume_max`, as turned. Your function rounds and clamps it |

## Clock: `clock`

An analog clock: a face with hour and minute marks, the hour and minute hands, and if you want, digits, the weekday and day in a window and a name under the centre, e.g. a city. It shows the time in vclu's zone (`datetime.setTimezone` in `modules/init.lua`) or in the one you give. It has no actions and reads nothing from the house.

```lua
Dashboard.new('dom'):section('Salon', 'house')
  :widget('devices.clock', 'zegar', 'Zegar', { numbers = 'quarters', date = true })
  :widget('devices.clock', 'nowy_jork', 'Nowy Jork', { timezone = 'America/New_York', title = 'Nowy Jork' })
:build()
```

| Option | What it is | Default |
|--------|------------|---------|
| `timezone` | The zone: a name such as `'Europe/Warsaw'`, `'Europe/London'`, `'America/New_York'`, `'Asia/Tokyo'`, or an offset `'UTC+2'`, `'UTC-3:30'`. The clock knows the main zones of Europe, the United States, Toronto and Vancouver with their summer time, and a few without one (an unknown name shows an error on the tile); another place is given by its offset, which does not follow summer time | vclu's zone |
| `numbers` | Digits on the face: `'quarters'` (12, 3, 6, 9) or `'all'` | none |
| `date` | `true`: the weekday and day in a window | `false` |
| `title` | A name under the centre, e.g. a city | none |

The hands move with every reading of the dashboard (every 2 seconds by default), the minute hand by a fifth of a degree, so the move is not seen. The clock is accurate to the minute; it has no second hand.

## Errors

An option of the wrong type, e.g. `max = 'four'`, a missing required one or an option the widget does not have stops the module with its line, as any error in a module does. A value out of range (`max = 20`, a mode the device does not know, a falling `setpoint_range`) does not: the tile shows the error with the option's name and the rest of the dashboard works.

A reading not known yet, e.g. just after the start before the CLU sends it, is drawn as `–`.

## Adding a device

New device widgets go into this plugin, not into vclu itself. `init.lua` has two parts:

1. **The kit**: shared helpers for vclu's look. `header` (icon and title), `status` (a state on the right of the header), `reading` and `readings` (a label over a value, packed in a grid), `button` (a round button with an icon or a glyph, lit by a variable), `pillButton`, `motionButtons` (up, stop, down), `slider`, `setpoint` (a slider between − and +), `levels` (speed segments), `pills` (mode buttons), `chip` (a flag), `fan` (a spinning fan), `node` and `stream` (an energy flow), `glyph` (shapes the icon set lacks: arrows, play, pause, a note), and the value helpers `num`, `on`, `on3` (nil before the first reading), `word`, `hint`. They use only theme tokens (`$accent`, `$raised`, `$text2`, ...).
2. **One section per device**, registered with `device(name, spec)`: `spec` is `plugin:widget`'s (`options`, `draw`, `values`, `actions`) plus `en`, the English of the device's own strings.

For a new device:

- Options: every reading is a `value` option; only what the widget cannot do without is `required`. `draw` checks ranges and lists and raises an error naming the option.
- In `draw`, draw a part only when the user gave its option: `local has = giver(o, given)`, then `if has("supply") then ... end`. A home object may read nil while `draw` runs, so test `given`, not the value.
- `values` turns options into the scene's variables with `num`, `on` and `word`. Bind lit things over a constant base (`lit(key, when, "$accent", "$accent/00")`), because a variable not read yet gives no colour.
- A tap sends a fixed `arg` (a mode, a step); bind an `arg` to a variable only for a state such as on/off, and leave it without a value while the state is unknown.
- Every tap and drag has a Polish `label`; add its English to `en`. Each action has a `hint(name)` function in `actions`, so a placed widget works before the user maps it. Never act on the house from the plugin.
- Keep the scene 400 wide and at most about 300 high (a list such as the alarm's zones may grow to 400), with taps at least about 36 units across.
- Add tests in `test.lua`: options refused, the regions and their actions, values, and that every Polish string has an English one (the shared `common` check does that).
- Use only what the scene vocabulary has today (`docs/scene-contract.md` in vclu). Layers and `s:embed` are not available yet.
