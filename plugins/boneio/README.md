# boneIO

Everything a boneIO Black controller (32x10A, Cover, Cover Mix, 24x16A) announces, in vclu: outputs and output groups, covers, inputs and buttons, sensors, Modbus devices attached to it (meters, recuperators, sensors), thermostats, schedules, virtual switches. It goes over MQTT. Nothing is installed on the controller and its firmware stays as it is.

## Before you start

The plugin needs vclu 1.14 or newer.

vclu's MQTT client (Integrations → MQTT → Client) has to reach the broker the controller publishes to. There are two ways:

- **boneIO's own broker.** The controller has a Mosquitto on port 1883. Point vclu's client at the controller's address and log in with the `mqtt` account; boneIO shows its password in Settings → MQTT.
- **A shared broker** (Mosquitto, or vclu's own). Point boneIO at it in Settings → MQTT → External broker.

Leave the client's topic prefix empty, because boneIO publishes under `boneio/<serial>` and that cannot be changed. Keep **HA Discovery** on in boneIO (it is on by default, prefix `homeassistant`). The plugin learns the entities from those announcements and keeps them, so after a restart the objects are there before the broker sends anything. MQTT cannot narrow the announcements to boneIO, so the plugin reads those of every device on the broker (vclu warns about it at install). It keeps only the ones whose state topic is under `boneio/<serial>/` and stores nothing else.

If Home Assistant is on the same broker, it sees boneIO directly. Exposing the same entities from vclu to Home Assistant as well shows each one twice there.

## Wizard

Plugins → boneIO → Configure has two choices:

- **The ones chosen in the list.** The wizard lists every entity with a suggestion: a light as a light, a Modbus temperature as a temperature, a button as its clicks, a diagnostic (CPU, disk) not exposed. Change what you want, bind an output to a Grenton output if you want, and save the module the wizard writes.
- **Everything boneIO announces.** The module exposes each entity on its own line, as the wizard suggests; comment out what you don't want. For an entity added later in boneIO, run the wizard again: it shows the diff.

## By hand

```lua
local boneio = Plugin.getPlugin("@vclu/boneio")
local black = boneio:device("blk8c7df0")              -- boneio/<serial>

local lamp = black:entity("salon_sufit")                -- the id from boneIO
expose(lamp, "light", { path = "boneio.salon", name = "Salon", area = "Salon" })

local button = black:entity("przycisk_salon")
button:onEvent(function(kind, duration)                  -- single, double, long ...
    if kind == "double" then lamp:toggle() end
end)
expose(button, "click", { path = "boneio.przycisk_salon", name = "Przycisk salon" })  -- to Home Assistant and Apple Home

for _, e in ipairs(boneio:entities()) do                -- or everything
    if e.type then
        expose(e.object, e.type, { path = e.path, name = e.name, area = e.area, readonly = e.readonly,
            state_class = e.state_class, kinds = e.kinds })
    end
end
```

`boneio:entities(serial)` gives `{ serial, id, kind, type, path, name, area, readonly, unit, state_class, kinds, object }` for each entity. `kind` is the Home Assistant type boneIO announced, and `type` is what vclu exposes it as (`click` for a button, with the presses it sends in `kinds`), or `nil` for a diagnostic or a text.

| boneIO | Object |
|---|---|
| output, group, schedule, virtual switch, valve | `getValue()` 1/0, `switchOn()`, `switchOff()`, `toggle()` |
| cover | `getPosition()` 0 = closed … 100 = open, `getState()` 0 stopped / 1 up / 2 down, `setPosition(p)`, `open()`, `close()`, `stop()` |
| thermostat | `getValue()` room temperature, `getTarget()`, `setSetpoint(t)`, `getMode()`, `setMode("heat" \| "off")`, `getAction()` |
| binary input, read-only Modbus switch | `getValue()` 1/0 |
| sensor, Modbus value | `getValue()` number; a meter's power, energy, voltage and current go as those types, with the unit boneIO announced (`getMeta().unit`) |
| setting (output duration, recuperator speed) | `getValue()`, `setValue(v)` |
| button | `onEvent(fn(kind, duration))`, or `onEvent("OnClick" \| "OnDoubleClick" \| "OnLongPress", fn)`; exposed as `click`, an event in Home Assistant and a programmable switch in Apple Home |

Every object has `onChange(fn(value, old))`, which returns a function that unsubscribes, and `isOnline()`, which is false while vclu has no broker and otherwise follows the controller's last will and, for a Modbus device, its own availability.

A command does not change the value on its own. The value changes when boneIO reports the new state, so a relay that did not switch does not show as switched.

## Not yet

- Slats (tilt) of venetian covers.
- Alarm panels, gates and irrigation controllers of boneIO.
- Dimmers and the boneIO ESP line: it talks the ESPHome API by default, not MQTT.
