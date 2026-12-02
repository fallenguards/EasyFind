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
    ns.MapSearch = {
        ZonesNamed = function(_, word)
            local out = {}
            for _, z in ipairs(ZONES) do
                local whole = (" " .. z.nameLower .. " "):find(" " .. word .. " ", 1, true)
                if whole or (#word >= 4 and z.nameLower:find(word, 1, true) == 1) then out[#out + 1] = z end
            end
            return #out > 0 and out or nil
        end,
    }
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

function tests.aZoneAndFp_findsItsFlightMaster()
    local find = Catalog()
    for _, word in ipairs({ "fp", "fm", "taxi", "flight" }) do
        local rows = find("thousand needles " .. word)
        H.assertTrue(Holds(rows, "Nyse", 1441), word .. ": Nyse among " .. #rows)
        H.assertTrue(AllOn(rows, 1441), word .. ": in Thousand Needles only")
    end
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
