-- The extensions button's waffle draws on whole screen pixels: nine 3.84-unit
-- dots on a 5.33-unit grid fell across pixel edges and drew blurred at
-- retail's UI scale (2026-12-08, "why extension button blurry").
local H = require("Harness")

local function Source()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/AppsMenu.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Cut(src, from, to)
    local s = assert(src:find(from, 1, true), from)
    local _, e = src:find(to, s, true)
    return src:sub(s, assert(e, to))
end

local function Layout(physH, scale, size)
    local env = setmetatable({ GetPhysicalScreenSize = function() return physH * 16 / 9, physH end },
        { __index = _G })
    local fn = assert(load(Cut(Source(), "local function LayoutGridGlyph(glyph)", "\nend\n") .. "\nreturn LayoutGridGlyph",
        "=AppsMenu.lua LayoutGridGlyph", "t", env))()
    local function Region()
        local r = { points = {} }
        function r:SetSize(w, h) self.w, self.h = w, h end
        function r:ClearAllPoints() self.points = {} end
        function r:SetPoint(_, _, _, x, y) self.x, self.y = x, y end
        return r
    end
    local glyph = Region()
    glyph.size, glyph.dots = size, {}
    function glyph:GetEffectiveScale() return scale end
    for i = 1, 9 do glyph.dots[i] = Region() end
    fn(glyph)
    return glyph, physH * scale / 768
end

local function Whole(v) return math.abs(v - math.floor(v + 0.5)) < 1e-6 end

local tests = {}

function tests.dotsAndGaps_wholePixels_atFractionalScales()
    for _, case in ipairs({ { 1440, 0.71 }, { 1080, 0.64 }, { 1440, 1.0 }, { 2160, 0.53 }, { 1200, 0.9 } }) do
        local glyph, perUnit = Layout(case[1], case[2], 16)
        local label = case[1] .. "p at " .. case[2]
        H.assertTrue(Whole(glyph.w * perUnit), label .. ": the glyph " .. glyph.w * perUnit)
        local first = glyph.dots[1]
        for i, dot in ipairs(glyph.dots) do
            H.assertTrue(Whole(dot.w * perUnit), label .. ": dot " .. i .. " " .. dot.w * perUnit)
            H.assertTrue(Whole(dot.x * perUnit) and Whole(dot.y * perUnit), label .. ": dot " .. i .. " off the grid")
            H.assertEq(dot.w, first.w, label .. ": every dot alike")
        end
        H.assertTrue(first.w * perUnit >= 2, label .. ": dots stay visible")
    end
end

-- About the size asked: the waffle neither grows nor shrinks past a pixel a cell.
function tests.sizeKept_withinAPixelACell()
    local glyph, perUnit = Layout(1440, 0.71, 16)
    H.assertTrue(math.abs(glyph.w - 16) * perUnit <= 3, tostring(glyph.w))
end

local pass, fail, failures = H.runSuite("GridGlyphPixels", tests)
return { pass = pass, fail = fail, failures = failures }
