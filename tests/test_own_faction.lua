-- "Show own faction only" (EasyFind.db.mapOwnFaction, on unless false;
-- MapSearch/Main.lua PlaceFaction, OtherFaction, OwnFactionOnly): the bar
-- led a Horde character to an Alliance town's spot (2026-12-02). The
-- generated places carry the side they serve (dev/tools/forever_npcs.py
-- from the world databases' faction templates; Forever's own NPCs by name
-- from the retail database, else their town's side); a capital's places
-- are its side's. The switch leaves the other side's places and creatures
-- out of every map search; off, they rank last as before.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Cut(src, from, to)
    local s = assert(src:find(from, 1, true), from)
    local e = assert(src:find(to, s, true), to)
    return src:sub(s, e - 1)
end

local function Faction(side, db, caps)
    local env = setmetatable({
        ns = { Caps = caps or { forever = true } }, MapSearch = {},
        EasyFind = { db = db or {} },
        UnitFactionGroup = function() return side end,
    }, { __index = _G })
    local chunk = "local ns, MapSearch, EasyFind = ns, MapSearch, EasyFind\n"
        .. Cut(Read("MapSearch/Main.lua"), "-- The capitals each faction holds", "\nfunction MapSearch:Initialize")
        .. "\nreturn MapSearch"
    return assert(load(chunk, "=Main.lua faction", "t", env))()
end

local tests = {}

function tests.aPlacesOwnSide_elseItsCapitals()
    local M = Faction("Horde")
    H.assertEq(M.PlaceFaction({ faction = "Alliance", mapID = 1424 }), "Alliance", "the generated tag")
    H.assertEq(M.PlaceFaction({ mapID = 1453 }), "Alliance", "Stormwind's places")
    H.assertEq(M.PlaceFaction({ mapID = 1458 }), "Horde", "Undercity's")
    H.assertEq(M.PlaceFaction({ mapID = 1434 }), nil, "Booty Bay serves both")
    H.assertEq(Faction("Horde", nil, {}).PlaceFaction({ mapID = 85 }), "Horde", "retail's Orgrimmar")
end

function tests.theOtherSidesPlace_isOnlyAnotherSidesTag()
    local horde = Faction("Horde")
    H.assertTrue(horde.OtherFaction({ faction = "Alliance" }))
    H.assertTrue(not horde.OtherFaction({ faction = "Horde" }))
    H.assertTrue(not horde.OtherFaction({ mapID = 1416 }), "the Dalaran banks serve both")
    H.assertTrue(horde.OtherFaction({ mapID = 1455 }), "Ironforge")
    H.assertTrue(not Faction("Neutral").OtherFaction({ faction = "Alliance" }), "no side chosen yet: no other side")
end

function tests.theSwitch_isOnUnlessTurnedOff()
    H.assertTrue(Faction("Horde", {}).OwnFactionOnly(), "a fresh install")
    H.assertTrue(Faction("Horde", { mapOwnFaction = true }).OwnFactionOnly())
    H.assertTrue(not Faction("Horde", { mapOwnFaction = false }).OwnFactionOnly())
    H.assertTrue(Read("Core/Main.lua"):find("mapOwnFaction = true,", 1, true) ~= nil, "the saved default")
end

-- Every other zone's places for the bar (MapSearch/Search/Sources.lua).
local function World(side, db, list)
    local M = Faction(side, db)
    M.GetWorldStaticLocations = function() return list end
    local env = setmetatable({ MapSearch = M, EasyFind = { db = db }, ns = {},
        GetNameLower = function(r) return r.name:lower() end }, { __index = _G })
    local src = Read("MapSearch/Search/Sources.lua")
    local chunk = "local MapSearch, EasyFind, GetNameLower = MapSearch, EasyFind, GetNameLower\n"
        .. Cut(src, "local function AppendSearchCandidate", "local function AppendLocalSearchSources")
        .. Cut(src, "-- Every other zone's places for the bar", "local function MarkGlobalInstanceSeen")
        .. "return AppendWorldStaticLocations"
    local append = assert(load(chunk, "=Sources.lua world places", "t", env))()
    local out = {}
    append(M, out, {}, 1416)
    local names = {}
    for i = 1, #out do names[i] = out[i].name end
    return table.concat(names, ", ")
end

local PLACES = {
    { name = "Bank", mapID = 1424, faction = "Alliance" },   -- Southshore
    { name = "Bank", mapID = 1458 },                         -- Undercity
    { name = "Inn", mapID = 1424, faction = "Horde" },       -- Tarren Mill
    { name = "Mailbox", mapID = 1434 },                      -- Booty Bay
}

function tests.onTheBar_theOtherSidesPlacesStayOut()
    H.assertEq(World("Horde", {}, PLACES), "Bank, Inn, Mailbox", "Southshore's bank out, Undercity's in")
    H.assertEq(World("Alliance", {}, PLACES), "Bank, Mailbox", "Undercity's bank and Tarren Mill's inn out")
    H.assertEq(World("Horde", { mapOwnFaction = false }, PLACES), "Bank, Bank, Inn, Mailbox", "off: every place")
end

function tests.theZonesOwnPlaces_passTheSameGate()
    local src = Read("MapSearch/Search/Sources.lua")
    local here = Cut(src, "local function AppendLocalSearchSources", "-- Every other zone's places for the bar")
    H.assertTrue(here:find("if not (ownOnly and MapSearch.OtherFaction(loc))", 1, true) ~= nil,
        "the viewed zone's places (the bar's and the map tab's)")
end

function tests.everyCopyOfAPlace_carriesItsSide()
    local _, copies = Read("MapSearch/Search/Scanners.lua"):gsub("faction = loc%.faction", "")
    H.assertEq(copies, 2, "GetStaticLocations and GetWorldStaticLocations")
    H.assertTrue(Read("MapSearch/Search/Sources.lua"):find("faction = loc.faction,", 1, true) ~= nil, "the global places")
    H.assertTrue(Read("MapSearch/Search/Results.lua"):find("local Hostile = MapSearch.OtherFaction", 1, true) ~= nil,
        "off, the ranking reads the same owner")
end

-- The generated places: the side each serves, from the world databases.
local function Places(file, cap)
    local env = setmetatable({ ns = { Caps = { [cap] = true }, POIName = function(n) return n end, STATIC_LOCATIONS = {} },
        EasyFind = {} }, { __index = _G })
    assert(load(Read("Database/" .. file), "=" .. file, "t", env))("EasyFind", env.ns)
    return env.ns.STATIC_LOCATIONS
end

local function SideAt(places, mapID, category, x, y)
    for _, p in ipairs(places[mapID] or {}) do
        if p.category == category and math.abs(p.x - x) < 0.002 and math.abs(p.y - y) < 0.002 then
            return p.faction or "both"
        end
    end
    return "none"
end

function tests.forever_townsServeTheirSide()
    local places = Places("StaticLocations_Forever.lua", "forever")
    H.assertEq(SideAt(places, 1416, "bank", 0.2289, 0.6443), "both", "Dalaran's Kirin Tor bank")
    H.assertEq(SideAt(places, 1416, "innkeeper", 0.1214, 0.6638), "Alliance", "the Silver Enclave's inn")
    H.assertEq(SideAt(places, 1411, "innkeeper", 0.5151, 0.4164), "Horde", "Razor Hill's inn")
    local sides = {}
    for _, list in pairs(places) do
        for _, p in ipairs(list) do sides[p.faction or "both"] = (sides[p.faction or "both"] or 0) + 1 end
    end
    H.assertTrue((sides.Alliance or 0) > 100 and (sides.Horde or 0) > 100, "each side's towns tagged")
    H.assertTrue((sides.both or 0) > 50, "neutral towns and Forever's own zones serve both")
end

function tests.era_andTBC_tooFromTheSameTool()
    for _, f in ipairs({ { "StaticLocations_Era.lua", "era" }, { "StaticLocations_TBC.lua", "tbc" } }) do
        local n = 0
        for _, list in pairs(Places(f[1], f[2])) do
            for _, p in ipairs(list) do if p.faction then n = n + 1 end end
        end
        H.assertTrue(n > 200, f[1] .. ": " .. n .. " places tagged")
    end
end

-- Retail's and Mists' from a retail world database (retail_npcs.py).
function tests.retail_andMists_fromTheirTool()
    for _, f in ipairs({ { "StaticLocations_Retail.lua", "retail" }, { "StaticLocations_Mists.lua", "mists" } }) do
        local places = Places(f[1], f[2])
        H.assertEq(SideAt(places, 210, "innkeeper", 0.3508, 0.2719), "Horde", f[1] .. ": Hardwrench Hideaway's inn")
        H.assertEq(SideAt(places, 210, "innkeeper", 0.4088, 0.7377), "both", f[1] .. ": Booty Bay's inn")
        local sides = {}
        for _, list in pairs(places) do
            for _, p in ipairs(list) do sides[p.faction or "both"] = (sides[p.faction or "both"] or 0) + 1 end
        end
        H.assertTrue((sides.Alliance or 0) > 300 and (sides.Horde or 0) > 300, f[1] .. ": each side's towns tagged")
    end
end

-- Creature rows (MapSearch/Npcs.lua): a search for who serves or sells
-- leaves out NPCs hostile to the player (they serve no one of the player's
-- side); a name typed out finds its NPC whoever it serves. The switch
-- hid the other side's NPCs searched by name too ("Bolvar" on a Horde
-- character found nothing, 2026-12-04: "you really need to fix it").
function tests.creatures_aNameAlwaysFindsItsNPC_aServiceSkipsHostileOnes()
    local src = Read("MapSearch/Npcs.lua")
    local keep = Cut(src, "local function Keep(", "\nend\n")
    H.assertTrue(keep:find("if s > 0 and (service or byItem) and mfloor(sbyte(N.rec, 3 * N.n + i) / (horde and 32 or 8)) % 4 == 2 then", 1, true) ~= nil,
        "a service or a seller asked: none hostile to the player")
    H.assertTrue(src:find("OwnFactionOnly", 1, true) == nil, "the switch hides no NPC")
    H.assertTrue(src:find("OtherSides", 1, true) == nil, "nothing hides the other side's NPC searched by name")
