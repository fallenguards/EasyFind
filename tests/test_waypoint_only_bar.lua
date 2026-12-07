-- Game Waypoint Only from the main search bar (MapSearch/UINavigation.lua):
-- a place picked there dropped EasyFind's own pin whatever the option said,
-- only the map tab's search honoring it (a player's "only use game waypoint
-- setting is not working", 2026-12-04). The bar takes the map tab's branch.
local H = require("Harness")

local function Load(waypointOnly)
    local env = H.newEnv()
    local ns = H.newNs(env)
    local calls = {}
    local MapSearch = {
        WaypointOnly = function() return waypointOnly end,
        OpenMap = function(mapID) calls[#calls + 1] = "open " .. tostring(mapID) end,
        TurnMap = function() end,
    }
    function MapSearch:SelectResult(data) calls[#calls + 1] = "select " .. data.name end
    function MapSearch:ShowWaypointAt() calls[#calls + 1] = "our pin" end
    function MapSearch:SetActivePinState() end
    function MapSearch:RefreshAllClearButtons() end
    function MapSearch:TrackActivePin() calls[#calls + 1] = "track" end
    ns.MapSearch = MapSearch
    env.EasyFind = { db = { localMapDirectOpen = true } }
    H.loadModule("MapSearch/UINavigation.lua", env, ns)
    return MapSearch, calls
end

local tests = {}

function tests.onAPlace_theGamesWaypointAlone()
    local MapSearch, calls = Load(true)
    MapSearch:HandleUISearchClick({ name = "Priest Trainer", mapID = 1454, x = 0.4, y = 0.5 })
    H.assertEq(table.concat(calls, ", "), "open 1454, select Priest Trainer")
    calls[1], calls[2] = nil, nil
    MapSearch:HandleUISearchClick({ name = "Ragefire Chasm", isDungeonEntrance = true, entranceMapID = 1454,
                                    entranceX = 0.5, entranceY = 0.5 })
    H.assertEq(table.concat(calls, ", "), "open 1454, select Ragefire Chasm", "an entrance too")
end

function tests.off_ourPinAsBefore()
    local MapSearch, calls = Load(false)
    MapSearch:HandleUISearchClick({ name = "Priest Trainer", mapID = 1454, x = 0.4, y = 0.5 })
    H.assertEq(table.concat(calls, ", "), "open 1454, our pin, track")
end

-- A zone has no spot for a waypoint; the guide keeps its breadcrumbs.
function tests.aZoneOrTheGuide_keepTheirOwnWay()
    local MapSearch, calls = Load(true)
    MapSearch:HandleUISearchClick({ name = "Durotar", isZone = true, zoneMapID = 1411 })
    H.assertEq(table.concat(calls, ", "), "open nil")
    calls[1] = nil
    MapSearch:HandleUISearchClick({ name = "Priest Trainer", mapID = 1454, x = 0.4, y = 0.5 }, true)
    H.assertEq(table.concat(calls, ", "), "open 1454, our pin")
end

local pass, fail, failures = H.runSuite("WaypointOnlyBar", tests)
return { pass = pass, fail = fail, failures = failures }
