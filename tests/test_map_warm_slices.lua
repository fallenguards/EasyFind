-- The map lists built after login (MapSearch/Search/Sources.lua
-- WarmUISearchCaches): the character's zone is read in a sliced run.
local H = require("Harness")

local function Load(world, mapID)
    local f = assert(io.open(H.ADDON_ROOT .. "/MapSearch/Search/Sources.lua", "rb"))
    local src = f:read("*a")
    f:close()
    local s = assert(src:find("function MapSearch:WarmUISearchCaches()", 1, true))
    local e = select(2, assert(src:find("\nend\n", s, true)))
    local log, runs = {}, {}
    local function Note(name) return function() log[#log + 1] = name end end
    local MapSearch = { BuildWorldZoneCache = Note("zones"), RequestGlobalInstanceCache = Note("instances"),
                        GetStaticLocations = function(_, m) log[#log + 1] = "places " .. m end }
    local env = setmetatable({
        MapSearch = MapSearch, WorldMapFrame = world,
        GetBestMapForUnit = function() return mapID end,
        GetLocalScans = function(_, m) log[#log + 1] = "scans " .. m end,
        Utils = { RunSliced = function(fn, _, budget, label) runs[#runs + 1] = { fn = fn, budget = budget, label = label } end,
                  SliceCheckpoint = Note("pause") },
    }, { __index = _G })
    assert(load(src:sub(s, e), "=Sources.lua warm", "t", env))()
    MapSearch:WarmUISearchCaches()
    return log, runs
end

local tests = {}

function tests.theZoneIsReadInASlicedRun()
    local log, runs = Load({ GetMapID = function() return 5 end }, 37)
    H.assertEq(table.concat(log, ","), "zones,instances", "nothing of the zone at once")
    H.assertEq(#runs, 1)
    H.assertEq(runs[1].budget, 4)
    runs[1].fn()
    H.assertEq(table.concat(log, ",", 3), "scans 37,pause,places 37")
end

function tests.noMapYet_nothingToRead()
    local _, runs = Load(nil, 37)
    H.assertEq(#runs, 0)
    _, runs = Load({ GetMapID = function() return nil end }, nil)
    H.assertEq(#runs, 0)
end

local pass, fail, failures = H.runSuite("MapWarmSlices", tests)
return { pass = pass, fail = fail, failures = failures }
