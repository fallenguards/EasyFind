-- A search's candidate read (Database/SearchIndex.lua Candidates) gives the
-- frame back inside its long loops: one read held a retail slice 20 to 43
-- ms (/efd bench, 2026-12-14). Paused at every check and resumed, a search
-- finds what an unpaused one finds.
local H = require("Harness")
local env = H.newEnv()
local ns = H.newNs(env)

local pausing, fromIndex = false, 0
ns.Utils.SliceCheckpoint = function()
    local src = debug.getinfo(2, "S").short_src
    if src:find("SearchIndex", 1, true) then fromIndex = fromIndex + 1 end
    if pausing and coroutine.isyieldable() then coroutine.yield() end
end

local corpus = {}
local ZONES = { "the hinterlands", "azsuna", "stormheim", "durotar", "elwynn forest" }
for i = 1, 3000 do
    local zone = ZONES[i % #ZONES + 1]
    local name = i % 3 == 0 and ("Treasure Chest " .. i) or i % 3 == 1 and ("Rare Beast " .. i) or ("Glyph Point " .. i)
    corpus[#corpus + 1] = { name = name, nameLower = name:lower(), category = "Test",
                            keywordsLower = { "legion treasures and rares", zone } }
end
ns.Database.uiSearchData = corpus
ns.Database.IsLootStatSearchWord = function() return false end
ns.Database.IsLootSlotSearchWord = function() return false end
H.loadModule("Shared/SearchText.lua", env, ns)
local Database = H.loadModule("Database/Search.lua", env, ns)
H.loadModule("Database/SearchIndex.lua", env, ns)

local function Names(list)
    local t = {}
    for i, r in ipairs(list or {}) do t[i] = r.data.name .. "=" .. r.score end
    table.sort(t)
    return table.concat(t, "|"), #t
end

-- The search in a coroutine, resumed until it ends, as a sliced run is.
local function Run(q, pause)
    pausing = pause
    Database:ResetSearchCache()
    local out
    local co = coroutine.create(function() out = Database:SearchUI(q) end)
    repeat
        local ok, err = coroutine.resume(co)
        assert(ok, err)
    until coroutine.status(co) == "dead"
    pausing = false
    return Names(out)
end

local tests = {}

function tests.pausedAtEveryCheck_findsWhatAnUnpausedSearchFinds()
    for _, q in ipairs({ "treasure", "rare", "the hinterlands rare", "glyph point", "legion", "tresure", "azs" }) do
        local whole, n = Run(q, false)
        local paused = Run(q, true)
        H.assertTrue(n > 0, q .. " finds rows")
        H.assertEq(paused, whole, q)
    end
end

function tests.aBigRead_givesTheFrameBack()
    Run("treasure", false)
    fromIndex = 0
    Run("treasure", true)
    H.assertTrue(fromIndex >= 2, "checks inside the read on 3,000 rows: " .. fromIndex)
end

local pass, fail, failures = H.runSuite("IndexReadsPause", tests)
return { pass = pass, fail = fail, failures = failures }
