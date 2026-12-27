-- A level range and items ("sword 30-35", "@items 30-35"): the catalog
-- keeps the items asking for a level in the range, other item rows stay
-- by what their item asks for, and a row kept so says it.

local H = require("Harness")

local ROOT = H.ADDON_ROOT

local function Source(path)
    local fh = assert(io.open(ROOT .. "/" .. path, "rb"))
    local src = fh:read("*a")
    fh:close()
    return src
end

local function BlobOf(path)
    local src = Source(path)
    local i = assert(src:find("ns.ITEM_SEARCH_BLOB = [[\n", 1, true), "blob start in " .. path)
    local from = i + #"ns.ITEM_SEARCH_BLOB = [[\n"
    local to = assert(src:find("\n]]", from, true), "blob end in " .. path)
    return src:sub(from, to - 1)
end

-- name, id, quality, class, tier, level asked (nil: none).
local function Line(name, id, quality, class, tier, asks)
    local line = ("%s\t%d\t%d\t0\t10\t%d\t%d"):format(name, id, quality, class, tier)
    return asks and (line .. "\t" .. asks) or line
end

local function Blob(lines, lineEnd)
    table.sort(lines)
    return table.concat(lines, "\n") .. (lineEnd and "\n" or "")
end

local function NewCatalog(blob, db)
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.Database.uiSearchData = {}
    ns.Database.IsLootStatSearchWord = function() return false end
    ns.Database.IsLootSlotSearchWord = function() return false end
    H.loadModule("Shared/SearchText.lua", env, ns)
    local Database = H.loadModule("Database/Search.lua", env, ns)
    env.EasyFind._ns = ns
    if db then env.EasyFind.db = db end
    env.C_Item = { GetItemInfoInstant = function() return 1 end }
    env.strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
    ns.ITEM_SEARCH_BLOB = blob
    local ItemSearch = H.loadModule("Apps/Items/ItemSearch.lua", env, ns)
    local function Score(nameLower, ql, qLen) return Database:ScoreTransientName(nameLower, ql, qLen) end
    return ItemSearch, Score
end

local function Names(hits)
    local t = {}
    for i = 1, hits and #hits or 0 do t[i] = hits[i].data.nameLower end
    return table.concat(t, ",")
end

local tests = {}

