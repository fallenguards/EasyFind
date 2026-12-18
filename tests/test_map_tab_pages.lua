-- The tab frame's views (MapSearch/MapTab.lua): with no search list the
-- first registered page is what the tab opens on and speaks for; with the
-- list, the page sits behind its bar as before.
local H = require("Harness")
local tests = {}

local function World()
    local env = H.newEnv()
    local ns = H.newNs(env)
    local w = { env = env, ns = ns, after = {}, named = {}, tip = {} }
    local function New(kind, name)
        local f = { kind = kind, name = name, shown = true, scripts = {}, children = {}, points = {} }
        function f:Show() self.shown = true end
        function f:Hide() self.shown = false end
        function f:SetShown(on) self.shown = on and true or false end
        function f:IsShown() return self.shown end
        function f:IsVisible() return self.shown end
        function f:SetScript(k, fn) self.scripts[k] = fn end
        function f:GetScript(k) return self.scripts[k] end
        function f:HookScript(k, fn)
            local prev = self.scripts[k]
            self.scripts[k] = function(...)
                if prev then prev(...) end
                fn(...)
            end
        end
        function f:SetText(t) self.text = t end
        function f:GetText() return self.text end
        function f:GetChildren() return table.unpack(self.children) end
        function f:GetNumRegions() return 0 end
        function f:GetFrameLevel() return 1 end
        function f:ClearAllPoints() self.points = {} end
        function f:SetPoint(...) self.points[#self.points + 1] = { ... } end
        function f:CreateTexture() return New("Texture") end
        function f:CreateFontString() return New("FontString") end
        if name then w.named[name] = f end
        -- Parts only some of the game's frames carry.
        local parts = { "SelectedTexture", "EventsTab", "MapLegend", "EventsFrame", "ContentsAnchor", "Icon" }
        for _, part in ipairs(parts) do f[part] = false end
        -- Any other widget call does nothing; a field stays nil.
        return setmetatable(f, { __index = function(_, k)
            if type(k) == "string" and k:match("^%u") then return function() end end
        end })
    end
    env.CreateFrame = function(kind, name, parent)
        local f = New(kind, name)
        if parent and parent.children then parent.children[#parent.children + 1] = f end
        return f
    end
    env.hooksecurefunc = function() end
    env.IsLoggedIn = function() return true end
    env.C_AddOns = { IsAddOnLoaded = function() return true end }
    env.PlaySound = function() end
    env.GameTooltip = {
        SetOwner = function() w.tip = {} end,
        SetText = function(_, text) w.tip.title = text end,
        AddLine = function(_, text) w.tip.line = text end,
        Show = function() end,
    }
    env.GameTooltip_Hide = function() end
    local qmf = New("Frame", "QuestMapFrame")
    qmf.MapLegendTab, qmf.QuestsTab = New("Frame"), New("Frame")
    qmf.QuestsFrame = New("Frame")
    qmf.ContentFrames, qmf.TabButtons = { qmf.QuestsFrame }, {}
    env.QuestMapFrame = qmf
    local map = New("Frame", "WorldMapFrame")
    function map:IsMaximized() return false end
    env.WorldMapFrame = map
    env._G = env
    ns.Utils.SafeAfter = function(_, fn) w.after[#w.after + 1] = fn end
    ns.GPS_ICON_TEX, ns.SETTING_ICON = "pin", { atlas = "cog" }
    ns.HideTogglePopup = function() end
    ns.CreateModernButton = function(parent) return env.CreateFrame("Button", nil, parent) end
    ns.CreateCloseX = function(parent) return env.CreateFrame("Button", nil, parent) end
    ns.MapSearch = { OpenMap = function() end, HoldsTurn = function() return false end }
    H.loadModule("MapSearch/MapTab.lua", env, ns)
    w.tab = ns.MapTab
    function w.settle()
        while #w.after > 0 do table.remove(w.after, 1)() end
    end
    function w.hoverTab()
        local tab = w.named.EasyFindMapSearchTab
        tab.scripts.OnEnter(tab)
        return w.tip
    end
    return w
end

local function GpsPage(w)
    local page = { built = 0, shown = 0 }
    w.tab:RegisterPage({
        id = "gps", noTab = true, keepSearch = true, title = "GPS", tooltip = "Directions to a place",
        build = function() page.built = page.built + 1 end,
        onShow = function() page.shown = page.shown + 1 end,
    })
    return page
end

-- The search list as its extension brings it: a box in the strip.
local function SearchList(w)
    local list = { ran = 0, built = 0 }
    w.tab:SetSearch({
        Build = function(panel)
            list.built = list.built + 1
            panel.searchBox = w.env.CreateFrame("EditBox", nil, panel)
        end,
        Built = function() end,
        Run = function() list.ran = list.ran + 1 end,
        Cog = function() end, Release = function() end, Pending = function() return false end,
        MapShown = function() end, MapHidden = function() end, MapChanged = function() end, Ready = function() end,
    })
    return list
end

function tests.withoutASearchListThePageIsWhatTheTabOpensOn()
    local w = World()
    local page = GpsPage(w)
    w.settle()
    H.assertNotNil(w.named.EasyFindMapSearchTab, "a tab on the map for the page alone")
    local tab = w.named.EasyFindMapSearchTab
    tab.scripts.OnMouseUp(tab, "LeftButton")
    H.assertTrue(w.tab:IsOpen())
    H.assertTrue(w.tab:IsPageShowing("gps"), "the tab's click shows the page")
    H.assertEq(page.built, 1)
    H.assertEq(page.shown, 1)
    local bar = w.named.EasyFindMapSearchPanel.pageBar
    H.assertFalse(bar:IsShown(), "no bar back to a search list that is not there")
    H.assertEq(w.hoverTab().title, "GPS", "the tab speaks for its page")
    H.assertEq(w.tip.line, "Directions to a place")
end

function tests.aRouteClearedKeepsThePageUpWithoutAList()
    local w = World()
    GpsPage(w)
    w.settle()
    H.assertTrue(w.tab:ShowPage("gps"))
    w.tab:ShowSearchView()
    H.assertTrue(w.tab:IsPageShowing("gps"), "the tab's first view is the page itself")
end

function tests.withTheSearchListThePageSitsBehindItsBar()
    local w = World()
    local page = GpsPage(w)
    local list = SearchList(w)
    w.settle()
    H.assertEq(list.built, 1, "the list builds its own widgets on the panel")
    local tab = w.named.EasyFindMapSearchTab
    tab.scripts.OnMouseUp(tab, "LeftButton")
    H.assertFalse(w.tab:IsPageShowing("gps"), "the tab opens on the list")
    H.assertEq(list.ran, 1)
    H.assertEq(page.built, 0)
    H.assertEq(w.hoverTab().title, "MAP_SEARCH_TITLE")
    H.assertTrue(w.tab:ShowPage("gps"))
    H.assertTrue(w.tab:IsPageShowing("gps"))
    local bar = w.named.EasyFindMapSearchPanel.pageBar
    H.assertTrue(bar:IsShown(), "on the page the bar leads back to the list")
    H.assertEq(bar:GetText(), "MAP_RETURN_SEARCH")
    w.tab:ShowSearchView()
    H.assertFalse(w.tab:IsPageShowing("gps"))
    H.assertEq(list.ran, 2, "back on the list, searched again")
end

function tests.theListsSwitchOffLeavesThePageItsTab()
    local w = World()
    GpsPage(w)
    local list = SearchList(w)
    w.env.EasyFind.db.enableMapSearch = false
    w.settle()
    local tab = w.named.EasyFindMapSearchTab
    tab.scripts.OnMouseUp(tab, "LeftButton")
    H.assertTrue(w.tab:IsPageShowing("gps"), "the switch is the list's: the tab opens on the page")
    H.assertEq(list.ran, 0)
    H.assertEq(w.hoverTab().title, "GPS")
end

local pass, fail, failures = H.runSuite("Map tab pages", tests)
return { pass = pass, fail = fail, failures = failures }
