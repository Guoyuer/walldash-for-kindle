-- Offline tests for the dashboard's weather, chart, and device selection logic.
-- Run from the repo root with LuaJIT.
-- tools/check.sh runs this before every deploy.
local app_dir = "standalone"
package.path = app_dir .. "/?.lua;" .. package.path
if not pcall(require, "logger") then   -- not inside KOReader: stub what the module needs
    package.preload.logger = function() return { info = print, warn = print, err = print, dbg = function() end } end
    package.preload.json = function() return { decode = function() error("no json on this host") end } end
end
local W = require("deskdash_weather")
local Schedule = require("schedule")

local failed, passed = 0, 0
local function eq(name, got, want)
    if got == want then passed = passed + 1
    else failed = failed + 1; print(string.format("FAIL %s: got %s, want %s", name, tostring(got), tostring(want))) end
end
local hm = function(t) return os.date("!%H:%M", t) end

-- Exercise station discovery without making network requests.
do
    local json = package.loaded.rapidjson or package.loaded.json
    local decode, popen = json.decode, io.popen
    local station_url = "https://api.weather.gov/gridpoints/OKX/34,45/stations"
    local station_id, calls = "KNYC", 0
    json.decode = function(body)
        if body == "point" then return { properties = { observationStations = station_url } } end
        return { features = { { properties = { stationIdentifier = station_id } } } }
    end
    io.popen = function(cmd)
        calls = calls + 1
        local body = cmd:find("/points/", 1, true) and "point" or "stations"
        return { read = function() return body end, close = function() end }
    end
    eq("station discovery accepts NWS gridpoints URL", W.findStation(40.7829, -73.9654), "KNYC")
    eq("station discovery fetches point and station list", calls, 2)
    station_id = "bad/station"
    eq("station discovery rejects malformed identifier", W.findStation(40.7829, -73.9654), nil)
    station_url, calls = "https://example.org/gridpoints/OKX/34,45/stations", 0
    eq("station discovery rejects other hosts", W.findStation(40.7829, -73.9654), nil)
    eq("station discovery stops after an unexpected URL", calls, 1)
    json.decode, io.popen = decode, popen
end

-- parseWallTime: "local" epochs that format back to the same wall-clock time
eq("parseWallTime time", hm(W.parseWallTime("2026-11-05T13:00")), "13:00")
eq("parseWallTime date-only = noon", hm(W.parseWallTime("2026-11-05")), "12:00")
eq("parseWallTime leap day", os.date("!%Y-%m-%d", W.parseWallTime("2028-02-29T10:00")), "2028-02-29")
eq("parseWallTime epoch", W.parseWallTime("1970-01-01T00:00"), 0)
eq("parseWallTime DST day", os.date("!%Y-%m-%d %H:%M", W.parseWallTime("2026-03-08T03:30")), "2026-03-08 03:30")
eq("parseWallTime alert with offset", hm(W.parseWallTime(("2026-11-05T18:00:00-05:00"):sub(1, 16))), "18:00")
eq("malformed wall time", W.parseWallTime("unknown"), nil)

local hourly = {
    time = { "2026-11-05T15:00", "2026-11-05T16:00", "2026-11-05T17:00", "2026-11-05T18:00" },
    precipitation_probability = { 90, 6, 69, 1 },
}
eq("hourly probability uses interval end", W.hourlyPrecipChance(hourly, 2), 70)
eq("low probability rounds to five", W.hourlyPrecipChance(hourly, 1), 5)
eq("small probability rounds to zero", W.hourlyPrecipChance(hourly, 3), 0)
eq("summary agrees with hourly row", W.precipSummary(hourly, W.parseWallTime("2026-11-05T15:30"), hm), "16:00–17:00 · 70% precip")
local Chinese = require("deskdash_chinese")
eq("Chinese precipitation summary", W.precipSummary(hourly, W.parseWallTime("2026-11-05T15:30"), hm,
    Chinese["%s–%s · %d%% precip"]), "16:00–17:00 · 降水 70%")
eq("current interval remains eligible", W.precipSummary(hourly, W.parseWallTime("2026-11-05T16:15"), hm), "16:00–17:00 · 70% precip")
eq("expired interval ignored", W.precipSummary(hourly, W.parseWallTime("2026-11-05T17:00"), hm), nil)
eq("missing hourly forecast", W.precipSummary(nil, 0, hm), nil)

local function forecastFixture(default_suffix, missing_nbm)
    local h = { time = hourly.time }
    local d = { time = { "2026-11-05" } }
    for _, field in ipairs{ "temperature_2m", "weather_code", "precipitation_probability", "is_day" } do
        h[field .. default_suffix] = { 1, 2, 3, 4 }
        if default_suffix ~= "" then h[field .. "_ncep_nbm_conus"] = { 0, 12, 13, 14 } end
    end
    for _, field in ipairs{ "weather_code", "temperature_2m_max", "temperature_2m_min", "precipitation_sum" } do
        d[field .. default_suffix] = { 2 }
        if default_suffix ~= "" then d[field .. "_ncep_nbm_conus"] = { 20 } end
    end
    if missing_nbm then d.precipitation_sum_ncep_nbm_conus = {} end
    d["uv_index_max" .. default_suffix] = { 4 }
    return { hourly = h, daily = d, daily_units = { ["precipitation_sum" .. default_suffix] = "inch" } }
