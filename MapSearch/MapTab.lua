-- The world map's side tab, its panel and the pages extensions put in it.
-- Asleep until a page or a search list is registered: no frame, hook or
-- event before that.
local _, ns = ...

local MapTab = {}
ns.MapTab = MapTab

local Utils = ns.Utils
local L = ns.L
local SafeAfter = Utils.SafeAfter

local CreateFrame = CreateFrame
local GameTooltip = GameTooltip
local GameTooltip_Hide = GameTooltip_Hide

local TAB_W, TAB_H       = 43, 55
-- Side-tab art: retail's quest log draws the shared side tabs, whose
-- edge tucks under the map frame; Forever's draws none, so ours match
-- the quest log's own tab art there (the Quests tab we add is the same).
local FOREVER_TABS = ns.Caps and ns.Caps.forever
local SIDE_TAB = FOREVER_TABS and "QuestLog-tab-side" or "common-sidetab"
local SIDE_TAB_SELECT = FOREVER_TABS and "QuestLog-Tab-side-Glow-Select" or "common-sidetab-selected"
local SIDE_TAB_HOVER = FOREVER_TABS and "QuestLog-Tab-side-Glow-hover" or "common-sidetab-hover"
local SIDE_TAB_ICON_X = FOREVER_TABS and 0 or -2
local TAB_ICON_SIZE      = 20
local TAB_ICON_GOLD      = {1.00, 0.82, 0.00}
local TAB_ICON_DIM       = {0.55, 0.45, 0.10}
local TAB_STACK_GAP      = -3


-- The list's text size, picked in its settings menu; the bar grows with it.
local function FontScale() return EasyFind.db and EasyFind.db.mapTabFontSize or 1 end
local function Scaled(h) return math.floor(h * FontScale() + 0.5) end
-- Levels above the quest panel that our search panel covering it sits at.
local COVER_LEVEL = 110
local function SwallowWheel() end

local initialized = false
local tabFrame
local backTab            -- our Quests tab, only where Blizzard draws none
local panel
-- Era, Anniversary and MoP Classic: a map with no quest panel beside it
-- gets a side panel of its own (SidePanel.Build, by the panel's builder).
local SidePanel = {}
-- What the panel and its tabs hang on: retail's quest panel or ours.
local function Host() return SidePanel.frame or _G["QuestMapFrame"] end
local selectedIsOurs = false
local lastSelectedWasOurs = false
-- Extra side pages (an extension's own tab under the search tab): the
-- search widgets hide and the page's frame shows in the same panel.
local activePage
local pages = {}
local pageOrder = {}
local extraTabs = {}
local PlaceTab   -- defined with the tab layout below, used by RegisterPage above it
-- Another addon's tab column can own the quest tab. Track each hook once.
local column = { tabs = {}, hooked = {}, asking = false }
local function ColumnAPI()
    local core = _G["ForeverCore"]
    local api = type(core) == "table" and core.QuestLogTabs or nil
    return type(api) == "table" and api or nil
end
-- The search list its extension brings: { Build(panel, outer), Run(),
-- Cog(anchor), Release(trim), Pending(), MapShown(), MapHidden(),
-- MapChanged(), Ready() }; nil without that extension.
local search
local Wake
-- The list is the tab's first view while its switch is on.
local function SearchOn()
    return search ~= nil and not (EasyFind.db and EasyFind.db.enableMapSearch == false)
end
-- A tab with something in it: the search list or a page.
local function TabEnabled()
    return SearchOn() or #pageOrder > 0
end
function MapTab:IsEnabled()
    return TabEnabled()
end
-- What the tab opens on: the search list, or without one the first page.
local function Home()
    if SearchOn() then return nil end
    return pageOrder[1]
end
-- The quest log's content goes see-through under our panel and its tabs
-- unchecked; its mode is never written: one set by addon code taints the
-- map key's next open in a fight.
local function CoverClientPanel(qmf, covered)
    for _, content in ipairs(qmf.ContentFrames) do content:SetAlpha(covered and 0 or 1) end
    for _, tab in ipairs(qmf.TabButtons or {}) do
        if tab.SetChecked then tab:SetChecked(not covered and tab.displayMode == qmf.displayMode) end
    end
    -- The column's tabs too; its Quests tab back while none of its panels is open.
    if covered then
        for _, tab in ipairs(column.tabs) do tab:SetChecked(false) end
    else
        local api, quests = ColumnAPI(), _G["ForeverQuestLogQuestsTab"]
        if api and quests and api.Selected and not api.Selected() then quests:SetChecked(true) end
    end
end

local function FindAtlasTexture(frame, atlas)
    if not frame or not frame.GetRegions then return nil end
    for _, region in ipairs({ frame:GetRegions() }) do
        if region.GetAtlas and region.GetObjectType and region:GetObjectType() == "Texture"
           and region:GetAtlas() == atlas then
            return region
        end
    end
    return nil
end

local function RefreshSelectGlows()
    local qmf = Host()
    if not qmf then return end
    local function setGlow(tab, shown)
        if not tab then return end
        local glow = tab._efSelectGlow or tab.SelectedTexture or FindAtlasTexture(tab, SIDE_TAB_SELECT)
        if glow then
            tab._efSelectGlow = glow
            glow:SetShown(shown)
        end
    end
    -- A page with no tab of its own (the GPS's) is the first tab's.
    local home = activePage == nil or activePage == Home() or (pages[activePage] and pages[activePage].noTab) == true
    local searchSelected = selectedIsOurs and home
    if selectedIsOurs then
        setGlow(qmf.QuestsTab, false)
        setGlow(qmf.MapLegendTab, false)
        setGlow(qmf.EventsTab, false)
    end
    setGlow(tabFrame, searchSelected)
    if backTab then
        setGlow(backTab, not selectedIsOurs)
        local c = selectedIsOurs and TAB_ICON_DIM or TAB_ICON_GOLD
        if backTab._efIcon then backTab._efIcon:SetVertexColor(Utils.RGB(c)) end
    end
    if tabFrame and tabFrame._efIcon then
        local c = searchSelected and TAB_ICON_GOLD or TAB_ICON_DIM
        tabFrame._efIcon:SetVertexColor(Utils.RGB(c))
    end
    for id, tab in pairs(extraTabs) do
        local on = selectedIsOurs and activePage == id
        setGlow(tab, on)
        if tab._efIcon then tab._efIcon:SetVertexColor(Utils.RGB(on and TAB_ICON_GOLD or TAB_ICON_DIM)) end
    end
end

-- Show one registered page in the panel: an id selects that page, false
-- selects the tab's first view (Home), nil keeps whichever was showing last.
local SEARCH_WIDGETS = { "searchBox", "cog", "scrollFrame", "scrollBar", "emptyMsg", "recentCheck", "expandCheck" }
-- The search bar's strip over the panel; a page takes it. A page with a
-- cog of its own starts its scroll bar this far down, under the cog.
local SEARCH_STRIP = 29
MapTab.PAGE_STRIP = SEARCH_STRIP

-- The directions bar: one themed line above the results, shown while a
-- search is up and a keepSearch page has content, leading back to it.
local function UpdatePageBar()
    if not (panel and panel.pageBar) then return end
    local bar = panel.pageBar
    local def, back
    if activePage == nil then
        for i = 1, #pageOrder do
            local d = pages[pageOrder[i]]
            if d and d.keepSearch and d.hasContent and d.hasContent() then def = d break end
        end
    elseif SearchOn() and pages[activePage] and pages[activePage].keepSearch then
        -- On the page itself the same bar leads back to the search.
        back = true
    end
    local scrollFrame = panel.scrollFrame
    -- The bar's words in the list's size, as its rows.
    local label = bar._label
    if label then
        local file, _, flags = label:GetFont()
        if file then label:SetFont(file, Scaled(13), flags) end
    end
    if def then
        bar.pageID = def.id
        bar:SetText((def.barText and def.barText()) or def.title or def.id)
        bar:Show()
        if scrollFrame then
            scrollFrame:ClearAllPoints()
            scrollFrame:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -4)
            scrollFrame:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -4, panel.footH or 28)
        end
    elseif back then
        bar.pageID = false
        bar:SetText(L["MAP_RETURN_SEARCH"])
        bar:Show()
    else
        bar:Hide()
        if scrollFrame then
            scrollFrame:ClearAllPoints()
            scrollFrame:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
            scrollFrame:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -4, panel.footH or 28)
        end
    end
    if panel.emptyMsg then
        panel.emptyMsg:ClearAllPoints()
        panel.emptyMsg:SetPoint("TOPLEFT", scrollFrame or panel, "TOPLEFT", 20, -24)
        panel.emptyMsg:SetPoint("TOPRIGHT", scrollFrame or panel, "TOPRIGHT", -20, -24)
    end
