-- A page on the map search tab with a menu of its own keeps the tab's cog
-- where it stood, and its own scroll bar starts under it: the GPS page's
-- bar ran to the top over the cog's spot and the cog was gone.
local H = require("Harness")

local function Read(rel)
    local f = assert(io.open(rel, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Widget()
    local w = { shown = true, points = {} }
    function w:SetShown(v) self.shown = v and true or false end
    function w:Show() self.shown = true end
    function w:Hide() self.shown = false end
    function w:IsShown() return self.shown end
    function w:SetPoint(point, _, _, x, y) self.points[point] = { x, y } end
    return w
end

-- SelectPage and what it reads, from the file itself.
local function Load(pages)
    local src = Read("MapSearch/MapTab.lua")
    local s = assert(src:find("local SEARCH_WIDGETS = ", 1, true))
    local at = assert(src:find("local function SelectPage(id)", s, true))
    local _, e = assert(src:find("\nend\n", at, true))
    local panel = Widget()
    for _, key in ipairs({ "searchBox", "cog", "scrollFrame", "scrollBar" }) do panel[key] = Widget() end
    panel.anchor = {}
    local MapTab = {}
    local env = setmetatable({ panel = panel, pages = pages, MapTab = MapTab, pageOrder = {},
        ns = { HideTogglePopup = function() end }, Home = function() return nil end,
        SearchOn = function() return true end,
        CreateFrame = function() return Widget() end }, { __index = _G })
    local chunk = assert(load(src:sub(s, e) .. "\nreturn SelectPage", "=MapTab.lua pages", "t", env))
    return chunk(), panel, MapTab
end

local tests = {}

function tests.aPageWithACog_keepsTheTabsCogWhereItStood()
    local SelectPage, panel, MapTab = Load({ gps = { cog = function() end }, plain = {} })
    H.assertEq(MapTab.PAGE_STRIP, 29, "how far down such a page starts its scroll bar")
    SelectPage("gps")
    H.assertTrue(panel.cog.shown, "the cog stays")
    H.assertFalse(panel.searchBox.shown, "the search box goes")
    H.assertFalse(panel.scrollBar.shown, "the tab's own bar goes: the page brings its own")
    H.assertEq(panel.points.TOPLEFT[2], 0, "the panel takes the search strip")
    H.assertEq(panel.cog.points.TOPRIGHT[2], 25 - 29, "moved with the panel, so it stands where it stood")
    SelectPage(false)
    H.assertTrue(panel.cog.shown and panel.searchBox.shown, "back on the search: all of it")
    H.assertEq(panel.points.TOPLEFT[2], -29)
    H.assertEq(panel.cog.points.TOPRIGHT[2], 25)
end

function tests.aPageWithoutOne_hasNoCog()
    local SelectPage, panel = Load({ plain = {} })
    SelectPage("plain")
    H.assertFalse(panel.cog.shown)
    H.assertFalse(panel.searchBox.shown)
end

function tests.theCogsClick_isThePagesOwnMenuOnItsPage()
    local src = Read("MapSearch/MapTab.lua")
    H.assertTrue(src:find("local page = activePage and pages[activePage]\n        if page and page.cog then return page.cog(cog) end",
        1, true) ~= nil)
end

local pass, fail, failures = H.runSuite("MapTabPageCog", tests)
return { pass = pass, fail = fail, failures = failures }
