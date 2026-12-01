# boneIO

boneIO Black controllers (32x10A, Cover, Cover Mix, 24x16A) over MQTT: relays, covers, inputs and sensors. Nothing is installed on the controller and its firmware stays as it is.

## Before you start

vclu's MQTT client (Integrations → MQTT → Client) has to reach the broker the controller publishes to. There are two ways:

- **boneIO's own broker.** The controller has a Mosquitto on port 1883. Point vclu's client at the controller's address and log in with the `mqtt` account; boneIO shows its password in Settings → MQTT.
- **A shared broker** (Mosquitto, or vclu's own). Point boneIO at it in Settings → MQTT → External broker.

Leave the client's topic prefix empty, because boneIO publishes under `boneio/<serial>` and that cannot be changed. Keep **HA Discovery** on in boneIO (it is on by default, prefix `homeassistant`): the wizard takes the names and rooms from it.

## Wizard

Plugins → boneIO → Configure lists everything the controllers announced: outputs, covers, inputs, buttons and sensors. Choose what to expose and what to bind to a Grenton output, then save the module the wizard writes.

## By hand

```lua
local boneio = Plugin.getPlugin("@vclu/boneio")
local black = boneio:device("blk8c7df0")              -- boneio/<serial>

local lamp = black:output("out01")
expose(lamp, "light", { path = "boneio.salon", name = "Salon", area = "Salon" })

expose(black:cover("cover01"), "cover", { path = "boneio.roleta", name = "Roleta" })

black:input("in01"):onEvent(function(kind, duration)  -- single, double, triple, long ...
    if kind == "double" then lamp:toggle() end
end)
```

| Object | Read | Do |
|---|---|---|
| `output(id)` | `getValue()` 1/0, `isOn()` | `switchOn()`, `switchOff()`, `toggle()` |
| `cover(id)` | `getPosition()` 0 = closed … 100 = open, `getState()` 0 stopped / 1 up / 2 down | `setPosition(p)`, `open()`, `close()`, `stop()` |
| `input(id)` | binary input: `getValue()` 1 pressed / 0 released | button: `onEvent(fn(kind, duration))` |
| `sensor(id)` | `getValue()` number | |

Every object has `onChange(fn(value, old))`, which returns a function that unsubscribes, and `isOnline()`. `device:isOnline()` follows the controller's last will: `nil` until it is heard from.

A command does not change the value on its own. The value changes when boneIO reports the new state, so a relay that did not switch does not show as switched.

## Not yet

- Slats (tilt) of venetian covers.
- Dimmers (boneIO ESP Dimmer is ESPHome) and the ESP line: by default it talks the ESPHome API, not MQTT.
- Modbus sensors attached to boneIO, if their topics differ from `boneio/<serial>/sensor/<id>`.
