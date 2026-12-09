-- Ranking, phase 1 (the retail and Forever audits, 2026-12-08: a name's last
-- word typed led 5 of 67 and 11 of 64 times; catalog items, other addons'
-- settings, creatures and an extension's catalogs filled the rows above).
-- A whole later word scores over a part of one; a big catalog's row counts
-- for less in the bar unless its whole name was typed.
local H = require("Harness")

local function Scorer()
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.Database.uiSearchData = {}
    ns.Database.IsLootStatSearchWord = function() return false end
    ns.Database.IsLootSlotSearchWord = function() return false end
    H.loadModule("Shared/SearchText.lua", env, ns)
    return H.loadModule("Database/Search.lua", env, ns)
end

local function BarLess(providers)
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local function KindRank(d)", 1, true))
    local e = select(2, assert(src:find("local function FlatNameLess(ra, rb)", s, true)))
    e = select(2, assert(src:find("\nend\n", e, true)))
    local ns = { Extensions = { ProviderOf = function(d) return providers[d.category] end } }
    local env = setmetatable({ ns = ns }, { __index = _G })
    return assert(load(src:sub(s, e) .. "\nreturn FlatNameLess", "=Query.lua", "t", env))()
end

local function Order(less, rows)
    table.sort(rows, less)
    local out = {}
    for i, r in ipairs(rows) do out[i] = r.data.name end
    return table.concat(out, ", ")
end

local tests = {}

function tests.aWholeLaterWord_overAPartOfOne()
    local Database = Scorer()
    H.assertEq(Database:ScoreName("stable master", "master", 6), 300)
    H.assertEq(Database:ScoreName("stable master", "mast", 4), 120, "part of a word")
    H.assertEq(Database:ScoreName("master digger", "master", 6), 500, "a name start stays above")
    H.assertEq(Database:ScoreName("the lich king", "lich king", 9), 300)
    H.assertEq(Database:ScoreName("master", "master", 6), 1000)
end

function tests.aCatalogsRow_countsForLess_unlessItsNameWasTyped()
    local less = BarLess({ questie = { catalog = true }, Note = {} })
    local rows = {
        { score = 500, data = { name = "Master Digger", category = "AddOn Settings" } },
        { score = 300, data = { name = "Stable Master", category = "stablemaster" } },
        { score = 500, data = { name = "Master Riding", category = "Ability" } },
    }
    H.assertEq(Order(less, rows), "Master Riding, Stable Master, Master Digger")
    rows = {
        { score = 1000, data = { name = "Linen Cloth", category = "Item", catalogItem = true } },
        { score = 500, data = { name = "Linen Cloth Bandage", category = "Profession" } },
    }
    H.assertEq(Order(less, rows), "Linen Cloth, Linen Cloth Bandage", "its whole name typed: first")
    rows = {
        { score = 500, data = { name = "Cape of the Trinity", category = "questie" } },
        { score = 300, data = { name = "Miner's Cape", category = "Bag" } },
        { score = 500, data = { name = "Cape notes", category = "Note" } },
    }
    H.assertEq(Order(less, rows), "Cape notes, Miner's Cape, Cape of the Trinity",
        "an extension's catalog counts for less; its own notes do not")
end

local pass, fail, failures = H.runSuite("RankingRelevance", tests)
return { pass = pass, fail = fail, failures = failures }
