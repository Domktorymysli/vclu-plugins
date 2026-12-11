# Urządzenia

Widgety urządzeń na dashboard, rysowane jako sceny w wyglądzie vclu: rekuperator, pompa ciepła, klimatyzator, roleta, fotowoltaika z magazynem, ładowarka samochodu, licznik energii, strefy alarmu, brama, odtwarzacz i zegar. Każdy widget rysuje to, co mu podasz, a resztę pomija. Sam niczego nie przełącza: każdy przycisk, suwak i pokrętło wywołuje Twoją funkcję z `opts.actions`. Plugin nie ma konfiguracji w panelu i nie potrzebuje uprawnień.

Wymaga vclu 1.15 lub nowszego. [English](README.md)

Widgety używają tylko kolorów motywu aplikacji, więc idą za jasnym i ciemnym trybem i pasują do innych kafelków. Teksty są po polsku, z tłumaczeniem na angielski; panel pokazuje język oglądającego.

## Jak postawić widget

```lua
:widget('devices.<widget>', id, label, options, { actions = { ... } })
```

- **Opcje** to odczyty i ustawienia. Odczyt to obiekt domu (`_:get('CLU212345678.ONE0001')`), funkcja zwracająca wartość albo stała. vclu sprawdza opcje w Twojej linii.
- **Akcje** to Twoje funkcje. Stuknięcie albo przeciągnięcie wywołuje funkcję swojej akcji z wartością (liczbą, nazwą trybu, true/false). Widget decyduje, co wysyła, a Twoja funkcja, co robi dom; sama sprawdza wartość, którą dostaje.
- Akcja, której nie podpiąłeś, niczego nie robi i odpowiada podpowiedzią, jak ją podpiąć.
- **Twoja funkcja sama sprawdza wartość**: zaokrągla ją do tego, co przyjmuje urządzenie, ogranicza do zakresu, a resztę pomija, jak w przykładach. vclu przepuszcza to, co rysunek może wysłać, ale stuknięcie, które wysyła wartość odczytaną z domu (stan włączony/wyłączony), może nieść dowolną wartość.
- `title` zmienia nazwę narysowaną u góry kafelka (etykietę pokazują klienci, którzy nie rysują scen).

Ścieżki obiektów to numer seryjny CLU i ID obiektu, takie jak na liście obiektów w panelu vclu (tu przykładowe).

## Rekuperator: `recuperator`

Wentylator, który kręci się szybciej z każdym biegiem, cztery temperatury powietrza, znaczniki bypassu i filtra oraz pasek biegów do stuknięcia albo przeciągnięcia.

Tu bieg jest cechą użytkownika CLU (`reku_bieg`), jak często bywa, gdy rekuperator czyta się po Modbusie:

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

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `speed` | Bieg wentylatora, od 0 do `max` (wymagana) | |
| `max` | Najwyższy bieg, 1-10 | 4 |
| `outdoor`, `supply`, `extract`, `exhaust` | Temperatury w °C: czerpnia (powietrze z zewnątrz), nawiew do pokoi, wywiew z pokoi, wyrzutnia. Każda jest rysowana tylko, gdy ją podasz | brak |
| `bypass` | Włączony (true, liczba różna od 0, `"on"`): znacznik „Bypass” | brak |
| `filter` | Włączony: ostrzeżenie „Wymień filtr” | brak |
| `title` | Nazwa u góry | `Rekuperator` |

| Akcja | Wartość |
|-------|---------|
| `set_speed` | Bieg stuknięty albo przeciągnięty, od 0 do `max`. Twoja funkcja sama go zaokrągla i ogranicza, jak w przykładzie |

Na biegu 0 wentylator stoi. Przy włączonym w systemie ograniczeniu ruchu nic się nie kręci.

## Pompa ciepła: `heatpump`

Jednostka zewnętrzna z wentylatorem, który kręci się, gdy pracuje sprężarka, temperatury wody, na zewnątrz i ciepłej wody, moc, stan (praca, sprężarka, odszranianie, postój), nastawa i przyciski trybów z Twojej listy.

