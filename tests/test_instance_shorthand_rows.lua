-- An instance's short name typed whole means the instance: "sm quests"
-- listed Smart Drinks, Small Rockets and Smuggler's Bargain under the
-- Scarlet Monastery quests (Forever, 2026-12-07: "why are obviously
-- not-related-to-scarlet monastery quests showing in my sm quests search").
local H = require("Harness")

local function Fresh()
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.Database.uiSearchData = {}
    ns.Database.IsLootStatSearchWord = function() return false end
    ns.Database.IsLootSlotSearchWord = function() return false end
    H.loadModule("Shared/SearchText.lua", env, ns)
    H.loadModule("Database/InstanceWords.lua", env, ns)
    local Database = H.loadModule("Database/Search.lua", env, ns)
    ns.SearchSteer.Add("Quest", "quests")
    return Database
end

local function Quest(name, ...)
    local words = { ... }
    for i = 1, #words do words[i] = words[i]:lower() end
    return { name = name, nameLower = name:lower(), category = "Quest",
             keywordsLower = words }
end

local function Search(Database, rows, query)
    local data = Database.uiSearchData
    for i = 1, #rows do data[i] = rows[i] end
    Database:ResetSearchCache()
    local found = {}
    for _, r in ipairs(Database:SearchUI(query)) do found[r.data] = true end
    for i = #data, 1, -1 do data[i] = nil end
    Database:ResetSearchCache()
    return found
end

local tests = {}

function tests.smQuests_onlyTheMonasterys()
    local D = Fresh()
    local into = Quest("Into The Scarlet Monastery", "scarlet monastery", "sm", "smlib", "smgy")
    local lore = Quest("Test of Lore", "thousand needles", "lib", "library", "smlib")
    local drinks = Quest("Smart Drinks", "the barrens", "wailing caverns", "wc")
    local rockets = Quest("Small Rockets", "moonglade")
    local found = Search(D, { into, lore, drinks, rockets }, "sm quests")
    H.assertTrue(found[into], "named by its place")
    H.assertTrue(found[lore], "a wing joined onto it (smlib)")
    H.assertNil(found[drinks], "a name starting with the letters is no monastery quest")
    H.assertNil(found[rockets])
end

-- Still being typed, the word may be a name's start ("sm" toward "smart").
function tests.theLastWordOpen_namesStillMatch()
    local D = Fresh()
    local into = Quest("Into The Scarlet Monastery", "scarlet monastery", "sm")
    local drinks = Quest("Smart Drinks", "the barrens")
    local found = Search(D, { into, drinks }, "quests sm")
    H.assertTrue(found[into])
    H.assertTrue(found[drinks], "mid-word")
    found = Search(D, { into, drinks }, "quests sm ")
    H.assertNil(found[drinks], "typed whole once the space is")
end

-- No row answers the short name with the rest of the query: the letters
-- were a name's after all ("mech squirrel", Mechanar's "mech").
function tests.noRowAnswersThePlace_theNamesStay()
    local D = Fresh()
    local squirrel = { name = "Mechanical Squirrel", nameLower = "mechanical squirrel", category = "Pet",
                       keywordsLower = { "pet" } }
    local mechanar = { name = "The Mechanar", nameLower = "the mechanar", category = "Dungeon",
                       keywordsLower = { "mechanar", "mech" } }
    local found = Search(D, { squirrel, mechanar }, "mech squirrel")
    H.assertTrue(found[squirrel])
end

-- A place word holding the short name whole answers to it ("hillsbrad
-- foothills" for "hillsbrad", Old Hillsbrad's).
function tests.aPlaceHoldingTheWordWhole_answers()
    local D = Fresh()
    local old = Quest("Escape from Durnholde", "old hillsbrad foothills", "hillsbrad")
    local zone = Quest("Down the Coast", "hillsbrad foothills")
    local found = Search(D, { old, zone }, "hillsbrad quests")
    H.assertTrue(found[old])
    H.assertTrue(found[zone])
end

local pass, fail, failures = H.runSuite("InstanceShorthandRows", tests)
return { pass = pass, fail = fail, failures = failures }
