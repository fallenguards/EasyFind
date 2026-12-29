-- Tests for Database/SearchIndex.lua: compressed posting lists, serial
-- keys, liveness on removal, incremental append. The class guarantees
-- (candidates are a SUPERSET of everything the scorers can award points
-- to) are asserted against a naive reference scan on a synthetic corpus.

local H = require("Harness")
local env = H.newEnv()
local ns = H.newNs(env)

-- Synthetic corpus: enough entries to force several tail freezes
-- (FREEZE_AT = 64) so both the packed-string and pending-tail read paths
-- are exercised.
local corpus = {}
local WORDS = { "shadow", "bolt", "mount", "swift", "gladiator", "drake",
    "storm", "wind", "rider", "battle", "standard", "honor", "guild",
    "bank", "portal", "master", "training", "dummy", "arena", "vault" }
local function addEntry(name, keywords)
    corpus[#corpus + 1] = {
        name = name, nameLower = name:lower(),
        keywordsLower = keywords, category = "Test",
    }
end
for i = 1, #WORDS do
    for j = 1, #WORDS do
        if i ~= j then
            addEntry(WORDS[i] .. " " .. WORDS[j])
        end
    end
end
addEntry("lonely unique zephyr")
addEntry("sacrificial kumquat target")
-- Dedicated victims for the mutation tests (suite order is random, so
-- destructive tests must never touch entries other tests assert on).
addEntry("wombat alpha victim")
addEntry("wombat beta victim")
addEntry("wombat gamma victim")
addEntry("plinth swap target")
addEntry("quokka revival victim")
local lootEntry = { name = "loot thing", nameLower = "loot thing", lootEntry = true }
corpus[#corpus + 1] = lootEntry
-- A boss carries its instance's name apart from its keywords (scored as a name).
local bossEntry = { name = "Magmus", nameLower = "magmus", category = "Boss",
    instanceNameLower = "blackrock depths", keywordsLower = { "brd" } }
corpus[#corpus + 1] = bossEntry
-- Names with apostrophes, typed without them.
local jeneuEntry = { name = "Je'neu of the Earthen Ring", nameLower = "je'neu of the earthen ring", category = "Test" }
corpus[#corpus + 1] = jeneuEntry
local zfEntry = { name = "Antu'sul", nameLower = "antu'sul", category = "Test", keywordsLower = { "zul'farrak" } }
corpus[#corpus + 1] = zfEntry
local phylacteryEntry = { name = "Kel'Thuzad's Phylactery", nameLower = "kel'thuzad's phylactery", category = "Test" }
corpus[#corpus + 1] = phylacteryEntry

ns.Database = { uiSearchData = corpus }
H.loadModule("Shared/SearchText.lua", env, ns)
H.loadModule("Database/SearchIndex.lua", env, ns)
local SearchIndex = ns.SearchIndex

local tests = {}

local function candidateSet(queryWords)
    local cand, n = SearchIndex:Candidates(queryWords)
    local set = {}
    if cand then
        for i = 1, n do set[cand[i]] = true end
    end
    return set, n or 0
end

function tests.candidates_supersetOfSubstringMatches()
    for _, w in ipairs({ "shadow", "glad", "adiat", "vault" }) do
        local set = candidateSet({ w })
        for i = 1, #corpus do
            local e = corpus[i]
            if e.nameLower:find(w, 1, true) then
                H.assertTrue(set[e], "missing substring match for '" .. w .. "': " .. e.nameLower)
            end
        end
    end
end

function tests.candidates_aBossThroughItsInstancesName()
    for _, w in ipairs({ "blackrock", "depths", "black", "brd" }) do
        H.assertTrue(candidateSet({ w })[bossEntry], "a candidate for '" .. w .. "'")
    end
    H.assertTrue(candidateSet({ "blackrock", "depths" })[bossEntry])
end

-- The scorers try a name without its apostrophes ("jeneu" for Je'neu):
-- so does the index (2026-11-12).
function tests.candidates_aNameTypedWithoutItsApostrophes()
    for _, w in ipairs({ "jeneu", "je'neu", "jen", "earthen" }) do
        H.assertTrue(candidateSet({ w })[jeneuEntry], "a candidate for '" .. w .. "'")
    end
    for _, w in ipairs({ "zulfarrak", "zulf", "antusul" }) do
        H.assertTrue(candidateSet({ w })[zfEntry], "a candidate for '" .. w .. "'")
    end
    H.assertTrue(candidateSet({ "kelthuzad" })[phylacteryEntry], "past what a typo reaches")
end

function tests.candidates_lootAlwaysIncluded()
    local set = candidateSet({ "zephyr" })
    H.assertTrue(set[lootEntry], "loot entry must always be a candidate")
end

function tests.candidates_orderIsAppendOrder()
    -- Order is serial order == INDEX-TIME order. The mutation tests swap
    -- objects into mid-array slots (new serial, old position), where the
    -- guarantee intentionally holds per index generation, not per array;
    -- rebuild so array order and index order coincide for the assertion.
    SearchIndex:MarkDirty()
    local cand, n = SearchIndex:Candidates({ "shadow" })
    H.assertTrue(n > 1)
    local lastPos = 0
    local posOf = {}
    for i = 1, #corpus do posOf[corpus[i]] = i end
    for i = 1, n do
        local p = posOf[cand[i]]
        H.assertTrue(p and p > lastPos, "candidates must come out in append order")
        lastPos = p
    end
end

function tests.removal_dropsCandidateWithoutRebuild()
    -- Dedicated sacrificial entry so removal cannot perturb other tests
    -- (suite order is not guaranteed).
    local victim
    for i = 1, #corpus do
        if corpus[i].nameLower:find("kumquat", 1, true) then victim = corpus[i] break end
    end
    H.assertTrue(victim ~= nil)
    local before = candidateSet({ "kumquat" })
    H.assertTrue(before[victim], "victim must be a candidate before removal")
    SearchIndex:NoteRemoved(victim)
    local set = candidateSet({ "kumquat" })
    H.assertTrue(not set[victim], "removed entry must not be a candidate")
    -- Unrelated entries with other words are untouched.
    local swift = candidateSet({ "swift" })
    local swiftCount = 0
    for e in pairs(swift) do
        if e.nameLower and e.nameLower:find("swift", 1, true) then swiftCount = swiftCount + 1 end
    end
    H.assertTrue(swiftCount > 10, "unrelated candidates must survive a removal")
end

-- A removed row object that comes back (a provider re-adding the same
-- packed rows) is a candidate again, once: its postings were never purged.
function tests.removedRowComingBack_isACandidateOnce()
    local victim, at
    for i = 1, #corpus do
        if corpus[i].nameLower:find("quokka", 1, true) then victim, at = corpus[i], i break end
    end
    H.assertTrue(candidateSet({ "quokka" })[victim], "a candidate before removal")
    SearchIndex:NoteRemoved(victim)
    table.remove(corpus, at)
    SearchIndex:NoteCompacted(#corpus)
    H.assertTrue(not candidateSet({ "quokka" })[victim], "gone once removed")
    corpus[#corpus + 1] = victim
    local cand, n = SearchIndex:Candidates({ "quokka" })
    local seen = 0
    for i = 1, n or 0 do if cand[i] == victim then seen = seen + 1 end end
    H.assertEq(seen, 1, "back, and listed once")
end

function tests.append_isIncremental()
    local newEntry = { name = "brand new xylophone", nameLower = "brand new xylophone", category = "Test" }
    corpus[#corpus + 1] = newEntry
    local set = candidateSet({ "xylophone" })
    H.assertTrue(set[newEntry], "appended entry must become a candidate without a rebuild")
end

function tests.postings_areCompressed()
    -- Suite order is randomized and the removal/compaction tests rebuild the
    -- index with fewer live entries, shrinking the frozen-string volume this
    -- test measures. Force a full rebuild so the measurement is deterministic.
    SearchIndex:MarkDirty()
    candidateSet({ "shadow" })
    local peek = SearchIndex:_DebugPeek()
    local strBytes, tailSlots, buckets = 0, 0, 0
    -- A bucket is either a finalized string or a chunk-list not yet
    -- concatenated (DecodePostings finalizes lazily on first query); both
    -- forms carry the same packed bytes, so sum them the same way.
    for _, map in ipairs({ peek.gramStr, peek.wordStr, peek.initStr }) do
        for _, s in pairs(map) do
            buckets = buckets + 1
            if type(s) == "table" then
                for c = 1, #s do strBytes = strBytes + #s[c] end
            else
                strBytes = strBytes + #s
            end
        end
    end
    for _, map in ipairs({ peek.gramTail, peek.wordTail, peek.initTail }) do
        for _, t in pairs(map) do tailSlots = tailSlots + #t end
    end
    H.assertTrue(strBytes > 0, "no postings froze to strings; corpus too small for the test")
    -- 3 bytes per packed posting; the equivalent Lua array slot costs ~17.
    -- The synthetic corpus is small, so tails legitimately hold a share;
    -- the claim under test is that freezing HAPPENS and carries real
    -- volume, not the production ratio.
    local packedPostings = strBytes / 3
    H.assertTrue(packedPostings > 100,
        "expected substantial packed postings, got " .. packedPostings)
    H.assertTrue(tailSlots > 0, "tail path should also be exercised")
end

function tests.sameCountReplacement_staysIndexed()
    -- Remove K entries and append K NEW ones before any query: the array
    -- length nets out equal, which a purely positional watermark cannot
    -- see. NoteCompacted (called by every compaction site) lowers the
    -- watermark so the appended replacements index on the next query.
    candidateSet({ "shadow" })  -- ensure built
    local dataArr = ns.Database.uiSearchData
    local victims = {}
    for i = #dataArr, 1, -1 do
        if dataArr[i].nameLower:find("wombat", 1, true) then
            victims[#victims + 1] = table.remove(dataArr, i)
        end
    end
    H.assertEq(#victims, 3, "picked victims")
    for _, v in ipairs(victims) do SearchIndex:NoteRemoved(v) end
    SearchIndex:NoteCompacted(#dataArr)
    local fresh = {}
    for i = 1, 3 do
        local e = { name = "replacement quixotic " .. i,
            nameLower = "replacement quixotic " .. i,
            keywordsLower = {}, category = "Test" }
        fresh[i] = e
        dataArr[#dataArr + 1] = e
    end
    local set = candidateSet({ "quixotic" })
    for i = 1, 3 do
        H.assertTrue(set[fresh[i]], "same-count replacement indexed: " .. i)
    end
    local gone = candidateSet({ "wombat" })
    for _, v in ipairs(victims) do
        H.assertTrue(not gone[v], "removed victim no longer a candidate")
    end
end

function tests.compactionShiftsPendingAppends_staysIndexed()
    -- The 109-emote hole: entries appended while the index is caught up
    -- (pending, unindexed), then a compaction removes entries BELOW them,
    -- shifting the pending block under the watermark before any query
    -- indexes it. NoteCompacted must trim the watermark to the fully
    -- indexed prefix, not just the truncation point.
    candidateSet({ "shadow" })  -- ensure built: watermark at #corpus
    local dataArr = ns.Database.uiSearchData
    local pending = {}
    for i = 1, 4 do
        local e = { name = "pending yodelburg " .. i,
            nameLower = "pending yodelburg " .. i,
            keywordsLower = {}, category = "Test" }
        pending[i] = e
        dataArr[#dataArr + 1] = e
    end
    -- NO query here: the pending block must stay unindexed while the
    -- compaction below runs, exactly like a populate cycle mid-batch.
    local writeIdx = 0
    local removed = 0
    for i = 1, #dataArr do
        local e = dataArr[i]
        if removed < 10 and e.nameLower:find("swift", 1, true) then
            removed = removed + 1
            SearchIndex:NoteRemoved(e)
        else
            writeIdx = writeIdx + 1
            dataArr[writeIdx] = e
        end
    end
    for i = #dataArr, writeIdx + 1, -1 do dataArr[i] = nil end
    H.assertEq(removed, 10, "compaction removed entries below the pending block")
    SearchIndex:NoteCompacted(writeIdx)
    local set = candidateSet({ "yodelburg" })
    for i = 1, 4 do
        H.assertTrue(set[pending[i]],
            "pending append shifted below the watermark must still index: " .. i)
    end
end

function tests.noteReplaced_swapsCandidacy()
    -- In-place slot swap (settings refresh): old object retires, new one
    -- indexes immediately.
    candidateSet({ "shadow" })
    local dataArr = ns.Database.uiSearchData
    local slot
    for i = 1, #dataArr do
        if dataArr[i].nameLower:find("plinth", 1, true) then slot = i break end
    end
    H.assertTrue(slot ~= nil, "found a slot to swap")
    local old = dataArr[slot]
    local fresh = { name = "swapped zybgorf entry", nameLower = "swapped zybgorf entry",
        keywordsLower = {}, category = "Test" }
    SearchIndex:NoteReplaced(old, fresh)
    dataArr[slot] = fresh
    local set = candidateSet({ "zybgorf" })
    H.assertTrue(set[fresh], "replacement is a candidate")
    local oldSet = candidateSet({ "plinth" })
    H.assertTrue(not oldSet[old], "old object retired")
end

-- Each clock read advances 1 ms, so a 2 ms query allowance indexes one or
-- two entries and leaves the rest of the tail unindexed.
-- The category floors (Database/Main.lua) follow the index's two notes.
function tests.aCompactionNote_startsTheFloorsOverUnlessItsSiteKeptThem()
    local Database, calls = ns.Database, {}
    Database.RowsMoved = function(first) calls[#calls + 1] = first == nil and "all" or first end
    SearchIndex:NoteCompacted(#Database.uiSearchData)
    H.assertEq(calls[1], "all", "a site that only reports its length")
    SearchIndex:NoteCompacted(#Database.uiSearchData, true)
    H.assertEq(#calls, 1, "a site that moved the floors itself")
    Database.RowsMoved = nil
end

function tests.aReplacementNote_namesTheNewRowsCategory()
    local Database, placed = ns.Database, {}
    Database.RowPlaced = function(category) placed[#placed + 1] = category end
    local fresh = { name = "floor swap quorl", nameLower = "floor swap quorl", keywordsLower = {}, category = "Swapped" }
    SearchIndex:NoteReplaced(nil, fresh)
    H.assertEq(placed[1], "Swapped")
    Database.RowPlaced = nil
end

local function withSlowClock(fn)
    local t = 0
    env.debugprofilestop = function() t = t + 1; return t end
    local ok, err = pcall(fn)
    env.debugprofilestop = nil
    assert(ok, err)
end

function tests.unindexedTail_servedWithoutBuilding()
    candidateSet({ "shadow" })
    local dataArr = ns.Database.uiSearchData
    local fresh = {}
    for i = 1, 40 do
        local e = { name = "tail quagmire " .. i, nameLower = "tail quagmire " .. i,
            keywordsLower = {}, category = "Test" }
        fresh[i] = e
        dataArr[#dataArr + 1] = e
    end
    withSlowClock(function()
        local set = candidateSet({ "quagmire" })
        for i = 1, 40 do
            H.assertTrue(set[fresh[i]], "unindexed tail entry is a candidate: " .. i)
        end
        H.assertTrue(SearchIndex:_DebugPeek().builtCount < #dataArr,
            "the query indexed only its allowance")
    end)
    local set = candidateSet({ "quagmire" })
    for i = 1, 40 do
        H.assertTrue(set[fresh[i]], "indexed later, still a candidate: " .. i)
    end
end

function tests.restart_servedWithoutBuilding()
    withSlowClock(function()
        SearchIndex:MarkDirty()
        local set = candidateSet({ "zephyr" })
        local lonely
        for i = 1, #corpus do
            if corpus[i].nameLower == "lonely unique zephyr" then lonely = corpus[i] end
        end
        H.assertTrue(set[lonely], "a rebuild under way still finds every match")
    end)
end

local pass, fail, failures = H.runSuite("SearchIndex", tests)
return { pass = pass, fail = fail, failures = failures }
