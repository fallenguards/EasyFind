-- EasyFind's dungeon and raid icons on the world map (Forever, Era, TBC)
-- get a switch (2026-12-01, a player: "is there a way to remove the
-- dungeon icons from the maps or some toggle?"): the setting was read but
-- nothing showed it.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local tests = {}

function tests.thePinsRead_theSetting()
    local pins = Read("MapSearch/InstancePins.lua")
    H.assertTrue(pins:find("db.foreverInstancePins == false", 1, true) ~= nil)
    H.assertTrue(pins:find('_G["SHOW_INSTANCE_ENTRANCES_ON_MAP_TEXT"] or L["OPT_INSTANCE_PINS"]', 1, true) ~= nil,
        "the game's own name for it first")
    H.assertTrue(Read("Core/Main.lua"):find("foreverInstancePins = true,", 1, true) ~= nil, "on by default")
end

function tests.theWindowAndTheBar_bothShowIt()
    local panel = Read("Apps/Options/OptionsPanel.lua")
    H.assertTrue(panel:find('CreateCheckbox(mapIconSettings, "InstancePins", ns.InstancePinsLabel()', 1, true) ~= nil)
    H.assertTrue(panel:find("optionsFrame.instancePinsCheckbox:SetChecked(EasyFind.db.foreverInstancePins ~= false)", 1, true) ~= nil,
        "follows a change made on the bar")
    H.assertTrue(panel:find('"mapWaypointOnly", "foreverInstancePins",', 1, true) ~= nil, "the map's reset puts it back")
    local rows = Read("Core/SettingsRows.lua")
    H.assertTrue(rows:find("Check(ns.InstancePinsLabel(), nil,", 1, true) ~= nil)
end

function tests.aChange_redrawsTheMapsIcons()
    local panel = Read("Apps/Options/OptionsPanel.lua")
    local s = assert(panel:find('CreateCheckbox(mapIconSettings, "InstancePins"', 1, true))
    H.assertTrue(panel:find("ns.RefreshInstancePins()", s, true) ~= nil)
    H.assertTrue(Read("Core/SettingsRows.lua"):find("ns.RefreshInstancePins()", 1, true) ~= nil)
    H.assertTrue(Read("Core/Main.lua"):find("if ns.RefreshInstancePins then ns.RefreshInstancePins() end", 1, true) ~= nil,
        "and after a reset")
end

local pass, fail, failures = H.runSuite("InstancePinsSwitch", tests)
return { pass = pass, fail = fail, failures = failures }
