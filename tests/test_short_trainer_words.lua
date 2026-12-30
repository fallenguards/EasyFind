-- Trainers by the short words players type (bs, lw, fa, war, pally trainer)
-- and wm for a Weapon Master, on each client's own catalog.
local H = require("Harness")

local function Vec(x, y) return { x = x, y = y, GetXY = function(self) return self.x, self.y end } end

local catalogs = {}
local function Catalog(flavor, faction)
    local key = flavor .. faction
    if catalogs[key] then return catalogs[key].append, catalogs[key].ns end
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.EasyFind._ns = ns
    ns.Caps = { [flavor:lower()] = true, instanceTable = true }
    env.CreateVector2D = Vec
    env.C_Item = { GetItemSubClassInfo = function() return nil end }
    env.UnitFactionGroup = function() return faction end
    env.C_Map = {
        GetBestMapForUnit = function() return 1454 end,
        GetPlayerMapPosition = function() return Vec(0.5, 0.5) end,
        GetWorldPosFromMapPos = function(_, v) return 1, Vec(v.x * 1000, v.y * 1000) end,
        GetMapInfo = function(m) return { name = "Map " .. m } end,
        GetMapChildrenInfo = function() return {} end,
    }
    ns.MapSearch = { PlayerFaction = function() end, ZonesNamed = function() return {} end }
    ns.MapSearchSearch = { PreparePOI = function(p) p.nameLower = p.name:lower() return p end }
    ns.FOREVER_INSTANCES = {}
    env.EasyFind.db = {}
    H.loadModule("Shared/MapUtils.lua", env, ns)
    H.loadModule("Database/Npcs_" .. flavor .. ".lua", env, ns)
    H.loadModule("MapSearch/Npcs.lua", env, ns)
    ns.Npcs.Load()
    catalogs[key] = { append = ns.MapSearch.AppendNpcRows, ns = ns }
    return catalogs[key].append, ns
end

local function Rows(append, query)
    local rows = {}
    append(rows, {}, query)
    return rows
end

local function Scorer()
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.Database.uiSearchData = {}
    ns.Database.IsLootStatSearchWord = function() return false end
    ns.Database.IsLootSlotSearchWord = function() return false end
    H.loadModule("Shared/SearchText.lua", env, ns)
    local Database = H.loadModule("Database/Search.lua", env, ns)
    return function(row, query)
        local low = {}
        for i, k in ipairs(row.keywords or {}) do low[i] = k:lower() end
        return math.max(Database:ScoreName(row.name:lower(), query, #query), Database:ScoreKeywords(low, query, #query))
    end
end

-- The rows the bar's scorer keeps (50) are those titled so, and all of them.
local function Check(flavor, faction, query, title)
    local score, kept = Scorer(), 0
    local where = flavor .. " " .. faction .. ": " .. query
    local append, ns = Catalog(flavor, faction)
    -- As the map search hands it to the scorer.
    local typed = ns.MapUtils.SpreadBattlegrounds(query)
    for _, row in ipairs(Rows(append, query)) do
        local own = (row.npcTitle or ""):lower()
        local titled, got = own:find(title, 1, true) ~= nil, score(row, typed)
        H.assertEq(got >= 50, titled, where .. ": " .. row.name .. " <" .. own .. "> scores " .. got)
        if titled then kept = kept + 1 end
    end
    H.assertTrue(kept > 0, where .. " finds nothing")
end

local tests = {}

function tests.professionTrainers_byTheirShortWords()
    for _, flavor in ipairs({ "Forever", "Era", "TBC", "Retail" }) do
        Check(flavor, "Horde", "bs trainer", "blacksmith")
        Check(flavor, "Horde", "lw trainer", "leatherwork")
    end
    for _, flavor in ipairs({ "Forever", "Era", "TBC" }) do Check(flavor, "Horde", "fa trainer", "first aid") end
end

function tests.classTrainers_byTheirShortWords()
    for _, flavor in ipairs({ "Forever", "Era", "TBC" }) do
        Check(flavor, "Horde", "war trainer", "warrior")
        Check(flavor, "Alliance", "pally trainer", "paladin")
        Check(flavor, "Horde", "wm", "weapon master")
    end
end

function tests.wmAndBm_theRowCarriesTheWord()
    Check("TBC", "Horde", "bm", "battlemaster")
    Check("TBC", "Horde", "wsg bm", "warsong gulch battlemaster")
end

-- The two letters alone, though a search takes three: every row a flight master.
function tests.flightMasters_byTwoLetters()
    for _, flavor in ipairs({ "Forever", "Era", "TBC", "Retail" }) do
        local append, ns = Catalog(flavor, "Horde")
        local score = Scorer()
        for _, query in ipairs({ "fp", "fm" }) do
            local rows = Rows(append, query)
            H.assertTrue(#rows >= 20, flavor .. ": " .. query .. " finds " .. #rows)
            for _, row in ipairs(rows) do
                H.assertTrue(score(row, query) >= 50, flavor .. ": " .. query .. ": " .. row.name)
            end
            H.assertTrue(ns.Npcs.KindQuery(query), flavor .. ": " .. query .. " asks for a kind")
        end
        H.assertEq(#Rows(append, "fx"), 0, "any other two letters stay too short")
        H.assertFalse(ns.Npcs.KindQuery("fx"))
    end
end

-- Every First Aid place carries "fa" beside its own words, on each client.
function tests.firstAidPlaces_carryFa()
    for _, name in ipairs({ "StaticLocations", "StaticLocations_Era", "StaticLocations_Forever", "StaticLocations_TBC" }) do
        local f = assert(io.open(H.ADDON_ROOT .. "/Database/" .. name .. ".lua", "rb"))
        local places = 0
        for line in f:lines() do
            if line:find('category = "prof_firstaid"', 1, true) then
                places = places + 1
                H.assertTrue(line:find('"fa"', 1, true) ~= nil, name .. ": " .. line)
            end
        end
        f:close()
        H.assertTrue(places > 0, name)
    end
end

-- "war" and "fa" start other words: spelled out only beside "trainer".
function tests.warAndFa_alone_stayTheStartOfAName()
    local append, ns = Catalog("Forever", "Horde")
    local other = false
    for _, row in ipairs(Rows(append, "war")) do
        if not (row.npcTitle or ""):lower():find("warrior", 1, true) then other = true break end
    end
    H.assertTrue(other, "war alone still finds names starting with it")
    H.assertEq(#Rows(append, "fa"), 0, "two letters alone ask for nothing")
    H.assertTrue(ns.Npcs.KindQuery("war trainer"))
    H.assertTrue(ns.Npcs.KindQuery("bs trainer"))
end

local pass, fail, failures = H.runSuite("ShortTrainerWords", tests)
return { pass = pass, fail = fail, failures = failures }
