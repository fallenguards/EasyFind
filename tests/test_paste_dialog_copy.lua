-- The dialog with a text to copy (the bug report, /ef status): it scrolls by
-- the wheel over its text, by its bar and by its caret, says more lies
-- below, and has Select all (2026-12-09: "no select all button and no
-- scroll").
local H = require("Harness")

local function Dialog()
    local fh = assert(io.open(H.ADDON_ROOT .. "/Shared/Utils.lua", "rb"))
    local src = fh:read("a"):gsub("\r\n", "\n")
    fh:close()
    local s = assert(src:find("local function BuildPasteDialog", 1, true))
    local e = assert(src:find("\nend\nend\n", s, true))
    return src:sub(s, e)
end

local tests = {}

function tests.itsText_scrollsByWheelBarAndCaret()
    local src = Dialog()
    H.assertTrue(src:find("editBox:EnableMouseWheel(true)", 1, true) ~= nil, "the wheel over the text")
    H.assertTrue(src:find('editBox:SetScript("OnCursorChanged"', 1, true) ~= nil, "the caret kept in view")
    H.assertTrue(src:find("moreBelow = true", 1, true) ~= nil, "a chevron while more lies below")
    H.assertTrue(src:find("f.bar:SetShown(more)", 1, true) ~= nil, "the bar shown when the text runs past")
end

function tests.aTextToCopy_hasSelectAll()
    local src = Dialog()
    H.assertTrue(src:find('L["PASTE_SELECT_ALL"]', 1, true) ~= nil, "the button")
    H.assertTrue(src:find("f.selectBtn:SetShown(copy)", 1, true) ~= nil, "only with a text to copy")
end

local pass, fail, failures = H.runSuite("PasteDialogCopy", tests)
return { pass = pass, fail = fail, failures = failures }
