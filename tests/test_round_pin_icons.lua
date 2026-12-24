-- Map pins cut square art round (MapSearch/Frames.lua SetPinIcon): a class
-- trainer's square class icon sat inside the round ring drawn round the pin.
-- Round art (the minimap's tracking icons, atlases like the flight path's)
-- and a creature's face are left as drawn.
local H = require("Harness")

local function Load()
    local env = H.newEnv()
    env._G = env
    local ns = H.newNs(env)
    ns.Utils.SetIconTexture = function(tex) tex.coords = { 0, 1, 0, 1 } end
    ns.SetIconWell = function() end
    ns.Extensions = { Providers = { byCategory = {} } }
    ns.MapSearchData = {}
    ns.ART = setmetatable({}, { __index = function() return { tex = "art", coords = { 0, 1, 0, 1 } } end })
    H.loadModule("MapSearch/Categories.lua", env, ns)
    H.loadModule("MapSearch/Frames.lua", env, ns)
    return ns.MapSearchFrames, ns.MapSearchData
end

local function Pin()
    local masks = {}
    local icon = { masks = masks }
    function icon:AddMaskTexture(m) masks[#masks + 1] = m end
    function icon:RemoveMaskTexture(m)
        for i = #masks, 1, -1 do if masks[i] == m then table.remove(masks, i) end end
    end
    -- The ring over the icon: made once, on the icon's own frame.
    local owner = { made = {} }
    function owner:CreateTexture()
        local t = { shown = false }
        function t:SetTexture(file) self.file = file end
        function t:SetAllPoints(to) self.over = to end
        function t:Show() self.shown = true end
        function t:Hide() self.shown = false end
        self.made[#self.made + 1] = t
        return t
    end
    function icon:GetParent() return owner end
    function icon:GetDrawLayer() return "ARTWORK", 0 end
    function icon:SetTexCoord(...) self.coords = { ... } end
    setmetatable(icon, { __index = function(_, k)
        if type(k) == "string" and k:match("^%u") then return function() end end
    end })
    local pin = { icon = icon, rings = owner.made }
    function pin:CreateMaskTexture()
        return setmetatable({}, { __index = function() return function() end end })
    end
    return pin, masks
end

local tests = {}

function tests.squareArtIsCutRound()
    local Frames = Load()
    local pin, masks = Pin()
    Frames.SetPinIcon(pin, "atlas:classicon-druid")
    H.assertEq(#masks, 1, "a class icon")
    Frames.SetPinIcon(pin, "Interface\\Icons\\Trade_Alchemy")
    H.assertEq(#masks, 1, "a profession's icon, masked once")
end

-- Item art named by its file number was left square beside the round
-- pins: the same art by path was cut round.
function tests.iconArtByFileNumberIsCutRoundToo()
    local Frames = Load()
    local pin, masks = Pin()
    Frames.SetPinIcon(pin, 134148)
    H.assertEq(#masks, 1, "the plain NPC icon")
    Frames.SetPinIcon(pin, 236396)
    H.assertEq(#masks, 1, "an achievement's art")
    Frames.SetPinIcon(pin, 3852099)
    H.assertEq(#masks, 0, "the barber's tracking symbol: round as drawn")
end

-- An icon file carries a frame of its own: it showed as grey slivers at
-- the four sides of the circle. And a round pin had no ring round it.
function tests.aRoundCutIconLosesItsFrameAndWearsTheRing()
    local Frames = Load()
    local pin = Pin()
    Frames.SetPinIcon(pin, 134148)
    H.assertDeepEq(pin.icon.coords, { 0.08, 0.92, 0.08, 0.92 }, "the file's own frame cut away")
    H.assertEq(#pin.rings, 1)
    H.assertTrue(pin.rings[1].shown, "ringed")
    H.assertTrue(pin.rings[1].over == pin.icon, "over the icon's own box: it scales with the pin")
    H.assertTrue(pin.rings[1].file:find("map-pin-border", 1, true) ~= nil)
    Frames.SetPinIcon(pin, "atlas:classicon-druid")
    H.assertDeepEq(pin.icon.coords, { 0, 1, 0, 1 }, "an atlas is cut to its art already")
    H.assertTrue(pin.rings[1].shown)
    Frames.SetPinIcon(pin, 136453)
    H.assertFalse(pin.rings[1].shown, "a tracking symbol has its ring in its art")
    Frames.SetPinIcon(pin, "Interface\\Icons\\INV_Misc_QuestionMark", true)
    H.assertTrue(pin.rings[1].shown, "a face is ringed too")
    H.assertEq(#pin.rings, 1, "one ring a pin")
    local light = Pin()
    light.bareIcon = true
    Frames.SetPinIcon(light, 134148)
    H.assertEq(#light.rings, 0, "a hover's light: the icon again, no ring")
end

-- A file number among the category icons is named a symbol or is icon art.
function tests.everyNumberedCategoryIconIsSorted()
    local _, Data = Load()
    local art = { [237382] = true, [236396] = true, [134148] = true }
    for category, icon in pairs(Data.CATEGORY_ICONS) do
        if type(icon) == "number" then
            H.assertTrue(Data.GLYPH_FILES[icon] == true or art[icon] == true,
                category .. "'s " .. icon .. ": a tracking symbol (GLYPH_FILES) or icon art (listed here)")
        end
    end
end

function tests.roundArtAndFacesStayAsDrawn()
    local Frames = Load()
    local pin, masks = Pin()
    Frames.SetPinIcon(pin, "atlas:classicon-mage")
    Frames.SetPinIcon(pin, 136453)
    H.assertEq(#masks, 0, "a tracking icon: the mask comes off")
    Frames.SetPinIcon(pin, "atlas:TaxiNode_Neutral")
    H.assertEq(#masks, 0)
    Frames.SetPinIcon(pin, "Interface\\Icons\\INV_Misc_QuestionMark", true)
    H.assertEq(#masks, 0, "a creature's face")
end

local pass, fail, failures = H.runSuite("RoundPinIcons", tests)
return { pass = pass, fail = fail, failures = failures }
