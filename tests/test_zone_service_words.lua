-- A zone beside a service word on the shipped Forever catalog (MapSearch/
-- Npcs.lua Places and ServiceWords): "thousand needles fp" found nothing,
-- fp being under three letters, and "feralas trainer" nothing either, a
-- title (Guardian of Feralas) holding the zone's word (2026-12-02).
local H = require("Harness")

local ZONES = {
    { mapID = 1441, nameLower = "thousand needles" },
    { mapID = 1444, nameLower = "feralas" },
    { mapID = 1413, nameLower = "the barrens" },
}

-- The game's own zone lookup (MapSearch/Zones/Catalog.lua ZonesNamed) over
-- ZONES: a word names a zone only by its name's start ("needles" alone
-- names nothing), so a stand-in that matched any whole word hid the miss.
local function RealZonesNamed()
    local f = assert(io.open(H.ADDON_ROOT .. "/MapSearch/Zones/Catalog.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local function AddWorldZonePrefix", 1, true))
    local e = assert(src:find("-- Sliced: the world walk", s, true))
    local zones = {}
    for i, z in ipairs(ZONES) do zones[i] = { mapID = z.mapID, name = z.nameLower, nameLower = z.nameLower } end
    local env = setmetatable({
        MapSearch = {}, cachedWorldZones = zones, ZONE_ABBREVIATIONS = {},
        worldZonePrefixSeen = {}, worldZonePrefixIndex = {}, worldZoneByName = {},
        ssub = string.sub, slower = string.lower, sfind = string.find, smatch = string.match,
        wipe = function(t) for k in pairs(t) do t[k] = nil end return t end,
    }, { __index = _G })
    local chunk = "local worldZonePrefixReady\n" .. src:sub(s, e - 1) .. "\nreturn MapSearch"
    return assert(load(chunk, "=Catalog.lua ZonesNamed", "t", env))().ZonesNamed
end

local function Catalog()
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.EasyFind._ns = ns
    ns.Caps = { forever = true, instanceTable = true }
    local function vec(x, y) return { x = x, y = y, GetXY = function(self) return self.x, self.y end } end
    env.CreateVector2D = vec
    env.UnitFactionGroup = function() return "Horde" end
    env.C_Item = { GetItemSubClassInfo = function() return nil end }
    env.C_Map = {
        GetBestMapForUnit = function() return 1413 end,
        GetPlayerMapPosition = function() return vec(0.5, 0.5) end,
        GetWorldPosFromMapPos = function(_, v) return 1, vec(v.x * 1000, v.y * 1000) end,
        GetMapInfo = function(m) return { name = "Map " .. m } end,
        GetMapChildrenInfo = function() return {} end,
    }
    ns.MapSearch = { ZonesNamed = RealZonesNamed(), PlayerFaction = function() end }
    ns.MapSearchSearch = { PreparePOI = function(p) p.nameLower = string.lower(p.name) return p end }
    ns.FOREVER_INSTANCES = {}
    env.EasyFind.db = {}
    H.loadModule("Database/Npcs_Forever.lua", env, ns)
    H.loadModule("MapSearch/Npcs.lua", env, ns)
    ns.Npcs.Load()
    return function(query)
        local rows = {}
        ns.MapSearch.AppendNpcRows(rows, {}, query, nil, 1413)
        return rows
    end
end

local function Holds(rows, name, mapID)
    for _, row in ipairs(rows) do
        if row.name == name and row.mapID == mapID then return true end
    end
    return false
end

local function AllOn(rows, mapID)
    for _, row in ipairs(rows) do
        if row.mapID ~= mapID then return false end
    end
    return #rows > 0
end

local tests = {}

function tests.theGamesLookup_namesAZoneByItsStartOnly()
    local ZonesNamed = RealZonesNamed()
    local m = {}
    H.assertEq(ZonesNamed(m, "thousand")[1].mapID, 1441)
    H.assertNil(ZonesNamed(m, "needles"), "the second word alone names nothing")
end

function tests.aZoneAndFp_findsItsFlightMaster()
    local find = Catalog()
    for _, word in ipairs({ "fp", "fm", "taxi", "flight" }) do
        local rows = find("thousand needles " .. word)
        H.assertTrue(Holds(rows, "Nyse", 1441), word .. ": Nyse among " .. #rows)
        H.assertTrue(AllOn(rows, 1441), word .. ": in Thousand Needles only")
    end
end

-- The bar scores the creature rows again (Results.lua SearchPOIs): with a
-- place typed, the rest of the query ("fp") against name and keywords, less
-- one, must reach 50, and the row's letters must hold the query's.
function tests.theBarsScoring_keepsTheFlightMaster()
    local find = Catalog()
    local nyse
    for _, row in ipairs(find("thousand needles fp")) do
        if row.name == "Nyse" then nyse = row end
    end
    H.assertNotNil(nyse, "the creature step finds her")
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.Database.uiSearchData = {}
    ns.Database.IsLootStatSearchWord = function() return false end
    ns.Database.IsLootSlotSearchWord = function() return false end
    H.loadModule("Shared/SearchText.lua", env, ns)
    local Database = H.loadModule("Database/Search.lua", env, ns)
    local kwLower = {}
    for i, k in ipairs(nyse.keywords or {}) do kwLower[i] = k:lower() end
    local function Score(q)
        return math.max(Database:ScoreName(nyse.name:lower(), q, #q), Database:ScoreKeywords(kwLower, q, #q))
    end
    local score = math.max(Score("thousand needles fp"), Score("fp") - 1)
    H.assertTrue(score >= 50, "scored " .. score .. " on " .. table.concat(kwLower, ", "))
end

-- A zone's whole name and nothing else (5.9.0, 2026-12-02: "Npcs.lua:465:
-- bad argument #2 to 'sfind'"): every word was the place, none left to name
-- a creature. The whole query naming the zone is no place asked for.
function tests.aZonesNameAlone_isASearchLikeAnyOther()
    local find = Catalog()
    for _, z in ipairs(ZONES) do
        local name = z.nameLower
        for n = 3, #name do
            local query = name:sub(1, n)
            local ok, err = pcall(find, query)
            H.assertTrue(ok, query .. ": " .. tostring(err))
        end
    end
    H.assertTrue(Holds(find("thousand needles fp"), "Nyse", 1441), "a service beside it still asks there")
end

function tests.aShortServiceWord_onlyWhole()
    local find = Catalog()
    H.assertFalse(Holds(find("thousand needles f"), "Nyse", 1441), "f asks for no flight master")
end

function tests.aZoneATitleHolds_isStillThePlace()
    local find = Catalog()
    local rows = find("feralas trainer")
    H.assertTrue(#rows >= 3 and AllOn(rows, 1444), "Camp Mojache's trainers, " .. #rows .. " rows")
    H.assertTrue(Holds(find("feralas fp"), "Shyn", 1444), "its wind rider master")
end

function tests.theTitleStillNamesItsCreature()
    local find = Catalog()
    H.assertTrue(Holds(find("guardian of feralas"), "Blightbark", 1444))
    H.assertTrue(Holds(find("feralas guardian"), "Blightbark", 1444))
end

local pass, fail, failures = H.runSuite("ZoneServiceWords", tests)
return { pass = pass, fail = fail, failures = failures }
