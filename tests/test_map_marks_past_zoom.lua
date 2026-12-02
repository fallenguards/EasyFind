-- Map marks at every zoom (MapSearch/Indicators.lua): the map zooms by
-- scaling a canvas of fixed size, so a mark sized once in canvas units grew
-- with the zoom, about twice at the game's deepest and five times under a
-- map addon's (a stitched world map, 2026-12-02: "the icons are huge when
-- you're zoomed out"). A mark keeps its size on screen as the game's own
-- pins do: its size at the game's fit, a fifth larger at its deepest, and
-- no larger past either. The range is the game's, from the map's art
-- layers: Open Map writes zoom levels of its own from the whole world to a
-- city (2026-12-02).
local H = require("Harness")

local CANVAS_W, CANVAS_H = 1002, 668
local VIEW_W, VIEW_H = 501, 334        -- the game's fit: scale 0.5
local LO, HI = 0.5, 1.0
-- The map's art: zoom 1 to 2 over the fit, a step between (0.5, 0.75, 1.0).
local LAYERS = { { layerWidth = CANVAS_W, layerHeight = CANVAS_H, minScale = 1, maxScale = 2, additionalZoomSteps = 1 } }
-- A map addon's own levels, from the whole world to a city.
local ADDON_LEVELS = { { scale = 0.02 }, { scale = 0.5 }, { scale = 2 }, { scale = 8 } }

-- The client's scroll container (Blizzard_MapCanvas MapCanvas_ScrollContainerMixin).
local function Container(scale, cx, cy, levels)
    local sc = { zoomLevels = levels or { { scale = LO }, { scale = 0.75 }, { scale = HI } } }
    sc.Child = { GetWidth = function() return CANVAS_W end, GetHeight = function() return CANVAS_H end }
    function sc:GetCanvasScale() return scale end
    function sc:GetWidth() return VIEW_W end
    function sc:GetHeight() return VIEW_H end
    function sc:GetHorizontalScroll() return (cx or 0.5) * CANVAS_W - VIEW_W * 0.5 / scale end
    function sc:GetVerticalScroll() return (cy or 0.5) * CANVAS_H - VIEW_H * 0.5 / scale end
    function sc:CalculateScrollExtentsAtScale(s)
        local x = math.min(VIEW_W * 0.5 / s / CANVAS_W, 0.5)
        local y = math.min(VIEW_H * 0.5 / s / CANVAS_H, 0.5)
        return x, 1 - x, y, 1 - y
    end
    return sc
end

local function Env(sc)
    local env = H.newEnv()
    env._G = env
    local ns = H.newNs(env)
    ns.Caps = { classic = false }
    env.EasyFind = { db = {} }
    env.CreateFrame = function() return setmetatable({}, { __index = function() return function() end end }) end
    env.C_Map = setmetatable({ GetMapArtLayers = function() return LAYERS end }, { __index = env.C_Map })
    env.WorldMapFrame = sc and { ScrollContainer = sc, GetMapID = function() return 1424 end } or nil
    return env, ns
end

local function Load(scale, cx, cy, levels)
    local env, ns = Env(Container(scale, cx, cy, levels))
    H.loadModule("MapSearch/Indicators.lua", env, ns)
    return ns
end

-- On screen: canvas units times the canvas scale.
local function OnScreen(scale, cx, cy, levels)
    return Load(scale, cx, cy, levels).UIToCanvas(10) * scale
end

local function Near(a, b, tolerance) return math.abs(a - b) <= b * tolerance end

local tests = {}

function tests.onTheGamesOwnMap_aMarkKeepsItsSize_asTheGamesPins()
    H.assertEq(Load(LO).MapMarkHold(), 1, "the game's fit: as asked")
    H.assertEq(OnScreen(LO), 10, "the size asked for at the game's fit")
    H.assertTrue(Near(OnScreen(0.75), 11, 0.03), "half way in: a tenth larger, " .. OnScreen(0.75))
    H.assertTrue(Near(OnScreen(HI), 12, 0.03), "the game's deepest: a fifth larger, not twice, " .. OnScreen(HI))
end

function tests.zoomedInPastTheRange_aMarkKeepsItsDeepestSize()
    for _, scale in ipairs({ 1.6, 2.5, 5 }) do
        H.assertTrue(Near(OnScreen(scale), OnScreen(HI), 0.03), "at " .. scale .. ": " .. OnScreen(scale))
    end
end

function tests.zoomedOutPastTheRange_aMarkKeepsItsFitSize()
    for _, scale in ipairs({ 0.35, 0.1, 0.02 }) do
        H.assertTrue(Near(OnScreen(scale), OnScreen(LO), 0.03), "at " .. scale .. ": " .. OnScreen(scale))
    end
end

