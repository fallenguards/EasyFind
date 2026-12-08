-- A kind of place asked for (a trainer, an inn): the rows of the kind on the
-- player's continent lead, nearest first, ahead of a better name match far
-- off. A retail player's city trainer lost to another city's: "Sometimes I
-- look for a trainer that is definitely in the city I'm in and it will target
-- one in another major city" (CurseForge, 2026-12-08). Offline sweep of every
-- capital and profession query: 215 of 792 led elsewhere before, 7 after.
local H = require("Harness")

local FAR = math.huge

local function Load()
    local f = assert(io.open(H.ADDON_ROOT .. "/MapSearch/Search/Results.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local function POIResultLess(a, b)", 1, true))
    local e = select(2, assert(src:find("\nfunction MapSearch.NearestKindFirst(results, dist)", s, true)))
    e = select(2, assert(src:find("\nend\n", e, true)))
    local env = setmetatable({ nearOf = {}, FAR = FAR, MapSearch = {}, tsort = table.sort,
                               wipe = function(t) for k in pairs(t) do t[k] = nil end end }, { __index = _G })
    assert(load(src:sub(s, e), "=Results.lua", "t", env))()
    return env.MapSearch.NearestKindFirst, src
end

local function Names(list)
    local out = {}
    for i, r in ipairs(list) do out[i] = r.name end
    return table.concat(out, ", ")
end

local tests = {}

function tests.theCitysTrainer_beforeABetterNameFarOff()
    local Nearest = Load()
    local shatt = { name = "Tailoring", score = 1000 }
    local mine = { name = "Tailoring Trainer", score = 500 }
    local other = { name = "Tailoring Trainer (Stormwind)", score = 500 }
    local list = { shatt, mine, other }
    Nearest(list, { [shatt] = FAR, [mine] = 40 ^ 2, [other] = 900 ^ 2 })
    H.assertEq(Names(list), "Tailoring Trainer, Tailoring Trainer (Stormwind), Tailoring")
end

function tests.aWeakMatchNear_staysBehind()
    local Nearest = Load()
    local best = { name = "Mining Trainer", score = 1000 }
    local weak = { name = "Mine Cart", score = 120 }
    local list = { best, weak }
    Nearest(list, { [best] = 800 ^ 2, [weak] = 5 ^ 2 })
    H.assertEq(Names(list), "Mining Trainer, Mine Cart", "under half the best score: not of the kind")
end

function tests.nothingOnTheContinent_orderKept()
    local Nearest = Load()
    local a, b = { name = "A", score = 1000 }, { name = "B", score = 900 }
    local list = { a, b }
    Nearest(list, { [a] = FAR, [b] = FAR })
    H.assertEq(Names(list), "A, B")
end

function tests.movedRows_andTheBestScore_returned()
    local Nearest = Load()
    local far = { name = "Tailoring", score = 1000 }
    local near = { name = "Tailoring Trainer", score = 500 }
    local list = { far, near }
    local n, top = Nearest(list, { [far] = FAR, [near] = 30 ^ 2 })
    H.assertEq(n, 1)
    H.assertEq(top, 1000, "the score the moved rows carry into the bar")
end

-- Only a kind query is reordered; the bar, which sorts by score first, gets
-- the moved rows at the best score so the map's order holds there too.
function tests.onlyAKindQuery_andTheBarKeepsTheOrder()
    local _, src = Load()
    H.assertTrue(src:find("if self:IsKindQuery(query) then liftN, liftTop = MapSearch.NearestKindFirst(results, nearOf) end",
        1, true) ~= nil)
    H.assertTrue(src:find("out.score = ri <= liftN and mmax(r.score or 50, liftTop) or r.score or 50", 1, true) ~= nil)
end

local pass, fail, failures = H.runSuite("KindNearest", tests)
return { pass = pass, fail = fail, failures = failures }
