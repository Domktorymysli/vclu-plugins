# Telegram Notifications Plugin

Powiadomienia przez Telegram Bot API.

## Konfiguracja bota

### 1. Utwórz bota

1. Otwórz Telegram i znajdź **@BotFather**
2. Wyślij `/newbot`
3. Podaj nazwę bota (np. "Mój Dom Bot")
4. Podaj username bota (np. "mojdom_bot")
5. Skopiuj **token** (np. `123456789:ABCdefGHIjklMNOpqrsTUVwxyz`)

### 2. Uzyskaj Chat ID

1. Napisz wiadomość do swojego bota
2. Otwórz w przeglądarce:
   ```
   https://api.telegram.org/bot<TOKEN>/getUpdates
   ```
3. Znajdź `"chat":{"id":123456789}` - to Twój **chat_id**

### 3. Konfiguracja pluginu

```json
{
  "id": "@vclu/telegram",
  "config": {
    "botToken": "123456789:ABCdefGHIjklMNOpqrsTUVwxyz",
    "chatId": "123456789",
    "defaultParseMode": "HTML",
    "channels": "rodzina=-100123456, jan=42"
  }
}
```

## Powiadomienia vclu (od vclu 1.17)

Plugin daje kanały dla powiadomień vclu (`Notify.send`, `Cloud.notify`, `:maxOn`, przypomnienia
kalendarza, powiadomienia innych pluginów). Każdy kanał to jeden czat; kanał ma id
`<id pluginu>:<nazwa>`, np. `@vclu/telegram:rodzina`. Na stronie **Powiadomienia** w panelu
wybierasz, co idzie do którego kanału. Moduły nie muszą wołać `tg:send`.

Kanały wpisujesz w ustawieniu `channels` (do 4), jako `nazwa=chat id` po przecinku:

```
rodzina=-100123456, jan=42
```

albo w konfiguracji pluginu jako lista, z własną etykietą:

```json
"channels": [
  { "name": "rodzina", "chat": "-100123456", "label": "Telegram: rodzina" },
  { "name": "jan", "chat": "42" }
]
```

- Nazwa: małe litery, cyfry i `_` (do 32 znaków). Chat: id czatu (grupy mają ujemne) albo `@kanal`.
  Etykieta (do 40 bajtów) domyślnie to `Telegram: <nazwa>`. Błędny wpis plugin pomija i pisze o tym w logu.
- Bez `channels` plugin daje jeden kanał `<id pluginu>:default` („Telegram”) na `chatId`.
- Tytuł idzie pogrubiony, treść pod nim (HTML, znaki `<`, `>` i `&` są escapowane).
- Z `linkBase` (np. `http://192.168.1.10:8080`) powiadomienie z dashboardem ma link „Otwórz”.
  Bez dashboardu albo bez `linkBase` link się nie pojawia.
- Zanim bot się połączy, kanał odpowiada vclu „nie wysłano” i vclu ponawia raz.
  Odpowiedź Telegrama przychodzi później: błąd sieci plugin ponawia sam raz po 10 s, a odmowę
  (np. zły chat id, zablokowany bot) zapisuje w logu z id powiadomienia.
- Przyciski z aplikacji vclu działają tylko w aplikacji.

## API

```lua
local tg = Plugin.getPlugin("@vclu/telegram")

-- Podstawowe wysyłanie
tg:send("Hello World!")
tg:send("Wiadomość z <b>HTML</b>")

-- Bez dźwięku powiadomienia
tg:sendSilent("Cicha wiadomość")

-- Szybkie alerty (tytuł i treść to zwykły tekst: <, > i & są escapowane)
tg:alert("Tytuł", "Treść wiadomości")
tg:warning("Wykryto ruch w ogrodzie!")
tg:error("Błąd połączenia z rekuperatorem")
tg:success("System uzbrojony")

-- Ze zdjęciem
tg:sendPhoto("https://example.com/camera.jpg", {
    caption = "Kamera ogrodowa"
})

-- Lokalizacja
tg:sendLocation(52.2297, 21.0122)

-- Z callbackiem
tg:send("Test", {}, function(result, err)
    if err then
        print("Błąd: " .. err)
    else
        print("Wysłano, ID: " .. result.message_id)
    end
end)
```

