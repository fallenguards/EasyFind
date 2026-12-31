-- A button for a whole result list (API.RegisterListAction, MINOR 18): the
-- line along the results' bottom asks each action for its words at every
-- new list, pins left out, and has no height when none answers.
local H = require("Harness")

local function Widget()
    local w = { shown = false }
    return setmetatable(w, { __index = function(_, k)
        if k == "Show" then return function(self) self.shown = true end end
        if k == "Hide" then return function(self) self.shown = false end end
        if k == "SetText" then return function(self, text) self.text = text end end
        if k == "SetSize" then return function(self, width, height) self.width, self.height = width, height end end
        if k == "SetShown" then return function(self, on) self.shown = on end end
        if k == "SetPoint" then
            return function(self, point, to, rel, x, y) self.at = { point = point, to = to, rel = rel, x = x, y = y } end
        end
        if k == "SetTextColor" or k == "SetVertexColor" then return function(self, r, g, b) self.color = { r, g, b } end end
        if k == "GetStringHeight" then return function() return 10 end end
        if k == "GetFrameLevel" then return function() return 1 end end
        if k == "CreateFontString" then return function() return Widget() end end
        if k == "GetUnboundedStringWidth" then return nil end
        if k == "SetHeight" then return function(self, height) self.height = height end end
        if k == "SetScript" then return function(self, what, fn) self[what] = fn end end
        if k == "GetStringWidth" then return function(self) return #(self.text or "") * 6 end end
        if k == "GetWidth" then return function(self) return self.width or 0 end end
        if k == "CreateTexture" then return function() return Widget() end end
        return function() end
    end })
end

