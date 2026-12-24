-- The themed dialog's third button as a key button (Shared/Utils.lua): it
-- takes the key in place, the row gives way while it listens, and the three
-- across are as wide as their labels.

local H = require("Harness")

local LETTER_W = 6

local function Region()
    local r = { shown = true, scripts = {}, hooks = {}, width = 0, height = 22, text = "" }
    function r:Show() self.shown = true end
    function r:Hide()
        if not self.shown then return end
        self.shown = false
        if self.scripts.OnHide then self.scripts.OnHide(self) end
        for _, fn in ipairs(self.hooks.OnHide or {}) do fn(self) end
    end
    function r:SetShown(on) if on then self:Show() else self:Hide() end end
    function r:IsShown() return self.shown end
    function r:SetScript(k, fn) self.scripts[k] = fn end
    function r:GetScript(k) return self.scripts[k] end
    function r:HookScript(k, fn)
        self.hooks[k] = self.hooks[k] or {}
        table.insert(self.hooks[k], fn)
    end
    function r:SetText(t) self.text = t or "" end
    function r:GetText() return self.text end
    function r:SetWidth(w) self.width = w end
    function r:GetWidth() return self.width end
    function r:SetHeight(h) self.height = h end
    function r:GetHeight() return self.height end
    function r:SetSize(w, h) self.width, self.height = w, h end
    function r:GetStringWidth() return #self.text * LETTER_W end
    function r:GetStringHeight() return 14 end
    function r:ClearAllPoints() self.points = {} end
    function r:SetPoint(...)
        self.points = self.points or {}
        table.insert(self.points, { ... })
    end
    function r:CreateFontString() return Region() end
    -- Any other widget method does nothing; a field stays nil.
    return setmetatable(r, { __index = function(_, k)
        if type(k) == "string" and k:match("^%u") then return function() end end
    end })
end

local function Load(over)
    over = over or {}
    local fh = assert(io.open(H.ADDON_ROOT .. "/Shared/Utils.lua", "rb"))
    local src = fh:read("*a"):gsub("\r\n", "\n")
    fh:close()
    local fitStart = assert(src:find("\nfunction ns.FitButtonRow(buttons, room, gap, minW)", 1, true), "the row fitter")
    local _, fitEnd = src:find("\nend\n", fitStart, true)
    local s = assert(src:find("\ndo\nlocal themedDialog\n", 1, true), "the dialog block")
    local e = assert(src:find("\nend\nend\n\nlocal WOWHEAD_LOCALE_SUB", s, true), "the dialog block's end")
    local w = { armed = nil, disarmed = 0 }
    local ns = {
        TEXT_PRIMARY = { 1, 1, 1 }, BTN_FILL_NORMAL = { 0, 0, 0 },
        CreateModernButton = function()
            local b = Region()
            b._label = Region()
            return b
        end,
    }
    setmetatable(ns, { __index = function(_, k)
        if type(k) == "string" and k:match("^%u%l") then return function() end end
    end })
    local Utils = {
        ArmBindingCapture = function(frame, onCombo) w.armed = { frame = frame, onCombo = onCombo } end,
        DisarmBindingCapture = function() w.armed, w.disarmed = nil, w.disarmed + 1 end,
        AttachEscClose = function() end, ReleaseFocusOnOutsideClick = function() end,
    }
    local env = setmetatable({
        CreateFrame = function() return Region() end,
        InCombatLockdown = function() return over.combat or false end,
    }, { __index = _G })
    local L = setmetatable({}, { __index = function(_, k) return k end })
    local chunk = "local ns, Utils, L, mmax, unpack = ...\n" .. src:sub(fitStart, fitEnd) .. src:sub(s, e + 8)
    assert(load(chunk, "=Utils dialog", "t", env))(ns, Utils, L, math.max, table.unpack)
    w.ns = ns
    return w
end

local function Ask(w, opts)
    opts = opts or {}
    opts.text = opts.text or "Use a key?"
    opts.acceptText = opts.acceptText or "Use it"
    opts.thirdText = opts.thirdText or "Choose"
    opts.cancelText = opts.cancelText or "No key"
    return w.ns.ShowThemedDialog(opts)
end

local tests = {}

