-- Every extension shipped on CurseForge is in EasyFind's list (Core/Extensions.lua
-- FIRST_PARTY): the links EasyFind gives players and the tutorial's cards come
-- from it, and CVar Browser shipped without a line there ("make sure the next
-- easyfind update has all the extensions", 2026-12-09). Shipped: the extension's
-- toc names a CurseForge project and its repo has a release tag. Reads the
-- sibling repos where they are (the dev machine); where none is, it passes.
local H = require("Harness")

local function Read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local src = f:read("*a")
    f:close()
    return src
end

local function Lines(command)
    local p = io.popen(command)
    if not p then return {} end
    local out = {}
    for line in p:lines() do out[#out + 1] = line end
    p:close()
    return out
end

local tests = {}

function tests.everyShippedExtension_isListed()
    local list = assert(Read(H.ADDON_ROOT .. "/Core/Extensions.lua"))
    local parent = H.ADDON_ROOT .. "/.."
    local checked = 0
    for _, toc in ipairs(Lines("ls " .. parent .. "/EasyFind_*/*.toc " .. parent .. "/EasyChat/*.toc 2>/dev/null")) do
        local src = Read(toc) or ""
        -- One name a repo: its per-client tocs (_Vanilla, _TBC, _Mists) are the same addon.
        local addon = (toc:match("([^/]+)%.toc$") or ""):gsub("_Vanilla$", ""):gsub("_TBC$", ""):gsub("_Mists$", "")
            :gsub("_Classic$", ""):gsub("_Mainline$", "")
        local dir = toc:match("^(.*)/[^/]+$")
        if src:find("## X%-Curse%-Project%-ID:%s*%d+") and addon and not addon:find("Dev$") then
            local tags = Lines("git -C '" .. dir .. "' tag --list 'v*' 2>/dev/null")
            if #tags > 0 then
                checked = checked + 1
                H.assertTrue(list:find('addon = "' .. addon .. '"', 1, true) ~= nil,
                    addon .. " shipped on CurseForge but is not in Core/Extensions.lua's list")
            end
        end
    end
    H.assertTrue(checked == 0 or checked >= 10, "sibling repos read: " .. checked)
end

local pass, fail, failures = H.runSuite("ExtensionsListed", tests)
return { pass = pass, fail = fail, failures = failures }
