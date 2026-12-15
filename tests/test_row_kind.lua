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

-- The kind is among what the index and the letter gate read: a pin found
-- by its kind alone ("rare" for Razortalon) was a row the full scan listed
-- and the index never offered, and "the" scored a Spirit Healer pin by its
-- kind ("spirithealers") in the scan, never through the index's shortcut
-- for rows holding a word only mid-word (his Forever rows, 2026-12-15).
function tests.theIndexAndTheGate_readTheKind()
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.Database.uiSearchData = {}
    ns.Database.IsLootStatSearchWord = function() return false end
    ns.Database.IsLootSlotSearchWord = function() return false end
    H.loadModule("Shared/SearchText.lua", env, ns)
    local D = H.loadModule("Database/Search.lua", env, ns)
    H.loadModule("Database/SearchIndex.lua", env, ns)
    local function Kinded(name, kind, ...)
        local row = Row(name, "handynotes", ...)
        row.kind, row.kindLower = kind, kind:lower()
        row.kindOne = (row.kindLower:gsub("(%w%w%w)s%f[%W]", "%1"))
        return row
    end
    local razortalon = Kinded("Razortalon", "Rare", "azsuna")
    local healer = Kinded("Spirit Healer", "Spirithealers", "kalimdor")
    -- A packed corpus row: the index reads it through the corpus, and its
    -- kind check must not take the stub's missing kind for text.
    local corpus = { NameLowerOf = function() return "rare spirit tome" end, KeywordsOf = function() return { "book" } end }
    local stub = setmetatable({ _ri = 1 }, { __pcCorpus = corpus,
        __index = { name = "Rare Spirit Tome", nameLower = "rare spirit tome", category = "Item", keywordsLower = { "book" } } })
    local rows = { razortalon, healer, stub, Row("Rare Earth", "Item", "ore"), Row("Breathe", "Ability", "air"),
        Row("The Thunderer", "Item", "mace"), Row("Tea Leaf", "Item"), Row("Tent", "Item"), Row("Teapot", "Item") }
    for i = 1, 40 do rows[#rows + 1] = Row("Thing " .. i, "Item", "other") end
    local data = D.uiSearchData
    for i = 1, #rows do data[i] = rows[i] end
    D:PrimeSearchGate()
    local function Found(q, full)
        D._disableSearchGate = full or nil
        D:ResetSearchCache()
        local out = {}
        for _, r in ipairs(D:SearchUI(q)) do out[r.data] = r.score end
        D._disableSearchGate = nil
        return out
    end
    for _, q in ipairs({ "rare", "rares", "the", "spirithealer", "healers" }) do
        local indexed, full = Found(q), Found(q, true)
        for row, score in pairs(full) do
            H.assertEq(indexed[row], score, ("'%s': %s with the index"):format(q, row.name))
        end
        for row in pairs(indexed) do H.assertNotNil(full[row], ("'%s': %s only indexed"):format(q, row.name)) end
    end
    H.assertNotNil(Found("rare")[razortalon], "the rare pin by its kind")
    H.assertNotNil(Found("the")[healer], "the kind holding the word")
    H.assertNotNil(Found("spirit")[stub], "the packed row by its name")
    -- "rite": the packed row holds its two rarest pairs (ri, it), not the
    -- word, so the index checks its texts, the kind among them.
    H.assertNil(Found("rite")[stub], "checked, and no kind read off a packed row")
    for i = #data, 1, -1 do data[i] = nil end

    H.loadModule("Database/Segments.lua", env, ns)
    local RowText = ns.SearchSegments.RowText
    H.assertTrue(RowText(razortalon) ~= RowText(Row("Razortalon", "handynotes", "azsuna")),
        "a saved copy built without the kind is refused")
end

local pass, fail, failures = H.runSuite("RowKind", tests)
return { pass = pass, fail = fail, failures = failures }
