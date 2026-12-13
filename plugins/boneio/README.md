# boneIO

Wszystko, co ogłasza sterownik boneIO Black (32x10A, Cover, Cover Mix, 24x16A), w vclu: wyjścia i grupy wyjść, rolety, wejścia i przyciski, czujniki, podłączone do niego urządzenia Modbus (liczniki, rekuperatory, czujniki), termostaty, harmonogramy, wirtualne przełączniki. Wszystko idzie przez MQTT. Na sterowniku nic się nie instaluje, a jego firmware zostaje bez zmian.

## Zanim zaczniesz

Plugin wymaga vclu 1.14 lub nowszego.

Klient MQTT w vclu (Integracje → MQTT → Klient) musi łączyć się z brokerem, do którego publikuje sterownik. Są dwie możliwości:

- **Broker boneIO.** Sterownik ma własnego Mosquitto na porcie 1883. Ustaw w kliencie vclu adres sterownika i zaloguj się kontem `mqtt`; hasło boneIO pokazuje w Ustawienia → MQTT.
- **Wspólny broker** (Mosquitto albo wbudowany w vclu). Ustaw go w boneIO w Ustawienia → MQTT → Zewnętrzny broker.

Prefiks tematów w kliencie zostaw pusty, bo boneIO publikuje pod `boneio/<serial>` i tego nie da się zmienić. W boneIO zostaw włączone **HA Discovery** (domyślnie włączone, prefiks `homeassistant`). Plugin poznaje encje z tych ogłoszeń i je zapamiętuje, więc po restarcie obiekty są dostępne, zanim broker cokolwiek wyśle. MQTT nie pozwala zawęzić ogłoszeń do samego boneIO, więc plugin czyta ogłoszenia wszystkich urządzeń na brokerze (vclu ostrzega o tym przy instalacji). Zostawia tylko te, których temat stanu jest pod `boneio/<serial>/`, i niczego innego nie zapisuje.

Jeśli Home Assistant jest na tym samym brokerze, widzi boneIO bezpośrednio. Wystawienie tych samych encji z vclu do Home Assistanta sprawi, że każda pokaże się tam dwa razy.

## Kreator

Pluginy → boneIO → Konfiguruj daje dwie możliwości:

- **Wybrane z listy.** Kreator pokazuje każdą encję z propozycją: światło jako światło, temperatura z Modbusa jako temperatura, przycisk jako kliknięcia, diagnostyka (CPU, dysk) niewystawiona. Zmień, co chcesz, jeśli chcesz, powiąż wyjście z wyjściem Grentona, i zapisz moduł, który wygeneruje kreator.
- **Wszystko, co boneIO ogłasza.** Moduł wystawia każdą encję w osobnej linii, tak jak proponuje kreator; zakomentuj to, czego nie chcesz. Gdy w boneIO pojawi się nowa encja, uruchom kreator jeszcze raz: pokaże różnice.

## Ręcznie

```lua
local boneio = Plugin.getPlugin("@vclu/boneio")
local black = boneio:device("blk8c7df0")              -- boneio/<serial>

local lamp = black:entity("salon_sufit")                -- id z boneIO
expose(lamp, "light", { path = "boneio.salon", name = "Salon", area = "Salon" })

local button = black:entity("przycisk_salon")
button:onEvent(function(kind, duration)                  -- single, double, long ...
    if kind == "double" then lamp:toggle() end
end)
expose(button, "click", { path = "boneio.przycisk_salon", name = "Przycisk salon" })  -- do Home Assistanta i Apple Home

for _, e in ipairs(boneio:entities()) do                -- albo wszystko w pętli
    if e.type then
        expose(e.object, e.type, { path = e.path, name = e.name, area = e.area, readonly = e.readonly,
            state_class = e.state_class, kinds = e.kinds })
    end
end
```

`boneio:entities(serial)` zwraca dla każdej encji `{ serial, id, kind, type, path, name, area, readonly, unit, state_class, kinds, object }`. `kind` to typ Home Assistanta, który ogłosił boneIO, a `type` to typ, jako jaki vclu ją wystawia (`click` dla przycisku, z rodzajami kliknięć w `kinds`), albo `nil` dla diagnostyki lub tekstu.

| boneIO | Obiekt |
|---|---|
| wyjście, grupa, harmonogram, wirtualny przełącznik, zawór | `getValue()` 1/0, `switchOn()`, `switchOff()`, `toggle()` |
| roleta | `getPosition()` 0 = zamknięta … 100 = otwarta, `getState()` 0 stoi / 1 w górę / 2 w dół, `setPosition(p)`, `open()`, `close()`, `stop()` |
| termostat | `getValue()` temperatura w pomieszczeniu, `getTarget()`, `setSetpoint(t)`, `getMode()`, `setMode("heat" \| "off")`, `getAction()` |
| wejście binarne, przełącznik Modbus tylko do odczytu | `getValue()` 1/0 |
| czujnik, wartość z Modbusa | `getValue()` liczba; moc, energia, napięcie i prąd z licznika idą jako te typy, z jednostką ogłoszoną przez boneIO (`getMeta().unit`) |
| ustawienie (czas działania wyjścia, bieg rekuperatora) | `getValue()`, `setValue(v)` |
| przycisk | `onEvent(fn(kind, duration))` albo `onEvent("OnClick" \| "OnDoubleClick" \| "OnLongPress", fn)`; wystawiany jako `click`: zdarzenie w Home Assistancie i programowalny przełącznik w Apple Home |

Każdy obiekt ma `onChange(fn(value, old))`, które zwraca funkcję do wypisania się, oraz `isOnline()`: false, gdy vclu nie ma brokera, a poza tym zgodnie z ostatnią wolą (last will) sterownika i, dla urządzenia Modbus, jego własną dostępnością.

Komenda sama nie zmienia wartości. Wartość zmienia się, gdy boneIO zgłosi nowy stan, więc przekaźnik, który się nie przełączył, nie pokaże się jako przełączony.

## Diagnoza

Plugin pamięta, co ostatnio przyszło z boneIO, i na prośbę mówi, co jest nie tak. Wystarczy zapytać asystenta, np. „czemu przycisk w kuchni nie działa?”. Asystent wywoła akcję `diagnose` (trzeba ją zezwolić w ustawieniach pluginu). Pokazuje ona:

- czy vclu jest połączone z brokerem i czy boneIO w ogóle się ogłosił;
- sterowniki: online, od kiedy offline, ile razy się rozłączały, firmware i adres;
- komendy, na które boneIO nie odpowiedział w ciągu 3 s, i komendy wysłane, gdy vclu nie było połączone z brokerem;
- ostatnie wiadomości z każdego wejścia (po 10), także z wejść, których nie używa żaden moduł;
- dla jednej encji (`entity`: id z boneIO albo nazwa) jej wartość i ostatnie wiadomości (z wejścia do 50). Encji, której nie używa żaden moduł, vclu zaczyna słuchać dopiero przy tym pytaniu.

Gubienie kliknięć: naciśnij przycisk kilka razy i porównaj liczbę naciśnięć z historią wejścia. Historia jest tylko w pamięci i zaczyna się od startu pluginu.

## Jeszcze nie

- Lamele (tilt) żaluzji.
- Centrale alarmowe, bramy i sterowniki nawadniania boneIO.
- Ściemniacze i linia boneIO ESP: domyślnie mówi przez API ESPHome, nie MQTT.
