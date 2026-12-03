-- A setting's slider in the results never cuts the value the game holds.
-- Our own range for a variable the game's panel lacks can sit under what
-- the game takes (nameplate distance: 20 to 41 here, 45 on Forever): the
-- slider showed 45 as 41 and any touch wrote 41 or less (a player's report,
-- 2026-12-03). Drawing a row writes nothing; only the player's touch does.
local H = require("Harness")

local function Source()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Results/Render/Widgets.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local tests = {}

function tests.bothSliders_reachTheValueSet()
    local src = Source()
    H.assertTrue(src:find("local sMax = mmax(data.settingMax or 1, numVal)", 1, true) ~= nil, "the checkbox slider")
    H.assertTrue(src:find("local sMin, sMax = mmin(data.settingMin, numVal), mmax(data.settingMax, numVal)", 1, true) ~= nil,
        "the plain slider")
    local _, cuts = src:gsub("local sMax = data%.settingMax", "")
    H.assertEq(cuts, 0, "no slider takes our range alone")
end

function tests.drawingARow_writesNothing()
    local src = Source()
    for start in src:gmatch("()slider:SetMinMaxValues%(sMin, sMax%)") do
        local before = src:sub(start - 200, start)
        H.assertTrue(before:find("slider._updating = true", 1, true) ~= nil, "range and value set under the guard")
    end
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Results/Rows/SettingWidgets.lua", "rb"))
    local widgets = f:read("*a")
    f:close()
    H.assertTrue(widgets:find("if self._updating then return end\n        applySettingValue", 1, true) ~= nil
        or widgets:find("if self._updating then return end\r\n        applySettingValue", 1, true) ~= nil,
        "the change handler writes only outside the guard")
end

-- Another addon changing the setting under a row already drawn: the arrows
-- stepped the drawn value and wrote it back.
function tests.theArrows_stepFromTheGamesValueNow()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Results/Rows/SettingWidgets.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    H.assertTrue(src:find("local cur = tonumber(Rows:ReadSettingVariable(slider._settingVar)) or slider:GetValue()", 1, true) ~= nil,
        "read live")
    H.assertTrue(src:find("stepBack:SetScript(\"OnClick\", function() Step(-1) end)", 1, true) ~= nil, "back")
    H.assertTrue(src:find("stepFwd:SetScript(\"OnClick\", function() Step(1) end)", 1, true) ~= nil, "forward")
    H.assertTrue(src:find("local cur = slider:GetValue()", 1, true) == nil, "no step from the drawn value")
end

local pass, fail, failures = H.runSuite("SettingSliderRange", tests)
return { pass = pass, fail = fail, failures = failures }