Tu tryb jest liczbą w cesze użytkownika (0 wyłączona, 1 grzanie, 2 ciepła woda), więc funkcje go tłumaczą:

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

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `mode` | Obecny tryb jako tekst: `off`, `heat`, `cool`, `auto` albo `dhw` (ciepła woda użytkowa) | brak |
| `modes` | Przyciski trybów, w tej kolejności, np. `{ 'heat', 'dhw', 'off' }`. Bez tej opcji tryb jest pokazany jako odczyt | brak |
| `flow` | Temperatura wody (zasilania), °C | brak |
| `outdoor` | Temperatura na zewnątrz, °C | brak |
| `dhw` | Temperatura zasobnika ciepłej wody, °C | brak |
| `setpoint` | Nastawa, °C: suwak z − i + | brak |
| `setpoint_range` | Najniższa i najwyższa nastawa | `{ 20, 55 }` |
| `step` | Krok nastawy | 0,5 |
| `running`, `compressor`, `defrost` | Stany włączony/wyłączony; nagłówek pokazuje najważniejszy | brak |
| `power` | Moc w W | brak |
| `title` | Nazwa u góry | `Pompa ciepła` |

| Akcja | Wartość |
|-------|---------|
| `set_mode` | Stuknięty tryb: jeden z `modes`. Twoja funkcja sprawdza, czy go zna |
| `set_temp` | Nastawa ustawiona suwakiem, w `setpoint_range`. Twoja funkcja sama ją ogranicza i zaokrągla |
| `step_temp` | − i +: `-step` albo `step`. Twoja funkcja dodaje go do obecnej nastawy i ogranicza wynik, jak w przykładzie |

## Klimatyzator: `aircon`

Jednostka wewnętrzna z powietrzem, które płynie, gdy jest włączona (w kolorze ostrzeżenia przy grzaniu), duża nastawa, temperatura w pokoju, przycisk włącz/wyłącz, bieg wentylatora i przyciski trybów.

Tu stan klimatyzatora jest w cechach użytkownika CLU, tryb jako tekst (`'cool'`, `'heat'`, ...):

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

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `on` | Włączony/wyłączony (wymagana) | |
| `mode` | Obecny tryb: `cool`, `heat`, `dry`, `fan` albo `auto` | brak |
| `modes` | Przyciski trybów, w tej kolejności. Bez tej opcji tryb jest pokazany obok przycisku włącz/wyłącz | brak |
| `setpoint` | Nastawa, °C | brak |
| `setpoint_range` | Najniższa i najwyższa nastawa | `{ 16, 30 }` |
| `step` | Krok nastawy | 0,5 |
| `room` | Temperatura w pokoju, °C | brak |
| `fan` | Bieg wentylatora: 0 to automatyczny, potem od 1 do `fan_max` | brak |
| `fan_max` | Najwyższy bieg wentylatora, 1-7 | 3 |
| `title` | Nazwa u góry | `Klimatyzator` |

| Akcja | Wartość |
|-------|---------|
| `power` | Stan, na który przełączyć: `false`, gdy jest włączony, `true`, gdy wyłączony, nic (`nil`) przed pierwszym odczytem. Twoja funkcja sprawdza, czy to true albo false |
| `set_mode` | Stuknięty tryb: jeden z `modes`. Twoja funkcja go sprawdza |
| `set_temp`, `step_temp` | Jak przy pompie ciepła |
| `set_fan` | Bieg wentylatora, od 0 (automatyczny) do `fan_max`. Twoja funkcja go zaokrągla i ogranicza |

## Roleta: `roller`

Okno z roletą, która zasłania je od góry, pozycja, przyciski w górę, stop i w dół oraz nachylenie lamel.

**Pozycja 100 to roleta całkiem otwarta, 0 całkiem zamknięta**, jak w Grentonie i w widgecie rolety vclu. Nachylenie lamel 0 to otwarte, 90 zamknięte. Urządzenie, które liczy odwrotnie, odwracasz w swoich funkcjach: `position = function() return 100 - r:getPosition() end` i `set_position = function(v) r:setPosition(100 - v) end`.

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

`state` i `tilt` podajesz tak samo, jeśli Twoja roleta je zgłasza; funkcją możesz podać dowolny odczyt.

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `position` | Od 0 (zamknięta) do 100 (otwarta). Ustawiasz ją, przeciągając uchwyt obok okna (wąski pasek, więc strona dalej się przewija nad oknem). Przed pierwszym odczytem roleta jest narysowana zamknięta | brak |
| `state` | Ruch: 0 stoi, 1 jedzie w górę, 2 jedzie w dół. Podświetla przycisk ruchu | brak |
| `tilt` | Nachylenie lamel, od 0 (otwarte) do 90 (zamknięte): suwak, a lamele grubieją, gdy się zamykają | brak |
| `title` | Nazwa u góry | `Roleta` |

