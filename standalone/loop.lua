local time = require("ui/time")
local Loop = { timers = {}, dirty = {} }
local refresh = { full = "refreshFull", ui = "refreshUI", partial = "refreshPartial", fast = "refreshFast" }

function Loop:scheduleIn(delay, action, ...)
    self.timers[#self.timers + 1] = { at = time.now() + time.s(delay), run = action, args = {...} }
end

function Loop:nextTick(action, ...) self:scheduleIn(0, action, ...) end

function Loop:unschedule(action)
    for i = #self.timers, 1, -1 do
        if self.timers[i].run == action then table.remove(self.timers, i) end
    end
end

function Loop:setDirty(widget, mode, region)
    if widget then self.paint = widget end
    if mode then self.dirty[#self.dirty + 1] = { mode = mode, region = region } end
end

function Loop:forceRePaint()
    local widget, jobs = self.paint, self.dirty
    if not widget and #jobs == 0 then return end
    self.paint, self.dirty = nil, {}
    local screen = self.screen
    if widget then
        screen:beforePaint()
        widget:paintTo(screen.bb, 0, 0)
        screen:afterPaint()
    end
    for _, job in ipairs(jobs) do
        local r = job.region
        screen[refresh[job.mode]](screen, r and r.x or 0, r and r.y or 0,
            r and r.w or screen:getWidth(), r and r.h or screen:getHeight())
    end
end

function Loop:waitForVSync() self.screen:refreshWaitForLast() end
function Loop:show(dashboard, mode)
    self.dashboard = dashboard
    self:setDirty(dashboard, mode)
    self:nextTick(dashboard.reportReady, dashboard)
end

function Loop:close(dashboard)
    if dashboard ~= self.dashboard then return end
    dashboard:onCloseWidget()
    self.timers = {}
    self.dashboard = nil
end

function Loop:dispatchTimers()
    local next_at = math.huge
    for i, t in ipairs(self.timers) do
        if t.at <= time.now() then
            table.remove(self.timers, i)
            t.run(unpack(t.args))
            return 0
        end
        next_at = math.min(next_at, t.at)
    end
    return math.min(1000, math.max(0, math.ceil(time.to_s(next_at - time.now()) * 1000)))
end

function Loop:run(input)
    while self.dashboard do
        self:forceRePaint()
        local delay = self:dispatchTimers()
        if delay > 0 and self.dashboard then input:poll(delay, self.dashboard) end
    end
end
return Loop