end

local function SelectPage(id)
    if not panel then return end
    if id == false then id = Home() elseif id == nil then id = activePage or Home() end
    if id and not pages[id] then id = Home() end
    activePage = id
    -- A page has its own fields and its return bar: the search bar goes
    -- and the panel takes its strip. The cog stays for a page with a menu
    -- of its own (def.cog), where it stood.
    local pageCog = id ~= nil and pages[id].cog ~= nil
    for i = 1, #SEARCH_WIDGETS do
        local w = panel[SEARCH_WIDGETS[i]]
        if w then w:SetShown(id == nil or (pageCog and SEARCH_WIDGETS[i] == "cog")) end
    end
    -- The search's recommendation line leaves with it and is laid out on the way back.
    if panel.extTip then
        if id ~= nil then
            panel.extTip:Hide()
        elseif panel.LayoutChecks then
            panel.LayoutChecks()
        end
    end
    if panel.anchor then panel:SetPoint("TOPLEFT", panel.anchor, "TOPLEFT", 0, id and 0 or -SEARCH_STRIP) end
    if panel.cog then panel.cog:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 19, id and 25 - SEARCH_STRIP or 25) end
    if id then ns.HideTogglePopup("EasyFindMapTabOptions") end
    UpdatePageBar()
    for pid, def in pairs(pages) do
        if pid == id then
            if not def.frame then
                local f = CreateFrame("Frame", nil, panel)
                f:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
                f:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -4, 4)
                def.frame = f
                if def.build then def.build(f) end
            end
            -- Under the return bar while that shows, else at the panel's top.
            if panel.pageBar and panel.pageBar:IsShown() then
                def.frame:SetPoint("TOPLEFT", panel.pageBar, "BOTTOMLEFT", 0, -4)
            else
                def.frame:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
            end
            def.frame:Show()
            if def.onShow then def.onShow(def.frame) end
        elseif def.frame then
            def.frame:Hide()
        end
    end
end

local function ShowOurPanel(pageID)
    if not TabEnabled() then return end
    local qmf = Host()
    if not qmf or not panel then return end
    if SidePanel.frame and not SidePanel.Expand() then return end
    selectedIsOurs = true
    lastSelectedWasOurs = true
    if panel.MeasureBlizzardSearch then panel.MeasureBlizzardSearch() end
    -- A column panel open is put away through the column's own call.
    local api = ColumnAPI()
    if api and api.Selected and api.ShowQuests and api.Selected() then
        column.asking = true
        pcall(api.ShowQuests)
        column.asking = false
    end
    if qmf.ContentFrames then
        CoverClientPanel(qmf, true)
    else
        if qmf.QuestsFrame then qmf.QuestsFrame:Hide() end
        if qmf.EventsFrame then qmf.EventsFrame:Hide() end
        if qmf.MapLegend   then qmf.MapLegend:Hide()   end
    end

    -- Third-party tab frameworks don't react to nil SetDisplayMode, so
    -- their content frames stay visible and tabs stay checked. Tell them
    -- via the public API.
    if LibStub then
        local ok, lwmt = pcall(LibStub, "LibWorldMapTabs", true)
        if ok and lwmt and lwmt.SetDisplayMode then
            pcall(lwmt.SetDisplayMode, lwmt, nil)
        end
    end
    if panel.outer then panel.outer:Show() else panel:Show() end
    if panel.AlignToBlizzardSearch then panel.AlignToBlizzardSearch() end
    SelectPage(pageID)
    RefreshSelectGlows()
    if activePage == nil and search then search.Run() end
end

local function HideOurPanel()
    if not selectedIsOurs then return end
    selectedIsOurs = false
    if panel then
        if panel.outer then panel.outer:Hide() else panel:Hide() end
        if panel.searchBox then panel.searchBox:ClearFocus() end
    end
    if SidePanel.frame then SidePanel.Collapse() end
    local qmf = Host()
    if qmf and qmf.ContentFrames then CoverClientPanel(qmf, false) end
    if ns.MapSearch and ns.MapSearch._previewing then
        if ns.MapSearch.EndHoverPreview then
            ns.MapSearch:EndHoverPreview()
        else
            ns.MapSearch._previewing = nil
            if ns.MapSearch.ClearHighlight then ns.MapSearch:ClearHighlight() end
        end
    end
    if search then search.Release(true) end
    RefreshSelectGlows()
end

-- A side tab beside the quest log: the game's and a framework's carry a
-- display mode; a column's are the game's side tab template bare.
local function IsSideTab(child)
    if child.displayMode then return child.OnEnter ~= nil end
    local mixin = _G["SidePanelTabButtonMixin"]
    return mixin ~= nil and child.SetChecked == mixin.SetChecked
end

-- A column tab checked by its own addon (its panel or the quest log): ours goes.
local function ColumnTabChecked(_, checked)
    if checked and not column.asking and selectedIsOurs then
        lastSelectedWasOurs = false
        HideOurPanel()
    end
end