## Formatowanie wiadomości

### HTML (domyślne)
```lua
tg:send("<b>Pogrubienie</b>")
tg:send("<i>Kursywa</i>")
tg:send("<code>Kod</code>")
tg:send("<a href='https://example.com'>Link</a>")
tg:send("<pre>Blok kodu</pre>")
```

### Markdown
```lua
tg:send("*Pogrubienie*", { parseMode = "Markdown" })
tg:send("_Kursywa_", { parseMode = "Markdown" })
tg:send("`Kod`", { parseMode = "Markdown" })
```

## Przykłady użycia

### Alarm włamaniowy

```lua
EventBus:getShared():on("alarm:triggered", function(data)
    local tg = Plugin.getPlugin("@vclu/telegram")
    tg:alert("ALARM!", string.format(
        "Wykryto ruch w strefie: %s\nCzas: %s",
        data.zone,
        os.date("%H:%M:%S")
    ))
end)
```

### Status rekuperatora

```lua
EventBus:getShared():on("salda:error", function(data)
    local tg = Plugin.getPlugin("@vclu/telegram")
    tg:error("Rekuperator: " .. data.error)
end)
```

### Powiadomienie o wschodzie słońca

```lua
EventBus:getShared():on("sun:rise", function(data)
    local tg = Plugin.getPlugin("@vclu/telegram")
    local weather = Plugin.getPlugin("@vclu/weather")

    local temp = weather and weather:getTemperature() or "?"

    tg:sendSilent(string.format(
        "Wschód słońca: %s\nTemperatura: %s°C",
        data.time, temp
    ))
end)
```

### Dzienna statystyka

```lua
-- Codziennie o 22:00
EventBus:getShared():on("time:hourChanged", function(data)
    if data.hour == 22 then
        local tg = Plugin.getPlugin("@vclu/telegram")
        local sun = Plugin.getPlugin("@vclu/sun-position")

        tg:send(string.format([[
<b>Podsumowanie dnia</b>

Wschód: %s
Zachód: %s
Długość dnia: %s

Księżyc: %s (%d%%)
        ]],
            sun:getSunrise(),
            sun:getSunset(),
            sun:getDayLengthFormatted(),
            sun:getMoonPhaseName(),
            sun:getMoonIllumination()
        ))
    end
end)
```

### Powiadomienie o otwarciu drzwi

```lua
-- Gdy nikt nie ma być w domu
EventBus:getShared():on("door:opened", function(data)
    local time = Plugin.getPlugin("@vclu/time-sync")

    -- Tylko w godzinach pracy
    if time:isWeekday() and time:isBetween(8, 0, 16, 0) then
        local tg = Plugin.getPlugin("@vclu/telegram")
        tg:alert("Drzwi otwarte!", string.format(
            "Drzwi %s otwarte o %s",
            data.name,
            time:getFormatted()
        ))
    end
end)
```

## Wysyłanie do wielu odbiorców

```lua
local tg = Plugin.getPlugin("@vclu/telegram")

-- Wysyłka do konkretnego chatu
tg:send("Wiadomość", { chatId = "987654321" })

-- Lub zmiana domyślnego odbiorcy
tg:setChatId("987654321")
tg:send("Teraz idzie tu")
```

## Grupy i kanały

Aby wysyłać do grupy:
1. Dodaj bota do grupy
2. Użyj chat_id grupy (często ujemny, np. `-123456789`)

Dla kanału:
1. Dodaj bota jako administratora kanału
2. Użyj `@nazwakanalu` jako chatId

## Limity Telegram

- Max 30 wiadomości/sekundę do różnych chatów
- Max 1 wiadomość/sekundę do tego samego chatu
- Max 4096 znaków na wiadomość
- Przy błędzie 429 plugin czeka `retry_after` (do 60 s) i raz ponawia wysyłkę; dłuższa blokada albo drugi 429 trafia do callbacka i zdarzenia `telegram:error` (z `retryAfter`)

## Statystyki

```lua
local tg = Plugin.getPlugin("@vclu/telegram")
local stats = tg:getStats()

print("Wysłano: " .. stats.messagesSent)
print("Ostatnia: " .. os.date("%H:%M", stats.lastMessageTime))
print("Błąd: " .. (stats.lastError or "brak"))
```
