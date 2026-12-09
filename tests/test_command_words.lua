-- "/clear" (EasyFind's, clears the chat window) answers to "clear chat":
-- with only its own word "clear", a search for "clear chat" found nothing
-- (2026-12-09). The Commands filter's switches say what each one covers.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local tests = {}

function tests.clear_answersToClearChat()
    local src = Read("Search/Commands.lua")
    local s = assert(src:find("local SLASH_KEYWORDS = {", 1, true))
    local block = src:sub(s, s + 300)
    H.assertTrue(block:find('EASYFINDCLEARCHAT = { "clear", "clear chat", "wipe chat"', 1, true) ~= nil)
    H.assertTrue(src:find("keywords = SLASH_KEYWORDS[key],", 1, true) ~= nil, "given to the command's row")
    H.assertTrue(src:find('SLASH_EASYFINDCLEARCHAT1 = "/clear"', 1, true) ~= nil)
end

function tests.theCommandSwitches_sayWhatTheyCover()
    local src = Read("Search/Filters/Config.lua")
    H.assertTrue(src:find('dbKey = "commandShowNative", label = _G["DEFAULT"] or "Default", tooltip = L["FILTER_COMMANDS_NATIVE_TT"]',
        1, true) ~= nil)
    H.assertTrue(src:find('dbKey = "commandShowCustom", label = L["FILTER_EXTRA"], tooltip = L["FILTER_COMMANDS_EXTRA_TT"]',
        1, true) ~= nil)
end

local pass, fail, failures = H.runSuite("CommandWords", tests)
return { pass = pass, fail = fail, failures = failures }
