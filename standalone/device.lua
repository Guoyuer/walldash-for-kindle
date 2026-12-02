local ffi = require("ffi")
local time = require("ui/time")

local function yes() return true end
local function no() return false end
local Device = {
    model = "KindlePaperWhite4", display_dpi = 300,
    isKindle = yes, isREAGL = yes, isRex = yes, canHWInvert = yes, canModifyFBInfo = yes,
    hasReliableMxcWaitFor = yes,
    hasBGRFrameBuffer = no, hasColorScreen = no, canHWDither = no, hasEclipseWfm = no,
    hasKaleidoWfm = no, isZelda = no, isMTK = no, isNightModeChallenged = no,
    isKobo = no, isMk7 = no, isPocketBook = no, isRemarkable = no,
    isSonyPRSTUX = no, isCervantes = no,
}
-- The pinned framebuffer exposes send errors via debug, but refreshWaitForLast
-- discards the completion ioctl's result.
local function traceRefresh(device, screen)
    device.refresh_trace = {}
    screen.debug = function(message, detail)
        local trace = device.refresh_trace
        local update = message:match("^mxc_update: (.+)$")
        if update then
            trace.update = update
            trace.updates = (trace.updates or 0) + 1
        elseif message == "MXCFB_SEND_UPDATE ioctl failed:"
            or message == "MXCFB_WAIT_FOR_UPDATE_SUBMISSION ioctl failed:" then
            trace.update_error = message .. " " .. tostring(detail)
        end
    end

    local wait = screen.mech_wait_update_complete
    if not wait then return end
    screen.mech_wait_update_complete = function(fb, marker)
        local start = time.now()
        local rc = wait(fb, marker)
        local errno = rc == -1 and ffi.errno() or 0
        local trace = device.refresh_trace
        trace.wait = string.format("marker:%d,rc:%d,errno:%d,ms:%.1f",
            marker, rc, errno, time.to_ms(time.since(start)))
        if rc == -1 then
            trace.wait_error = trace.wait
            ffi.errno(errno)
        end
        return rc
    end
end

function Device:takeRefreshTrace()
    local trace = self.refresh_trace
    if not trace then return "epdc=unavailable" end
    self.refresh_trace = {}
    return string.format('epdc_updates=%d epdc_last="%s" epdc_wait=%s epdc_wait_error=%s epdc_update_error="%s"',
        trace.updates or 0, trace.update or "none", trace.wait or "none",
        trace.wait_error or "none", trace.update_error or "none")
end

function Device:openScreen()
    if os.getenv("WALLDASH_OFFSCREEN") == "1" then
        self.isKindle = no
        local BB = require("ffi/blitbuffer")
        self.screen = require("ffi/framebuffer"):new{
            device = self, bb = BB.new(1072, 1448, BB.TYPE_BB8), debug = function() end,
        }
    else
        self.screen = require("ffi/framebuffer_mxcfb"):new{ device = self, debug = function() end }
        traceRefresh(self, self.screen)
    end
    return self.screen
end
return Device
