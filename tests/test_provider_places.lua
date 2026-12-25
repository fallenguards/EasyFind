-- An extension's row with places(row) (a fish caught in several zones) is
-- one map row whose spots fold under it: pinned together on the viewed
-- map, listed on a map where one of them is, the GPS keeping place(row).
-- API.ShowPlaces opens the map tab on such a row (MINOR 3, 2026-10-30).
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Chunk(path, from, to, ret, env)
    local src = Read(path)
    local s = assert(src:find(from, 1, true), from)
    local e = to and assert(src:find(to, s, true), to) or #src + 1
    return assert(load(src:sub(s, e - 1) .. "\nreturn " .. ret, "=" .. path, "t", setmetatable(env, { __index = _G })))()
end

local SPOTS = { { name = "Lake", mapID = 10, x = 0.2, y = 0.3, step = "Fish here" },
                { name = "River", mapID = 20, x = 0.5, y = 0.5 },
                { name = "Pond", mapID = 10, x = 0.7, y = 0.8 } }
local FISH = { key = "fishing", category = "fishing", label = "Fish", place = function() return SPOTS[2] end,
               places = function(row) return row.spots end }
local EXT = { Providers = { byKey = { fishing = FISH }, byCategory = { fishing = FISH } } }
local ROWS = { { name = "Mud Snapper", category = "fishing", spots = SPOTS },
               { name = "Eel", category = "fishing", spots = {} } }

local function Vec(x, y) return { x = x, y = y, GetXY = function(self) return self.x, self.y end } end

local function Unsliced(fn, ...) return fn(...) end

local function Env(extra)
    local env = { ns = { Extensions = EXT, Database = { uiSearchData = ROWS } }, MapSearch = {},
                  C_Map = { GetMapInfo = function(id) return { name = "Zone" .. id } end },
                  -- The file's own locals the cut piece reads.
                  wipe = function(t) for k in pairs(t) do t[k] = nil end return t end, tsort = table.sort,
                  Utils = { SliceCheckpoint = function() end } }
    for k, v in pairs(extra or {}) do env[k] = v end
    env.Utils.Unsliced = env.Utils.Unsliced or Unsliced
    return env
end

local function Appender()
    return Chunk("MapSearch/Search/Results.lua", "-- Every spot a provider's row stands for",
        "-- The spot a provider's row stands for", "{ append = AppendProviderRows, spots = ProviderSpots }", Env())
end

