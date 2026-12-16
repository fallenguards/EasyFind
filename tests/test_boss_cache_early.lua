-- Bosses are asked for before the scan only while a saved list waits to be
-- restored this session (Database/Main.lua HasSavedBossCache): once
-- restored, a reload is the journal walk, which waits for the pass after
-- the scan. Runs the real predicate.
local H = require("Harness")

local function Predicate()
    local f = assert(io.open(H.ADDON_ROOT .. "/Database/Main.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("function Database:HasSavedBossCache()", 1, true))
    local e = assert(src:find("\nend\n", s, true))
    local w = { db = {} }
    local env = setmetatable({ Database = {}, ns = { BOSS_CACHE_VER = 3 }, EasyFind = w }, { __index = _G })
    local chunk = "local bossCacheHydrated = false\n" .. src:sub(s, e + 4)
        .. "return function(v) bossCacheHydrated = v end"
    w.SetHydrated = assert(load(chunk, "=Main.lua", "t", env))()
    function w.Has() return env.Database:HasSavedBossCache() end
    return w
end

local tests = {}

function tests.aValidSavedList_untilRestored()
    local w = Predicate()
    w.db.bossCacheVer, w.db.bossCache = 3, { packed = "n1\30Ragnaros" }
    H.assertTrue(w.Has(), "a saved list waiting")
    w.SetHydrated(true)
    H.assertFalse(w.Has(), "restored: a reload is the journal walk")
end

function tests.noUsableSavedList()
    local w = Predicate()
    H.assertFalse(w.Has(), "none saved")
    w.db.bossCacheVer, w.db.bossCache = 2, { packed = "n1\30Ragnaros" }
    H.assertFalse(w.Has(), "an older version")
    w.db.bossCacheVer, w.db.bossCache = 3, { packed = "" }
    H.assertFalse(w.Has(), "an empty list")
end

-- The restore marks itself while it runs (the bosses job's first use reads
-- it) and clears the mark on every way out.
local function Restore(rows)
    local f = assert(io.open(H.ADDON_ROOT .. "/Database/Main.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local function HydratePersistedBossCache()", 1, true))
    local e = assert(src:find("\nend\n", s, true))
    local w = { Corpora = {}, during = {} }
    local corpus = {
        count = #rows,
        EachRow = function(_, fn)
            for ri, row in ipairs(rows) do
                w.during[#w.during + 1] = w.Corpora.bossRestoring
                fn(ri, row)
            end
        end,
        StubAt = function(_, ri) return rows[ri] end,
    }
    local env = setmetatable({
        Database = { AddInstanceSearchWords = function() end, ResetSearchCache = function() end },
        ns = { BOSS_CACHE_VER = 3 }, Corpora = w.Corpora, uiSearchData = {},
        EasyFind = { db = { bossCacheVer = 3, bossCache = { packed = "x" } } },
        Utils = { NewPackedCorpus = function() return corpus end, RegisterCorpus = function() end },
        RemoveEntriesByCategory = function() end, ClearBossInstanceCache = function() end,
        BOSS_ROW_SPEC = {},
    }, { __index = _G })
    w.Corpora.BOSS_CORPUS_PROTO, w.Corpora.BOSS_COMPUTED = {}, {}
    local chunk = "local bossCacheHydrated = false\n" .. src:sub(s, e + 4) .. "return HydratePersistedBossCache"
    w.ok = assert(load(chunk, "=Main.lua", "t", env))()()
    return w
end

function tests.theRestore_marksItselfWhileItRuns()
    local w = Restore({ { name = "Ragnaros", encounterID = 1, instanceID = 2, instanceName = "Molten Core" } })
    H.assertTrue(w.ok, "restored")
    H.assertTrue(w.during[1] == true, "marked while its rows go in")
    H.assertNil(w.Corpora.bossRestoring, "cleared after")
    local empty = Restore({})
    H.assertFalse(empty.ok, "nothing to restore")
    H.assertNil(empty.Corpora.bossRestoring, "cleared on the way out")
    local unusable = Restore({ { name = "" } })
    H.assertFalse(unusable.ok, "no usable row")
    H.assertNil(unusable.Corpora.bossRestoring, "cleared on that way out too")
end

local pass, fail, failures = H.runSuite("BossCacheEarly", tests)
return { pass = pass, fail = fail, failures = failures }
