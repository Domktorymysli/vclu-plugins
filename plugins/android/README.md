# Android

The Android phone vclu runs on (in Termux): battery level, charging, battery temperature, a
power-loss signal, SMS and speech. Requires vclu 1.16. [Polski](README.pl.md)

What it is for: an old phone as the only controller in a summer house or a garage. Its battery
is the backup power supply and its SIM card the uplink over LTE, so when the power goes the
phone keeps running and can send an SMS. The plugin sees only the phone vclu runs on, not a
tablet on the wall or the phone in your pocket.

## Requirements

- vclu installed in Termux on this phone;
- the **Termux:API** app from the same source as Termux (F-Droid or GitHub; apps from
  different sources do not work together);
- in Termux: `pkg install termux-api`;
- in the vclu panel: Plugins → Android → allow **phone** (battery, speech) and **SMS**. Without
  them the plugin runs but reads and sends nothing.

Outside Termux (e.g. vclu on a Raspberry Pi) every call ends with a "not available" error and
the values stay empty.

## Usage

```lua
local android = Plugin.getPlugin("@vclu/android")

-- powerLossDelay: seconds without charging before it counts as a power loss (120 by default)
local tel = android:create({ id = "telefon", powerLossDelay = 120 })

tel:battery()       -- battery level in %
tel:isCharging()    -- true / false
tel:temperature()   -- °C
tel:powerLost()     -- true while the power is out
```

The battery is read every minute. When the phone stops charging, the plugin counts
`powerLossDelay` seconds and reads the battery every 15 s meanwhile. If charging does not come
back, `powerLost()` turns `true` and the `power_loss` event runs. When charging returns,
`powerLost()` goes back to `false` and `power_restored` runs. A phone started on battery does
not report a power loss: only going from charging to not charging counts.

The plugin sends no SMS by itself. Who gets a message and when is up to your module.

## Devices

Each value is a sensor you can expose to Home Assistant, Apple Home or a dashboard:

| `tel:sensor(...)` | Value |
|---|---|
| `"battery"` | battery level, % |
| `"charging"` | charging: `true` / `false` |
| `"temperature"` | battery temperature, °C |
| `"power_loss"` | power is out: `true` / `false` |

```lua
expose(tel:sensor("battery"), "number", { name = "Phone battery", unit = "%", area = "Summer house" })
expose(tel:sensor("power_loss"), "binary_sensor", { name = "Power loss", area = "Summer house" })
```

## SMS and speech

```lua
android:sms("+48600100200", "Summer house: power is out", function(ok, err) end)
android:speak("Power is out")
```

An SMS goes to one number, with at most 160 characters, and the plugin can send at most 10 an
hour (a vclu limit). The carrier charges for each one.

Voice assistants and agents get two actions: `sms` (`number`, `text`; always asks for
confirmation) and `speak` (`text`).

## Example: power loss → SMS

`modules/domek/init.lua`:

```lua
local android = Plugin.getPlugin("@vclu/android")
local tel = android:create({ id = "telefon", powerLossDelay = 120 })

local NUMBER = "+48600100200"

tel:on("power_loss", function(s)
    android:sms(NUMBER, "Summer house: power is out. Phone battery " .. tostring(s.battery) .. "%.")
end)

tel:on("power_restored", function()
    android:sms(NUMBER, "Summer house: power is back.")
end)
```

## Example: keep the battery between 40 and 80 %

A phone on the charger all the time wears its battery out faster. When the charger is in a
switched plug (Tasmota, Shelly), a module can turn it on at 40 % and off at 80 %:

```lua
local charger = Plugin.getPlugin("@vclu/tasmota"):device({ ip = "192.168.43.50" }):relay(1)

tel:sensor("battery"):onChange(function(level)
    if level == nil then return end
    if level <= 40 then
        tel:chargerOff(false)   -- charging should come back
        charger:switchOn()
    elseif level >= 80 then
        tel:chargerOff(true)    -- switched off on purpose, not a power loss
        charger:switchOff()
    end
end)
```

`tel:chargerOff(true)` tells the plugin you switched the charger off on purpose, so not
charging is not a power loss. `tel:chargerOff(false)` waits for charging to come back: if it does
not within `powerLossDelay`, the power is out. While the charger is off the phone cannot see a
power loss from its battery; it sees it at 40 % at the latest. The plug tells you sooner:
without power it drops off the network (`charger:isOnline()`).

A Shelly plug or a charger behind a Grenton output works the same way, only the switching
changes, e.g. `_:get("CLU212345678.DOU0001"):switchOn()`.
