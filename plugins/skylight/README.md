# Skylight Hyperbar

Lampy akwariowe Skylight Hyperbar sterowane lokalnie, przez to samo HTTP, z którego korzysta
aplikacja SLcontrol. Bez chmury i bez logowania.

Odczyt sprawdzony na H-BAR FXS (firmware 1.8.2) i H-BAR FXL (1.7.5), sterowanie na H-BAR FXS.
Inne lampy Skylight nie były sprawdzane.

## Użycie

Ustaw lampie stały adres IP w routerze, a potem w module:

```lua
local skylight = Plugin.getPlugin("@vclu/skylight")
local lampa = skylight:create({ id = "akwarium", ip = "192.168.1.60", name = "Akwarium" })

expose(lampa, "dimmer", { path = "skylight.akwarium", name = "Akwarium", area = "Salon" })

lampa:auto()              -- harmonogram zapisany w lampie
lampa:manual("B5", 60)    -- kolor z palety SLcontrol i jasność w %
lampa:off()
```

- **Włączenie** (`switchOn`, „włącz” w Apple Home i Home Assistant) wraca do harmonogramu lampy.
  Gdy harmonogram ma o tej porze ciemno, lampa zostaje zgaszona; świeci od razu po ustawieniu jasności.
- **Zmiana jasności** przechodzi w tryb ręczny z kolorem, który lampa ma w tej chwili.
- **Wyłączenie** zatrzymuje też harmonogram: lampa nie zapali się rano, dopóki nie wywołasz `auto()`.
- **Tryb ręczny** może sam wrócić do harmonogramu po godzinie, zależnie od ustawienia w SLcontrol.
- Harmonogram w lampie jest tylko odczytywany. Zmieniasz go w SLcontrol.

Po każdej komendzie wtyczka odczytuje lampę i sprawdza, czy ją przyjęła. Jeśli nie, zapisuje
ostrzeżenie w logu i przekazuje błąd do funkcji zwrotnej.

## Kafelek na dashboard i w aplikacji

```lua
Dashboard.new("akwarium"):name("Akwarium")
    :section("Lampa", "lightbulb")
    :widget("skylight.lamp", "akwarium", "Akwarium", { lamp = "akwarium" })
    :build()
```

`lamp` to `id` z `create`; `title` zmienia nagłówek. Układ jest jak w SLcontrol: tryby, paleta kolorów,
jasność z przyciskami − i + oraz wykres dnia z harmonogramu lampy. Dotknięcie koloru albo zmiana jasności
przechodzi w tryb ręczny. Na telefonie dashboard pokazuje się po dodaniu `:remote(true)`.

## API

| Metoda | Opis |
|---|---|
| `auto(cb)`, `off(cb)` | harmonogram, wyłączenie |
| `manual(kolor, jasność, cb)` | tryb ręczny; `nil` zostawia obecny kolor albo jasność |
| `setColour(kolor, cb)`, `setBrightness(0-100)` | jedno z dwojga |
| `switchOn()`, `switchOff()`, `toggle()`, `isOn()` | jak ściemniacz |
| `getValue()` 0..1, `getBrightness()` 0-100, `getMode()`, `getColour()`, `isOnline()` | stan z ostatniego odczytu |
| `getState()` | wszystko: `mode`, `brightness`, `colour`, `hex` (ten kolor jako `#rrggbb`), `channels` (4 kanały LED w %), `schedule`, `model`, `mac`, `online`, `lastError` |
| `onChange(cb)` | zmiana jasności; zwraca funkcję, która wypisuje |
| `refresh(cb)` | odczyt teraz |

`cb(stan, błąd)` jest opcjonalne. `mode` to `auto`, `manual`, `off` albo `demo`.

Opcje `create`: `id` (domyślnie ip), `ip`, `name`, `pollInterval` (s, domyślnie 30, co najmniej 5).

## Kolory

Tak jak w SLcontrol: kolumny 1-10 od zimnych do ciepłych, wiersze A-F od zielonkawych do różowych.
`B5` to neutralna biel, `A1` niebieski, `F1` magenta, `F10` bursztyn. Można też podać numer 0-59.

## Bezpieczeństwo

Lampa nie ma hasła, a jedna z jej stron podaje hasło do WiFi każdemu w sieci. Wtyczka tej strony
nie czyta. Jeśli możesz, trzymaj lampę w osobnej sieci dla urządzeń.

## Źródła

Protokół i tabela kolorów według projektów na licencji MIT:
[skylight-local](https://github.com/b3cksy/skylight-local) (© 2026 b3cksy) i
[home-assistant-skylight-lamp](https://github.com/witold-gren/home-assistant-skylight-lamp)
(© 2026 Witold Greń). Wtyczka nieoficjalna, niezwiązana z producentem lamp.