-- Forty swords no range holds score as the three it does: the best
-- thirty-two of every level would hold none of the three.
function tests.aRange_isTakenInsideTheScan_notFromItsBestFew()
    local lines = {}
    for i = 1, 40 do lines[#lines + 1] = Line(("sword %02d"):format(i), 100 + i, 2, 2, 0, 50) end
    lines[#lines + 1] = Line("sword of dusk", 201, 2, 2, 0, 30)
    lines[#lines + 1] = Line("sword of noon", 202, 2, 2, 0, 35)
    lines[#lines + 1] = Line("sword of rust", 203, 2, 2, 0, 36)
    lines[#lines + 1] = Line("sword of wood", 204, 2, 2, 0)
    local ItemSearch, Score = NewCatalog(Blob(lines))
    H.assertEq(#(ItemSearch:Search("sword", Score) or {}), 32, "no range: the best thirty-two")
    local got = ItemSearch:Search("sword", Score, 30, 35, "30-35")
    H.assertEq(Names(got), "sword of dusk,sword of noon", "the two of those levels; none asked, none in")
    H.assertEq(got[1].data.reqLevel, 30, "the row holds what its item asks for")
    H.assertEq(got[2].data.reqLevel, 35)
    H.assertNil(ItemSearch:Search("sword", Score, 60, 70, "60-70"), "no sword of those levels")
    H.assertEq(#(ItemSearch:Search("sword", Score) or {}), 32, "the next search with no range is whole again")
end

function tests.aNameHoldingTheRange_staysWhateverItAsks()
    local ItemSearch, Score = NewCatalog(Blob({
        Line("crowd pummeler 9-60", 301, 3, 2, 0, 29), Line("crowd pummeler mk2", 302, 3, 2, 0, 70),
        Line("crowd control", 303, 1, 15, 0, 12),
    }))
    H.assertEq(Names(ItemSearch:Search("crowd", Score, 9, 60, "9-60")), "crowd control,crowd pummeler 9-60")
    H.assertEq(Names(ItemSearch:Search("crowd pummeler", Score, 80, 90, "80-90")), "", "neither of those levels nor so named")
end

-- A longer query narrows over the last one's matches: the range still decides.
function tests.typedLetterByLetter_theRangeHolds()
    local lines = {}
    for i = 1, 6 do lines[#lines + 1] = Line("dagger of " .. ("abcdef"):sub(i, i), 400 + i, 2, 2, 0, 28 + i) end
    local ItemSearch, Score = NewCatalog(Blob(lines))
    for k = 3, #"dagger of" do
        H.assertEq(Names(ItemSearch:Search(("dagger of"):sub(1, k), Score, 30, 32, "30-32")),
            "dagger of b,dagger of c,dagger of d", ("dagger of"):sub(1, k))
    end
end

-- The type and tier filters read their own fields with a level after them.
function tests.typeAndTierFilters_readPastTheLevel()
    local lines = {
        Line("ore sample", 501, 1, 7, 1, 30), Line("ore sample", 502, 1, 7, 2, 30), Line("ore sample", 503, 1, 7, 3),
        Line("ore sword", 504, 2, 2, 0, 31), Line("ore vest", 505, 2, 4, 0, 32),
    }
    local db = { catalogTypeFilters = { armor = false }, catalogQualityTier = 2 }
    local ItemSearch, Score = NewCatalog(Blob(lines), db)
    local ids = {}
    for _, hit in ipairs(ItemSearch:Search("ore", Score) or {}) do ids[#ids + 1] = hit.data.itemID end
    table.sort(ids)
    H.assertEq(table.concat(ids, ","), "502,504", "armor off, tier 2 only: with and without a level after the tier")
    ids = {}
    for _, hit in ipairs(ItemSearch:Search("ore", Score, 30, 31, "30-31") or {}) do ids[#ids + 1] = hit.data.itemID end
    table.sort(ids)
    H.assertEq(table.concat(ids, ","), "502,504", "the range and the filters together")
end

-- "@items 2-3": a line ending in a tier of 2 or 3 is no item of level 2 or 3.
function tests.aRangeAlone_listsItsItems_bestQualityFirst()
    for _, lineEnd in ipairs({ true, false }) do
        local ItemSearch = NewCatalog(Blob({
            Line("apprentice staff", 601, 1, 2, 0, 3), Line("bent ring", 602, 3, 4, 0, 2),
            Line("copper ore", 603, 1, 7, 3), Line("dull blade", 604, 3, 2, 0, 3),
            Line("elder wand", 605, 4, 2, 0, 9), Line("faded robe", 606, 1, 4, 2),
            Line("zealot's charm", 607, 2, 4, 0, 3),
        }, lineEnd))
        local got = ItemSearch:Levels(2, 3)
        H.assertEq(Names(got), "bent ring,dull blade,zealot's charm,apprentice staff",
            "quality, then the lower level; the tier lines and level 9 out" .. (lineEnd and "" or " (no last line end)"))
        H.assertTrue(got[1].score < 0 and got[1].score > got[4].score, "under every other row, in their order")
        H.assertNil(ItemSearch:Levels(50, 60), "none of those levels")
    end
end

function tests.aRangeAlone_keepsItsBestHundred_andTheTypeFilter()
    local lines = {}
    for i = 1, 150 do lines[#lines + 1] = Line(("ring %03d"):format(i), 1000 + i, i <= 20 and 4 or 2, 4, 0, 30) end
    for i = 1, 10 do lines[#lines + 1] = Line(("axe %03d"):format(i), 2000 + i, 3, 2, 0, 31) end
    local ItemSearch = NewCatalog(Blob(lines, true))
    local got = ItemSearch:Levels(30, 31)
    H.assertEq(#got, 100)
    H.assertEq(got[1].data.quality, 4, "the epics first")
    H.assertEq(got[21].data.nameLower, "axe 001", "then the rares")
    local weapons = NewCatalog(Blob(lines, true), { catalogTypeFilters = { armor = false } })
    H.assertEq(#weapons:Levels(30, 31), 10, "armor off: the axes alone")
end

-- Every shipped line: seven fields, or an eighth that is a level a tooltip
-- names (the client's own number, a few past any level a player reaches).
function tests.shippedCatalogs_holdTheLevelAsAnEighthField()
    local asked = {}
    for _, path in ipairs({ "Apps/Items/Data.lua", "Apps/Items/Data_Forever.lua", "Apps/Items/Data_Era.lua",
                            "Apps/Items/Data_TBC.lua", "Apps/Items/Data_Mists.lua" }) do
        local n, leveled, byID = 0, 0, {}
        for line in BlobOf(path):gmatch("[^\n]+") do
            n = n + 1
            local _, tabs = line:gsub("\t", "")
            if tabs == 7 then
                local id, field = line:match("^[^\t]+\t(%d+)\t.*\t(%d+)$")
                local level = tonumber(field)
                -- As the scan for a level writes it: no leading zero.
                if not (level and level >= 2 and tostring(level) == field) then
                    H.assertTrue(false, ("%s line %d: an eighth field that is no level: %q"):format(path, n, line))
                    return
                end
                leveled = leveled + 1
                byID[tonumber(id)] = level
            elseif tabs ~= 6 then
                H.assertTrue(false, ("%s line %d: %d fields"):format(path, n, tabs + 1))
                return
            end
        end
        H.assertTrue(leveled > n / 3, path .. ": a third or more of its items ask for a level")
        asked[path] = byID
    end
    local era = asked["Apps/Items/Data_Era.lua"]
    H.assertEq(era[8218], 40, "Thick Leather Ammo Pouch")
    H.assertNil(era[4304], "Thick Leather asks for none")
    H.assertEq(asked["Apps/Items/Data_Forever.lua"][8218], 40)
    H.assertEq(asked["Apps/Items/Data_TBC.lua"][8218], 40)
end

local function Range(env)
    env = env or H.newEnv()
    local ns = H.newNs(env)
    H.loadModule("Search/LevelPlaces.lua", env, ns)
    return ns.LevelRange, ns
end

function tests.itemRows_stayByWhatTheirItemAsks()
    local env = H.newEnv()
    local asked = 0
    env.C_Item = env.C_Item or {}
    env.C_Item.GetItemInfo = function(itemID)
        asked = asked + 1
        if itemID == 11 then return "Worn Axe", nil, 1, 20, 32 end
        if itemID == 12 then return "Old Hat", nil, 1, 5, 0 end
        return nil
    end
    local R, ns = Range(env)
    ns.Upgrades = { Gear = function(itemID)
        if itemID == 21 then return 40, 34 end
        if itemID == 22 then return 40, 0 end
        return nil
    end }
    H.assertEq(R.Asks({ itemID = 5, catalogItem = true, category = "Item", reqLevel = 31 }), 31, "the catalog's own")
    H.assertEq(asked, 0, "never asked of the client")
    H.assertEq(R.Asks({ itemID = 11, category = "Bag" }), 32, "a bag row: the client's")
    H.assertNil(R.Asks({ itemID = 12, category = "Bank" }), "asks for none")
    H.assertNil(R.Asks({ itemID = 13, category = "Warband" }), "not known to the client yet")
    asked = 0
    H.assertEq(R.Asks({ itemID = 21, category = "Loot" }), 34, "a drop: its shipped facts")
    H.assertNil(R.Asks({ itemID = 22, category = "Loot" }), "a drop that asks for none")
    H.assertNil(R.Asks({ itemID = 23, category = "Loot" }), "a drop with no facts")
    H.assertEq(asked, 0, "a drop never asks the client: a list of drops would ask for each")
    H.assertNil(R.Asks({ itemID = 11, category = "Recipe" }), "no item row")
    H.assertNil(R.Asks({ name = "Timber Wolf", category = "npc" }))
    H.assertTrue(R.Fits({ itemID = 11, category = "Bag" }, 30, 35))
    H.assertFalse(R.Fits({ itemID = 11, category = "Bag" }, 33, 35))
    H.assertTrue(R.Fits({ itemID = 11, category = "Bag", level = 34 }, 33, 35), "a row's own level comes first")
end

function tests.aRowKeptByItsItemsLevel_saysIt_untilASearchWithNoRange()
    local env = H.newEnv()
    env.ITEM_MIN_LEVEL = "Requires Level %d"
    local R = Range(env)
    local sword = { name = "sword of dusk", itemID = 201, catalogItem = true, category = "Item", reqLevel = 30 }
    local wolf = { name = "Timber Wolf", levelLow = 30, levelHigh = 31 }
    local named = { name = "Schematic: 30-35 Battery", itemID = 9, catalogItem = true, category = "Item" }
    local offer = { name = "Search all items", category = "Item", turnOnFilter = "catalog" }
    local list = { { data = sword }, { data = wolf }, { data = named }, { data = offer },
                   { data = { name = "sword of rust", itemID = 203, catalogItem = true, category = "Item", reqLevel = 36 } } }
    R.Keep(list, 30, 35, "30-35")
    H.assertEq(#list, 4, "the item of those levels, the creature, the name holding the range, the offer row")
    H.assertEq(R.Note(sword), "Requires Level 30")
    H.assertNil(R.Note(wolf), "a creature says its own level")
    H.assertNil(R.Note(named), "kept by its name: it asks for none")
    H.assertNil(R.Note(offer))
    R.Forget()
    H.assertNil(R.Note(sword), "a search with no range: nothing said")
end

function tests.theSubtextCarriesTheNote()
    local env = H.newEnv()
    env._G = env
    env.ITEM_MIN_LEVEL = "Requires Level %d"
    local ns = H.newNs(env)
    ns.Utils.sformat = ns.Utils.sformat or string.format
    H.loadModule("Search/LevelPlaces.lua", env, ns)
    H.loadModule("Search/Results/RowText.lua", env, ns)
    local sword = { name = "sword of dusk", itemID = 201, catalogItem = true, category = "Item", reqLevel = 30 }
    H.assertEq(ns.ResultText:GetShownSubtext(sword), "Item", "no range typed")
    ns.LevelRange.Keep({ { data = sword } }, 30, 35, "30-35")
    H.assertEq(ns.ResultText:GetShownSubtext(sword), "Item, Requires Level 30")
end

local function SortedNames(hits)
    local t = {}
    for i = 1, hits and #hits or 0 do t[i] = hits[i].data.nameLower end
    table.sort(t)
    return table.concat(t, ",")
end

-- Three hundred broadswords of another level sort before the two of
-- these: the cap on a word found inside another counts the range's own.
function tests.aWordInsideAnother_isFoundPastTheCap_scannedOrNarrowed()
    local lines = {}
    for i = 1, 300 do lines[#lines + 1] = Line(("broadsword %03d"):format(i), 1000 + i, 2, 2, 0, 50) end
    lines[#lines + 1] = Line("moonsteel broadsword", 2001, 2, 2, 0, 31)
    lines[#lines + 1] = Line("wanderer's broadsword", 2002, 2, 2, 0, 35)
    local blob = Blob(lines)
    local want = "moonsteel broadsword,wanderer's broadsword"
    local ItemSearch, Score = NewCatalog(blob)
    H.assertEq(SortedNames(ItemSearch:Search("sword", Score, 30, 35, "30-35")), want, "one scan of the list")
    local Typed, TypedScore = NewCatalog(blob)
    Typed:Search("swo", TypedScore, 30, 35, "30-35")
    H.assertEq(SortedNames(Typed:Search("swor", TypedScore, 30, 35, "30-35")), want, "a letter more: the last scan's places")
    local NoRange, NoRangeScore = NewCatalog(blob)
    H.assertEq(#(NoRange:Search("sword", NoRangeScore) or {}), 32, "no range: the cap as it was")
end

function tests.underARange_anItemsWeakNameMatch_leadsAKeywordMatch()
    local R = Range()
    local ItemSearch, Score = NewCatalog(Blob({ Line("broadsword", 2520, 1, 2, 0, 31), Line("narpas sword", 217497, 3, 2, 0, 34) }))
    local got = ItemSearch:Search("sword", Score, 30, 35, "30-35")
    H.assertEq(got[1].data.nameLower, "narpas sword")
    H.assertEq(got[1].score, 300, "a whole word of the name")
    H.assertEq(got[2].score, 30, "the word inside another")
    H.assertEq(R.NameScore(got[1].score), 300, "a whole word stays where it was")
    local lifted = R.NameScore(got[2].score)
    H.assertTrue(lifted > 200 and lifted < 300, "over every keyword match, under a whole word")
    H.assertTrue(lifted < R.NameScore(120), "the stronger of two weak matches stays ahead")
    H.assertEq(R.NameScore(500), 500)
    H.assertEq(R.NameScore(-1444), -1444, "a range alone: its list stays under every row")
end

function tests.theSearchHandsTheCatalogItsRange()
    local src = Source("Search/Query.lua")
    H.assertTrue(src:find("itemHits = ns.ItemSearch:Search(cut or text, ScoreCatalogName, levelLow, levelHigh, levelWord)",
        1, true) ~= nil, "a name and a range: picked inside the scan")
    H.assertTrue(src:find("itemHits = ns.ItemSearch:Levels(levelLow, levelHigh)", 1, true) ~= nil, "a range alone")
    H.assertTrue(src:find("twin.data.reqLevel = hitData.reqLevel", 1, true) ~= nil,
        "a row standing in for a catalog item takes its level")
    H.assertTrue(src:find("if not levelLow then ns.LevelRange.Forget() end", 1, true) ~= nil,
        "a search with no range forgets the last one's notes")
    H.assertTrue(src:find("if levelLow then hit.score = ns.LevelRange.NameScore(hit.score) end", 1, true) ~= nil,
        "under a range a catalog item's weak name match leads the keyword matches")
end

local pass, fail, failures = H.runSuite("ItemLevels", tests)
return { pass = pass, fail = fail, failures = failures }
