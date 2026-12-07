-- Every control drawn at a result row's right is one the row makes room
-- for: the name and the line under it stop short of it (Render/Layout.lua)
-- and the shortcut numbers' gutter moves it (Search/Results/Shortcuts.lua).
-- The CVar value box was in neither and drew over both (2026-12-07).
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local s = f:read("*a")
    f:close()
    return s
end

local tests = {}

function tests.everyRightSideControl_hasItsRoom()
    local made = {}
    for _, path in ipairs({ "Search/Results/Rows/SettingWidgets.lua", "Search/Results/Render/Widgets.lua" }) do
        for name in Read(path):gmatch("row%.(setting%w+Group)%s*=") do made[name] = true end
        for name in Read(path):gmatch("row%.(setting%w+Shell)%s*[,=]") do made[name] = true end
        for name in Read(path):gmatch("resultRow%.(setting%w+Group)%s*=") do made[name] = true end
    end
    H.assertTrue(made.settingSliderGroup and made.settingValueShell, "the controls are found")
    local layout, gutter = Read("Search/Results/Render/Layout.lua"), Read("Search/Results/Shortcuts.lua")
    local missing = {}
    for name in pairs(made) do
        if not layout:find("rightAnchor, rightOffset = resultRow." .. name, 1, true) then
            missing[#missing + 1] = name .. " (Layout)"
        end
        if not gutter:find("ReplaceRightPointToShortcut(row, row." .. name .. ")", 1, true) then
            missing[#missing + 1] = name .. " (gutter)"
        end
        if not gutter:find("RestoreRightPointFromShortcut(row, row." .. name .. ",", 1, true) then
            missing[#missing + 1] = name .. " (gutter restore)"
        end
    end
    table.sort(missing)
    H.assertEq(table.concat(missing, ", "), "", "every control has its room")
end

local pass, fail, failures = H.runSuite("RowWidgetRoom", tests)
return { pass = pass, fail = fail, failures = failures }
