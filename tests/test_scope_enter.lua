-- An Enter that takes a scope suggestion (@name) is that press's whole
-- work: the bar's own Enter handler runs for the same press and would
-- select the new list's first row.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local tests = {}

function tests.theEnterThatTookAScope_isMarked()
    local src = Read("Search/SearchBar.lua")
    local s = assert(src:find("if Filters:HandleQuickFilterKeyDown(self, key) then", 1, true))
    local e = assert(src:find("return", s, true))
    H.assertTrue(src:sub(s, e):find('if key == "ENTER" then Search._enterTakenAt = GetTime() end', 1, true) ~= nil)
end

function tests.theBarsEnter_standsDownForThatPress()
    local src = Read("Search/SearchBar.lua")
    local s = select(2, assert(src:find('editBox:SetScript("OnEnterPressed", function(self)\n', 1, true)))
    local first = src:sub(s + 1):match("^%s*([^\n]+)")
    H.assertEq(first, "if Search._enterTakenAt == GetTime() then return end")
end

local pass, fail, failures = H.runSuite("ScopeEnter", tests)
return { pass = pass, fail = fail, failures = failures }