local function JoinColumnTab(tab)
    if column.hooked[tab] then return end
    column.hooked[tab] = true
    column.tabs[#column.tabs + 1] = tab
    hooksecurefunc(tab, "SetChecked", ColumnTabChecked)
end

local function CreateFilterCog(parent)
    local cog = CreateFrame("Button", nil, parent)
    cog:SetSize(14, 16)
    local function CogArt(tex)
        if ns.SETTING_ICON.atlas then
            tex:SetAtlas(ns.SETTING_ICON.atlas, false)
        else
            tex:SetTexture(ns.SETTING_ICON.tex)
            tex:SetDesaturated(true)
        end
        tex:SetAllPoints()
    end
    local iconTex = cog:CreateTexture(nil, "ARTWORK")
    CogArt(iconTex)
    -- A cog says settings by itself: no tooltip, a clear glow on hover.
    local hoverTex = cog:CreateTexture(nil, "HIGHLIGHT")
    CogArt(hoverTex)
    hoverTex:SetBlendMode("ADD")
    hoverTex:SetAlpha(0.7)
    return cog
end
MapTab.CreateFilterCog = CreateFilterCog

-- Other addons' frames along the map's right edge, where our tabs stand
-- without the game's side tabs (a fishing addon's column of fish, which
-- grows with the zone; another route addon's tab): our column takes the
-- first stretch of the edge clear of them. Narrow, past the edge, however
-- tall (the fish column is one frame, 26 a fish); each re-places us as it
-- comes, goes or grows.
local EDGE_MAX_W = 80
local edgeHooked = setmetatable({}, { __mode = "k" })
local replacing = false

-- PlaceTab once the frame's changes are in, once however many came.
local function PlaceTabSoon()
    if replacing then return end
    replacing = true
    Utils.SafeAfter(0, function()
        replacing = false
        PlaceTab()
    end)
end
local issecret = _G["issecretvalue"]

-- Such a frame's top and bottom on the screen in the tab's units, or nil.
local function EdgeSpan(f, edge, ts)
    if (f.IsForbidden and f:IsForbidden()) or f._efExtraTab or f == tabFrame or f == backTab then return nil end
    local name = f:GetName()
    if name and name:find("^EasyFind") then return nil end
    -- A restricted frame (the game's ping pins) refuses to be measured.
    local measured, l, b, w, h = pcall(f.GetRect, f)
    if not (measured and l) then return nil end
    if issecret and (issecret(l) or issecret(b) or issecret(w) or issecret(h)) then return nil end
    local s = f:GetEffectiveScale() / ts
    l, b, w, h = l * s, b * s, w * s, h * s
    -- Standing past the edge: the map's own corner buttons stand inside it.
    if w > EDGE_MAX_W or l + w / 2 < edge or l > edge + 40 then return nil end
    -- Watched hidden too: a row the zone shows later moves us then.
    if not edgeHooked[f] then
        edgeHooked[f] = true
        f:HookScript("OnShow", PlaceTabSoon)
        f:HookScript("OnHide", PlaceTabSoon)
        f:HookScript("OnSizeChanged", PlaceTabSoon)
    end
    if not f:IsVisible() then return nil end
    return b + h, b
end

local function SpanAbove(x, y) return x[1] > y[1] end

-- Each such frame's span below the map's top (top, bottom; negative
-- downward), the highest first, and the map's height, in the tab's units.
local function EdgeSpans(wmf, tab)
    local ts = tab:GetEffectiveScale()
    local right, top = wmf:GetRight(), wmf:GetTop()
    if not (right and top) then return nil end
    local s = wmf:GetEffectiveScale() / ts
    local edge, mtop = right * s, top * s
    local spans = {}
    for _, parent in ipairs({ UIParent, wmf }) do
        for _, f in ipairs({ parent:GetChildren() }) do
            local t, b = EdgeSpan(f, edge, ts)
            if t then spans[#spans + 1] = { t - mtop, b - mtop } end
        end
    end
    table.sort(spans, SpanAbove)
    return spans, wmf:GetHeight() * s
end

-- Where a column h tall starts, at y or lower, clear of every span; nil
-- when no stretch of the map's side is free.
local function ClearStart(spans, y, h, depth)
    for i = 1, #spans do
        local t, b = spans[i][1], spans[i][2]
        if t > y - h and b < y then y = b + TAB_STACK_GAP end
    end
    if y - h < -depth then return nil end
    return y
end

-- Our group's length along the edge: the Quests tab, the search tab and
-- the pages', each its side height long whichever way it is turned.
local function ColumnHeight()
    local h = (backTab and backTab._efSideH or 0) + (tabFrame and tabFrame._efSideH or 0) - TAB_STACK_GAP
    for i = 1, #pageOrder do
        local tab = extraTabs[pageOrder[i]]
        if tab then h = h + tab._efSideH - TAB_STACK_GAP end
    end
    return h
end

-- A tab's art as drawn on each edge: quarter turns from the side tab's
-- (right: as drawn; top: turned left, its flat side down; bottom: turned
-- right, its flat side up). The icons stay upright.
local EDGE_TURN = { right = 0, top = 1, bottom = -1 }

local function Turn(tex, atlas, quarter)
    local info = quarter ~= 0 and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas)
    if not info then
        -- resetTexCoords: else the turned corners stay over the atlas.
        tex:SetAtlas(atlas, true, nil, true)
        return
    end
    local l, r, t, b = info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord
    tex:SetTexture(info.file or info.filename)
    tex:SetSize(info.height, info.width)
    -- Corners as drawn (upper left, lower left, upper right, lower right).
    if quarter == 1 then tex:SetTexCoord(r, t, l, t, r, b, l, b) else tex:SetTexCoord(l, b, r, b, l, t, r, t) end
end

local function Orient(tab, edge)
    local quarter = EDGE_TURN[edge] or 0
    if tab._efQuarter == quarter then return end
    tab._efQuarter = quarter
    if quarter == 0 then tab:SetSize(tab._efSideW, tab._efSideH) else tab:SetSize(tab._efSideH, tab._efSideW) end
    for tex, atlas in pairs(tab._efArt) do Turn(tex, atlas, quarter) end
    local off = tab._efIconX or 0
    tab._efIcon:ClearAllPoints()
    tab._efIcon:SetPoint("CENTER", tab, "CENTER", quarter == 0 and off or 0, quarter * off)
end

-- A tab after another along the edge, their flat sides in line: under it
-- down the side, beside it along the top or bottom.
local function After(tab, prev, edge)
    Orient(tab, edge)
    tab:ClearAllPoints()
    if edge == "top" then
        tab:SetPoint("BOTTOMLEFT", prev, "BOTTOMRIGHT", -TAB_STACK_GAP, 0)
    elseif edge == "bottom" then
        tab:SetPoint("TOPLEFT", prev, "TOPRIGHT", -TAB_STACK_GAP, 0)
    else
        tab:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, TAB_STACK_GAP)
    end
end

-- Ctrl+drag on any of our tabs moves them as one round the map's right,
-- top and bottom edges where they stand in a group of their own (WoW
-- Forever), never off them: the nearest edge to the cursor takes them.
-- Kept as the edge and how far along it; Ctrl+right-click puts them back.
local drag = {}
local ourColumn = {}   -- host: the map frame they hang on; inset: into its edge; edge: which
local EDGE_SWITCH = 24 -- how much nearer another edge must be to take the tabs

local function TabsMovable() return backTab ~= nil and backTab:IsShown() and ourColumn.host ~= nil end

-- { edge, along }; a spot kept before the top and bottom ({ y }) is the side's.
local function TabsPos()
    local pos = EasyFind.db and EasyFind.db.mapTabsPos
    if type(pos) ~= "table" then return nil end
    if EDGE_TURN[pos.edge] and type(pos.along) == "number" then return pos end
    if pos.edge == nil and type(pos.y) == "number" then return { edge = "right", along = pos.y } end
    return nil
end

-- The host's size in the tab's units.
local function HostSize()
    local s = ourColumn.host:GetEffectiveScale() / backTab:GetEffectiveScale()
    return ourColumn.host:GetWidth() * s, ourColumn.host:GetHeight() * s
end

-- How far along the edge, kept so all of the group stays beside the map:
-- down the side from its top (negative), along the top or bottom from its left.
local function OnSide(along, edge)
    local w, h = HostSize()
    local len = ColumnHeight()
    if edge == "top" or edge == "bottom" then return math.max(0, math.min(along, w - len)) end
    return math.max(math.min(0, len - h), math.min(0, along))
end

-- The Quests tab at along on the edge, the search tab after it; the page
-- tabs follow (ChainPages).
local function PlaceFirst(edge, along)
    local host, inset = ourColumn.host, ourColumn.inset
    ourColumn.edge = edge
    Orient(backTab, edge)
    backTab:ClearAllPoints()
    if edge == "top" then
        backTab:SetPoint("BOTTOMLEFT", host, "TOPLEFT", along, inset)
    elseif edge == "bottom" then
        backTab:SetPoint("TOPLEFT", host, "BOTTOMLEFT", along, -inset)
    else
        backTab:SetPoint("TOPLEFT", host, "TOPRIGHT", inset, along)
    end
    After(tabFrame, backTab, edge)
end

-- The page tabs after the search tab in registration order.
local function ChainPages(edge)
    local above = tabFrame
    for i = 1, #pageOrder do
        local tab = extraTabs[pageOrder[i]]
        if tab then
            After(tab, above, edge)
            tab:SetShown(tabFrame:IsShown())
            above = tab
        end
    end
end

local function DragTo(edge, along)
    PlaceFirst(edge, along)
    ChainPages(edge)
end

local function DragEnd()
    if not drag.active then return false end
    drag.active = false
    Utils.SafeOnUpdate(drag.driver, nil)
    -- A Ctrl+click that never moved keeps the tabs dodging other addons.
    if drag.moved then EasyFind.db.mapTabsPos = { edge = drag.edge, along = drag.along } end
    return true
end

-- The cursor and the host's edges in the tab's units.
local function Spots()
    local host = ourColumn.host
    local s = backTab:GetEffectiveScale()
    local hs = host:GetEffectiveScale() / s
    local cx, cy = GetCursorPosition()
    return cx / s, cy / s, host:GetLeft() * hs, host:GetRight() * hs, host:GetTop() * hs, host:GetBottom() * hs
end

function drag.Step()
    if not IsMouseButtonDown("LeftButton") then return DragEnd() end
    local cx, cy, left, right, top, bottom = Spots()
    if math.abs(cx - drag.cx) + math.abs(cy - drag.cy) > 2 then drag.moved = true end
    local dist = drag.dist
    dist.right, dist.top, dist.bottom = math.abs(cx - right), math.abs(cy - top), math.abs(cy - bottom)
    local nearest = drag.edge
    for other, d in pairs(dist) do
        if d < dist[nearest] then nearest = other end
    end
    local edge = dist[nearest] < dist[drag.edge] - EDGE_SWITCH and nearest or drag.edge
    -- On a new edge the cursor holds the Quests tab by its middle.
    if edge ~= drag.edge then drag.edge, drag.grab = edge, backTab._efSideH / 2 end
    local along
    if edge == "top" or edge == "bottom" then along = cx - drag.grab - left else along = cy + drag.grab - top end
    drag.along = OnSide(along, edge)
    DragTo(edge, drag.along)
end

local function TabMouseDown(_, button)
    if not (TabsMovable() and IsControlKeyDown()) then return end
    if button == "RightButton" then
        EasyFind.db.mapTabsPos = nil
        PlaceTab()
        return
    end
    if button ~= "LeftButton" then return end
    local cx, cy, left, _, top = Spots()
    local edge = ourColumn.edge or "right"
    drag.edge, drag.cx, drag.cy, drag.moved = edge, cx, cy, false
    drag.dist = drag.dist or {}
    if edge == "top" or edge == "bottom" then
        local tabLeft = backTab:GetLeft()
        drag.grab, drag.along = cx - tabLeft, tabLeft - left
    else
        local tabTop = backTab:GetTop()
        drag.grab, drag.along = tabTop - cy, tabTop - top
    end
    drag.active = true
    drag.driver = drag.driver or CreateFrame("Frame")
    Utils.SafeOnUpdate(drag.driver, drag.Step)
end

-- A tab's release after a drag or a put back is no click.
local function TabReleased(button)
    if DragEnd() then return true end
    return button ~= "LeftButton" or (IsControlKeyDown() and TabsMovable())
end

local function DragHint()
    if TabsMovable() then GameTooltip:AddLine(L["MAP_TABS_MOVE_TT"], 0.6, 0.6, 0.6, true) end
end

-- The first tab's own words: the search list's, or its first page's.
local function HomeTip()
    local def = pages[Home() or false]
    if not def then
        GameTooltip:SetText(L["MAP_SEARCH_TITLE"])
        GameTooltip:AddLine(L["MAP_SEARCH_TT"], 1, 1, 1, true)
        return
    end
    GameTooltip:SetText(def.title or def.id)
    if def.tooltip then GameTooltip:AddLine(def.tooltip, 1, 1, 1, true) end
end

local function CreateTabFrame(qmf)
    local tab = CreateFrame("Frame", "EasyFindMapSearchTab", qmf)
    -- Match the side tabs it stacks under: their size copied from
    -- MapLegendTab and the same shared tab art, so the two line up; the
    -- template-inheritance path would override our custom icon.
    local refW, refH = qmf.MapLegendTab:GetSize()
    if not refW or refW == 0 then refW, refH = TAB_W, TAB_H end
    tab:SetSize(refW, refH)
    tab:SetFrameStrata("HIGH")
    tab:SetFrameLevel(qmf.MapLegendTab:GetFrameLevel())
    tab.displayMode = "EasyFindMapSearch"
    tab:EnableMouse(true)

    local bg = tab:CreateTexture(nil, "BACKGROUND")
    bg:SetAtlas(SIDE_TAB, true)
    bg:SetPoint("CENTER", tab, "CENTER", 0, 0)

    local icon = tab:CreateTexture(nil, "ARTWORK")
    -- The map pin: this tab is where a place is found and where the
    -- directions to it live.
    icon:SetTexture(ns.GPS_ICON_TEX)
    icon:SetTexCoord(0, 1, 0, 1)
    icon:SetSize(TAB_ICON_SIZE + 2, TAB_ICON_SIZE + 2)
    -- Retail's tab art tucks under the map edge on its left, so there the
    -- icon sits 2px left of center, as on the side tabs it stacks under.
    icon:SetPoint("CENTER", tab, "CENTER", SIDE_TAB_ICON_X, 0)
    icon:SetVertexColor(Utils.RGB(TAB_ICON_DIM))
    tab._efIcon = icon

    local selectGlow = tab:CreateTexture(nil, "OVERLAY")
    selectGlow:SetAtlas(SIDE_TAB_SELECT, true)
    selectGlow:SetPoint("CENTER", bg, "CENTER", 0, 0)
    selectGlow:Hide()
    tab._efSelectGlow = selectGlow

    local hoverGlow = tab:CreateTexture(nil, "HIGHLIGHT")
    hoverGlow:SetAtlas(SIDE_TAB_HOVER, true)
    hoverGlow:SetPoint("CENTER", bg, "CENTER", 0, 0)
    tab._efSideW, tab._efSideH, tab._efIconX = refW, refH, SIDE_TAB_ICON_X
    tab._efArt = { [bg] = SIDE_TAB, [selectGlow] = SIDE_TAB_SELECT, [hoverGlow] = SIDE_TAB_HOVER }

    tab:SetScript("OnMouseDown", TabMouseDown)
    tab:SetScript("OnMouseUp", function(_, button)
        if not TabReleased(button) then ShowOurPanel(false) end
    end)
    tab:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        HomeTip()
        DragHint()
        GameTooltip:Show()
    end)
    tab:SetScript("OnLeave", GameTooltip_Hide)

    return tab
