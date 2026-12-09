-- A provider's pages under its @scope (Search/ScopePages.lua, its pages
-- field, MINOR 15): on @bis, "feet" shows the foot slot's page without
-- another @, Space or Tab from there makes it a pill of its own (BiS
-- extension's ask, 2026-12-01).
local H = require("Harness")

local function Read(rel)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Rows(...)
    local out = {}
    for i, name in ipairs({ ... }) do out[i] = { name = name } end
    return out
end

-- A scope as Core/API.lua dresses one whose provider has pages; the box
-- and the quick filter stubbed.
local function Load()
    local env = H.newEnv()
    local ns = H.newNs(env)
    local st = { rebuilt = 0, text = "", cursor = nil }
    ns.CharacterData = { Fold = function(s) return (s or ""):lower() end }
    ns.Filters.ApplyQuickFilter = function(_, def, text) st.applied, st.rest = def, text return true end
    ns.Filters.GetQuickFilter = function() return st.scope end
    ns.Results.ShowHierarchicalResults = function(_, entries) st.entries = entries end
    H.loadModule("Search/RowsPage.lua", env, ns)
    H.loadModule("Search/ScopePages.lua", env, ns)
    local feet = Rows("Boots of the Shifting Sands", "Fiery Boots")
    local pages = {
        { title = "Feet", words = { "Feet", "boots" }, rows = function() st.rebuilt = st.rebuilt + 1 return feet end },
        { title = "Finger", words = { "Finger", "ring" }, rows = function() return Rows("Band of Accuria") end },
        { title = "Trinket", words = { "Trinket" }, rows = function() return Rows("Blackhand's Breadth") end },
        { title = "Rings set", words = { "rings" }, rows = function() return {} end },
    }
    st.pages, st.feet = pages, feet
    st.scope = {
        key = "bis", token = "@bis", pagesCategory = "bis", pagesGlyph = { tex = 1 },
        pages = function() return st.pages end,
        pageRows = function(page) return page.rows() end,
    }
    st.box = {
        GetText = function() return st.text end,
        GetCursorPosition = function() return st.cursor or #st.text end,
    }
    return ns.ScopePages, st
end

local function Names(entries)
    local out = {}
    for i, e in ipairs(entries) do out[i] = e.name end
    return table.concat(out, ", ")
end

local tests = {}

function tests.aPagesWholeWord_showsThatPage_inItsOrder()
    local Pages, st = Load()
    H.assertTrue(Pages:ShowView(st.scope, "feet"))
    H.assertEq(Names(st.entries), "Boots of the Shifting Sands, Fiery Boots")
    H.assertTrue(st.entries[1].data == st.feet[1], "the provider's own row: its click, tooltip and hint")
    H.assertEq(st.feet[2].category, "bis")
    H.assertNil(st.applied, "no pill until Space or Tab")
    H.assertTrue(Pages:ShowView(st.scope, "Boots"), "any of its words, any case")
end

function tests.aWordAnotherPageGoesOnPast_isNotWhole()
    local Pages, st = Load()
    H.assertEq(Pages:ShowView(st.scope, "ring"), false, "Rings set starts with it too: the search runs")
    local combined = {}
    Pages:Offer(st.scope, "ring", combined)
    H.assertEq(#combined, 2)
    H.assertEq(combined[1].data.name, "Finger")
    H.assertEq(combined[2].data.name, "Rings set")
end

-- The start of a word: those pages over the results, in the provider's
-- order, a click on one opening it as a pill under the scope.
function tests.aWordsStart_offersThePagesOverTheResults()
    local Pages, st = Load()
    H.assertEq(Pages:ShowView(st.scope, "f"), false)
    local combined = { { data = { name = "Feral Boots" }, score = 50 } }
    Pages:Offer(st.scope, "f", combined)
    H.assertEq(#combined, 3)
    local feet, finger = combined[2], combined[3]
    H.assertEq(feet.data.name, "Feet")
    H.assertEq(finger.data.name, "Finger")
    H.assertTrue(feet.score > finger.score and finger.score > 50, "over the results, in order")
    local def = feet.data.quickFilterDef
    H.assertEq(def.token, "@Feet")
    H.assertTrue(def.parentDef == st.scope, "Backspace and the pill step back to @bis")
    H.assertEq(feet.data.searchCommandDesc, "@Feet")
    H.assertTrue(feet.data.glyph == st.scope.pagesGlyph, "the provider's icon")
    local none = {}
    Pages:Offer(st.scope, "", none)
    H.assertEq(#none, 0, "nothing typed: no offers")
end

function tests.spaceAfterTheWord_makesItAPill_theRestTyped()
    local Pages, st = Load()
    st.text = "feet "
    H.assertTrue(Pages:AcceptTyped(st.box))
    H.assertEq(st.applied.token, "@Feet")
    H.assertEq(st.rest, "")
    st.text = "ring lea"
    H.assertTrue(Pages:AcceptTyped(st.box), "a finished word is whole")
    H.assertEq(st.applied.token, "@Finger")
    H.assertEq(st.rest, "lea")
    st.applied, st.text = nil, "fe "
    H.assertEq(Pages:AcceptTyped(st.box), false, "only a whole word")
    st.text = "feet"
    H.assertEq(Pages:AcceptTyped(st.box), false, "not before the space")
    st.scope, st.text = nil, "feet "
    H.assertEq(Pages:AcceptTyped(st.box), false, "only under a scope with pages")
end

function tests.tab_takesTheFirstPageTheWordStarts()
    local Pages, st = Load()
    st.text = "fi"
    H.assertTrue(Pages:AcceptTab(st.box))
    H.assertEq(st.applied.token, "@Finger")
    st.text = "f"
    H.assertTrue(Pages:AcceptTab(st.box))
    H.assertEq(st.applied.token, "@Feet")
    st.text = "fi"
    st.cursor = 1
    H.assertTrue(Pages:AcceptTab(st.box), "to the cursor: a ghost past it is not typed")
    H.assertEq(st.applied.token, "@Feet")
    st.applied, st.text, st.cursor = nil, "", nil
    H.assertEq(Pages:AcceptTab(st.box), false, "nothing typed: Tab as ever")
    st.text = "zz"
    H.assertEq(Pages:AcceptTab(st.box), false)
end

-- "@bis @feet": the word with an @ lists its page and Space opens it, never
-- the word alone (2026-12-09); its start lists the pages; @ alone lists them all.
function tests.theWordWithAnAt_listsItsPage_spaceOpensIt()
    local Pages, st = Load()
    H.assertTrue(Pages:ShowView(st.scope, "@feet"))
    H.assertNil(st.applied, "typed whole: listed, not opened")
    H.assertEq(Names(st.entries), "Feet")
    st.text = "@feet "
    H.assertTrue(Pages:AcceptTyped(st.box))
    H.assertEq(st.applied.token, "@Feet", "Space opens it")
    st.applied = nil
    H.assertTrue(Pages:ShowView(st.scope, "@fi"))
    H.assertNil(st.applied)
    H.assertEq(Names(st.entries), "Finger")
    H.assertTrue(Pages:ShowView(st.scope, "@"))
    H.assertEq(Names(st.entries), "Feet, Finger, Trinket, Rings set")
    H.assertTrue(Pages:ShowView(st.scope, "@zz"))
    H.assertEq(#st.entries, 1, "one line saying nothing matched")
    H.assertTrue(st.entries[1].data.lookupRow)
end

-- One def a page: its pill and Backspace find it again; its rows asked
-- for each time it shows, so they follow the provider's rebuilds.
function tests.aPage_isOneDef_itsRowsAskedEachTime()
    local Pages, st = Load()
    st.text = "@feet "
    Pages:AcceptTyped(st.box)
    local first = st.applied
    st.text = "@boots "
    Pages:AcceptTyped(st.box)
    H.assertTrue(first ~= nil and st.applied == first)
    local before = st.rebuilt
    Pages:ShowView(st.scope, "feet")
    st.feet[#st.feet + 1] = { name = "Swiftwalker Boots" }
    Pages:ShowView(st.scope, "feet")
    H.assertEq(st.rebuilt, before + 2)
    H.assertEq(#st.entries, 3)
end

function tests.aBrokenPage_isPassedOver()
    local Pages, st = Load()
    st.pages[#st.pages + 1] = { title = "Head" }
    st.pages[#st.pages + 1] = "neck"
    local combined = {}
    Pages:Offer(st.scope, "t", combined)
    H.assertEq(#combined, 1)
    H.assertEq(combined[1].data.name, "Trinket")
end

-- Wired: the API dresses the scope, the search asks, the keys accept, the
-- toc loads it, the README says how.
function tests.thePages_areWired()
    local api = Read("Core/API.lua")
    H.assertTrue(api:find('menu = "function", pages = "function",', 1, true) ~= nil)
    H.assertTrue(api:find("local ok, list = Run(p.pages)", 1, true) ~= nil, "its code run safe")
    H.assertTrue(api:find("local ok, rows = Run(page.rows)", 1, true) ~= nil)
    local query = Read("Search/Query.lua")
    H.assertTrue(query:find("if quickFilter and quickFilter.pages and ns.ScopePages:ShowView(quickFilter, text or \"\") then return end", 1, true) ~= nil)
    H.assertTrue(query:find("if quickFilter and quickFilter.pages then ns.ScopePages:Offer(quickFilter, text, combined) end", 1, true) ~= nil)
    local qf = Read("Search/Filters/QuickFilter.lua")
    H.assertTrue(qf:find("ns.ScopePages:AcceptTyped(editBox)", 1, true) ~= nil)
    H.assertTrue(qf:find('key == "TAB" and ns.ScopePages and ns.ScopePages:AcceptTab(editBox)', 1, true) ~= nil)
    H.assertTrue(Read("EasyFind.toc"):find("Search/RowsPage.lua\nSearch/ScopePages.lua\n", 1, true) ~= nil)
    H.assertTrue(Read("API/README.md"):find("| `pages` | function | MINOR 15.", 1, true) ~= nil)
    H.assertTrue(Read("Search/ScopePages.lua"):find("ns.CharacterData.Fold(s)", 1, true) ~= nil, "folded as names are")
end

local pass, fail, failures = H.runSuite("ScopePages", tests)
return { pass = pass, fail = fail, failures = failures }
