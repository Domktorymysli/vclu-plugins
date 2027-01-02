# Akwarium

Akwarium na dashboard: cały obsadzony zbiornik z rybami, roślinami, skałami i lampą. Woda i ściana za nim przyjmują kolor i jasność prawdziwej lampy, a ryby płyną szybciej, gdy woda jest cieplejsza. Możesz zostawić gotową aranżację albo odtworzyć swoje akwarium. Wszystko ustawiasz w opcjach widgetu. Plugin nie ma konfiguracji w panelu, nie potrzebuje uprawnień i sam nic w domu nie zmienia.

Wymaga vclu 1.15 lub nowszego. Od vclu 1.17 zaraz po instalacji masz dashboard „Akwarium (pokaz)” z całym zbiornikiem i lampą, która idzie za porą dnia. Nie łączy się on z niczym w domu.

Najprościej na własnym dashboardzie:

```lua
Dashboard.new('akwarium'):section('Akwarium', 'water')
  :widget('aquarium.tank', 'akwa', 'Akwarium', {})
:build()
```

Jest też prosty, mniejszy widget [`aquarium.aquarium`](#prosty-widget-aquariumaquarium).

## Cały zbiornik: `aquarium.tank`

Całe akwarium od przodu: lampa na linkach, tafla, rury filtra i to, co sam posadzisz.

```lua
local lampa = _:get('CLU212345678.DIM7401')

Dashboard.new('akwarium'):section('Akwarium', 'water')
  :widget('aquarium.tank', 'akwa', 'Akwarium', {
      light = lampa,
      fish  = { { kind = 'neon', count = 11 } },
      scape = {
          { type = 'stems', x = { 30, 95 }, height = { 60, 65, 90, 95 }, leaf = 'short' },
          { type = 'stems', x = { 2, 28 }, height = { 95, 80 }, leaf = 'long' },
          { type = 'rock', x = 72, width = 15, height = 54, color = '#a8695f' },
          { type = 'lawn', x = { 24, 100 } },
      },
  })
:build()
```

Ścieżki obiektów to numer seryjny CLU i ID obiektu, takie jak na liście obiektów w panelu vclu (tu przykładowe).

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `light` | Lampa: ściemniacz (0–1), przekaźnik, `true` albo `"on"`. Na dole pokazuje się jasność, a w słabszym świetle akwarium ciemnieje | zawsze jasno |
| `light_color` | Kolor światła `#rrggbb`, np. funkcja, która go zwraca | biały |
| `light_name` | Nazwa lampy na dolnym pasku | `Światło` |
| `status` | Krótki tekst obok jasności, np. „harmonogram” | brak |
| `controls` | Czy sterowanie światłem jest otwarte. Dodaje przycisk „Steruj światłem”, który wywołuje Twoją funkcję `toggle_controls` | bez przycisku |
| `temp` | Temperatura wody w °C: obiekt z `getValue`, funkcja albo liczba. Pokazuje termometr, ryby płyną szybciej w cieplejszej wodzie | brak |
| `temp_range` | Przy jakich temperaturach ryby płyną najwolniej i najszybciej | `{ 18, 30 }` |
| `fish` | Lista grup ryb: `{ kind = 'neon', count = 11, size = 1 }` albo z kolorem `color = '#3fa9f5'`. Grupa z kilkoma rybami płynie ławicą, pojedyncza ryba pływa sama. Najwyżej 30 ryb w grupie i 40 razem, `size` od 0,5 do 3. `{}` to akwarium bez ryb | 11 neonów |
| `scape` | Co jest w środku, lista poniżej (najwyżej 16 pozycji) | gotowa aranżacja |
| `wall`, `soil` | Kolor ściany i podłoża | szary fiolet, brąz |
| `pipes` | `false`: bez rur filtra | `true` |
| `co2` | `true`: dyfuzor CO2 z bąbelkami | `false` |
| `seed` | Inna liczba całkowita to inny układ liści i łodyg | 1 |

Pozycje w `scape`. `x` to miejsce w procentach od lewej, `width` i `height` to procenty szerokości i głębokości wody (3–100). Rośliny łodygowe są zawsze za rybami, reszta przed nimi. W obu grupach późniejsza pozycja zasłania wcześniejszą.

| `type` | Co rysuje | Klucze |
|--------|-----------|--------|
| `stems` | Rośliny łodygowe | `x` (`{ od, do }` albo jedno miejsce), `height` (liczba albo lista wysokości od lewej do prawej), `leaf`: `long`, `short`, `moss` albo `broad`, `density` 0,3–2, `color` i `tip` (kolor na dole i na czubku) |
| `rock` | Skała | `x`, `width`, `height`, `color`, `shape` 1 albo 2, `moss = true` |
| `bush` | Gęsty krzak przy dnie | `x`, `width`, `height`, `color`, `tip` (młode liście) |
| `lawn` | Trawnik | `x = { od, do }`, `color`, `tip` |
| `gravel` | Żwirek | `x = { od, do }`, `color` |

### Sterowanie światłem pod akwarium

Przycisk pokazuje i chowa inny widget na tym samym dashboardzie, tu suwak jasności:

```lua
local lampa = _:get('CLU212345678.DIM7401')
local otwarte = false

Dashboard.new('akwarium'):section('Akwarium', 'water')
  :widget('aquarium.tank', 'akwa', 'Akwarium', {
      light = lampa, controls = function() return otwarte end,
  }, {
      actions = { toggle_controls = function() otwarte = not otwarte end },
  })
  :slider('jasnosc', 'Jasność', 0, 100, function() return lampa:getValue() * 100 end,
      function(v) lampa:setValue(v / 100) end, { visible = function() return otwarte end })
:build()
```

Otwarte sterowanie widać na wszystkich ekranach z tym dashboardem.

## Prosty widget: `aquarium.aquarium`

Mniejsze, umowne akwarium. Światło i napowietrzanie pokazują swój stan i mają przyciski, a grzałka świeci, kiedy grzeje.

```lua
local lampa = _:get('CLU212345678.DOU7401')
local pompa = _:get('CLU212345678.DOU7402')

Dashboard.new('dom'):section('Salon', 'house')
  :widget('aquarium.aquarium', 'akwa', 'Akwarium', {
      temp   = _:get('CLU212345678.ONE7401'),
      light  = lampa,
      pump   = pompa,
      heater = _:get('CLU212345678.DOU7403'),
      fish   = { { color = '#3fa9f5', count = 8 }, { color = '#f2545b', size = 1.7 } },
  }, {
      actions = {
          toggle_light = function() lampa:switch() end,
          toggle_pump  = function() pompa:switch() end,
      },
  })
:build()
```

Najprostsze akwarium to `:widget('aquarium.aquarium', 'akwa', 'Akwarium', {})`: woda, rośliny i dwa rodzaje ryb, bez niczego z domu.

### Opcje

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `temp` | Temperatura wody w °C: obiekt z `getValue`, funkcja albo liczba. Pokazuje termometr, ryby płyną szybciej w cieplejszej wodzie | brak |
| `light` | Światło: włączone, gdy wartość to `true`, liczba różna od 0 albo `"on"`. Bez światła akwarium ciemnieje, jest też przycisk | brak |
| `pump` | Napowietrzanie: bąbelki, gdy pracuje, i przycisk. Bez tej opcji bąbelki lecą cały czas | brak |
| `heater` | Grzałka: świeci na pomarańczowo, gdy grzeje | brak |
| `water` | Kolor wody (`#rrggbb`); góra wychodzi jaśniejsza, dno ciemniejsze | `#14505a` |
| `fish` | Lista grup ryb, jak w `aquarium.tank` | niebieska ławica i czerwona ryba |
| `plants` | Liczba roślin, 0–16 | 12 |
| `temp_range` | Przy jakich temperaturach ryby płyną najwolniej i najszybciej | `{ 18, 30 }` |
| `seed` | Inna liczba całkowita to inny układ roślin i ławic | 1 |
| `buttons` | `false`: bez przycisków, sam podgląd | `true` |

## Przyciski

Przycisk wywołuje Twoją funkcję z `opts.actions`. Plugin dostaje obiekty z domu tylko do odczytu, więc to Twój moduł decyduje, co przycisk przełącza. Jeśli funkcji nie podasz, przycisk niczego nie przełącza, tylko pokazuje podpowiedź, jak ją dodać. W `aquarium.aquarium` `buttons = false` ukrywa oba przyciski.

Dostęp działa jak przy innych widgetach: `remote = 'readonly'` albo `remote = { confirm = true }` w piątym argumencie ogranicza przyciski przez chmurę i aplikacje.

## Błędy

Opcja złego typu, np. `plants = 'dużo'`, zatrzymuje moduł z numerem linii, tak jak każdy inny błąd w module. Wartość spoza zakresu, np. `count = 50`, `plants = 20` albo kolor ryby `'red'`, nie zatrzymuje modułu: kafelek pokazuje błąd z nazwą opcji, a reszta dashboardu działa.

Termometr i przyciski pojawiają się także wtedy, gdy obiekt z domu nie ma jeszcze wartości, na przykład zaraz po starcie, zanim CLU ją przyśle.
