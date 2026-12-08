-- The world's zones for the search bar's map rows (MapSearch/Zones/Catalog.lua):
-- a loading screen's zone events reset the cache while its build ran, the
-- build asked for then found one running, and the running one ended stale:
-- no zones, so no map row at all in the bar (no dungeon row for "sm", "rfk",
-- "drowned city" inside Scarlet Monastery; Forever, 2026-12-08).
local H = require("Harness")

local function Load()
    local env = H.newEnv()
    local ns = H.newNs(env)
    local runs = {}
    ns.Utils.RunSliced = function(fn, onDone) runs[#runs + 1] = { fn = fn, done = onDone } end
    env.C_Map = { GetMapInfo = function(id) return { mapID = id, name = "Map " .. id, mapType = 3 } end,
                  GetMapChildrenInfo = function() return {} end }
    ns.MapUtils = { ZONE_ABBREVIATIONS = {}, WorldRoots = function() return { { mapID = 1414, name = "Kalimdor", mapType = 2 } } end }
    ns.MapSearch = {}
    H.loadModule("MapSearch/Zones/Catalog.lua", env, ns)
    local MS = ns.MapSearch
    MS.GetAllWorldZones = function() return { { mapID = 1413, name = "The Barrens" } } end
    local function Finish(i) local r = runs[i] r.done(true, r.fn()) end
    return MS, runs, Finish
end

local tests = {}

function tests.aResetDuringTheBuild_buildsAgain()
    local MS, runs, Finish = Load()
    MS:BuildWorldZoneCache()
    H.assertEq(#runs, 1)
    MS:ResetWorldZoneCache()                 -- the next zone event, mid-build
    MS:BuildWorldZoneCache()                 -- its rebuild finds one running
    H.assertEq(#runs, 1, "nothing new while one runs")
    Finish(1)                                -- stale: thrown away
    H.assertFalse(MS:HasWorldZoneCache())
    H.assertEq(#runs, 2, "and built again")
    Finish(2)
    H.assertTrue(MS:HasWorldZoneCache(), "the zones are there")
end

function tests.noReset_oneBuild()
    local MS, runs, Finish = Load()
    MS:BuildWorldZoneCache()
    Finish(1)
    H.assertTrue(MS:HasWorldZoneCache())
    H.assertEq(#runs, 1)
end

-- The bar's map pass with no zones asks for them; their end repaints it.
function tests.theBarsMapPass_asksForTheZones()
    local f = assert(io.open(H.ADDON_ROOT .. "/MapSearch/Search/Results.lua", "rb"))
    local src = f:read("*a")
    f:close()
    local s = assert(src:find("function MapSearch:SearchForUI", 1, true))
    local body = src:sub(s, s + 800)
    H.assertTrue(body:find("if self.BuildWorldZoneCache then self:BuildWorldZoneCache() end", 1, true) ~= nil)
end

local pass, fail, failures = H.runSuite("ZoneCacheRebuild", tests)
return { pass = pass, fail = fail, failures = failures }