end

-- Our own Quests tab for a client whose quest log draws no side tabs:
-- the same tab art, the icon Blizzard's hidden Quests tab carries, and a
-- click that leaves our panel and shows the quest log again.
local function CreateBackTab(qmf)
    local tab = CreateFrame("Frame", "EasyFindMapQuestsTab", qmf)
    local refW, refH = qmf.QuestsTab:GetSize()
    if not refW or refW == 0 then refW, refH = TAB_W, TAB_H end
    tab:SetSize(refW, refH)
    tab:SetFrameStrata("HIGH")
    tab:SetFrameLevel(qmf.QuestsTab:GetFrameLevel())
    tab:EnableMouse(true)

    local bg = tab:CreateTexture(nil, "BACKGROUND")
    bg:SetAtlas("QuestLog-tab-side", true)
    bg:SetPoint("CENTER", tab, "CENTER", 0, 0)
    tab.art = bg

    -- The icon: whatever Blizzard's Quests tab draws besides the tab
    -- itself, else the quest log's own book.
    local icon = tab:CreateTexture(nil, "ARTWORK")
    local copied = false
    -- Blizzard's tab keeps its glyph in a region named Icon; failing
    -- that, any texture whose atlas is not tab chrome (compared in lower
    -- case: the chrome atlases mix "tab-side" and "Tab-side").
    local src = qmf.QuestsTab.Icon
    if not src then
        for _, r in ipairs({ qmf.QuestsTab:GetRegions() }) do
            if r.GetObjectType and r:GetObjectType() == "Texture" then
                local atlas = r.GetAtlas and r:GetAtlas()
                local low = atlas and atlas:lower() or ""
                if atlas and not low:find("tab") and not low:find("glow") then src = r break end
            end
        end
    end
    if src then
        local atlas = src.GetAtlas and src:GetAtlas()
        if atlas then
            icon:SetAtlas(atlas, false)
            copied = true
        elseif src.GetTexture and src:GetTexture() then
            icon:SetTexture(src:GetTexture())
            if src.GetTexCoord then icon:SetTexCoord(src:GetTexCoord()) end
            copied = true
        end
    end
    if not copied then icon:SetTexture("Interface\\QuestFrame\\UI-QuestLog-BookIcon") end
    icon:SetSize(TAB_ICON_SIZE + 4, TAB_ICON_SIZE + 4)
    icon:SetPoint("CENTER", tab, "CENTER", 0, 0)
    icon:SetVertexColor(Utils.RGB(TAB_ICON_GOLD))
    tab._efIcon = icon

    local selectGlow = tab:CreateTexture(nil, "OVERLAY")
    selectGlow:SetAtlas("QuestLog-Tab-side-Glow-Select", true)
    selectGlow:SetPoint("CENTER", bg, "CENTER", 0, 0)
    selectGlow:Show()
    tab._efSelectGlow = selectGlow

    local hoverGlow = tab:CreateTexture(nil, "HIGHLIGHT")
    hoverGlow:SetAtlas("QuestLog-Tab-side-Glow-hover", true)
    hoverGlow:SetPoint("CENTER", bg, "CENTER", 0, 0)
    tab._efSideW, tab._efSideH, tab._efArtW = refW, refH, bg:GetWidth()
    tab._efArt = { [bg] = "QuestLog-tab-side", [selectGlow] = "QuestLog-Tab-side-Glow-Select",
                   [hoverGlow] = "QuestLog-Tab-side-Glow-hover" }

    tab:SetScript("OnMouseDown", TabMouseDown)
    tab:SetScript("OnMouseUp", function(_, button)
        if TabReleased(button) then return end
        -- The player's way back to the quest log: the map's next open
        -- keeps it, as a click on one of the game's own tabs does.
        lastSelectedWasOurs = false
        HideOurPanel()
        RefreshSelectGlows()
    end)
    tab:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(_G["QUESTLOG_BUTTON"] or _G["QUESTS_LABEL"] or "Quests")
        DragHint()
        GameTooltip:Show()
    end)
    tab:SetScript("OnLeave", GameTooltip_Hide)
    return tab
