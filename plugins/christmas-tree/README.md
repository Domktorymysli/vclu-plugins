# Choinka

Świąteczny widget na dashboard: świerk narysowany z gałęzi i igieł, który świeci razem z prawdziwą choinką. Lampki na rysunku świecą i migoczą, gdy w domu włączone są lampki (albo choinka), a gasną razem z nimi (zostają przygaszone, szklane). Na dole, pod drzewkiem, są małe przyciski w rzędzie (najwyżej trzy), które włączają i wyłączają choinkę, lampki i gwiazdę, a nad nimi widać, ile dni zostało do Wigilii. Wszystko ustawiasz w opcjach widgetu na swoim dashboardzie. Plugin nie ma konfiguracji w panelu, nie potrzebuje uprawnień i sam nic w domu nie zmienia.

To podziękowanie dla społeczności vclu: wesołych świąt!

Wymaga vclu 1.15 lub nowszego.

## Na dashboardzie

```lua
local choinka = _:get('CLU212345678.DOU0001')   -- gniazdko z choinką
local lampki  = _:get('CLU212345678.DOU0002')   -- lampki na oknie albo osobny obwód lampek
local gwiazda = _:get('CLU212345678.DOU0003')   -- gwiazda na szczycie

Dashboard.new('dom'):section('Salon', 'house')
  :widget('christmas-tree.tree', 'choinka', 'Choinka', {
      tree   = choinka,
      lights = lampki,
      star   = gwiazda,
      light_color = 'multi',
      mode   = 'chase',
  }, {
      actions = {
          toggle_tree   = function() choinka:switch() end,
          toggle_lights = function() lampki:switch() end,
          toggle_star   = function() gwiazda:switch() end,
      },
  })
:build()
```

Ścieżki obiektów to numer seryjny CLU i ID obiektu, takie jak na liście obiektów w panelu vclu (tu przykładowe).

Najprostsza choinka to `:widget('christmas-tree.tree', 'choinka', 'Choinka', {})`: drzewko z lampkami, bombkami, gwiazdą, prezentami, śniegiem i odliczaniem, bez niczego z domu i bez przycisków.

Wystarczy też jedno gniazdko: `tree = choinka` i `toggle_tree` w `opts.actions` dają jeden przycisk „Choinka”, a lampki na rysunku świecą tylko wtedy, gdy gniazdko jest włączone.

## Jak świeci

- Lampki na rysunku idą za `lights`, jeśli je podasz. Bez `lights` idą za `tree`. Bez żadnej z tych opcji, albo zanim obiekt przyśle pierwszą wartość, świecą zawsze.
- Gwiazda (albo szpic) idzie za `star`, jeśli je podasz, a bez tej opcji świeci razem z lampkami.
- W trybie `'twinkle'` każda lampka miga po swojemu: siedem grup w rytmach od 0,9 do 2,4 s, przygasa do jednej dziesiątej i rozbłyska z poświatą. W `'chase'` trzy grupy zapalają się po kolei co 0,4 s (pełny obieg 1,2 s).

## Opcje

