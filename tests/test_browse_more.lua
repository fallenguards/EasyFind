-- Options > Extensions > Browse more (Apps/Options/OptionsPanel.lua, the
-- Browse block): the extensions window's cards two to a row, one where the
-- page is narrower, in a scrolling page; the page's own search narrows them
-- by the window's words (Apps/Onboarding/ExtensionsWindow.lua Matches).
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Cut(src, from, to)
    local s = assert(src:find(from, 1, true), from)
    local e = assert(src:find(to, s, true), to)
    return src:sub(s, e - 1)
end

local function Fake(parent)
    local f = { parent = parent, points = {}, shown = true, width = 1, scripts = {} }
    function f:SetPoint(...) self.points[#self.points + 1] = { ... } end
    function f:ClearAllPoints() self.points = {} end
    function f:SetShown(v) self.shown = v and true or false end
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsVisible() return self.shown end
    function f:GetWidth() return self.width end
    function f:HookScript(name, fn) self.scripts[name] = fn end
    function f:GetParent() return self.parent end
    function f:SetVerticalScroll(v) self.scrolled = v end
    function f:CreateFontString()
        local fs = Fake(self)
        function fs:SetText(text) self.text = text end
        function fs:SetJustifyH() end
        function fs:GetStringHeight() return 12 end
        return fs
    end
    return f
end

local CATALOG = {
    { title = "GPS", project = "EasyFind: GPS Navigation Extension", blurb = "Turn-by-turn directions." },
    { title = "Notes", project = "EasyFind: Notes Extension", blurb = "Notes and checklists." },
    { title = "Chat", project = "EasyFind: Chat Extension", blurb = "A messenger for whispers." },
    { title = "HandyNotes", project = "EasyFind: HandyNotes Extension", blurb = "Map pins in search.", host = "HandyNotes" },
    { title = "Pawn", project = "EasyFind: Pawn Extension", blurb = "Upgrades by Pawn's scales." },
}

local function Load()
    local matches = assert(load("local slower, sfind = string.lower, string.find\n"
        .. Cut(Read("Apps/Onboarding/ExtensionsWindow.lua"), "local function Matches(e, words)", "-- The options' Browse more")
        .. "\nreturn Matches", "=Matches"))()
    local fits = 0
    local page
    local env = setmetatable({
        ns = {
            ExtensionCatalog = function() return CATALOG end,
            RequestOnboarding = function() return true end,
            Onboarding = { ExtensionMatches = matches },
            Wizard = {
                CARD_W = 156, CARD_H = 132,
                ExtensionCard = function(parent)
                    local card = Fake(parent)
                    function card:SetCardWidth(w) self.width = w end
                    function card:Set(e) self.entry = e self.shown = true end
                    return card
                end,
            },
        },
        L = { TUT_EXT_INTRO = "Click one for its link.", EXT_WINDOW_NONE = "None match." },
        OPT_FONTS = {},
        extensionsTab = Fake(), extensionStrip = Fake(),
        CreateFrame = function(_, _, parent) return Fake(parent) end,
        ScrollingPage = function(holder)
            page = Fake(Fake(holder))
            return page, function() fits = fits + 1 end
        end,
    }, { __index = _G })
    local Browse = assert(load(Cut(Read("Apps/Options/OptionsPanel.lua"), "local Browse = {", "local function SelectExtensionPage")
        .. "\nreturn Browse", "=Browse", "t", env))()
    assert(Browse.Ensure(), "built")
    return Browse, page, function() return fits end, env
end

local function Sized(page, width)
    page.width = width
    page.scripts.OnSizeChanged(page, width)
end

local function Shown(Browse)
    local out = {}
    for _, card in ipairs(Browse.cards) do
        if card.shown then out[#out + 1] = card.entry.title end
    end
    return table.concat(out, ", ")
end

local tests = {}

function tests.twoToARow_fillingThePage()
    local Browse, page, fits = Load()
    H.assertEq(#Browse.cards, 0, "nothing laid before the page has its width")
    Sized(page, 408)
    H.assertEq(Shown(Browse), "GPS, Notes, Chat, HandyNotes, Pawn", "every card, in the catalog's order")
    local w = math.floor((408 - 8 - 10) / 2)
    for i, card in ipairs(Browse.cards) do
        H.assertEq(card.width, w, "card " .. i .. " half the page")
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        local p = card.points[1]
        H.assertEq(p[4], 4 + col * (w + 10), "card " .. i .. " column")
        H.assertEq(p[5], -(2 + 12 + 10 + 4 + row * (132 + 10)), "card " .. i .. " row, under the intro")
    end
    H.assertTrue(fits() > 0, "the page fitted to its cards, so it scrolls")
end

function tests.aNarrowPage_oneToARow()
    local Browse, page = Load()
    Sized(page, 300)
    for i, card in ipairs(Browse.cards) do
        H.assertEq(card.width, 300 - 8, "card " .. i .. " the page's width")
        H.assertEq(card.points[1][4], 4, "card " .. i .. " in the one column")
    end
end

function tests.thePageSearch_narrowsByNameAndDescription()
    local Browse, page = Load()
    Sized(page, 408)
    page:GetParent():SetVerticalScroll(200)
    Browse.Narrow({ "notes" })
    H.assertEq(Shown(Browse), "Notes, HandyNotes", "by name")
    H.assertEq(page:GetParent().scrolled, 0, "back to the top")
    Browse.Narrow({ "whispers" })
    H.assertEq(Shown(Browse), "Chat", "by description")
    Browse.Narrow({ "nothing" })
    H.assertEq(Shown(Browse), "", "none")
    H.assertTrue(Browse.empty.shown, "the empty line says so")
    Browse.Narrow({})
    H.assertEq(Shown(Browse), "GPS, Notes, Chat, HandyNotes, Pawn", "cleared: every card")
    H.assertFalse(Browse.empty.shown)
end

-- The picker's last row opens it; the page search hands it its words; the
-- sidebar's settings search leaves the cards out.
function tests.wiredIntoThePanel()
    local opts = Read("Apps/Options/OptionsPanel.lua")
    H.assertTrue(opts:find('AddFlyoutFooter(flyout, L["EXT_BROWSE_MORE"], function() SelectExtensionPage(Browse.id) end)', 1, true) ~= nil,
        "the picker's last row")
    H.assertTrue(opts:find("if browse and browse.holder:IsVisible() then return browse.Narrow(words) end", 1, true) ~= nil,
        "the page search")
    H.assertTrue(opts:find("if not frame or frame == shell or frame._efNoIndex then return end", 1, true) ~= nil,
        "the settings index skips it")
    H.assertNil(opts:find("EXT_FIND_MORE", 1, true), "the old row is gone")
end

local pass, fail, failures = H.runSuite("BrowseMore", tests)
return { pass = pass, fail = fail, failures = failures }
