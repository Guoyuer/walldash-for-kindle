local function yes() return true end
local function no() return false end
local Device = {
    model = "KindlePaperWhite4", display_dpi = 300,
    isKindle = yes, isREAGL = yes, isRex = yes, canHWInvert = yes, canModifyFBInfo = yes,
    isTouchDevice = yes, hasReliableMxcWaitFor = yes,
    hasBGRFrameBuffer = no, hasColorScreen = no, canHWDither = no, hasEclipseWfm = no,
    hasKaleidoWfm = no, isZelda = no, isMTK = no, isNightModeChallenged = no,
    isKobo = no, isMark7 = no, isMk7 = no, isPocketBook = no, isRemarkable = no,
    isSonyPRSTUX = no, isCervantes = no, isSDL = no,
}
function Device:openScreen()
    if os.getenv("WALLDASH_OFFSCREEN") == "1" then
        self.isKindle = no
        local BB = require("ffi/blitbuffer")
        self.screen = require("ffi/framebuffer"):new{
            device = self, bb = BB.new(1072, 1448, BB.TYPE_BB8), debug = function() end,
        }
    else
        self.screen = require("ffi/framebuffer_mxcfb"):new{ device = self, debug = function() end }
    end
    return self.screen
end
return Device
