-- The bar's order (Search/Query.lua FlatNameLess): two equal matches at
-- spots, the nearer first: on the player's continent by yards, then the
-- other continents by where they lie on the Azeroth map. HandyNotes' 226
-- Treasure Chests came in the order its plugins were read, Stormheim and
-- Suramar over everything near (2026-12-14).
local H = require("Harness")

-- Maps: a continent instance, a world origin and size in yards, a parent.
local MAPS = {
    [26] = { ci = 0, ox = 0, oy = 0, size = 1000, parent = 13 },       -- The Hinterlands
    [14] = { ci = 0, ox = 1000, oy = 0, size = 1000, parent = 13 },    -- Arathi Highlands
    [630] = { ci = 1220, ox = 0, oy = 0, size = 1000, parent = 619 },  -- Azsuna
    [634] = { ci = 1220, ox = 3000, oy = 0, size = 1000, parent = 619 }, -- Stormheim
    [1] = { ci = 1, ox = 0, oy = 0, size = 1000, parent = 12 },        -- Durotar
    [101] = { ci = 530, ox = 0, oy = 0, size = 1000, parent = 0 },     -- Outland
    [13] = { parent = 947 }, [619] = { parent = 947 }, [12] = { parent = 947 },
}
-- Continents on the Azeroth map: the Eastern Kingdoms, the Broken Isles, Kalimdor.
local ON_AZEROTH = { [13] = { 0.6, 0.8, 0.3, 0.6 }, [619] = { 0.4, 0.5, 0.4, 0.5 }, [12] = { 0.1, 0.3, 0.3, 0.7 } }

local function Vector(x, y)
    return { x = x, y = y, GetXY = function(v) return v.x, v.y end }
end

local function BarLess(providers, here)
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local function KindRank(d)", 1, true))
    local e = select(2, assert(src:find("local function FlatNameLess(ra, rb)", s, true)))
    e = select(2, assert(src:find("\nend\n", e, true)))
    local C_Map = {
        GetBestMapForUnit = function() return here.mapID end,
        GetPlayerMapPosition = function(m) return m == here.mapID and Vector(here.x, here.y) or nil end,
        GetWorldPosFromMapPos = function(m, v)
            local map = MAPS[m]
            if not (map and map.ci) then return nil end
            return map.ci, Vector(map.ox + v.x * map.size, map.oy + v.y * map.size)
        end,
        GetMapRectOnMap = function(m, top)
            local r = top == 947 and ON_AZEROTH[m]
            if r then return r[1], r[2], r[3], r[4] end
        end,
        GetMapInfo = function(m) return MAPS[m] and { mapID = m, parentMapID = MAPS[m].parent } or nil end,
    }
    local ns = { Extensions = { ProviderOf = function(d) return providers[d.category] end } }
    local env = setmetatable({ ns = ns, C_Map = C_Map, CreateVector2D = Vector, GetTime = function() return 1 end,
                               Utils = { Unsliced = function(fn, ...) return fn(...) end } },
        { __index = _G })
    return assert(load(src:sub(s, e) .. "\nreturn FlatNameLess", "=Query.lua", "t", env))()
end

local function Pin(zone, mapID, x, y, score)
    return { score = score or 500, data = { name = "Treasure Chest", zone = zone, category = "handynotes",
                                            mapID = mapID, x = x, y = y } }
end

local function Order(less, rows)
    table.sort(rows, less)
    local out = {}
    for i, r in ipairs(rows) do out[i] = r.data.zone or r.data.name end
    return table.concat(out, ", ")
end

local IN_THE_HINTERLANDS = { mapID = 26, x = 0.5, y = 0.5 }

local tests = {}

function tests.equalMatches_nearestFirst_onThePlayersContinent()
    local less = BarLess({ handynotes = {} }, IN_THE_HINTERLANDS)
    local rows = { Pin("Arathi far", 14, 0.9, 0.5), Pin("Hinterlands", 26, 0.6, 0.5), Pin("Arathi near", 14, 0.1, 0.5) }
    H.assertEq(Order(less, rows), "Hinterlands, Arathi near, Arathi far")
end

function tests.otherContinents_after_nearestOnTheAzerothMap()
    local less = BarLess({ handynotes = {} }, IN_THE_HINTERLANDS)
    local rows = { Pin("Durotar", 1, 0.5, 0.5), Pin("Stormheim", 634, 0.5, 0.5), Pin("Outland", 101, 0.5, 0.5),
                   Pin("Arathi", 14, 0.9, 0.9) }
    H.assertEq(Order(less, rows), "Arathi, Stormheim, Durotar, Outland",
        "the player's continent, the Broken Isles nearer than Kalimdor, then a world off the map")
end

function tests.relevanceComesFirst()
    local less = BarLess({ handynotes = {} }, IN_THE_HINTERLANDS)
    local rows = { Pin("Hinterlands", 26, 0.5, 0.5, 300), Pin("Azsuna", 630, 0.5, 0.5, 500) }
    H.assertEq(Order(less, rows), "Azsuna, Hinterlands", "a better match far off still leads")
end

function tests.theProvidersPlace_givesTheSpot()
    local spots = { a = { mapID = 14, x = 0.9, y = 0.5 }, b = { mapID = 26, x = 0.5, y = 0.6 } }
    local less = BarLess({ handynotes = { place = function(row) return spots[row.key] end } }, IN_THE_HINTERLANDS)
    local rows = {
        { score = 500, data = { name = "Treasure Chest", zone = "Arathi", category = "handynotes", key = "a" } },
        { score = 500, data = { name = "Treasure Chest", zone = "Hinterlands", category = "handynotes", key = "b" } },
    }
    H.assertEq(Order(less, rows), "Hinterlands, Arathi", "no x of its own: its place's")
end

function tests.rowsWithoutASpot_keepTheirOrder()
    local less = BarLess({ handynotes = {} }, IN_THE_HINTERLANDS)
    local rows = {
        { score = 500, data = { name = "Treasure Hunter", category = "Achievement" } },
        { score = 500, data = { name = "Treasure", category = "Item" } },
    }
    H.assertEq(Order(less, rows), "Treasure, Treasure Hunter", "the shorter name, as before")
end

local pass, fail, failures = H.runSuite("NearestTies", tests)
return { pass = pass, fail = fail, failures = failures }