end

-- A registered page's own side tab, stacked under the search tab with
-- the same art; its click shows that page in the shared panel.
local function CreateExtraTab(qmf, def)
    local tab = CreateFrame("Frame", "EasyFindMapTab_" .. def.id, qmf)
    local refW, refH = qmf.MapLegendTab:GetSize()
    if not refW or refW == 0 then refW, refH = TAB_W, TAB_H end
    tab:SetSize(refW, refH)
    tab:SetFrameStrata("HIGH")
    tab:SetFrameLevel(qmf.MapLegendTab:GetFrameLevel())
    tab.displayMode = "EasyFindPage_" .. def.id
    tab._efExtraTab = true
    tab:EnableMouse(true)

    local bg = tab:CreateTexture(nil, "BACKGROUND")
    bg:SetAtlas(SIDE_TAB, true)
    bg:SetPoint("CENTER", tab, "CENTER", 0, 0)

    local icon = tab:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(def.icon)
    if def.coords then icon:SetTexCoord(unpack(def.coords)) end
    local size = def.iconSize or TAB_ICON_SIZE
    icon:SetSize(size, size)
    -- Retail's tab art tucks under the map edge on its left, so there the
    -- icon sits 2px left of center, as on the side tabs it stacks under.
    icon:SetPoint("CENTER", tab, "CENTER", SIDE_TAB_ICON_X, 0)
    icon:SetVertexColor(Utils.RGB(TAB_ICON_DIM))
    tab._efIcon = icon

    local selectGlow = tab:CreateTexture(nil, "OVERLAY")
    selectGlow:SetAtlas(SIDE_TAB_SELECT, true)
    selectGlow:SetPoint("CENTER", bg, "CENTER", 0, 0)
    selectGlow:Hide()
    tab._efSelectGlow = selectGlow

    local hoverGlow = tab:CreateTexture(nil, "HIGHLIGHT")
    hoverGlow:SetAtlas(SIDE_TAB_HOVER, true)
    hoverGlow:SetPoint("CENTER", bg, "CENTER", 0, 0)
    tab._efSideW, tab._efSideH, tab._efIconX = refW, refH, SIDE_TAB_ICON_X
    tab._efArt = { [bg] = SIDE_TAB, [selectGlow] = SIDE_TAB_SELECT, [hoverGlow] = SIDE_TAB_HOVER }

    tab:SetScript("OnMouseDown", TabMouseDown)
    tab:SetScript("OnMouseUp", function(_, button)
        if not TabReleased(button) then ShowOurPanel(def.id) end
    end)
    tab:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(def.title or def.id)
        if def.tooltip then GameTooltip:AddLine(def.tooltip, 1, 1, 1, true) end
        DragHint()
        GameTooltip:Show()
    end)
    tab:SetScript("OnLeave", GameTooltip_Hide)
    return tab
end

local function EnsureExtraTab(id)
    local def = pages[id]
    if not def or def.noTab or id == Home() or extraTabs[id] then return end
    local qmf = _G["QuestMapFrame"]
    if not qmf or not qmf.MapLegendTab then return end
    extraTabs[id] = CreateExtraTab(qmf, def)
end

-- Classic's windowed map grows a side panel in its own border art, opened
-- from a toggle in its corner, as retail's quest panel.
function SidePanel.Build()
    local wmf = WorldMapFrame
    local right = _G["MiniBorderRight"]
    if not (wmf and wmf.MiniBorderFrame and wmf.ScrollContainer and right) then return nil end
    -- Art pixels, 1:1: grows by W; bars at BARS_U, divider EDGE_U, end CAP_U;
    -- the panel's metal only (the parchment shading is inside TOP, BOTTOM, RIM).
    local W, BARS_U, EDGE_U, CAP_U = 287, 199, 71, 24
    local TOP, BOTTOM, RIM = 24, 407, 73
    local LEFT_ART = "Interface\\WorldMap\\UI-WorldMapSmall-Left"
    local RIGHT_ART = "Interface\\WorldMap\\UI-WorldMapSmall-Right"
    SidePanel.W = W
    local f = CreateFrame("Frame", "EasyFindMapSidePanel", wmf)
    f:SetAllPoints(wmf)
    f:SetFrameLevel(wmf.MiniBorderFrame:GetFrameLevel())
    f:Hide()
    local function Piece(file, u0, u1, v0, v1, x, y)
        local t = f:CreateTexture(nil, "ARTWORK")
        local w = file == LEFT_ART and 512 or 128
        t:SetTexture(file)
        t:SetTexCoord(u0 / w, u1 / w, v0 / 512, v1 / 512)
        t:SetSize(u1 - u0, v1 - v0)
        t:SetPoint("TOPLEFT", right, "TOPLEFT", x, y)
    end
    -- Over the map the bars keep its shading; over the panel, metal only.
    local barsEnd, mapEnd = BARS_U + CAP_U + W, BARS_U + EDGE_U
    Piece(LEFT_ART, BARS_U, mapEnd, 0, 512, 0, 0)
    Piece(LEFT_ART, mapEnd, barsEnd, 0, TOP, EDGE_U, 0)
    Piece(LEFT_ART, mapEnd, barsEnd, BOTTOM, 512, EDGE_U, -BOTTOM)
    Piece(RIGHT_ART, EDGE_U, EDGE_U + 8, TOP, BOTTOM, EDGE_U, -TOP)
    Piece(RIGHT_ART, CAP_U, 128, 0, TOP, CAP_U + W, 0)
    Piece(RIGHT_ART, CAP_U, 128, BOTTOM, 512, CAP_U + W, -BOTTOM)
    Piece(RIGHT_ART, RIM, 128, TOP, BOTTOM, RIM + W, -TOP)
    -- The window's stone, as retail's frames have behind their panels.
    local rock = f:CreateTexture(nil, "BACKGROUND")
    rock:SetTexture("Interface\\FrameGeneral\\UI-Background-Rock", "REPEAT", "REPEAT")
    rock:SetHorizTile(true)
    rock:SetVertTile(true)
    rock:SetPoint("TOPLEFT", right, "TOPLEFT", EDGE_U + 7, 2 - TOP)
    rock:SetPoint("BOTTOMRIGHT", right, "TOPLEFT", RIM + W + 1, -BOTTOM - 1)
    -- Room for the quest border round the panel (3 out, 7 up, 6 down).
    -- Hung from frames: secure cast buttons cannot be placed through art.
    local RIGHT_X = 12 + 512   -- the right piece's left edge in the window
    local contents = CreateFrame("Frame", nil, f)
    contents:SetPoint("TOPLEFT", f, "TOPLEFT", RIGHT_X + EDGE_U + 12, -TOP - 8)
    contents:SetPoint("BOTTOMRIGHT", f, "TOPLEFT", RIGHT_X + RIM + W - 4, 7 - BOTTOM)
    contents:EnableMouse(true)
    f.ContentsAnchor = contents
    SidePanel.frame = f

    -- The toggle: the client's square button, retail's arrow, our pin, in
    -- the map's inner corner.
    local toggle = CreateFrame("Button", "EasyFindMapSidePanelToggle", wmf)
    toggle:SetSize(32, 32)
    -- Over the map's pins, which take the levels from 2000 up.
    local levels = wmf.GetPinFrameLevelsManager and wmf:GetPinFrameLevelsManager()
    toggle:SetFrameLevel(((levels and levels.maxLevel) or 2000) + 1)
    toggle:SetPoint("BOTTOMRIGHT", right, "TOPLEFT", RIM - 1, 1 - BOTTOM)
    toggle:SetNormalTexture("Interface\\Buttons\\UI-SquareButton-Up")
    toggle:SetPushedTexture("Interface\\Buttons\\UI-SquareButton-Down")
    toggle:GetNormalTexture():SetTexCoord(2 / 32, 29 / 32, 3 / 32, 29 / 32)
    toggle:GetPushedTexture():SetTexCoord(2 / 32, 29 / 32, 3 / 32, 29 / 32)
    toggle:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    local arrow = toggle:CreateTexture(nil, "OVERLAY")
    arrow:SetTexture("Interface\\Buttons\\SquareButtonTextures")
    arrow:SetSize(11, 11)
    local pin = toggle:CreateTexture(nil, "OVERLAY")
    pin:SetTexture(ns.GPS_ICON_TEX)
    pin:SetSize(18, 18)
    pin:SetVertexColor(Utils.RGB(TAB_ICON_GOLD))
    local function PlaceGlyphs(dx, dy)
        arrow:SetPoint("LEFT", toggle, "LEFT", 5 + dx, dy)
        pin:SetPoint("CENTER", toggle, "CENTER", 4 + dx, dy)
    end
    PlaceGlyphs(0, 0)
    toggle:SetScript("OnMouseDown", function() PlaceGlyphs(1, -1) end)
    toggle:SetScript("OnMouseUp", function() PlaceGlyphs(0, 0) end)
    toggle:SetScript("OnClick", function()
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
        if selectedIsOurs then
            lastSelectedWasOurs = false
            EasyFind.db.mapSidePanelOpen = false
            HideOurPanel()
        else
            ShowOurPanel()
        end
    end)
    toggle:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        HomeTip()
        GameTooltip:Show()
    end)
    toggle:SetScript("OnLeave", GameTooltip_Hide)
    toggle:Hide()
    SidePanel.toggle, SidePanel.arrow = toggle, arrow
    SidePanel.RefreshToggle()
    if wmf.SynchronizeDisplayState then hooksecurefunc(wmf, "SynchronizeDisplayState", SidePanel.ClientPlacedClose) end
    return f
