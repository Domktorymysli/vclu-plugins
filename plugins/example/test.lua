--- Tests for the example plugin: the demo sign-in (plugin:login).
--
-- Run from the repository root:
--   lua plugins/example/test.lua

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

local function logged(env, text)
    for _, line in ipairs(env.log) do
        if line:find(text, 1, true) then return line end
    end
end

print("code: shows a code, signs in after the delay")
do
    local env = harness.install()
    local plugin = dofile(here .. "/init.lua")
    check("the plugin has a sign-in", type(plugin._login) == "function")

    local l = env.login(plugin, { loginMode = "code", loginDelay = 20 })
    check("a code like ABCD-1234", l.shown and l.shown.code and l.shown.code:match("^%w%w%w%w%-%w%w%w%w$") ~= nil)
    check("no QR in code mode", l.shown.qr == nil)
    check("waits for the delay", l.state == "pending" and env.timers[1] and env.timers[1].ms == 20000)

    env.runTimers()
    check("done saves a token", l.state == "done" and type(env.secrets.token) == "string")
    check("the token is demo-...", env.secrets.token:sub(1, 5) == "demo-")
    local line = logged(env, "Zalogowano")
    check("logs the token's length", line ~= nil and line:find(tostring(#env.secrets.token), 1, true) ~= nil)
    check("never the token itself", not logged(env, env.secrets.token))
end

print("qr: shows a QR code")
do
    local env = harness.install()
    local plugin = dofile(here .. "/init.lua")
    local l = env.login(plugin, { loginMode = "qr", loginDelay = 5 })
    check("QR text", l.shown and type(l.shown.qr) == "string" and #l.shown.qr <= 1024)
    check("delay from the config", env.timers[1] and env.timers[1].ms == 5000)
end

print("cancelled: a late done saves nothing")
do
    local env = harness.install()
    local plugin = dofile(here .. "/init.lua")
    env.login(plugin, {})
    env.cancelLogin()
    env.runTimers()
    check("no token", env.secrets.token == nil)
    check("nothing logged", not logged(env, "Zalogowano"))
end

print("start: a saved token is reported")
do
    local env = harness.install()
    local plugin = dofile(here .. "/init.lua")
    env.secrets.token = "demo-SAVED"
    plugin._init({})
    check("reported by length", logged(env, "token ma 10 znaków") ~= nil)
    check("not by value", not logged(env, "demo-SAVED"))
end

print("older vclu without plugin:login")
do
    harness.install()
    Plugin.has = function(_, name) return name ~= "login" end
    local plugin = dofile(here .. "/init.lua")
    check("no sign-in registered", plugin._login == nil)
end

os.exit(harness.report())
