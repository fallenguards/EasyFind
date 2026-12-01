-- On WoW Forever our map tabs stand in a column of their own on the map's
-- right edge, where other addons put a button, a tab or a whole column of
-- them too (players' reports, 2026-12-01: a fishing addon's column of fish
-- that grows with the zone, another route addon's tab). Whatever addon it
-- is, our column takes the first stretch of the edge clear of every
-- button-sized frame past it, and follows them as they come and go. The
-- player can also Ctrl+drag the tabs as one round the map's right, top and
-- bottom edges, never off them; Ctrl+right-click puts them back.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Slice(src, from, to)
    local s = assert(src:find(from, 1, true), from .. " not found")
    local e = assert(src:find(to, s + #from, true), to .. " not found")
    return src:sub(s, e - 1)
end

local tunpack = rawget(table, "unpack") or unpack

-- A frame at (left, bottom, width, height) on the screen, scale 1.
local function Frame(l, b, w, h, opts)
    opts = opts or {}
    local f = { hooks = {}, kids = opts.kids or {} }
    function f:GetRect()
        if opts.restricted then error("Action[FrameMeasurement] failed because[Can't measure restricted regions]") end
        return l, b, w, h
    end
    function f:GetEffectiveScale() return 1 end
    function f:IsVisible() return opts.hidden ~= true end
    function f:IsForbidden() return opts.forbidden == true end
    function f:GetName() return opts.name end
    function f:HookScript(event, fn) self.hooks[event] = fn end
    function f:GetChildren() return tunpack(self.kids) end
    function f:GetRight() return l + w end
    function f:GetTop() return b + h end
    function f:GetHeight() return h end
    return f
end

-- The map 0..1000 wide, from 100 up to 800; our tab at scale 1.
local function Load(kids, mapKids)
    local placed = 0
    local env = setmetatable({
        UIParent = Frame(0, 0, 2000, 1000, { kids = kids }),
        TAB_STACK_GAP = -3, pageOrder = {}, extraTabs = {},
        PlaceTab = function() placed = placed + 1 end,
        Utils = { SafeAfter = function(_, fn) fn() end },
    }, { __index = _G })
    local chunk = Slice(Read("MapSearch/MapTab.lua"), "local EDGE_MAX_W", "-- Ctrl+drag on any of our tabs")
    local Spans, Start = assert(load(chunk .. "\nreturn EdgeSpans, ClearStart", "=MapTab.lua edge", "t", env))()
    local map = Frame(0, 100, 1000, 700, { kids = mapKids })
    local function Place(y, h)
        local spans, depth = Spans(map, Frame(0, 0, 1, 1))
        return Start(spans, y, h, depth)
    end
    return Place, function() return placed end
end

local tests = {}

function tests.aButtonPastTheEdge_putsOurColumnUnderIt()
    local Place = Load({ Frame(1000, 740, 36, 36) })      -- 24 to 60 below the map's top
    H.assertEq(Place(-28, 100), -63, "under it, a gap as between our tabs")
end

-- The fishing addon's case: a column far longer than one button, every
-- piece of it under the one before; the column grows with the zone.
function tests.aWholeColumnDownTheEdge_putsOursUnderAllOfIt()
    local rows = {}
    for i = 0, 11 do rows[#rows + 1] = Frame(1002, 730 - i * 38, 34, 34) end
    local Place = Load({}, rows)
    H.assertEq(Place(-28, 100), -(800 - (730 - 11 * 38)) - 3, "under its last row")
end

-- The fishing addon draws its whole column as one frame, 37 wide and 26
-- a fish tall, past 200 in a zone of many fish; it was taken for a window
-- beside the map and our tabs covered it (2026-12-02).
function tests.oneTallNarrowColumn_putsOursUnderIt()
    local Place = Load({ Frame(1000, 800 - 30 - 347, 37, 347) })
    H.assertEq(Place(-28, 100), -(30 + 347) - 3)
end

function tests.aGapTallEnough_isTaken()
    local Place = Load({ Frame(1000, 740, 36, 36), Frame(1000, 500, 36, 36) })
    H.assertEq(Place(-28, 100), -63, "between them: 63 to 163 down is free")
    H.assertEq(Place(-28, 250), -303, "too short for a taller column: under the second")
end

function tests.noRoomDownTheSide_leavesItToThePlayer()
    local rows = {}
    for i = 0, 17 do rows[#rows + 1] = Frame(1002, 760 - i * 38, 34, 34) end
    local Place = Load({}, rows)
    H.assertNil(Place(-28, 100), "where it was, and Ctrl+drag moves it")
end

function tests.whatIsNotAButtonPastTheEdge_takesNoRoom()
    local Place = Load({
        Frame(1000, 740, 36, 36, { hidden = true }),
        Frame(980, 760, 30, 30),                            -- the map's own corner button, inside the edge
        Frame(1000, 100, 300, 700),                          -- a window beside the map
        Frame(1000, 740, 36, 36, { name = "EasyFindMapQuestsTab" }),
        Frame(1000, 740, 36, 36, { forbidden = true }),
        Frame(1000, 740, 36, 36, { restricted = true }),   -- the game's ping pin (2026-12-02)
    })
    H.assertEq(Place(-28, 100), -28)
end

function tests.itsComingAndGoing_placesOursAgain()
    local fish = Frame(1000, 740, 36, 36)
    local later = Frame(1000, 700, 36, 36, { hidden = true })   -- a row this zone hides
    local Place, Placed = Load({ fish, later })
    Place(-28, 100)
    H.assertTrue(fish.hooks.OnShow ~= nil and fish.hooks.OnHide ~= nil)
    H.assertTrue(later.hooks.OnShow ~= nil, "a hidden one is watched for when it shows")
    fish.hooks.OnHide()
    H.assertEq(Placed(), 1)
    fish.hooks.OnSizeChanged()
    H.assertEq(Placed(), 2, "its growing with the zone too")
end

function tests.thePlacement_keptSpotFirst_elseTheFirstClearStretch()
    local src = Read("MapSearch/MapTab.lua")
    local place = Slice(src, "function PlaceTab()", "\nfunction MapTab:Initialize()")
    H.assertTrue(place:find("local along, pos = drop - 28, TabsPos()", 1, true) ~= nil)
    H.assertTrue(place:find("edge, along = pos.edge, OnSide(pos.along, pos.edge)", 1, true) ~= nil,
        "a kept spot is put back beside the map, on its edge")
    H.assertTrue(place:find("along = spans and ClearStart(spans, along, ColumnHeight(), depth) or along", 1, true) ~= nil)
    H.assertNil(src:find("angler", 1, true), "no addon named")
end

-- A tab as the drag code sees one: where its last anchor puts it on the map
-- below (0..1000 wide, 100 up to 800), its size, its art and icon.
local function Tab(st, key, sideW, sideH)
    local t = { w = sideW, h = sideH, _efSideW = sideW, _efSideH = sideH, _efArt = {} }
    local art = { key = key }
    -- As the game: the coordinates set before stay unless reset (2026-12-02,
    -- the art a sliver after a round trip).
    function art:SetAtlas(atlas, _, _, reset)
        self.atlas = atlas
        if reset then self.coords = nil end
    end
    function art:SetTexture(file) self.file, self.atlas = file, nil end
    function art:SetSize(w, h) self.w, self.h = w, h end
    function art:SetTexCoord(...) self.coords = { ... } end
    t._efArt[art] = "tab-art"
    t.art = art
    t._efIcon = { ClearAllPoints = function() end, SetPoint = function() end }
    function t:SetSize(w, h) self.w, self.h = w, h end
    function t:GetEffectiveScale() return 1 end
    function t:IsShown() return true end
    function t:SetShown() end
    function t:ClearAllPoints() end
    function t:SetPoint(point, rel, relPoint, x, y) self.anchor = { point, rel, relPoint, x, y } end
    -- Only the Quests tab's own anchor (on the map) is read back.
    function t:GetLeft()
        local a = self.anchor
        if a[3] == "TOPRIGHT" then return 1000 + a[4] end
        return a[4]
    end
    function t:GetTop()
        local a = self.anchor
        if a[3] == "TOPRIGHT" then return 800 + a[5] end
        if a[3] == "TOPLEFT" then return 800 + a[5] + self.h end
        return 100 + a[5]
    end
    st[key] = t
    return t
end

-- The drag code over that map; the Quests tab 32 by 100 on the side and
-- the search tab 32 by 40, so the group is 143 along the edge.
local function LoadDrag()
    local st = { held = true, cx = 500, cy = 500 }
    local back = Tab(st, "back", 32, 100)
    local search = Tab(st, "search", 32, 40)
    local host = Frame(0, 100, 1000, 700)
    function host:GetLeft() return 0 end
    function host:GetBottom() return 100 end
    function host:GetWidth() return 1000 end
    local env = setmetatable({
        UIParent = Frame(0, 0, 2000, 1000), backTab = back, tabFrame = search,
        TAB_STACK_GAP = -3, pageOrder = {}, extraTabs = {}, PlaceTab = function() end,
        EasyFind = { db = {} },
        Utils = { SafeOnUpdate = function(_, fn) st.step = fn end },
        CreateFrame = function() return {} end,
        IsControlKeyDown = function() return true end,
        IsMouseButtonDown = function() return st.held end,
        GetCursorPosition = function() return st.cx, st.cy end,
        C_Texture = { GetAtlasInfo = function() return { leftTexCoord = 0.1, rightTexCoord = 0.2, topTexCoord = 0.3,
            bottomTexCoord = 0.4, width = 51, height = 60, file = 123 } end },
    }, { __index = _G })
    local chunk = Slice(Read("MapSearch/MapTab.lua"), "local EDGE_MAX_W", "local function CreateTabFrame(")
    local Down, Released, ours, Pos, Place = assert(load(chunk
        .. "\nreturn TabMouseDown, TabReleased, ourColumn, TabsPos, PlaceFirst", "=MapTab.lua drag", "t", env))()
    ours.host, ours.inset = host, -12
    Place("right", -28)
    return st, env.EasyFind.db, Down, Released, Pos, host
end

local function Anchor(tab)
    local a = tab.anchor
    return ("%s %s %g %g"):format(a[1], a[3], a[4], a[5])
end

-- Ctrl+drag moves the group as one (every tab hangs on the Quests tab) down
-- the map's side, never off it; the release that ends a drag opens nothing.
function tests.ctrlDrag_slidesTheTabsDownTheMapsSide()
    local st, db, Down, Released = LoadDrag()
    st.cx, st.cy = 1010, 750                   -- on the Quests tab, 22 below its top
    Down(nil, "LeftButton")
    st.cx, st.cy = 1010, 2000                  -- far above the map, by the side still
    st.step()
    H.assertEq(Anchor(st.back), "TOPLEFT TOPRIGHT -12 0", "on the map's edge, no higher than its top")
    st.cx, st.cy = 1010, -5000                 -- far below it
    st.step()
    H.assertEq(Anchor(st.back), "TOPLEFT TOPRIGHT -12 -557", "the whole group above the map's bottom")
    H.assertEq(Anchor(st.search), "TOPLEFT BOTTOMLEFT 0 -3", "the search tab under it")
    st.held = false
    st.step()
    H.assertEq(db.mapTabsPos.edge, "right")
    H.assertEq(db.mapTabsPos.along, -557)
    H.assertTrue(Released("LeftButton"), "the release opens no page")
end

-- Round the corner: the nearest edge to the cursor takes the group, laid
-- along it with the art turned (2026-12-02: "doesnt let me drag around edge
-- to go to top/bottom instead of right side").
function tests.ctrlDrag_takesTheTabsToTheTopAndBottom()
    local st, db, Down = LoadDrag()
    st.cx, st.cy = 1010, 750
    Down(nil, "LeftButton")
    st.cx, st.cy = 500, 810                    -- just over the map's top
    st.step()
    H.assertEq(Anchor(st.back), "BOTTOMLEFT TOPLEFT 450 -12", "the cursor holds it by its middle, flat side down")
    H.assertEq(st.back.w .. "x" .. st.back.h, "100x32", "turned: as long along the top as it was down the side")
    H.assertEq(Anchor(st.search), "BOTTOMLEFT BOTTOMRIGHT 3 0", "the search tab beside it")
    st.cx, st.cy = 990, 820                    -- the right edge nearer, not by enough
    st.step()
    H.assertEq(Anchor(st.back), "BOTTOMLEFT TOPLEFT 857 -12", "still on top, the whole group over the map")
    st.cx, st.cy = 300, 90                     -- just under the map's bottom
    st.step()
    H.assertEq(Anchor(st.back), "TOPLEFT BOTTOMLEFT 250 12", "flat side up")
    H.assertEq(Anchor(st.search), "TOPLEFT TOPRIGHT 3 0")
    st.held = false
    st.step()
    H.assertEq(db.mapTabsPos.edge, "bottom")
    H.assertEq(db.mapTabsPos.along, 250)
end

-- The side art turned a quarter: drawn from the atlas's file, each corner
-- the one a turn brings there; back on the side, the atlas again.
function tests.theArt_turnsWithTheEdge()
    local st, _, Down = LoadDrag()
    local art = st.back.art
    H.assertEq(art.atlas, "tab-art")
    st.cx, st.cy = 1010, 750
    Down(nil, "LeftButton")
    st.cx, st.cy = 500, 810
    st.step()
    H.assertEq(art.file, 123)
    H.assertEq(art.w .. "x" .. art.h, "60x51")
    H.assertEq(table.concat(art.coords, " "), "0.2 0.3 0.1 0.3 0.2 0.4 0.1 0.4", "turned left: its right side up")
    st.cx, st.cy = 500, 90
    st.step()
    H.assertEq(table.concat(art.coords, " "), "0.1 0.4 0.2 0.4 0.1 0.3 0.2 0.3", "turned right: its right side down")
    st.cx, st.cy = 1010, 500
    st.step()
    H.assertEq(art.atlas, "tab-art", "on the side as drawn")
    H.assertNil(art.coords, "the turned corners gone with it")
end

function tests.aSpotKeptBeforeTheTopAndBottom_isTheSides()
    local _, db, _, _, Pos = LoadDrag()
    db.mapTabsPos = { y = -300 }
    local pos = Pos()
    H.assertEq(pos.edge, "right")
    H.assertEq(pos.along, -300)
    db.mapTabsPos = { edge = "left", along = 5 }
    H.assertNil(Pos(), "no such edge")
end

function tests.ctrlRightClick_putsThemBack()
    local _, db, Down = LoadDrag()
    db.mapTabsPos = { edge = "top", along = 300 }
    Down(nil, "RightButton")
    H.assertNil(db.mapTabsPos)
end

-- Each tab takes the drag and says how.
function tests.everyTab_takesTheDragAndSaysHow()
    local src = Read("MapSearch/MapTab.lua")
    local _, presses = src:gsub('tab:SetScript%("OnMouseDown", TabMouseDown%)', "")
    local _, hints = src:gsub("\n        DragHint%(%)\n", "")
    H.assertEq(presses, 3, "the Quests, search and page tabs")
    H.assertEq(hints, 3)
    H.assertTrue(Read("Apps/Options/OptionsPanel.lua"):find("EasyFind.db.mapTabsPos = nil", 1, true) ~= nil,
        "the map's reset puts them back too")
end

local pass, fail, failures = H.runSuite("MapTabEdgeButtons", tests)
return { pass = pass, fail = fail, failures = failures }
