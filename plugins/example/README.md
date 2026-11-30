# Example Plugin

Przykładowy plugin pokazujący jak pisać własne pluginy dla vCLU.

## Instalacja z repozytorium

1. Otwórz panel vCLU: `http://<adres-vclu>:8080/plugins`
2. W sekcji "Available Plugins" znajdź "Example Plugin"
3. Kliknij "Install"
4. Kliknij "Enable"

## Tworzenie własnego pluginu

### 1. Utwórz katalog pluginu

```
clu/plugins/moj-plugin/
├── plugin.json
└── init.lua
```

### 2. Minimalny plugin.json

```json
{
  "id": "moj-plugin",
  "name": "Mój Plugin",
  "version": "1.0.0"
}
```

### 3. Minimalny init.lua

```lua
local plugin = Plugin:new("moj-plugin", {
    name = "Mój Plugin",
    version = "1.0.0"
})

plugin:onInit(function(config)
    plugin:log("info", "Plugin załadowany!")
end)
```

### 4. Dodaj do .vclu.json

```json
{
  "plugins": {
    "installed": [{
      "id": "moj-plugin",
      "version": "1.0.0",
      "enabled": true
    }]
  }
}
```

### 5. Uruchom vCLU

Plugin zostanie automatycznie załadowany.

## API Reference

### Lifecycle

```lua
-- Rejestracja pluginu
local plugin = Plugin:new("id", { name = "...", version = "..." })

-- Inicjalizacja (wywoływana przy starcie)
plugin:onInit(function(config) ... end)

-- Cleanup (wywoływana przy wyłączeniu)
plugin:onCleanup(function() ... end)
```

### Konfiguracja

```lua
-- Odczyt wartości z config
local value = plugin:getConfig("key", "default")
```

### Timery

```lua
-- Jednorazowy (ms)
plugin:setTimeout(5000, function() ... end)

-- Powtarzający się (ms)
local id = plugin:setInterval(60000, function() ... end)

-- Anulowanie
plugin:clearTimer(id)
```

### HTTP

```lua
-- GET
plugin:httpRequest({ method = "GET", url = url }, function(response, err) ... end)

-- POST (json jako table)
plugin:httpRequest({ method = "POST", url = url, json = data }, function(response, err) ... end)
```

### MQTT

```lua
-- Publish
plugin:mqttPublish(topic, payload)
plugin:mqttPublish(topic, payload, { retain = true, qos = 1 })

-- Subscribe
plugin:mqttSubscribe(topic, function(topic, payload) ... end)
```

### Registry

```lua
-- Tworzenie obiektu (w namespace pluginu)
local obj = plugin:createObject("path", { key = "value" })

-- Odczyt obiektu
local obj = plugin:getObject("path")
```

### Eventy

```lua
-- Nasłuchiwanie
plugin:on("eventName", function(...) ... end)

-- Emitowanie
plugin:emit("eventName", data)
```

### Sensors & Controls (expose API)

Plugin może definiować sensory i kontrolki, które użytkownik może eksponować do Home Assistant:

```lua
-- W init.lua pluginu:

-- Sensor: tylko do odczytu
plugin:sensor("temperature", function()
    return state.temperature
end)

-- Control: odczyt + zapis
plugin:control("setpoint",
    function() return state.setpoint end,      -- getter
    function(v) state.setpoint = v end         -- setter
)

-- WAŻNE: Po aktualizacji stanu wywołaj _notify():
local function notifySensor(id)
    local sensor = plugin:get(id)
    if sensor and sensor._notify then sensor:_notify() end
end
notifySensor("temperature")
```

**Użycie w user.lua:**

```lua
local myPlugin = Plugin.getPlugin("@vclu/moj-plugin")

-- Eksponuj sensor
expose(myPlugin:get("temperature"), "temperature", {
    name = "Moja Temperatura",
    area = "Salon"
})

-- Eksponuj kontrolkę
expose(myPlugin:get("setpoint"), "number", {
    name = "Setpoint",
    area = "Salon",
    min = 15,
    max = 30,
    step = 0.5
})
```

### Dostęp do innych pluginów

```lua
-- Inny plugin jest tylko do odczytu: jego czujniki i kontrolki, bez configu i metod
local other = Plugin.getPlugin("@jan/inny-plugin")
local sensor = other and other:get("value")
if sensor then
    plugin:log("info", "value: " .. tostring(sensor:get()))
end
```

### Logowanie

```lua
plugin:log("info", "message")
plugin:log("warn", "message")
plugin:log("error", "message")
plugin:log("debug", "message")
```

