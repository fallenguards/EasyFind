-- A row's kind (API MINOR 20): what an extension's row is when its name
-- does not say it. On the retail rank run of 2026-12-14, "rare" listed 19
-- of HandyNotes' own "Rares" settings and a bag item before the first rare
-- pin (row 58), and "glyph" 32 catalog items before the glyph pins: a
-- keyword scores 100 at most, a bulk row's name start 225. Typed, the kind
-- finds the row as a name starting with it would, never above.
local H = require("Harness")

-- The provider's rows as Populate hands them to the Database.
local function Populated(rows)
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.EasyFind._ns = ns
    env.geterrorhandler = function() return function(e) error(e) end end
    local captured = {}
    ns.Database.AddDynamicProvider = function(_, p) captured.provider = p end
    ns.Database.ReplaceCategoryEntries = function(_, _, list)
        captured.rows = list
        return list ~= nil
    end
    local API = env.EasyFind.API
    API.RegisterExtension({ id = "handynotes", name = "HandyNotes", icon = "Interface\\AddOns\\HN\\map" })
    API.RegisterSearchProvider({ key = "handynotes", label = "HandyNotes", extension = "handynotes",
                                 rows = function() return rows end })
    captured.provider.fn(ns.Database)
    return captured.rows
end

local function Searcher()
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.Database.uiSearchData = {}
    ns.Database.IsLootStatSearchWord = function() return false end
    ns.Database.IsLootSlotSearchWord = function() return false end
    H.loadModule("Shared/SearchText.lua", env, ns)
    return H.loadModule("Database/Search.lua", env, ns)
end

local function BarLess()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local function KindRank(d)", 1, true))
    local e = select(2, assert(src:find("local function FlatNameLess(ra, rb)", s, true)))
    e = select(2, assert(src:find("\nend\n", e, true)))
    local providers = { handynotes = {} }
    local ns = { Extensions = { ProviderOf = function(d) return providers[d.category] end } }
    local env = setmetatable({ ns = ns }, { __index = _G })
    return assert(load(src:sub(s, e) .. "\nreturn FlatNameLess", "=Query.lua", "t", env))()
end

local function Row(name, category, ...)
    local words = { ... }
    return { name = name, nameLower = name:lower(), category = category, keywordsLower = words }
end

-- The bar's first rows for the query, names joined.
local function Top(D, rows, query, n)
    local data = D.uiSearchData
    for i = 1, #rows do data[i] = rows[i] end
    D:ResetSearchCache()
    local found = D:SearchUI(query)
    table.sort(found, BarLess())
    local out = {}
    for i = 1, math.min(n, #found) do out[i] = found[i].data.name end
    for i = #data, 1, -1 do data[i] = nil end
    return table.concat(out, ", ")
end

local tests = {}

function tests.populate_keepsTheKind_andItsSingular()
    local rows = Populated({ { name = "The Molt, Voidstorm", kind = "Skyriding Glyphs" }, { name = "Plain" } })
    H.assertEq(rows[1].kindLower, "skyriding glyphs")
    H.assertEq(rows[1].kindOne, "skyriding glyph", "each word's plural s off")
    H.assertNil(rows[2].kindLower, "a row without one")
end

function tests.rare_listsTheRares_beforeSettingsAndItems()
    local D = Searcher()
    local pins = Populated({
        { name = "Razortalon", kind = "rare", keywords = { "classic and cataclysm", "rare" } },
        { name = "Treasure Chest", keywords = { "legion treasures and rares" } },
    })
    local rows = { Row("Rares", "AddOn Settings", "addon", "setting", "rares", "handynotes"),
                   Row("A Guide to Rare Fish", "Bag", "bag", "item"), pins[1], pins[2] }
    for _, r in ipairs(rows) do r.category = r.category or "handynotes" end
    H.assertEq(Top(D, rows, "rare", 4), "Razortalon, A Guide to Rare Fish, Rares, Treasure Chest",
        "the pin that is a rare first; the treasure whose plugin's title says rares last")
end

function tests.glyph_listsTheGlyphs_beforeCatalogNamesStartingWithIt()
    local D = Searcher()
    local pins = Populated({ { name = "The Molt, Voidstorm", kind = "Skyriding Glyphs",
                               keywords = { "midnight treasures and rares", "skyriding glyphs" } } })
    local item = Row("glyph of jab", "Item")
    item.catalogItem = true
    local rows = { item, pins[1] }
    H.assertEq(Top(D, rows, "glyph", 2), "The Molt, Voidstorm, glyph of jab",
        "a whole later word of its kind over a bulk row's name start")
end

function tests.aKindNeverBeatsTheName()
    local D = Searcher()
    local pins = Populated({ { name = "Gruk", kind = "Rare" } })
    local rows = { Row("Rare", "Achievement"), pins[1] }
    H.assertEq(Top(D, rows, "rare", 2), "Rare, Gruk", "named the word whole: first")
end

local pass, fail, failures = H.runSuite("RowKind", tests)
return { pass = pass, fail = fail, failures = failures }
