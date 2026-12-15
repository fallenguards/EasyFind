-- A typed key that cut a search short: the next search indexes a bounded
-- share first, inside its own sliced run (Database/SearchIndex.lua
-- GrowForCut). What it indexed is kept when the next key cuts it too, and
-- whatever happens to the rows after (appends, removals, saved segments),
-- the search finds what a full scan finds, in the same order.
local H = require("Harness")

local FIRST = { "Shadow", "Storm", "Swift", "Ancient", "Crimson", "Frost", "Iron", "Golden", "Twilight",
    "Raging", "Silver", "Ebon", "Thunder", "Blood", "Wind", "Treasure" }
local SECOND = { "Bolt", "Rider", "Drake", "Bulwark", "Lantern", "Banner", "Chair", "Wolf", "Point",
    "Beast", "Volume", "Chest", "Ring", "Tabard", "Rug", "Bookshelf" }
local ZONES = { "the hinterlands", "azsuna", "stormheim", "durotar", "elwynn forest" }
local CATS = { "Mount", "Toy", "Test" }

-- Fresh row tables each call, same content and order: Mount, Toy, the rest.
local function Corpus()
    local groups = { {}, {}, {} }
    for i = 1, #FIRST do
        for j = 1, #SECOND do
            for z = 1, #ZONES do
                local g = (i * 7 + j + z) % 3 + 1
                local name = FIRST[i] .. " " .. SECOND[j] .. " " .. z
                local list = groups[g]
                list[#list + 1] = { name = name, nameLower = name:lower(), category = CATS[g],
                                    keywordsLower = { ZONES[z], "legion treasures and rares" } }
            end
        end
    end
    local all = {}
    for g = 1, 3 do for _, r in ipairs(groups[g]) do all[#all + 1] = r end end
    return all, groups[1], groups[2]
end

local function NewEngine(rows)
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.Utils.SliceCheckpoint = function()
        if coroutine.isyieldable() then coroutine.yield() end
    end
    ns.Utils.InSlicedRun = function() return coroutine.isyieldable() end
    ns.Database.uiSearchData = rows
    ns.Database.IsLootStatSearchWord = function() return false end
    ns.Database.IsLootSlotSearchWord = function() return false end
    H.loadModule("Shared/SearchText.lua", env, ns)
    local Database = H.loadModule("Database/Search.lua", env, ns)
    H.loadModule("Database/SearchIndex.lua", env, ns)
    -- A work clock that moves with every read, so budgets end.
    local ms = 0
    env.debugprofilestop = function() ms = ms + 0.25 return ms end
    return Database, ns.SearchIndex
end

-- Each row as its place in rows (nil for a row no longer there), name and
-- score: a replaced row that kept its name still shows.
local function Names(list, rows)
    local at = {}
    for i, r in ipairs(rows) do at[r] = i end
    local t = {}
    for i, r in ipairs(list or {}) do t[i] = tostring(at[r.data]) .. ":" .. r.data.name .. "=" .. r.score end
    return table.concat(t, "|"), #t
end

-- A fresh engine over copies of rows, scanning every row.
local function FullScan(rows, q)
    local fresh = {}
    for i, r in ipairs(rows) do
        fresh[i] = { name = r.name, nameLower = r.nameLower, category = r.category, keywordsLower = r.keywordsLower }
    end
    local Database = NewEngine(fresh)
    Database._disableSearchGate = true
    return Names(Database:SearchUI(q), fresh)
end

-- One run of q in a coroutine, as a sliced run: resumed maxResumes times
-- (then dropped, as the next key cancels it) or to its end.
local function RunOnce(Database, Index, q, cut, maxResumes)
    Index:NoteSearchCut(cut)
    local out
    local co = coroutine.create(function() out = Database:SearchUI(q) end)
    local n = 0
    repeat
        local ok, err = coroutine.resume(co)
        assert(ok, err)
        n = n + 1
    until coroutine.status(co) == "dead" or (maxResumes and n >= maxResumes)
    if coroutine.status(co) ~= "dead" then
        Index:ReadCanceled()
        return nil
    end
    return out
end

-- Typed a key at a time, each key but the last cut after a few slices.
local function Typed(Database, Index, q, rows)
    local out
    for k = 1, #q do
        out = RunOnce(Database, Index, q:sub(1, k), k > 1, k < #q and 6 or nil)
    end
    return Names(out, rows)
end

local function Built(Index) return Index:_DebugPeek().builtCount end

local QUERIES = { "treasure", "the hinterlands rare", "az", "a b", "storm wolf", "tresure", "golden chest 5" }

local tests = {}

function tests.aCutKey_indexesMoreThanAnUncutOne_withinItsBudget()
    local rows = Corpus()
    local DatabaseA, IndexA = NewEngine(rows)
    RunOnce(DatabaseA, IndexA, "treasure", false)
    local rowsB = Corpus()
    local DatabaseB, IndexB = NewEngine(rowsB)
    local out = RunOnce(DatabaseB, IndexB, "treasure", true)
    H.assertTrue(Built(IndexB) > Built(IndexA) + 50,
        "cut " .. Built(IndexB) .. " vs uncut " .. Built(IndexA))
    H.assertTrue(Built(IndexB) < #rowsB, "bounded: " .. Built(IndexB) .. " of " .. #rowsB)
    H.assertEq(Names(out, rowsB), (FullScan(rowsB, "treasure")), "same rows")
end

function tests.aDispatchNotCut_buildsNoMore()
    local DatabaseA, IndexA = NewEngine(Corpus())
    RunOnce(DatabaseA, IndexA, "treasure", false)
    local DatabaseB, IndexB = NewEngine(Corpus())
    IndexB:NoteSearchCut(true)
    RunOnce(DatabaseB, IndexB, "treasure", false)
    H.assertEq(Built(IndexB), Built(IndexA), "the next dispatch's answer replaces the last")
end

function tests.oneLetterWords_buildNoMore()
    local DatabaseA, IndexA = NewEngine(Corpus())
    RunOnce(DatabaseA, IndexA, "a b", false)
    local DatabaseB, IndexB = NewEngine(Corpus())
    RunOnce(DatabaseB, IndexB, "a b", true)
    H.assertTrue(Built(IndexA) > 0, "the read was reached")
    H.assertEq(Built(IndexB), Built(IndexA), "the index reads no one-letter word")
end

function tests.typedWithCuts_findsWhatAFullScanFinds()
    for _, q in ipairs(QUERIES) do
        local rows = Corpus()
        local Database, Index = NewEngine(rows)
        local typed, n = Typed(Database, Index, q, rows)
        H.assertTrue(n > 0, q .. " finds rows")
        H.assertEq(typed, (FullScan(rows, q)), "typed " .. q)
        local rowsP = Corpus()
        local DatabaseP, IndexP = NewEngine(rowsP)
        H.assertEq(Names(RunOnce(DatabaseP, IndexP, q, false), rowsP), (FullScan(rowsP, q)), "pasted " .. q)
    end
end

-- A cut run dropped after its first slices keeps what it indexed.
local function CutAndDrop(Database, Index, rows)
    local before = Built(Index)
    H.assertNil(RunOnce(Database, Index, "treasure", true, 3), "dropped mid-run")
    if before < #rows then
        H.assertTrue(Built(Index) > before, "kept: " .. before .. " to " .. Built(Index))
    end
end

-- After a change to the rows, as the game's data changes do.
local function AllMatch(Database, Index, rows, label)
    Database:ResetSearchCache()
    for _, q in ipairs(QUERIES) do
        local typed = Typed(Database, Index, q, rows)
        H.assertNil(typed:find("nil:", 1, true), label .. ": a row no longer there, " .. q)
        H.assertEq(typed, (FullScan(rows, q)), label .. ": " .. q)
    end
end

function tests.aDroppedCut_thenRowsAppended_findsTheSame()
    local rows = Corpus()
    local Database, Index = NewEngine(rows)
    CutAndDrop(Database, Index, rows)
    for i = 1, 40 do
        local name = "Appended Treasure " .. i
        rows[#rows + 1] = { name = name, nameLower = name:lower(), category = "Test",
                            keywordsLower = { "azsuna" } }
    end
    AllMatch(Database, Index, rows, "appended")
end

local function RemoveEvery(Index, rows, step)
    for i = #rows, 1, -step do
        Index:NoteRemoved(rows[i])
        table.remove(rows, i)
    end
    Index:NoteCompacted(#rows)
end

function tests.aDroppedCut_thenRowsRemovedAndRebuilt_findsTheSame()
    local rows = Corpus()
    local Database, Index = NewEngine(rows)
    CutAndDrop(Database, Index, rows)
    RemoveEvery(Index, rows, 7)
    Index:MarkDirty()
    AllMatch(Database, Index, rows, "removed, rebuilt")
end

function tests.aDroppedCut_thenRowsRemovedWithoutARebuild_findsTheSame()
    local rows = Corpus()
    local Database, Index = NewEngine(rows)
    CutAndDrop(Database, Index, rows)
    RemoveEvery(Index, rows, 5)
    AllMatch(Database, Index, rows, "removed, compacted only")
end

function tests.aDroppedCut_thenSegmentsBuiltDroppedAndReplaced_findsTheSame()
    local rows, mounts, toys = Corpus()
    local Database, Index = NewEngine(rows)
    CutAndDrop(Database, Index, rows)
    Index:BuildSegment("mount", mounts)
    Index:BuildSegment("toy", toys)
    AllMatch(Database, Index, rows, "segments built")
    CutAndDrop(Database, Index, rows)
    H.assertTrue(Index:DropSegment("toy"), "toy drops")
    AllMatch(Database, Index, rows, "a segment dropped")
    local _, _, toys2 = Corpus()
    local k = 0
    for i, r in ipairs(rows) do
        if r.category == "Toy" then
            k = k + 1
            Index:NoteRemoved(r)
            rows[i] = toys2[k]
        end
    end
    Index:BuildSegment("toy", toys2)
    AllMatch(Database, Index, rows, "a segment replaced")
end

-- The cut is read before CancelSearchRun clears the handle; a refresh, or
-- a filter or focus change over the same text, never counts as one.
function tests.theBar_readsTheCutBeforeCanceling()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local at = assert(src:find("function Search:OnSearchTextChanged(", 1, true))
    local body = src:sub(at, assert(src:find("\nend\n", at, true)))
    local cutAt = assert(body:find("local cut = sliceHandle ~= nil and not refreshing and text ~= pendingSliceText",
        1, true), "cut read: a changed text only")
    local cancelAt = assert(body:find("CancelSearchRun()", 1, true), "cancel")
    H.assertTrue(cutAt < cancelAt, "read before the cancel")
    H.assertTrue(body:find("NoteSearchCut(cut)", 1, true) ~= nil, "every dispatch tells the index")
end

local pass, fail, failures = H.runSuite("IndexCutGrowth", tests)
return { pass = pass, fail = fail, failures = failures }
