-- Runs inside the real Kindle runtime with an offscreen framebuffer.
local Weather = require("deskdash_weather")
local wall = assert(Weather.parseWallTime("2026-11-05T16:31"))
local realTime = os.time
function os.time(value)
    if value then return realTime(value) end
    return wall
end

local forecast = {
    utc_offset_seconds = 0,
    current = { temperature_2m = 11, apparent_temperature = 9, weather_code = 3, is_day = 1,
        relative_humidity_2m = 68, wind_speed_10m = 14, wind_direction_10m = 270,
        wind_gusts_10m = 22, cloud_cover = 90, precipitation = 0 },
    current_units = { wind_speed_10m = "km/h" },
    daily_units = { precipitation_sum = "mm" },
    hourly = { time = {}, temperature_2m = {}, weather_code = {}, precipitation_probability = {}, is_day = {} },
    minutely_15 = { time = {}, precipitation = {}, snowfall = {} },
    daily = { time = {}, temperature_2m_max = {}, temperature_2m_min = {}, precipitation_sum = {},
        weather_code = {}, sunrise = {}, sunset = {}, uv_index_max = {} },
}
for i = 1, 30 do
    local time = wall - 31 * 60 + (i - 1) * 3600
    local h = forecast.hourly
    h.time[i] = os.date("!%Y-%m-%dT%H:%M", time)
    h.temperature_2m[i], h.weather_code[i] = 8 + i % 8, i < 6 and 61 or 3
    h.precipitation_probability[i], h.is_day[i] = i < 6 and 70 or 15, i % 24 < 10 and 1 or 0
end
for i = 1, 13 do
    local m = forecast.minutely_15
    m.time[i] = os.date("!%Y-%m-%dT%H:%M", wall - 60 + (i - 1) * 900)
    m.precipitation[i], m.snowfall[i] = i >= 2 and i <= 5 and 0.5 or 0, 0
end
for i = 1, 7 do
    local d = forecast.daily
    local date = os.date("!%Y-%m-%d", wall + (i - 1) * 86400)
    d.time[i], d.sunrise[i], d.sunset[i] = date, date .. "T06:30", date .. "T17:55"
    d.temperature_2m_max[i], d.temperature_2m_min[i] = 14 + i % 5, 5 + i % 4
    d.weather_code[i], d.precipitation_sum[i], d.uv_index_max[i] = i % 2 == 0 and 61 or 3, i % 4, 4
end

return function(dash, loop, out)
    local sha256 = require("ffi/sha2").sha256
    local bufferString = require("ffi/blitbuffer").tostring
    local hashes = assert(io.open(out .. "/frames.sha256", "w"))
    local function save(name)
        assert(dash.page_ok, "could not build " .. name)
        loop:forceRePaint()
        assert(hashes:write(sha256(bufferString(loop.screen.bb)), "  ", name, "\n"))
    end
    dash.settings.city, dash.settings.units, dash.settings.clock_24h = "Queens", "metric", true
    dash.settings.invert_colors = false
    dash.data = assert(Weather.parseForecast(require("rapidjson").encode(forecast)))
    for _, landscape in ipairs{ false, true } do
        dash.settings.landscape = landscape
        dash:applyOrientation()
        for _, language in ipairs{ "en", "zh" } do
            local prefix = (landscape and "landscape-" or "portrait-") .. language .. "-"
            dash.settings.language = language
            for page = 1, 4 do
                dash:showPage(page)
                save(prefix .. page)
            end
            dash.show_settings = true
            dash:redraw("ui")
            save(prefix .. "settings")
        end
    end
    dash.settings.landscape, dash.settings.language = false, "en"
    dash:applyOrientation()
    dash.data = nil
    dash:showPage(1)
    save("portrait-en-offline")
    assert(hashes:close())
    print("rendered 21 deterministic framebuffer snapshots")
end