### Logowanie (plugin:login)

Od vclu 1.14 plugin może zalogować użytkownika do swojej usługi z kreatora: przycisk
„Zaloguj” pokazuje kod QR albo kod do przepisania, a `done` zapisuje token jako sekret pluginu
(odczyt: `plugin:secret("token")`; w logach pluginu sekrety są maskowane).

Ten plugin ma tryb demo bez sieci: pokazuje losowy kod (albo QR, ustawienie `loginMode`)
i po `loginDelay` sekundach (domyślnie 20) kończy logowanie tokenem `demo-...`. W logu pojawia
się „Zalogowano, token ma N znaków” — sam token nigdy nie trafia do logów.

Żeby wypróbować: zainstaluj i włącz plugin, w jego ustawieniach wybierz `loginMode` i zapisz,
potem kliknij „Zaloguj”. Anuluj albo zamknij kreator, żeby sprawdzić przerwanie logowania.

```lua
if plugin:has("login") then -- starsze vclu: plugin działa bez logowania
    plugin:login(function(cfg, show, done)
        show({ code = "ABCD-1234", url = "https://example.com/device", hint = "Wpisz kod" })
        -- albo show({ qr = "tekst do zeskanowania" }); kolejny show() podmienia poprzedni
        -- done({ token = t }) zapisuje sekrety, done(nil, "błąd") pokazuje błąd;
        -- oba zwracają false, gdy logowanie anulowano albo minęło 5 minut
    end)
end
```

Szkic prawdziwego logowania OAuth device code ([RFC 8628](https://www.rfc-editor.org/rfc/rfc8628)),
niewykonywany w tym pluginie; host usługi musi być w `permissions.internet.hosts`:

```lua
plugin:login(function(cfg, show, done)
    plugin:httpRequest({
        method = "POST",
        url = "https://auth.example.com/oauth/device/code",
        form = { client_id = CLIENT_ID, scope = "read" },
        parseJson = "success"
    }, function(resp)
        if resp.err then return done(nil, resp.err) end
        local d = resp.json
        show({ code = d.user_code, url = d.verification_uri, hint = "Zaloguj się i wpisz kod" })

        local wait = (d.interval or 5) * 1000
        local function poll()
            plugin:httpRequest({
                method = "POST",
                url = "https://auth.example.com/oauth/token",
                form = {
                    grant_type = "urn:ietf:params:oauth:grant-type:device_code",
                    device_code = d.device_code,
                    client_id = CLIENT_ID
                },
                parseJson = "always"
            }, function(r)
                local t = r.json or {}
                if t.access_token then
                    done({ token = t.access_token, refresh = t.refresh_token })
                elseif t.error == "authorization_pending" or t.error == "slow_down" then
                    if t.error == "slow_down" then wait = wait + 5000 end
                    -- show() zwraca false po anulowaniu: wtedy koniec odpytywania
                    if show({ code = d.user_code, url = d.verification_uri }) then
                        plugin:setTimeout(wait, poll)
                    end
                else
                    done(nil, t.error or r.err or "logowanie nie powiodło się")
                end
            end)
        end
        plugin:setTimeout(wait, poll)
    end)
end)
```

## Struktura plików

```
plugins/moj-plugin/
├── plugin.json      # Manifest (wymagany)
├── init.lua         # Główny kod (wymagany)
├── utils.lua        # Dodatkowe moduły (opcjonalne)
└── README.md        # Dokumentacja (opcjonalna)
```

Jeśli masz dodatkowe pliki, dodaj je do `files` w plugin.json:

```json
{
  "files": ["init.lua", "utils.lua", "lib/helpers.lua"]
}
```

## Sandbox

Plugin działa w sandboxie - ma dostęp tylko do bezpiecznych funkcji:

| Dostępne | Zablokowane |
|----------|-------------|
| `string`, `table`, `math` | `os.execute` |
| `pairs`, `ipairs`, `type` | `io.*` |
| `tostring`, `tonumber` | `loadfile`, `dofile` |
| `os.time`, `os.date` | `rawset`, `debug` |
| `JSON`, `Logger` | modyfikacja `_G` |

## Tips

1. **Używaj plugin:log()** zamiast print() - logi będą miały prefix pluginu
2. **Nie musisz czyścić timerów** - sandbox robi to automatycznie przy unload
3. **Błędy nie crashują systemu** - każdy callback jest w pcall
4. **Testuj lokalnie** - edytuj pliki w `clu/plugins/` i restartuj vCLU
