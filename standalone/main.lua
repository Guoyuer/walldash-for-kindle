io.stdout:setvbuf("line")
io.stderr:setvbuf("no")
package.path = "app/?.lua;common/?.lua;frontend/?.lua;" .. package.path
package.cpath = "common/?.so;" .. package.cpath
require("ffi/loadlib")
local Settings = require("settings")
G_reader_settings = Settings -- The bundled text and widget modules read this.
if arg[1] == "--import" then
    assert(Settings:flush())
    return
end

local Loop = require("loop")
local Device = require("device")
Loop.screen = Device:openScreen()
local Dashboard = require("deskdash_dashboard")
local logger = require("logger")
local check
if arg[1] == "--check" then
    assert(os.getenv("WALLDASH_OFFSCREEN") == "1")
    check = assert(loadfile(assert(arg[2], "expected render test script")))()
end
local function setting(name, default)
    return Settings:readSetting("deskdash_" .. name, default)
end
local dash = Dashboard:new{
    settings = {
        battery_mode = setting("battery_mode", true),
        clock_24h = setting("clock_24h", true),
        invert_colors = setting("invert_colors", false),
        landscape = setting("landscape", false),
        language = setting("language", "en"),
        units = setting("units", "metric"),
        lat = setting("lat"), lon = setting("lon"), city = setting("city"),
    },
}
logger.info("deskdash: standalone started")
if check then
    check(dash, Loop, assert(arg[3], "expected screenshot directory"))
    Loop.screen:close()
    return
end
Loop:show(dash, "full")
local status = Loop:run(require("input").open(Loop.screen))
if Loop.dashboard then Loop:close(Loop.dashboard) end
Loop.screen:close()
os.exit(status)