| Opcja | Co to jest | Domyślnie |
|-------|------------|-----------|
| `tree` | Prawdziwa choinka: obiekt z `getValue`, funkcja albo wartość. Włączona, gdy wartość to `true`, liczba różna od 0 albo `"on"`. Daje przycisk; bez `lights` lampki na rysunku świecą tylko, gdy jest włączona | brak |
| `lights` | Lampki, jeśli włączasz je osobno: drugi przycisk. Lampki na rysunku świecą wtedy, gdy one są włączone, niezależnie od `tree` | brak |
| `star` | Gwiazda na szczycie, jeśli włączasz ją osobno: trzeci przycisk. Czubek świeci według niej; bez tej opcji świeci razem z lampkami | brak |
| `labels` | Napisy na przyciskach, po kolei dla `tree`, `lights`, `star`, do 24 bajtów każdy. Brakujący zostaje domyślny | `{ 'Choinka', 'Lampki', 'Gwiazda' }` |
| `buttons` | `false`: bez przycisków, sam rysunek (lampki dalej idą za domem) | `true` |
| `density` | Jak gęsta jest choinka: `1` (11 pięter gałęzi, 28 lampek), `2` (15 pięter, 42 lampki), `3` (19 pięter, 60 lampek); więcej pięter to gęstsze igły i więcej gałązek z przodu | `2` |
| `light_color` | Kolor lampek: `'warm'` (ciepłe białe), `'cold'` (zimne białe), `'multi'` (kolorowe), `'red'`, `'gold'`, `'blue'` | `'warm'` |
| `mode` | Jak świecą: `'steady'` (stale), `'twinkle'` (migoczą każda po swojemu), `'chase'` (biegną po kolei) | `'twinkle'` |
| `baubles` | Liczba bombek, 0–24, w dwóch rozmiarach, rozłożonych od czubka do dołu; `0` to choinka bez bombek. Układ zmienia `seed` | `16` |
| `bauble_colors` | Kolory bombek po kolei, np. `{ '#d62839', '#f2b544' }`; także tokeny motywu jak `'$accent'` | czerwony, złoty, niebieski, srebrny |
| `topper` | Na szczycie: `'star'` (gwiazda), `'tip'` (szpic), `'none'` (nic) | `'star'` |
| `garland` | Łańcuch z koralików na gałęziach | `true` |
| `presents` | Prezenty pod choinką: `true` to stosik 7 prezentów (różne pudełka, jeden okrągły, kilka na sobie), `false` bez prezentów, albo liczba 0–10. Układ zmienia `seed` | `true` |
| `snow` | Padający śnieg i śnieg na gałęziach | `true` |
| `countdown` | Pod choinką: „5 dni do Wigilii”, „Jutro Wigilia!”, 24.12 „Wigilia!”, 25–26.12 „Wesołych Świąt!”. Liczone według zegara vclu, w jego strefie czasowej | `true` |
| `sky` | Kolor nocnego nieba (`#rrggbb`); góra wychodzi ciemniejsza, dół jaśniejszy | `#1b2f57` |
| `seed` | Inna liczba całkowita to inny kształt gałęzi i inny układ lampek, bombek i migotania | `1` |

Widget jest pionowy (300 × 400), żeby na telefonie choinka była duża. Stoi na nocnym niebie w stałych kolorach, więc wygląda tak samo w jasnym i ciemnym motywie; przyciski biorą kolory z motywu aplikacji.

## Przyciski

Przycisk pojawia się dla każdej z opcji `tree`, `lights` i `star`, którą podasz, i pokazuje, czy obiekt jest włączony. Naciśnięcie wywołuje Twoją funkcję z `opts.actions` (`toggle_tree`, `toggle_lights`, `toggle_star`). Plugin dostaje obiekty z domu tylko do odczytu, więc to Twój moduł decyduje, co przycisk przełącza. Jeśli funkcji nie podasz, przycisk niczego nie przełącza, tylko pokazuje podpowiedź, jak ją dodać. `buttons = false` ukrywa wszystkie przyciski.

Dostęp działa jak przy innych widgetach: `remote = 'readonly'` albo `remote = { confirm = true }` w piątym argumencie ogranicza przyciski przez chmurę i aplikacje.

## Błędy

Opcja złego typu, np. `density = 'gęsta'`, zatrzymuje moduł z numerem linii, tak jak każdy inny błąd w module. Wartość spoza zakresu, np. `density = 4`, `baubles = 30`, `mode = 'blink'` albo kolor bombki `'red'`, nie zatrzymuje modułu: kafelek pokazuje błąd z nazwą opcji, a reszta dashboardu działa.

Przyciski pojawiają się także wtedy, gdy obiekt z domu nie ma jeszcze wartości, na przykład zaraz po starcie, zanim CLU ją przyśle; do tego czasu lampki na rysunku świecą.
