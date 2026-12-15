-- Rows are keyed ahead for lookups by key (Shared/Aliases.lua WarmKeys) only
-- while something saved is looked up that way: an alias, a learned pick, a
-- shortkey or macro button, a pin, a quicklist. A new install has none, and
-- keying every row was 90 ms of its first search (/efd searchwait,
-- 2026-12-14). The first thing saved starts the keying; a lookup without it
-- still finds its row.
local H = require("Harness")

local function World(db)
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.EasyFind.db = db
    ns.Search = { GetSearchFrame = function() return { _efProvidersWarmed = true } end }
    local rows = {}
    for i = 1, 30 do rows[i] = { name = "Row " .. i, nameLower = "row " .. i, category = "Test", mountID = i } end
    ns.Database.uiSearchData = rows
    H.loadModule("Shared/SearchText.lua", env, ns)
    local Aliases = H.loadModule("Shared/Aliases.lua", env, ns)
    local function Settle()
        for _ = 1, 3 do env._clock:advance(1) end
    end
    local function Keyed()
        local n = 0
        for _ in pairs(Aliases._DebugPeek().keyMemo) do n = n + 1 end
        return n
    end
    return Aliases, rows, Settle, Keyed
end

local function Empty()
    return { aliases = {}, queryLearn = {}, learnFromPicks = true, shortkeys = {}, shortkeysPerChar = {},
             pinnedUIItems = {}, pinnedUIItemsPerChar = {}, quicklists = {} }
end

local tests = {}

function tests.nothingSaved_noRowIsKeyed()
    local Aliases, _, Settle, Keyed = World(Empty())
    Aliases:InvalidateKeyIndex()
    Settle()
    H.assertEq(Keyed(), 0, "no lookup will come")
end

function tests.theFirstAlias_startsTheKeying()
    local Aliases, rows, Settle, Keyed = World(Empty())
    Aliases:InvalidateKeyIndex()
    Settle()
    H.assertTrue(Aliases:Add("fast", rows[3]), "the alias is saved")
    Settle()
    H.assertEq(Keyed(), #rows, "every row keyed for its lookup")
end

function tests.aPickOrPinSavedBefore_keysAsBefore()
    local db = Empty()
    db.queryLearn = { row = { key = "mount:5", n = 1, at = 0, w = 1 } }
    local Aliases, rows, Settle, Keyed = World(db)
    Aliases:InvalidateKeyIndex()
    Settle()
    H.assertEq(Keyed(), #rows, "a learned pick")
    db = Empty()
    db.pinnedUIItemsPerChar = { ["Someone-Realm"] = { { name = "Row 2" } } }
    Aliases, rows, Settle, Keyed = World(db)
    Aliases:InvalidateKeyIndex()
    Settle()
    H.assertEq(Keyed(), #rows, "a pin of another character's")
end

function tests.aLookupUnkeyed_stillFindsItsRow()
    local Aliases, rows = World(Empty())
    H.assertEq(Aliases:FindEntryByKey("mount:7"), rows[7])
end

local pass, fail, failures = H.runSuite("AliasKeysWarm", tests)
return { pass = pass, fail = fail, failures = failures }
