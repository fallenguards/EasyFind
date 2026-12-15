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

local pass, fail, failures = H.runSuite("BossCacheEarly", tests)
return { pass = pass, fail = fail, failures = failures }
