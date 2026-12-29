local Schedule = {}
Schedule.__index = Schedule

local NIGHT = { from = 2, to = 5, step = 10 }
local FORECAST_GAP = 5 * 60
local RETRY_MAX = 15 * 60
local BATTERY_RETRY_MIN = 5 * 60
local BATTERY_RETRY_MAX = 30 * 60
local SUSPEND_WARNING = 3

function Schedule.new(ac, wall)
    return setmetatable({ ac = ac, last_touch = wall, weather_at = math.huge }, Schedule)
end

function Schedule.isNight(local_now)
    local hour = math.floor(local_now / 3600) % 24
    return hour >= NIGHT.from and hour < NIGHT.to
end

function Schedule.clockDelay(wall)
    return 60 - wall % 60 + 0.3
end

function Schedule.sleepDelay(local_now, force_with_ssh)
    local step = (Schedule.isNight(local_now) and NIGHT.step or 1) * 60
    local delay = force_with_ssh and 6 or step - local_now % step
    return delay >= 5 and delay or nil
end

function Schedule.weatherSlot(local_now, step, offset, gap)
    local seconds, shift = step * 60, offset * 60
    return (math.floor((local_now + gap - shift) / seconds) + 1) * seconds + shift - local_now
end

local function regularWeather(wall, local_now, ac, gap)
    return wall + Schedule.weatherSlot(local_now, ac and 15 or 60, 3, gap)
end

function Schedule:powerTick(ac, wall, local_now)
    local changed = ac ~= self.ac
    if changed then
        self.ac = ac
        self.suspend_failures, self.suspend_retry_at = nil, nil
        if ac and self.weather_retry then
            self.weather_at = math.min(self.weather_at, wall + RETRY_MAX)
        elseif self.last_weather and not self.weather_retry then
            self.weather_at = regularWeather(wall, local_now, ac, math.max(0, self.last_weather + FORECAST_GAP - wall))
        end
    end
    local hour = math.floor(wall / 3600)
    local hourly = local_now % 3600 < 60 and self.logged_hour ~= hour
    if hourly then self.logged_hour = hour end
    if changed then return ac and "plug" or "unplug" end
    if hourly then return "hour" end
end

function Schedule:weatherDue(wall, local_now)
    return not Schedule.isNight(local_now) and wall >= self.weather_at
end

function Schedule:weatherFinished(wall, local_now, ok, ac, has_forecast)
    if ok then
        self.last_weather, self.weather_retry = wall, nil
        self.weather_at = regularWeather(wall, local_now, ac, FORECAST_GAP)
    else
        local can_wait = not ac and has_forecast
        local minimum = can_wait and BATTERY_RETRY_MIN or 60
        local maximum = can_wait and BATTERY_RETRY_MAX or RETRY_MAX
        self.weather_retry = math.min(math.max((self.weather_retry or 0) * 2, minimum), maximum)
        self.weather_at = wall + self.weather_retry
    end
end

function Schedule:touch(wall)
    self.last_touch = wall
end

function Schedule:returnHome(page, wall)
    return page ~= 1 and wall - self.last_touch >= 120
end

function Schedule:canSleep(enabled, page, wall, mono, ac, forced, keep_awake)
    if not enabled then return false end
    if forced then return true end
    return not ac and page == 1 and not keep_awake and wall - self.last_touch >= 60
        and (not self.suspend_retry_at or mono >= self.suspend_retry_at)
end

function Schedule:suspendFinished(ok, early, slept, ac, monotonic, was_on_ac)
    if not ok or (early > 2 and slept < 1 and was_on_ac == ac) then
        self.suspend_failures = (self.suspend_failures or 0) + 1
        self.suspend_retry_at = monotonic + math.min(60 * 2 ^ math.min(self.suspend_failures - 1, 4), RETRY_MAX)
        return "failed", self.suspend_failures == SUSPEND_WARNING
    end
    self.suspend_failures, self.suspend_retry_at = nil, nil
    return early > 2 and "early" or "normal"
end

function Schedule:hasSuspendWarning()
    return (self.suspend_failures or 0) >= SUSPEND_WARNING
end

return Schedule
