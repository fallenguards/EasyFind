-- A hint from Utils.AttachDelayedTooltip goes when its frame hides under
-- the cursor: the client sends no OnLeave to a hidden frame, so the hint
-- stayed up (the GPS pop-out folding its strip while a new route is found,
-- 2026-12-12: "the tooltip for the button i clicked ... is stuck open").
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Attach()
    local body = Read("Shared/Utils.lua"):match("\n(function Utils%.AttachDelayedTooltip%(frame, anchor, resolve%).-\nend)\n")
    assert(body, "Utils.AttachDelayedTooltip")
    local shown = {}
    local ns = { TOOLTIP_HOVER_DELAY = 0 }
    function ns.ShowHintTooltip(owner, _, title) shown.owner, shown.title = owner, title end
    function ns.HideHintTooltip(owner) if shown.owner == owner then shown.owner = nil end end
    local Utils = { SafeAfter = function(_, fn) fn() end }
    local env = setmetatable({ OwnerShowsText = function() return false end }, { __index = _G })
    assert(load("local Utils, ns = ...\n" .. body, "=AttachDelayedTooltip", "t", env))(Utils, ns)
    local frame = { scripts = {} }
    function frame:HookScript(name, fn) self.scripts[name] = fn end
    function frame:IsMouseOver() return true end
    Utils.AttachDelayedTooltip(frame, "ANCHOR_TOP", function() return "Pop out" end)
    return frame, shown
end

local tests = {}

function tests.aFrameHiddenUnderTheCursor_takesItsHintDown()
    local frame, shown = Attach()
    frame.scripts.OnEnter(frame)
    H.assertEq(shown.owner, frame)
    frame.scripts.OnHide(frame)
    H.assertNil(shown.owner, "hidden: its hint goes")
end

function tests.leavingIt_stillTakesItsHintDown()
    local frame, shown = Attach()
    frame.scripts.OnEnter(frame)
    frame.scripts.OnLeave(frame)
    H.assertNil(shown.owner)
end

local pass, fail, failures = H.runSuite("DelayedTooltipHide", tests)
return { pass = pass, fail = fail, failures = failures }
