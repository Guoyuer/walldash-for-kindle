local settings = { values = {} }
local FILE = "../settings.lua"
local function read(path, required)
    local chunk, err = loadfile(path)
    if not chunk then
        if required then error(err) end
        return {}
    end
    local ok, values = pcall(setfenv(chunk, {}))
    if ok and type(values) == "table" then return values end
    if required then error("could not import WallDash settings") end
    return {}
end
local migrate = arg[1] == "--import"
local source = read(migrate and assert(arg[2]) or FILE, migrate)
for key, value in pairs(source) do
    local kind = type(value)
    if type(key) == "string" and key:match("^deskdash_") and key ~= "deskdash_autostart"
        and (kind == "boolean" or kind == "number" or kind == "string") then
        settings.values[key] = value
    end
end

function settings:readSetting(key, default)
    if self.values[key] == nil then return default end
    return self.values[key]
end

local defaults = { battery_mode = true, clock_24h = true, invert_colors = false,
    landscape = false, language = "en", units = "metric" }
settings.preferences = setmetatable({}, { __index = function(_, key)
    return settings:readSetting("deskdash_" .. key, defaults[key])
end })

function settings:has(key) return self.values[key] ~= nil end
function settings:isTrue(key) return self.values[key] == true end
function settings:nilOrTrue(key) return self.values[key] ~= false end
function settings:saveSetting(key, value) self.values[key] = value end

function settings:flush()
    local keys, lines = {}, {"return {\n"}
    for key in pairs(self.values) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local value = self.values[key]
        local encoded = type(value) == "string" and string.format("%q", value) or tostring(value)
        lines[#lines + 1] = ("[%q] = %s,\n"):format(key, encoded)
    end
    lines[#lines + 1] = "}\n"

    local temporary = FILE .. ".new"
    local f, err = io.open(temporary, "w")
    if not f then return nil, err end
    local written, write_error = f:write(table.concat(lines))
    local closed, close_error = f:close()
    local saved, save_error
    if written and closed then saved, save_error = os.rename(temporary, FILE) end
    if not saved then
        os.remove(temporary)
        return nil, write_error or close_error or save_error
    end
    return true
end

function settings:change(name, value)
    local key = "deskdash_" .. name
    local previous = self.values[key]
    self.values[key] = value
    local saved, err = self:flush()
    if not saved then self.values[key] = previous end
    return saved, err
end

return settings
