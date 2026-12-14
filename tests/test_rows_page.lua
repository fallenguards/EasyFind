-- An extension's rows as a page in the bar, in the order it hands them
-- (Search/RowsPage.lua, API.ShowRows, MINOR 14): the Questie extension's
-- quests of one name, a chain's parts numbered, which a ranking would
-- reorder (one row a name, 2026-11-24).
local H = require("Harness")

local function Load()
    local env = H.newEnv()
    local ns = H.newNs(env)
    local shown = {}
    ns.Filters.ApplyQuickFilter = function(_, def, text) shown.def, shown.text = def, text end
    ns.Results.ShowHierarchicalResults = function(_, entries) shown.entries = entries end
    H.loadModule("Search/RowsPage.lua", env, ns)
    return ns.RowsPage, shown
end

local function Names(entries)
    local out = {}
    for i, e in ipairs(entries) do out[i] = e.name end
    return table.concat(out, ", ")
end

local function Parts()
    return {
        { name = "Sweet Amber (part 1)", questId = 48, searchCommandDesc = "Done: Level 40, Feralas" },
        { name = "Sweet Amber (part 2)", questId = 49, searchCommandDesc = "In your log: Level 40, Feralas" },
        { name = "Sweet Amber (part 3)", questId = 50, searchCommandDesc = "Needs level 45: Tanaris" },
    }
end

local tests = {}

function tests.theRows_keepTheOrderGiven_theirProvidersOwn()
    local Page, shown = Load()
    local rows = Parts()
    Page:Show("questie", "Sweet Amber", rows)
    H.assertEq(shown.def.token, "@Sweet Amber", "its pill names the title")
    Page:ShowView(shown.def, "")
    H.assertEq(Names(shown.entries), "Sweet Amber (part 1), Sweet Amber (part 2), Sweet Amber (part 3)")
    H.assertTrue(shown.entries[2].data == rows[2], "the provider's own row: its click, tooltip and hint")
    H.assertEq(rows[3].category, "questie", "given the provider's category")
    H.assertEq(rows[3].nameLower, "sweet amber (part 3)")
end

function tests.typing_narrowsByNameOrSubtext()
    local Page, shown = Load()
    Page:Show("questie", "Sweet Amber", Parts())
    Page:ShowView(shown.def, "tanaris")
    H.assertEq(Names(shown.entries), "Sweet Amber (part 3)")
    Page:ShowView(shown.def, "part 2")
    H.assertEq(Names(shown.entries), "Sweet Amber (part 2)")
end

