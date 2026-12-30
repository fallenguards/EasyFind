-- A battleground's battlemaster is found by the battleground's name or its
-- letters (av, ab, wsg), though that name is a place too: one title holding
-- every word means its creatures, wherever they stand. Forever's catalog.
local H = require("Harness")

local ORGRIMMAR = 1454

local function Catalog()
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.EasyFind._ns = ns
    ns.Caps = { forever = true, instanceTable = true }
    local function vec(x, y) return { x = x, y = y, GetXY = function(self) return self.x, self.y end } end
    env.CreateVector2D = vec
    env.C_Item = { GetItemSubClassInfo = function() return nil end }
    env.UnitFactionGroup = function() return "Horde" end
    env.C_Map = {
        GetBestMapForUnit = function() return ORGRIMMAR end,
        GetPlayerMapPosition = function() return vec(0.79, 0.31) end,
        GetWorldPosFromMapPos = function(_, v) return 1, vec(v.x * 1000, v.y * 1000) end,
        GetMapInfo = function(m) return { name = "Map " .. m } end,
        GetMapChildrenInfo = function() return {} end,
    }
    -- The battlegrounds are zones of the world too, as the game lists them.
    local ZONES = { { nameLower = "alterac valley", mapID = 1459 }, { nameLower = "arathi basin", mapID = 1461 },
                    { nameLower = "warsong gulch", mapID = 1460 }, { nameLower = "alterac mountains", mapID = 1416 } }
    ns.MapSearch = { PlayerFaction = function() end }
    function ns.MapSearch:ZonesNamed(word)
        local out = {}
        for _, zone in ipairs(ZONES) do
            if (" " .. zone.nameLower):find(" " .. word, 1, true) then out[#out + 1] = zone end
        end
        return out
    end
    ns.MapSearchSearch = { PreparePOI = function(p) p.nameLower = string.lower(p.name) return p end }
    ns.FOREVER_INSTANCES = {}
    env.EasyFind.db = {}
    H.loadModule("Shared/MapUtils.lua", env, ns)
    H.loadModule("Database/Npcs_Forever.lua", env, ns)
    H.loadModule("MapSearch/Npcs.lua", env, ns)
    ns.Npcs.Load()
    return ns.MapSearch.AppendNpcRows, ns
end

local function Found(append, query)
    local rows, names = {}, {}
    append(rows, {}, query)
    for _, row in ipairs(rows) do names[row.name] = row end
    return names, #rows
end

local tests = {}

function tests.theBattlegroundsName_findsItsBattlemasters_notCreaturesInIt()
    local append = Catalog()
    local names, n = Found(append, "alterac valley battlemaster")
    H.assertEq(n, 7, "the seven Alterac Valley Battlemasters")
    H.assertNotNil(names["Kartra Bloodsnarl"], "Orgrimmar's")
    H.assertEq(names["Kartra Bloodsnarl"].mapID, ORGRIMMAR)
    names = Found(append, "alterac valley battlemast")
    H.assertNotNil(names["Kartra Bloodsnarl"], "while the last word is still being typed")
end

function tests.theBattlegroundsLetters_findThem()
    local append = Catalog()
    H.assertNotNil(Found(append, "av battlemaster")["Kartra Bloodsnarl"], "av")
    H.assertNotNil(Found(append, "ab battlemaster")["Deze Snowbane"], "ab")
    H.assertNotNil(Found(append, "wsg battle")["Brakgul Deathbringer"], "wsg, the last word half typed")
    H.assertNotNil(Found(append, "wsg bm")["Brakgul Deathbringer"], "bm for battlemaster")
    local every, all = Found(append, "bm")
    H.assertTrue(all >= 28 and every["Kartra Bloodsnarl"] ~= nil, "bm alone: every battlemaster, " .. all)
    local _, n = Found(append, "ab battlemaster")
    H.assertEq(n, 7, "Arathi Basin's seven and no other battleground's")
end

function tests.aPlaceBesideAKind_stillNarrowsToThePlace()
    local append = Catalog()
    local names = Found(append, "battlemaster")
    H.assertNotNil(names["Kartra Bloodsnarl"], "every battlemaster by the kind alone")
    H.assertNotNil(names["Deze Snowbane"])
    -- No title holds "alterac mountains": the place is still a place.
    local there, n = Found(append, "alterac mountains battlemaster")
    H.assertTrue(n > 0 and n < 28, "the battlemasters standing in the Alterac Mountains alone: " .. n)
    for name, row in pairs(there) do H.assertEq(row.mapID, 1416, name) end
    H.assertNil(there["Kartra Bloodsnarl"], "not Orgrimmar's")
end

-- The bar scores every row against what was typed: the letters are spelled
-- out there too, or the rows the creature search found are dropped again.
function tests.theLetters_areSpelledOutForTheScorerAndTheKindCheck()
    local _, ns = Catalog()
    local Spread = ns.MapUtils.SpreadBattlegrounds
    H.assertEq(Spread("av battlemaster"), "alterac valley battlemaster")
    H.assertEq(Spread("wsg battle"), "warsong gulch battle")
    H.assertEq(Spread("ab"), "arathi basin")
    H.assertEq(Spread("bm"), "bm", "the Black Morass is bm too: a battlemaster's row carries the word instead")
    H.assertTrue(ns.Npcs.KindQuery("wsg bm"), "a kind of creature asked for")
    H.assertEq(Spread("above the cave"), "above the cave", "a word that only starts with the letters")
    H.assertEq(Spread("flight master"), "flight master", "nothing to spell out")
    H.assertTrue(ns.Npcs.KindQuery("av battlemaster"), "a kind of creature asked for, nearest first")
    local f = assert(io.open(H.ADDON_ROOT .. "/MapSearch/Search/Results.lua", "rb"))
    local src = f:read("*a")
    f:close()
    local from = assert(src:find("function MapSearch:SearchPOIs(pois, query, fresh, cacheKey)", 1, true))
    H.assertTrue(src:sub(from, from + 300):find("SpreadBattlegrounds(slower(query))", 1, true) ~= nil,
        "the scorer reads the spelled-out words")
end

-- The scorer's own numbers on the row it must keep: 50 or more with the
-- letters spelled out, under it as typed.
function tests.theBarsScoring_keepsTheBattlemasterOnceTheLettersAreSpelledOut()
    local append, npcNs = Catalog()
    local kartra = Found(append, "av battlemaster")["Kartra Bloodsnarl"]
    H.assertNotNil(kartra, "the creature step finds her")
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.Database.uiSearchData = {}
    ns.Database.IsLootStatSearchWord = function() return false end
    ns.Database.IsLootSlotSearchWord = function() return false end
    H.loadModule("Shared/SearchText.lua", env, ns)
    local Database = H.loadModule("Database/Search.lua", env, ns)
    local kwLower = {}
    for i, k in ipairs(kartra.keywords or {}) do kwLower[i] = k:lower() end
    local function Score(q)
        return math.max(Database:ScoreName(kartra.name:lower(), q, #q), Database:ScoreKeywords(kwLower, q, #q))
    end
    local typed, spelled = Score("av battlemaster"), Score(npcNs.MapUtils.SpreadBattlegrounds("av battlemaster"))
    H.assertTrue(typed < 50, "as typed the row is dropped: " .. typed)
    H.assertTrue(spelled >= 50, "spelled out it stays: " .. spelled .. " on " .. table.concat(kwLower, ", "))
end

local pass, fail, failures = H.runSuite("BattlemasterTitles", tests)
return { pass = pass, fail = fail, failures = failures }
