# Devices

Dashboard widgets for home devices, drawn as scenes in vclu's look: a heat recovery unit, a heat pump, an air conditioner and a roller blind. Each widget draws what you give it and leaves out the rest. It never switches anything itself: every button and slider calls your own function in `opts.actions`. The plugin has no configuration in the panel and needs no permissions.

Requires vclu 1.15 or newer. [Polski](README.pl.md)

The widgets use only the app's theme colours, so they follow light and dark mode and fit next to the other tiles. Texts are Polish with English translations; the panel shows the viewer's language.

## How a widget is placed

```lua
:widget('devices.<widget>', id, label, options, { actions = { ... } })
```

- **Options** are readings and settings. A reading is a home object (`_:get('CLU212345678.ONE0001')`), a function returning the value, or a constant. vclu checks the options at your line.
- **Actions** are your functions. A tap or a drag calls the function of its action with a value (a number, a mode name, true/false). The widget decides what it sends; your function decides what the house does, and checks the value it gets.
- An action you did not map does nothing and answers with a hint on how to map it.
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
      actions = { set_speed = Wire.setVariable(CLU, 'reku_bieg', Wire.INPUT) },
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
| `set_speed` | The speed tapped or dragged to, a whole number 0 to `max` |

The fan stands still at speed 0. With reduced motion turned on in the system, nothing turns.

## Heat pump: `heatpump`

The outdoor unit with its fan turning while the compressor runs, water, outdoor and hot water temperatures, power, the state (running, compressor, defrosting, idle), the set point and buttons for the modes you list.

The mode is kept as a number in a user feature here (0 off, 1 heating, 2 hot water), so the functions translate it:

```lua
local CLU = 'CLU212345678'
local tryb = Wire.variable(CLU, 'pc_tryb')
local NAMES = { [0] = 'off', [1] = 'heat', [2] = 'dhw' }
local CODES = { off = 0, heat = 1, dhw = 2 }

Dashboard.new('dom'):section('Ogrzewanie', 'fire')
  :widget('devices.heatpump', 'pc', 'Pompa ciepła', {
      mode       = function() return NAMES[tryb()] end,
      modes      = { 'heat', 'dhw', 'off' },
      flow       = _:get('CLU212345678.ONE0101'),
      outdoor    = _:get('CLU212345678.ONE0102'),
      dhw        = _:get('CLU212345678.ONE0103'),
      setpoint   = Wire.variable(CLU, 'pc_nastawa'),
      compressor = Wire.variable(CLU, 'pc_sprezarka'),
      defrost    = Wire.variable(CLU, 'pc_odszranianie'),
      power      = Wire.variable(CLU, 'pc_moc'),
  }, {
      actions = {
          set_mode = function(m) Wire.setVariable(CLU, 'pc_tryb', CODES[m])() end,
          set_temp = function(v) if type(v) == 'number' then Wire.setVariable(CLU, 'pc_nastawa', v)() end end,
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
| `set_mode` | The mode tapped: one of `modes` |
| `set_temp` | The new set point, within `setpoint_range`. − and + send the current value one `step` down or up; before the first reading they send nothing (`nil`), so check the value is a number |

## Air conditioner: `aircon`

The indoor unit with air flowing while it is on (in the warning colour when heating), the set point large, the room temperature, an on/off button, the fan speed and the mode buttons.

The unit's state is in user features of the CLU here, the mode as text (`'cool'`, `'heat'`, ...):

```lua
local CLU = 'CLU212345678'

