-- Notes' settings in EasyFind's save (Core/Extensions.lua): one control
-- each, for the page shown before the extension loads and for the
-- extension's own page, which takes it over when it loads. That page had
-- lost them, the tooltip hint's switch among them (2026-11-23: "why no way
-- to hide the tip for ctrl+right click to set note"), and then showed them
-- as one long column (2026-11-30: "why so many rows for the same thing ...
-- why not properly section things"): the page is in sections, and the
-- switches of a kind share a row of ticks.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

-- The notes block of Core/Extensions.lua with a kit that writes down
-- what a page asks of it.
local function Load(kitHas)
    local src = Read("Core/Extensions.lua")
    local s = assert(src:find("local NOTES_SAVE_SWITCHES = {", 1, true))
    local e = assert(src:find('API.RegisterExtension({\n    id = "notes"', s, true))
    local made = {}
    local function Control(kind, label, extra)
        local c = { kind = kind, label = label, extra = extra, SetPoint = function() end, SetScript = function() end }
        made[#made + 1] = c
        return c
    end
    local kit = {
        Title = function() return Control("title") end,
        Checkbox = function(_, label) return Control("check", label) end,
        Choice = function(_, label) return Control("choice", label) end,
        Button = function(_, label) return Control("button", label) end,
    }
    if kitHas ~= false then
        kit.Section = function(_, title) return Control("section", title) end
        kit.Checks = function(_, label, items) return Control("checks", label, items) end
    end
    local db = {}
    local env = setmetatable({
        L = setmetatable({}, { __index = function(_, k) return k end }),
        EasyFind = { db = db },
        API = { HasAction = function() return false end, OpenExtension = function() end },
        ns = {
            NOTE_CLICKS = { "CTRL", "ALT", "off" },
            NoteClickText = function(click) return click ~= "off" and click or nil end,
            NoteClick = function() return db.notesClick or "CTRL" end,
            SettingsRows = { Under = function(heading, name) return heading .. ": " .. name end },
        },
    }, { __index = _G })
    local build = assert(load(src:sub(s, e - 1) .. "\nreturn BuildNotesSettings", "=Extensions.lua notes", "t", env))()
    return env.ns, build, kit, made, db
end

local function Labels(made, kind)
    local out = {}
    for _, c in ipairs(made) do
        if c.kind == kind then out[#out + 1] = c.label end
    end
    return out
end

local tests = {}

function tests.thePage_isInSections()
    local _, build, kit, made = Load()
    build({}, kit)
    H.assertEq(table.concat(Labels(made, "section"), ","),
        "NOTES_SEC_MAKING,NOTES_SEC_SHOWN,NOTES_SEC_LIST,NOTES_SEC_SHOPPING")
end

function tests.whereNotesShow_isOneRowOfTicks()
    local _, build, kit, made = Load()
    build({}, kit)
    local shown
    for _, c in ipairs(made) do
        if c.kind == "checks" and c.label == "NOTES_OPT_SHOW_ON" then shown = c end
    end
    assert(shown, "a Show notes on row")
    local ticks = {}
    for i, item in ipairs(shown.extra) do ticks[i] = item.label end
    H.assertEq(table.concat(ticks, ","), "NOTES_OPT_ON_TOOLTIPS,NOTES_OPT_ON_CHAT_NAMES,NOTES_OPT_ON_BAR")
    for _, label in ipairs(Labels(made, "check")) do
        H.assertTrue(label ~= "NOTES_OPT_TOOLTIPS" and label ~= "NOTES_OPT_CHAT_NAMES", "no row of its own beside it")
    end
end

function tests.aTick_writesItsSwitch()
    local _, build, kit, made, db = Load()
    build({}, kit)
    for _, c in ipairs(made) do
        if c.kind == "checks" and c.label == "NOTES_OPT_SHOW_ON" then
            H.assertTrue(c.extra[1].get(), "on until switched off")
            c.extra[1].set(false)
        end
    end
    H.assertEq(db.notesTooltips, false)
end

function tests.everySwitch_isOnThePageOnce()
    local ns, build, kit, made = Load()
    build({}, kit)
    local seen = {}
    for _, c in ipairs(made) do
        if c.kind == "check" or c.kind == "choice" then seen[c.label] = (seen[c.label] or 0) + 1 end
        for _, item in ipairs(c.kind == "checks" and c.extra or {}) do seen[item.label] = (seen[item.label] or 0) + 1 end
    end
    for _, label in ipairs({ "NOTES_OPT_HERE", "NOTES_OPT_PLAYER_MENU", "NOTES_OPT_CLICK_HINT", "NOTES_OPT_SHOP_OFFER",
                             "NOTES_OPT_CLICK", "NOTES_OPT_ON_TOOLTIPS", "NOTES_OPT_ON_CHAT_NAMES", "NOTES_OPT_ON_BAR",
                             "NOTES_OPT_PRICES_LINES", "NOTES_OPT_PRICES_TOTAL" }) do
        H.assertEq(seen[label], 1, label)
    end
    -- One name per section, each a control.
    for _, section in ipairs(ns.NOTES_SECTIONS) do
        for i = 2, #section do H.assertEq(type(ns.NotesControl[section[i]]), "function", section[i]) end
    end
end

-- The search bar's rows: a tick is named under its row, so the window
-- opens at the row that holds it.
function tests.theBarsRows_nameATickUnderItsRow()
    local ns = Load()
    local names = {}
    for _, row in ipairs(ns.NotesSaveSwitchRows()) do names[row.name] = row.control.kind end
    H.assertEq(names["NOTES_OPT_SHOW_ON: NOTES_OPT_ON_TOOLTIPS"], "check")
    H.assertEq(names["NOTES_OPT_SHOW_ON: NOTES_OPT_ON_BAR"], "check")
    H.assertEq(names["NOTES_OPT_PRICES: NOTES_OPT_PRICES_TOTAL"], "check")
    H.assertEq(names["NOTES_OPT_CLICK_HINT"], "check", "the tooltip hint, a row of its own")
    H.assertEq(names["NOTES_OPT_CLICK"], "choice")
end

-- An extension built for the column (ns.NotesSaveSwitches) still gets
-- every control, and a window without the shared rows gets none of them.
function tests.theOldColumn_stillHoldsThemAll()
    local ns, _, kit, made = Load()
    ns.NotesSaveSwitches({}, kit, { SetPoint = function() end })
    H.assertEq(#Labels(made, "check"), 4)
    H.assertEq(#Labels(made, "checks"), 2)
    H.assertEq(#Labels(made, "section"), 0, "a column has no headings")
    local _, build, oldKit, oldMade = Load(false)
    build({}, oldKit)
    H.assertEq(#Labels(oldMade, "checks"), 0)
end

-- A row's label has room for about 28 Latin letters beside its control
-- (a CJK or Hangul character two): "Open on the notes for where you are"
-- was cut to "...where y..." in the window (2026-11-30).
local function Width(text)
    local w = 0
    for _, code in utf8.codes(text) do
        w = w + ((code >= 0x1100 and code <= 0x11FF or code >= 0x2E80) and 2 or 1)
    end
    return w
end

function tests.theNewRowLabels_fitTheirRow()
    for _, locale in ipairs({ "enUS", "deDE", "esES", "esMX", "frFR", "itIT", "koKR", "ptBR", "ruRU", "zhCN", "zhTW" }) do
        local text = Read("Locales/" .. locale .. ".lua")
        for _, key in ipairs({ "NOTES_OPT_SHOW_ON", "NOTES_OPT_PRICES" }) do
            local label = assert(text:match('L%["' .. key .. '"%]%s*= "(.-)"\n'), locale .. " " .. key)
            H.assertTrue(Width(label) <= 28, locale .. " " .. key .. " is " .. Width(label) .. " wide: " .. label)
        end
    end
    local here = assert(Read("Locales/enUS.lua"):match('L%["NOTES_OPT_HERE"%]%s*= "(.-)"\n'))
    H.assertTrue(Width(here) <= 28, "enUS NOTES_OPT_HERE is " .. Width(here) .. " wide")
end

-- In a section, the rows of a kind stand together: its dropdowns and
-- number rows first, then its switches (2026-11-30: "why are they not
-- like all dropdowns by each other and radios by each other, for a given
-- section").
function tests.inASection_theSwitchesComeAfterTheDropdowns()
    local _, build, kit, made = Load()
    build({}, kit)
    local switched
    for _, c in ipairs(made) do
        if c.kind == "section" then
            switched = nil
        elseif c.kind == "check" then
            switched = c.label
        elseif c.kind == "choice" or c.kind == "checks" then
            H.assertNil(switched, tostring(c.label) .. " stands under the switch " .. tostring(switched))
        end
    end
end

-- Reset to default on the notes page: every switch kept here, the click
-- and the price source back as a new install has them.
function tests.theReset_putsEverySwitchBack()
    local ns, _, _, _, db = Load()
    for _, row in ipairs(ns.NotesSaveSwitchRows()) do
        if row.control.kind == "check" then row.control.set(false) end
    end
    db.notesClick, db.notesPriceSource, db.kept = "ALT", "auctionator", "not a notes switch"
    ns.NotesResetSwitches()
    for _, row in ipairs(ns.NotesSaveSwitchRows()) do
        if row.control.kind == "check" then H.assertEq(row.control.get(), true, row.name) end
    end
    H.assertNil(db.notesClick, "the click")
    H.assertNil(db.notesPriceSource, "the price source")
    H.assertEq(db.kept, "not a notes switch", "nothing else touched")
    local src = Read("Core/Extensions.lua")
    H.assertTrue(src:find('settings = BuildNotesSettings, resetSettings = ns.NotesResetSwitches', 1, true) ~= nil,
        "the page's Reset to default button is wired to it")
end

local pass, fail, failures = H.runSuite("NotesSaveSwitches", tests)
return { pass = pass, fail = fail, failures = failures }
