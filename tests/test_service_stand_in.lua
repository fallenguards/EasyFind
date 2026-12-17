-- Retail's service icons (Database/StaticLocations_Retail.lua: repair, inn,
-- stable master, bank, auction house) carry no name, so the bar listed
-- "Repair" rows; the catalog's creatures of the role stand in for them
-- (MapSearch/Npcs.lua STAND_IN): an icon with one within 50 yd is left
-- out, the creature's own row lists it by name, and "repair" lifts those
-- rows as it lifted the icons. Where none stands the icon stays.
local H = require("Harness")

local function Catalog(withData)
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.EasyFind._ns = ns
    ns.Caps = { retail = true }
    local function vec(x, y) return { x = x, y = y, GetXY = function(self) return self.x, self.y end } end
    env.CreateVector2D = vec
    env.C_Item = { GetItemSubClassInfo = function() return nil end }
    env.UnitFactionGroup = function() return "Alliance" end
    env.C_Map = {
        GetBestMapForUnit = function() return 84 end,
        GetPlayerMapPosition = function() return vec(0.5, 0.5) end,
        GetWorldPosFromMapPos = function(_, v) return 0, vec(v.x * 1000, v.y * 1000) end,
        GetMapInfo = function(m) return { name = "Map " .. m } end,
    }
    ns.MapSearch = { PlayerFaction = function() end }
    ns.MapSearchSearch = { PreparePOI = function(p) p.nameLower = string.lower(p.name) return p end }
    env.EasyFind.db = {}
    if withData then H.loadModule("Database/Npcs_Retail.lua", env, ns) end
    H.loadModule("MapSearch/Npcs.lua", env, ns)
    return ns.Npcs
end

-- Every static place of a kind on retail: { mapID, x, y }.
local function Spots(category)
    local f = assert(io.open(H.ADDON_ROOT .. "/Database/StaticLocations_Retail.lua", "rb"))
    local src = f:read("*a")
    f:close()
    local out = {}
    for mapID, block in src:gmatch("%[(%d+)%]%s*=%s*(%b{})") do
        for x, y in block:gmatch('category = "' .. category .. '", x = ([%d%.]+), y = ([%d%.]+)') do
            out[#out + 1] = { category = category, mapID = tonumber(mapID), x = tonumber(x), y = tonumber(y) }
        end
    end
    return out
end

local tests = {}

-- Each kind: its icons, and those no creature of the role stands at (kept).
local KINDS = {
    { "repairvendor", 423, 0 }, { "innkeeper", 197, 0 }, { "stablemaster", 171, 1 },
    { "bank", 26, 1 }, { "auctionhouse", 12, 0 },
}

function tests.eachKindsIcons_haveTheirCreatureStandingIn()
    local N = Catalog(true)
    for _, kind in ipairs(KINDS) do
        local spots = Spots(kind[1])
        H.assertEq(#spots, kind[2], kind[1] .. " icons on retail")
        local kept = 0
        for _, loc in ipairs(spots) do
            if not N.StandsIn(loc) then kept = kept + 1 end
        end
        H.assertEq(kept, kind[3], kind[1] .. " icons with no creature of the role within 50 yd")
    end
end

-- The map's own area icons ("Innkeeper", "Bank") name no map: the map
-- they were read on stands for it.
function tests.aMapsAreaIcon_isCheckedOnTheMapItWasReadOn()
    local N = Catalog(true)
    local spot = Spots("innkeeper")[1]
    local icon = { category = "innkeeper", name = "Innkeeper", x = spot.x, y = spot.y }
    H.assertTrue(N.StandsIn(icon, spot.mapID), "an area icon on an innkeeper's spot")
    H.assertFalse(N.StandsIn({ category = "innkeeper", x = spot.x, y = spot.y }), "no map known: kept")
end

function tests.otherKinds_andAClientWithNoCatalog_keepTheirIcons()
    local N = Catalog(true)
    local mailbox = Spots("mailbox")[1]
    H.assertFalse(N.StandsIn(mailbox), "a mailbox is no creature")
    local far = Spots("repairvendor")[1]
    H.assertFalse(N.StandsIn({ category = "repairvendor", mapID = 999999, x = far.x, y = far.y }),
        "a map the catalog has no plane or vendor on")
    local none = Catalog(false)
    H.assertFalse(none.StandsIn(Spots("repairvendor")[1]), "no catalog (Mists): the icon stays")
end

function tests.aServiceWord_listsTheCreaturesByName_standingInForTheKind()
    local N = Catalog(true)
    for _, ask in ipairs({ { "repair", "repairvendor" }, { "innkeeper", "innkeeper" }, { "stable", "stablemaster" },
                           { "banker", "bank" }, { "auctioneer", "auctionhouse" } }) do
        local spot = Spots(ask[2])[1]
        local rows = {}
        N.Append(rows, {}, ask[1], nil, spot.mapID)
        H.assertTrue(#rows > 0, ask[1] .. ": creatures found")
        for _, row in ipairs(rows) do
            H.assertTrue(row.standsFor and row.standsFor[ask[2]], tostring(row.name) .. " stands in for " .. ask[2])
            H.assertTrue(row.name ~= "" and row.name ~= "Repair", "named: " .. tostring(row.name))
        end
    end
end

-- The bar's place loops leave such icons out, its rows carry the field,
-- the category word's rows and a learned pick take the stand-ins.
function tests.wiredThroughTheSearch()
    local function Read(path)
        local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
        local src = f:read("*a"):gsub("\r\n", "\n")
        f:close()
        return src
    end
    local sources = Read("MapSearch/Search/Sources.lua")
    local _, skips = sources:gsub("and not %(standIn and standIn%[loc%.category%] and npcs%.StandsIn%(loc%)%)", "")
    H.assertEq(skips, 2, "the zone's places and the world's")
    H.assertTrue(sources:find("npcs.StandsIn(poi, scanned)", 1, true) ~= nil, "the map's area icons")
    local results = Read("MapSearch/Search/Results.lua")
    H.assertTrue(results:find("d.standsFor = r.standsFor", 1, true) ~= nil, "the bar's row keeps it")
    H.assertTrue(results:find("d.mapRank, d.mapNear = n, near", 1, true) ~= nil,
        "a category row keeps its nearest-first place on equal scores (an icon a continent away led)")
    local _, kinds = results:gsub("standsFor%[category%]", "")
    H.assertEq(kinds, 2, "both of the category rows' paths")
    H.assertTrue(Read("Search/Query.lua"):find("d.standsFor[learned.category]", 1, true) ~= nil,
        "a learned pick of the kind")
end

local pass, fail, failures = H.runSuite("ServiceStandIn", tests)
return { pass = pass, fail = fail, failures = failures }
