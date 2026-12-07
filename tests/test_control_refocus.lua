-- A control on a row (a value box's arrows, a slider, its steppers, a
-- check box row) hands the keyboard back to the search bar as a round
-- trip: the bar keeps its text, selection and row instead of a fresh
-- focus's select-all, which flashed the whole query at each press of a
-- CVar's arrow and let the next letter replace it (2026-12-07).
local H = require("Harness")

local function Read(rel)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
    local src = f:read("*a")
    f:close()
    return src
end

local tests = {}

function tests.theRefocus_holdsTheBarThroughItsFocusGain()
    local env = H.newEnv()
    local ns = H.newNs(env)
    local seen = {}
    local editBox = { blockFocus = true }
    function editBox:SetFocus() seen.heldDuringGain = self._efClipboardHold end
    ns.Search.GetSearchFrame = function() return { editBox = editBox } end
    ns.Search.GetNavFrame = function() return { IsKeyboardEnabled = function() return false end } end
    H.loadModule("Search/Focus.lua", env, ns)
    ns.SearchFocus:RefocusSearchEditBox()
    H.assertTrue(seen.heldDuringGain, "the focus gain sees the hold")
    H.assertNil(editBox._efClipboardHold, "and it is let go after")
    H.assertNil(editBox.blockFocus)
end

function tests.rowControls_refocusOnlyThroughIt()
    local direct = {}
    for _, path in ipairs({ "Search/Results/Render/Widgets.lua", "Search/Results/Rows/SettingWidgets.lua",
                            "Search/Results/Rows/Settings.lua", "Search/Results/Rows/Interactions.lua" }) do
        local src = Read(path)
        for line in src:gmatch("[^\n]+") do
            if line:find("editBox:SetFocus()", 1, true) and not line:find("^%s*%-%-") then
                direct[#direct + 1] = path
            end
        end
    end
    H.assertEq(table.concat(direct, ", "), "", "no bare focus on the bar from a row's control")
end

-- The press itself costs the bar the keyboard: its focus-loss handler takes
-- it straight back for a left press on the results that no text box took,
-- so the caret never blinks out between press and release.
function tests.aPressOnTheResults_neverLetsTheCaretGo()
    local src = Read("Search/SearchBar.lua")
    local from = assert(src:find('editBox:SetScript("OnEditFocusLost"', 1, true))
    local to = assert(src:find("self:HighlightText(0, 0)\n        -- Entering keyboard-nav mode", from, true))
    local body = src:sub(from, to)
    H.assertTrue(body:find('IsMouseButtonDown("LeftButton") and resultsFrame and resultsFrame:IsMouseOver()', 1, true) ~= nil,
        "a left press on the results")
    H.assertTrue(body:find('IsObjectType("EditBox")', 1, true) ~= nil, "a text box pressed keeps the keys")
    H.assertTrue(body:find("ns.SearchFocus:RefocusSearchEditBox()", 1, true) ~= nil, "taken back, held")
end

local pass, fail, failures = H.runSuite("ControlRefocus", tests)
return { pass = pass, fail = fail, failures = failures }
