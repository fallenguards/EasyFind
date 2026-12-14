-- An extension's rows in the map tab are a bucket of their own
-- (MapSearch/Main.lua GetFilterBucket) with a check in the tab's cog menu
-- after NPCs (MapSearch/MapTab.lua PlacedDefs), one per extension under its
-- name as the bar's filter has it: two extensions' "Quests" read as two
-- rows of the same name, and Fishing's two kinds were two rows of their own.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Chunk(path, from, to, ret, env)
    local src = Read(path)
    local s = assert(src:find(from, 1, true), from)
    local e = assert(src:find(to, s, true), to)
    return assert(load(src:sub(s, e - 1) .. "\nreturn " .. ret, "=" .. path, "t", setmetatable(env, { __index = _G })))()
end

local function Place() end
local QUESTIE = { key = "questie", category = "questie", label = "Quests", extension = "questie", place = Place }
local ATT = { key = "attQuests", category = "attQuests", label = "Quests", extension = "att", place = Place }
local FISH = { key = "fishing", category = "fishing", label = "Fish and pools", extension = "fishing", place = Place }
local ZONES = { key = "fishingZones", category = "fishingZones", label = "Fishing zones", extension = "fishing",
                place = Place }
local LIST = { key = "auctionator", category = "auctionator", label = "Shopping lists", extension = "auctionator" }
local PROVIDERS = { QUESTIE, ATT, FISH, ZONES, LIST }

local EXT = { Providers = { byKey = {}, byCategory = {} }, byID = {
    questie = { name = "Questie" }, att = { name = "All The Things" },
    fishing = { name = "Fishing" }, auctionator = { name = "Auctionator" } } }
for _, p in ipairs(PROVIDERS) do EXT.Providers.byKey[p.key], EXT.Providers.byCategory[p.category] = p, p end

local function Bucket()
    return Chunk("MapSearch/Main.lua", "local function GetFilterBucket", "ns.MapSearch.GetFilterBucket =",
        "GetFilterBucket", { ns = { Extensions = EXT }, CATEGORIES = {}, sfind = string.find })
end

local function Passes()
    return Chunk("MapSearch/Main.lua", "local function GetFilterBucket", "ns.MapSearch.PassesFilter =",
        "PassesFilter", { ns = { Extensions = EXT, MapSearch = {} }, CATEGORIES = {}, sfind = string.find })
end

local function Menu(filters)
    local changed = {}
    local placed = Chunk("MapSearch/MapTab.lua", "local function KindRows", "local function MapOptionsDefs",
        "PlacedDefs", { ns = { Extensions = EXT }, Filters = function() return filters end, MENU_CHECK = "check" })
    local defs = {}
    placed(defs, function(key, v) changed[#changed + 1] = key .. "=" .. tostring(v) end)
    return defs, changed
end

local function Labels(defs)
    local out = {}
    for i, d in ipairs(defs) do out[i] = d.label end
    return table.concat(out, ", ")
end

local tests = {}

function tests.anExtensionsRowsAreTheirOwnBucket()
    local bucket = Bucket()
    H.assertEq(bucket({ category = "questie", placeOf = Place }), "questie")
    H.assertEq(bucket({ category = "npc" }), "npcs", "the built-in buckets stay")
    H.assertEq(bucket({ category = "somethingelse" }), "other")
end

function tests.theCogListsEachPlacingExtensionOnceUnderItsName()
    local defs = Menu({})
    H.assertEq(Labels(defs), "All The Things, Fishing, Questie",
        "one row per extension, never two rows both named Quests")
end

function tests.anExtensionWithOneKindIsAPlainCheckOverItsCategory()
    local filters = {}
    local defs, changed = Menu(filters)
    local questie = defs[3]
    H.assertEq(questie.rows, nil, "no flyout for a single kind")
    H.assertTrue(questie.get(), "shown until turned off")
    questie.set(false)
    H.assertEq(filters.questie, false)
    H.assertFalse(questie.get())
    H.assertEq(changed[1], "questie=false", "the tab searches again")
end

function tests.fishingIsOneCheckWithItsKindsInAFlyout()
    local filters = {}
    local defs, changed = Menu(filters)
    local fishing = defs[2]
    H.assertEq(fishing.label, "Fishing")
    local rows = fishing.rows()
    H.assertEq(#rows, 2)
    H.assertEq(rows[1].text, "Fish and pools")
    H.assertEq(rows[2].text, "Fishing zones")
    rows[2].onClick()
    H.assertEq(filters.fishingZones, false, "a kind turns off alone")
    H.assertTrue(filters.fishing == nil, "the other kind stays")
    fishing.set(false)
    H.assertEq(filters["ext.fishing"], false, "the check keys the extension")
    H.assertTrue(fishing.rows()[1].disabled, "its kinds dim while it is off")
    H.assertEq(changed[#changed], "ext.fishing=false")
end

function tests.theExtensionsCheckHidesEveryKindItPlaces()
    local passes = Passes()
    local fish, zone, quest = { category = "fishing" }, { category = "fishingZones" }, { category = "questie" }
    H.assertTrue(passes(fish, {}) and passes(zone, {}) and passes(quest, {}))
    local off = { ["ext.fishing"] = false }
    H.assertFalse(passes(fish, off))
    H.assertFalse(passes(zone, off))
    H.assertTrue(passes(quest, off), "another extension's rows stay")
    H.assertFalse(passes(zone, { fishingZones = false }))
    H.assertTrue(passes(fish, { fishingZones = false }))
end

function tests.theCogMenuCallsIt()
    local src = Read("MapSearch/MapTab.lua")
    local s = assert(src:find("local function MapOptionsDefs", 1, true))
    H.assertTrue(src:find("PlacedDefs(defs, onChanged)", s, true) ~= nil)
end

local pass, fail, failures = H.runSuite("MapPlacedFilter", tests)
return { pass = pass, fail = fail, failures = failures }
