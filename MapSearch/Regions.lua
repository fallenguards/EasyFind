local _, ns = ...

-- An extension's water on the world map (a provider's areas(row), MINOR 17):
-- violet or its areaColor with a white edge and gold dots (MINOR 18), on the map in view, a zone's water on its
-- continent too. The hovered row's water shows over the picked row's,
-- which comes back as the hover ends.
local Regions = {}
ns.MapRegions = Regions

local Utils = ns.Utils
local tsort, mfloor, mmin = Utils.tsort, Utils.mfloor, Utils.mmin
local CreateFrame = CreateFrame
local GetMapRectOnMap = C_Map and C_Map.GetMapRectOnMap

local ROWS = 300                    -- fill strips over a map's height
local FILL_R, FILL_G, FILL_B, FILL_A = 0.67, 0.35, 0.94, 0.6   -- violet: blue hid on the water
local EDGE_R, EDGE_G, EDGE_B, EDGE_A = 0.93, 0.97, 1, 0.95
local EDGE_PX = 1.5
local DOT_PX, DOT_RIM_PX = 9, 1.5
local DOT_TEX = "Interface\\AddOns\\EasyFind\\textures\\FilterButtonCircle"
local NONE = {}

-- Strips filling rings (flat map 0-1 points, even-odd: an island is a hole),
-- as flat { top, bottom, left, right, ... }, rows of them to a map's height.
local xs = {}
function Regions.Spans(fill, rows)
    rows = rows or ROWS
    local top, bottom = 1, 0
    for _, ring in ipairs(fill) do
        for i = 2, #ring, 2 do
            local y = ring[i]
            if y < top then top = y end
            if y > bottom then bottom = y end
        end
    end
    local out = {}
    if top > bottom then return out end
    for r = mfloor(top * rows), mmin(rows - 1, mfloor(bottom * rows)) do
        local y = (r + 0.5) / rows
        wipe(xs)
        for _, ring in ipairs(fill) do
            local n = #ring
            if n >= 6 then
                local px, py = ring[n - 1], ring[n]
                for i = 1, n - 1, 2 do
                    local x, qy = ring[i], ring[i + 1]
                    if (py <= y and y < qy) or (qy <= y and y < py) then
                        xs[#xs + 1] = px + (y - py) * (x - px) / (qy - py)
                    end
                    px, py = x, qy
                end
            end
        end
        if #xs >= 2 then
            tsort(xs)
            for k = 1, #xs - 1, 2 do
                out[#out + 1] = r / rows
                out[#out + 1] = (r + 1) / rows
                out[#out + 1] = xs[k]
                out[#out + 1] = xs[k + 1]
            end
        end
    end
    return out
end

-- Where a region's map lies on the map in view: left, top, width, height in 0-1.
function Regions.Placement(regionMap, viewed)
    if regionMap == viewed then return 0, 0, 1, 1 end
    if not (GetMapRectOnMap and regionMap and viewed) then return nil end
    local minX, maxX, minY, maxY = GetMapRectOnMap(regionMap, viewed)
    if not (minX and maxX and minY and maxY) or maxX <= minX or maxY <= minY then return nil end
    return minX, minY, maxX - minX, maxY - minY
end
local Placement = Regions.Placement

-- Drawing ---------------------------------------------------------------------

local layer
local strips, lines, dots = {}, {}, {}
local spansOf = setmetatable({}, { __mode = "k" })

local function Layer()
    if layer then return layer end
    local canvas = WorldMapFrame and WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child
    if not canvas then return nil end
    layer = CreateFrame("Frame", nil, canvas)
    layer:Hide()
    layer:SetAllPoints(canvas)
    -- Over the map's own layers, under the zone outline (400) and marks.
    layer:SetFrameStrata("TOOLTIP")
    layer:SetFrameLevel(390)
    layer:EnableMouse(false)
    hooksecurefunc(WorldMapFrame, "OnMapChanged", function() Regions.Redraw() end)
    return layer
end

local function Strip(i)
    local t = strips[i]
    if not t then
        t = layer:CreateTexture(nil, "ARTWORK")
        strips[i] = t
    end
    return t
end

local function Edge(i)
    local l = lines[i]
    if not l then
        l = layer:CreateLine(nil, "OVERLAY")
        l:SetColorTexture(EDGE_R, EDGE_G, EDGE_B, EDGE_A)
        lines[i] = l
    end
    return l
end

-- A gold disc on a dark rim.
local function Dot(i)
    local d = dots[i]
    if not d then
        d = { rim = layer:CreateTexture(nil, "OVERLAY", nil, 1), core = layer:CreateTexture(nil, "OVERLAY", nil, 2) }
        d.rim:SetTexture(DOT_TEX)
        d.rim:SetVertexColor(0.22, 0.14, 0, 1)
        d.core:SetTexture(DOT_TEX)
        d.core:SetVertexColor(1, 0.77, 0.16, 1)
        dots[i] = d
    end
    return d
end

-- regions: { { mapID, fill = { ring }, edges = { line }, dots = { x, y, ... } } },
-- filled in color { r, g, b }. True when any of it lies on the map in view.
local function Draw(regions, color)
    local f = Layer()
    if not f then return false end
    local viewed = WorldMapFrame:GetMapID()
    local canvas = f:GetParent()
    local W, H = canvas:GetWidth(), canvas:GetHeight()
    local thick = ns.UIToCanvas and ns.UIToCanvas(EDGE_PX) or EDGE_PX
    local dot = ns.UIToCanvas and ns.UIToCanvas(DOT_PX) or DOT_PX
    local rim = ns.UIToCanvas and ns.UIToCanvas(DOT_RIM_PX) or DOT_RIM_PX
    local s, n, m = 0, 0, 0
    for _, region in ipairs(regions) do
        local left, top, w, h = Placement(region.mapID, viewed)
        if left then
            local spans = spansOf[region]
            if not spans then
                spans = Regions.Spans(region.fill or NONE)
                spansOf[region] = spans
            end
            for k = 1, #spans, 4 do
                s = s + 1
                local t = Strip(s)
                t:SetColorTexture(color[1], color[2], color[3], FILL_A)
                local x0 = left + spans[k + 2] * w
                local y0 = top + spans[k] * h
                t:ClearAllPoints()
                t:SetPoint("TOPLEFT", f, "TOPLEFT", x0 * W, -y0 * H)
                t:SetSize((spans[k + 3] - spans[k + 2]) * w * W, (spans[k + 1] - spans[k]) * h * H)
                t:Show()
            end
            for _, edge in ipairs(region.edges or NONE) do
                for k = 1, #edge - 3, 2 do
                    n = n + 1
                    local l = Edge(n)
                    l:SetThickness(thick)
                    l:SetStartPoint("TOPLEFT", f, (left + edge[k] * w) * W, -(top + edge[k + 1] * h) * H)
                    l:SetEndPoint("TOPLEFT", f, (left + edge[k + 2] * w) * W, -(top + edge[k + 3] * h) * H)
                    l:Show()
                end
            end
            local spots = region.dots or NONE
            for k = 1, #spots - 1, 2 do
                m = m + 1
                local d = Dot(m)
                local x, y = (left + spots[k] * w) * W, -(top + spots[k + 1] * h) * H
                d.rim:SetSize(dot, dot)
                d.rim:SetPoint("CENTER", f, "TOPLEFT", x, y)
                d.core:SetSize(dot - 2 * rim, dot - 2 * rim)
                d.core:SetPoint("CENTER", f, "TOPLEFT", x, y)
                d.rim:Show()
                d.core:Show()
            end
        end
    end
    for i = s + 1, #strips do strips[i]:Hide() end
    for i = n + 1, #lines do lines[i]:Hide() end
    for i = m + 1, #dots do
        dots[i].rim:Hide()
        dots[i].core:Hide()
    end
    local any = s > 0 or n > 0 or m > 0
    f:SetShown(any)
    return any
end

-- State -----------------------------------------------------------------------

-- A row's water, asked of its provider once a session.
local regionsOf = setmetatable({}, { __mode = "k" })
function Regions.Of(data)
    if not (data and data.areasOf and data.providerRow) then return nil end
    local regions = regionsOf[data]
    if regions == nil then
        local ok, list = ns.Extensions.Run(data.areasOf, data.providerRow)
        regions = ok and type(list) == "table" and #list > 0 and list or false
        regionsOf[data] = regions
    end
    return regions or nil
end

local previewing, picked
local VIOLET = { FILL_R, FILL_G, FILL_B }

-- The provider's own fill (areaColor, MINOR 18), else violet.
local function FillOf(data)
    local provider = ns.Extensions.ProviderOf(data)
    if not (provider and provider.areaColor) then return VIOLET end
    local ok, color = ns.Extensions.Run(provider.areaColor, data.providerRow)
    if ok and type(color) == "table" and type(color[1]) == "number" and type(color[2]) == "number"
        and type(color[3]) == "number" then
        return color
    end
    return VIOLET
end

function Regions.Redraw()
    local data = previewing or picked
    local regions = data and Regions.Of(data)
    if regions then
        Draw(regions, FillOf(data))
    elseif layer then
        layer:Hide()
    end
end

-- The hovered row's water; false when it has none.
function Regions.Preview(data)
    if not Regions.Of(data) then return false end
    previewing = data
    Regions.Redraw()
    return true
end

function Regions.EndPreview()
    if not previewing then return end
    previewing = nil
    Regions.Redraw()
end

-- The picked row's water stays drawn until another pick or a clear; nil clears.
function Regions.Pick(data)
    picked = Regions.Of(data) and data or nil
    Regions.Redraw()
end

-- The map a row's water is best seen on: the one in view when some lies on
-- it, else the row's own, else its nearest water's.
function Regions.MapOf(data)
    local regions = Regions.Of(data)
    if not regions then return nil end
    local viewed = WorldMapFrame and WorldMapFrame:GetMapID()
    for _, region in ipairs(regions) do
        if region.mapID == viewed then return viewed end
    end
    if data.mapID then return data.mapID end
    local MapSearch = ns.MapSearch
    if data.placeOf and MapSearch and MapSearch.ResolvePlace then
        MapSearch.ResolvePlace(data)
        if data.mapID then return data.mapID end
    end
    return regions[1].mapID
end

-- For EasyFindDev: the layer shown, strips and lines drawn, the row drawn, dots drawn.
function Regions._peek()
    local s, n, m = 0, 0, 0
    for i = 1, #strips do if strips[i]:IsShown() then s = s + 1 end end
    for i = 1, #lines do if lines[i]:IsShown() then n = n + 1 end end
    for i = 1, #dots do if dots[i].core:IsShown() then m = m + 1 end end
    return layer and layer:IsShown() or false, s, n, previewing or picked, m
end
