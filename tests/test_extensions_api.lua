-- EasyFind.API extensions (Core/API.lua): registering, the tile's entry,
-- launching (a load-on-demand addon loaded first), open and close, the
-- launcher rows a search offers, and an extension's own error kept to it.
local H = require("Harness")

local function fresh()
    local env = H.newEnv()
    local errors = {}
    env.geterrorhandler = function() return function(e) errors[#errors + 1] = tostring(e) end end
    env.InCombatLockdown = function() return false end
    local ns = H.newNs(env)
    env.EasyFind._ns = ns
    env.EasyFind.Print = function() end
    ns.L = setmetatable({ COMPANION_INCOMPLETE_FMT = "%s is incomplete" }, { __index = function(_, k) return k end })
    return env, ns, env.EasyFind.API, errors
end

local function raises(fn, needle)
    local ok, err = pcall(fn)
    H.assertFalse(ok, "should raise")
    H.assertTrue(tostring(err):find(needle, 1, true) ~= nil, "message names it: " .. tostring(err))
end

local tests = {}

function tests.register_refusesWhatCannotWork()
    local _, _, API = fresh()
    raises(function() API.RegisterExtension("x") end, "expects a table")
    raises(function() API.RegisterExtension({ id = "a b", name = "X" }) end, "id must be")
    raises(function() API.RegisterExtension({ id = "menu", name = "X" }) end, "taken by EasyFind")
    raises(function() API.RegisterExtension({ id = "x" }) end, "name is required")
    raises(function() API.RegisterExtension({ id = "x", name = "X" }) end, "icon is required")
    raises(function() API.RegisterExtension({ id = "x", name = "X", open = "no" }) end, "open must be a function")
    raises(function() API.RegisterExtension({ id = "x", name = "X", icon = {} }) end, "icon must be")
end

function tests.register_stubThenTheRest()
    local _, ns, API = fresh()
    API.RegisterExtension({ id = "b", name = "Bee", icon = 1 })
    API.RegisterExtension({ id = "a", name = "Ay", icon = 123 })
    API.RegisterExtension({ id = "b", open = function() end })
    local entries = ns.Extensions.Entries()
    H.assertEq(#entries, 2)
    H.assertEq(entries[1].extensionID, "b", "registration order")
    H.assertEq(entries[1].name, "Bee", "the stub's name kept")
    H.assertNotNil(ns.Extensions.Get("b").open, "the rest added")
    H.assertEq(entries[2].icon, 123)
    H.assertTrue(entries[1] == ns.Extensions.Entry("b"), "one entry per extension")
end

-- Shortkeys and aliases key an entry by path and name: the calculator's
-- tile keeps the path its saved keys carry.
function tests.entry_keepsABundledPath()
    local _, ns, API = fresh()
    API.RegisterExtension({ id = "calc", name = "Calculator", icon = 1, _path = { "Calculator" } })
    H.assertEq(ns.Extensions.Entry("calc").path[1], "Calculator")
end

function tests.entries_hideAnExtensionWhoseAddonIsOff()
    local _, ns, API = fresh()
    ns.IsCompanionLoadable = function(name) return name ~= "Off_Addon" end
    API.RegisterExtension({ id = "on", name = "On", icon = 1, addon = "On_Addon" })
    API.RegisterExtension({ id = "off", name = "Off", icon = 1, addon = "Off_Addon" })
    local entries = ns.Extensions.Entries()
    H.assertEq(#entries, 1)
    H.assertEq(entries[1].extensionID, "on")
end

function tests.launch_loadsTheAddonFirst()
    local env, ns, API = fresh()
    ns.IsCompanionLoadable = function() return true end
    local opened, loaded = 0, nil
    env.C_AddOns = {
        LoadAddOn = function(name)
            loaded = name
            API.RegisterExtension({ id = "lod", open = function() opened = opened + 1 end })
        end,
        GetAddOnMetadata = function() return "LoD" end,
    }
    API.RegisterExtension({ id = "lod", name = "LoD", icon = 1, addon = "My_LoD" })
    H.assertTrue(API.OpenExtension("lod"))
    H.assertEq(loaded, "My_LoD")
    H.assertEq(opened, 1)
end

-- Notes registers its settings page before its addon loads: the launch
-- still loads the addon and opens the window, not the settings.
function tests.launch_loadsTheAddonThoughItsSettingsStandAlready()
    local env, ns, API = fresh()
    ns.IsCompanionLoadable = function() return true end
    local opened, settings = 0, 0
    env.C_AddOns = {
        LoadAddOn = function()
            API.RegisterExtension({ id = "pad", open = function() opened = opened + 1 end })
        end,
        IsAddOnLoaded = function() return false end,
    }
    API.OpenSettings = function() settings = settings + 1 return true end
    API.RegisterExtension({ id = "pad", name = "Pad", icon = 1, addon = "Pad_LoD", settings = function() end })
    H.assertTrue(API.OpenExtension("pad"))
    H.assertEq(opened, 1, "the window")
    H.assertEq(settings, 0, "not its settings")
end

-- Chat records whispers as they come: an extension that works unopened
-- loads at login (where its addon is on), the rest wait for their first open.
function tests.loadAtLogin_onlyWhatWorksUnopened()
    local env, ns, API = fresh()
    ns.IsCompanionLoadable = function(name) return name ~= "Off_LoD" end
    local loaded = {}
    env.C_AddOns = { LoadAddOn = function(name) loaded[#loaded + 1] = name end }
    API.RegisterExtension({ id = "rec", name = "Rec", icon = 1, addon = "Rec_LoD", loadAtLogin = true })
    API.RegisterExtension({ id = "off", name = "Off", icon = 1, addon = "Off_LoD", loadAtLogin = true })
    API.RegisterExtension({ id = "pad", name = "Pad", icon = 1, addon = "Pad_LoD" })
    ns.Extensions.LoadAtLogin()
    H.assertEq(table.concat(loaded, ","), "Rec_LoD")
end

function tests.launch_noLoadInCombatUnlessAllowed()
    local env, ns, API = fresh()
    ns.IsCompanionLoadable = function() return true end
    local loads = 0
    env.C_AddOns = { LoadAddOn = function() loads = loads + 1 end }
    env.InCombatLockdown = function() return true end
    API.RegisterExtension({ id = "x", name = "X", icon = 1, addon = "X_LoD" })
    H.assertFalse(API.OpenExtension("x"))
    H.assertEq(loads, 0)
    API.RegisterExtension({ id = "y", name = "Y", icon = 1, addon = "Y_LoD", loadInCombat = true })
    API.OpenExtension("y")
    H.assertEq(loads, 1)
end

-- In a fight a loaded extension opens only when made for it, and a refused
-- click says why; the bar's launchers go the same way.
function tests.launch_inCombatOpensOnlyWhatLoadInCombatAllows()
    local env, ns, API = fresh()
    local opened, said = {}, {}
    env.EasyFind.Print = function(_, msg) said[#said + 1] = msg end
    env._G = env
    env.ERR_NOT_IN_COMBAT = "You can't do that while in combat"
    env.InCombatLockdown = function() return true end
    API.RegisterExtension({ id = "map", name = "Map", icon = 1, open = function() opened.map = true end })
    API.RegisterExtension({ id = "notes", name = "Notes", icon = 1, loadInCombat = true,
                            open = function() opened.notes = true end })
    H.assertFalse(ns.Extensions.Launch("map"))
    H.assertNil(opened.map, "an extension not made for a fight stays shut")
    H.assertEq(said[1], "You can't do that while in combat", "and the click says why")
    ns.Extensions.Launch("notes")
    H.assertTrue(opened.notes, "loadInCombat opens in a fight")
end

function tests.anExtensionsErrorStaysWithIt()
    local _, _, API, errors = fresh()
    API.RegisterExtension({
        id = "x", name = "X", icon = 1,
        open = function() error("boom") end,
        isOpen = function() error("bang") end,
    })
    H.assertFalse(API.OpenExtension("x"))
    H.assertFalse(API.IsExtensionOpen("x"))
    H.assertEq(#errors, 2, "both reach the error handler")
end

function tests.toggle_closesWhatIsOpen()
    local _, _, API = fresh()
    local open = false
    API.RegisterExtension({
        id = "x", name = "X", icon = 1,
        open = function() open = true end,
        close = function() open = false end,
        isOpen = function() return open end,
    })
    API.ToggleExtension("x")
    H.assertTrue(open)
    H.assertFalse(API.ToggleExtension("x"))
    H.assertFalse(open)
end

-- A list and a settings page (the clipboard history): the launcher, the
-- apps menu and its key open the list.
function tests.launch_aListBeforeItsSettings()
    local _, _, API = fresh()
    local opened
    API.ShowScope = function(key) opened = "list " .. key end
    API.OpenSettings = function(id) opened = "settings " .. id end
    API.RegisterExtension({ id = "x", name = "X", icon = 1, scope = "clips", settings = function() end })
    API.OpenExtension("x")
    H.assertEq(opened, "list clips")
end

function tests.scope_isOpenWhileItsPillIsUp()
    local _, ns, API = fresh()
    local shown, key = true, "clips"
    ns.Filters.GetQuickFilter = function() return key and { key = key } or nil end
    ns.Filters.ClearQuickFilter = function() key = nil end
    ns.Search.GetResultsFrame = function() return { IsShown = function() return shown end } end
    ns.Results.HideResults = function() shown = false end
    API.RegisterExtension({ id = "x", name = "X", icon = 1, scope = "clips" })
    H.assertTrue(API.IsExtensionOpen("x"))
    H.assertEq(ns.Extensions.ScopeShowing(), "x")
    API.CloseExtension("x")
    H.assertFalse(API.IsExtensionOpen("x"))
end

function tests.launcherRows_byNameOrWords()
    local _, ns, API = fresh()
    API.RegisterExtension({ id = "a", name = "Bookmarks", icon = 1, keywords = { "saved places" } })
    API.RegisterExtension({ id = "b", name = "Calculator", icon = 1, hideFromSearch = true })
    local function ids(text)
        local out = {}
        for _, e in ipairs(ns.Extensions.LauncherMatches(text, {})) do out[#out + 1] = e.extensionID end
        return table.concat(out, ",")
    end
    H.assertEq(ids("book"), "a")
    H.assertEq(ids("places"), "a", "a word")
    H.assertEq(ids("bo"), "", "under 3 letters")
    H.assertEq(ids("calc"), "", "hidden from search")
    -- The retail audit: "ice" listed Auctionator first, inside "prices".
    API.RegisterExtension({ id = "c", name = "Auctionator", icon = 1, keywords = { "prices", "auction house" } })
    H.assertEq(ids("auc"), "c", "the name's start")
    H.assertEq(ids("house"), "c", "a word's start")
    H.assertEq(ids("tor"), "", "inside the name")
    H.assertEq(ids("ice"), "", "inside a word")
end

function tests.badge_reachesTheIcon()
    local _, ns, API = fresh()
    local got
    ns.SetApplicationBadge = function(id, n) got = id .. "=" .. tostring(n) end
    API.SetBadge("x", 3)
    H.assertEq(got, "x=3")
end

function tests.legacyFlags_nameEveryBundledExtension()
    local _, ns = fresh()
    local seen = {}
    for _, id in pairs(ns.Extensions.LEGACY_FLAGS) do seen[id] = true end
    for _, id in ipairs({ "calculator", "icons", "snippets", "clipboard", "notes", "gps", "quicklists", "chat" }) do
        H.assertTrue(seen[id], id .. " keeps its stored copies working")
    end
end

-- ==== search providers ======================================================

-- Where a provider plugs in, recorded.
local function wired(ns)
    local w = { cats = {}, providers = {}, engine = {}, filters = {}, scopes = {}, replaced = {} }
    ns.CategoryMap.Add = function(e) w.cats[#w.cats + 1] = e end
    ns.Database.AddDynamicProvider = function(_, p) w.providers[p.key] = p end
    ns.Database.ReplaceCategoryEntries = function(_, cat, rows)
        w.replaced[cat] = rows or false
        return rows ~= nil
    end
    ns.SearchEngine.AddProvider = function(_, spec) w.engine[spec.key] = spec end
    ns.Filters.AddExtensionFilter = function(sub) w.filters[sub.key] = sub end
    ns.Filters.AddQuickFilter = function(_, def) w.scopes[def.key] = def end
    return w
end

function tests.provider_refusesWhatCannotWork()
    local _, _, API = fresh()
    raises(function() API.RegisterSearchProvider({ key = "x" }) end, "label is required")
    raises(function() API.RegisterSearchProvider({ key = "a b", label = "X" }) end, "key must be")
    raises(function() API.RegisterSearchProvider({ key = "x", label = "X", rows = {} }) end, "rows must be a function")
    raises(function() API.RegisterSearchProvider({ key = "x", label = "X", icon = 1 }) end, "extension is required")
    raises(function() API.RegisterSearchProvider({ key = "x", label = "X", extension = "e" }) end, "registered first")
    API.RegisterExtension({ id = "e", name = "E", icon = 1 })
    API.RegisterSearchProvider({ key = "x", label = "X", extension = "e" })
    raises(function() API.RegisterSearchProvider({ key = "y", label = "Y", extension = "e", category = "x" }) end, "taken")
    -- EasyFind's own category: the Equipment Manager's rows went to an
    -- extension's handlers and a click errored (2026-12-09).
    raises(function() API.RegisterSearchProvider({ key = "sets", label = "S", extension = "e", category = "Gear Set" }) end,
        "EasyFind's own")
end

function tests.provider_borrowsItsExtensionIcon()
    local _, ns, API = fresh()
    API.RegisterExtension({ id = "m", name = "Marks", icon = 42, iconCoords = { 0, 1, 0, 1 } })
    API.RegisterSearchProvider({ key = "m", label = "Marks", extension = "m" })
    local glyph = ns.Extensions.Provider("m").glyph
    H.assertEq(glyph.tex, 42)
    H.assertEq(glyph.coords[2], 1)
    H.assertTrue(glyph.chromeTint, "painted in the theme's color")
end

function tests.provider_plugsInEverywhere()
    local _, ns, API = fresh()
    local w = wired(ns)
    local opt = { label = "Show all", get = function() return true end, set = function() end }
    API.RegisterExtension({ id = "marks", name = "Bookmarks", icon = 1 })
    API.RegisterSearchProvider({
        key = "marks", label = "Bookmarks", category = "Bookmark", words = { "mark" }, lowResults = true,
        eager = true, aliases = { "bm" }, options = { opt }, icon = 7, extension = "marks",
    })
    H.assertEq(w.cats[1].key, "marks")
    H.assertEq(w.cats[1].parent, "extensions", "under the Extensions filter")
    H.assertEq(w.cats[1].categories[1], "Bookmark")
    H.assertTrue(w.providers.marks.eager)
    H.assertEq(type(w.providers.marks.fn), "function")
    H.assertEq(w.engine.marks.words[1], "mark")
    H.assertTrue(w.engine.marks.loadOnLowResults)
    H.assertTrue(w.filters.marks.checkboxOptions[1] == opt, "its options on its filter row")
    H.assertEq(w.scopes.marks.aliases[1], "bm")
    H.assertEq(ns.Extensions.ProviderOf({ category = "Bookmark" }).glyph.tex, 7)
end

-- pageWords (MINOR 28) reach the filters with the scope, for a provider with pages only.
function tests.provider_pageWords_goToItsScope()
    local _, ns, API = fresh()
    local w = wired(ns)
    ns.Filters.AddQuickFilter = function(_, def) w.scopes[def.key] = def return true end
    local handed = {}
    ns.Filters.AddPageWords = function(_, def, words) handed[def.key] = words end
    H.assertTrue(API.MINOR >= 28, "the minor an extension asks for")
    API.RegisterExtension({ id = "marks", name = "Bookmarks", icon = 1 })
    local words = { "remind", "alarm" }
    API.RegisterSearchProvider({ key = "marks", label = "Bookmarks", extension = "marks", aliases = { "bm" },
        pages = function() return {} end, pageWords = words })
    H.assertTrue(handed.marks == words, "handed over with its scope")
    API.RegisterSearchProvider({ key = "plain", label = "Plain", extension = "marks", aliases = { "pl" }, pageWords = words })
    H.assertNil(handed.plain, "no pages, no page words")
    raises(function()
        API.RegisterSearchProvider({ key = "bad", label = "Bad", extension = "marks", pageWords = "remind" })
    end, "pageWords must be a table")
end

function tests.provider_rowsTakeItsCategory()
    local _, ns, API = fresh()
    local w = wired(ns)
    API.RegisterExtension({ id = "marks", name = "Bookmarks", icon = 1 })
    API.RegisterSearchProvider({ key = "marks", label = "Bookmarks", extension = "marks",
        rows = function() return { { name = "Home" } } end })
    H.assertTrue(w.providers.marks.fn(ns.Database))
    H.assertEq(w.replaced.marks[1].category, "marks")
end

-- The game's Lua cannot yield across an xpcall: this one refuses as it does.
local function GameXpcall(f, handler, ...)
    local args = table.pack(...)
    local co = coroutine.create(function() return f(table.unpack(args, 1, args.n)) end)
    local res = table.pack(coroutine.resume(co))
    if not res[1] then return false, handler(res[2]) end
    if coroutine.status(co) ~= "dead" then
        return false, handler("attempt to yield across metamethod/C-call boundary")
    end
    return true, table.unpack(res, 2, res.n)
end

-- A sliced run as Utils.RunSliced makes one: checkpoints yield inside it.
local function SlicedRun(ns, fn)
    local inRun, pauses = false, 0
    ns.Utils.SliceCheckpoint = function()
        if inRun and coroutine.running() then coroutine.yield() end
    end
    ns.Utils.SliceYield = function()
        if not inRun then return false end
        coroutine.yield()
        return true
    end
    local co = coroutine.create(fn)
    local ok, result
    repeat
        inRun = true
        ok, result = coroutine.resume(co)
        inRun = false
        H.assertTrue(ok, tostring(result))
        if coroutine.status(co) ~= "dead" then pauses = pauses + 1 end
    until coroutine.status(co) == "dead"
    return result, pauses
end

function tests.provider_rowsPauseTheSlicedRunAtACheckpoint()
    local env, ns, API, errors = fresh()
    env.xpcall = GameXpcall
    local w = wired(ns)
    API.RegisterExtension({ id = "marks", name = "Bookmarks", icon = 1 })
    API.RegisterSearchProvider({ key = "marks", label = "Bookmarks", extension = "marks",
        rows = function()
            local out = {}
            for i = 1, 3 do
                API.SliceCheckpoint()
                out[i] = { name = "Mark " .. i }
            end
            return out
        end })
    local ready, pauses = SlicedRun(ns, function() return w.providers.marks.fn(ns.Database) end)
    H.assertEq(table.concat(errors, " | "), "", "no yield across a protected call")
    H.assertTrue(ready)
    H.assertEq(pauses, 3, "a frame let go at each checkpoint")
    H.assertEq(#w.replaced.marks, 3, "every row")
end

-- Thousands of rows given their words pause too, after the rows are back.
function tests.provider_manyRowsPauseWhileTakingTheirWords()
    local env, ns, API = fresh()
    env.xpcall = GameXpcall
    local w = wired(ns)
    API.RegisterExtension({ id = "marks", name = "Bookmarks", icon = 1 })
    API.RegisterSearchProvider({ key = "marks", label = "Bookmarks", extension = "marks",
        rows = function()
            local out = {}
            for i = 1, 300 do out[i] = { name = "Mark " .. i, keywords = { "Durotar" } } end
            return out
        end })
    local ready, pauses = SlicedRun(ns, function() return w.providers.marks.fn(ns.Database) end)
    H.assertTrue(ready)
    H.assertEq(pauses, 4, "a pause every 64 rows")
    H.assertEq(#w.replaced.marks, 300)
    H.assertEq(w.replaced.marks[300].keywordsLower[1], "durotar")
end

function tests.provider_rowsErrorStaysWithIt_andTheRunGoesOn()
    local env, ns, API, errors = fresh()
    env.xpcall = GameXpcall
    local w = wired(ns)
    API.RegisterExtension({ id = "marks", name = "Bookmarks", icon = 1 })
    API.RegisterSearchProvider({ key = "marks", label = "Bookmarks", extension = "marks",
        rows = function()
            API.SliceCheckpoint()
            error("boom")
        end })
    local ready = SlicedRun(ns, function() return w.providers.marks.fn(ns.Database) end)
    H.assertFalse(ready, "no rows: retried later")
    H.assertEq(#errors, 1)
    H.assertTrue(errors[1]:find("boom", 1, true) ~= nil, errors[1])
end

function tests.sliceCheckpoint_outsideARunDoesNothing()
    local _, ns, API = fresh()
    SlicedRun(ns, function() end)
    API.SliceCheckpoint()
    local rows
    API.RegisterExtension({ id = "marks", name = "Bookmarks", icon = 1 })
    local w = wired(ns)
    API.RegisterSearchProvider({ key = "marks", label = "Bookmarks", extension = "marks",
        rows = function()
            API.SliceCheckpoint()
            rows = { { name = "Home" } }
            return rows
        end })
    H.assertTrue(w.providers.marks.fn(ns.Database), "built whole on the spot")
    H.assertEq(#w.replaced.marks, 1)
end

function tests.provider_noRowsYetIsNotReady()
    local _, ns, API = fresh()
    local w = wired(ns)
    API.RegisterExtension({ id = "marks", name = "Bookmarks", icon = 1 })
    API.RegisterSearchProvider({ key = "marks", label = "Bookmarks", extension = "marks" })
    H.assertFalse(w.providers.marks.fn(ns.Database), "retried later")
    H.assertEq(w.replaced.marks, false, "its category emptied")
end

function tests.provider_loadsItsAddonForSearchWhenAsked()
    local env, ns, API = fresh()
    local w = wired(ns)
    ns.IsCompanionLoadable = function() return true end
    local inUse = false
    env.C_AddOns = { LoadAddOn = function()
        API.RegisterExtension({ id = "msg", open = function() end })
        API.RegisterSearchProvider({ key = "msg", rows = function() return { { name = "Hi", icon = 1 } } end })
    end }
    API.RegisterExtension({ id = "msg", name = "Messages", icon = 1, addon = "Msg_LoD" })
    API.RegisterSearchProvider({ key = "msg", label = "Messages", icon = 1, extension = "msg",
        loadOnSearch = function() return inUse end })
    H.assertFalse(w.providers.msg.fn(ns.Database), "never used: no load")
    inUse = true
    H.assertTrue(w.providers.msg.fn(ns.Database), "used: loaded, then its rows")
end

function tests.provider_offWithItsAddon()
    local _, ns, API = fresh()
    local w = wired(ns)
    ns.IsCompanionLoadable = function() return false end
    API.RegisterExtension({ id = "msg", name = "Messages", icon = 1, addon = "Msg_LoD" })
    H.assertFalse(API.RegisterSearchProvider({ key = "msg", label = "Messages", icon = 1, extension = "msg", aliases = { "m" } }))
    H.assertNil(w.filters.msg, "no filter row")
    H.assertNil(w.scopes.msg, "no scope")
end

function tests.selectRow_getsACopyAfterTheBarCloses()
    local _, ns, API = fresh()
    wired(ns)
    local got, finished
    API.RegisterExtension({ id = "marks", name = "Bookmarks", icon = 1 })
    API.RegisterSearchProvider({ key = "marks", label = "Bookmarks", extension = "marks",
        select = function(row) got = row end })
    local data = { category = "marks", name = "Home", id = 4 }
    H.assertTrue(ns.Extensions.SelectRow(data, function() finished = true end))
    H.assertTrue(finished)
    H.assertEq(got.id, 4)
    H.assertFalse(got == data, "a copy")
    H.assertFalse(ns.Extensions.SelectRow({ category = "Mount" }, function() end), "no provider's row")
end

function tests.dbOption_readsOnUnlessFalse()
    local env, ns = fresh()
    env.EasyFind.db = {}
    local changed
    local opt = ns.Extensions.DbOption("flag", "Flag", nil, function(v) changed = v end)
    H.assertTrue(opt.get())
    opt.set(false)
    H.assertEq(env.EasyFind.db.flag, false)
    H.assertFalse(opt.get())
    H.assertEq(changed, false)
end

-- ==== actions and events ======================================================

function tests.action_callsAcrossExtensions()
    local _, _, API = fresh()
    API.RegisterAction("gps", "navigate", function(dest, opts) return dest.name, opts and opts.popout end)
    H.assertTrue(API.HasAction("gps", "navigate"))
    local name, popout = API.CallAction("gps", "navigate", { name = "Booty Bay" }, { popout = true })
    H.assertEq(name, "Booty Bay")
    H.assertTrue(popout, "every result comes back")
    H.assertNil(API.CallAction("gps", "fly"), "no such action: nothing")
    H.assertNil(API.CallAction("nobody", "x"))
end

function tests.action_loadsItsOwnerFirst()
    local env, ns, API = fresh()
    ns.IsCompanionLoadable = function() return true end
    env.C_AddOns = { LoadAddOn = function()
        API.RegisterAction("notes", "flatten", function(doc) return doc.body end)
    end }
    API.RegisterExtension({ id = "notes", name = "Notes", icon = 1, addon = "Notes_LoD", loadInCombat = true })
    H.assertFalse(API.HasAction("notes", "flatten"), "not loaded yet")
    H.assertEq(API.CallAction("notes", "flatten", { body = "hi" }), "hi")
end

function tests.action_errorStaysWithIt()
    local _, _, API, errors = fresh()
    API.RegisterAction("x", "boom", function() error("boom") end)
    H.assertNil(API.CallAction("x", "boom"))
    H.assertEq(#errors, 1)
end

function tests.action_refusesWhatCannotWork()
    local _, _, API = fresh()
    raises(function() API.RegisterAction("x", "y", "z") end, "fn must be a function")
    raises(function() API.RegisterAction(nil, "y", function() end) end, "id must be a string")
end

function tests.events_reachEveryListener()
    local _, _, API, errors = fresh()
    local heard = {}
    local function one(dest) heard[#heard + 1] = "one:" .. dest end
    API.On("gps", "arrived", one)
    API.On("gps", "arrived", function() error("listener bug") end)
    API.On("gps", "arrived", function(dest) heard[#heard + 1] = "two:" .. dest end)
    API.Fire("gps", "arrived", "Ironforge")
    H.assertEq(table.concat(heard, ","), "one:Ironforge,two:Ironforge", "one listener's error stops no other")
    H.assertEq(#errors, 1)
    API.Off("gps", "arrived", one)
    API.Fire("gps", "arrived", "Stormwind")
    H.assertEq(heard[#heard], "two:Stormwind")
    H.assertEq(#heard, 3, "the one taken off hears nothing")
end

function tests.theme_colorsByRole()
    local _, ns, API = fresh()
    ns.ACTIVE_UI_PALETTE = { leafColor = { 0.9, 0.8, 0.7 }, accent = { 0.1, 0.2, 0.3, 0.5 }, light = true }
    local r, g, b, a = API.GetThemeColor("text")
    H.assertEq(r .. "," .. g .. "," .. b .. "," .. a, "0.9,0.8,0.7,1")
    H.assertEq(select(4, API.GetThemeColor("accent")), 0.5)
    H.assertTrue(API.IsLightTheme())
    raises(function() API.GetThemeColor("plaid") end, "no color named")
end

-- The options panel builds an extension's page as build(page, ctx): the
-- extension's settings get the page and the kit made from ctx.
function tests.settings_pageAndKitInTheirPlaces()
    local _, ns, API = fresh()
    local page, gotPage, gotKit = {}, nil, nil
    ns.RegisterExtensionPage = function(def) ns._page = def end
    API.RegisterExtension({ id = "x", name = "X", icon = 1, settings = function(p, kit) gotPage, gotKit = p, kit end })
    ns._page.build(page, { SELECTOR_ROW_W = 330, SELECTOR_BTN_W = 120 })
    H.assertTrue(gotPage == page, "the page first")
    H.assertEq(gotKit.ROW_WIDTH, 330, "then the kit")
    H.assertEq(type(gotKit.Checkbox), "function")
    H.assertEq(type(gotKit.Title), "function")
end

-- An extension's judge of @upgrades (MINOR 10): a percent, true, false,
-- or nil for an answer it cannot give; the page is built again on a change.
function tests.upgradeJudge_answersForItsExtension_andRefreshesThePage()
    local _, ns, API = fresh()
    raises(function() API.RegisterUpgradeJudge({ extension = "nobody", rate = function() end }) end, "registered first")
    API.RegisterExtension({ id = "pawn", name = "Pawn", icon = 1 })
    raises(function() API.RegisterUpgradeJudge({ extension = "pawn" }) end, "rate must be a function")
    local refreshed = 0
    ns.Upgrades = { Changed = function() refreshed = refreshed + 1 end }
    local answers = { [1] = 12, [2] = false, [3] = true, [5] = "odd" }
    H.assertTrue(API.RegisterUpgradeJudge({ extension = "pawn", rate = function(itemID)
        if itemID == 4 then error("boom") end
        return answers[itemID]
    end }))
    H.assertEq(refreshed, 1, "the page is built again")
    local Judge = ns.Extensions.Judge
    H.assertEq(Judge.Rate(1, "item:1"), 12)
    H.assertEq(Judge.Rate(2, "item:2"), false)
    H.assertEq(Judge.Rate(3, "item:3"), true)
    H.assertNil(Judge.Rate(4, "item:4"), "a failed rate: not rated")
    H.assertNil(Judge.Rate(5, "item:5"), "an odd answer: not rated")
    H.assertNil(Judge.Rate(6, "item:6"), "unrated")
    API.UnregisterUpgradeJudge("pawn")
    H.assertNil(Judge.Rate(1, "item:1"), "no judge")
    H.assertEq(refreshed, 2)
end

-- Through the real API, as an extension calls it: the first version read a
-- name check defined further down the file and called nil (luacheck caught
-- it at the 5.3.0 push, 2026-11-09).
function tests.itemSources_registerThroughTheRealAPI()
    local _, ns, API = fresh()
    local got = {}
    ns.ItemSources = { Register = function(id, label, fn) got[#got + 1] = { id = id, label = label, fn = fn } end }
    raises(function() API.RegisterItemSources("", function() end) end, "id must be a string")
    raises(function() API.RegisterItemSources("questie", "rows") end, "fn must be a function")
    raises(function() API.RegisterItemSources("questie", function() end) end, "registered first")
    API.RegisterExtension({ id = "questie", name = "Questie", icon = 1 })
    local fn = function() return {} end
    H.assertTrue(API.RegisterItemSources("questie", fn))
    H.assertEq(#got, 1)
    H.assertEq(got[1].id, "questie")
    H.assertEq(got[1].label, "Questie")
    H.assertTrue(got[1].fn == fn)
end

-- An extension's own switches on its flyout (MINOR 16): after its
-- providers', behind a line, under no provider's name ("the filter menu
-- obviously", one switch for @bis and @wish rows, 2026-12-08).
function tests.extensionOptions_lastOnItsFlyoutUnderNoName()
    local _, ns, API = fresh()
    local w = wired(ns)
    local own = { label = "Compare without Shift", get = function() return false end, set = function() end }
    local wish = { label = "Wish lists", get = function() return true end, set = function() end }
    API.RegisterExtension({ id = "bis", name = "BiS", icon = 1, options = { own } })
    API.RegisterSearchProvider({ key = "bis", label = "Best in slot", extension = "bis" })
    API.RegisterSearchProvider({ key = "wish", label = "Wish lists", extension = "bis", options = { wish } })
    local opts = w.filters.bis.checkboxOptions
    H.assertEq(opts[1].label, "Best in slot", "a switch per provider")
    H.assertEq(opts[2].label, "Wish lists")
    H.assertTrue(opts[3].separator)
    H.assertEq(opts[4].header, "Wish lists", "a provider's options under its name")
    H.assertTrue(opts[5] == wish)
    H.assertTrue(opts[6].separator)
    H.assertTrue(opts[7] == own, "the extension's own, no heading before it")
    H.assertNil(opts[8])
end

function tests.extensionOptions_givenAfterItsProvider()
    local _, ns, API = fresh()
    local w = wired(ns)
    API.RegisterExtension({ id = "bis", name = "BiS", icon = 1 })
    API.RegisterSearchProvider({ key = "bis", label = "Best in slot", extension = "bis" })
    H.assertNil(w.filters.bis.checkboxOptions, "one provider with no options: no flyout")
    local own = { label = "Compare without Shift", get = function() return false end, set = function() end }
    API.RegisterExtension({ id = "bis", options = { own } })
    H.assertTrue(w.filters.bis.checkboxOptions[1] == own)
    H.assertTrue(w.filters.bis.hasOptions)
end

-- compare (MINOR 16): its rows show the worn piece without Shift.
function tests.compare_aValueOrAskedEachHover()
    local _, ns, API = fresh()
    wired(ns)
    API.RegisterExtension({ id = "bis", name = "BiS", icon = 1 })
    raises(function() API.RegisterSearchProvider({ key = "x", label = "X", extension = "bis", compare = "yes" }) end,
        "compare must be a boolean or a function")
    local on = false
    API.RegisterSearchProvider({ key = "bis", label = "Best in slot", extension = "bis",
        compare = function(row) return on and row.itemID ~= nil end })
    local p, row = ns.Extensions.Provider("bis"), { itemID = 7728 }
    H.assertFalse(ns.Extensions.CompareAlways(p, row), "its switch off: Shift as ever")
    on = true
    H.assertTrue(ns.Extensions.CompareAlways(p, row), "asked again at the next hover")
    H.assertFalse(ns.Extensions.CompareAlways(p, {}), "per row")
    API.RegisterSearchProvider({ key = "wish", label = "Wish lists", extension = "bis", compare = true })
    H.assertTrue(ns.Extensions.CompareAlways(ns.Extensions.Provider("wish"), row))
    H.assertFalse(ns.Extensions.CompareAlways(nil, row), "a row of no provider")
end

local pass, fail, failures = H.runSuite("ExtensionsAPI", tests)
return { pass = pass, fail = fail, failures = failures }