local function OnMap(list, m)
    local out = {}
    for _, s in ipairs(list) do if s.coordMapID == m then out[#out + 1] = s end end
    return out
end

local tests = {}

function tests.aRowsSpots_areMapPlacesOfItsNameFoldedUnderIt()
    local fns = Appender()
    local fresh = {}
    fns.append(fresh, "mud", nil)
    H.assertEq(#fresh, 2, "both rows in a global search")
    local head = fresh[1]
    H.assertEq(head.name, "Mud Snapper")
    H.assertEq(#head.spots, 3)
    H.assertEq(head.spots[1].coordMapID, 10, "a spot carries its map for the pins and the ranking")
    H.assertEq(head.spots[1].destName, "Lake")
    H.assertEq(head.spots[1].zoneName, "Zone10")
    H.assertEq(head.spots[1].category, "fishing")
    H.assertEq(head.placeOf, FISH.place, "place(row) stays the GPS's spot")
    H.assertEq(fresh[2].spots, nil, "a row with no spots is the plain place row it was")
    fns.append(fresh, "mud", nil)
    H.assertEq(fresh[3], head, "one map row per search row, kept across queries")
end

-- Each provider's rows are kept between queries until they change
-- (Database.rowsGen): a walk of the whole search data on every one, two to
-- six per map tab search, was part of its 150-550 ms frames (2026-12-13).
-- Another provider reloading during the walk's pause compacts the search
-- data under it: a row past the new end was read as nil and its fields
-- indexed (the talents' twin, 2026-12-14), and rows shifted down behind
-- the walk were skipped. The walk goes again; every fish is found.
function tests.theDataShrinkingDuringTheWalk_losesNoRow()
    local rows = {}
    for i = 1, 600 do rows[i] = { name = "Old Toy " .. i, category = "toys" } end
    for i = 1, 50 do rows[#rows + 1] = { name = "Mud Fish " .. i, category = "fishing", spots = {} } end
    local gens = { fishing = 1, toys = 1 }
    local env = Env({ Utils = { SliceCheckpoint = function()
        if gens.toys ~= 1 then return end
        -- The toys reload: 600 rows out, the fish shift down past the walk.
        for i = 1, 600 do table.remove(rows, 1) end
        gens.toys = 2
    end } })
    env.ns.Database = { uiSearchData = rows, rowsGen = gens }
    local fns = Chunk("MapSearch/Search/Results.lua", "-- Every spot a provider's row stands for",
        "-- The spot a provider's row stands for", "{ append = AppendProviderRows }", env)
    local fresh = {}
    fns.append(fresh, "mud", nil)
    H.assertEq(#fresh, 50, "every fish, none skipped")
end

function tests.aProvidersRows_areKeptUntilTheyChange()
    local rows = { { name = "Mud Snapper", category = "fishing", spots = SPOTS } }
    local env = Env()
    env.ns.Database = { uiSearchData = rows, rowsGen = { fishing = 1 } }
    local fns = Chunk("MapSearch/Search/Results.lua", "-- Every spot a provider's row stands for",
        "-- The spot a provider's row stands for", "{ append = AppendProviderRows }", env)
    local fresh = {}
    fns.append(fresh, "mud", nil)
    H.assertEq(#fresh, 1, "the first query walks")
    rows[2] = { name = "Mud Eel", category = "fishing", spots = {} }
    fresh = {}
    fns.append(fresh, "mud", nil)
    H.assertEq(#fresh, 1, "no walk while its rows are unchanged")
    env.ns.Database.rowsGen.fishing = 2
    fresh = {}
    fns.append(fresh, "mud", nil)
    H.assertEq(#fresh, 2, "walked again once they changed")
    local src = Read("Database/Main.lua")
    local at = assert(src:find("local function RemoveEntriesByCategory(category)", 1, true))
    H.assertTrue(src:find("Database.rowsGen[category] = (Database.rowsGen[category] or 0) + 1", at, true) ~= nil,
        "a removal changes the count")
    at = assert(src:find("function Database:ReplaceCategoryEntries", 1, true))
    H.assertTrue(src:find("self.rowsGen[category] = self.rowsGen[category] + 1", at, true) ~= nil,
        "and so do the rows that replace them")
end

-- A row its provider marks as no place (a zone's list of quests, not a
-- quest) is not listed among the map search's places.
function tests.aRowMarkedNoPlace_staysOutOfTheMapSearch()
    local rows = { { name = "Mud Snapper", category = "fishing", spots = SPOTS },
                   { name = "Mud fish of the lake", category = "fishing", noPlace = true } }
    local env = Env()
    env.ns.Database = { uiSearchData = rows, rowsGen = { fishing = 1 } }
    local fns = Chunk("MapSearch/Search/Results.lua", "-- Every spot a provider's row stands for",
        "-- The spot a provider's row stands for", "{ append = AppendProviderRows }", env)
    local fresh = {}
    fns.append(fresh, "mud", nil)
    H.assertEq(#fresh, 1, "the place alone")
    H.assertEq(fresh[1].name, "Mud Snapper")
end

function tests.theMapsOwnList_showsARowWhereOneOfItsSpotsIs()
    local fns = Appender()
    local fresh = {}
    fns.append(fresh, "mud", 10)
    H.assertEq(#fresh, 1, "Mud Snapper has spots on map 10; Eel names no map")
    fresh = {}
    fns.append(fresh, "mud", 30)
    H.assertEq(#fresh, 0, "no spot on map 30")
end

function tests.theSpotsFoldUnderTheRow_theViewedMapsInTheLocalList()
    local fns = Appender()
    local fresh = {}
    fns.append(fresh, "mud", nil)
    local head = fresh[1]
    local search = { isGlobalSearch = false }
    local attach = Chunk("MapSearch/Search/Results.lua", "local function AttachDuplicateSets",
        "-- The rows with their scores", "AttachProviderSpots",
        { Search = search, MapSearch = { SpotsOnMap = OnMap, ViewedMapID = function() return 10 end } })
    attach({ head })
    H.assertEq(#head.allInstances, 2, "the two spots on map 10 fold under it")
    head.allInstances = nil
    search.isGlobalSearch = true
    attach({ head })
    H.assertEq(head.allInstances, head.spots, "every spot in a global search")
end

function tests.theGpsSpot_carriesItsMapForThePins()
    local MapSearch = Chunk("MapSearch/Search/Results.lua", "function MapSearch.ResolvePlace",
        "-- Pure result computation", "MapSearch", Env({ GetTime = function() return 100 end }))
    local data = { placeOf = function() return SPOTS[1] end, providerRow = {} }
    MapSearch.ResolvePlace(data)
    H.assertEq(data.coordMapID, 10)
    H.assertEq(data.mapID, 10)
    H.assertEq(data.destName, "Lake")
end

-- The GPS could not reach the water: the spot goes, the row's own map
-- stays (Silithus listed with no map, 2026-12-09).
function tests.noSpot_keepsTheRowsOwnMap()
    local MapSearch = Chunk("MapSearch/Search/Results.lua", "function MapSearch.ResolvePlace",
        "-- Pure result computation", "MapSearch", Env({ GetTime = function() return 100 end }))
    local data = { placeOf = function() return nil end, providerRow = { mapID = 1451 }, mapID = 1451, x = 0.5 }
    MapSearch.ResolvePlace(data)
    H.assertEq(data.mapID, 1451, "its map")
    H.assertNil(data.x, "no spot")
    local spotless = { placeOf = function() return nil end, providerRow = {} }
    MapSearch.ResolvePlace(spotless)
    H.assertNil(spotless.mapID, "a row naming no map has none")
end

function tests.showPlaces_opensTheMapTabOnTheRowWithItsSpots()
    local opened, selected
    local env = Env({
        WorldMapFrame = { IsShown = function() return true end, GetMapID = function() return 10 end },
        ToggleWorldMap = function() end,
        CreateVector2D = Vec,
    })
    env.ns.MapTab = { OpenWithQuery = function(_, q) opened = q end }
    env.C_Map.GetBestMapForUnit = function() return 10 end
    env.C_Map.GetPlayerMapPosition = function() return Vec(0, 0) end
    env.C_Map.GetWorldPosFromMapPos = function(_, v) return 1, Vec(v.x * 100, v.y * 100) end
    local mapOpened
    env.MapSearch = { ProviderSpots = function(p, row) return Appender().spots(p, row) end,
                      SelectResult = function(_, data) selected = data end,
                      OpenMap = function() mapOpened = true return true end }
    local MapSearch = Chunk("MapSearch/UINavigation.lua", "function MapSearch.NearestSpot", nil, "MapSearch", env)
    H.assertTrue(MapSearch:ShowProviderPlaces(FISH, ROWS[1]))
    H.assertEq(opened, "Mud Snapper", "the map tab searched for the row")
    H.assertTrue(mapOpened, "the map opened through its door")
    H.assertEq(#selected.allInstances, 3, "its spots pinned together")
    H.assertEq(selected.coordMapID, 10, "the nearest spot's map, should none be on the viewed one")
    H.assertEq(selected.x, 0.2)
    H.assertEq(selected.placeOf, FISH.place)
    H.assertFalse(MapSearch:ShowProviderPlaces({ places = function() return {} end }, ROWS[2]), "no spots: nothing shown")
end

function tests.theApiOffersIt()
    local src = Read("Core/API.lua")
    H.assertTrue(src:find("places = \"function\"", 1, true) ~= nil, "places passes the provider check")
    H.assertTrue(src:find("function API.ShowPlaces(key, row)", 1, true) ~= nil)
    H.assertTrue(tonumber(src:match("MINOR = (%d+)")) >= 3, "places came with MINOR 3")
end

local pass, fail, failures = H.runSuite("ProviderPlaces", tests)
return { pass = pass, fail = fail, failures = failures }
