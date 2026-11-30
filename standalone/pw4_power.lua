local Device = require("device")
local logger = require("logger")
local time = require("ui/time")
local Power = {}

local RTC = "/dev/rtc1"          -- the wake-capable RTC on the PW4 (snvs)
local RTC_ERROR = "/tmp/deskdash_rtcwake.err"
local PM_TRACE = "/sys/power/pm_print_times"
local KERNEL_LOG = "/dev/kmsg"
local FRONTLIGHT = "/sys/class/backlight/bl/brightness"

local function readFile(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local v = f:read("*l"); f:close()
    return v
end

local function writeLine(path, value)
    local f = io.open(path, "w")
    if not f then return false end
    local written = f:write(value, "\n")
    local closed = f:close()
    return not not (written and closed)
end

local function commandOK(rc)
    return rc == 0 or rc == true
end

local function setPowerProperty(service, property, value)
    local rc = os.execute("timeout -s KILL 3 lipc-set-prop com.lab126." .. service .. " " .. property .. " " .. value)
    if commandOK(rc) then return true end
    logger.warn("deskdash: failed to set", property, value, rc)
    return false
end

local function getPowerProperty(service, property)
    local p = io.popen("timeout -s KILL 3 lipc-get-prop com.lab126." .. service .. " " .. property .. " 2>/dev/null")
    if not p then return end
    local value = p:read("*l")
    p:close()
    return value
end

Power.readFile = readFile

function Power:external()
    return readFile("/sys/class/power_supply/bd71827_ac/online") == "1"
end

function Power:setScreenSaverBlocked(blocked)
    if not Device:isKindle() then return true end
    return setPowerProperty("powerd", "preventScreenSaver", blocked and 1 or 0)
end

function Power:resetTouch()
    if not Device:isKindle() then return end
    local file = io.open("/proc/touch", "w")
    if file then file:write("unlock"); file:close() end
end

-- Battery mode switches Wi-Fi off between weather fetches (it otherwise reassociates at every minute wake).
-- Only Wi-Fi we switched off ourselves is switched back on.
function Power:setWifi(on)
    if not Device:isKindle() then return end
    if on and self.wifi_off then
        if setPowerProperty("cmd", "wirelessEnable", 1) then self.wifi_off = nil end
    elseif not on and not self.wifi_off then
        if getPowerProperty("cmd", "wirelessEnable") == "1" and setPowerProperty("cmd", "wirelessEnable", 0) then
            self.wifi_off = true
        end
    end
end

-- /proc/touch: "lock" puts the gt9xx to sleep and cuts its power, "unlock" resets and wakes it.
function Power:setTouch(on)
    if not Device:isKindle() or (not on) == (self.touch_locked or false) then return end
    local f = io.open("/proc/touch", "w")
    if not f then return end
    local written = f:write(on and "unlock" or "lock")
    local closed = f:close()
    if written and closed then self.touch_locked = not on or nil end
end

function Power:restore()
    self:setTouch(true)
    if self.restore_brightness then
        if writeLine(FRONTLIGHT, self.restore_brightness) then
            self.restore_brightness = nil
        else
            logger.warn("deskdash: could not restore frontlight")
        end
    end
    self:setWifi(true)
end

function Power:prepareSleep(keep_awake)
    -- The frontlight comes back on at every resume, so switch it off while in battery mode;
    -- it (and Wi-Fi) are turned back on only when staying awake (power button, charger).
    if not keep_awake then self:setWifi(false) end
    if not Device:isKindle() then return end
    local brightness = tonumber(readFile(FRONTLIGHT)) or 0
    if brightness > 0 then
        self.restore_brightness = self.restore_brightness or brightness
        writeLine(FRONTLIGHT, 0)
        if (tonumber(readFile(FRONTLIGHT)) or 0) > 0 then writeLine(FRONTLIGHT, 0) end
    end
end

function Power:suspend(secs, was_on_ac)
    -- time.now() is monotonic (stops while suspended), so suspend_resume_awake is only the awake part of rtcwake.
    -- The PW4 saves its previous kernel ring at boot. Keep these markers there so
    -- a reset inside rtcwake leaves a begin marker followed by the driver callbacks.
    local trace = readFile(PM_TRACE)
    local undo_trace = trace == "0" and writeLine(PM_TRACE, "1")
    local id = os.time()
    local marked = writeLine(KERNEL_LOG, string.format(
        "<6>walldash: mem %d begin rtc=%ds ac=%d touch_locked=%d wifi_off=%d wlan=%s trace=%d",
        id, secs, was_on_ac and 1 or 0, self.touch_locked and 1 or 0, self.wifi_off and 1 or 0,
        readFile("/sys/class/net/wlan0/operstate") or "absent", (undo_trace or trace == "1") and 1 or 0))
    if not self.suspend_trace_warned and (not marked or (not undo_trace and trace ~= "1")) then
        self.suspend_trace_warned = true
        logger.warn("deskdash: kernel suspend tracing unavailable")
    end
    local wall_start, awake_start = os.time(), time.now()
    local rc = os.execute(string.format("rtcwake -d %s -m mem -s %d >/dev/null 2>%s", RTC, secs, RTC_ERROR))
    local elapsed = os.time() - wall_start
    local early = secs - elapsed
    local slept = elapsed - time.to_number(time.since(awake_start))
    writeLine(KERNEL_LOG, string.format("<6>walldash: mem %d return rc=%s elapsed=%ds slept=%.2fs",
        id, tostring(rc), elapsed, slept))
    if undo_trace and not writeLine(PM_TRACE, "0") then
        logger.warn("deskdash: could not restore kernel suspend trace setting")
    end

    local ok = commandOK(rc)
    if not ok then logger.warn("deskdash: rtcwake failed", rc, readFile(RTC_ERROR) or "") end
    return ok, early, slept
end

return Power