| Akcja | Wartość |
|-------|---------|
| `open`, `stop`, `close` | brak |
| `set_position` | Od 0 do 100, jak przeciągnięto (góra uchwytu to 100). Twoja funkcja go zaokrągla i ogranicza |
| `set_tilt` | Od 0 do 90, co 5. Twoja funkcja go ogranicza |

## Fotowoltaika: `pv`

Panele, dom, sieć i magazyn wokół falownika, połączone strumieniami, których kreski płyną w stronę przepływu energii, tym szybciej, im jej więcej. Strumień sieci jest zielony, gdy energia płynie do sieci. Rysowane są tylko części, które podasz. Widget tylko pokazuje, nie ma akcji.

Moce są w W, ze znakiem: **grid** dodatni to pobór z sieci, ujemny oddawanie do niej; **battery** dodatni to ładowanie, ujemny rozładowanie. Urządzenie, które liczy odwrotnie, odwracasz w funkcji: `grid = function() return -x:getValue() end`.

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

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `pv` | Moc z paneli, W | brak |
| `load` | Moc, którą zużywa dom, W | brak |
| `grid` | Moc sieci, W: + pobór, − oddawanie | brak |
| `battery` | Moc magazynu, W: + ładowanie, − rozładowanie | brak |
| `soc` | Naładowanie magazynu, % | brak |
| `yield` | Energia wyprodukowana dziś, kWh | brak |
| `max` | Moc w kW, przy której strumienie płyną najszybciej | 10 |
| `title` | Nazwa u góry | `Fotowoltaika` |

## Ładowarka samochodu: `charger`

Ładowarka ścienna z pierścieniem, który świeci podczas ładowania, przewód do samochodu z płynącą energią, moc, energia tej sesji, godzina wyłączenia oraz Start i Stop.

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

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `charging` | Włączony, gdy ładuje (stycznik) | brak |
| `connected` | Włączony, gdy samochód jest podłączony; bez tej opcji samochód jest zawsze narysowany | brak |
| `power` | Moc ładowania, W | brak |
| `energy` | Energia tej sesji, kWh | brak |
| `off_at` | Kiedy ładowanie się wyłączy: minuty do końca (liczba) albo tekst, np. `"22:30"` | brak |
| `title` | Nazwa u góry | `Ładowarka` |

| Akcja | Wartość |
|-------|---------|
| `start`, `stop` | brak |

Ładowanie kosztuje, więc przykład pyta przed każdym stuknięciem (`remote = { confirm = true }`, dla oglądających przez chmurę); dashboard z `:auth('pin')` pyta też o PIN.

## Licznik energii: `meter`

Moc na wskaźniku, energia dziś i w tym miesiącu, energia oddana do sieci i jej wartość przy cenie za kWh, którą podasz (np. cenie rynkowej, po jakiej rozliczana jest Twoja energia). Widget tylko pokazuje, nie ma akcji.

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

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `power` | Moc, W; ujemna, gdy energia płynie do sieci (wskaźnik robi się zielony) | brak |
| `max` | Moc na końcu wskaźnika, kW (jak `max` w `pv`) | 10 |
| `today`, `month` | Energia dziś i w tym miesiącu, kWh | brak |
| `exported` | Energia oddana do sieci, kWh | brak |
| `price` | Ile wart jest jeden kWh oddany do sieci; razem z `exported` pokazuje wartość | brak |
| `currency` | Pisana po wartości, do 8 znaków, bez `%` | `zł` |
| `title` | Nazwa u góry | `Licznik energii` |

## Alarm: `alarm`

Strefy alarmu i ich stan (uzbrojona, rozbrojona, alarm), stan całości i ostatnie naruszenie. Tylko do podglądu: z tego widgetu niczego się nie uzbraja ani nie rozbraja.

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

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `zones` | Nazwy stref, od 1 do 8 (wymagana) | |
| `zone1` ... `zone8` | Stan każdej strefy: `'armed'`, `'disarmed'`, `'alarm'`, albo true/false, albo 0 (rozbrojona), 1 (uzbrojona), 2 (alarm) | brak |
| `last` | Ostatnie naruszenie, jako tekst | brak |
| `title` | Nazwa u góry | `Alarm` |

