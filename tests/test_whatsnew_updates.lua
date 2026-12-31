-- What's New: every updated extension's news under one "Extension updates"
-- row, closed until clicked; the window grows down from where it stands.
local H = require("Harness")

local LINE_H = 12

local function Widget(kind, parent)
    local w = { kind = kind, parent = parent, text = "", shown = true, scripts = {}, w = 0, h = 0, scroll = 0, points = {} }
    local m = {}
    function m:SetText(t) self.text = t end
    function m:GetText() return self.text end
    function m:GetStringWidth() return #(self.text or "") * 6 end
    function m:GetStringHeight()
        local lines = 1
        for _ in (self.text or ""):gmatch("\n") do lines = lines + 1 end
        return lines * LINE_H
    end
    function m:SetShown(on) self.shown = on and true or false end
    function m:Show() self.shown = true end
    function m:Hide() self.shown = false end
    function m:IsShown() return self.shown end
    function m:SetSize(a, b) self.w, self.h = a, b end
    function m:SetWidth(a) self.w = a end
    function m:SetHeight(b) self.h = b end
    function m:GetWidth() return self.w end
    function m:GetHeight() return self.h end
    function m:SetVerticalScroll(v) self.scroll = v end
    function m:GetVerticalScroll() return self.scroll end
    function m:SetPoint(...) self.points[#self.points + 1] = { ... } end
    function m:ClearAllPoints() self.points = {} end
    function m:SetScript(what, fn) self.scripts[what] = fn end
    function m:GetLeft() return 100 end
    function m:GetTop() return 700 end
    function m:CreateFontString() return Widget("text", self) end
    function m:CreateTexture() return Widget("texture", self) end
    function m:UpdateThumb(total, seen) self.total, self.seen = total, seen end
    return setmetatable(w, { __index = function(_, k) return m[k] or function() end end })
end

local function Popup(news)
    local window
    local function Button(parent)
        local b = Widget("button", parent)
        b._label = Widget("text", b)
        return b
    end
    local ns = {
        L = setmetatable({ WHATSNEW_BODY = "\226\128\162", WHATSNEW_EXT_UPDATES = "Extension updates" },
            { __index = function(_, k) return k end }),
        Onboarding = {}, GOLD_COLOR = {}, TEXT_BODY = {}, TEXT_DIM = {}, version = "5.20.0", ExtensionNews = news,
        StyleWizardPanel = function() end, CreateCloseX = Button, CreateModernButton = Button,
        SetQuestLogToggle = function(tex, collapsed) tex.collapsed = collapsed end,
        Utils = {
            RGB = function() return 1, 1, 1, 1 end, sformat = string.format,
            CreateMinimalScrollBar = function(_, parent) return Widget("bar", parent) end,
            MaxContentWidth = function(probe)
                local most = 0
                for _, text in ipairs(probe) do most = math.max(most, text:GetStringWidth()) end
                return most
            end,
        },
    }
    ns.L.WHATSNEW_BODY = "|cffFFD100\226\128\162|r New\n  one\n  two"
    local env = setmetatable({
        EasyFind = { _ns = ns }, UIParent = Widget("root"), GetItemInfo = function() end,
        CreateFrame = function(kind, name, parent)
            local f = Widget(kind, parent)
            if name == "EasyFindWhatsNew" then window = f end
            return f
        end,
    }, { __index = _G })
    local src = assert(io.open(H.ADDON_ROOT .. "/Apps/Onboarding/WhatsNew.lua", "rb")):read("*a")
    assert(load(src, "=WhatsNew", "t", env))("EasyFind_Onboarding", {})
    return ns.Onboarding, function() return window end
end

local function News(n)
    local out = {}
    for i = 1, n do out[i] = { title = "EasyFind: " .. i .. " Extension", version = "1." .. i .. ".0", text = "first\nsecond" } end
    return out
end

local function Shown(f)
    local n = 0
    for _, b in ipairs(f._blocks.pool) do if b.title.shown then n = n + 1 end end
    return n
end

local tests = {}

function tests.closedAtFirst_oneClickOpensThemAll_anotherClosesThem()
    local Onboarding, Window = Popup(News(3))
    Onboarding:ShowWhatsNew("5.20.0")
    local f = Window()
    H.assertTrue(f.shown and f._fold.shown)
    H.assertEq(f._fold.label.text, "Extension updates (3)")
    H.assertTrue(f._fold.icon.collapsed)
    H.assertEq(Shown(f), 1, "EasyFind's own news alone")
    local closed, width = f.h, f.w
    f._fold.scripts.OnClick(f._fold)
    H.assertEq(Shown(f), 4, "all three at once")
    H.assertFalse(f._fold.icon.collapsed)
    H.assertTrue(f.h > closed)
    H.assertEq(f.w, width, "no jump in width")
    H.assertEq(f.points[1][1], "TOPLEFT", "held by its top edge")
    H.assertEq(f.points[1][5], 700)
    f._fold.scripts.OnClick(f._fold)
    H.assertEq(Shown(f), 1)
    H.assertEq(f.h, closed)
end

function tests.manyUpdates_theBoxStopsAtItsCapAndScrolls()
    local Onboarding, Window = Popup(News(12))
    Onboarding:ShowWhatsNew("5.20.0")
    local f = Window()
    H.assertFalse(f._bar.shown)
    f._fold.scripts.OnClick(f._fold)
    H.assertEq(f._scroll.h, 280)
    H.assertTrue(f._bar.shown and f._bar.total > 280)
    f._scroll:SetVerticalScroll(f._blocks.h - 280)
    f._fold.scripts.OnClick(f._fold)
    H.assertEq(f._scroll.scroll, 0, "closed: nothing left to scroll")
end

function tests.noUpdates_noRow()
    local Onboarding, Window = Popup({})
    Onboarding:ShowWhatsNew("5.20.0")
    H.assertFalse(Window()._fold.shown)
    H.assertEq(Shown(Window()), 1)
end

-- The chat line of a login where only extensions updated.
function tests.onlyExtensionsUpdated_opensOpen()
    local Onboarding, Window = Popup(News(2))
    Onboarding:ShowWhatsNew("ext")
    local f = Window()
    H.assertEq(Shown(f), 2, "theirs, without EasyFind's")
    H.assertFalse(f._fold.icon.collapsed)
end

local pass, fail, failures = H.runSuite("WhatsNewUpdates", tests)
return { pass = pass, fail = fail, failures = failures }
