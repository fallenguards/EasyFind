-- A provider's pages under its @scope (Search/ScopePages.lua, its pages
-- field, MINOR 15): on @bis, "@feet" lists the foot slot's page and Tab
-- makes it a pill of its own (BiS extension's ask, 2026-12-01). A page's
-- word and nothing more shows its rows with no pill, under the scope or
-- after its word typed plain ("bis neck", 2026-12-11); any other text is a
-- search: an item's name may start with a page's word. Space is a space
-- (2026-12-09).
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
    local st = { rebuilt = 0, text = "", cursor = nil, ns = ns }
    ns.CharacterData = { Fold = function(s) return (s or ""):lower() end }
    ns.Filters.ApplyQuickFilter = function(_, def, text) st.applied, st.rest = def, text return true end
    ns.Filters.GetQuickFilter = function() return st.scope end
    ns.Results.ShowHierarchicalResults = function(_, entries, keep) st.entries, st.keep = entries, keep end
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

-- "feet" on @bis: the foot page's rows in its order, no pill made.
function tests.aPagesWordAlone_showsItsRows_noPill()
    local Pages, st = Load()
    for _, word in ipairs({ "feet", "Boots", " feet " }) do
        st.entries = nil
        H.assertTrue(Pages:ShowView(st.scope, word), word .. ": its page")
        H.assertEq(Names(st.entries), "Boots of the Shifting Sands, Fiery Boots")
    end
    H.assertTrue(Pages:ShowView(st.scope, "ring"))
    H.assertEq(Names(st.entries), "Band of Accuria", "the page it names, before Rings set it starts")
    H.assertNil(st.applied, "shown, never opened as a pill")
end

-- A ranking still taking in verdicts was drawn again from the top at each
-- one, throwing a scrolled list back up (2026-12-11): the same text and
-- pill again is a redraw in place.
function tests.thePageAgain_isRedrawnWhereItStands()
    local Pages, st = Load()
    st.ns.Filters.quickFilterByAlias = { bis = st.scope }
    H.assertTrue(Pages:ShowView(st.scope, "feet"))
    H.assertNil(st.keep, "a first draw starts at the top")
    H.assertTrue(Pages:ShowView(st.scope, "feet", true))
    H.assertEq(st.keep, true)
    H.assertTrue(Pages:ShowPlain("bis feet", true))
    H.assertEq(st.keep, true)
    H.assertTrue(Pages:ShowPlain("bis feet"))
    H.assertNil(st.keep)
    local query = Read("Search/Query.lua")
    H.assertTrue(query:find("ns.RowsPage:ShowView(quickFilter, text, pageAgain)", 1, true) ~= nil, "a page's pill")
    H.assertTrue(query:find('ns.ScopePages:ShowView(quickFilter, text or "", pageAgain)', 1, true) ~= nil, "a page by its word")
    H.assertTrue(query:find("ns.ScopePages:ShowPlain(text, pageAgain)", 1, true) ~= nil, "typed plain")
    H.assertTrue(query:find("SCRATCH.pageText, SCRATCH.pageFilter = nil, nil", 1, true) ~= nil, "any other draw forgets it")
end

-- One more letter and it is a search: a name may start with a page's word.
function tests.anyOtherText_isASearch()
    local Pages, st = Load()
    for _, text in ipairs({ "f", "fee", "feets", "boots of", "ring o", "feet boots", "" }) do
        H.assertEq(Pages:ShowView(st.scope, text), false, "'" .. text .. "': the search runs")
    end
    st.text = "fe"
    H.assertEq(Pages:AcceptTab(st.box), false, "Tab after a plain word: the toolbar's")
    H.assertNil(st.applied)
    H.assertNil(Pages.Offer, "no pages over the results either")
    H.assertNil(Pages.AcceptTyped, "Space is a space")
end

-- "bis neck" typed with no pill showed keyword matches, a pair of shoes
-- among them (2026-12-11): the scope's word and a page's is that page.
function tests.theScopesWordTypedPlain_andAPagesWord_isThatPage()
    local Pages, st = Load()
    st.ns.Filters.quickFilterByAlias = { bis = st.scope, mount = { key = "mount" } }
    for _, text in ipairs({ "bis feet", "feet bis", "BIS Boots", "bis  feet" }) do
        st.entries = nil
        H.assertTrue(Pages:ShowPlain(text), text .. ": the foot page")
        H.assertEq(Names(st.entries), "Boots of the Shifting Sands, Fiery Boots")
    end
    H.assertNil(st.applied, "no pill made")
    for _, text in ipairs({ "bis", "bis fee", "bis feet of", "feet", "gear feet", "mount feet", "bis @feet" }) do
        H.assertEq(Pages:ShowPlain(text), false, "'" .. text .. "': the search runs")
    end
    st.ns.Filters.quickFilterByAlias = nil
    H.assertEq(Pages:ShowPlain("bis feet"), false, "no scopes yet")
end

-- "@f": the pages it starts, in the provider's order, each opening as a
-- pill under the scope.
function tests.anAtWordsStart_listsThePagesItStarts()
    local Pages, st = Load()
    H.assertTrue(Pages:ShowView(st.scope, "@f"))
    H.assertEq(Names(st.entries), "Feet, Finger")
    local feet = st.entries[1].data
    local def = feet.quickFilterDef
    H.assertEq(def.token, "@Feet")
    H.assertTrue(def.parentDef == st.scope, "Backspace and the pill step back to @bis")
    H.assertEq(feet.searchCommandDesc, "@Feet")
    H.assertTrue(feet.glyph == st.scope.pagesGlyph, "the provider's icon")
    H.assertTrue(Pages:ShowView(st.scope, "@ring"))
    H.assertEq(Names(st.entries), "Finger, Rings set", "a word another page goes on past")
end

-- "@bis @feet": the word with an @ lists its page and Tab opens it, never
-- the word alone (2026-12-09); @ alone lists them all.
function tests.theWordWithAnAt_listsItsPage_tabOpensIt()
    local Pages, st = Load()
    H.assertTrue(Pages:ShowView(st.scope, "@feet"))
    H.assertNil(st.applied, "typed whole: listed, not opened")
    H.assertEq(Names(st.entries), "Feet")
    st.text = "@feet"
    H.assertTrue(Pages:AcceptTab(st.box))
    H.assertEq(st.applied.token, "@Feet", "Tab opens it")
    st.applied = nil
    H.assertTrue(Pages:ShowView(st.scope, "@"))
    H.assertEq(Names(st.entries), "Feet, Finger, Trinket, Rings set")
    H.assertTrue(Pages:ShowView(st.scope, "@zz"))
    H.assertEq(#st.entries, 1, "one line saying nothing matched")
    H.assertTrue(st.entries[1].data.lookupRow)
end

function tests.tab_takesThePageTheAtWordNames_elseTheFirstItStarts()
    local Pages, st = Load()
    st.text = "@fi"
    H.assertTrue(Pages:AcceptTab(st.box))
    H.assertEq(st.applied.token, "@Finger")
    st.text = "@f"
    H.assertTrue(Pages:AcceptTab(st.box))
    H.assertEq(st.applied.token, "@Feet")
    st.text = "@ring"
    H.assertTrue(Pages:AcceptTab(st.box))
    H.assertEq(st.applied.token, "@Finger", "the page it names, before Rings set it starts")
    local scope = st.scope
    st.applied, st.scope = nil, nil
    H.assertEq(Pages:AcceptTab(st.box), false, "only under a scope with pages")
    st.scope = scope
    st.text = "@fi"
    st.cursor = 2
    H.assertTrue(Pages:AcceptTab(st.box), "to the cursor: a ghost past it is not typed")
    H.assertEq(st.applied.token, "@Feet")
    st.applied, st.text, st.cursor = nil, "", nil
    H.assertEq(Pages:AcceptTab(st.box), false, "nothing typed: Tab as ever")
    st.text = "@zz"
    H.assertEq(Pages:AcceptTab(st.box), false)
end

-- One def a page: its pill and Backspace find it again; its rows, in the
-- provider's order, asked for each time it shows, so they follow its rebuilds.
function tests.aPage_isOneDef_itsRowsInOrder_askedEachTime()
    local Pages, st = Load()
    st.text = "@feet"
    Pages:AcceptTab(st.box)
    local first = st.applied
    st.text = "@boots"
    Pages:AcceptTab(st.box)
    H.assertTrue(first ~= nil and st.applied == first)
    local before = st.rebuilt
    st.ns.RowsPage:ShowView(first, "")
    H.assertEq(Names(st.entries), "Boots of the Shifting Sands, Fiery Boots")
    H.assertTrue(st.entries[1].data == st.feet[1], "the provider's own row: its click, tooltip and hint")
    H.assertEq(st.feet[2].category, "bis")
    st.feet[#st.feet + 1] = { name = "Swiftwalker Boots" }
    st.ns.RowsPage:ShowView(first, "")
    H.assertEq(st.rebuilt, before + 2)
    H.assertEq(#st.entries, 3)
end

function tests.aBrokenPage_isPassedOver()
    local Pages, st = Load()
    st.pages[#st.pages + 1] = { title = "Head" }
    st.pages[#st.pages + 1] = "neck"
    H.assertTrue(Pages:ShowView(st.scope, "@t"))
    H.assertEq(Names(st.entries), "Trinket")
end

-- Wired: the API dresses the scope, the search asks, the keys accept, the
-- toc loads it, the README says how.
function tests.thePages_areWired()
    local api = Read("Core/API.lua")
    H.assertTrue(api:find('menu = "function", pages = "function",', 1, true) ~= nil)
    H.assertTrue(api:find("local ok, list = Run(p.pages)", 1, true) ~= nil, "its code run safe")
    H.assertTrue(api:find("local ok, rows = Run(page.rows)", 1, true) ~= nil)
    local query = Read("Search/Query.lua")
    H.assertTrue(query:find("if quickFilter and quickFilter.pages and ns.ScopePages:ShowView(quickFilter, text or \"\", pageAgain) then", 1, true) ~= nil)
    H.assertTrue(query:find("if not quickFilter and text and ns.ScopePages:ShowPlain(text, pageAgain) then", 1, true) ~= nil)
    H.assertTrue(query:find("ScopePages:Offer", 1, true) == nil, "no pages over a plain search's results")
    local qf = Read("Search/Filters/QuickFilter.lua")
    H.assertTrue(qf:find("AcceptTyped", 1, true) == nil, "Space is a space")
    H.assertTrue(qf:find('key == "TAB" and ns.ScopePages and ns.ScopePages:AcceptTab(editBox)', 1, true) ~= nil)
    H.assertTrue(Read("EasyFind.toc"):find("Search/RowsPage.lua\nSearch/ScopePages.lua\n", 1, true) ~= nil)
    H.assertTrue(Read("API/README.md"):find("| `pages` | function | MINOR 15.", 1, true) ~= nil)
    H.assertTrue(Read("Search/ScopePages.lua"):find("ns.CharacterData.Fold(s)", 1, true) ~= nil, "folded as names are")
end

-- The help under a typed tag and the keys help still said Tab/Space after
-- Space stopped making a tag (2026-12-10): no locale names it.
local SPACE_KEYS = { "Tab/Space", "Tab/Leertaste", "Tab/Espacio", "Tab/Espace", "Tab/Spazio", "Tab/Espa\195\167o",
                     "Tab/\208\159\209\128\208\190\208\177\208\181\208\187", "Tab/\231\169\186\230\160\188",
                     "Tab/\231\169\186\231\153\189\233\141\181" }
function tests.theTagHelp_namesNoSpaceKey()
    for _, locale in ipairs({ "enUS", "deDE", "esES", "esMX", "frFR", "itIT", "koKR", "ptBR", "ruRU", "zhCN", "zhTW" }) do
        local text = Read("Locales/" .. locale .. ".lua")
        for _, key in ipairs(SPACE_KEYS) do
            H.assertTrue(text:find(key, 1, true) == nil, locale .. " names the Space key for a tag")
        end
    end
    local english = Read("Locales/enUS.lua")
    H.assertTrue(english:find("Tab/Enter selects a category.", 1, true) ~= nil, "the line under a typed tag")
    H.assertTrue(english:find("|cFF00FF00Tab/Enter|r selects a category.", 1, true) ~= nil, "the keys help")
end

-- A word that leads a page typed plain and is no @ word (MINOR 28): a
-- line said as a sentence, its first or last word the scope's own.
function tests.aPageWord_leadsThePagePlain_likeAnAlias()
    local Pages, st = Load()
    st.ns.Filters.quickFilterByAlias = { bis = st.scope }
    st.ns.Filters.pageWordScopes = { best = st.scope, other = { key = "other" } }
    for _, text in ipairs({ "best feet", "feet best", "BEST Boots" }) do
        st.entries = nil
        H.assertTrue(Pages:ShowPlain(text), text .. ": the foot page")
        H.assertEq(Names(st.entries), "Boots of the Shifting Sands, Fiery Boots")
    end
    H.assertNil(st.applied, "no pill made")
    for _, text in ipairs({ "best", "best fee", "other feet", "worst feet" }) do
        H.assertEq(Pages:ShowPlain(text), false, "'" .. text .. "': the search runs")
    end
    st.ns.Filters.pageWordScopes = nil
    H.assertEq(Pages:ShowPlain("best feet"), false, "no page words")
    H.assertTrue(Pages:ShowPlain("bis feet"), "the scope's own word still does")
end

local pass, fail, failures = H.runSuite("ScopePages", tests)
return { pass = pass, fail = fail, failures = failures }
