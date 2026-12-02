local lfs = require("libs/libkoreader-lfs")
local FontList = { fontdir = "./fonts" }
function FontList:getFontList()
    if self.files then return self.files end
    local files = {}
    for dir in lfs.dir(self.fontdir) do
        local path = self.fontdir .. "/" .. dir
        if dir ~= "." and dir ~= ".." and lfs.attributes(path, "mode") == "directory" then
            for file in lfs.dir(path) do
                if file:match("%.[ot]tf$") then files[#files + 1] = path .. "/" .. file end
            end
        end
    end
    table.sort(files)
    self.files = files
    return files
end
return FontList
