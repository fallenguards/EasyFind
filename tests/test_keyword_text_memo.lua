-- A search scores each keyword text once (Database/Search.lua kwTextScores):
-- rows repeat their keywords (HandyNotes pins: 102 distinct texts in 1,184,
-- 22 us a row in game, /efd scorecost 2026-12-14). Every query finds the
-- same rows with the same scores with the memo and without, and a keyword
-- shared by a thousand rows is scored once.
local H = require("Harness")

local GROUPS = { "legion treasures and rares", "battle for azeroth treasures", "dragonflight rares" }
local ZONES = { "azsuna", "stormheim", "suramar", "the hinterlands", "zuldazar", "ohn'ahran plains" }

local function World()
    local env = H.newEnv()
    local ns = H.newNs(env)
    local corpus = {}
    for i = 1, 1200 do
        local name = (i % 3 == 0 and "Treasure Chest") or (i % 3 == 1 and "Rare Beast") or "Glyph Point"
        corpus[#corpus + 1] = { name = name, nameLower = name:lower(), category = "handynotes",
            keywordsLower = { GROUPS[i % #GROUPS + 1], ZONES[i % #ZONES + 1], "bi", "leg" } }
    end
    -- Rows of their own: a plain body (a macro's words), a quoted keyword,
    -- a shared prototype keyword list, a stop word, a tag.
    corpus[#corpus + 1] = { name = "Mount Macro", nameLower = "mount macro", category = "Macro",
        keywordsLower = { "mo", "mount", "random" }, plainKeywords = true }
    corpus[#corpus + 1] = { name = "Mo Shortcut", nameLower = "mo shortcut", category = "Command",
        keywordsLower = { "mo", "mount" } }
    corpus[#corpus + 1] = { name = "Zul'Farrak", nameLower = "zul'farrak", category = "Dungeon",
        keywordsLower = { "zul'farrak", "zf", "tanaris" } }
    local proto = { keywordsLower = { "housing", "decor", "furniture" } }
    for i = 1, 50 do
        corpus[#corpus + 1] = setmetatable({ name = "Chair " .. i, nameLower = "chair " .. i, category = "Housing" },
            { __index = proto })
    end
    corpus[#corpus + 1] = { name = "Inn of the Valley", nameLower = "inn of the valley", category = "Test",
        keywordsLower = { "of the valley", "rest" } }
    ns.Database.uiSearchData = corpus
    ns.Database.IsLootStatSearchWord = function() return false end
    ns.Database.IsLootSlotSearchWord = function() return false end
    H.loadModule("Shared/SearchText.lua", env, ns)
    local Database = H.loadModule("Database/Search.lua", env, ns)
    H.loadModule("Database/SearchIndex.lua", env, ns)
    return Database
end

local QUERIES = {
    "azsuna", "azsnua", "stormheim", "stromheim", "legion", "legion treasures", "lgion treasures",
    "treasure", "treasures", "tresure", "rares", "rare beast", "the hinterlands", "hinterlands rare",
    "ohnahran", "ohn'ahran", "zulfarrak", "zul farrak", "zf", "bi", "leg", "ltr", "bfa", "dragonflight",
    "mo", "mount", "decor", "furnitur", "housing decor", "of", "the", "of the valley", "valley rest",
    "glyph", "glpyh point", "chest", "zuldazar treasure", "suramar glyph",
}

local function Run(Database, memo, gated, q)
    Database._noKwTextMemo = not memo or nil
    Database._disableSearchGate = not gated or nil
    Database:ResetSearchCache()
    local out = {}
    for i, r in ipairs(Database:SearchUI(q)) do out[i] = { data = r.data, score = r.score } end
    Database._noKwTextMemo, Database._disableSearchGate = nil, nil
    return out
end

local tests = {}

function tests.everyQuery_findsTheSameWithTheMemoAndWithout()
    local Database = World()
    local bad, found = {}, 0
    for _, gated in ipairs({ true, false }) do
        for _, q in ipairs(QUERIES) do
            local m, n = Run(Database, true, gated, q), Run(Database, false, gated, q)
            local same = #m == #n
            for i = 1, same and #m or 0 do
                if m[i].data ~= n[i].data or m[i].score ~= n[i].score then same = false end
            end
            if not same then bad[#bad + 1] = ("'%s' (%s) memo %d, none %d"):format(q, gated and "index" or "scan", #m, #n) end
            if #n > 0 then found = found + 1 end
        end
    end
    H.assertTrue(found > #QUERIES, "most queries find something: " .. found)
    H.assertTrue(#bad == 0, table.concat(bad, "\n"))
end

function tests.aKeywordAThousandRowsShare_isScoredOnce()
    local Database = World()
    local calls = 0
    local initials = Database.ScoreInitials
    Database.ScoreInitials = function(self, ...)
        calls = calls + 1
        return initials(self, ...)
    end
    Run(Database, false, false, "ltr")
    local without = calls
    calls = 0
    Run(Database, true, false, "ltr")
    Database.ScoreInitials = initials
    H.assertTrue(without > 1000, "without the memo each row scores its keywords: " .. without)
    H.assertTrue(calls < 40, "with it each keyword text once: " .. calls)
end

-- Two words: ScoreEntryFields scores each name word and keyword once per
-- query word (its fieldMemo), not once a row.
function tests.aWordAThousandRowsShare_isScoredOncePerQueryWord()
    local Database = World()
    local calls = 0
    local subsequence = Database.IsSubsequence
    Database.IsSubsequence = function(self, ...)
        calls = calls + 1
        return subsequence(self, ...)
    end
    Run(Database, false, false, "tre chst")
    local without = calls
    calls = 0
    Run(Database, true, false, "tre chst")
    Database.IsSubsequence = subsequence
    H.assertTrue(without > 400, "without the memo each row scores its words: " .. without)
    H.assertTrue(calls < 40, "with it each word once: " .. calls)
end

local pass, fail, failures = H.runSuite("KeywordTextMemo", tests)
return { pass = pass, fail = fail, failures = failures }