end

function tests.oneSwitch_inEveryMapMenu()
    local config = Read("Search/Filters/Config.lua")
    H.assertTrue(config:find('key = "mapOwnFaction", label = L["FILTER_OWN_FACTION"], root = true, switch = true', 1, true) ~= nil,
        "the bar's Map flyout, after This zone only")
    local dropdown = Read("Search/Filters/Dropdown.lua")
    H.assertTrue(dropdown:find("return def.root and db or def.dbTable and db[def.dbTable] or db.uiSearchFilters", 1, true) ~= nil,
        "a root row is EasyFind.db's own key")
    H.assertTrue(dropdown:find("if MapSearch and MapSearch.ResetSearchPoisCache then MapSearch.ResetSearchPoisCache() end", 1, true) ~= nil,
        "a flipped switch searches afresh, not from the query's kept rows")
    local tab = Read("MapSearch/MapTab.lua")
    local _, uses = tab:gsub("OwnFactionDef%(", "")
    H.assertEq(uses, 3, "defined, the map tab's menu and the GPS search gear")
    H.assertTrue(tab:find('rows[#rows + 1] = { text = L["FILTER_OWN_FACTION"]', 1, true) ~= nil, "the GPS window's Show rows")
    H.assertTrue(Read("Apps/Options/OptionsPanel.lua"):find('"mapOwnFaction"', 1, true) ~= nil, "the map settings reset")
end

local pass, fail, failures = H.runSuite("OwnFaction", tests)
return { pass = pass, fail = fail, failures = failures }
