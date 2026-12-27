-- The settings window's labels that name the extensions menu wear its
-- button's glyph; the page picker's Browse more sits centered under its
-- line; a two-way pill is as wide as a dropdown; the Feedback tab has a
-- way to support the addon.

local H = require("Harness")

local function Read(rel)
    local fh = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
    local src = fh:read("*a")
    fh:close()
    return src
end

local LOCALES = { "enUS", "deDE", "esES", "esMX", "frFR", "itIT", "koKR", "ptBR", "ruRU", "zhCN", "zhTW" }

local tests = {}

function tests.labelsNamingTheMenu_wearItsButtonsGlyph()
    local panel = Read("Apps/Options/OptionsPanel.lua")
    H.assertTrue(panel:find("glyph:SetTexture(ns.EXTENSIONS_ICON_TEX)", 1, true) ~= nil, "the bar button's own art")
    H.assertTrue(panel:find('MenuGlyphs.New(page):SetPoint("LEFT", shownTitle, "RIGHT", MenuGlyphs.GAP, 0)', 1, true) ~= nil,
        "after Shown in the menu")
    H.assertTrue(panel:find("glyphed[entry.def.id] = entry.def.menuGlyph", 1, true) ~= nil, "the picker's The menu row")
    H.assertTrue(panel:find("btnGlyph:SetShown(glyphed[extensionCurrent] == true)", 1, true) ~= nil,
        "the picker's button while that page shows")
    H.assertTrue(panel:find("(glyphed[id] and glyphW or 0)", 1, true) ~= nil, "the button is measured with it")
    H.assertTrue(panel:find("if self.TintMenuGlyphs then pcall(self.TintMenuGlyphs) end", 1, true) ~= nil,
        "repainted with the theme")
end

function tests.browseMore_isCentered_underTheChevronsRoom()
    local panel = Read("Apps/Options/OptionsPanel.lua")
    local from = assert(panel:find("local function AddFlyoutFooter(flyout, label, onClick)", 1, true))
    local to = assert(panel:find("\nend\n", from, true))
    local body = panel:sub(from, to)
    H.assertTrue(body:find('text:SetJustifyH("CENTER")', 1, true) ~= nil)
    H.assertTrue(body:find("local chevronRoom = flyout._efScroll and 10 or 0", 1, true) ~= nil,
        "only a list that scrolls has the chevron")
    H.assertTrue(body:find("flyout:SetHeight(flyout:GetHeight() + FLYOUT_ROW + 7 + chevronRoom)", 1, true) ~= nil,
        "the line sits under it")
end

function tests.aTwoWayPill_isAsWideAsADropdown()
    local panel = Read("Apps/Options/OptionsPanel.lua")
    H.assertTrue(panel:find("local trackW, trackH = Options.SELECTOR_BTN_W, 22", 1, true) ~= nil)
    H.assertTrue(panel:find("local SELECTOR_BTN_W = Options.SELECTOR_BTN_W", 1, true) ~= nil, "one width for both")
    local _, defined = panel:gsub("SELECTOR_BTN_W = %d+", "")
    H.assertEq(defined, 1, "set in one place")
end

function tests.theFeedbackTab_offersAWayToSupportTheAddon()
    local panel, main = Read("Apps/Options/OptionsPanel.lua"), Read("Core/Main.lua")
    H.assertTrue(panel:find('donateBtn:SetText(L["OPT_DONATE_BUTTON"])', 1, true) ~= nil)
    H.assertTrue(panel:find('donateDesc:SetPoint("RIGHT", feedbackTab, "RIGHT", -12, 0)', 1, true) ~= nil,
        "the text wraps at the tab's width")
    H.assertTrue(panel:find("EasyFind:OpenDonate()", 1, true) ~= nil)
    H.assertTrue(main:find("function EasyFind:OpenDonate()", 1, true) ~= nil, "the address in the link dialog")
    for _, loc in ipairs(LOCALES) do
        local src = Read("Locales/" .. loc .. ".lua")
        local desc = src:match('L%["OPT_DONATE_DESC"%]%s*=%s*"([^"]*)"')
        H.assertTrue(desc ~= nil and select(2, desc:gsub("%%s", "")) == 1, loc .. ": one place for the addon's name")
        H.assertTrue(src:find('L["OPT_DONATE_HEAD"]', 1, true) ~= nil, loc)
        H.assertTrue(src:find('L["OPT_DONATE_BUTTON"]', 1, true) ~= nil, loc)
    end
end

function tests.theRecommendationsSwitch_saysWhatItStops()
    for _, loc in ipairs(LOCALES) do
        H.assertTrue(Read("Locales/" .. loc .. ".lua"):find('L["OPT_HIDE_EXT_TIPS_TT"]', 1, true) ~= nil, loc)
    end
end

function tests.theMapTabsGPSLine_namesTheExtensionInFull()
    for _, loc in ipairs(LOCALES) do
        local src = Read("Locales/" .. loc .. ".lua")
        H.assertTrue(src:find('L["MAP_GPS_TIP_LINK"]                   = "EasyFind: GPS Navigation Extension"', 1, true) ~= nil, loc)
        local fmt = src:match('L%["MAP_GPS_TIP_FMT"%]%s*=%s*"([^"]*)"')
        H.assertTrue(fmt ~= nil and select(2, fmt:gsub("%%s", "")) == 1, loc .. ": one place for the name")
    end
end

local pass, fail, failures = H.runSuite("OptionsMenuLabels", tests)
return { pass = pass, fail = fail, failures = failures }
