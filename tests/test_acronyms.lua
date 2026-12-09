-- Short names players type find their place in every language: "rol" for
-- Ruins of Lordaeron, "bwl" on a German client (Pechschwingenhort), and a
-- city's shorthand ("sw", "tb") scores as an abbreviation typed whole. At
-- 200 it lost Stormwind and Thunder Bluff to quests placed there (the
-- Forever search eval pool, 2026-12-09: "sw", "tb" not in the top 50).
local H = require("Harness")

local function Words(german)
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.GetRealZoneText = function(id)
        if german then return ({ [469] = "Pechschwingenhort", [2999] = "Ruinen von Lordaeron" })[id] or "" end
        return ({ [469] = "Blackwing Lair", [2999] = "Ruins of Lordaeron" })[id] or ""
    end
    ns.FOREVER_INSTANCES = { { id = 469, n = "Blackwing Lair" }, { id = 2999, n = "Ruins of Lordaeron" } }
    H.loadModule("Shared/SearchText.lua", env, ns)
    H.loadModule("Database/InstanceWords.lua", env, ns)
    return ns.Database
end

local function Has(list, word)
    for _, w in ipairs(list or {}) do if w == word then return true end end
    return false
end

local tests = {}

function tests.ruinsOfLordaeron_answersToRol()
    local Database = Words(false)
    H.assertTrue(Has(Database.InstanceAbbrs("ruins of lordaeron"), "rol"))
    H.assertTrue(Has(Database.InstanceAbbrs("blackwing lair"), "bwl"))
end

function tests.anotherLanguagesName_answersToTheEnglishShortName()
    local Database = Words(true)
    H.assertTrue(Has(Database.InstanceAbbrs("pechschwingenhort"), "bwl"))
    H.assertTrue(Has(Database.InstanceAbbrs("ruinen von lordaeron"), "rol"))
end

function tests.aCitysShorthand_byMapId_asAnAbbreviation()
    local f = assert(io.open(H.ADDON_ROOT .. "/Shared/MapUtils.lua", "rb"))
    local utils = f:read("*a")
    f:close()
    H.assertTrue(utils:find('["stormwind city"] = { 84, 1453 }', 1, true) ~= nil, "Stormwind on retail and Forever")
    f = assert(io.open(H.ADDON_ROOT .. "/MapSearch/Zones/Catalog.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    H.assertTrue(src:find("(nameLower == abbrevTarget or MapSearch.IsCityOf(abbrevTarget, zone.mapID)) then\n"
        .. "            score = mmax(score, 600)", 1, true) ~= nil)
    local s = assert(src:find("function MapSearch.IsCityOf(target, mapID)", 1, true))
    local e = select(2, assert(src:find("\nend\n", s, true)))
    local env = setmetatable({ MapSearch = {}, CITY_MAP_IDS = { ["stormwind city"] = { 84, 1453 } } },
        { __index = _G })
    assert(load(src:sub(s, e), "=Catalog.lua", "t", env))()
    H.assertTrue(env.MapSearch.IsCityOf("stormwind city", 1453))
    H.assertTrue(env.MapSearch.IsCityOf("stormwind city", 84))
    H.assertFalse(env.MapSearch.IsCityOf("stormwind city", 1454))
end

local pass, fail, failures = H.runSuite("Acronyms", tests)
return { pass = pass, fail = fail, failures = failures }
