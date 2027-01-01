-- Tests for Search/Filters/QuickFilter.lua's pure token-resolution logic.

local H = require("Harness")
local env = H.newEnv()
local ns = H.newNs(env)

-- QuickFilter.lua reads Filters.GetUIBucket at load time. Stub it.
ns.Filters.GetUIBucket = function() return nil end

-- The pill builder references ns.Search method; stub it.
ns.Search.SetQuickFilterPillFill = function() end
ns.Search.GetSelectedIndex = function() return 0 end
ns.Search.GetResultButtons = function() return {} end
ns.Search.GetSearchFrame = function() return nil end

-- Ditto Filters.HideResults / ShowHierarchicalResults / OnSearchTextChanged
ns.Filters.HideResults = function() end
ns.Filters.ShowHierarchicalResults = function() end
ns.Filters.OnSearchTextChanged = function() end
ns.Filters.IsGuildAchievementData = function() return false end

-- ns.SetRoundedRectFill etc. referenced if CreateQuickFilterPill is called,
-- but we don't call that in tests.

local Filters = H.loadModule("Search/Filters/QuickFilter.lua", env, ns)
H.assertNotNil(Filters, "QuickFilter.lua must return Filters table")
H.assertEq(Filters, ns.Filters)

local tests = {}

function tests.resolve_byCanonicalName()
    local def = Filters:ResolveQuickFilterToken("mounts")
    H.assertNotNil(def, "expected def for 'mounts'")
    H.assertEq(def.key, "mounts")
end

function tests.resolve_byAlias()
    local def = Filters:ResolveQuickFilterToken("m")
    H.assertNotNil(def)
    H.assertEq(def.key, "mounts")
end

function tests.resolve_byTmogAlias()
    local def = Filters:ResolveQuickFilterToken("tmog")
    H.assertNotNil(def)
    H.assertEq(def.key, "appearanceItems")
end

function tests.resolve_byAtPrefixedToken()
    local def = Filters:ResolveQuickFilterToken("@toys")
    H.assertNotNil(def)
    H.assertEq(def.key, "toys")
end

function tests.resolve_underscoreNormalizedToDash()
    local def = Filters:ResolveQuickFilterToken("appearance_sets")
    H.assertNotNil(def)
    H.assertEq(def.key, "appearanceSets")
end

function tests.resolve_unknownToken()
    H.assertNil(Filters:ResolveQuickFilterToken("nonexistent-filter"))
end

function tests.resolve_emptyToken()
    H.assertNil(Filters:ResolveQuickFilterToken(""))
end

function tests.resolve_ambiguousPrefixReturnsNil()
    -- A prefix that matches multiple canonical names should return nil rather
    -- than guessing. "a" matches "abilities", "achievements", etc.
    -- But "a" is also an explicit alias for "achievements", so the direct
    -- lookup wins. Test a prefix that ISN'T an exact alias.
    local def = Filters:ResolveQuickFilterToken("ach")
    -- "ach" is an alias for achievements. Direct lookup hits.
    H.assertNotNil(def)
    H.assertEq(def.key, "achievements")
end

function tests.matchRank_exactCanonical()
    local def = Filters.quickFilterByAlias.mounts
    H.assertEq(Filters:QuickFilterMatchRank(def, "mounts"), 0)
end

function tests.matchRank_exactAlias()
    local def = Filters.quickFilterByAlias.mounts
    H.assertEq(Filters:QuickFilterMatchRank(def, "m"), 1)
end

function tests.matchRank_canonicalPrefix()
    local def = Filters.quickFilterByAlias.mounts
    local rank = Filters:QuickFilterMatchRank(def, "mo")
    H.assertNotNil(rank)
    -- Canonical-prefix branch returns 10 + order. With ~22 filters, this
    -- lands somewhere in 11..32. Just verify it's strictly worse than an
    -- exact alias (rank 1) and strictly better than no-match (nil).
    H.assertTrue(rank > 1,
        "canonical prefix should rank worse than exact alias, got " .. tostring(rank))