end
local nbm = W.selectForecast(forecastFixture("_best_match"))
eq("NBM hourly selected including zero", nbm.hourly.temperature_2m[1], 0)
eq("NBM daily selected", nbm.daily.precipitation_sum[1], 20)
eq("UV uses default", nbm.daily.uv_index_max[1], 4)
eq("units are retained", nbm.daily_units.precipitation_sum, "inch")
local fallback = W.selectForecast(forecastFixture("_best_match", true))
eq("missing daily NBM falls back hourly too", fallback.hourly.temperature_2m[1], 1)
eq("missing daily NBM falls back daily", fallback.daily.precipitation_sum[1], 2)
local outside = W.selectForecast(forecastFixture(""))
eq("unsuffixed hourly outside coverage", outside.hourly.temperature_2m[1], 1)
eq("unsuffixed daily outside coverage", outside.daily.temperature_2m_max[1], 2)

local partial = forecastFixture("")
partial.current = { temperature_2m = 0, apparent_temperature = {} }
partial.daily.sunrise = { "2026-11-05T06:30" }
partial.daily.sunset = { {} }
local selected = W.selectForecast(partial)
eq("current zero survives normalization", selected.current.temperature_2m, 0)
eq("invalid feels-like is absent", selected.current.apparent_temperature, nil)
eq("sunrise is parsed", hm(selected.daily.sunrise[1]), "06:30")
eq("invalid sunset is absent", selected.daily.sunset[1], nil)
eq("missing sunrise series is safe", outside.daily.sunrise[1], nil)

local daily = { time = { "2026-11-05", "2026-11-06" } }
local day_index, is_today = W.firstForecastDay(daily, W.parseWallTime("2026-11-06T00:01"))
eq("yesterday is skipped after midnight", day_index, 2)
eq("cached second day becomes today", is_today, true)
day_index, is_today = W.firstForecastDay(daily, W.parseWallTime("2026-11-04T23:59"))
eq("future-only forecast starts at first date", day_index, 1)
eq("a future date is not today", is_today, false)
eq("expired daily forecast", W.firstForecastDay(daily, W.parseWallTime("2026-11-07T00:00")), nil)

-- activeAlert
local now = W.parseWallTime("2026-11-05T15:00")
eq("no alerts", W.activeAlert(nil, now, hm), nil)
eq("active alert", W.activeAlert({ { event = "Wind Advisory", ends = "2026-11-05T18:00:00-05:00" } }, now, hm), "Wind Advisory until 18:00")
eq("Chinese alert preserves provider title", W.activeAlert({ { event = "Wind Advisory", ends = "2026-11-05T18:00:00-05:00" } },
    now, hm, Chinese["%s until %s"]), "Wind Advisory · 至 18:00")
eq("expired alert skipped", W.activeAlert({ { event = "Old", ends = "2026-11-05T14:00:00-05:00" },
    { event = "Flood Watch", ends = "2026-11-06T06:00:00-05:00" } }, now, hm), "Flood Watch until 06:00")
eq("alert without end", W.activeAlert({ { event = "Heat Advisory" } }, now, hm), "Heat Advisory")

