local _, ns = ...

local Utils = ns.Utils
local unpack = unpack
local mpi = Utils.mpi or math.pi

local STAR_GLOW_TEXTURE = "Interface\\Cooldown\\star4"
ns.MAP_SEARCH_STAR_GLOW_TEXTURE = STAR_GLOW_TEXTURE
local CHEVRON_TEXTURE = "Interface\\AddOns\\EasyFind\\textures\\chevron"
local CHEVRON_GLOW_TEXTURE = "Interface\\AddOns\\EasyFind\\textures\\chevron-glow"
local INDICATOR_STYLES = {
    -- The tutorial pointer: chevrons sliding toward the target.
    ["Chevrons"] = {
        texture = CHEVRON_TEXTURE,
        texCoord = nil,
        preRotated = true,
        chevrons = true,
    },
    ["Classic Quest Arrow"] = {
        texture = "Interface\\MINIMAP\\MiniMap-QuestArrow",
        texCoord = nil,
        preRotated = false,
    },
    ["EasyFind Arrow"] = {
        texture = "Interface\\AddOns\\EasyFind\\MapSearch\\Images\\arrow-hq",
        texCoord = nil,
        preRotated = true,
    },
    ["Minimap Player Arrow"] = {
        texture = "Interface\\Minimap\\MinimapArrow",
        texCoord = nil,
        preRotated = false,
    },
    ["Low-res Gauntlet"] = {
        texture = "Interface\\CURSOR\\Point",
        texCoord = nil,
        preRotated = true,
        rotation = 2.356,
        offsetX = 0,
        offsetY = 0,
    },
    ["HD Gauntlet"] = {
        texture = 6116532,
        texCoord = {0.000, 0.240, 0.000, 0.420},
        preRotated = true,
        rotation = 2.356,
        offsetX = 0,
        offsetY = 0,
    },
}
-- Classic clients lack the HD cursor sheet.
if ns.Caps.classic then INDICATOR_STYLES["HD Gauntlet"] = nil end

local INDICATOR_COLORS = {
    ["Yellow"]  = {1.0, 1.0, 0.0},
    ["Gold"]    = {1.0, 0.82, 0.0},
    ["Orange"]  = {1.0, 0.5, 0.0},
    ["Red"]     = {1.0, 0.2, 0.2},
    ["Green"]   = {0.2, 1.0, 0.2},
    ["Blue"]    = {0.3, 0.6, 1.0},
    ["Purple"]  = {0.7, 0.3, 1.0},
    ["White"]   = {1.0, 1.0, 1.0},
}

ns.INDICATOR_COLORS = INDICATOR_COLORS

function ns.GetIndicatorStyleInfo(name)
    return INDICATOR_STYLES[name] or INDICATOR_STYLES["EasyFind Arrow"]
end

local function GetIndicatorColor()
    local colorName = EasyFind.db.indicatorColor or "Yellow"
    return INDICATOR_COLORS[colorName] or INDICATOR_COLORS["Yellow"]
end

ns.GetIndicatorTexture = function()
    local style = EasyFind.db.indicatorStyle or "EasyFind Arrow"
    return INDICATOR_STYLES[style] or INDICATOR_STYLES["EasyFind Arrow"]
end
ns.GetIndicatorColor = GetIndicatorColor

-- All sizes in UI coordinate units; UIToCanvas converts so visual size matches.
ns.ICON_SIZE = 48
ns.ICON_GLOW_SIZE = 68
ns.PIN_SIZE = 28
ns.PIN_GLOW_SIZE = 40
ns.HIGHLIGHT_SIZE = 30

ns.MULTI_SCALE = 1.0

ns.ZONE_ICON_SIZE = 48
ns.ZONE_ICON_GLOW_SIZE = 68

ns.BREADCRUMB_SIZE = 48

