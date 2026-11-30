package.path = "app/?.lua;" .. package.path
local Log = require("deskdash_log")

-- Drain the pipe even when flash is full so logging cannot stop the UI.
local path = assert(arg[1])
for line in io.lines() do
    Log.append(path, 256 * 1024, line:sub(1, 4096) .. "\n")
end