end

-- Retail's book page and quest border on the panel, from EasyFind's copies
-- (the classic clients have neither); the border is the client's nine-slice.
function SidePanel.Paper(p)
    local RIM_TEX = "Interface\\AddOns\\EasyFind\\textures\\QuestRim"
    local paper = p:CreateTexture(nil, "BACKGROUND", nil, -1)
    paper:SetTexture("Interface\\AddOns\\EasyFind\\textures\\QuestPaper")
    paper:SetTexCoord(0, 307 / 512, 0, 510 / 512)
    paper:SetAllPoints(p)
    local rim = CreateFrame("Frame", nil, p)
    rim:SetPoint("TOPLEFT", p, "TOPLEFT", -3, 7)
    rim:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 3, -6)
    rim:SetFrameLevel(p:GetFrameLevel() + 2)
    -- The 2x copy's cuts (of 256): corners to 106, a 2-pixel middle to 108,
    -- the rim to 214; corners draw 53 across, as the client's slices.
    local cuts = { 0, 106 / 256, 108 / 256, 214 / 256 }
    local C = 53
    -- Each cut: its column and row, width and height (0 = from its anchors),
    -- then its anchors on the rim.
    for _, c in ipairs({
        { 1, 1, C, C, { "TOPLEFT", 0, 0 } },
        { 3, 1, C, C, { "TOPRIGHT", 0, 0 } },
        { 1, 3, C, C, { "BOTTOMLEFT", 0, 0 } },
        { 3, 3, C, C, { "BOTTOMRIGHT", 0, 0 } },
        { 2, 1, 0, C, { "TOPLEFT", C, 0 }, { "TOPRIGHT", -C, 0 } },
        { 2, 3, 0, C, { "BOTTOMLEFT", C, 0 }, { "BOTTOMRIGHT", -C, 0 } },
        { 1, 2, C, 0, { "TOPLEFT", 0, -C }, { "BOTTOMLEFT", 0, C } },
        { 3, 2, C, 0, { "TOPRIGHT", 0, -C }, { "BOTTOMRIGHT", 0, C } },
        { 2, 2, 0, 0, { "TOPLEFT", C, -C }, { "BOTTOMRIGHT", -C, C } },
    }) do
        local t = rim:CreateTexture(nil, "BORDER")
        t:SetTexture(RIM_TEX)
        t:SetTexCoord(cuts[c[1]], cuts[c[1] + 1], cuts[c[2]], cuts[c[2] + 1])
        if c[3] > 0 then t:SetWidth(c[3]) end
        if c[4] > 0 then t:SetHeight(c[4]) end
        for i = 5, #c do t:SetPoint(c[i][1], rim, c[i][1], c[i][2], c[i][3]) end
    end
    local filigree = rim:CreateTexture(nil, "ARTWORK")
    filigree:SetTexture(RIM_TEX)
    filigree:SetTexCoord(0, 96 / 256, 216 / 256, 254 / 256)
    filigree:SetSize(48, 19)
    filigree:SetPoint("TOP", rim, "TOP", 0, 1)
end

function SidePanel.RefreshToggle()
    local c = _G.SQUARE_BUTTON_TEXCOORDS and _G.SQUARE_BUTTON_TEXCOORDS[SidePanel.frame:IsShown() and "LEFT" or "RIGHT"]
    if c then SidePanel.arrow:SetTexCoord(c[1], c[2], c[3], c[4]) end
end

-- The client's close button (the maximize button rides on it): its place as
-- the client last set it, and the new end's while the panel is open.
function SidePanel.PlaceClose()
    local close = _G["WorldMapFrameCloseButton"]
    if not close then return end
    if not SidePanel.closeMoved then SidePanel.closeAt = { close:GetPoint(1) } end
    local at = SidePanel.closeAt
    if SidePanel.frame:IsShown() and at[2] == _G["MiniBorderRight"] then
        close:SetPoint(at[1], at[2], at[3], at[4] + SidePanel.W, at[5])
        SidePanel.closeMoved = true
    end
end

function SidePanel.ClientPlacedClose()
    SidePanel.closeMoved = false
    SidePanel.PlaceClose()
end

-- Open beside the windowed map; the full-screen map has no room for it.
function SidePanel.Expand()
    local wmf = WorldMapFrame
    if not wmf:IsShown() or wmf:IsMaximized() then return false end
    local f = SidePanel.frame
    if not f:IsShown() then
        f:Show()
        _G["MiniBorderRight"]:Hide()
        SidePanel.PlaceClose()
    end
    EasyFind.db.mapSidePanelOpen = true
    SidePanel.RefreshToggle()
    return true
end

function SidePanel.Collapse()
    local f = SidePanel.frame
    if f:IsShown() then
        f:Hide()
        _G["MiniBorderRight"]:Show()
        local close = _G["WorldMapFrameCloseButton"]
        if close and SidePanel.closeMoved then close:SetPoint(unpack(SidePanel.closeAt)) end
        SidePanel.closeMoved = false
    end
    SidePanel.RefreshToggle()
end

-- The toggle shows on the windowed map, and the panel opens as it was left.
function SidePanel.Sync()
    local wmf = WorldMapFrame
    local windowed = TabEnabled() and not wmf:IsMaximized()
    SidePanel.toggle:SetShown(windowed)
    if not windowed then
        HideOurPanel()
        SidePanel.Collapse()
    elseif lastSelectedWasOurs and wmf:IsShown() and not selectedIsOurs then
        ShowOurPanel()
    end
end