function tests.theThirdButtonTakesAKeyInPlace()
    local w, got = Load(), {}
    local f = Ask(w, { thirdKey = function(combo) got[#got + 1] = combo end })
    f.third.scripts.OnClick(f.third)
    H.assertTrue(f:IsShown(), "the dialog stays")
    H.assertFalse(f.accept:IsShown(), "the row gives way")
    H.assertFalse(f.cancel:IsShown())
    H.assertEq(f.third:GetText(), "OPT_KB_PRESS_KEY")
    H.assertEq(#f.third.points, 2, "the listening button spans the row")
    H.assertEq(w.armed.frame, f.third)
    w.armed.onCombo(f.third, "SHIFT-F5")
    H.assertEq(got[1], "SHIFT-F5")
    H.assertNil(w.armed, "the keyboard is given back")
    H.assertTrue(f.accept:IsShown(), "the row is back")
    H.assertTrue(f.cancel:IsShown())
    H.assertEq(f.third:GetText(), "Choose")
    H.assertEq(f.third:GetWidth(), 108)
end

-- A plain question's tick sat at the left under its centered words.
function tests.aPlainQuestionsTickIsCentered()
    local w = Load()
    local f = w.ns.ShowThemedDialog({ text = "Remove them?", checkText = "Do not ask again" })
    local point = f.check.points[1]
    H.assertEq(point[1], "TOPLEFT")
    H.assertEq(point[3], "TOP", "placed from the dialog's middle")
    H.assertEq(point[4], -(22 + 2 + 16 * LETTER_W) / 2, "the box and its words as one, centered")
    f = w.ns.ShowThemedDialog({ text = "Name it", hasEditBox = true, checkText = "Hold" })
    H.assertEq(f.check.points[1][2], 16, "under an edit box it keeps to the box's left")
end

function tests.escapeOrASecondClickEndsTheListening()
    local w, got = Load(), {}
    local f = Ask(w, { thirdKey = function(combo) got[#got + 1] = combo end })
    f.third.scripts.OnClick(f.third)
    w.armed.onCombo(f.third, "stop")
    H.assertEq(#got, 0, "Escape takes no key")
    H.assertTrue(f:IsShown() and f.accept:IsShown(), "back to the question")
    f.third.scripts.OnClick(f.third)
    f.third.scripts.OnClick(f.third)
    H.assertNil(w.armed)
    H.assertEq(f.third:GetText(), "Choose")
    H.assertEq(#got, 0)
end

function tests.aHideOrAnotherPromptEndsTheListening()
    local w = Load()
    local f = Ask(w, { thirdKey = function() end })
    f.third.scripts.OnClick(f.third)
    f:Hide()
    H.assertNil(w.armed, "a hidden dialog listens to nothing")
    Ask(w, { thirdKey = function() end })
    f.third.scripts.OnClick(f.third)
    w.ns.ShowThemedDialog({ text = "Another?" })
    H.assertNil(w.armed, "another prompt ends it")
    H.assertTrue(f.accept:IsShown())
end

function tests.aFightStartsNoListening()
    local w = Load({ combat = true })
    local f = Ask(w, { thirdKey = function() end })
    f.third.scripts.OnClick(f.third)
    H.assertNil(w.armed)
    H.assertTrue(f.accept:IsShown())
end

function tests.withoutAKeyHandlerTheThirdButtonClosesAndCalls()
    local w, called = Load(), 0
    local f = Ask(w, { onThird = function() called = called + 1 end })
    f.third.scripts.OnClick(f.third)
    H.assertFalse(f:IsShown())
    H.assertEq(called, 1)
    H.assertNil(w.armed)
end

function tests.threeAcrossAreAsWideAsTheirLabels()
    local w = Load()
    local f = Ask(w)
    H.assertEq(f:GetWidth(), 380, "short labels keep the usual width")
    H.assertEq(f.accept:GetWidth(), 108)
    local long = "Use CTRL-ALT-SHIFT-Mouse Wheel Up"
    Ask(w, { acceptText = long })
    H.assertEq(f.accept:GetWidth(), #long * LETTER_W + 20, "a long label gets its width")
    H.assertEq(f:GetWidth(), f.accept:GetWidth() + 108 + 108 + 16 + 40, "and the window widens for it")
    w.ns.ShowThemedDialog({ text = "Two buttons" })
    H.assertEq(f:GetWidth(), 380)
    H.assertEq(f.accept:GetWidth(), 120)
end

local pass, fail, failures = H.runSuite("Dialog third key", tests)
return { pass = pass, fail = fail, failures = failures }