## Brama: `gate`

Brama garażowa, która zwija się do góry, albo brama przesuwna, która odjeżdża w bok, według stanu albo pozycji, strzałka w czasie ruchu, jak długo jest otwarta oraz otwórz, stop i zamknij.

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

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `kind` | `'garage'` (brama w górę) albo `'sliding'` (przesuwna) | `'garage'` |
| `state` | `'open'`, `'opening'`, `'closed'`, `'closing'` albo `'stopped'` | brak |
| `position` | Od 0 (zamknięta) do 100 (otwarta); rysowana zamiast tej ze stanu | brak |
| `opened_at` | Kiedy się otworzyła, jako `os.time()`: pokazuje „otwarta od N min”, dopóki się nie zamknie | brak |
| `title` | Nazwa u góry | `Brama` |

| Akcja | Wartość |
|-------|---------|
| `open`, `stop`, `close` | brak |

Brama porusza czymś ciężkim: przykład pyta przed każdym stuknięciem (`remote = { confirm = true }`), a `:auth('pin')` na dashboardzie dodaje PIN. Stuknięcia w rysowanym widgecie nie umieją jeszcze wymagać przytrzymania; gdy bramę trzeba otwierać przytrzymaniem, użyj wbudowanego w vclu `section:gate` z `opts.hold`.

## Odtwarzacz: `player`

Okładka, tytuł i wykonawca, źródło i strefa, poprzedni, odtwarzaj/pauza i następny oraz pokrętło głośności, które kręcisz, przeciągając wokół niego. Przykład używa pluginu [musiccast](../musiccast/); każdy odtwarzacz działa przez Twoje funkcje.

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

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `playing` | Włączony, gdy gra (`'play'` liczy się jako włączony, `'pause'` i `'stop'` jako wyłączony) | brak |
| `track`, `artist` | Teksty | brak |
| `cover` | Obrazek z biblioteki obrazków vclu jako `'media:<nazwa>'`; adres obrazka w sieci nie jest pokazywany | brak |
| `volume` | Głośność, od 0 do `volume_max` | brak |
| `volume_max` | Najwyższa głośność, 1-1000 | 100 |
| `source`, `zone` | Teksty: źródło pod wykonawcą, strefa u góry | brak |
| `title` | Nazwa u góry | `Muzyka` |

| Akcja | Wartość |
|-------|---------|
| `play_pause` | Z opcją `playing`: `false`, gdy gra (pauza), `true`, gdy nie gra (odtwarzaj), nic (`nil`) przed pierwszym odczytem. Bez `playing`: nic, więc Twoja funkcja przełącza |
| `next`, `prev` | brak |
| `set_volume` | Od 0 do `volume_max`, jak przekręcono. Twoja funkcja ją zaokrągla i ogranicza |

## Zegar: `clock`

Zegar ze wskazówkami: tarcza z kreskami godzin i minut, wskazówka godzinowa i minutowa, a jeśli chcesz, cyfry, dzień tygodnia i dzień miesiąca w okienku i nazwa pod środkiem, np. miasto. Pokazuje czas w strefie vclu (`datetime.setTimezone` w `modules/init.lua`) albo w tej, którą podasz. Nie ma akcji i niczego nie czyta z domu.

```lua
Dashboard.new('dom'):section('Salon', 'house')
  :widget('devices.clock', 'zegar', 'Zegar', { numbers = 'quarters', date = true })
  :widget('devices.clock', 'nowy_jork', 'Nowy Jork', { timezone = 'America/New_York', title = 'Nowy Jork' })
:build()
```

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `timezone` | Strefa: nazwa, np. `'Europe/Warsaw'`, `'Europe/London'`, `'America/New_York'`, `'Asia/Tokyo'`, albo przesunięcie `'UTC+2'`, `'UTC-3:30'`. Zegar zna główne strefy Europy, Stanów Zjednoczonych, Toronto i Vancouver z czasem letnim i kilka stref bez niego (nieznana nazwa to błąd na kafelku); inne miejsce podaj przesunięciem, które nie zmienia się z czasem letnim | strefa vclu |
| `numbers` | Cyfry na tarczy: `'quarters'` (12, 3, 6, 9) albo `'all'` | brak |
| `date` | `true`: dzień tygodnia i dzień miesiąca w okienku | `false` |
| `title` | Nazwa pod środkiem, np. miasto | brak |

