-- A settings feed pulled again (its addon's rows replaced) must reach the
-- search index: the old rows stop matching and every new row matches, with
-- the real Search.lua and SearchIndex.lua behind the settings search.
local H = require("Harness")

local function Load(db, setup)
    local env = H.newEnv()
    env._G = env
    env.Settings = { GetSetting = function() return nil end }
    if setup then setup(env) end
    local ns = H.newNs(env)
    ns.Database.uiSearchData = {}
    ns.Database.IsLootStatSearchWord = function() return false end
    ns.Database.IsLootSlotSearchWord = function() return false end
    H.loadModule("Shared/SearchText.lua", env, ns)
    local Database = H.loadModule("Database/Search.lua", env, ns)
    H.loadModule("Database/SearchIndex.lua", env, ns)
    env.EasyFind._ns = ns
    if db then
        env.EasyFind.db = db
        H.loadModule("Database/Segments.lua", env, ns)
    end
    H.loadModule("Apps/Settings/BlizzSearch.lua", env, ns)
    return ns, Database, env
end

local function Feed(names)
    return function()
        local rows = {}
        for i, n in ipairs(names) do rows[i] = { name = n, open = function() end } end
        return rows
    end
end

local function Found(Database, q)
    Database:ResetSearchCache()
    local out = {}
    for _, r in ipairs(Database:SearchUI(q)) do out[r.data.name] = true end
    return out
end

local tests = {}

function tests.feedPulledAgain_reachesTheIndex()
    local ns, Database = Load()
    ns.settingsFeeds = { Feedy = Feed({ "Alpha Toggle", "Beta Toggle", "Gamma Toggle" }) }
    ns.BlizzOptionsSearch:Populate(false)
    H.assertTrue(Found(Database, "alpha")["Alpha Toggle"], "first pull indexed")
    ns.settingsFeeds.Feedy = Feed({ "Delta Toggle", "Epsilon Toggle", "Zeta Toggle", "Eta Toggle", "Theta Toggle" })
    ns.BlizzOptionsSearch:PullSettingsFeed("Feedy")
    H.assertNil(Found(Database, "alpha")["Alpha Toggle"], "a replaced row no longer matches")
    for _, n in ipairs({ "Delta Toggle", "Epsilon Toggle", "Zeta Toggle", "Eta Toggle", "Theta Toggle" }) do
        H.assertTrue(Found(Database, n:lower())[n], n .. " matches after the second pull")
    end
end

-- The light populate's rows are one saved segment: a later session restores
-- their index instead of building it, and finds the same rows.
function tests.settingsRows_restoreTheirSavedIndex()
    local NAMES = { "Alpha Toggle", "Beta Toggle", "Gamma Toggle", "Delta Toggle" }
    local db = {}
    local ns, Database = Load(db)
    ns.settingsFeeds = { Feedy = Feed(NAMES) }
    ns.BlizzOptionsSearch:Populate(false)
    local saved = db.searchIndexCache and db.searchIndexCache.settings
    H.assertNotNil(saved, "the settings segment is saved")
    local before = {}
    for _, n in ipairs(NAMES) do before[n] = Found(Database, n:lower())[n] end

    local ns2, Database2 = Load(db)
    local restored
    local real = ns2.SearchIndex.RestoreSegment
    ns2.SearchIndex.RestoreSegment = function(self, key, ...)
        local ok = real(self, key, ...)
        if key == "settings" then restored = ok end
        return ok
    end
    ns2.settingsFeeds = { Feedy = Feed(NAMES) }
    ns2.BlizzOptionsSearch:Populate(false)
    H.assertTrue(restored, "the second session restores it")
    for _, n in ipairs(NAMES) do
        H.assertEq(Found(Database2, n:lower())[n], before[n], n .. " after the restore")
        H.assertTrue(before[n], n .. " found")
    end
end

-- One addon at a version, its AceConfig options twenty switches; renamed:
-- the first one's name changed.
local SWITCHES = { "Amber", "Basil", "Cobalt", "Dune", "Ember", "Fable", "Garnet", "Hazel", "Indigo", "Jasper",
    "Kestrel", "Lumen", "Maple", "Nectar", "Onyx", "Pebble", "Quartz", "Russet", "Saffron", "Thistle" }
local function Ace(version, renamed)
    return function(env)
        env.C_AddOns.GetNumAddOns = function() return 1 end
        env.C_AddOns.GetAddOnInfo = function() return "Hello" end
        env.C_AddOns.GetAddOnEnableState = function() return 2 end
        env.C_AddOns.GetAddOnMetadata = function(_, field) return field == "Version" and version or nil end
        local args = {}
        for i, word in ipairs(SWITCHES) do
            local name = (renamed and i == 1) and "Ivory Switch" or (word .. " Switch")
            args["opt" .. i] = { type = "toggle", name = name, get = function() return true end, set = function() end }
        end
        local options = { type = "group", name = "Hello", args = args }
        local registry = {
            IterateOptionsTables = function() return pairs({ Hello = true }) end,
            GetOptionsTable = function() return options end,
        }
        env.LibStub = { libs = { ["AceConfigRegistry-3.0"] = registry, ["AceConfigDialog-3.0"] = { BlizOptions = {} } } }
    end
end

-- A login: the populate, then the first read of the options past its wait.
local FEED_NAMES = { "Alpha Toggle", "Beta Toggle", "Gamma Toggle", "Delta Toggle" }
local function Login(db, setup)
    local ns, Database, env = Load(db, setup)
    local restored = {}
    local real = ns.SearchIndex.RestoreSegment
    ns.SearchIndex.RestoreSegment = function(self, key, ...)
        local ok = real(self, key, ...)
        restored[key] = ok
        return ok
    end
    ns.settingsFeeds = { Feedy = Feed(FEED_NAMES) }
    ns.BlizzOptionsSearch:Populate(false)
    env._clock:advance(25)
    return Database, restored
end

local function AssertFinds(Database, names, label)
    for _, n in ipairs(names) do H.assertTrue(Found(Database, n:lower())[n], label .. ": " .. n) end
end

-- The options' rows come with the populate (saved copy) or after it (none,
-- or an addon updated): the settings rows restore every login, the options'
-- rows from a segment of their own, and the search finds what it would with
-- nothing saved; a renamed option is found by its new name only.
function tests.aceRows_ownSegment_settingsRestoreEveryLogin()
    local switches = {}
    for i, word in ipairs(SWITCHES) do switches[i] = word .. " Switch" end
    local db = {}
    local Database, restored = Login(db, Ace("1.0"))
    H.assertNil(restored.settings, "first login: nothing saved")
    AssertFinds(Database, FEED_NAMES, "first login")
    AssertFinds(Database, switches, "first login")
    H.assertNotNil(db.searchIndexCache.settingsAce, "the options' segment saved after the read")

    Database, restored = Login(db, Ace("1.0"))
    H.assertTrue(restored.settings, "same addons: settings restored")
    H.assertTrue(restored.settingsAce, "same addons: options restored")
    AssertFinds(Database, FEED_NAMES, "same addons")
    AssertFinds(Database, switches, "same addons")

    Database, restored = Login(db, Ace("1.1"))
    H.assertTrue(restored.settings, "an addon updated: settings restored")
    H.assertTrue(restored.settingsAce, "an addon updated: the same options restored")
    AssertFinds(Database, FEED_NAMES, "an addon updated")
    AssertFinds(Database, switches, "an addon updated")

    Database, restored = Login(db, Ace("1.2", true))
    H.assertTrue(restored.settings, "an option renamed: settings restored")
    AssertFinds(Database, { "Ivory Switch" }, "an option renamed")
    local rest = {}
    for i = 2, #switches do rest[#rest + 1] = switches[i] end
    AssertFinds(Database, rest, "an option renamed")
    H.assertNil(Found(Database, "amber switch")["Amber Switch"], "the old name no longer matches")
end

local pass, fail, failures = H.runSuite("SettingsFeedIndex", tests)
return { pass = pass, fail = fail, failures = failures }