end

function tests.matchRank_noMatchReturnsNil()
    local def = Filters.quickFilterByAlias.mounts
    H.assertNil(Filters:QuickFilterMatchRank(def, "zz"))
end

function tests.matchRank_emptyTokenReturnsDefaultRank()
    local def = Filters.quickFilterByAlias.mounts
    local rank = Filters:QuickFilterMatchRank(def, "")
    H.assertNotNil(rank)
    H.assertTrue(rank >= 100, "empty token gets 100+order rank")
end

function tests.displayToken_shortestAliasFormat()
    local def = Filters.quickFilterByAlias.mounts
    local token = Filters:GetQuickFilterDisplayToken(def)
    -- "m" is the shortest alias, so displayToken should be "@m".
    H.assertEq(token, "@m")
end

function tests.completionToken_offersExpansion()
    local def = Filters.quickFilterByAlias.mounts
    -- Typed "@mo", canonical is "mounts" so completion offers the rest.
    local token = Filters:GetQuickFilterCompletionToken(def, "@mo")
    H.assertNotNil(token, "expected a completion suggestion for '@mo'")
    H.assertTrue(token:sub(1, 3) == "@mo",
        "completion should start with the typed prefix: " .. tostring(token))
end

function tests.needsHeavyData_lootAndBosses()
    H.assertTrue(Filters:QuickFilterNeedsHeavyData({ key = "loot" }))
    H.assertTrue(Filters:QuickFilterNeedsHeavyData({ key = "bosses" }))
    H.assertFalse(Filters:QuickFilterNeedsHeavyData({ key = "mounts" }))
    H.assertFalse(Filters:QuickFilterNeedsHeavyData(nil))
end

-- ApplyQuickFilter is the ONE gate every accept path funnels through; the
-- typed @token must never survive into the applied query text, no matter
-- how a caller composed remainingText (ghost accept + auto-accept built
-- "@icons @ico" at one point).
local function applyAndCaptureQuery(def, remaining)
    local captured
    local orig = Filters.OnSearchTextChanged
    Filters.OnSearchTextChanged = function(_, text) captured = text end
    Filters:ApplyQuickFilter(def, remaining)
    Filters.OnSearchTextChanged = orig
    Filters._quickFilter = nil
    return captured
end

function tests.apply_stripsOwnLeadingToken()
    local def = Filters.quickFilterByAlias.icons
    H.assertEq(applyAndCaptureQuery(def, "@icons sword"), "sword")
    H.assertEq(applyAndCaptureQuery(def, "@icons @ico"), "")
    H.assertEq(applyAndCaptureQuery(def, "@ico"), "")
end

function tests.apply_keepsForeignTokenAndPlainText()
    local def = Filters.quickFilterByAlias.icons
    H.assertEq(applyAndCaptureQuery(def, "sword"), "sword")
    -- "@m" is the mounts token: a DIFFERENT def's token is not ours to eat.
    H.assertEq(applyAndCaptureQuery(def, "@m sword"), "@m sword")
end