-- moon
local name, lit = W.moon(947182440)          -- new moon 2000-01-06 18:14 UTC
eq("new moon name", name, "New Moon"); eq("new moon dark", lit < 0.01, true)
name, lit = W.moon(948429600)                -- full moon 2000-01-21 04:40 UTC
eq("full moon name", name, "Full Moon"); eq("full moon lit", lit > 0.98, true)
eq("moon icon is 3 bytes", #select(3, W.moon(os.time())), 3)

-- night schedule (2:00-5:00, every 10 min)
local at = function(hhmmss) return W.parseWallTime("2026-11-05T" .. hhmmss:sub(1, 5)) + tonumber(hhmmss:sub(7, 8)) end
eq("day: next minute", Schedule.sleepDelay(at("13:20:15")), 45)
eq("01:59 -> 02:00", Schedule.sleepDelay(at("01:59:30")), 30)
eq("02:00 -> 02:10", Schedule.sleepDelay(at("02:00:01")), 599)
eq("02:13 -> 02:20", Schedule.sleepDelay(at("02:13:20")), 400)
eq("04:50 -> 05:00", Schedule.sleepDelay(at("04:50:02")), 598)
eq("05:00 -> 05:01", Schedule.sleepDelay(at("05:00:02")), 58)
eq("night 03:00", Schedule.isNight(at("03:00:00")), true)
eq("not night 05:00", Schedule.isNight(at("05:00:00")), false)
eq("not night 01:59", Schedule.isNight(at("01:59:59")), false)

-- weather slots (step, offset minutes, gap seconds)
eq("battery slot :33", Schedule.weatherSlot(at("13:20:15"), 30, 3, 300), 12 * 60 + 45)
eq("fetch at :03 -> :33", Schedule.weatherSlot(at("13:03:15"), 30, 3, 300), 29 * 60 + 45)
eq("manual :31 skips :33", Schedule.weatherSlot(at("13:31:00"), 30, 3, 300), 32 * 60)
eq("plugged slot :18", Schedule.weatherSlot(at("13:03:10"), 15, 3, 300), 14 * 60 + 50)
eq("hourly battery slot :03", Schedule.weatherSlot(at("13:03:15"), 60, 3, 300), 59 * 60 + 45)
eq("slot crosses midnight", os.date("!%H:%M", at("23:50:00") + Schedule.weatherSlot(at("23:50:00"), 30, 3, 300)), "00:03")
do
    local schedule = Schedule.new(false, at("13:03:00"))
    local fetched = at("13:03:15")
    schedule:weatherFinished(fetched, fetched, true, false)
    eq("battery forecast initially waits for the next hour", schedule.weather_at, at("14:03:00"))
    local plugged = at("13:16:00")
    eq("plugging in emits the power transition", schedule:powerTick(true, plugged, plugged), "plug")
    eq("plugging in advances a stale hourly deadline", schedule.weather_at, at("13:18:00"))
    local unplugged = at("13:17:00")
    eq("unplugging emits the power transition", schedule:powerTick(false, unplugged, unplugged), "unplug")
    eq("unplugging reschedules to the hourly forecast", schedule.weather_at, at("14:03:00"))
    local failed = at("13:20:00")
    schedule:weatherFinished(failed, failed, false, false)
    eq("forecast failure schedules a retry", schedule.weather_at, failed + 60)
    schedule:powerTick(true, failed + 10, failed + 10)
    eq("charging preserves an active retry deadline", schedule.weather_at, failed + 60)
    eq("forecast stays deferred during quiet hours", schedule:weatherDue(failed + 60, at("03:00:00")), false)
    eq("overdue forecast runs when quiet hours end", schedule:weatherDue(failed + 60, at("05:00:00")), true)
    local midnight = at("23:59:59") + 1
    eq("midnight schedules a power sample", schedule:powerTick(true, midnight, midnight), "hour")
    eq("more than one tick at midnight produces one power sample", schedule:powerTick(true, midnight+1, midnight+1), nil)
    eq("imminent minute boundary does not arm RTC", Schedule.sleepDelay(at("13:20:58")), nil)
    eq("interactive page returns to clock after two minutes", schedule:returnHome(2, at("13:05:00")), true)
end
do
    local wall = at("08:03:00")
    local schedule = Schedule.new(false, wall)
    for _, delay in ipairs{ 300, 600, 1200, 1800, 1800 } do
        schedule:weatherFinished(wall, wall, false, false, true)
        eq("cached forecast limits battery retries", schedule.weather_at - wall, delay)
        wall = wall + delay
    end
    schedule:weatherFinished(wall, wall, false, false, true)
    schedule:powerTick(true, wall + 10, wall + 10)
    eq("charging shortens a long battery retry", schedule.weather_at, wall + 10 + 900)
    schedule:weatherFinished(wall, wall, true, false, true)
    schedule:weatherFinished(wall, wall, false, false, true)
    eq("a successful forecast resets battery backoff", schedule.weather_at - wall, 300)
    schedule = Schedule.new(true, wall)
    schedule:weatherFinished(wall, wall, false, true, true)
    eq("charging keeps the quick first retry even with a forecast", schedule.weather_at - wall, 60)
end
eq("missing forecast body", select(2, W.parseForecast(nil)), "no response")
eq("missing alerts body", W.parseAlerts(nil), nil)
eq("missing AQI body", W.parseAirQuality(nil), nil)

-- NWS observation text -> WMO code
eq("obs cloudy", W.obsCode("Cloudy"), 3); eq("obs mostly cloudy", W.obsCode("Mostly Cloudy"), 3)
eq("obs partly", W.obsCode("Partly Cloudy"), 2); eq("obs clear", W.obsCode("Clear"), 0); eq("obs sunny", W.obsCode("Sunny"), 0)
eq("obs light rain+fog", W.obsCode("Light Rain and Fog/Mist"), 61); eq("obs heavy rain", W.obsCode("Heavy Rain"), 65)
eq("obs showers", W.obsCode("Showers in Vicinity"), 80); eq("obs drizzle", W.obsCode("Light Drizzle"), 53)
eq("obs snow", W.obsCode("Light Snow"), 71); eq("obs freezing", W.obsCode("Freezing Rain"), 66)
eq("obs thunder", W.obsCode("Thunderstorms and Rain"), 95); eq("obs fog", W.obsCode("Fog/Mist"), 45)
-- shortText: real NWS strings (KNYC/KLGA/KJFK, Nov 2026) -> home-page headline
eq("short single", W.shortText("Mostly Cloudy"), "Mostly Cloudy")
eq("short empty", W.shortText(""), "")
eq("short rain+fog", W.shortText("Light Rain and Fog/Mist"), "Light Rain")
eq("short cloudy+windy", W.shortText("Partly Cloudy and Windy"), "Partly Cloudy")
eq("short wind only", W.shortText("Windy"), "Windy")
eq("short thunder+rain", W.shortText("Thunderstorms and Rain and Fog/Mist"), "Thunderstorms")
eq("short worst KJFK", W.shortText("Heavy Thunderstorms and Heavy Rain and Thunderstorms and Hail and Fog/Mist"),
    "Heavy Thunderstorms")
eq("short two precip fit", W.shortText("Rain and Snow"), "Rain and Snow")
eq("short fog+haze", W.shortText("Fog/Mist and Haze"), "Fog/Mist and Haze")
eq("short double space", W.shortText("Light  Snow and Fog and Blowing Snow"), "Light Snow")
eq("short thunder first", W.shortText("Light Rain and Fog/Mist and Thunderstorms"), "Thunderstorms")
eq("short fog then snow", W.shortText("Fog and Blowing Snow"), "Blowing Snow")
eq("short two precip", W.shortText("Light Snow and Sleet and Fog and Blowing Snow"), "Light Snow and Sleet")
local function rest(s) return select(2, W.shortText(s)) end
eq("rest single", rest("Mostly Cloudy"), nil)
eq("rest rain+fog", rest("Light Rain and Fog/Mist"), "Fog/Mist")
eq("rest windy", rest("Partly Cloudy and Windy"), "Windy")
eq("rest worst KJFK", rest("Heavy Thunderstorms and Heavy Rain and Thunderstorms and Hail and Fog/Mist"),
    "Heavy Rain · Hail · Fog/Mist")
eq("rest thunder first", rest("Light Rain and Fog/Mist and Thunderstorms"), "Light Rain · Fog/Mist")
eq("rest wind only", rest("Windy and Breezy"), "Breezy")
eq("rest two in head", rest("Rain and Snow"), nil)
eq("obs unknown precip -> model", W.obsCode("Unknown Precipitation and Fog"), nil)
eq("obs haze", W.obsCode("Haze"), 45); eq("obs unknown", W.obsCode("Funnel Cloud?"), nil); eq("obs empty", W.obsCode(""), nil)

-- nowcast: 15-minute sums ending at each timestamp
local function minutely(values, snow, unit)
    local m = { time = {}, precipitation = values, snowfall = snow or {}, unit = unit or "mm" }
    for i = 1, #values do
        m.time[i] = os.date("!%Y-%m-%dT%H:%M", W.parseWallTime("2026-11-05T15:00") + (i - 1) * 900)
    end
    for i = 1, #values do m.snowfall[i] = m.snowfall[i] or 0 end
    return m
end
local t1505 = W.parseWallTime("2026-11-05T15:05")
local nc = W.nowcast(minutely{ 0, 0, 0, 0.1, 0.4, 0, 0 }, t1505)
eq("nowcast start kind", nc.kind, "start")
eq("nowcast start minutes", nc.minutes, 25)   -- wet from 15:30 (the 15:45 value covers 15:30-15:45)
eq("nowcast rain", nc.snow, false)
eq("nowcast text", W.nowcastText(nc), "Rain in ~25 min")
eq("nowcast Chinese", W.nowcastText(nc, function(s) return Chinese[s] end), "约 25 分钟后有雨")
nc = W.nowcast(minutely{ 0, 0.5, 0.2, 0, 0 }, t1505)
eq("nowcast stop kind", nc.kind, "stop")
eq("nowcast stop minutes", nc.minutes, 25)    -- wet until 15:30
eq("nowcast stop text", W.nowcastText(nc), "Rain stopping in ~25 min")
nc = W.nowcast(minutely({ 0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3 }, { 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5 }), t1505)
eq("nowcast steady kind", nc.kind, "steady")
eq("nowcast steady minutes", nc.minutes, 105)   -- 15:05 -> 17:00, whole quarter hours
eq("nowcast snow", nc.snow, true)
eq("nowcast steady text", W.nowcastText(nc), "Snow for the next 1 h 45 min")
eq("nowcast steady Chinese", W.nowcastText(nc, function(s) return Chinese[s] end), "未来 1 小时 45 分钟持续下雪")
eq("nowcast dry", W.nowcast(minutely{ 0, 0, 0.05, 0 }, t1505), nil)
eq("nowcast past rain ignored", W.nowcast(minutely{ 2, 0, 0, 0 }, W.parseWallTime("2026-11-05T15:01")), nil)
eq("nowcast expired", W.nowcast(minutely{ 1, 1 }, W.parseWallTime("2026-11-05T16:00")), nil)
eq("nowcast missing", W.nowcast(nil, t1505), nil)
eq("nowcast inch threshold", W.nowcast(minutely({ 0, 0, 0.004 }, nil, "inch"), t1505).minutes, 10)
eq("nowcast inch dry", W.nowcast(minutely({ 0, 0, 0.003 }, nil, "inch"), t1505), nil)
eq("nowcast at least 5 min", W.nowcast(minutely{ 0, 0, 0, 1 }, W.parseWallTime("2026-11-05T15:29")).minutes, 5)
eq("duration hours", W.duration(120), "2 h")
local nc_parsed = W.selectForecast((function()
    local f = forecastFixture("_best_match")
    f.minutely_15 = { time = { "2026-11-05T15:00" }, precipitation_best_match = { 0.2 },
        precipitation_ncep_nbm_conus = { 0 }, snowfall_best_match = { 0.1 } }
    f.minutely_15_units = { precipitation_best_match = "inch" }
    return f
end)())
eq("minutely uses best_match", nc_parsed.minutely.precipitation[1], 0.2)
eq("minutely snowfall", nc_parsed.minutely.snowfall[1], 0.1)
eq("minutely unit", nc_parsed.minutely.unit, "inch")
eq("missing minutely is nil", nbm.minutely, nil)

-- monotone curve
local Curve = require("deskdash_curve")
local ys = { 10, 12, 15, 15, 11, 8, 9, 14 }
local f = Curve.monotone(ys)
local through, bounded = true, true
for k = 1, #ys do through = through and math.abs(f(k) - ys[k]) < 1e-9 end
for k = 1, #ys - 1 do
    local lo, hi = math.min(ys[k], ys[k + 1]), math.max(ys[k], ys[k + 1])
    for s = 1, 19 do
        local y = f(k + s / 20)
        bounded = bounded and y >= lo - 1e-9 and y <= hi + 1e-9
    end
end
eq("curve passes through points", through, true)
eq("curve stays between neighbours", bounded, true)
eq("curve flat segment", f(3.5), 15)
eq("curve single point", Curve.monotone({ 7 })(1), 7)
local g = Curve.monotone({ 9, 9, 8, 6 }, { 0, 3, 6, 8 })
eq("uneven x passes through", g(6), 8)
eq("uneven x last point", g(8), 6)
eq("uneven x plateau flat", g(1.5), 9)
local ok_range = true
for s = 0, 20 do local y = g(6 + s / 10); ok_range = ok_range and y <= 8 + 1e-9 and y >= 6 - 1e-9 end
eq("uneven x stays between neighbours", ok_range, true)
local lo, hi = Curve.range({ 10, 11 }, 4)
eq("range widened", lo .. "," .. hi, "8.5,12.5")
lo, hi = Curve.range({ 2, 20 }, 4)
eq("range kept", lo .. "," .. hi, "2,20")

-- small helpers
eq("aqi good", W.aqiLevel(50), "Good"); eq("aqi moderate", W.aqiLevel(51), "Moderate")
eq("aqi hazardous", W.aqiLevel(400), "Hazardous")
eq("compass N", W.compass(359), "N"); eq("compass SW", W.compass(225), "SW"); eq("compass nil", W.compass(nil), "")
eq("uv high", W.uvLevel(7), "High")
eq("unknown weather code", (W.describe(1234, true)), "—")
eq("night icon", select(2, W.describe(0, false)) ~= select(2, W.describe(0, true)), true)

-- Use the real module entry points with lightweight stand-ins for KOReader and the device.
local function loadWithStubs(name, modules, globals)
    globals.require = function(module) return modules[module] or require(module) end
    return setfenv(assert(loadfile(app_dir .. "/" .. name .. ".lua")), setmetatable(globals, { __index = _G }))()
end

do
    local events = {}
    local loop = loadWithStubs("loop", { ["ui/time"] = {
        now = function() return 0 end, s = function(n) return n end,
    } }, {})
    local function mark(name) events[#events + 1] = name end
    loop.screen = { beforePaint = function() end, afterPaint = function() end,
        getWidth = function() return 1 end, getHeight = function() return 1 end,
        refreshFull = function() mark("refresh") end }
    local dashboard = {
        paintTo = function() mark("paint") end,
        reportReady = function(self) mark("ready"); loop:close(self) end,
        onCloseWidget = function() mark("close") end,
    }
    loop:show(dashboard, "full")
    loop:run({ poll = function() error("polled after close") end })
    eq("startup paints before ready and close ends the loop", table.concat(events, ","), "paint,refresh,ready,close")
end

do
    local files = { "deskdash_weather.101", "deskdash_weather.101.http.4", "deskdash_weather.102",
        "deskdash_weather.103.http.1", "deskdash_weather.104", "deskdash_weather.105", "deskdash_weather.999.http.5",
        "deskdash_weather.999.extra", "fontlist" }
    local removed, errno = {}, 0
    local library = { EPERM = 1, kill = function(pid)
        errno = pid == 104 and 1 or 3
        return (pid == 102 or pid == -103) and 0 or -1
    end }
    local reaped, group_alive, killed = false, true, nil
    local job = loadWithStubs("deskdash_weather_job", {
        ffi = { os = "Linux", C = library, errno = function() return errno end },
        ["ffi/util"] = {
            terminateSubProcess = function(pid) killed = pid end,
            isSubProcessDone = function() return reaped end,
        },
        ["libs/libkoreader-lfs"] = {
            dir = function()
                local index = 0
                return function() index = index + 1; return files[index] end
            end,
            symlinkattributes = function(path) return path:match("%.105$") and "link" or "file" end,
        },
        ["ui/time"] = {},
        deskdash_benchmark = {},
        deskdash_weather = W,
    }, { os = { remove = function(path) table.insert(removed, path) end } })
    eq("weather startup removes only orphaned result and download files", table.concat(removed, ","),
        "../cache/deskdash_weather.101,../cache/deskdash_weather.101.http.4")
    removed = {}
    library.kill = function(pid) errno = 3; return pid == -301 and group_alive and 0 or -1 end
    job.cancel(301) -- closing the dashboard has no event loop for retries
    eq("close signals the worker and leaves live files alone", killed == 301 and #removed == 0, true)
    local retry
    local loop = { scheduleIn = function(_, _, fn, ...) local args = {...}; retry = function() fn(unpack(args)) end end }
    job.cancel(301, loop)
    reaped = true
    retry()
    eq("reaping the worker preserves files still owned by curl", #removed, 0)
    group_alive = false
    retry()
    eq("timeout cleanup removes the result and four download files", #removed, 5)
end

do
    local function nop() end
    local function identity(value) return value end
    local clock, wall, rtc_result, rtc_elapsed = 0, 1000, 1, 0
    local touched, wifi, brightness = true, true, 18
    local ignore_first_dim = true
    local trace, kernel_log = "0", {}
    local paints, ticks, closed = 0, 0, 0
    local ac = false
    local wlan, sdio, retry
    local rtc0_clock, rtc0_alarm, rtc0_wakeup
    local rtc1_alarm, rtc0_calls, rtc1_calls = "", 0, 0
    local rtc0_conflict, rtc0_bad_readback, rtc0_failed_suspend
    local widget = { extend = function(_, definition) return definition end }
    local modules = setmetatable({
        device = { screen = { scaleBySize = function(_, n) return n end }, isKindle = function() return true end,
            takeRefreshTrace = function() return "epdc_wait=marker:4,rc:0,errno:0,ms:12.0" end },
        ["ffi/blitbuffer"] = { Color8 = identity },
        loop = { unschedule = nop, forceRePaint = nop, waitForVSync = nop, nextTick = nop,
            scheduleIn = function(_, delay, action, target)
                assert(delay == 0.1)
                retry = function() action(target) end
            end,
            close = function() closed = closed + 1 end },
        ["ui/time"] = { now = function() return clock end, since = function(t) return clock - t end, s = identity,
            to_number = identity },
        logger = { warn = nop, info = nop },
        deskdash_weather = W,
        deskdash_benchmark = { mark = nop, finish = nop, add = nop },
        deskdash_weather_job = {},
    }, { __index = function(_, name) if name:match("^ui/") then return widget end end })
    local simulated = {
        io = {
            open = function(path, mode)
                if path == "/sys/power/pm_print_times" then
                    return { read = function() return trace end, write = function(_, value) trace = value; return true end,
                        close = function() return true end }
                elseif path == "/sys/class/power_supply/bd71827_ac/online" then
                    return { read = function() return ac and "1" or "0" end, close = nop }
                elseif path == "/sys/class/rtc/rtc0/since_epoch" and rtc0_clock then
                    return { read = function() return rtc0_clock end, close = nop }
                elseif path == "/sys/class/rtc/rtc0/device/power/wakeup" and rtc0_wakeup then
                    return { read = function() return rtc0_wakeup end,
                        write = function(_, value) rtc0_wakeup = value; return true end,
                        close = function() return true end }
                elseif path == "/sys/class/rtc/rtc0/wakealarm" and rtc0_alarm then
                    return { read = function(_, format)
                            if format == "*a" then return rtc0_alarm end
                            return rtc0_alarm:match("^([^\n]+)")
                        end,
                        write = function(_, value)
                            if rtc0_conflict then rtc0_alarm = "3434\n"; return nil end
                            if rtc0_bad_readback then rtc0_alarm = "4545\n"; return true end
                            rtc0_alarm = value == 0 and "" or value .. "\n"
                            return true
                        end,
                        close = function() return true end }
                elseif path == "/sys/class/rtc/rtc1/wakealarm" and rtc1_alarm then
                    return { read = function() return rtc1_alarm end, close = nop }
                elseif path == "/sys/power/state" and mode == "w" then
                    return { write = function(_, value)
                            assert(value == "mem" and rtc0_wakeup == "enabled")
                            rtc0_calls = rtc0_calls + 1
                            if rtc0_failed_suspend then return nil end
                            wall = wall + rtc_elapsed
                            return true
                        end,
                        close = function() return true end }
                elseif path == "/sys/class/net/wlan0/operstate" and wlan then
                    return { read = function() return wlan end, close = nop }
                elseif path == "/sys/class/mmc_host/mmc0/mmc0:0001/type" and sdio then
                    return { read = function() return sdio end, close = nop }
                elseif path == "/sys/class/backlight/bl/brightness" then
                    return { read = function() return tostring(brightness) end, write = function(_, value)
                        if ignore_first_dim and value == 0 then
                            ignore_first_dim = false
                        else
                            brightness = value
                        end
                        return true
                    end, close = function() return true end }
                elseif path == "/proc/touch" and mode == "w" then
                    return { write = function(_, value) touched = value == "unlock"; return true end,
                        close = function() return true end }
                elseif path == "/dev/kmsg" and mode == "w" then
                    return { write = function(_, line) table.insert(kernel_log, line); return true end,
                        close = function() return true end }
                end
            end,
            popen = function()
                return { read = function() return wifi and "1" or "0" end, close = nop }
            end,
        },
        os = { date = os.date, time = function() return wall end, execute = function(command)
            if command:match("^rtcwake") then
                assert(command:find("-d /dev/rtc1 -m mem", 1, true))
                rtc1_calls = rtc1_calls + 1
                assert(trace == "1", "driver tracing must be enabled at the suspend boundary")
                assert(brightness == 0, "driver readback must confirm the frontlight is off before suspend")
                wall = wall + rtc_elapsed
                return rtc_result
            end
            wifi = command:sub(-1) == "1"
            return 0
        end },
    }
    modules.pw4_power = loadWithStubs("pw4_power", modules, simulated)
    local Dashboard = loadWithStubs("deskdash_dashboard", modules, simulated)
    local preferences = { units = "metric", city = "Home" }
    local weather_dash = setmetatable({ settings = preferences, location = { city = preferences.city },
        pw = { wifi = 0 }, schedule = Schedule.new(false, wall), redraw = nop }, { __index = Dashboard })
    weather_dash:finishWeather({ units = "metric" }, {
        data = {}, wifi_s = 1, location = { lat = 40, lon = -73, offset = -18000, city = "Detected" },
    })
    eq("automatic coordinates are available to the session", weather_dash.location.lon, -73)
    eq("automatic location keeps the configured city label", weather_dash.location.city, "Home")
    eq("automatic coordinates stay outside the preferences", preferences.lat or preferences.lon, nil)
    local dash = setmetatable({
        settings = { battery_mode = true }, pw = { wakes = 0 }, page = 1, schedule = Schedule.new(false, 0),
        localNow = function() return 30 end,
        redraw = function() paints = paints + 1 end, scheduleTick = function() ticks = ticks + 1 end,
    }, { __index = Dashboard })
    for _, delay in ipairs{ 60, 120, 240, 480, 900, 900 } do
        dash:sleepUntilNextMinute()
        eq("suspend failure restores touch, Wi-Fi, and frontlight", touched and wifi and brightness == 18, true)
        eq("suspend failure backs off", dash.schedule.suspend_retry_at - clock, delay)
        eq("suspend failure bars immediate retry", dash:canSleep(), false)
        clock = clock + delay
    end
    eq("suspend failures keep minute ticks running", ticks, 6)
    eq("repeated suspend failures draw the warning once", paints, 1)
    eq("repeated suspend failures keep WallDash open", closed, 0)
    rtc_result, rtc_elapsed = 0, 30
    dash:sleepUntilNextMinute()
    eq("successful suspend clears retry deadline", dash.schedule.suspend_retry_at, nil)
    eq("successful suspend clears failure warning", dash.schedule.suspend_failures, nil)
    brightness = 5 -- The firmware can turn the frontlight back on at a different level on wake.
    rtc_elapsed = 0
    dash:sleepUntilNextMinute()
    eq("immediate rtcwake return backs off even with a zero exit status", dash.schedule.suspend_retry_at - clock, 60)
    eq("immediate wake restores touch, Wi-Fi, and the original frontlight level",
        touched and wifi and brightness == 18, true)
    eq("trace setting is restored after suspend returns", trace, "0")
    eq("kernel begin marker includes the cycle and requested alarm",
        kernel_log[1]:match("walldash: mem 1000 begin rtc=30s") ~= nil, true)
    eq("kernel begin marker includes the latest EPDC wait result",
        kernel_log[1]:find("epdc_wait=marker:4,rc:0,errno:0,ms:12.0", 1, true) ~= nil, true)
    eq("kernel return marker records time spent awake", kernel_log[2]:find("awake_ms=0.0", 1, true) ~= nil, true)
    eq("kernel return marker records the same cycle and error status",
        kernel_log[2]:match("walldash: mem 1000 return rc=1") ~= nil, true)

    local function runRetry()
        local action = assert(retry)
        retry = nil
        action()
    end
    local function startRadioShutdown()
        modules.pw4_power:restore()
        dash.schedule = Schedule.new(false, 0)
        wlan, sdio, rtc_elapsed = "dormant", "SDIO", 30
        dash:sleepUntilNextMinute()
    end
    local logged = #kernel_log
    startRadioShutdown()
    eq("Wi-Fi close acknowledgment keeps the system awake while the card is registered", #kernel_log, logged)
    eq("shutdown wait leaves touch responsive", touched, true)
    wlan = nil
    runRetry()
    eq("removing the interface alone still waits for SDIO", #kernel_log, logged)
    sdio = nil
    runRetry()
    eq("suspend starts once both Wi-Fi devices are removed", #kernel_log, logged + 2)
    eq("kernel marker records SDIO removal", kernel_log[logged + 1]:find("sdio=absent wifi_settle=removed", 1, true) ~= nil, true)

    logged = #kernel_log
    startRadioShutdown()
    clock = clock + 2
    runRetry()
    eq("unremoved SDIO card does not block sleep indefinitely", #kernel_log, logged + 2)
    eq("kernel marker records teardown timeout", kernel_log[logged + 1]:find("sdio=SDIO wifi_settle=timeout", 1, true) ~= nil, true)
    eq("same shutdown request does not cause a new wait every minute", modules.pw4_power:wifiShutdownPending(), false)

    logged = #kernel_log
    startRadioShutdown()
    ac = true
    runRetry()
    eq("plugging in cancels pending suspend", #kernel_log, logged)
    eq("plugging in restores Wi-Fi while staying awake", wifi and touched, true)

    local second = 55
    ac = false
    dash.localNow = function() return second end
    startRadioShutdown()
    second = 56
    runRetry()
    eq("Wi-Fi wait leaves the minute tick intact near the RTC cutoff", #kernel_log, logged)
    eq("Wi-Fi wait stops retrying inside the RTC cutoff", retry, nil)

    local power = modules.pw4_power
    rtc0_clock, rtc0_alarm, rtc0_wakeup = "2000", "", "disabled"
    brightness = 0
    local previous_rtc1_calls = rtc1_calls
    logged = #kernel_log
    eq("free RTC0 is preferred for real mem suspend", power:suspend(30, false), true)
    eq("RTC0 uses the hardware clock plus the requested delay and margin",
        kernel_log[logged + 1]:find("rtc_device=rtc0 rtc0_alarm=2031", 1, true) ~= nil, true)
    eq("RTC0 cleanup clears its still-pending alarm after wake", rtc0_alarm, "")
    eq("RTC0 cleanup restores the disabled wake flag", rtc0_wakeup, "disabled")
    eq("successful RTC0 selection never touches RTC1", rtc1_calls, previous_rtc1_calls)

    rtc0_alarm = "3333\n"
    eq("reserved RTC0 falls back to an idle RTC1", power:suspend(30, false), true)
    eq("stock RTC0 alarm is preserved", rtc0_alarm, "3333\n")
    eq("RTC0 wake flag stays untouched when already reserved", rtc0_wakeup, "disabled")
    eq("fallback uses RTC1 once", rtc1_calls, previous_rtc1_calls + 1)

    rtc1_alarm = "4444\n"
    eq("busy alarms skip suspend", power:suspend(30, false), false)
    rtc1_alarm = nil
    eq("unreadable RTC1 state also skips suspend", power:suspend(30, false), false)
    eq("reserved or unknown RTC1 is never touched", rtc1_calls, previous_rtc1_calls + 1)

    rtc0_alarm, rtc1_alarm, rtc0_conflict = "", "", true
    eq("RTC0 reservation lost at arm time falls back", power:suspend(30, false), true)
    eq("failed RTC0 arm preserves the competing alarm", rtc0_alarm, "3434\n")
    rtc0_conflict = false

    rtc0_alarm, rtc0_bad_readback = "", true
    eq("unverified RTC0 arm falls back", power:suspend(30, false), true)
    eq("RTC0 cleanup leaves a different read-back alarm alone", rtc0_alarm, "4545\n")
    rtc0_bad_readback = false

    rtc0_alarm, rtc0_wakeup, rtc0_failed_suspend = "", "disabled", true
    previous_rtc1_calls = rtc1_calls
    eq("a failed mem request is reported without a second suspend", power:suspend(30, false), false)
    eq("failed RTC0 suspend still clears its alarm", rtc0_alarm, "")
    eq("failed RTC0 suspend restores its wake flag", rtc0_wakeup, "disabled")
    eq("failed RTC0 mem request leaves RTC1 untouched", rtc1_calls, previous_rtc1_calls)
    eq("RTC0 uses the standard kernel mem entry", rtc0_calls, 2)
end

do
    local Log = require("deskdash_log")
    local path = os.tmpname()
    local function read(name)
        local file = assert(io.open(name, "rb"))
        local data = file:read("*a")
        file:close()
        return data
    end
    local header = "label\n"
    assert(Log.append(path, 12, "one\n", header))
    assert(Log.append(path, 12, "two\n", header))
    eq("log rotation starts with a clean header", read(path), "label\ntwo\n")
    eq("log rotation retains the previous file", read(path .. ".1"), "label\none\n")
    eq("an oversized log entry is dropped", Log.append(path, 12, "1234567\n", header), nil)
    os.remove(path)
    os.remove(path .. ".1")

    local file = assert(io.open(path, "wb"))
    file:write("older\n")
    file:close()
    assert(Log.append(path, 12, "new\n", header))
    eq("log header migration preserves the old columns", read(path .. ".old"), "older\n")
    os.remove(path)
    os.remove(path .. ".old")
end

local standalone_settings = assert(loadfile("standalone/settings.lua"))
do
    local stage, replaced, removed, closed, contents = nil, false, false, false, nil
    local settings = setfenv(standalone_settings, setmetatable({
        arg = {},
        loadfile = function() return function() return { deskdash_battery_mode = false, deskdash_city = "Home" } end end,
        io = { open = function()
            if stage == "open" then return nil, "disk full" end
            return {
                write = function(_, data) if stage == "write" then return nil, "disk full" end contents = data; return true end,
                close = function()
                    closed = true
                    if stage == "close" then return nil, "disk full" end
                    return true
                end,
            }
        end },
        os = {
            remove = function() removed = true end,
            rename = function()
                if stage == "rename" then return nil, "disk full" end
                replaced = true
                return true
            end,
        },
    }, { __index = _G }))()
    for _, fault in ipairs{"open", "write", "close", "rename"} do
        stage, closed, removed = fault, false, false
        local ok, saved, err = pcall(settings.flush, settings)
        eq("settings return an error without throwing at " .. fault, ok and saved == nil and err, "disk full")
        eq("failed " .. fault .. " preserves the previous config", replaced, false)
        eq("failed " .. fault .. " cleans up open temporary files", closed == (fault ~= "open") and removed == closed, true)
    end
    stage = nil
    eq("settings can be saved after space is restored", settings:flush() and replaced, true)
    local prefs = settings.preferences
    eq("legacy false overrides the battery default", prefs.battery_mode, false)
    eq("missing language uses the default", prefs.language, "en")
    stage = "rename"
    settings:change("language", "zh")
    eq("failed save rolls the live preference back", prefs.language, "en")
    stage = nil
    assert(settings:change("language", "zh"))
    eq("successful save updates the same live preferences", prefs.language, "zh")
    local saved = assert(loadstring(contents))()
    eq("saving a preference retains the configured city", saved.deskdash_city, "Home")
    eq("saving a preference leaves unconfigured coordinates absent", saved.deskdash_lat or saved.deskdash_lon, nil)
end

local standalone_input = assert(loadfile("standalone/input.lua"))
do
    local polls, errno, reads, closes, reconnects = 1, 11, 0, 0, 0
    local fake = {
        POLLIN = 1, POLLERR = 8, POLLHUP = 16, EINTR = 4, EAGAIN = 11,
        poll = function() return polls end,
        read = function() reads = reads + 1; return -1 end,
        close = function() closes = closes + 1 end,
    }
    local stubs = {
        ffi = { C = fake, sizeof = function() return 16 end, errno = function() return errno end },
        ["ffi/posix_h"] = {}, ["ffi/linux_input_h"] = {}, ["libs/libkoreader-lfs"] = {}, ["ui/time"] = {},
        logger = { warn = function() end },
    }
    local Input = setfenv(standalone_input, setmetatable({
        require = function(name) return stubs[name] or require(name) end,
    }, { __index = _G }))()
    local fd = { fd = 10, revents = 17 }
    local input = setmetatable({ count = 1, fds = { [0] = fd }, acquire = function(self)
        reconnects = reconnects + 1
        self.count = 1
        return true
    end }, Input)
    input:poll(1000, {})
    eq("POLLIN with POLLHUP closes and reacquires the input device", closes == 1 and reconnects == 1 and reads == 0, true)
    polls, errno = -1, 4
    input:poll(1000, {})
    eq("interrupted input poll does not attempt another reconnect", reconnects, 1)
    polls, errno = 1, 11
    eq("a second consecutive hangup exits the UI", pcall(input.poll, input, 1000, {}), false)
    fd.revents, input.count, input.reconnecting = 1, 1, nil
    input:poll(1000, {})
    eq("a drained non-blocking input does not reconnect", reads == 1 and reconnects == 1, true)
end

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
