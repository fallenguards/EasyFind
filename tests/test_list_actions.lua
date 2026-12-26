-- A button for a whole result list (API.RegisterListAction, MINOR 18): the
-- strip above the first row asks each action for its words at every new
-- list, pins left out, and has no height when none answers ("a button ...
-- to scan the ah for the full list of results", 2026-12-10).
local H = require("Harness")

local function Widget()
    local w = { shown = false }
    return setmetatable(w, { __index = function(_, k)
        if k == "Show" then return function(self) self.shown = true end end
        if k == "Hide" then return function(self) self.shown = false end end
        if k == "SetText" then return function(self, text) self.text = text end end
        if k == "SetSize" then return function(self, width, height) self.width, self.height = width, height end end
        if k == "SetHeight" then return function(self, height) self.height = height end end
        if k == "SetScript" then return function(self, what, fn) self[what] = fn end end
        if k == "GetStringWidth" then return function(self) return #(self.text or "") * 6 end end
        if k == "GetWidth" then return function(self) return self.width or 0 end end
        if k == "CreateTexture" then return function() return Widget() end end
        return function() end
    end })
end

local function World()
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.CreateFrame = function() return Widget() end
    ns.CreateModernButton = function()
        local button = Widget()
        button._label = Widget()
        return button
    end
    ns.Utils.SetIconTexture = function(tex, icon) tex.icon = icon end
    ns.Utils.AttachDelayedTooltip = function(frame, anchor, resolve) frame.tipAnchor, frame.tip = anchor, resolve end
    ns.L["IMPORT_PREVIEW_MORE_FMT"] = "and %d more"
    ns.ResultRender = ns.ResultRender or {}
    ns.ResultRender.ResultsWidth = function(_, frame) return frame:GetWidth() end
    ns.Filters.GetQuickFilter = function() return nil end
    H.loadModule("Search/Results/ListActions.lua", env, ns)
    local API = env.EasyFind.API
    API.RegisterExtension({ id = "auctionator", name = "Auctionator", icon = 7 })
    return ns, API, ns.ListActionStrip
end

local function List(...)
    local out = {}
    for i, data in ipairs({ ... }) do out[i] = { data = data, isPinned = data.pin } end
    return out
end

local tests = {}

function tests.register_needsItsExtensionAndBothFunctions()
    local _, API = World()
    local ok = pcall(API.RegisterListAction, { key = "a", extension = "nobody", label = print, onClick = print })
    H.assertFalse(ok, "an unregistered extension is refused")
    ok = pcall(API.RegisterListAction, { key = "a", extension = "auctionator", label = "words", onClick = print })
    H.assertFalse(ok, "label is a function")
    H.assertTrue(API.RegisterListAction({ key = "a", extension = "auctionator", label = print, onClick = print }))
end

function tests.collect_asksEachAction_pinsLeftOut()
    local ns, API, Strip = World()
    local seen
    API.RegisterListAction({ key = "search", extension = "auctionator",
        label = function(rows) seen = #rows return #rows >= 2 and ("Search (" .. #rows .. ")") or nil end,
        onClick = function() end })
    API.RegisterListAction({ key = "quiet", extension = "auctionator", label = function() return nil end,
        onClick = function() end })
    local gen = Strip.Collect(List({ itemID = 1 }, { itemID = 2, pin = true }, { itemID = 3 }))
    H.assertEq(seen, 2, "the pinned row is not the list's")
    H.assertEq(Strip.n, 1, "the action with no words has no button")
    H.assertEq(Strip.texts[1], "Search (2)")
    H.assertEq(Strip.Collect(List({ itemID = 1 }, { itemID = 3 })), gen, "the same buttons: the render may skip")
    H.assertTrue(Strip.Collect(List({ itemID = 1 }, { itemID = 3 }, { itemID = 4 })) ~= gen, "new words: a new render")
    H.assertTrue(Strip.Collect(List({ itemID = 1 })) ~= gen)
    H.assertEq(Strip.n, 0)
    H.assertEq(#ns.Extensions.ListActions, 2)
end

function tests.collect_saysWhetherTheListIsAScopesOrAPlainSearch()
    local ns, API, Strip = World()
    local said
    API.RegisterListAction({ key = "save", extension = "auctionator",
        label = function(_, scoped) said = scoped return scoped and "Save (2)" or nil end,
        onClick = function() end })
    local active
    ns.Filters.GetQuickFilter = function() return active end
    local gen = Strip.Collect(List({ itemID = 1 }, { itemID = 2 }))
    H.assertEq(said, false, "a plain search")
    H.assertEq(Strip.n, 0)
    active = { key = "mounts" }
    H.assertTrue(Strip.Collect(List({ itemID = 1 }, { itemID = 2 })) ~= gen, "the same rows under a scope: a new render")
    H.assertEq(said, true, "a scope's list")
    H.assertEq(Strip.texts[1], "Save (2)")
end

function tests.registeringAKeyAgain_replacesIt()
    local ns, API = World()
    API.RegisterListAction({ key = "search", extension = "auctionator", label = print, onClick = print })
    local second = { key = "search", extension = "auctionator", label = print, onClick = print }
    API.RegisterListAction(second)
    H.assertEq(#ns.Extensions.ListActions, 1)
    H.assertTrue(ns.Extensions.ListActions[1] == second)
end

function tests.layout_aButtonWithItsExtensionsIcon_noHeightWithout()
    local _, API, Strip = World()
    local clicked
    API.RegisterListAction({ key = "search", extension = "auctionator",
        label = function(rows) return #rows > 0 and "Search auction house (2)" or nil end,
        onClick = function(rows) clicked = #rows end })
    local frame = Widget()
    frame.width = 400
    Strip.Collect(List({ itemID = 1 }, { itemID = 2 }))
    H.assertEq(Strip.Layout(frame, 8), 26, "a button's height and the gap under it")
    local cell = Strip.cells[1]
    H.assertEq(cell.icon.icon, 7, "the extension's icon stands before it")
    H.assertEq(cell.button.text, "Search auction house (2)")
    H.assertTrue(Strip.frame.shown)
    cell.button.OnClick(cell.button)
    H.assertEq(clicked, 2, "the click hands over the list")
    Strip.Collect(List())
    H.assertEq(Strip.Layout(frame, 8), 0)
    H.assertFalse(Strip.frame.shown, "no action, no strip")
end

-- A button's hover is its action's own: a sentence and the rows it takes.
local function Hovered(API, Strip, tooltip, ...)
    API.RegisterListAction({ key = "save", extension = "auctionator",
        label = function(rows) return #rows > 0 and "Save as shopping list" or nil end,
        onClick = function() end, tooltip = tooltip })
    local frame = Widget()
    frame.width = 400
    Strip.Collect(List(...))
    Strip.Layout(frame, 8)
    return Strip.cells[1].button
end

function tests.register_aTooltipIsAFunction()
    local _, API = World()
    local ok = pcall(API.RegisterListAction, { key = "a", extension = "auctionator", label = print, onClick = print,
        tooltip = "words" })
    H.assertFalse(ok, "a string is refused")
    H.assertTrue(API.MINOR >= 23, "the minor an extension asks for")
end

function tests.hover_theSentenceOverTheNamesOfTheRowsItTakes()
    local _, API, Strip = World()
    local asked
    local button = Hovered(API, Strip, function(rows, scoped)
        asked = scoped
        return { text = "Saves these as a shopping list.", rows = { rows[1], rows[3] } }
    end, { itemID = 1, name = "Raptor Egg" }, { name = "Booty Bay" }, { itemID = 3, name = "Raptor Hide" })
    H.assertEq(button.tipAnchor, "ANCHOR_TOP", "above the button, clear of the rows")
    local title, body, note = button.tip(button)
    H.assertEq(title, "Saves these as a shopping list.")
    H.assertEq(body, "Raptor Egg\nRaptor Hide", "the rows it takes, by name")
    H.assertEq(note, nil, "ten or fewer: no count")
    H.assertEq(asked, false, "a plain search is said as one")
end

function tests.hover_pastTenNames_aCountOfTheRest_andAShorterListAfter()
    local _, API, Strip = World()
    local take = 13
    local list = {}
    for i = 1, 13 do list[i] = { itemID = i, name = "Item " .. i } end
    local button = Hovered(API, Strip, function(rows)
        local out = {}
        for i = 1, take do out[i] = rows[i] end
        return { rows = out }
    end, (table.unpack or unpack)(list))
    local title, body, note = button.tip(button)
    H.assertEq(title, nil, "no sentence given, none shown")
    H.assertEq(select(2, body:gsub("\n", "\n")), 9, "ten names")
    H.assertTrue(body:find("Item 10", 1, true) ~= nil and body:find("Item 11", 1, true) == nil)
    H.assertEq(note, "and 3 more")
    take = 2
    title, body, note = button.tip(button)
    H.assertEq(title, nil)
    H.assertEq(body, "Item 1\nItem 2", "the longer list's names are gone")
    H.assertEq(note, nil)
end

function tests.hover_aSentenceAlone_andNoneWithoutATooltip()
    local _, API, Strip = World()
    local button = Hovered(API, Strip, function() return "Searches them all at once." end, { itemID = 1, name = "Raptor Egg" })
    local title, body, note = button.tip(button)
    H.assertEq(title, "Searches them all at once.")
    H.assertEq(body, nil)
    H.assertEq(note, nil)
    button = Hovered(API, Strip, nil, { itemID = 1, name = "Raptor Egg" })
    H.assertEq(button.tip(button), nil, "an action without one shows nothing")
end

function tests.layout_aNarrowWindow_cutsTheButtonToIt()
    local _, API, Strip = World()
    API.RegisterListAction({ key = "search", extension = "auctionator",
        label = function() return ("a very long label "):rep(6) end, onClick = function() end })
    local frame = Widget()
    frame.width = 200
    Strip.Collect(List({ itemID = 1 }))
    Strip.Layout(frame, 8)
    H.assertTrue(Strip.cells[1].button.width <= 200 - 24 - 18, "icon and button stay inside the window's insets")
end

function tests.theRender_countsTheStrip()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Results/Render/Core.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    H.assertTrue(src:find("last.listActions == listActions", 1, true) ~= nil, "new buttons are a new render")
    H.assertTrue(src:find("padT = padT + ns.ListActionStrip.Layout(resultsFrame, padT)", 1, true) ~= nil, "rows start under it")
    local at = assert(src:find("function Render:ExtendResults", 1, true))
    local extend = src:sub(at)
    H.assertTrue(extend:find("strip.Collect(hierarchical) ~= headSig.listActions", 1, true) ~= nil,
        "the later rows are counted too")
end

local pass, fail, failures = H.runSuite("ListActions", tests)
return { pass = pass, fail = fail, failures = failures }