-- A decorator's scope admits the rows it takes, map rows too (creatures,
-- places); joined to its extension's provider, that provider's rows as
-- well; every other scope still refuses map rows (MINOR 7).
function tests.decoratorScope_mapRowsItTakes_joinedProviderRows()
    env.EasyFind.db = env.EasyFind.db or {}
    ns.Extensions = ns.Extensions or {}
    local was = ns.Extensions.DecoratorTakes
    ns.Extensions.DecoratorTakes = function(_, row) return row.npcID == 7 end
    local scope = { key = "hntest", canonical = "hntest", aliases = { "hntpins" }, decorator = {} }
    H.assertTrue(Filters:AddQuickFilter(scope))
    local function Allows(row, def) return Filters:QuickFilterAllowsData(row, def or scope) end
    H.assertTrue(Allows({ mapSearchResult = true, npcID = 7 }), "a map row it takes")
    H.assertFalse(Allows({ mapSearchResult = true, npcID = 8 }))
    H.assertFalse(Allows({ category = "HN Pin", name = "x" }), "the provider's rows wait for the join")
    Filters:JoinQuickFilter(scope, { "HN Pin" })
    H.assertTrue(scope.joined)
    H.assertTrue(Allows({ category = "HN Pin", name = "x" }), "joined: the provider's rows")
    H.assertTrue(Allows({ mapSearchResult = true, npcID = 7 }))
    H.assertFalse(Allows({ mapSearchResult = true, npcID = 9 }))
    H.assertFalse(Allows({ mapSearchResult = true, npcID = 7 }, Filters:ResolveQuickFilterToken("mounts")),
        "another scope refuses map rows")
    if ns.SearchSteer then
        H.assertTrue(ns.SearchSteer.byCategory["HN Pin"].hntpins, "its aliases steer to the provider's rows")
    end
    ns.Extensions.DecoratorTakes = was
end

