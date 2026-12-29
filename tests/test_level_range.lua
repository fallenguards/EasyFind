-- Search/LevelPlaces.lua LevelRange: a level range typed in a search
-- narrows the list to the rows whose own level meets it.
local H = require("Harness")

local function Load()
    local env = H.newEnv()
    local ns = H.newNs(env)
    H.loadModule("Search/LevelPlaces.lua", env, ns)
    return ns.LevelRange
end

local tests = {}

function tests.aRangeWordIsTaken_theRestSearched()
    local R = Load()
    local text, low, high = R.Take("wolf 30-35")
    H.assertEq(text, "wolf")
    H.assertEq(low, 30)
    H.assertEq(high, 35)
    text, low = R.Take("30-35 timber  wolf")
    H.assertEq(text, "timber wolf", "anywhere in the text")
    H.assertEq(low, 30)
    text, low = R.Take("wolf 35-30")
    H.assertEq(text, "wolf 35-30", "no range runs down")
    H.assertNil(low)
    H.assertNil(select(2, R.Take("wolf 0-5")), "no level 0")
    H.assertNil(select(2, R.Take("wolf 30-350")), "past any level")
    H.assertNil(select(2, R.Take("mk2-3 wolf")), "a part of a word is no range")
    H.assertNil(select(2, R.Take("wolf")), "nothing to take")
end

function tests.aloneItIsASum_underAScopeARange()
    local R = Load()
    local text, low = R.Take("30-35")
    H.assertEq(text, "30-35", "plain: the calculator's")
    H.assertNil(low)
    text, low = R.Take("30-35", true)
    H.assertEq(text, "", "@quest 30-35: every quest of those levels")
    H.assertEq(low, 30)
end

function tests.rowsStayWhereTheirLevelMeetsTheRange()
    local R = Load()
    local list = {
        { data = { name = "in", level = 32 } }, { data = { name = "under", level = 20 } },
        { data = { name = "spans", levelLow = 28, levelHigh = 31 } }, { data = { name = "over", levelLow = 36, levelHigh = 38 } },
        { data = { name = "none" } }, { data = { name = "scales", level = -1 } }, { data = { name = "edge", level = 35 } },
    }
    R.Keep(list, 30, 35)
    local names = {}
    for i, e in ipairs(list) do names[i] = e.data.name end
    H.assertEq(table.concat(names, ","), "in,spans,edge", "in order; no level, no place")
end

function tests.theSearchTakesItAndKeepsTheRows()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a")
    f:close()
    H.assertTrue(src:find("ns.LevelRange.Take(text, quickFilter ~= nil)", 1, true) ~= nil, "taken from the text")
    H.assertTrue(src:find("ns.LevelRange.Keep(combined, levelLow, levelHigh, levelWord)", 1, true) ~= nil, "kept before the cut")
    H.assertTrue(src:find("if low and (quickFilter or not self:EvaluateCalculatorExpression(text)) then", 1, true) ~= nil,
        "a sum holding a range stays the calculator's")
    local browse = assert(io.open(H.ADDON_ROOT .. "/Search/Filters/QuickFilter.lua", "rb"))
    local walk = browse:read("*a")
    browse:close()
    H.assertTrue(src:find("Filters:BrowseQuickFilter(quickFilter, results, levelLow, levelHigh, levelWord)", 1, true) ~= nil
        and walk:find("listed = ns.LevelRange.Stays(d, levelLow, levelHigh, levelWord)", 1, true) ~= nil,
        "a range alone under a scope lists every row of those levels, past what browse lists")
    H.assertTrue(src:find("mapResults = MapPass(text, rowsOnly, levelLow, levelHigh)", 1, true) ~= nil,
        "the creature search hears the range before its own cut")
end

-- The range comes back as typed too: a name may hold it.
function tests.theRangeAsTyped_comesBackWithIt()
    local R = Load()
    H.assertEq(select(4, R.Take("crowd pummeler 9-60")), "9-60")
    H.assertEq(select(4, R.Take("wolf 030-35")), "030-35", "as typed, not as read")
    H.assertNil(select(4, R.Take("wolf")), "none taken, none handed back")
end

-- A row stays by its level, by a name that holds the range as typed, or
-- as a row that makes a new thing.
function tests.aRowStays_byLevel_byItsName_orAsANewThing()
    local R = Load()
    H.assertTrue(R.Stays({ name = "Timber Wolf", level = 32 }, 30, 35, "30-35"), "its level fits")
    H.assertFalse(R.Stays({ name = "Timber Wolf" }, 30, 35, "30-35"), "no level, and no such name")
    H.assertTrue(R.Stays({ name = "Crowd Pummeler 9-60" }, 9, 60, "9-60"), "the range is in its name")
    H.assertFalse(R.Stays({ name = "Crowd Pummeler 9-60" }, 9, 60, nil), "with no word typed, by level alone")
    H.assertTrue(R.Stays({ name = "New note", createRow = true }, 20, 30, "20-30"), "a row that makes a new thing")
    local list = { { data = { name = "Schematic: 9-60 Battery Pack" } }, { data = { name = "Battery", level = 70 } },
                   { data = { name = "Robot", levelLow = 10, levelHigh = 12 } } }
    R.Keep(list, 9, 60, "9-60")
    local names = {}
    for i, e in ipairs(list) do names[i] = e.data.name end
    H.assertEq(table.concat(names, ","), "Schematic: 9-60 Battery Pack,Robot", "the named one and the one of those levels")
end

local pass, fail, failures = H.runSuite("LevelRange", tests)
return { pass = pass, fail = fail, failures = failures }
