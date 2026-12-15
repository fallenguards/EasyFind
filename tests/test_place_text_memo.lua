-- The map step scores each place name and keyword list once a search
-- (MapSearch/Search/Results.lua ScorePOIForQuery): the world's places repeat
-- both (Retail's 2,066 hold 15 names and 26 keyword lists). Every query finds
-- the places the plain scorers find, at the same scores, steered and placed
-- cuts included; a list replaced under a place is scored as the new list.
local H = require("Harness")

local KINDS = {
    { "Innkeeper", { "inn", "innkeeper", "hearth", "rest", "tavern" } },
    { "Mage Trainer", { "trainer", "class", "mage" } },
    { "Flight Master", { "flight", "flight master", "fly", "taxi", "gryphon" } },
    { "Auction House", { "ah", "auction", "auctioneer" } },
    { "Mailbox", { "mail", "mailbox" } },
    { "Zul'Farrak Portal", { "zul'farrak", "zf", "portal" } },
}

local function World()
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.Database.uiSearchData = {}
    ns.Database.IsLootStatSearchWord = function() return false end
    ns.Database.IsLootSlotSearchWord = function() return false end
    H.loadModule("Shared/SearchText.lua", env, ns)
    local Database = H.loadModule("Database/Search.lua", env, ns)
    local places = {}
    for i = 1, 600 do
        local kind = KINDS[i % #KINDS + 1]
        local kws = {}
        for k = 1, #kind[2] do kws[k] = kind[2][k] end
        places[i] = { name = kind[1], nameLower = kind[1]:lower(), keywords = kws, kwLower = kws,
                      category = "service" .. (i % #KINDS), mapID = 1000 + i % 40 }
    end
    places[#places + 1] = { name = "Grommash Hold", nameLower = "grommash hold", category = "landmark", mapID = 1001 }

    local f = assert(io.open(H.ADDON_ROOT .. "/MapSearch/Search/Results.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local function GetPOIDuplicateKey(poi)", 1, true))
    local e = assert(src:find("local function GetCategoryMatchScore", s, true))
    local cutEnv = setmetatable({
        ns = ns, Utils = ns.Utils, MapSearch = {}, Search = {}, C_Map = {},
        GetNameLower = function(poi) return poi.nameLower end,
        PreparePOI = function(poi) return poi end,
        POICouldMatch = function() return true end,
        mmax = math.max, tinsert = table.insert, tremove = table.remove, tconcat = table.concat,
        wipe = env.wipe, poiTextScores = {}, poiTextFree = {},
    }, { __index = _G })
    local Append, Reset = assert(load(src:sub(s, e - 1) .. "\nreturn AppendNameMatches, ResetPOITextScores",
        "=Results.lua", "t", cutEnv))()
    local function Scan(query, scoped)
        local results, seen, duplicates = {}, {}, {}
        for i = 1, #places do places[i].score, places[i].duplicateKey = nil, nil end
        if Reset then Reset() end
        Append(results, seen, duplicates, places, query, scoped, nil)
        local out = {}
        for _, r in ipairs(results) do out[r] = r.score end
        for _, dup in pairs(duplicates) do
            for d = 2, #dup do out[dup[d]] = out[dup[1]] end
        end
        return out
    end
    return Database, places, Scan
end

-- What the plain scorers give a place, as the map step did before the memo.
local function Plain(Database, poi, query)
    local score = Database:ScoreName(poi.nameLower, query, #query)
    if poi.kwLower then score = math.max(score, Database:ScoreKeywords(poi.kwLower, query, #query)) end
    return score
end

local QUERIES = { "innkeeper", "inkeeper", "inn", "mage trainer", "mage", "trainer", "flight master", "flgiht",
    "ah", "auction house", "mail", "zulfarrak", "zul farrak", "zf", "grommash", "hold", "taxi", "rest" }

local tests = {}

function tests.everyQuery_findsWhatThePlainScorersFind()
    local Database, places, Scan = World()
    local bad, found = {}, 0
    for _, q in ipairs(QUERIES) do
        local got = Scan(q)
        for _, poi in ipairs(places) do
            local want = Plain(Database, poi, q)
            want = want >= 50 and want or nil
            if got[poi] ~= want then
                bad[#bad + 1] = ("'%s' %s: %s, plain %s"):format(q, poi.name, tostring(got[poi]), tostring(want))
                break
            end
        end
        if next(got) then found = found + 1 end
    end
    H.assertTrue(found >= #QUERIES - 1, "the queries find places: " .. found)
    H.assertTrue(#bad == 0, table.concat(bad, "\n"))
end

function tests.aSteeredCut_scoresAsItsOwnQuery()
    local Database, places, Scan = World()
    local scoped = { service1 = { query = "trainer" } }
    local got = Scan("dungeon trainer", scoped)
    local bad = {}
    for _, poi in ipairs(places) do
        local want = Plain(Database, poi, "dungeon trainer")
        if poi.category == "service1" then want = math.max(want, Plain(Database, poi, "trainer") - 1) end
        want = want >= 50 and want or nil
        if got[poi] ~= want then bad[#bad + 1] = ("%s: %s, plain %s"):format(poi.name, tostring(got[poi]), tostring(want)) end
    end
    H.assertTrue(#bad == 0, table.concat(bad, "\n", 1, math.min(#bad, 5)))
end

function tests.aListSharedBy100Places_isScoredOnce()
    local Database, _, Scan = World()
    local calls = 0
    local keywords = Database.ScoreKeywords
    Database.ScoreKeywords = function(self, ...)
        calls = calls + 1
        return keywords(self, ...)
    end
    Scan("tavern")
    Database.ScoreKeywords = keywords
    H.assertTrue(calls <= #KINDS, "one scoring per distinct list: " .. calls)
end

function tests.aListReplacedUnderAPlace_isScoredAsTheNewList()
    local Database, places, Scan = World()
    local poi = places[1]
    H.assertNil(Scan("hogger")[poi], "nothing named hogger yet")
    local kws = { "hogger", "elwynn" }
    poi.keywords, poi.kwLower = kws, kws
    H.assertEq(Scan("hogger")[poi], Plain(Database, poi, "hogger"), "the new list's score")
end

local pass, fail, failures = H.runSuite("PlaceTextMemo", tests)
return { pass = pass, fail = fail, failures = failures }
