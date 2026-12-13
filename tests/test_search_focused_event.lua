-- Extensions hear the player put the cursor in the search bar (MINOR 19,
-- "searchFocused"): the moment to read again what they let go stale. A
-- rebuild an extension asks for is no search (EasyFind: HandyNotes
-- Extension 1.0.5 read every map's pins each 30 s on its own rebuild,
-- 2026-12-12). Fired on a real focus only: never the load-time focus the
-- bar refuses, never focus coming back from the clipboard box.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local tests = {}

function tests.aRealFocus_firesSearchFocused()
    local src = Read("Search/SearchBar.lua")
    local from = assert(src:find('editBox:SetScript("OnEditFocusGained", function(self)', 1, true))
    local body = src:sub(from, src:find("\n    end)\n", from, true))
    local fire = body:find('API.Fire("easyfind", "searchFocused")', 1, true)
    H.assertNotNil(fire, "the focus handler fires it")
    H.assertTrue(body:find("self:ClearFocus()\n                return", 1, true) < fire, "after the refused focus returns")
    H.assertTrue(body:find("if self._efClipboardHold then return end", 1, true) < fire, "after the clipboard's return")
    H.assertNotNil(Read("Core/API.lua"):find("searchFocused (MINOR 19", 1, true), "listed among EasyFind's events")
end

local pass, fail, failures = H.runSuite("SearchFocusedEvent", tests)
return { pass = pass, fail = fail, failures = failures }