Wskazówki przesuwają się przy każdym odczycie dashboardu (domyślnie co 2 sekundy), minutowa o jedną piątą stopnia, więc ruchu nie widać. Zegar jest dokładny co do minuty; nie ma sekundnika.

## Błędy

Opcja złego typu, np. `max = 'cztery'`, brak wymaganej albo opcja, której widget nie ma, zatrzymuje moduł z numerem linii, jak każdy błąd w module. Wartość spoza zakresu (`max = 20`, tryb, którego urządzenie nie zna, malejący `setpoint_range`) nie zatrzymuje modułu: kafelek pokazuje błąd z nazwą opcji, a reszta dashboardu działa.

Odczyt jeszcze nieznany, np. zaraz po starcie, zanim CLU go przyśle, jest pokazany jako `–`.

## Dodawanie urządzenia

Nowe widgety urządzeń trafiają do tego pluginu, nie do samego vclu. `init.lua` ma dwie części:

1. **Zestaw**: wspólne pomocniki wyglądu vclu. `header` (ikona i nazwa), `status` (stan po prawej stronie nagłówka), `reading` i `readings` (etykieta nad wartością, ułożone w siatkę), `button` (okrągły przycisk z ikoną albo znakiem, podświetlany zmienną), `pillButton`, `motionButtons` (w górę, stop, w dół), `slider`, `setpoint` (suwak między − i +), `levels` (segmenty biegów), `pills` (przyciski trybów), `chip` (znacznik), `fan` (kręcący się wentylator), `node` i `stream` (przepływ energii), `glyph` (kształty, których nie ma wśród ikon: strzałki, odtwarzaj, pauza, nuta), i pomocniki wartości `num`, `on`, `on3` (nil przed pierwszym odczytem), `word`, `hint`. Używają tylko tokenów motywu (`$accent`, `$raised`, `$text2`, ...).
2. **Jedna sekcja na urządzenie**, rejestrowana przez `device(nazwa, spec)`: `spec` jest taki jak w `plugin:widget` (`options`, `draw`, `values`, `actions`), plus `en`, czyli angielskie wersje tekstów urządzenia.

Przy nowym urządzeniu:

- Opcje: każdy odczyt to opcja `value`; `required` tylko to, bez czego widget nie ma sensu. `draw` sprawdza zakresy i listy i zgłasza błąd z nazwą opcji.
- W `draw` rysuj część tylko wtedy, gdy użytkownik podał jej opcję: `local has = giver(o, given)`, potem `if has("supply") then ... end`. Obiekt domu może mieć jeszcze `nil`, gdy działa `draw`, więc sprawdzaj `given`, nie wartość.
- `values` zamienia opcje na zmienne sceny przez `num`, `on` i `word`. Rzeczy podświetlane rysuj na stałym tle (`lit(key, when, "$accent", "$accent/00")`), bo zmienna jeszcze nieodczytana nie daje koloru.
- Stuknięcie wysyła stały `arg` (tryb, krok); `arg` powiązany ze zmienną tylko dla stanu, np. włączony/wyłączony, i bez wartości, dopóki stan nie jest znany.
- Każde stuknięcie i przeciągnięcie ma polski `label`; jego angielską wersję dopisz do `en`. Każda akcja ma w `actions` funkcję `hint(nazwa)`, więc postawiony widget działa, zanim użytkownik ją podepnie. Plugin nigdy sam nie działa na dom.
- Scena ma 400 szerokości i najwyżej około 300 wysokości (lista, np. strefy alarmu, może urosnąć do 400), a miejsca do stuknięcia co najmniej około 36 jednostek.
- Dopisz testy w `test.lua`: odrzucane opcje, regiony z akcjami, wartości i to, że każdy polski tekst ma angielski (robi to wspólne sprawdzenie `common`).
- Używaj tylko tego, co słownik scen ma dziś (`docs/scene-contract.md` w vclu). Warstwy i `s:embed` nie są jeszcze dostępne.
