-- Map rows put on top of the bar's list (Search/Query.lua MapRow.OnTop): an
-- alias, a category word ("repair") and a learned pick can each name the
-- same place; it shows once, at the highest of their scores, and a learned
-- pick's row is the one Forget this pick acts on.
local H = require("Harness")

local function Source()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Load()
    local src = Source()
    local s = assert(src:find("local MapRow = {}", 1, true))
    local e = assert(src:find("-- end of the map row identity", s, true))
    local env = setmetatable({ tinsert = table.insert, slower = string.lower }, { __index = _G })
    return assert(load(src:sub(s, e - 1) .. "\nreturn MapRow", "=Query.lua MapRow", "t", env))()
end

local function Row(name, mapID)
    return { name = name, nameLower = name:lower(), mapID = mapID, mapSearchResult = true }
end

local tests = {}

function tests.thePlaceTwice_oneRowAtTheHigherScore()
    local MapRow = Load()
    local results, seen = {}, {}
    local boosted = MapRow.OnTop(results, seen, Row("Repair", 2339), 5000)
    local learned = MapRow.OnTop(results, seen, Row("Repair", 2339), 1e8)
    H.assertEq(#results, 1, "one row for the place")
    H.assertEq(learned, boosted, "the pick lifts the row already there")
    H.assertEq(results[1].score, 1e8, "at the learned pick's score")
    H.assertTrue(results[1].isAlias)
end

function tests.aLowerScoreNeverLowersIt()
    local MapRow = Load()
    local results, seen = {}, {}
    MapRow.OnTop(results, seen, Row("Repair", 2339), 9000)
    MapRow.OnTop(results, seen, Row("Repair", 2339), 100)
    H.assertEq(#results, 1)
    H.assertEq(results[1].score, 9000)
end

function tests.otherPlaces_eachTheirOwnRow()
    local MapRow = Load()
    local results, seen = {}, {}
    MapRow.OnTop(results, seen, Row("Repair", 2339), 5000)
    MapRow.OnTop(results, seen, Row("Repair", 85), 4999)
    MapRow.OnTop(results, seen, Row("Inn", 2339), 4998)
    H.assertEq(#results, 3)
end

-- Every path that puts a map row on top goes through it, and the learned
-- pick marks the row it lifted.
function tests.everyPathUsesIt()
    local src = Source()
    H.assertNil(src:find("seenMapRows[MapRow.Key(wrapped)] = true", 1, true), "a map row put on top without OnTop")
    local _, uses = src:gsub("MapRow%.OnTop%(results, seenMapRows, wrapped", "")
    H.assertEq(uses, 3, "the alias's category rows, the alias's place, the learned pick")
    H.assertTrue(src:find("r.data.learnedFrom = learned", 1, true) ~= nil, "Forget this pick on the lifted row")
end

local pass, fail, failures = H.runSuite("MapRowOnTop", tests)
return { pass = pass, fail = fail, failures = failures }
