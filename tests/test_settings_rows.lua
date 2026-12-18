-- EasyFind's own settings rows in the search bar come from declarations
-- (Core/SettingsRows.lua, each extension's settingsRows), not from the
-- built options window: building it at login was a 220 ms frame. Every
-- control in the window is a row, the 68 the window gave stay (fixture from
-- /efd optrows), every row works with no window, and the feed never loads it.
local H = require("Harness")

local function source(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a")
    f:close()
    return src
end

local function slice(src, from, to)
    local s = assert(src:find(from, 1, true), from .. " not found")
    local e = assert(src:find(to, s + #from, true), to .. " not found")
    return src:sub(s, e - 1)
end

local function Setup()
    local env = H.newEnv()
    env.EasyFind = { db = {}, API = {}, UpdateMinimapButton = function() end }
    local ns = H.newNs(env)
    ns.L = {}
    assert(loadfile(H.ADDON_ROOT .. "/Locales/enUS.lua", "t", env))("EasyFind", ns)
    setmetatable(ns.L, { __index = function(_, k) return k end })
    ns.UI_THEME_ORDER = { "Black", "Midnight", "Classic" }
    ns.FONT_CHOICES = { "Default", "Inter" }
    ns.WOWHEAD_LOCALES = { { value = "auto", label = "Auto" }, { value = "en", label = "English" } }
    ns.VISIBILITY_AUTO, ns.VISIBILITY_SMART, ns.VISIBILITY_ALWAYS = 1, 2, 3
    ns.GetVisibilityMode = function() return 1 end
    ns.SetVisibilityMode = function() end
    ns.RESULT_ROWS_MIN, ns.RESULT_ROWS_MAX = 4, 12
    ns.DEFAULT_FONT_SIZE, ns.SEARCH_WINDOW_ALPHA = 0.9, 0.95
    ns.ThemeHasChrome = function() return true end
    ns.CLASSIC_TREES = {}
    ns.Caps = { iconSearch = true }
    ns.IsCompanionLoadable = function() return true end
    ns.Profiles = {
        SECTIONS = { { id = "settings" }, { id = "aliases" } },
        Names = function() return { "Default", "Raid" } end, Suggestions = function() return {} end,
        DisplayName = function(_, name) return name end, Active = function() return "Default" end,
        ClassSpecs = function() return { { id = 62, name = "Arcane" } } end,
        SpecProfile = function() return "Default" end, SetSpecProfile = function() end,
        SpecProfilesEnabled = function() return false end, SetSpecProfilesEnabled = function() end,
        ExportIncluded = function() return true end, SetExportIncluded = function() end,
        Pick = function() end,
    }
    local menu = { rows = 6, labels = "right", labelSize = 1, iconSize = 1 }
    ns.AppsMenu = { Settings = function() return menu end, LABEL_POSITIONS = { "right", "below", "above", "left", "hidden" },
        ROWS_CHOICES = { 4, 6, 8, 10, 12 }, ROWS_DEFAULT = 6,
        ICON_SIZES = { { "OPT_FONT_SMALL", 0.85 }, { "OPT_FONT_MED", 1 }, { "OPT_FONT_LARGE", 1.25 }, { "OPT_FONT_XL", 1.5 } },
        LABEL_SIZES = { { "OPT_FONT_SMALL", 0.85 }, { "OPT_FONT_MED", 1 }, { "OPT_FONT_LARGE", 1.15 }, { "OPT_FONT_XL", 1.3 } } }
    H.loadModule("Search/Results/Gestures.lua", env, ns)
    ns.ExtensionPages = {
        { id = "notes", name = "Notes" }, { id = "chat", name = "Chat" },
        { id = "clipboard", name = "Clipboard History" },
    }
    H.loadModule("Core/SettingsRows.lua", env, ns)
    return env, ns
end

-- The extensions' row functions, cut from their files with what they read.
local function ExtensionRows(env, ns)
    local L, Utils = ns.L, ns.Utils
    Utils.OffOrNil = function(on) if on then return nil end return false end
    local clipEnv = setmetatable({ L = L, Utils = Utils, Clipboard = { PruneNow = function() end },
        EasyFind = env.EasyFind }, { __index = env })
    local clip = assert(load(slice(source("Apps/Clipboard/Clipboard.lua"), "local SOURCES = {",
        "\nlocal function BuildSettings") .. "\nreturn SettingRows", "=Clipboard rows", "t", clipEnv))()
    return { { "clipboard", "Clipboard History", clip } }
end

local function LabelMatches(label, name)
    if label == name then return true end
    local cut = label:match("^(.-)%.%.%.$")
    return cut ~= nil and cut ~= "" and name:sub(1, #cut) == cut
end

-- forever: the rows as WoW Forever lists them too (its welcome switch).
local function DeclaredRows(forever)
    local env, ns = Setup()
    for _, ext in ipairs(ExtensionRows(env, ns)) do ns.SettingsRows.AddExtension(ext[1], ext[2], ext[3]) end
    if forever then
        ns.Caps = setmetatable({ forever = true }, { __index = ns.Caps or {} })
        -- Forever's map draws EasyFind's entrance icons (MapSearch/InstancePins.lua).
        ns.RefreshInstancePins = ns.RefreshInstancePins or function() end
        ns.InstancePinsLabel = ns.InstancePinsLabel or function() return "Instance Entrances" end
    end
    return ns.SettingsRows.Rows(), env, ns
end

-- A row's name or, for one under a heading ("Heading: name"), its tail;
-- a row of ticks is declared by its ticks, each under its name.
local function Declares(rows, text)
    for _, row in ipairs(rows) do
        if row.name == text or row.name:sub(-(#text + 2)) == ": " .. text
            or row.name:sub(1, #text + 2) == text .. ": " then return true end
    end
    return false
end

local tests = {}

-- The Map tab holds EasyFind's own map markers; the Map Search Tab's
-- controls are its extension's, on its page.
function tests.theMapTabHoldsTheMarkersAlone()
    local rows, _, ns = DeclaredRows(true)
    local L = ns.L
    local tabs = { ["Open Map Search Tab"] = true, [L.MAP_EXT_ENABLE] = true, [L.OPT_SHOW_RECENT_SEARCHES] = true,
        [L.OPT_RECENT_COUNT] = true, [L.MAP_SHOW_PARENTS] = true }
    local onMap = {}
    for _, row in ipairs(rows) do
        H.assertFalse(tabs[row.name] == true, row.name)
        if row.path[1] == L.OPT_TAB_MAP then onMap[#onMap + 1] = row.name end
    end
    H.assertEq(table.concat(onMap, " | "), table.concat({ L.OPT_BLINKING, L.OPT_AUTO_TRACK_RARES,
        L.OPT_AUTO_TRACK_MAP_PINS, L.OPT_AUTO_CLEAR_MAP_PINS, L.OPT_MAP_WAYPOINT_ONLY, "Instance Entrances",
        L.OPT_INSTANCE_PIN_GPS_TIP, L.OPT_RESET_SETTINGS, L.OPT_PIN_HIGHLIGHT, L.OPT_ICON_SIZE }, " | "))
    local panel = source("Apps/Options/OptionsPanel.lua")
    H.assertNil(panel:find("EASYFIND_MAP_FOCUS", 1, true))
    H.assertNotNil(panel:find('IsExtensionRegistered("mapsearch")', 1, true), "the note shows with the extension only")
    H.assertNotNil(panel:find('OpenSettings("mapsearch")', 1, true), "the note's link opens the extension's page")
end

-- Without the Map Search Tab the note says where to get it.
function tests.withoutTheTabTheNoteLinksItsPage()
    local panel = source("Apps/Options/OptionsPanel.lua")
    H.assertNotNil(panel:find('hasTab and L["OPT_MAP_EXT_NOTE"] or L["OPT_MAP_EXT_GET"]', 1, true))
    H.assertNotNil(panel:find('ns.ShowExtensionPageOf("EasyFind_MapSearch")', 1, true), "its link is the link box")
    H.assertNotNil(panel:find('not ns.ExtensionInstalled("EasyFind_MapSearch")', 1, true), "none for one turned off")
    H.assertNotNil(panel:find("hasTab or not EasyFind.db.hideExtensionTips", 1, true), "off with recommendations")
    H.assertNotNil(source("Locales/enUS.lua"):find(
        "Want more map functionality? See the {L:mapext}Map Search Tab and Utilities Extension{/L}.", 1, true))
end

-- The tip to get the GPS shows only without it, so its row does too.
function tests.theGpsTipRowGoesWithTheGps()
    local _, env, ns = DeclaredRows(true)
    local tip = ns.L.OPT_INSTANCE_PIN_GPS_TIP
    H.assertTrue(Declares(ns.SettingsRows.Rows(), tip))
    env.EasyFind.API.HasAction = function(id, action) return id == "gps" and action == "navigate" end
    H.assertFalse(Declares(ns.SettingsRows.Rows(), tip))
end

-- The markers reset from the Map tab, the tab's own from its extension:
-- no key is in both lists.
function tests.theMapsTwoResetsShareNoKey()
    local panel = source("Apps/Options/OptionsPanel.lua")
    local seen, shared = {}, {}
    for key in panel:match("\nlocal MAP_RESET_KEYS = {(.-)\n}"):gmatch('"([%a_][%w_]*)"') do seen[key] = true end
    local pins = 0
    for key in panel:match("\nlocal MAP_PIN_RESET_KEYS = {(.-)\n}"):gmatch('"([%a_][%w_]*)"') do
        pins = pins + 1
        if seen[key] then shared[#shared + 1] = key end
    end
    H.assertEq(pins, 9)
    H.assertEq(table.concat(shared, ", "), "")
end

function tests.theWindowsRowsAllStay()
    local rows = DeclaredRows()
    local baseline = dofile(H.ADDON_ROOT .. "/tests/fixtures/options_rows_baseline.lua")
    local used, missing = {}, {}
    for _, b in ipairs(baseline) do
        -- Chat's, GPS's and Notes' rows are their own repos' to test, as
        -- the Map Search Tab's own two are.
        local map = (b[1] == "Map" and b[3] == "Recent Count") or b[3] == "Open Map Search Tab"
        if not map and b[2] ~= "Chat" and b[2] ~= "GPS" and b[2] ~= "Notes" then
            local found
            for i, row in ipairs(rows) do
                if not used[i] and row.path[1] == b[1] and (row.path[2] or "") == b[2]
                    and row.control.kind == b[4] and LabelMatches(b[3], row.name) then
                    found = i
                    break
                end
            end
            if found then used[found] = true else missing[#missing + 1] = table.concat(b, " | ") end
        end
    end
    H.assertEq(table.concat(missing, "; "), "", "rows the window had and the declarations lack")
end

-- Every labeled control in the window and every action button it
-- registers has a row; a control added without one fails here.
function tests.everyWindowControlIsARow()
    local rows, _, ns = DeclaredRows(true)
    local L = ns.L
    local src = source("Apps/Options/OptionsPanel.lua")
    local missing = {}
    for call, key in src:gmatch("(Create[%a]*Row)%([^\n]-L%[\"([%u%d_]+)\"%]") do
        if call ~= "CreateSettingsRow" and not Declares(rows, (L[key]:gsub(":%s*$", ""))) then
            missing[#missing + 1] = call .. " " .. key
        end
    end
    -- The label is the third argument (a list row's own check has none).
    for key in src:gmatch("CreateCheckbox%([^,\n]+, [^,\n]+, L%[\"([%u%d_]+)\"%]") do
        if not Declares(rows, L[key]) then missing[#missing + 1] = "CreateCheckbox " .. key end
    end
    for key in src:gmatch("AddCheckLine%(L%[\"([%u%d_]+)\"%]") do
        if not Declares(rows, L[key]) then missing[#missing + 1] = "AddCheckLine " .. key end
    end
    local actions = {}
    for _, row in ipairs(rows) do
        if row.control.actionKey then actions[row.control.actionKey] = true end
    end
    for key in src:gmatch("Options:AddAction%(\"([%a]+)\"") do
        if not actions[key] then missing[#missing + 1] = "AddAction " .. key end
    end
    for _, path in ipairs({ "Apps/Clipboard/Clipboard.lua" }) do
        for call, key in source(path):gmatch("kit%.([%a]+)%(page, L%[\"([%u%d_]+)\"%]") do
            if call ~= "Title" and call ~= "Section" and not Declares(rows, L[key]) then
                missing[#missing + 1] = path .. " " .. key
            end
        end
    end
    H.assertEq(table.concat(missing, "; "), "", "controls with no settings row")
end

function tests.everyRowWorksWithNoWindow()
    local rows, env = DeclaredRows()
    local seen = {}
    for _, row in ipairs(rows) do
        local c = row.control
        local label = table.concat(row.path, " | ") .. " | " .. row.name
        H.assertFalse(seen[label] == true, label .. " twice")
        seen[label] = true
        H.assertEq(type(row.open), "function", label .. " open")
        if c.kind == "keybind" then
            H.assertEq(type(c.action), "string", label .. " action")
        elseif c.kind == "button" then
            H.assertEq(type(c.press), "function", label .. " press")
        else
            H.assertNotNil(c.get(), label .. " get")
            if c.kind == "choice" then H.assertTrue(#c.choices > 0, label .. " choices") end
            if c.kind == "slider" then H.assertTrue(c.min < c.max, label .. " range") end
        end
    end
    -- A set writes the saved setting, with no window built.
    for _, row in ipairs(rows) do
        if row.name == "Show Minimap Button" then row.control.set(false) end
        if row.name == "Result rows" then row.control.set(9) end
        if row.name == "Lock Position" then row.control.set(true) end
    end
    H.assertEq(env.EasyFind.db.showMinimapButton, false, "check row writes")
    H.assertEq(env.EasyFind.db.uiResultsRows, 9, "choice row writes")
    H.assertEq(env.EasyFind.db.lockPosition, true, "a once hidden check row writes")
    for _, row in ipairs(rows) do
        if row.name == "Beacon style" then H.assertEq(row.control.get(), "flame", "beacon row reads the beacon's style") end
    end
end

function tests.feedNeverLoadsTheOptionsWindow()
    local feed = slice(source("Core/Main.lua"), 'RegisterSettingsIndex("EasyFind"', "\n    end")
    H.assertFalse(feed:find("RequestOptionsPanel", 1, true) ~= nil, "feed loads the options companion")
    H.assertTrue(feed:find("SettingsRows.Rows", 1, true) ~= nil, "feed reads the declarations")
end

-- Typing "settings" found no row opening EasyFind's window near the top,
-- and "gps settings" none for the extension's page (2026-12-04): a
-- settings word offers that row, the other words naming the page.
local function Openers()
    local _, ns = Setup()
    local opened = {}
    ns.RequestOptionsPanel = function() return true end
    ns.Options = { Show = function() opened[#opened + 1] = "window" end,
                   OpenAtExtension = function(_, id) opened[#opened + 1] = id end }
    ns.Extensions = { Get = function(id) if id == "notes" then return { keywords = { "journal" } } end end }
    local function Names(text)
        local out = {}
        for _, row in ipairs(ns.SettingsRows.OpenerMatches(text, {})) do out[#out + 1] = row.name end
        return table.concat(out, "|")
    end
    return ns, Names, opened
end

function tests.aSettingsWord_offersTheRowOpeningEasyFindsWindow()
    local ns, Names, opened = Openers()
    for _, text in ipairs({ "settings", "Settings", "sett", "options", "config", "easyfind settings",
                            "settings easyfind", "ef options", "easy find settings", "easyf sett" }) do
        H.assertEq(Names(text), "EasyFind Settings", text)
    end
    local row = ns.SettingsRows.OpenerMatches("settings", {})[1]
    H.assertTrue(row.settingsRow and row.noPin and row.noLearn, "a row of its own kind, never pinned or learned")
    row.nativeRun()
    H.assertEq(opened[1], "window", "the click opens the window")
    for _, text in ipairs({ "set", "settle", "setup", "option", "bank", "" }) do
        H.assertEq(Names(text), text == "option" and "EasyFind Settings" or "", text)
    end
end

function tests.anExtensionsNameAndASettingsWord_offerItsPage()
    local ns, Names, opened = Openers()
    H.assertEq(Names("notes settings"), "Notes Settings")
    H.assertEq(Names("settings notes"), "Notes Settings")
    H.assertEq(Names("chat options"), "Chat Settings")
    H.assertEq(Names("journal settings"), "Notes Settings", "one of its words")
    H.assertEq(Names("clipboard settings"), "Clipboard History Settings")
    H.assertEq(Names("history settings"), "Clipboard History Settings", "a word of its name")
    H.assertEq(Names("bank settings"), "", "no page named so: no row")
    H.assertEq(Names("notes"), "", "no settings word: the launcher's, not this")
    H.assertEq(Names("menu settings"), "", "the menu's own page is no extension")
    local row = ns.SettingsRows.OpenerMatches("notes settings", {})[1]
    H.assertEq(row.settingsOf, "notes", "its glyph the extension's")
    row.nativeRun()
    H.assertEq(opened[1], "notes", "the click opens its page")
end

function tests.theOpenerRows_sitInTheLaunchersNameBand()
    local query = source("Search/Query.lua")
    H.assertTrue(query:find("ns.SettingsRows.OpenerMatches(text, wipe(SCRATCH.settingOpeners))", 1, true) ~= nil, "asked each query")
    H.assertTrue(query:find("combined[#combined + 1] = { data = openers[oi], score = LAUNCHER_NAME_SCORE }", 1, true) ~= nil,
        "scored as a launcher's name")
    H.assertTrue(source("Search/Results/ResultState.lua"):find("settingOpeners = {}", 1, true) ~= nil, "its scratch list")
end

local pass, fail, failures = H.runSuite("SettingsRows", tests)
return { pass = pass, fail = fail, failures = failures }