-- A page opened from another (@bis, then a slot's) steps back to it on
-- Backspace (2026-12-01: "removes the entire bis pill instead of back to
-- just bis"); one opened alone clears.
function tests.aPageFromAnother_stepsBackToIt()
    local Page, shown = Load()
    local bis = { key = "bis", token = "@bis" }
    Page:Show("bis", "BiS: Feet", Parts(), bis)
    H.assertTrue(shown.def.parentDef == bis)
    Page:Show("questie", "Sweet Amber", Parts())
    H.assertNil(shown.def.parentDef, "the last page's parent is not kept")
end

-- Headings split a page into sections that fold (BiS slot pages,
-- 2026-12-01: "Currently equipped" vs "Best in Slot (current level)" vs
-- "Best in Slot (look ahead)" "collapsable or something").
local function Slot()
    return {
        { heading = "Currently equipped" },
        { name = "Worn Boots" },
        { heading = "Best in Slot (current level)" },
        { name = "Fiery Boots", searchCommandDesc = "Blackrock Depths" },
        { name = "Swiftwalker Boots", searchCommandDesc = "Quest: Tanaris" },
        { heading = "Best in Slot (look ahead)", folded = true },
        { name = "Boots of the Shifting Sands", searchCommandDesc = "Ahn'Qiraj" },
        { name = "Bloodmail Boots", searchCommandDesc = "Dire Maul" },
    }
end

local function Drawn(entries)
    local out = {}
    for i, e in ipairs(entries) do out[i] = (e.isSectionHeader and "# " or "") .. e.name end
    return table.concat(out, ", ")
end

function tests.headings_splitThePage_aFoldedOneCountsItsRows()
    local Page, shown = Load()
    Page:Show("bis", "Feet", Slot())
    Page:ShowView(shown.def, "")
    H.assertEq(Drawn(shown.entries), "# Currently equipped, Worn Boots, # Best in Slot (current level), "
        .. "Fiery Boots, Swiftwalker Boots, # Best in Slot (look ahead) (2)")
    local head = shown.entries[1]
    H.assertNil(head.data, "a heading is no result: no click, menu, pin or hint")
    H.assertTrue(head.toggle ~= nil, "it folds")
end

function tests.typing_narrowsWithinSections_aHeadingWithNoMatchGoes()
    local Page, shown = Load()
    Page:Show("bis", "Feet", Slot())
    Page:ShowView(shown.def, "quest")
    H.assertEq(Drawn(shown.entries), "# Best in Slot (current level), Swiftwalker Boots")
    Page:ShowView(shown.def, "maul")
    H.assertEq(Drawn(shown.entries), "# Best in Slot (look ahead) (1)", "folded still: its count of matches")
end

function tests.theFold_isThePlayers_keptByPageAndHeading()
    local Page, shown = Load()
    Page:Show("bis", "Feet", Slot())
    Page:ShowView(shown.def, "")
    local ahead = shown.entries[6]
    ahead.toggle(ahead)
    H.assertEq(Drawn(shown.entries), "# Currently equipped, Worn Boots, # Best in Slot (current level), "
        .. "Fiery Boots, Swiftwalker Boots, # Best in Slot (look ahead), Boots of the Shifting Sands, Bloodmail Boots")
    shown.entries[1].toggle(shown.entries[1])
    H.assertEq(shown.entries[1].name, "Currently equipped (1)")
    H.assertTrue(shown.entries[2].isSectionHeader, "its row folded away")
    Page:Show("bis", "Feet", Slot())
    Page:ShowView(shown.def, "")
    H.assertEq(shown.entries[1].name, "Currently equipped (1)", "kept when the page shows again")
    Page:Show("bis", "Hands", Slot())
    Page:ShowView(shown.def, "")
    H.assertEq(shown.entries[1].name, "Currently equipped", "another page's own")
    H.assertEq(shown.entries[#shown.entries].name, "Best in Slot (look ahead) (2)")
end

-- Wired: the search draws it as a page, the API opens it, the toc loads it.
function tests.thePage_isWired()
    local function Read(rel)
        local f = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
        local src = f:read("*a"):gsub("\r\n", "\n")
        f:close()
        return src
    end
    H.assertTrue(Read("Search/Query.lua"):find("if ns.RowsPage then ns.RowsPage:ShowView(quickFilter, text, pageAgain) end", 1, true) ~= nil)
    local api = Read("Core/API.lua")
    local minor = tonumber(api:match("local API = { VERSION = 1, MINOR = (%d+)"))
    H.assertTrue(minor ~= nil and minor >= 14, "ShowRows came with MINOR 14")
    H.assertTrue(api:find("ns.RowsPage:Show(p.category, title, rows, parent)", 1, true) ~= nil)
    H.assertTrue(api:find("local parent = parentKey and Providers.byKey[parentKey]\n    parent = parent and parent.scope", 1, true) ~= nil,
        "the parent's own page")
    H.assertTrue(Read("EasyFind.toc"):find("Search/RowsPage.lua\n", 1, true) ~= nil)
    H.assertTrue(Read("API/README.md"):find("| `ShowRows(key, title, rows, parentKey)` |", 1, true) ~= nil, "documented")
end

local pass, fail, failures = H.runSuite("RowsPage", tests)
return { pass = pass, fail = fail, failures = failures }
