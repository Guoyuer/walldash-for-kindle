local Log = {}

-- One active file and one size-based backup. Keep a separate .old only for
-- an existing CSV with a different column layout.
function Log.append(path, limit, data, header)
    if #data + #(header or "") > limit then return nil, "log entry exceeds size limit" end
    local file, err = io.open(path, "a+b")
    if not file then return nil, err end
    local size, seek_error = file:seek("end")
    if not size then file:close(); return nil, seek_error end

    local incompatible = false
    if header and size > 0 then
        file:seek("set")
        incompatible = (file:read("*l") or "") .. "\n" ~= header
    end
    local separator = ""
    if size > 0 and file:seek("end", -1) and file:read(1) ~= "\n" then separator = "\n" end
    if incompatible or size + #separator + #data > limit then
        file:close()
        local rotated, rename_error = os.rename(path, path .. (incompatible and ".old" or ".1"))
        if not rotated then return nil, rename_error end
        file, err = io.open(path, "ab")
        if not file then return nil, err end
        size, separator = 0, ""
    else
        file:seek("end")
    end

    local written, write_error = file:write((size == 0 and header or "") .. separator .. data)
    local closed, close_error = file:close()
    if not written or not closed then return nil, write_error or close_error end
    return true
end

return Log