-- Marks keep their size on screen at every zoom, as the game's own pins do
-- (MapCanvasPinMixin:ApplyCurrentScale, limits 1 to 1.2 over the game's own
-- zoom range), whatever zoom a map addon reaches. In 5% steps, so marks are
-- resized only on a step.
local mlog, mexp, mfloor, mmin, mmax = math.log, math.exp, math.floor, math.min, math.max
local HOLD_STEP = mlog(1.05)
local GetMapArtLayers = C_Map and C_Map.GetMapArtLayers
local range = { lo = 0, hi = 0, w = 0, h = 0 }

-- Built from the map's art layers as the client's CreateZoomLevels does:
-- a map addon writes zoom levels of its own (Open Map's reach the world).
local function GameRange(sc)
    if not (sc and sc.Child and GetMapArtLayers) then return nil end
    local mapID, w, h = WorldMapFrame:GetMapID(), sc:GetWidth(), sc:GetHeight()
    if not (mapID and w > 0 and h > 0) then return nil end
    if range.map == mapID and range.w == w and range.h == h then return range.lo, range.hi end
    local layers = GetMapArtLayers(mapID)
    local first = layers and layers[1]
    if not (first and first.layerWidth > 0 and first.layerHeight > 0) then return nil end
    local base = mmin(w / first.layerWidth, h / first.layerHeight)
    local cur, lo = 0, nil
    for i = 1, #layers do
        local layer = layers[i]
        local delta, n, step = layer.maxScale - layer.minScale, 1, 1
        if delta > 0 then
            n = 2 + (layer.additionalZoomSteps or 0)
            step = delta / (n - 1)
        end
        for k = 0, n - 1 do
            cur = mmax(layer.minScale + step * k, cur + 0.01)
            lo = lo or cur
        end
    end
    range.map, range.w, range.h, range.lo, range.hi = mapID, w, h, lo * base, cur * base
    return range.lo, range.hi
end
ns.MapGameZoomRange = GameRange

local PIN_START, PIN_END = 1.0, 1.2
function ns.MapMarkHold()
    local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
    local lo, hi = GameRange(sc)
    if not lo then return 1 end
    local scale = sc:GetCanvasScale()
    if not (scale and scale > 0) then return 1 end
    local zoomed = hi > lo and mmin(1, mmax(0, (scale - lo) / (hi - lo))) or 0
    local k = lo / scale * (PIN_START + (PIN_END - PIN_START) * zoomed)
    return mexp(mfloor(mlog(k) / HOLD_STEP + 0.5) * HOLD_STEP)
end

-- The view zoomed or panned past what the game's own map allows: another
-- addon's world drawn around the map underneath.
local PAST = 1e-3
function ns.MapViewPast()
    local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
    local lo, hi = GameRange(sc)
    if not (lo and sc.CalculateScrollExtentsAtScale) then return false end
    local scale, w, h = sc:GetCanvasScale(), sc.Child:GetWidth(), sc.Child:GetHeight()
    if not (scale > 0 and w > 0 and h > 0) then return false end
    if scale < lo * (1 - PAST) or scale > hi * (1 + PAST) then return true end
    local x0, x1, y0, y1 = sc:CalculateScrollExtentsAtScale(scale)
    local cx = (sc:GetHorizontalScroll() + sc:GetWidth() / scale / 2) / w
    local cy = (sc:GetVerticalScroll() + sc:GetHeight() / scale / 2) / h
    return cx < x0 - PAST or cx > x1 + PAST or cy < y0 - PAST or cy > y1 + PAST
end

-- The map zooms by scaling a canvas of fixed size: a UI size in canvas
-- units is canvasWidth / viewportWidth of it, times the hold above.
function ns.UIToCanvas(uiSize)
    local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
    if not sc or not sc.Child then return uiSize end
    local canvasW = sc.Child:GetWidth()
    local viewportW = sc:GetWidth()
    if not canvasW or canvasW == 0 or not viewportW or viewportW == 0 then
        return uiSize
    end
    return uiSize * (canvasW / viewportW) * ns.MapMarkHold()
end

-- Two chevrons half a cycle apart, each sliding fast then easing toward the
-- target and fading over its last quarter; lengths are of a 48 frame.
local CHEVRON = { travel = 36 / 48, start = -10 / 48, back = 0.6, duration = 1.25, easing = 0.5,
    fadeStart = 0.75, glow = 0.7, size = 64 / 48 }
-- The art's apex points down; each way its turn and its travel.
local CHEVRON_WAYS = {
    down  = { rot = 0,        x = 0,  y = -1 },
    up    = { rot = mpi,      x = 0,  y = 1 },
    right = { rot = mpi / 2,  x = 1,  y = 0 },
    left  = { rot = -mpi / 2, x = -1, y = 0 },
}

local function ChevronsOnUpdate(driver, dt)
    local host = driver:GetParent()
    -- The frame's own bounce would carry the chevrons with it.
    local bounce = host.animGroup
    if bounce and bounce:IsPlaying() then bounce:Stop() end
    driver.elapsed = driver.elapsed + dt
    local w = host:GetWidth() or 0
    local way = CHEVRON_WAYS[host.indicatorDirection or "down"] or CHEVRON_WAYS.down
    if driver.way ~= way or driver.w ~= w then
        driver.way, driver.w = way, w
        for _, pair in ipairs(driver.pairs) do
            for _, tex in ipairs(pair) do
                tex:SetSize(w * CHEVRON.size, w * CHEVRON.size)
                tex:SetRotation(way.rot)
            end
        end
    end
    local travel, start = w * CHEVRON.travel, w * CHEVRON.start
    local base = (driver.elapsed / CHEVRON.duration) % 1
    for i, pair in ipairs(driver.pairs) do
        local phase = (base + (i - 1) / #driver.pairs) % 1
        local off = start + (travel - start) * phase ^ CHEVRON.easing - travel * CHEVRON.back
        local alpha = phase > CHEVRON.fadeStart and (1 - phase) / (1 - CHEVRON.fadeStart) or 1
        local core, glow = pair[1], pair[2]
        core:SetPoint("CENTER", host, "CENTER", way.x * off, way.y * off)
        glow:SetPoint("CENTER", host, "CENTER", way.x * off, way.y * off)
        core:SetAlpha(alpha)
        glow:SetAlpha(alpha * CHEVRON.glow)
    end
end

-- The chevrons in the indicator's color, a warmer glow behind them.
local function ShowChevrons(host, color)
    local driver = host.chevrons
    if not driver then
        driver = CreateFrame("Frame", nil, host)
        driver:SetAllPoints()
        driver.elapsed, driver.pairs = 0, {}
        for i = 1, 2 do
            local core = driver:CreateTexture(nil, "OVERLAY", nil, 1)
            core:SetTexture(CHEVRON_TEXTURE)
            core:SetBlendMode("ADD")
            local glow = driver:CreateTexture(nil, "OVERLAY", nil, 0)
            glow:SetTexture(CHEVRON_GLOW_TEXTURE)
            glow:SetBlendMode("ADD")
            driver.pairs[i] = { core, glow }
        end
        driver:SetScript("OnUpdate", ChevronsOnUpdate)
        host.chevrons = driver
    end
    for _, pair in ipairs(driver.pairs) do
        pair[1]:SetVertexColor(color[1], color[2], color[3])
        pair[2]:SetVertexColor(color[1], color[2] * 0.73, color[3])
    end
    driver.w = nil
    driver:Show()
end

-- Every indicator icon (map search, zone search, UI search, breadcrumb) must
-- use these two functions so they all look identical.
function ns.CreateIndicatorTextures(parentFrame, iconSize, glowSize)
    iconSize = iconSize or ns.ICON_SIZE
    glowSize = glowSize or ns.ICON_GLOW_SIZE
    local style = ns.GetIndicatorTexture()
    local color = GetIndicatorColor()
    local ox, oy = style.offsetX or 0, style.offsetY or 0

    local ind = parentFrame:CreateTexture(nil, "ARTWORK")
    ind:SetSize(iconSize, iconSize)
    ind:SetPoint("CENTER", parentFrame, "CENTER", ox, oy)
    ind:SetTexture(style.texture)
    if style.texCoord then
        ind:SetTexCoord(unpack(style.texCoord))
    end
    ind:SetVertexColor(Utils.RGB(color, 1))
    local indicatorRotation = 0
    if style.rotation then
        indicatorRotation = style.rotation
    elseif not style.preRotated then
        indicatorRotation = mpi
    end
    ind:SetRotation(indicatorRotation)
    parentFrame.indicator = ind

    if glowSize and glowSize > 0 then
        local glow = parentFrame:CreateTexture(nil, "BACKGROUND")
        glow:SetSize(glowSize, glowSize)
        glow:SetPoint("CENTER")
        glow:SetTexture(STAR_GLOW_TEXTURE)
        glow:SetVertexColor(Utils.RGB(color, 0.35))
        glow:SetBlendMode("ADD")
        parentFrame.glow = glow
    end

    parentFrame:HookScript("OnShow", function(self)
        ns.UpdateIndicator(self)
    end)
end

function ns.UpdateIndicator(parentFrame)
    if not parentFrame or not parentFrame.indicator then return end
    local style = ns.GetIndicatorTexture()
    local color = GetIndicatorColor()
    local tex = parentFrame.indicator
    local ox, oy = style.offsetX or 0, style.offsetY or 0

    tex:SetTexture(style.texture)
    if style.texCoord then
        tex:SetTexCoord(unpack(style.texCoord))
    else
        tex:SetTexCoord(0, 1, 0, 1)
    end
    local indicatorRotation
    if parentFrame.indicatorDirection then
        indicatorRotation = ns.GetDirectionalRotation(parentFrame.indicatorDirection)
    elseif style.rotation then
        indicatorRotation = style.rotation
    elseif style.preRotated then
        indicatorRotation = 0
    else
        indicatorRotation = mpi
    end
    tex:SetRotation(indicatorRotation)
    tex:SetVertexColor(Utils.RGB(color, 1))
    tex:ClearAllPoints()
    tex:SetPoint("CENTER", parentFrame, "CENTER", ox, oy)

    -- Frames get resized at show time; the texture must match.
    local fw, fh = parentFrame:GetSize()
    if fw and fw > 0 then
        tex:SetSize(fw, fh)
    end

    if parentFrame.glow then
        parentFrame.glow:SetVertexColor(Utils.RGB(color, 0.35))
    end

    -- Chevrons in the arrow's place; the arrow back when they go.
    if style.chevrons then
        tex:Hide()
        if parentFrame.glow then parentFrame.glow:Hide() end
        parentFrame.chevronsUp = true
        ShowChevrons(parentFrame, color)
    elseif parentFrame.chevronsUp then
        parentFrame.chevronsUp = nil
        tex:Show()
        if parentFrame.glow then parentFrame.glow:Show() end
        parentFrame.chevrons:Hide()
    end

    -- Map indicators handle scale in their own sizing code.
    if parentFrame.isUIIndicator then
        parentFrame:SetScale(EasyFind.db.iconScale or 0.8)
    end
end

function ns.GetDirectionalRotation(direction)
    local style = ns.GetIndicatorTexture()
    -- baseDown is the rotation that points the indicator downward.
    local baseDown = style.rotation or (style.preRotated and 0 or mpi)
    -- SetRotation turns counter-clockwise: a quarter turn on from down
    -- points right (left and right were swapped, 2026-10-28).
    if direction == "down" then
        return baseDown
    elseif direction == "up" then
        return baseDown + mpi
    elseif direction == "right" then
        return baseDown + mpi / 2
    elseif direction == "left" then
        return baseDown - mpi / 2
    end
    return baseDown
end
