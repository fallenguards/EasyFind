-- Clipboard History's settings page (Apps/Clipboard/Clipboard.lua): in
-- sections, what it records as one row of ticks, and in each section the
-- dropdowns and buttons before the switches (2026-11-30: "why are they
-- not like all dropdowns by each other and radios by each other, for a
-- given section").
local H = require("Harness")

local function Build()
    local f = assert(io.open(H.ADDON_ROOT .. "/Apps/Clipboard/Clipboard.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local SOURCES = {", 1, true))
    local e = assert(src:find("-- The extension: its list is the @clipboard scope", s, true))
    local made = {}
    local function Row(kind, label, extra)
        local r = { kind = kind, label = label, extra = extra }
        made[#made + 1] = r
        return setmetatable(r, { __index = function() return function() end end })
    end
    local kit = {
        ROW_WIDTH = 400, BUTTON_WIDTH = 150,
        Title = function() return Row("title") end,
        Section = function(_, title) return Row("section", title) end,
        Checks = function(_, label, items) return Row("checks", label, items) end,
        Choice = function(_, label) return Row("choice", label) end,
        Keybind = function(_, label) return Row("keybind", label) end,
        Checkbox = function(_, label) return Row("check", label) end,
        Button = function(_, label) return Row("button", label) end,
    }
    local db, pruned = {}, { n = 0 }
    local env = setmetatable({
        L = setmetatable({}, { __index = function(_, k) return k end }),
        Utils = { sformat = string.format }, EasyFind = { db = db },
        ns = { DB_DEFAULTS = { clipboardCopied = true, clipboardPasted = true, clipboardChat = false,
                               clipboardWhispers = false, clipboardSent = false, clipboardLastCopiedRow = false } },
        Clipboard = { PruneNow = function() pruned.n = pruned.n + 1 end }, CreateFrame = function() return Row("frame") end,
    }, { __index = _G })
    local build, rows, reset = assert(load(src:sub(s, e - 1) .. "\nreturn BuildSettings, SettingRows, ResetSettings",
        "=Clipboard.lua settings", "t", env))()
    build({}, kit)
    return made, rows(), db, reset, pruned, src
end

local tests = {}

function tests.thePage_isInSections_withOneRowOfWhatItRecords()
    local made = Build()
    local sections, ticks = {}, nil
    for _, r in ipairs(made) do
        if r.kind == "section" then sections[#sections + 1] = r.label end
        if r.kind == "checks" then ticks = r end
    end
    H.assertEq(table.concat(sections, ","), "CLIP_SEC_RECORD,CLIP_SEC_KEEP,CLIP_SEC_OPEN")
    H.assertEq(ticks.label, "CLIP_OPT_RECORD")
    H.assertEq(#ticks.extra, 5, "copies, pastes, chat links, whispers, sent")
end

function tests.inASection_theSwitchesComeAfterTheDropdowns()
    local switched
    for _, r in ipairs((Build())) do
        if r.kind == "section" then
            switched = nil
        elseif r.kind == "check" then
            switched = r.label
        elseif r.kind == "choice" or r.kind == "checks" or r.kind == "keybind" then
            H.assertNil(switched, tostring(r.label) .. " stands under the switch " .. tostring(switched))
        end
    end
end

-- A tick is named under its row in the search bar, and writes its switch.
function tests.aTick_isNamedUnderItsRow_andWritesItsSwitch()
    local made, rows, db = Build()
    H.assertEq(rows[1].name, "CLIP_OPT_RECORD: CLIP_REC_COPIES")
    for _, r in ipairs(made) do
        if r.kind == "checks" then r.extra[1].set(false) end
    end
    H.assertEq(db.clipboardCopied, false)
    H.assertEq(rows.last.name, "CLIP_OPT_LAST_ROW", "the empty bar's row keeps its own")
end

function tests.theReset_putsThePagesSettingsBack_andLeavesTheRest()
    local _, rows, db, reset, pruned = Build()
    db.clipboardCopied, db.clipboardChat, db.clipboardLastCopiedRow = false, true, true
    db.clipboardMaxEntries, db.clipboardMaxDays = 1000, 0
    db.clipboardKindUrl, db.uiTheme = false, "Black"
    reset()
    H.assertEq(db.clipboardCopied, true, "copies recorded again")
    H.assertEq(db.clipboardChat, false, "chat links off again")
    H.assertEq(db.clipboardLastCopiedRow, false)
    H.assertEq(rows.keepCount.control.get(), 200)
    H.assertEq(rows.keepDays.control.get(), 30)
    H.assertEq(db.clipboardKindUrl, false, "the list's view switches are the filter menu's")
    H.assertEq(db.uiTheme, "Black")
    H.assertEq(pruned.n, 1, "the list follows the limits, as a pick in the dropdown does")
end

function tests.theReset_isThePagesResetToDefault()
    local _, _, _, _, _, src = Build()
    H.assertTrue(src:find("settings = BuildSettings, settingsRows = SettingRows, resetSettings = ResetSettings", 1, true) ~= nil)
end

local pass, fail, failures = H.runSuite("ClipboardSettingsPage", tests)
return { pass = pass, fail = fail, failures = failures }
