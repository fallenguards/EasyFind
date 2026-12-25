-- A search for a kind of creature (flight master, org repair) takes one
-- row from an extension, standing for all of them (Search/Query.lua
-- MapRow.KindEntry): under the first of those creatures, never above it.
local H = require("Harness")

local function Source()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Load(world)
    local src = Source()
    local s = assert(src:find("local MapRow = {}", 1, true))
    local e = assert(src:find("-- end of the map row identity", s, true))
    local ns = {
        MapSearch = { KindRow = world.make },
        Extensions = { ProviderOf = function(row) return row.category == "pins" and { key = "pins" } or nil end },
        CategoryMap = { IsProviderFilterOff = function(filters, key) return filters[key] == false end },
    }
    local env = setmetatable({ tinsert = table.insert, slower = string.lower, ns = ns,
                               Relevance = function(r) return r.score end }, { __index = _G })
    return assert(load(src:sub(s, e - 1) .. "\nreturn MapRow", "=Query.lua MapRow", "t", env))()
end

local function Creature(name, score, rank)
    return { data = { name = name, category = "npc", mapRank = rank }, score = score }
end

local tests = {}

function tests.theRowSitsUnderTheFirstCreature()
    local asked
    local row = { name = "Pin every Flight Master (3)", category = "pins" }
    local MapRow = Load({ make = function(text) asked = text return row end })
    local rows = { { data = { name = "Flight Map", category = "flightmaster", mapRank = 1 }, score = 900 },
                   Creature("Far", 40, 3), Creature("Near", 40, 2), Creature("Named", 20, 4) }
    local entry = MapRow.KindEntry(rows, "flight master", {})
    H.assertEq(asked, "flight master")
    H.assertTrue(entry.data == row)
    H.assertEq(entry.score, 40, "the first creature's relevance, never above it")
    H.assertEq(row.mapRank, 2.5, "after the first of that relevance in the map's order, before the next")
end

function tests.aCreatureACategoryWordLifted_takesTheRowUpWithIt()
    local row = { name = 'Pin every "repair" in Durotar (8)', category = "pins" }
    local MapRow = Load({ make = function() return row end })
    local lifted = { data = { name = "Smith", category = "npc", mapRank = 4 }, score = 4999, isAlias = true }
    local entry = MapRow.KindEntry({ Creature("Near", 40, 1), lifted, Creature("Far", 40, 2) }, "repair", {})
    H.assertEq(entry.score, 4999, "beside the lifted copy, not down with the rest")
    H.assertEq(row.mapRank, 4.5)
end

function tests.noRow_withoutCreaturesAnExtensionOrItsFilter()
    local row = { name = "Pin every Innkeeper (2)", category = "pins" }
    local MapRow = Load({ make = function() return row end })
    H.assertNil(MapRow.KindEntry({ { data = { name = "Inn", category = "inn" }, score = 900 } }, "inn", {}),
        "no creature row in the list")
    H.assertNil(MapRow.KindEntry({ Creature("Near", 40, 1) }, "inn", { pins = false }), "its filter is off")
    H.assertTrue(MapRow.KindEntry({ Creature("Near", 40, 1) }, "inn", nil) ~= nil)
    H.assertNil(Load({ make = function() return nil end }).KindEntry({ Creature("Near", 40, 1) }, "ann", {}),
        "the extension has no row for these words")
    H.assertNil(Load({}).KindEntry({ Creature("Near", 40, 1) }, "inn", {}), "no extension")
end

function tests.theListTakesItBeforeTheCut()
    local src = Source()
    H.assertTrue(src:find([[
    if mapResults and not quickFilter and not levelLow then
        local kindEntry = MapRow.KindEntry(combined, text, filters)
        if kindEntry then combined[#combined + 1] = kindEntry end
    end
    if levelLow then ns.LevelRange.Keep(combined, levelLow, levelHigh, levelWord) end
    MapRow.DropStoodInFor(combined)
]], 1, true) ~= nil, "with every other source, ahead of the top fifteen")
end

local pass, fail, failures = H.runSuite("KindRow", tests)
return { pass = pass, fail = fail, failures = failures }
