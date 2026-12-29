-- A result row makes its setting controls (check box, slider, steppers,
-- dropdown, key buttons) the first time it shows a setting, not when the
-- row is made: the first search of a session built them for every row.
local H = require("Harness")

local function Read(rel)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
    local src = f:read("*a")
    f:close()
    return src
end

-- The real render over a stand-in builder that records and stops there.
local function Session()
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.ResultRender = ns.ResultRender or {}
    ns.ResultRender.AbbrevBinding = function(s) return s end
    ns.ResultRender.SetClippedText = function() end
    ns.Calculator = ns.Calculator or {}
    ns.ResultIcons = ns.ResultIcons or {}
    local s = { made = 0, scaled = {} }
    ns.ResultRows = ns.ResultRows or {}
    ns.ResultRows.CreateSettingWidgets = function(row)
        s.made = s.made + 1
        row.settingState, row.settingSliderValue = {}, { "slider value" }
        error("built")
    end
    ns.Results = ns.Results or {}
    ns.Results.SetScaledFont = function(_, fontString, font) s.scaled[#s.scaled + 1] = { fontString, font } end
    H.loadModule("Search/Results/Render/Widgets.lua", env, ns)
    function s.Draw(row, data, entry) return pcall(ns.ResultRender.SettingsWidget, row, data, entry or {}) end
    return s
end

local tests = {}

function tests.aPlainRow_makesNoControls()
    local s = Session()
    local row = {}
    H.assertTrue(s.Draw(row, { name = "Mount Journal" }), "drawn with nothing to hide")
    H.assertTrue(s.Draw(row, nil), "a row with no data")
    H.assertEq(s.made, 0)
    H.assertNil(row.settingState)
end

function tests.aSettingRow_makesThemOnce()
    local s = Session()
    local row = {}
    local ok, err = s.Draw(row, { name = "Auto Loot", settingVariable = "autoLootDefault", settingType = "checkbox" })
    H.assertTrue(not ok and tostring(err):find("built", 1, true) ~= nil, "the builder ran")
    H.assertEq(s.made, 1)
end

function tests.aKeybindRow_makesThem()
    local s = Session()
    s.Draw({}, { name = "Jump", settingType = "keybind", bindingAction = "JUMP" })
    H.assertEq(s.made, 1)
end

function tests.aPathRowOfASetting_makesNone()
    local s = Session()
    local row = {}
    H.assertTrue(s.Draw(row, { name = "Controls", settingVariable = "x" }, { isPathNode = true }))
    H.assertEq(s.made, 0)
end

function tests.theNewControls_getTheRowsFontScale()
    local src = Read("Search/Results/Render/Widgets.lua")
    local gate = assert(src:find("ns.ResultRows.CreateSettingWidgets(resultRow)", 1, true), "the render makes them")
    H.assertTrue(src:sub(gate, gate + 200):find('SetScaledFont(resultRow.settingSliderValue, "GameFontNormalSmall")', 1, true) ~= nil,
        "scaled as ApplyResultRowFonts does at a row's making")
end

function tests.aNewRow_makesNoneOfThem()
    local src = Read("Search/Results/Rows/ResultButton.lua")
    H.assertNil(src:find("CreateSettingWidgets", 1, true), "not at the row's making")
end

local pass, fail, failures = H.runSuite("SettingWidgetsLazy", tests)
return { pass = pass, fail = fail, failures = failures }
