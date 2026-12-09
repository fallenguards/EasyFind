-- No tracked file names the world databases our generated data comes from
-- (2026-12-09: "surely you are not putting this in commit/documentation
-- messages in our repo/ship??"). Say "a world database"; the generators
-- in dev/ keep their own notes. Case-sensitive, so items such as Fresh
-- Mangos never count.
local H = require("Harness")

-- In pieces, so this file never matches itself.
local NAMES = { "Ma" .. "NGOS", "Trinity" .. "Core", "Azeroth" .. "Core" }

local tests = {}

function tests.noTrackedFile_namesAWorldDatabase()
    local p = assert(io.popen('git -C "' .. H.ADDON_ROOT .. '" ls-files'))
    local bad = {}
    for rel in p:lines() do
        if rel:find("%.lua$") or rel:find("%.md$") or rel:find("%.toc$") or rel:find("%.txt$") or rel:find("%.yml$") then
            local fh = io.open(H.ADDON_ROOT .. "/" .. rel, "rb")
            local text = fh and fh:read("a") or ""
            if fh then fh:close() end
            for _, name in ipairs(NAMES) do
                if text:find(name, 1, true) then bad[#bad + 1] = rel .. ": " .. name end
            end
        end
    end
    p:close()
    H.assertEq(#bad, 0, "say \"a world database\" instead:\n  " .. table.concat(bad, "\n  "))
end

local pass, fail, failures = H.runSuite("NoSourceNames", tests)
return { pass = pass, fail = fail, failures = failures }
