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

-- The icon's tooltip says what a click does: with no GPS loaded a click
-- marks the door, and a tip (its own switch) says where to get the GPS.
local function Tooltip(gps, navigates, tipOff)
    local src = Read("MapSearch/InstancePins.lua")
    local s = assert(src:find("-- The GPS extension's store name", 1, true))
    local e = assert(src:find("-- A click leads there", s, true))
    local lines = {}
    local tip = {
        SetOwner = function() end, SetText = function(_, t) lines[#lines + 1] = t end,
        AddLine = function(_, t) lines[#lines + 1] = t end, Show = function() end,
    }
    local db = {}
    if tipOff then db.instancePinGpsTip = false end
    local env = setmetatable({
        GameTooltip = tip,
        L = setmetatable({ INSTANCE_PIN_GET_GPS_FMT = "Get %s" }, { __index = function(_, k) return k end }),
        ns = { FirstPartyExtensions = { { addon = "EasyFind_Notes", project = "Notes Project" },
                                        { addon = "EasyFind_GPS", project = "GPS Project" } } },
        EasyFind = {
            db = db,
            API = {
                HasAction = function(id, name) return gps and id == "gps" and name == "navigate" end,
                CallAction = function(id, name) return gps and navigates and id == "gps" and name == "mapClickNavigates" end,
            },
        },
    }, { __index = _G })
    local enter = assert(load(src:sub(s, e - 1) .. "\nreturn PinOnEnter", "=InstancePins tooltip", "t", env))()
    enter({ entry = { name = "Shadowfang Keep" } })
    return table.concat(lines, " | ")
end

function tests.theTooltip_saysWhatAClickDoes()
    H.assertEq(Tooltip(true, true), "Shadowfang Keep | Dungeon | INSTANCE_PIN_TT", "the GPS leads there")
    H.assertEq(Tooltip(false), "Shadowfang Keep | Dungeon | INSTANCE_PIN_WAYPOINT_TT | Get GPS Project",
        "no GPS: a waypoint, and where to get it")
    H.assertEq(Tooltip(false, false, true), "Shadowfang Keep | Dungeon | INSTANCE_PIN_WAYPOINT_TT", "the tip turned off")
    H.assertEq(Tooltip(true, false), "Shadowfang Keep | Dungeon | INSTANCE_PIN_WAYPOINT_TT",
        "the GPS there but map clicks set to a waypoint: no tip to get it")
end

function tests.theTip_hasItsSwitch_inTheWindowAndTheBar()
    H.assertTrue(Read("Core/Main.lua"):find("instancePinGpsTip = true,", 1, true) ~= nil, "on by default")
    local panel = Read("Apps/Options/OptionsPanel.lua")
    H.assertTrue(panel:find('CreateCheckbox(mapIconSettings, "InstancePinGpsTip", L["OPT_INSTANCE_PIN_GPS_TIP"]', 1, true) ~= nil)
    H.assertTrue(panel:find('"foreverInstancePins", "instancePinGpsTip",', 1, true) ~= nil, "the map's reset puts it back")
    H.assertTrue(Read("Core/SettingsRows.lua"):find('Check(L["OPT_INSTANCE_PIN_GPS_TIP"], nil,', 1, true) ~= nil)
end

local pass, fail, failures = H.runSuite("InstancePinsSwitch", tests)
return { pass = pass, fail = fail, failures = failures }