-- Held in 5% steps: a zoom past the range resizes marks only on a step.
function tests.theHoldMovesInSteps()
    H.assertEq(Load(5.2).MapMarkHold(), Load(5.21).MapMarkHold(), "within a step")
    H.assertTrue(Load(5).MapMarkHold() ~= Load(6).MapMarkHold(), "a step further")
end

-- A map addon's own zoom levels change nothing: the game's range holds.
function tests.aMapAddonsOwnLevels_theGamesRangeStillHolds()
    for _, scale in ipairs({ 0.02, 0.1, 0.35 }) do
        H.assertTrue(Near(OnScreen(scale, nil, nil, ADDON_LEVELS), 10, 0.03),
            "zoomed out to " .. scale .. ": " .. OnScreen(scale, nil, nil, ADDON_LEVELS))
    end
    for _, scale in ipairs({ 2, 5, 8 }) do
        H.assertTrue(Near(OnScreen(scale, nil, nil, ADDON_LEVELS), 12, 0.03),
            "zoomed in to " .. scale .. ": " .. OnScreen(scale, nil, nil, ADDON_LEVELS))
    end
    H.assertTrue(Near(OnScreen(0.75, nil, nil, ADDON_LEVELS), 11, 0.03), "inside the game's range: as its pins")
    H.assertTrue(Load(3, nil, nil, ADDON_LEVELS).MapViewPast(), "zoomed past the game's deepest")
end

function tests.theRange_isTheClientsOwnBuild()
    local env, ns = Env(Container(LO))
    H.loadModule("MapSearch/Indicators.lua", env, ns)
    local lo, hi = ns.MapGameZoomRange(env.WorldMapFrame.ScrollContainer)
    H.assertEq(lo, LO, "the first layer's least zoom times the fit")
    H.assertEq(hi, HI, "the last layer's deepest")
end

function tests.noScrollContainerYet_sizesAsGiven()
    local env, ns = Env(nil)
    H.loadModule("MapSearch/Indicators.lua", env, ns)
    H.assertEq(ns.MapMarkHold(), 1)
    H.assertEq(ns.UIToCanvas(10), 10)
    H.assertFalse(ns.MapViewPast())
end

-- The view past the map: only where the game's own map never goes.
function tests.theViewPastTheMap_onlyBeyondTheGamesLimits()
    H.assertFalse(Load(LO).MapViewPast(), "the game's fit")
    H.assertFalse(Load(HI, 0.3, 0.4).MapViewPast(), "zoomed in, inside the map")
    H.assertFalse(Load(HI, 1 - VIEW_W * 0.5 / HI / CANVAS_W, 0.5).MapViewPast(), "at the game's own edge")
    H.assertTrue(Load(0.2).MapViewPast(), "zoomed out further than the game goes")
    H.assertTrue(Load(3).MapViewPast(), "zoomed in further than it goes")
    H.assertTrue(Load(HI, 0.97, 0.5).MapViewPast(), "panned past the map's edge")
    H.assertTrue(Load(0.75, 0.5, 0.02).MapViewPast(), "or past its top")
end

-- A view wider than the map at the game's fit (a window of another shape)
-- shows past it on one side and the other alike: still the game's own.
function tests.theGamesFitInAWiderWindow_isNotPast()
    local sc = Container(LO)
    function sc:GetWidth() return VIEW_W * 1.3 end
    function sc:GetHorizontalScroll() return 0.5 * CANVAS_W - VIEW_W * 1.3 * 0.5 / LO end
    local env, wide = Env(sc)
    H.loadModule("MapSearch/Indicators.lua", env, wide)
    H.assertFalse(wide.MapViewPast(), "centered by the game: its letterbox")
end

local function Read(rel)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

-- Every mark sized through UIToCanvas is sized again on a step: EasyFind's
-- search marks from the map's scale change, the entrance icons from their watch.
function tests.marksAreSizedAgainOnAStep()
    local nav = Read("MapSearch/Navigation.lua")
    H.assertTrue(nav:find('hooksecurefunc(WorldMapFrame, "OnCanvasScaleChanged", function()', 1, true) ~= nil,
        "heard on each scale change")
    H.assertTrue(nav:find("if now == hold then return end%s+hold = now%s+self:UpdateIconScales%(%)") ~= nil,
        "resized only when the hold steps")
    local pins = Read("MapSearch/InstancePins.lua")
    H.assertTrue(pins:find("hold == shownHold then return end", 1, true) ~= nil, "the entrance icons redrawn on a step")
    H.assertTrue(pins:find("if since < CHECK_EVERY and hold == shownHold then return end", 1, true) ~= nil,
        "the next frame, not a tick later at the old size")
end

local pass, fail, failures = H.runSuite("MapMarksPastZoom", tests)
return { pass = pass, fail = fail, failures = failures }