Dashboard.new('dom'):section('Sypialnia', 'snow')
  :widget('devices.aircon', 'klima', 'Klimatyzator', {
      on       = Wire.variable(CLU, 'klima_wl'),
      mode     = Wire.variable(CLU, 'klima_tryb'),
      modes    = { 'cool', 'heat', 'dry', 'fan', 'auto' },
      setpoint = Wire.variable(CLU, 'klima_nastawa'),
      room     = _:get('CLU212345678.ONE0201'),
      fan      = Wire.variable(CLU, 'klima_wentylator'),
  }, {
      actions = {
          power    = Wire.setVariable(CLU, 'klima_wl', Wire.INPUT),
          set_mode = Wire.setVariable(CLU, 'klima_tryb', Wire.INPUT),
          set_temp = function(v) if type(v) == 'number' then Wire.setVariable(CLU, 'klima_nastawa', v)() end end,
          set_fan  = Wire.setVariable(CLU, 'klima_wentylator', Wire.INPUT),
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
| `power` | The state to switch to: `false` when it is on, `true` otherwise |
| `set_mode` | The mode tapped: one of `modes` |
| `set_temp` | The new set point, as for the heat pump |
| `set_fan` | The fan speed, 0 (auto) to `fan_max` |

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
          set_position = function(v) roleta:setPosition(v) end,
      },
  })
:build()
```

`state` and `tilt` come from your blind in the same way when it reports them; with a function you can give any reading.

| Option | What it is | Default |
|--------|------------|---------|
| `position` | 0 (closed) to 100 (open). Drag the blind on the window to set it | none |
| `state` | The movement: 0 stopped, 1 going up, 2 going down. Lights the button of the movement | none |
| `tilt` | Slat tilt, 0 (open) to 90 (closed): a slider, and the slats drawn wider as they close | none |
| `title` | The name at the top | `Roleta` |

| Action | Value |
|--------|-------|
| `open`, `stop`, `close` | none |
| `set_position` | 0 to 100, as dragged (the top of the window is 100) |
| `set_tilt` | 0 to 90, in steps of 5 |

## Errors

An option of the wrong type, e.g. `max = 'four'`, a missing required one or an option the widget does not have stops the module with its line, as any error in a module does. A value out of range (`max = 20`, a mode the device does not know, a falling `setpoint_range`) does not: the tile shows the error with the option's name and the rest of the dashboard works.

A reading not known yet, e.g. just after the start before the CLU sends it, is drawn as `–`.

## Adding a device

New device widgets go into this plugin, not into vclu itself. `init.lua` has two parts:

1. **The kit**: shared helpers for vclu's look. `header` (icon and title), `status` (a state on the right of the header), `reading` and `readings` (a label over a value, packed in a grid), `button` (a round button with an icon or a glyph, lit by a variable), `slider`, `setpoint` (a slider between − and +), `levels` (speed segments), `pills` (mode buttons), `chip` (a flag), `fan` (a spinning fan), and the value helpers `num`, `on`, `word`, `hint`. They use only theme tokens (`$accent`, `$raised`, `$text2`, ...).
2. **One section per device**, registered with `device(name, spec)`: `spec` is `plugin:widget`'s (`options`, `draw`, `values`, `actions`) plus `en`, the English of the device's own strings.

For a new device:

- Options: every reading is a `value` option; only what the widget cannot do without is `required`. `draw` checks ranges and lists and raises an error naming the option.
- In `draw`, draw a part only when the user gave its option: `local has = giver(o, given)`, then `if has("supply") then ... end`. A home object may read nil while `draw` runs, so test `given`, not the value.
- `values` turns options into the scene's variables with `num`, `on` and `word`. Bind lit things over a constant base (`lit(key, when, "$accent", "$accent/00")`), because a variable not read yet gives no colour.
- Every tap and drag has a Polish `label`; add its English to `en`. Each action has a `hint(name)` function in `actions`, so a placed widget works before the user maps it. Never act on the house from the plugin.
- Keep the scene 400 wide and at most about 300 high, with taps at least about 36 units across.
- Add tests in `test.lua`: options refused, the regions and their actions, values, and that every Polish string has an English one (the shared `common` check does that).
- Use only what the scene vocabulary has today (`docs/scene-contract.md` in vclu). Layers and `s:embed` are not available yet.
