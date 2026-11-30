local ffi = require("ffi")
require("ffi/posix_h")
require("ffi/linux_input_h")
local lfs = require("libs/libkoreader-lfs")
local time = require("ui/time")
local logger = require("logger")
local band = require("bit").band
local C = ffi.C
local POLL_FAILURE = C.POLLERR + C.POLLHUP + 0x20 -- Linux POLLNVAL is missing from the bundled declarations.
local Input = {}
Input.__index = Input

local function readName(node)
    local f = io.open("/sys/class/input/" .. node .. "/device/name", "r")
    if not f then return "" end
    local name = f:read("*l")
    f:close()
    return name or ""
end

function Input.open(screen)
    local self = setmetatable({ screen = screen, count = 0, fds = ffi.new("struct pollfd[8]"),
        event = ffi.new("struct input_event[1]"), kinds = {} }, Input)
    if os.getenv("WALLDASH_OFFSCREEN") ~= "1" then
        local ok, err = self:acquire()
        if not ok then self:close(); error(err) end
    end
    return self
end

function Input:acquire()
    local has_touch = false
    for node in lfs.dir("/sys/class/input") do
        if node:match("^event%d+$") then
            local name = readName(node)
            local kind = name == "goodix-ts" and "touch" or
                (name:find("powerkey", 1, true) or name == "bd71827-power") and "power"
            if kind and self.count < 8 then
                local fd = C.open("/dev/input/" .. node, C.O_RDONLY + C.O_NONBLOCK + C.O_CLOEXEC)
                if fd ~= -1 then
                    if C.ioctl(fd, C.EVIOCGRAB, ffi.cast("int", 1)) == -1 then
                        C.close(fd)
                        return nil, "could not acquire " .. node
                    end
                    self.fds[self.count].fd = fd
                    self.fds[self.count].events = C.POLLIN
                    self.kinds[self.count] = kind
                    has_touch = has_touch or kind == "touch"
                    self.count = self.count + 1
                end
            end
        end
    end
    if not has_touch then return nil, "PW4 touch device unavailable" end
    return true
end

function Input:close()
    for i = 0, self.count - 1 do C.close(self.fds[i].fd) end
    self.count = 0
    self.x, self.y, self.down, self.first, self.held = nil, nil, nil, nil, nil
    self.active, self.slot = nil, nil
end

function Input:reconnect(reason)
    self:close()
    if self.reconnecting then error("WallDash input failed after reconnect: " .. reason) end
    self.reconnecting = true
    logger.warn("deskdash: reopening input devices", reason)
    local ok, err = self:acquire()
    if not ok then self:close(); error(err) end
end

function Input:point()
    local x, y, screen = self.x, self.y, self.screen
    if screen:getRotationMode() == screen.DEVICE_ROTATED_CLOCKWISE then
        x, y = screen:getWidth() - 1 - y, x
    end
    return { x = x, y = y }
end

function Input:emit(widget)
    if not self.x or not self.y or not self.down then return end
    local latest = self:point()
    if self.active then
        self.first = self.first or latest
        if not self.held and time.since(self.down) >= time.s(0.5)
            and math.abs(latest.x - self.first.x) < 20 and math.abs(latest.y - self.first.y) < 20 then
            self.held = true
            widget:onHold(nil, { pos = latest })
        end
        return
    end
    local first, held = self.first or latest, self.held
    self.down, self.first, self.held = nil, nil, nil
    if held then return end
    local dx, dy = latest.x - first.x, latest.y - first.y
    if math.abs(dx) >= 50 and math.abs(dx) > math.abs(dy) then
        widget:onSwipe(nil, { pos = first, direction = dx > 0 and "east" or "west" })
    elseif math.abs(dx) < 28 and math.abs(dy) < 28 then
        widget:onTap(nil, { pos = latest })
    end
end

function Input:touch(ev, widget)
    local code, value = ev.code, tonumber(ev.value)
    if ev.type == C.EV_ABS then
        if code == C.ABS_MT_SLOT then
            self.slot = value
        elseif (self.slot or 0) == 0 then
            if code == C.ABS_MT_TRACKING_ID then
                self.active = value >= 0
                if self.active then self.down, self.first, self.held = time.now(), nil, nil end
            elseif code == C.ABS_MT_POSITION_X then
                self.x = value
            elseif code == C.ABS_MT_POSITION_Y then
                self.y = value
            end
        end
    elseif ev.type == C.EV_SYN then
        if code == C.SYN_DROPPED then
            self.down, self.first, self.active, self.slot = nil, nil, false, nil
        elseif code == C.SYN_REPORT then
            self:emit(widget)
        end
    end
end

function Input:poll(delay, widget)
    local ready = C.poll(self.fds, self.count, self.down and math.min(50, delay) or delay)
    if ready < 0 then
        local errno = ffi.errno()
        if errno ~= C.EINTR then return self:reconnect("poll errno " .. errno) end
        return
    end
    if ready > 0 then
        local event_size = ffi.sizeof(self.event)
        for i = 0, self.count - 1 do
            local fd = self.fds[i]
            if band(fd.revents, POLL_FAILURE) ~= 0 then return self:reconnect("input device disconnected") end
            if band(fd.revents, C.POLLIN) ~= 0 then
                while widget do
                    local n = C.read(fd.fd, self.event, event_size)
                    if n ~= event_size then
                        local errno = ffi.errno()
                        if n < 0 and (errno == C.EAGAIN or errno == C.EINTR) then break end
                        return self:reconnect("input read failed")
                    end
                    local ev = self.event[0]
                    if self.kinds[i] == "touch" then
                        self:touch(ev, widget)
                    elseif ev.type == C.EV_KEY and ev.code == 116 and ev.value == 1 then
                        widget:onPowerButton()
                    end
                end
            end
        end
    end
    self.reconnecting = nil
    if widget and self.active then self:emit(widget) end
end

return Input