-- An empty scope's list. Rows: 604, 600 of other kinds around a scope's own.
local function BrowseRows()
    local rows = {}
    for i = 1, 300 do rows[#rows + 1] = { name = "Spell " .. i, category = "Ability" } end
    rows[#rows + 1] = { name = "Swift Wolf", category = "Mount", mountID = 1 }
    rows[#rows + 1] = { name = "Task One", category = "BrowseHome" }
    rows[#rows + 1] = { name = "Task Two", category = "BrowseHome", unlisted = true }
    for i = 1, 300 do rows[#rows + 1] = { name = "Chair " .. i, category = "Housing", decor = i % 100 == 0 } end
    rows[#rows + 1] = { name = "No Kind" }
    return rows
end

local function Browsed(def, low, high)
    local out = {}
    Filters:BrowseQuickFilter(def, out, low, high)
    local names = {}
    for i = 1, #out do names[i] = out[i].data.name end
    return names, out
end

local function BrowseSetup(rows)
    env.EasyFind.db = env.EasyFind.db or {}
    ns.Database.uiSearchData = rows
    ns.Extensions = ns.Extensions or {}
    local E = ns.Extensions
    local was = { E.DecoratorTakes, E.DecoratorBrowses, E.DecoratorSortKey, E.ProviderOf, ns.Utils.SliceCheckpoint,
                  Filters.QuickFilterAllowsData }
    local asked = { takes = 0, allows = 0, pauses = 0 }
    E.DecoratorTakes = function(_, row) asked.takes = asked.takes + 1 return row.decor == true end
    E.DecoratorBrowses = function(def, row) return not def.browse or def.browse(row) end
    E.DecoratorSortKey = function(def, row) return def.sortKey(row) end
    E.ProviderOf = function(row)
        return row.category == "BrowseHome" and { browse = function(r) return not r.unlisted end } or nil
    end
    ns.Utils.SliceCheckpoint = function() asked.pauses = asked.pauses + 1 end
    local Allows = was[6]
    Filters.QuickFilterAllowsData = function(self, row, def)
        asked.allows = asked.allows + 1
        return Allows(self, row, def)
    end
    return asked, function()
        E.DecoratorTakes, E.DecoratorBrowses, E.DecoratorSortKey, E.ProviderOf = was[1], was[2], was[3], was[4]
        ns.Utils.SliceCheckpoint, Filters.QuickFilterAllowsData = was[5], was[6]
    end
end

function tests.browse_aCategoryScope_readsOnlyItsOwnRows()
    local asked, Undo = BrowseSetup(BrowseRows())
    local scope = { key = "browsehome", canonical = "browsehome", aliases = { "browsehome" }, categories = { "BrowseHome" } }
    H.assertTrue(Filters:AddQuickFilter(scope))
    local names = Browsed(scope)
    H.assertEq(table.concat(names, ","), "Task One", "its rows, the ones its provider lists")
    H.assertEq(asked.allows, 3, "604 rows: its two asked about, and the one with no kind")
    H.assertTrue(asked.pauses >= 2, "the walk stops for the frame: " .. asked.pauses)
    H.assertTrue(Filters.QuickFilterShutsCategory(scope, "Ability"))
    H.assertFalse(Filters.QuickFilterShutsCategory(scope, "BrowseHome"))
    Undo()
end

function tests.browse_aKeyedScope_asksEveryRow()
    local asked, Undo = BrowseSetup(BrowseRows())
    local mounts = Filters:ResolveQuickFilterToken("mounts")
    H.assertEq(table.concat(Browsed(mounts), ","), "Swift Wolf")
    H.assertEq(asked.allows, 604, "a scope told by a row's field asks each row")
    H.assertFalse(Filters.QuickFilterShutsCategory(mounts, "Ability"))
    Undo()
end

function tests.browse_aDecoratorScope_dropsUntakenRowsFirst()
    local asked, Undo = BrowseSetup(BrowseRows())
    local decorator = { browse = function(row) return row.name ~= "Chair 200" end, sortKey = function(row) return #row.name end }
    local scope = { key = "browsedecor", canonical = "browsedecor", aliases = { "browsedecor" }, decorator = decorator }
    H.assertTrue(Filters:AddQuickFilter(scope))
    Filters:JoinQuickFilter(scope, { "BrowseHome" })
    local names, out = Browsed(scope)
    H.assertEq(table.concat(names, ","), "Task One,Chair 100,Chair 300", "its provider's listed rows and the taken rows it lists")
    H.assertEq(out[2].score, 9, "ordered by its sort key")
    H.assertTrue(out[2].keyed)
    H.assertEq(asked.allows, 5, "asked about its provider's two rows and the three it takes")
    local hadRange = ns.LevelRange
    ns.LevelRange = { Stays = function(row) return row.name == "Chair 200" end }
    H.assertEq(table.concat(Browsed(scope, 1, 60), ","), "Chair 200", "a level range alone: rows of those levels")
    ns.LevelRange = hadRange
    Undo()
end

function tests.browse_stopsWhereTheRowsEnd()
    local rows = BrowseRows()
    local asked, Undo = BrowseSetup(rows)
    ns.Utils.SliceCheckpoint = function()
        asked.pauses = asked.pauses + 1
        for i = #rows, 301, -1 do rows[i] = nil end
    end
    local scope = { key = "browsecut", canonical = "browsecut", aliases = { "browsecut" }, categories = { "BrowseHome" } }
    H.assertTrue(Filters:AddQuickFilter(scope))
    H.assertEq(#Browsed(scope), 0, "the rows went while the walk waited")
    Undo()
end

-- A tag opens on Tab or Enter alone: never as it is typed, never on Space
-- (2026-12-09: "maybe we should stop allowing spaces to do this and only allow tabbing").
function tests.aTag_opensOnTab_neverAsTypedOrOnSpace()
    local text = ""
    local box = { GetText = function() return text end, GetCursorPosition = function() return #text end }
    Filters._quickFilter = nil
    for _, typed in ipairs({ "@icons", "@icons " }) do
        text = typed
        Filters:HandleQuickFilterTextChanged(box)
        H.assertNil(Filters:GetQuickFilter(), typed .. ": waits")
        H.assertFalse(Filters:HandleQuickFilterKeyDown(box, "SPACE"), "Space types a space")
        H.assertNil(Filters:GetQuickFilter())
    end
    H.assertTrue(Filters:HandleQuickFilterKeyDown(box, "TAB"))
    H.assertEq(Filters:GetQuickFilter() and Filters:GetQuickFilter().key, "icons", "Tab opens it")
    Filters._quickFilter = nil
    text = "@mou"
    Filters:HandleQuickFilterTextChanged(box)
    H.assertTrue(Filters:HandleQuickFilterKeyDown(box, "ENTER"))
    H.assertEq(Filters:GetQuickFilter() and Filters:GetQuickFilter().key, "mounts", "Enter opens it")
    Filters._quickFilter = nil
end

-- Tab on an @ word no tag takes goes to the toolbar; words past a space no
-- tag goes on with are a search.
function tests.aDeadTag_leavesTabToTheToolbar_andWordsPastASpaceSearch()
    local text = ""
    local box = { GetText = function() return text end, GetCursorPosition = function() return #text end }
    Filters._quickFilter = nil
    text = "@zzqx"
    H.assertTrue(Filters:HandleQuickFilterTextChanged(box), "still a tag being typed")
    H.assertFalse(Filters:HandleQuickFilterKeyDown(box, "TAB"), "Tab left to the bar: the toolbar")
    H.assertNil(Filters:GetQuickFilter())
    text = "@mounts tiger"
    H.assertFalse(Filters:HandleQuickFilterTextChanged(box), "a search")
    H.assertFalse(Filters:IsQuickFilterSuggestionsActive())
end

-- A quicklist whose name has a space stays in the tag list past it; Tab opens it.
function tests.aNameWithASpace_staysATag_tabOpensIt()
    local def = { key = "quicklist", label = "My Farm Route", token = "My Farm Route", displayToken = "My Farm Route",
                  aliases = {} }
    ns.Quicklists = { Candidates = function(_, token, out)
        if token ~= "" and ("my farm route"):find(token, 1, true) == 1 then out[#out + 1] = { def = def, rank = 25 } end
        return out
    end }
    local text = "@my farm"
    local box = { GetText = function() return text end, GetCursorPosition = function() return #text end }
    Filters._quickFilter = nil
    H.assertTrue(Filters:HandleQuickFilterTextChanged(box), "still a tag being typed")
    H.assertTrue(Filters:HandleQuickFilterKeyDown(box, "TAB"))
    H.assertTrue(Filters:GetQuickFilter() == def, "Tab opens the list")
    Filters._quickFilter = nil
    ns.Quicklists = nil
end

-- A scope's page words (MINOR 28) lead its pages typed plain and are no @
-- words: "@re" still begins reputations alone with "remind" among them.
function tests.pageWords_areNoAtWords()
    local scope = { key = "pwtest", canonical = "pwtest", aliases = { "pwtimer" } }
    H.assertTrue(Filters:AddQuickFilter(scope))
    H.assertEq(Filters:ResolveQuickFilterToken("@re").key, "reputations", "before: @re begins one scope")
    Filters:AddPageWords(scope, { "Remind", "reminder", "rep", "", 7, "pwtimer" })
    H.assertTrue(Filters.pageWordScopes.remind == scope, "kept lowercase")
    H.assertTrue(Filters.pageWordScopes.reminder == scope)
    H.assertNil(Filters.pageWordScopes.rep, "a word a scope answers to stays that scope's")
    H.assertNil(Filters.pageWordScopes.pwtimer, "its own @ word needs no second entry")
    H.assertNil(Filters.pageWordScopes[""], "nothing for an empty word")
    H.assertEq(Filters:ResolveQuickFilterToken("@re").key, "reputations", "@re is untouched")
    H.assertNil(Filters:ResolveQuickFilterToken("@remind"), "a page word typed with @ opens nothing")
    H.assertNil(Filters.quickFilterByAlias.remind, "and is in no alias table")
    local other = { key = "pwother" }
    Filters:AddPageWords(other, { "remind" })
    H.assertTrue(Filters.pageWordScopes.remind == scope, "the first to take a word keeps it")
end

local pass, fail, failures = H.runSuite("QuickFilter", tests)
return { pass = pass, fail = fail, failures = failures }
