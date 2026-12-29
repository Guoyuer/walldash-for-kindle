local ffi = require("ffi")
local ffiutil = require("ffi/util")
local buffer = require("string.buffer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local time = require("ui/time")
local Bench = require("deskdash_benchmark")
local Weather = require("deskdash_weather")

local Job = {}
-- Kindle's /tmp shares a small RAM filesystem with the system logs.
local CACHE = "../cache"
local PREFIX = "deskdash_weather."
local PATH = CACHE .. "/" .. PREFIX

local function processExists(pid)
    return ffi.C.kill(pid, 0) == 0 or ffi.errno() == ffi.C.EPERM
end

local function removeStaleFiles()
    if ffi.os == "Windows" then return end
    local ok, entries, dir = pcall(lfs.dir, CACHE)
    if not ok then return end
    local stale = {}
    for name in entries, dir do
        local pid = tonumber(name:match("^deskdash_weather%.([1-9]%d*)$")
            or name:match("^deskdash_weather%.([1-9]%d*)%.http%.[1-4]$"))
        if pid and pid <= 2147483647 then
            local path = CACHE .. "/" .. name
            -- curl can still be alive in the worker's group after WallDash exits.
            if lfs.symlinkattributes(path, "mode") == "file" and not processExists(pid) and not processExists(-pid) then
                table.insert(stale, path)
            end
        end
    end
    for _, path in ipairs(stale) do os.remove(path) end
end

removeStaleFiles()

-- Polls 4x a second: Wi-Fi is the most expensive thing the dashboard does, so don't keep it on waiting for a poll.
local function waitForWifi()
    local deadline = time.now() + time.s(30)
    -- Open in the weather child: never share a parent's LIPC handle across fork.
    local ok, lipc = pcall(require, "libopenlipclua")
    local opened, handle
    if ok then opened, handle = pcall(lipc.open_no_name) end
    if not opened then handle = nil end
    repeat
        local state
        if handle then
            ok, state = pcall(handle.get_string_property, handle, "com.lab126.wifid", "cmState")
            if not ok or not state then
                handle:close()
                handle = nil
            end
        end
        if not handle then
            local p = io.popen("timeout -s KILL 3 lipc-get-prop com.lab126.wifid cmState 2>/dev/null")
            state = p and p:read("*l")
            if p then p:close() end
        end
        if state == "CONNECTED" then
            if handle then handle:close() end
            return true
        end
        ffiutil.usleep(250000)
    until time.now() >= deadline
    if handle then handle:close() end
    logger.warn("deskdash: Wi-Fi not connected after 30 s")
    return false
end

-- opts: location, units, station, kindle, benchmark, want_aq
local function collect(opts, pid)
    local sample = Bench.start(opts.benchmark, "weather")
    local wifi_started = time.now()
    local connected = not opts.kindle or waitForWifi()
    local result = { wifi_s = time.to_number(time.since(wifi_started)) }
    Bench.mark(sample, "wifi")
    if not connected then
        Bench.finish(sample)
        result.phases = sample.phases
        return result
    end

    local lat, lon = opts.location.lat, opts.location.lon
    if not (lat and lon) then
        local loc = Weather.locate()
        if loc then
            lat, lon = loc.lat, loc.lon
            result.location = loc
        end
    end
    Bench.mark(sample, "locate")
    if lat and lon then
        local station = opts.station or Weather.findStation(lat, lon)   -- once; the dashboard caches it
        result.station = station
        Bench.mark(sample, "station")
        local requests = { Weather.forecastRequest(lat, lon, opts.units), Weather.alertsRequest(lat, lon) }
        local obs_i, aq_i
        if station then table.insert(requests, Weather.observationRequest(station)); obs_i = #requests end
        if opts.want_aq then table.insert(requests, Weather.airQualityRequest(lat, lon)); aq_i = #requests end
        local bodies = Weather.curlAll(requests, PATH .. pid .. ".http.")
        Bench.mark(sample, "http")
        local data, err = Weather.parseForecast(bodies[1])
        if not data then logger.warn("deskdash: fetch failed", err) end
        result.data = data
        result.alerts = Weather.parseAlerts(bodies[2])
        result.obs = obs_i and Weather.parseObservation(bodies[obs_i], station)
        result.aq = aq_i and Weather.parseAirQuality(bodies[aq_i])
    end
    Bench.finish(sample)
    result.phases = sample.phases   -- the dashboard adds them to its hourly metrics
    return result
end

function Job.start(opts)
    return ffiutil.runInSubProcess(function(pid)
        local result = collect(opts, pid)
        local encoded = buffer.encode(result)
        local path = PATH .. pid
        local file, open_err = io.open(path, "wb")
        if not file then
            logger.warn("deskdash: could not open weather result", open_err)
            return
        end
        local written, write_err = file:write(encoded)
        local closed, close_err = file:close()
        if not written or not closed then
            logger.warn("deskdash: could not write weather result", write_err or close_err)
            os.remove(path)
        end
    end)
end

-- Read only after the child has exited. A temporary file avoids pipe-buffer stalls.
function Job.take(pid)
    if not ffiutil.isSubProcessDone(pid) then return false end
    local path = PATH .. pid
    local file = io.open(path, "rb")
    if not file then return true end
    local encoded = file:read("*a")
    file:close()
    os.remove(path)
    local ok, result = pcall(buffer.decode, encoded)
    return true, ok and type(result) == "table" and result or nil
end

local function discard(pid, loop, reaped)
    reaped = reaped or ffiutil.isSubProcessDone(pid)
    if reaped and processExists(pid) then return end -- PID has been reused.
    if reaped and not processExists(-pid) then
        local path = PATH .. pid
        os.remove(path)
        for i = 1, 4 do os.remove(path .. ".http." .. i) end
    elseif loop then
        loop:scheduleIn(0.25, discard, pid, loop, reaped)
    end
end

-- On close, leave any still-live group's files for the next startup scan.
function Job.cancel(pid, loop)
    ffiutil.terminateSubProcess(pid)
    discard(pid, loop)
end

return Job
