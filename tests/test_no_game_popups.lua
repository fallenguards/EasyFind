-- EasyFind's questions (reset, rename, destroy, keep these settings) show in
-- its own box (ns.ShowThemedDialog), never through the game's popups. The
-- game keeps one list of its open popups, and one shown from addon code
-- writes that list in the addon's name: the game's next exclusive popup reads
-- it before it takes its data, so its Accept is refused. A guild note could
-- not be saved ("EasyFind tried to call SetNote()").
local H = require("Harness")

local FORBIDDEN = { "StaticPopup_Show%s*%(", "StaticPopupDialogs%s*%[", "StaticPopup_Hide%s*%(", "StaticPopupSpecial_%a+%s*%(" }

-- The files each toc loads, the main addon's and every companion's.
local function Shipped()
    local files, seen = {}, {}
    local function FromToc(dir, toc)
        local f = io.open(H.ADDON_ROOT .. "/" .. dir .. toc, "rb")
        if not f then return end
        for line in f:lines() do
            local path = line:match("^([^#%s][^#%[]-%.lua)")
            if path then
                path = dir .. path:gsub("\\", "/")
                if not seen[path] then
                    seen[path] = true
                    files[#files + 1] = path
                end
            end
        end
        f:close()
    end
    FromToc("", "EasyFind.toc")
    local apps = assert(io.popen('ls "' .. H.ADDON_ROOT .. '/Apps"'))
    for name in apps:lines() do FromToc("Apps/" .. name .. "/", "EasyFind_" .. name .. ".toc") end
    apps:close()
    return files
end

local tests = {}

function tests.everyTocIsRead()
    local files = Shipped()
    H.assertTrue(#files > 250, "the main toc's files: " .. #files)
    local settings = false
    for _, path in ipairs(files) do settings = settings or path == "Apps/Settings/BlizzSearch.lua" end
    H.assertTrue(settings, "and the companions'")
end

function tests.noQuestionGoesThroughTheGamesPopups()
    local offenders = {}
    for _, path in ipairs(Shipped()) do
        local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
        local n = 0
        for line in f:lines() do
            n = n + 1
            local code = line:gsub("%-%-.*$", "")
            for _, pattern in ipairs(FORBIDDEN) do
                if code:find(pattern) then offenders[#offenders + 1] = path .. ":" .. n end
            end
        end
        f:close()
    end
    H.assertEq(table.concat(offenders, ", "), "", "the game's popup system used from addon code")
end

local pass, fail, failures = H.runSuite("NoGamePopups", tests)
return { pass = pass, fail = fail, failures = failures }