-- Sibling content panel: paper backdrop, gold border, the cog, the bar
-- that leads to a page, and the search list's own widgets where it is.
local function CreatePanel(qmf)
    local anchor = qmf.ContentsAnchor or qmf.QuestsFrame or qmf

    local outer = CreateFrame("Frame", "EasyFindMapSearchOuter", qmf)
    outer:SetAllPoints(anchor)
    if qmf.ContentFrames then
        -- Over the quest log it covers, whose path buttons sit at level 100,
        -- and catching the clicks and wheel its see-through rows would take.
        outer:SetFrameLevel(qmf:GetFrameLevel() + COVER_LEVEL)
        outer:EnableMouse(true)
        outer:EnableMouseWheel(true)
        outer:SetScript("OnMouseWheel", SwallowWheel)
    else
        outer:EnableMouse(false)
    end

    local p = CreateFrame("Frame", "EasyFindMapSearchPanel", outer)
    p:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, -SEARCH_STRIP)
    -- The scroll bars' strip right of the panel: retail's matches its quest
    -- log's; the side panel's holds the bar and no more.
    local strip = SidePanel.frame and 16 or 22
    p.barGap = SidePanel.frame and 5 or 8
    p:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", -strip, 0)
    p:EnableMouse(true)
    p.outer, p.anchor = outer, anchor
    outer:Hide()

    -- Retail's quest panel paper and rim; the side panel draws the map's.
    if not SidePanel.frame then
        local paper = p:CreateTexture(nil, "BACKGROUND", nil, -1)
        paper:SetAtlas("QuestLog-main-background", true)
        paper:SetAllPoints(p)
        p.paper = paper

        -- Don't SetAllPoints on the border: the template carries its own
        -- anchors that extend the frame a few pixels outside its parent so
        -- the nineslice interior lines up with the parent's rect.
        local border = CreateFrame("Frame", nil, p, "QuestLogBorderFrameTemplate")
        border:SetFrameLevel(p:GetFrameLevel() + 2)
        -- Border is decorative chrome; it never needs mouse input. Leaving
        -- it on ate the first click on every row.
        border:EnableMouse(false)
        p.border = border
    else
        SidePanel.Paper(p)
    end

    local cog = CreateFilterCog(outer)
    cog:SetSize(15, 16)
    cog:SetPoint("TOPRIGHT", p, "TOPRIGHT", 19, 25)
    cog:SetScript("OnClick", function()
        -- On a page with a menu of its own: that menu; else the list's.
        local page = activePage and pages[activePage]
        if page and page.cog then return page.cog(cog) end
        if search then search.Cog(cog) end
    end)
    p.cog = cog
    p.inSidePanel = SidePanel.frame ~= nil
    if search then search.Build(p, outer) end

    -- The directions bar above the results (see UpdatePageBar).
    local pageBar = ns.CreateModernButton(p, "", 100, 20)
    pageBar:ClearAllPoints()
    pageBar:SetPoint("TOPLEFT", p, "TOPLEFT", 4, -4)
    pageBar:SetPoint("TOPRIGHT", p, "TOPRIGHT", -4, -4)
    pageBar:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    pageBar:SetScript("OnClick", function(self, button)
        -- On a page the bar leads back to the search.
        if self.pageID == false then
            if button == "LeftButton" then ShowOurPanel(false) end
            return
        end
        local def = self.pageID and pages[self.pageID]
        if not def then return end
        if button == "RightButton" then
            if def.onBarMenu then def.onBarMenu(self) end
            return
        end
        ShowOurPanel(self.pageID)
    end)
    -- An X at the bar's right while the cursor is on it: the page's route
    -- cleared without opening the page.
    local clearX = ns.CreateCloseX(pageBar, 12)
    clearX:SetPoint("RIGHT", pageBar, "RIGHT", -6, 0)
    clearX:Hide()
    clearX:SetScript("OnClick", function()
        local def = pageBar.pageID and pages[pageBar.pageID]
        if def and def.clear then def.clear() end
    end)
    local function HoverX()
        local def = pageBar.pageID and pages[pageBar.pageID]
        clearX:SetShown(def and def.clear and (pageBar:IsMouseOver() or clearX:IsMouseOver()) or false)
    end
    pageBar:HookScript("OnEnter", HoverX)
    pageBar:HookScript("OnLeave", function() Utils.SafeAfter(0.05, HoverX) end)
    clearX:HookScript("OnLeave", function() Utils.SafeAfter(0.05, HoverX) end)
    pageBar:Hide()
    p.pageBar = pageBar
    if search then search.Built(p) end

    return p
end

-- A page under the search tab, registered by an extension:
-- { id, icon, coords, iconSize, title, tooltip, build(frame), onShow(frame),
-- cog(anchor) }. build fills the frame once; onShow runs every time the page
-- comes up; cog keeps the tab's cog on the page, a click calling it.
function MapTab:RegisterPage(def)
    if not (def and def.id) then return end
    if not pages[def.id] then pageOrder[#pageOrder + 1] = def.id end
    pages[def.id] = def
    Wake()
    if initialized then
        EnsureExtraTab(def.id)
        PlaceTab()
    end
end

-- The search list comes with its extension: the tab's first view from then on.
function MapTab:SetSearch(provider)
    search = provider
    Wake()
end

-- For the list's own code. The panel up on a view (false: the tab's first,
-- nil: the last shown), and whether it took.
function MapTab.ShowView(id)
    ShowOurPanel(id)
    return selectedIsOurs
end
-- The page showing, nil on the list.
function MapTab.ActivePage()
    return activePage and pages[activePage] or nil
end
function MapTab.ShowList()
    SelectPage(false)
    RefreshSelectGlows()
end