local function Read(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a")
    f:close()
    return s
end

local function World()
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.CreateFrame = function() return Widget() end
    for _, name in ipairs({ "CreateRoundedRectBorder", "SetRoundedRectBorderShown", "SetRoundedRectRingShown",
                            "SetRoundedRectBarHeight", "SetRoundedRectFill", "ShadeText" }) do
        ns[name] = function() end
    end
    ns.RowHighlight = function() return 0.3, 0.2, 0.1, 0.8 end
    ns.NOTES_ICON_TEX, ns.GPS_ICON_TEX = "notes-glyph", "gps-glyph"
    ns.Results = ns.Results or {}
    ns.Results.GetActiveTheme = function()
        return { pathColor = { 1, 0.8, 0.2 }, pathColorHover = { 1, 1, 0.7 }, chromeGlyph = { 0.9, 0.7, 0.4 },
                 textFaint = { 0.6, 0.5, 0.3 }, separatorColor = { 0.5, 0.4, 0.3, 0.4 }, selectionColor = { 1, 1, 1, 0.2 } }
    end
    ns.Results.SetScaledFont = function(_, text, base) text.font = base end
    ns.Utils.SetIconTexture = function(tex, icon) tex.icon = icon end
    ns.Utils.AttachDelayedTooltip = function(frame, anchor, resolve) frame.tipAnchor, frame.tip = anchor, resolve end
    ns.L["IMPORT_PREVIEW_MORE_FMT"] = "and %d more"
    ns.L["LIST_GET_FMT"] = "Click to get %s."
    ns.L["LIST_COUNT_FMT"], ns.L["LIST_SAVE_CHECKLIST"] = "%d results", "Save as checklist"
    ns.ResultRender = ns.ResultRender or {}
    ns.ResultRender.ResultsWidth = function(_, frame) return frame:GetWidth() end
    ns.Filters.GetQuickFilter = function() return nil end
    ns.ExtensionInstalled = function() return true end
    ns.ExtensionOffered = function() return nil end
    env.EasyFind.db = env.EasyFind.db or {}
    H.loadModule("Search/Results/ListActions.lua", env, ns)
    local API = env.EasyFind.API
    API.RegisterExtension({ id = "auctionator", name = "Auctionator", icon = 7 })
    return ns, API, ns.ListActionStrip, env.EasyFind.db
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
    H.assertEq(Strip.texts[1], "Search", "the line says the 2 at its left")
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
    H.assertEq(Strip.texts[1], "Save")
end

-- One that takes fewer rows than the list has says how many.
function tests.words_aCountStaysWhereItIsNotTheLists()
    local _, API, Strip = World()
    local takes = 2
    API.RegisterListAction({ key = "route", extension = "auctionator", kind = "route",
        label = function() return "Route to the turn-ins (" .. takes .. ")" end, onClick = function() end })
    API.RegisterListAction({ key = "zh", extension = "auctionator",
        label = function() return "\229\173\152（" .. takes .. "）" end, onClick = function() end })
    Strip.Collect(List({ itemID = 1 }, { itemID = 2 }, { itemID = 3 }))
    H.assertEq(Strip.total, 3)
    H.assertEq(Strip.texts[1], "Route to the turn-ins (2)")
    H.assertEq(Strip.texts[2], "\229\173\152（2）")
    takes = 3
    Strip.Collect(List({ itemID = 1 }, { itemID = 2 }, { itemID = 3 }))
    H.assertEq(Strip.texts[1], "Route to the turn-ins")
    H.assertEq(Strip.texts[2], "\229\173\152")
end

-- @quests once had two buttons saving the same quests, one of ALL THE
-- THINGS' extension and one of Questie's.
function tests.checklists_oneAList_theListsOwnElseTheFuller()
    local ns, API, Strip = World()
    API.RegisterExtension({ id = "att", name = "ATT", icon = 8 })
    API.RegisterExtension({ id = "questie", name = "Questie", icon = 9 })
    local scope, att, questie = { key = "quests", extension = "questie" }, 4, 3
    ns.Filters.GetQuickFilter = function() return scope end
    local clicked
    local function Save(id, count)
        API.RegisterListAction({ key = id, extension = id, kind = "checklist", onClick = function() clicked = id end,
            label = function() if count() then return "Save as checklist (" .. count() .. " left)", count() end end })
    end
    Save("att", function() return att end)
    API.RegisterListAction({ key = "route", extension = "auctionator", kind = "route", onClick = function() end,
        label = function() return "Route", 2 end })
    Save("questie", function() return questie end)
    local list = List({ name = "a" }, { name = "b" }, { name = "c" }, { name = "d" })
    local gen = Strip.Collect(list)
    H.assertEq(Strip.n, 2, "one checklist and the route")
    H.assertEq(Strip.defs[1].key, "questie", "the list is Questie's")
    H.assertEq(Strip.texts[1], "Save as checklist (3)", "EasyFind's words, three of the four")
    H.assertEq(Strip.defs[2].key, "route", "the order they registered in")
    H.assertEq(Strip.Collect(list), gen, "the same line again: the render may skip")
    Strip.Click({ efIndex = 1 })
    H.assertEq(clicked, "questie")
    scope = { key = "items" }
    Strip.Collect(list)
    H.assertEq(Strip.defs[1].key, "att", "nobody's list: the one that takes the most")
    H.assertEq(Strip.texts[1], "Save as checklist", "all four, as the line says")
    att = nil
    Strip.Collect(list)
    H.assertEq(Strip.defs[2].key, "questie", "the only one with words")
end

-- No Notes, no GPS: the action says what it would do, names the
-- extension and opens its page; recommendations off, it is not there.
function tests.anActionWithoutItsExtension_opensThatExtensionsPage()
    local ns, API, Strip = World()
    local clicked, page, offered
    ns.ExtensionInstalled = function() return false end
    ns.ExtensionOffered = function(addon) return offered and { addon = addon, project = "store name of " .. addon } or nil end
    ns.ShowExtensionPageOf = function(addon) page = addon end
    local function Add(key, kind)
        API.RegisterListAction({ key = key, extension = "auctionator", kind = kind,
            label = function() return "Words " .. key, 2 end, onClick = function() clicked = key end,
            tooltip = function() return { text = "What " .. key .. " does.", rows = { { name = "a" } } } end })
    end
    Add("list", "checklist")
    Add("trip", "route")
    Add("own")
    local list = List({ name = "a" }, { name = "b" })
    Strip.Collect(list)
    H.assertEq(Strip.n, 1, "recommendations off: only what works")
    H.assertEq(Strip.defs[1].key, "own")
    H.assertFalse(API.ExtensionOffered("EasyFind_GPS"))
    offered = true
    Strip.Collect(list)
    H.assertEq(Strip.n, 3)
    H.assertTrue(API.ExtensionOffered("EasyFind_GPS"))
    local text, names = Strip.Tip({ efIndex = 1 })
    H.assertEq(text, "What list does. Click to get store name of EasyFind_Notes.")
    H.assertEq(names, "a")
    Strip.Click({ efIndex = 1 })
    H.assertEq(page, "EasyFind_Notes")
    Strip.Click({ efIndex = 2 })
    H.assertEq(page, "EasyFind_GPS")
    H.assertEq(clicked, nil, "nothing it cannot do is tried")
    Strip.Click({ efIndex = 3 })
    H.assertEq(clicked, "own")
    H.assertEq(Strip.Tip({ efIndex = 3 }), "What own does.")
end

-- "Hide actions under results" in General.
function tests.hiddenInTheOptions_noLineAndNoActionAsked()
    local _, API, Strip, db = World()
    local asked = 0
    API.RegisterListAction({ key = "a", extension = "auctionator", onClick = print,
        label = function() asked = asked + 1 return "Search" end })
    local frame, list = Widget(), List({ itemID = 1 }, { itemID = 2 })
    frame.width = 400
    local shown = Strip.Collect(list)
    H.assertTrue(Strip.Layout(frame) > 0)
    db.hideListActions = true
    asked = 0
    local hidden = Strip.Collect(list)
    H.assertTrue(hidden ~= shown, "the list draws again without it")
    H.assertEq(asked, 0)
    H.assertEq(Strip.Layout(frame), 0)
    H.assertFalse(Strip.frame.shown)
    db.hideListActions = nil
    H.assertTrue(Strip.Collect(list) ~= hidden, "and back with it")
    H.assertTrue(Strip.Layout(frame) > 0)
end

function tests.theSwitchIsInTheWindowAndSearch()
    local opts, rows = Read("Apps/Options/OptionsPanel.lua"), Read("Core/SettingsRows.lua")
    H.assertTrue(opts:find('CreateCheckbox(sec3, "HideListActions", L["OPT_HIDE_LIST_ACTIONS"],', 1, true) ~= nil, "in General")
    H.assertTrue(opts:find("optionsFrame.listActionsCheckbox:SetChecked(EasyFind.db.hideListActions == true)", 1, true) ~= nil,
        "kept in step")
    H.assertTrue(rows:find('Check(L["OPT_HIDE_LIST_ACTIONS"], L["OPT_HIDE_LIST_ACTIONS_TT"],', 1, true) ~= nil,
        "found from the search bar")
end

function tests.kind_isOneEasyFindKnows()
    local _, API = World()
    local ok = pcall(API.RegisterListAction, { key = "a", extension = "auctionator", label = print, onClick = print,
        kind = "wishlist" })
    H.assertFalse(ok)
    H.assertTrue(API.MINOR >= 27, "the minor an extension asks for")
end

function tests.count_leavesOutHeadings()
    local _, API, Strip = World()
    API.RegisterListAction({ key = "a", extension = "auctionator", label = function() return "Search" end, onClick = print })
    local list = List({ name = "Head" }, { itemID = 1 }, { itemID = 2 })
    list[1].isSectionHeader = true
    Strip.Collect(list)
    H.assertEq(Strip.total, 2)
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
    local height = Strip.Layout(frame)
    H.assertEq(height, 33, "the dividing line, one line of actions, the space under it")
    local cell = Strip.cells[1]
    H.assertEq(cell.icon.icon, 7, "the extension's icon stands before it")
    H.assertEq(cell.button._label.text, "Search auction house")
    H.assertEq(cell.button.at.x + cell.button.width, 392, "against the right edge")
    H.assertEq(Strip.frame.count.text, "2 results")
    H.assertTrue(Strip.frame.count.shown)
    H.assertTrue(Strip.frame.shown)
    cell.button.OnClick(cell.button)
    H.assertEq(clicked, 2, "the click hands over the list")
    H.assertEq(Strip.Place(frame, 20), height)
    H.assertEq(Strip.frame.at.rel, "BOTTOMRIGHT", "along the bottom")
    H.assertEq(Strip.frame.at.y, 20, "over the notice there")
    Strip.Collect(List())
    H.assertEq(Strip.Layout(frame), 0)
    H.assertFalse(Strip.frame.shown, "no action, no line")
    H.assertEq(Strip.Place(frame, 20), 0)
end

function tests.kinds_haveEasyFindsIcons()
    local _, API, Strip = World()
    API.RegisterListAction({ key = "a", extension = "auctionator", kind = "checklist", label = function() return "x", 1 end,
        onClick = print })
    API.RegisterListAction({ key = "b", extension = "auctionator", kind = "route", label = function() return "Route" end,
        onClick = print })
    local frame = Widget()
    frame.width = 400
    Strip.Collect(List({ itemID = 1 }))
    Strip.Layout(frame)
    H.assertEq(Strip.cells[1].icon.icon, "notes-glyph")
    H.assertEq(Strip.cells[1].icon.color[1], 0.9, "in the theme's glyph color")
    H.assertEq(Strip.cells[2].icon.icon, "gps-glyph")
    H.assertFalse(Strip.frame.count.shown, "one row: no count")
end

function tests.hover_paintsTheActionAsARow_andLetsGoWhenHidden()
    local _, API, Strip = World()
    API.RegisterListAction({ key = "a", extension = "auctionator", label = function() return "Search" end, onClick = print })
    local frame = Widget()
    frame.width = 400
    Strip.Collect(List({ itemID = 1 }))
    Strip.Layout(frame)
    local button = Strip.cells[1].button
    H.assertFalse(button.wash.shown)
    button.OnEnter(button)
    H.assertTrue(button.wash.shown)
    H.assertEq(button._label.color[3], 0.7)
    button.OnHide(button)
    H.assertFalse(button.wash.shown, "a button hidden under the mouse gets no leave")
    H.assertEq(button._label.color[3], 0.2)
end

-- A button's hover is its action's own: a sentence and the rows it takes.
local function Hovered(API, Strip, tooltip, ...)
    API.RegisterListAction({ key = "save", extension = "auctionator",
        label = function(rows) return #rows > 0 and "Save as shopping list" or nil end,
        onClick = function() end, tooltip = tooltip })
    local frame = Widget()
    frame.width = 400
    Strip.Collect(List(...))
    Strip.Layout(frame)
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
    H.assertEq(button.tipAnchor, "ANCHOR_BOTTOM", "under the button, clear of the rows")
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
    Strip.Layout(frame)
    H.assertEq(Strip.cells[1].button.width, 184, "inside the window's insets")
    H.assertEq(Strip.cells[1].button.at.x, 8)
end

-- The count gives way first, then the actions take another line.
function tests.layout_lessRoom_theCountGoes_thenALineMore()
    local _, API, Strip = World()
    for _, key in ipairs({ "one", "two" }) do
        API.RegisterListAction({ key = key, extension = "auctionator", label = function() return "Save as a list" end,
            onClick = function() end })
    end
    local frame = Widget()
    Strip.Collect(List({ itemID = 1 }, { itemID = 2 }))
    frame.width = 400
    local one = Strip.Layout(frame)
    H.assertTrue(Strip.frame.count.shown)
    frame.width = 270
    H.assertEq(Strip.Layout(frame), one, "still one line")
    H.assertFalse(Strip.frame.count.shown, "no room for the count")
    H.assertTrue(Strip.cells[1].button.at.x >= 8)
    H.assertEq(Strip.cells[1].button.at.y, Strip.cells[2].button.at.y)
    frame.width = 200
    H.assertEq(Strip.Layout(frame), one + 22, "a second line")
    H.assertTrue(Strip.cells[2].button.at.y < Strip.cells[1].button.at.y)
    H.assertEq(Strip.cells[1].button.at.x, Strip.cells[2].button.at.x, "both against the right edge")
end

function tests.theRender_countsTheStrip()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Results/Render/Core.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    H.assertTrue(src:find("last.listActions == listActions", 1, true) ~= nil, "new buttons are a new render")
    H.assertTrue(src:find("strip.Place(resultsFrame, footerBand)", 1, true) ~= nil, "the rows end over it")
    H.assertTrue(src:find("padT = padT + ns.ListActionStrip", 1, true) == nil, "and start where they always do")
    H.assertTrue(src:find("local bottom = actionBand > 0 and actionBand or padB", 1, true) ~= nil,
        "a window near the screen's edge counts it")
    local at = assert(src:find("function Render:ExtendResults", 1, true))
    local extend = src:sub(at)
    H.assertTrue(extend:find("strip.Collect(hierarchical)", 1, true) ~= nil and extend:find("strip.Layout(resultsFrame) ~= height", 1, true) ~= nil,
        "the later rows are counted too")
end

local pass, fail, failures = H.runSuite("ListActions", tests)
return { pass = pass, fail = fail, failures = failures }
