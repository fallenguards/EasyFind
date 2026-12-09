-- The map tab's search of several words matches each word as the bar does
-- (2026-12-09: "undercity ah" listed a quest, The Jeremiah Blues, and no
-- auction house on the map, while the bar led with Undercity's): a word
-- starts a word of the name, keyword or zone, never sits inside one, and a
-- word naming a kind ("ah") matches places of that kind.
local H = require("Harness")

local UNDERCITY, ORGRIMMAR = 1458, 1454
local ANCESTORS = { [UNDERCITY] = { "undercity", "eastern kingdoms" }, [ORGRIMMAR] = { "orgrimmar", "kalimdor" } }

local function Load()
    local f = assert(io.open(H.ADDON_ROOT .. "/MapSearch/MapTab.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local function StartsWord(s, t)", 1, true))
    local def = assert(src:find("local function POIMatchesToken(poi, t, kind)", s, true))
    local e = select(2, assert(src:find("\nend\n", def, true)))
    local env = setmetatable({
        ns = { ProviderLists = { LevelMatch = function() return nil end } },
        GetAncestorNames = function(mapID) return ANCESTORS[mapID] or {} end,
        ExpandZoneAbbrev = function(t) return t == "uc" and "undercity" or nil end,
    }, { __index = _G })
    return assert(load(src:sub(s, e) .. "\nreturn POIMatchesToken", "=MapTab.lua", "t", env))()
end

local AH = { name = "Auction House", category = "auctionhouse", mapID = UNDERCITY }
local QUEST = { name = "The Jeremiah Blues", category = "quest", mapID = UNDERCITY }

local tests = {}

function tests.undercityAh_isTheAuctionHouse_notAQuestNamedJeremiah()
    local Match = Load()
    H.assertTrue(Match(AH, "undercity") and Match(AH, "ah", "auctionhouse"), "the auction house: both words")
    H.assertFalse(Match(QUEST, "ah", "auctionhouse"), "\"ah\" inside Jeremiah is no match")
    H.assertTrue(Match(QUEST, "undercity"), "the quest is still Undercity's")
end

function tests.aWordStarts_aWordOfTheName()
    local Match = Load()
    H.assertTrue(Match(QUEST, "jerem"), "the start of a word")
    H.assertTrue(Match(QUEST, "blu"), "a later word's start")
    H.assertFalse(Match(QUEST, "miah"), "inside a word")
    H.assertTrue(Match({ name = "Valley of Strength", mapID = ORGRIMMAR }, "org"), "a zone's start")
    H.assertTrue(Match(AH, "uc"), "a zone's short form")
end

-- The whole text first, as the bar reads it: "undercity ah" is the auction
-- house in Undercity, though the per-word sets hold only the auction houses'
-- nearest (Orgrimmar's) and Undercity's quests.
function tests.theWholeText_leads_asTheBarReadsIt()
    local f = assert(io.open(H.ADDON_ROOT .. "/MapSearch/MapTab.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local function StartsWord(s, t)", 1, true))
    local def = assert(src:find("local function BuildMultiTokenResults(tokens, isGlobal, text)", s, true))
    local e = select(2, assert(src:find("\nend\n", def, true)))
    local ahUndercity = { name = "Auction House", category = "auctionhouse", mapID = UNDERCITY, x = 0.6 }
    local ahOrgrimmar = { name = "Auction House", category = "auctionhouse", mapID = ORGRIMMAR, x = 0.5 }
    local byText = { ["undercity ah"] = { ahUndercity }, undercity = { QUEST }, ah = { ahOrgrimmar } }
    local env = setmetatable({
        ns = { ProviderLists = { LevelMatch = function() return nil end },
               MapSearch = { BuildResults = function(_, text) return byText[text] or {} end,
                             GetCategoryMatch = function(_, t) return t == "ah" and "auctionhouse" or nil end } },
        SEARCH_SCRATCH = { seenKeys = {}, multiTokenCandidates = {} },
        wipe = function(t) for k in pairs(t) do t[k] = nil end return t end,
        GetAncestorNames = function(mapID) return ANCESTORS[mapID] or {} end,
        ExpandZoneAbbrev = function() return nil end,
    }, { __index = _G })
    local Build = assert(load(src:sub(s, e) .. "\nreturn BuildMultiTokenResults", "=MapTab.lua", "t", env))()
    local out = Build({ "undercity", "ah" }, true, "undercity ah")
    H.assertEq(#out, 1, "one row")
    H.assertEq(out[1], ahUndercity, "Undercity's auction house")
end

local pass, fail, failures = H.runSuite("MapMultiword", tests)
return { pass = pass, fail = fail, failures = failures }
