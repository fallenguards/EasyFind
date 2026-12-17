-- The bar's map pass gives the frame back in its loops over every place in
-- the world (MapSearch/Search/Scanners.lua GetWorldStaticLocations,
-- Sources.lua AppendWorldStaticLocations and AppendSubzones): the first
-- search of a session ran them in one 30 ms slice (/efd searchwait,
-- 2026-12-14). Paused at every check and resumed, each gives what an
-- unpaused one gives.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Cut(src, from, to)
    local s = assert(src:find(from, 1, true), from)
    local e = assert(src:find(to, s + #from, true), to)
    return src:sub(s, e - 1)
end

local checks, pausing = 0, false
local Utils = { SliceCheckpoint = function()
    checks = checks + 1
    if pausing and coroutine.isyieldable() then coroutine.yield() end
end }

-- fn(...) in a coroutine resumed until it ends, as a sliced run is.
local function Run(pause, fn, ...)
    pausing, checks = pause, 0
    local co = coroutine.create(fn)
    local ok, out = coroutine.resume(co, ...)
    while ok and coroutine.status(co) ~= "dead" do ok, out = coroutine.resume(co) end
    assert(ok, out)
    return out, checks
end

local function Names(list)
    local t = {}
    for i = 1, #list do t[i] = list[i].name .. "@" .. tostring(list[i].mapID) end
    return table.concat(t, "|")
end

local MAPS, PER_MAP = 60, 50
local STATIC = {}
for m = 1, MAPS do
    local list = {}
    for i = 1, PER_MAP do list[i] = { name = "Place " .. m .. "-" .. i, category = "inn", x = 0.5, y = 0.5 } end
    STATIC[1000 + m] = list
end

local function WorldPlaces()
    local env = setmetatable({
        Utils = Utils, STATIC_LOCATIONS = STATIC, tinsert = table.insert,
        GetMapInfo = function(id) return { name = "Map " .. id } end,
        PreparePOI = function(poi) return poi end,
        TitledCreature = function() end,
        MapSearch = { GetFilterBucket = function() return "services" end, GetSubBucket = function() return nil end },
    }, { __index = _G })
    local chunk = "local MapSearch = MapSearch\n"
        .. Cut(Read("MapSearch/Search/Scanners.lua"), "function MapSearch:GetWorldStaticLocations",
            "\nfunction MapSearch:ScanVignettes")
        .. "\nreturn MapSearch"
    local M = assert(load(chunk, "=Scanners.lua world places", "t", env))()
    return function() return M:GetWorldStaticLocations() end, env
end

local function Sorted(list)
    local copy = {}
    for i = 1, #list do copy[i] = list[i] end
    table.sort(copy, function(a, b) return a.name < b.name end)
    return copy
end

local tests = {}

function tests.theWorldsPlaces_areBuiltWithPauses()
    local build, env = WorldPlaces()
    local plain = Run(false, build)
    env.worldStaticLocations = nil
    local paused, n = Run(true, build)
    H.assertEq(#paused, MAPS * PER_MAP)
    H.assertEq(Names(Sorted(paused)), Names(Sorted(plain)), "paused and resumed: the same places")
    H.assertTrue(n >= MAPS, "a check a map: " .. n)
end

local function Appender()
    local env = setmetatable({
        Utils = Utils, EasyFind = { db = {} }, ns = {},
        GetNameLower = function(r) return r.name:lower() end,
    }, { __index = _G })
    local src = Read("MapSearch/Search/Sources.lua")
    local chunk = "local EasyFind, GetNameLower = EasyFind, GetNameLower\n"
        .. Cut(src, "local function AppendSearchCandidate", "local function AppendLocalSearchSources")
        .. Cut(src, "-- Every other zone's places for the bar", "local function MarkGlobalInstanceSeen")
        .. "return AppendWorldStaticLocations"
    env.MapSearch = { OwnFactionOnly = function() return false end, OtherFaction = function() return false end }
    return assert(load(chunk, "=Sources.lua world places", "t", env))()
end

function tests.theWorldsPlaces_areWalkedWithPauses()
    local list = {}
    for i = 1, 3000 do list[i] = { name = "Place " .. i, mapID = 1000 + i % MAPS } end
    local self = { GetWorldStaticLocations = function() return list end }
    local append = Appender()
    local function Walk() local out = {}; append(self, out, {}, 1416); return out end
    local plain = Run(false, Walk)
    local paused, n = Run(true, Walk)
    H.assertEq(Names(paused), Names(plain), "paused and resumed: the same rows, in order")
    H.assertEq(#paused, 3000)
    H.assertTrue(n >= 10, "3,000 places: a check every 256 at most: " .. n)
end

local function Subzones(n)
    local sz = { n = n, map = {}, lower = {}, mask = {} }
    for i = 1, n do sz.map[i], sz.lower[i], sz.mask[i] = 1000 + i % MAPS, "area " .. i, 0 end
    local env = setmetatable({
        Utils = Utils, ns = {}, slower = string.lower, bit = { band = function() return 0 end },
        Search = { LetterMask = function() return 0 end },
        ClearPerQueryResultState = function() end,
    }, { __index = _G })
    local src = Read("MapSearch/Search/Sources.lua")
    local AppendSubzones = assert(load(Cut(src, "-- Whether every subzone is a candidate",
        "\nSearch.AppendAlwaysFindableLocations") .. "\nreturn AppendSubzones", "=Sources.lua AppendSubzones", "t", env))()
    local self = {
        GetSubzones = function() return sz end,
        SubzonePOI = function(_, i) return { name = sz.lower[i], mapID = sz.map[i] } end,
        GetCategoryMatch = function() return nil end,
    }
    return function() local out = {}; AppendSubzones(self, out, {}, nil, "area"); return out end
end

function tests.theWorldsSubzones_areWalkedWithPauses()
    local walk = Subzones(6000)
    local plain = Run(false, walk)
    local paused, n = Run(true, walk)
    H.assertEq(Names(paused), Names(plain), "paused and resumed: the same rows, in order")
    H.assertEq(#paused, 6000)
    H.assertTrue(n >= 10, "6,000 subzones: a check every 512 at most: " .. n)
end

local pass, fail, failures = H.runSuite("MapPassPauses", tests)
return { pass = pass, fail = fail, failures = failures }
