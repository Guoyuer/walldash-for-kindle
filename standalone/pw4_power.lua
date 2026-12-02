local Device = require("device")
local logger = require("logger")
local time = require("ui/time")
local Power = {}

local RTC0 = "/sys/class/rtc/rtc0"
local RTC0_WAKEUP = RTC0 .. "/device/power/wakeup"
local RTC0_ALARM = RTC0 .. "/wakealarm"
local RTC1_ALARM = "/sys/class/rtc/rtc1/wakealarm"
local RTC_ERROR = "/tmp/deskdash_rtcwake.err"
local PM_TRACE = "/sys/power/pm_print_times"
local KERNEL_LOG = "/dev/kmsg"
local FRONTLIGHT = "/sys/class/backlight/bl/brightness"
local WLAN_STATE = "/sys/class/net/wlan0/operstate"
local WIFI_CARD = "/sys/class/mmc_host/mmc0/mmc0:0001/type"
local WIFI_SETTLE = time.s(2)

local function readFile(path, format)
    local f = io.open(path, "r")
    if not f then return nil end
    local v = f:read(format or "*l"); f:close()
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
        if setPowerProperty("cmd", "wirelessEnable", 1) then
            self.wifi_off, self.wifi_off_at, self.wifi_settle = nil, nil, nil
        end
    elseif not on and not self.wifi_off then
        if getPowerProperty("cmd", "wirelessEnable") == "1" and setPowerProperty("cmd", "wirelessEnable", 0) then
            self.wifi_off = true
            self.wifi_off_at = time.now()
        end
    end
end

function Power:wifiShutdownPending()
    self:setWifi(false)
    if not self.wifi_off_at then return false end
    if not readFile(WLAN_STATE) and not readFile(WIFI_CARD) then
        self.wifi_settle = "removed"
    elseif time.since(self.wifi_off_at) < WIFI_SETTLE then
        return true
    else
        self.wifi_settle = "timeout"
        logger.warn("deskdash: Wi-Fi card still registered after shutdown request")
    end
    self.wifi_off_at = nil
    return false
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

function Power:dimFrontlight()
    -- The frontlight comes back on at every resume, so switch it off while in battery mode;
    -- restore it when staying awake (power button, charger).
    if not Device:isKindle() then return end
    local brightness = tonumber(readFile(FRONTLIGHT)) or 0
    if brightness > 0 then
        self.restore_brightness = self.restore_brightness or brightness
        writeLine(FRONTLIGHT, 0)
        if (tonumber(readFile(FRONTLIGHT)) or 0) > 0 then writeLine(FRONTLIGHT, 0) end
    end
end

local function releaseRTC0(wakeup, deadline)
    local alarm = readFile(RTC0_ALARM, "*a")
    if deadline and alarm == deadline .. "\n" then
        if not writeLine(RTC0_ALARM, 0) then
            logger.warn("deskdash: could not clear the WallDash RTC0 alarm")
        end
        alarm = readFile(RTC0_ALARM, "*a")
    end
    if wakeup == "disabled" and alarm == "" and not writeLine(RTC0_WAKEUP, wakeup) then
        logger.warn("deskdash: could not restore RTC0 wake setting")
    end
end

local function armRTC0(secs)
    if readFile(RTC0_ALARM, "*a") ~= "" then return end
    local clock = tonumber(readFile(RTC0 .. "/since_epoch"))
    local wakeup = readFile(RTC0_WAKEUP)
    if not clock or (wakeup ~= "enabled" and wakeup ~= "disabled") then return end
    if wakeup == "disabled" and not writeLine(RTC0_WAKEUP, "enabled") then
        releaseRTC0(wakeup)
        return
    end

    -- A future sysfs alarm write rejects an active alarm. Match rtcwake's one-second margin.
    local deadline = string.format("%d", clock + secs + 1)
    if not writeLine(RTC0_ALARM, deadline) then
        releaseRTC0(wakeup)
        return
    end
    if readFile(RTC0_ALARM) ~= deadline then
        releaseRTC0(wakeup, deadline)
        return
    end
    return deadline, wakeup
end

function Power:suspend(secs, was_on_ac)
    -- time.now() is monotonic (stops while suspended), so suspend_resume_awake is only the awake part of rtcwake.
    -- The PW4 saves its previous kernel ring at boot. Keep these markers there so
    -- a reset inside rtcwake leaves a begin marker followed by the driver callbacks.
    local trace = readFile(PM_TRACE)
    local undo_trace = trace == "0" and writeLine(PM_TRACE, "1")
    local deadline, rtc0_wakeup = armRTC0(secs)
    local rtc
    if deadline then
        rtc = "rtc0"
    elseif readFile(RTC1_ALARM, "*a") == "" then
        rtc = "rtc1"
    end
    local id = os.time()
    local marked = writeLine(KERNEL_LOG, string.format(
        "<6>walldash: mem %d begin rtc=%ds ac=%d touch_locked=%d wifi_off=%d wlan=%s sdio=%s wifi_settle=%s trace=%d rtc_device=%s rtc0_alarm=%s %s",
        id, secs, was_on_ac and 1 or 0, self.touch_locked and 1 or 0, self.wifi_off and 1 or 0,
        readFile(WLAN_STATE) or "absent", readFile(WIFI_CARD) or "absent", self.wifi_settle or "none",
        (undo_trace or trace == "1") and 1 or 0, rtc or "unavailable", deadline or "none",
        Device:takeRefreshTrace()))
    if not self.suspend_trace_warned and (not marked or (not undo_trace and trace ~= "1")) then
        self.suspend_trace_warned = true
        logger.warn("deskdash: kernel suspend tracing unavailable")
    end
    local wall_start, awake_start = os.time(), time.now()
    local rc
    if rtc == "rtc0" then
        rc = writeLine("/sys/power/state", "mem") and 0 or 1
    elseif rtc == "rtc1" then
        rc = os.execute(string.format("rtcwake -d /dev/rtc1 -m mem -s %d >/dev/null 2>%s", secs, RTC_ERROR))
    end
    local elapsed = os.time() - wall_start
    local early = secs - elapsed
    local awake = time.to_number(time.since(awake_start))
    local slept = elapsed - awake
    writeLine(KERNEL_LOG, string.format("<6>walldash: mem %d return rc=%s elapsed=%ds slept=%.2fs awake_ms=%.1f rtc_device=%s",
        id, tostring(rc), elapsed, slept, awake * 1000, rtc or "unavailable"))
    if deadline then releaseRTC0(rtc0_wakeup, deadline) end
    if undo_trace and not writeLine(PM_TRACE, "0") then
        logger.warn("deskdash: could not restore kernel suspend trace setting")
    end

    local ok = commandOK(rc)
    if not ok then
        if rtc == "rtc1" then logger.warn("deskdash: rtcwake failed", rc, readFile(RTC_ERROR) or "")
        elseif rtc == "rtc0" then logger.warn("deskdash: RTC0 mem suspend failed")
        else logger.warn("deskdash: both RTC alarms are unavailable") end
    end
    return ok, early, slept
end

return Power