-- Re-derive the directions bar (a page's content changed).
function MapTab:RefreshPageBar()
    UpdatePageBar()
end

-- Back to the tab's first view, if the panel is up.
function MapTab:ShowSearchView()
    if not (panel and selectedIsOurs) then return end
    SelectPage(false)
    RefreshSelectGlows()
    if activePage == nil and search then search.Run() end
end

function MapTab:GetPageFrame(id)
    local def = pages[id]
    return def and def.frame
end

function MapTab:IsPageShowing(id)
    return selectedIsOurs and activePage == id and panel ~= nil and (panel.outer or panel):IsShown()
end

-- Open the map if needed and show a registered page.
function MapTab:ShowPage(id)
    if not TabEnabled() or not pages[id] then return false end
    if not initialized then self:Initialize() end
    if not WorldMapFrame or not WorldMapFrame:IsShown() then
        ns.MapSearch.OpenMap()
        if not initialized then self:Initialize() end
    end
    if not panel then return false end
    ShowOurPanel(id)
    if not selectedIsOurs then return false end
    SafeAfter(0, function()
        if panel and not (panel.outer or panel):IsVisible() and WorldMapFrame and WorldMapFrame:IsShown() then
            ShowOurPanel(id)
        end
    end)
    return true
end

function MapTab:IsOpen()
    return selectedIsOurs and panel and (panel.outer or panel):IsVisible() or false
end

function MapTab:Close()
    lastSelectedWasOurs = false
    if SidePanel.frame then EasyFind.db.mapSidePanelOpen = false end
    HideOurPanel()
end


-- The tab's flat side to its art's: the atlas is drawn at its own size in
-- the middle of the tab, its art 3 of its 51 columns in (the side's sizes,
-- however the tab is turned).
local function TabArtInset(tab)
    local w = tab._efArtW
    if not (w and w > 0) then return 3 end
    return (tab._efSideW - w) / 2 + w * 3 / 51
end

-- Our tabs under the lowest shown side tab of the quest log (IsSideTab).
function PlaceTab()
    if not tabFrame then return end
    local qmf = _G["QuestMapFrame"]
    if not qmf then return end
    local lowest, lowestBottom
    for _, child in ipairs({ qmf:GetChildren() }) do
        if child ~= tabFrame and not child._efExtraTab and IsSideTab(child) then
            if not child.displayMode then JoinColumnTab(child) end
            local b = child:IsShown() and child:GetBottom()
            if b and (not lowestBottom or b < lowestBottom) then
                lowest, lowestBottom = child, b
            end
        end
    end
    local edge = "right"
    if backTab and lowest then backTab:Hide() end
    if lowest then
        After(tabFrame, lowest, edge)
    elseif qmf.QuestsTab and not qmf.QuestsTab:IsShown() then
        -- No side tab is drawn (WoW Forever's quest log has none): our
        -- Quests tab takes the first slot, where Blizzard's hidden one
        -- still sits, and the search tab goes under it, instead of
        -- floating under two invisible tabs with no way back.
        if not backTab then backTab = CreateBackTab(qmf) end
        backTab:ClearAllPoints()
        -- Against the visible border's outer edge, down from the pane's top.
        -- The game's border art ends 9 inside the window (the tab art has
        -- 3 of padding); a frame drawn round the window with the game's
        -- faded out ends 4 inside (measured).
        local wmf = _G["WorldMapFrame"]
        local nine = wmf and wmf.BorderFrame and wmf.BorderFrame.NineSlice
        local inset = (nine and nine:GetAlpha() < 0.01) and -4 or -12
        -- On a replacement map the frame edge is the border.
        local openers = ns.SearchOpeners
        local replaced = openers and openers.Replacement and openers.Replacement("worldMap")
        local own = replaced and replaced.GetFrame("worldMap")
        if own and own:IsVisible() then
            -- Its Era art is 768 rows tall; the last column of the rim is
            -- clear, the edge line in the two before it: the art's flat
            -- side over the outer one.
            local row = own:GetHeight() / 768 * own:GetEffectiveScale() / backTab:GetEffectiveScale()
            wmf, inset = own, -(TabArtInset(backTab) + 2 * row)
        end
        -- Compare both tops on screen, then convert to the tab's scale.
        local qTop, wTop = qmf:GetTop(), wmf and wmf:GetTop()
        if qTop and wTop then
            local drop = (qTop * qmf:GetEffectiveScale() - wTop * wmf:GetEffectiveScale()) / backTab:GetEffectiveScale()
            local along, pos = drop - 28, TabsPos()
            ourColumn.host, ourColumn.inset = wmf, inset
            if pos then
                edge, along = pos.edge, OnSide(pos.along, pos.edge)
            else
                local spans, depth = EdgeSpans(wmf, backTab)
                along = spans and ClearStart(spans, along, ColumnHeight(), depth) or along
            end
            PlaceFirst(edge, along)
        else
            Orient(backTab, edge)
            backTab:ClearAllPoints()
            backTab:SetPoint("TOPLEFT", qmf, "TOPRIGHT", -9, -28)
            After(tabFrame, backTab, edge)
        end
        backTab:Show()
    elseif qmf.MapLegendTab then
        After(tabFrame, qmf.MapLegendTab, edge)
    else
        Orient(tabFrame, edge)
        tabFrame:ClearAllPoints()
        tabFrame:SetPoint("LEFT", qmf, "RIGHT", 0, 0)
    end
    ChainPages(edge)
end

function MapTab:Initialize()
    if not TabEnabled() then
        self:Close()
        if initialized and tabFrame then tabFrame:Hide() end
        for _, extraTab in pairs(extraTabs) do extraTab:Hide() end
        if initialized and panel then
            if panel.outer then panel.outer:Hide() else panel:Hide() end
        end
        if SidePanel.frame then
            HideOurPanel()
            SidePanel.Collapse()
            SidePanel.toggle:Hide()
        end
        return
    end
    if initialized then
        -- The list switched off under the open panel: on to what the tab opens on now.
        if selectedIsOurs and activePage == nil and not SearchOn() then MapTab.ShowList() end
        return
    end
    local qmf = _G["QuestMapFrame"]
    if not (qmf and qmf.MapLegendTab) then
        -- No quest panel with side tabs beside this map: the side panel.
        qmf = SidePanel.Build()
        if not qmf then return end
    end
    initialized = true

    if SidePanel.frame then
        panel = CreatePanel(qmf)
        lastSelectedWasOurs = EasyFind.db.mapSidePanelOpen == true
    else
        tabFrame = CreateTabFrame(qmf)
        panel = CreatePanel(qmf)
        for i = 1, #pageOrder do EnsureExtraTab(pageOrder[i]) end
        PlaceTab()
    end

    -- Every tab switch, the game's and a third-party framework's. A click
    -- on the game's tab of the mode still set returns early; the hook
    -- still runs and our panel goes.
    local function OtherTabPicked(_, displayMode)
        if displayMode then
            lastSelectedWasOurs = false
            if selectedIsOurs then HideOurPanel() end
        end
    end
    if qmf.SetDisplayMode then hooksecurefunc(qmf, "SetDisplayMode", OtherTabPicked) end
    if LibStub then
        local ok, lwmt = pcall(LibStub, "LibWorldMapTabs", true)
        if ok and lwmt and type(lwmt.SetDisplayMode) == "function" then
            hooksecurefunc(lwmt, "SetDisplayMode", OtherTabPicked)
        end
    end

    -- Re-place on next frame to pick up late-registering third-party
    -- tabs. Opportunistically measure Blizzard's SearchBox so the align
    -- cache populates before the user ever clicks our tab.
    if WorldMapFrame then
        WorldMapFrame:HookScript("OnShow", function()
            PlaceTab()
            SafeAfter(0, PlaceTab)
            SafeAfter(0, function()
                if panel and panel.MeasureBlizzardSearch then
                    panel.MeasureBlizzardSearch()
                end
            end)
            local function shouldRestoreEasyFindTab()
                return lastSelectedWasOurs
                    and not (search and search.Pending())
                    and TabEnabled()
                    and not (WorldMapFrame.IsMaximized and WorldMapFrame:IsMaximized())
            end
            local function restoreEasyFindTab()
                if shouldRestoreEasyFindTab()
                   and panel
                   and WorldMapFrame and WorldMapFrame:IsShown() then
                    ShowOurPanel()
                end
            end
            -- A focus or a query asked for before the map was up.
            if search then search.MapShown() end
            -- Switch immediately so the native tab doesn't flash first;
            -- next-frame pass defends against late tab restoration.
            if shouldRestoreEasyFindTab() then
                restoreEasyFindTab()
                SafeAfter(0, restoreEasyFindTab)
            end
        end)
        WorldMapFrame:HookScript("OnHide", function()
            if selectedIsOurs then
                lastSelectedWasOurs = true
                HideOurPanel()
            elseif search then
                search.Release(true)
            end
            if search then search.MapHidden() end
        end)
    end

    if WorldMapFrame and WorldMapFrame.IsMaximized then
        local function UpdateTabVisibility()
            if SidePanel.frame then SidePanel.Sync() return end
            if not tabFrame then return end
            if not TabEnabled() then
                HideOurPanel()
                tabFrame:Hide()
                return
            end
            if WorldMapFrame:IsMaximized() then
                HideOurPanel()
                tabFrame:Hide()
            else
                tabFrame:Show()
                PlaceTab()
            end
        end
        hooksecurefunc(WorldMapFrame, "Maximize", UpdateTabVisibility)
        hooksecurefunc(WorldMapFrame, "Minimize", UpdateTabVisibility)
        WorldMapFrame:HookScript("OnShow", UpdateTabVisibility)
        UpdateTabVisibility()
    end

    -- The list's rows are the shown map's: they follow it.
    hooksecurefunc(WorldMapFrame, "OnMapChanged", function()
        -- Not for a hovered row's turn: the rows would move under the cursor.
        if ns.MapSearch and ns.MapSearch:HoldsTurn() then return end
        if search and selectedIsOurs and panel and panel:IsShown() then search.MapChanged() end
    end)

    if search then search.Ready() end
end

-- The first page or the search list wakes the tab: set up once the world
-- map's code is in, at login or when that loads.
local awake
function Wake()
    if awake then return end
    awake = true
    local Loaded = C_AddOns and C_AddOns.IsAddOnLoaded
    local function Setup() MapTab:Initialize() end
    local eventFrame = CreateFrame("Frame")
    eventFrame:RegisterEvent("ADDON_LOADED")
    eventFrame:RegisterEvent("PLAYER_LOGIN")
    eventFrame:SetScript("OnEvent", function(_, event, addonName)
        if event == "ADDON_LOADED" and addonName ~= "Blizzard_WorldMap" then return end
        if Loaded and Loaded("Blizzard_WorldMap") then SafeAfter(0, Setup) end
    end)
    -- Woken in the world (a page added late): the map may be in already.
    if IsLoggedIn() and Loaded and Loaded("Blizzard_WorldMap") then SafeAfter(0, Setup) end
end
