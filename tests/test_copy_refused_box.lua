-- Ctrl+C in an edit box (Shared/Utils.lua ReportCopiedSelection): the
-- selection is found by writing to the box, and the client lets no addon
-- write to some (the group finder's listing boxes): "EditBox:Insert(): Call
-- is illegal when disabled by security settings" on every copy there.
local H = require("Harness")

local function Load()
    local f = assert(io.open(H.ADDON_ROOT .. "/Shared/Utils.lua", "rb"))
    local src = f:read("*a")
    f:close()
    local s = assert(src:find("local function ReportCopiedSelection(editBox)", 1, true))
    local a = assert(src:find("function Utils.AttachCopyWatch(editBox)", s, true))
    local _, e = assert(src:find("\nend\r?\n", a))
    local copied = {}
    local Utils = { SafeAfter = function(_, fn) fn() end,
                    OnClipboardCopied = function(text) copied[#copied + 1] = text end }
    local env = setmetatable({ Utils = Utils, ssub = string.sub, IsControlKeyDown = function() return true end },
        { __index = _G })
    assert(load(src:sub(s, e), "=Shared/Utils.lua copy", "t", env))()
    return Utils, copied
end

-- A box holding text with a stretch of it highlighted; refuses: the
-- client's own, written to by no addon.
local function Box(text, from, to, refuses)
    local box = { text = text, cursor = to, writes = 0 }
    function box:IsShown() return true end
    function box:GetText() return self.text end
    function box:GetCursorPosition() return self.cursor end
    function box:SetCursorPosition(at) self.cursor = at end
    function box:HighlightText(a, b) self.highlight = { a, b } end
    function box:HookScript(_, fn) self.onKeyDown = fn end
    function box:Insert()
        if refuses then error("EditBox:Insert(): Call is illegal when disabled by security settings.", 0) end
        self.writes = self.writes + 1
        self.text, self.cursor = text:sub(1, from) .. text:sub(to + 1), from
    end
    function box:SetText(t)
        if refuses then error("EditBox:SetText(): Call is illegal when disabled by security settings.", 0) end
        self.writes = self.writes + 1
        self.text = t
    end
    return box
end

local tests = {}

function tests.aHighlightedStretch_isReported_andTheBoxPutBack()
    local Utils, copied = Load()
    local box = Box("hello world", 6, 11)
    Utils.AttachCopyWatch(box)
    box:onKeyDown("C")
    H.assertEq(copied[1], "world")
    H.assertEq(box.text, "hello world", "the text as it was")
    H.assertEq(box.highlight[1], 6)
    H.assertEq(box.highlight[2], 11)
end

function tests.aBoxNoAddonMayWriteTo_throwsNothing_andReportsNothing()
    local Utils, copied = Load()
    local box = Box("my group note", 3, 8, true)
    Utils.AttachCopyWatch(box)
    local ok, err = pcall(box.onKeyDown, box, "C")
    H.assertTrue(ok, "no error on a copy there: " .. tostring(err))
    H.assertEq(#copied, 0, "its selection cannot be read")
    H.assertEq(box.text, "my group note")
end

local pass, fail, failures = H.runSuite("CopyRefusedBox", tests)
return { pass = pass, fail = fail, failures = failures }
