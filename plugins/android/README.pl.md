# Android

Telefon z Androidem, na którym działa vclu (w Termuksie): poziom baterii, ładowanie,
temperatura baterii, sygnał zaniku zasilania, SMS i mowa. Wymaga vclu 1.16. [English](README.md)

Do czego to jest: stary telefon jako jedyny sterownik w domku letniskowym albo w garażu.
Bateria jest jego zasilaczem awaryjnym, a karta SIM łączem przez LTE, więc gdy zniknie prąd,
telefon dalej działa i może wysłać SMS. Plugin widzi tylko telefon, na którym działa vclu,
nie tablet na ścianie ani Twój telefon w kieszeni.

## Co jest potrzebne

- vclu zainstalowane w Termuksie na tym telefonie;
- aplikacja **Termux:API** z tego samego źródła co Termux (F-Droid albo GitHub; aplikacje
  z różnych źródeł nie współpracują);
- w Termuksie: `pkg install termux-api`;
- w panelu vclu: Pluginy → Android → zgoda na **telefon** (bateria, mowa) i **SMS**. Bez nich
  plugin działa, ale nic nie odczyta ani nie wyśle.

Poza Termuksem (np. vclu na Raspberry Pi) każde wywołanie kończy się błędem „not available”,
a wartości zostają puste.

## Użycie

```lua
local android = Plugin.getPlugin("@vclu/android")

-- powerLossDelay: po ilu sekundach bez ładowania uznać, że nie ma prądu (domyślnie 120)
local tel = android:create({ id = "telefon", powerLossDelay = 120 })

tel:battery()       -- poziom baterii w %
tel:isCharging()    -- true / false
tel:temperature()   -- °C
tel:powerLost()     -- true, gdy brak prądu
```

Bateria jest odczytywana co minutę. Gdy telefon przestanie się ładować, plugin odlicza
`powerLossDelay` sekund i w tym czasie sprawdza baterię co 15 s. Jeśli ładowanie nie wróci,
`powerLost()` daje `true` i rusza zdarzenie `power_loss`. Gdy ładowanie wróci, `powerLost()`
wraca do `false` i rusza `power_restored`. Telefon uruchomiony już na baterii nie zgłasza
zaniku: liczy się tylko przejście z ładowania na brak ładowania.

Plugin sam nikomu nie wysyła SMS-a. Kto i kiedy dostaje wiadomość, decydujesz w swoim module.

## Urządzenia

Każda wartość jest sensorem, który możesz wystawić do Home Assistanta, Apple Home albo na
dashboard:

| `tel:sensor(...)` | Wartość |
|---|---|
| `"battery"` | poziom baterii, % |
| `"charging"` | ładuje się: `true` / `false` |
| `"temperature"` | temperatura baterii, °C |
| `"power_loss"` | brak prądu: `true` / `false` |

```lua
expose(tel:sensor("battery"), "number", { name = "Bateria telefonu", unit = "%", area = "Domek" })
expose(tel:sensor("power_loss"), "binary_sensor", { name = "Brak prądu", area = "Domek" })
```

## SMS i mowa

```lua
android:sms("+48600100200", "Domek: brak prądu", function(ok, err) end)
android:speak("Brak prądu")
```

SMS idzie na jeden numer, tekst ma najwyżej 160 znaków, a plugin może wysłać najwyżej 10 SMS-ów
na godzinę (limit vclu). SMS kosztuje tyle, ile liczy operator.

Asystent głosowy i agenci mają dwie akcje: `sms` (`number`, `text`; zawsze pyta o
potwierdzenie) i `speak` (`text`).

## Przykład: brak prądu → SMS

`modules/domek/init.lua`:

```lua
local android = Plugin.getPlugin("@vclu/android")
local tel = android:create({ id = "telefon", powerLossDelay = 120 })

local NUMER = "+48600100200"

tel:on("power_loss", function(s)
    android:sms(NUMER, "Domek: brak prądu. Bateria telefonu " .. tostring(s.battery) .. "%.")
end)

tel:on("power_restored", function()
    android:sms(NUMER, "Domek: prąd wrócił.")
end)
```

## Przykład: bateria między 40 a 80 %

Telefon cały czas na ładowarce szybciej zużywa baterię. Gdy ładowarka jest w gniazdku
sterowanym (Tasmota, Shelly), moduł może ją włączać przy 40 % i wyłączać przy 80 %:

```lua
local ladowarka = Plugin.getPlugin("@vclu/tasmota"):device({ ip = "192.168.43.50" }):relay(1)

tel:sensor("battery"):onChange(function(poziom)
    if poziom == nil then return end
    if poziom <= 40 then
        tel:chargerOff(false)   -- ładowanie ma wrócić
        ladowarka:switchOn()
    elseif poziom >= 80 then
        tel:chargerOff(true)    -- wyłączam celowo, to nie brak prądu
        ladowarka:switchOff()
    end
end)
```

`tel:chargerOff(true)` mówi pluginowi, że ładowarkę wyłączyłeś celowo, więc brak ładowania nie
jest zanikiem prądu. `tel:chargerOff(false)` czeka, aż ładowanie wróci: jeśli nie wróci w ciągu
`powerLossDelay`, to jest brak prądu. Dopóki ładowarka jest wyłączona, telefon nie widzi zaniku
po baterii; zobaczy go najpóźniej przy 40 %. Wcześniej podpowie to samo gniazdko: bez prądu
znika z sieci (`ladowarka:isOnline()`).

Z gniazdkiem Shelly albo ładowarką za wyjściem Grentona jest tak samo, zmienia się tylko
przełączanie, np. `_:get("CLU212345678.DOU0001"):switchOn()`.
