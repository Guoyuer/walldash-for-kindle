-- WallDash owns its bilingual catalog. The widgets use this for scope labels.
local function identity(message) return message end
return setmetatable({
    pgettext = function(_, message) return message end,
    wrapUntranslated = identity,
    wrapUntranslated_nowrap = identity,
}, { __call = function(_, message) return message end })
