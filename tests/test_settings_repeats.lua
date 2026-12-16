-- The bar's order (Search/Query.lua MarkSettingsRepeats, FlatNameLess):
-- other addons' settings that repeat an earlier one's name list after every
-- other row, the first kept in its place; nothing else moves.
local H = require("Harness")

local function Bar()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local function KindRank(d)", 1, true))
    local e = select(2, assert(src:find("local function MarkSettingsRepeats(combined)", s, true)))
    e = select(2, assert(src:find("\nend\n", e, true)))
    local env = setmetatable({
        ns = { Extensions = { ProviderOf = function() return nil end } },
        C_Map = { GetBestMapForUnit = function() return nil end },
        GetTime = function() return 1 end,
        wipe = function(t) for k in pairs(t) do t[k] = nil end return t end,
    }, { __index = _G })
    return assert(load(src:sub(s, e) .. "\nreturn FlatNameLess, MarkSettingsRepeats", "=Query.lua", "t", env))()
end

local function Row(name, category, score, extra)
    local d = { name = name, category = category }
    for k, v in pairs(extra or {}) do d[k] = v end
    return { score = score, data = d }
end

-- Marked, then sorted as the bar sorts; names with a plugin tag where given.
local function Order(rows)
    local less, mark = Bar()
    mark(rows)
    table.sort(rows, less)
    local out = {}
    for i, r in ipairs(rows) do out[i] = r.data.tag or r.data.name end
    return table.concat(out, ", ")
end

local tests = {}

function tests.repeatedSettings_listAfterEverythingElse_theFirstKept()
    local rows = {}
    for i = 1, 4 do rows[#rows + 1] = Row("Rares", "AddOn Settings", 1000, { tag = "Rares " .. i }) end
    rows[#rows + 1] = Row("Boros", "handynotes", 500)
    rows[#rows + 1] = Row("Snark", "handynotes", 400)
    rows[#rows + 1] = Row("Rare Spawn Alert", "Game Settings", 300)
    local order = Order(rows)
    H.assertEq(order:match("^[^,]+"):match("^Rares %d$") ~= nil, true, "one Rares first: " .. order)
    H.assertTrue(order:find("Rares %d, Boros, Snark, Rare Spawn Alert, Rares %d, Rares %d, Rares %d$") ~= nil,
        "the other three last: " .. order)
end

function tests.settingsOfDifferentNames_keepTheirPlaces()
    local rows = { Row("Rares", "AddOn Settings", 1000), Row("Treasures", "AddOn Settings", 1000),
                   Row("Boros", "handynotes", 500) }
    H.assertEq(Order(rows), "Rares, Treasures, Boros")
end

function tests.otherRowsSharingAName_neverMove()
    local function Rows()
        return { Row("Bold Dirk", "Loot", 800, { tag = "Dirk A" }), Row("Bold Dirk", "Loot", 800, { tag = "Dirk B" }),
                 Row("Treasure Chest", "handynotes", 700, { tag = "Chest A" }),
                 Row("Treasure Chest", "handynotes", 700, { tag = "Chest B" }), Row("Dirk Sharpener", "Toy", 300) }
    end
    local less = Bar()
    local plain = Rows()
    table.sort(plain, less)
    local out = {}
    for i, r in ipairs(plain) do out[i] = r.data.tag or r.data.name end
    H.assertEq(Order(Rows()), table.concat(out, ", "), "the same order as with no settings rows marked")
end

-- The first is the one the bar orders first, wherever it came in the list.
function tests.theFirstKept_isTheBestOrderedCopy()
    local rows = { Row("Show", "AddOn Settings", 300, { tag = "weak" }), Row("Shovel", "Toy", 400),
                   Row("Show", "AddOn Settings", 900, { tag = "strong" }) }
    H.assertEq(Order(rows), "strong, Shovel, weak")
end

function tests.eachSearch_marksAfresh()
    local less, mark = Bar()
    local first = { Row("Rares", "AddOn Settings", 1000, { tag = "a" }), Row("Rares", "AddOn Settings", 1000, { tag = "b" }) }
    mark(first)
    local later = { first[2], Row("Boros", "handynotes", 500) }
    mark(later)
    table.sort(later, less)
    H.assertEq(later[1].data.tag, "b", "alone in this search, nothing repeats it")
end

local pass, fail, failures = H.runSuite("SettingsRepeats", tests)
return { pass = pass, fail = fail, failures = failures }
