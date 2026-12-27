-- An extension's row with a list of its own (children, MINOR 17) is listed
-- in the map's search as that list: a fish over its zones, a zone over its fish.
local H = require("Harness")

local function Load()
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.Extensions = { Run = function(fn, ...) return pcall(fn, ...) end }
    H.loadModule("MapSearch/ProviderLists.lua", env, ns)
    return ns.ProviderLists, ns, env
end

-- A fish row whose list is its zones (whole zones) and a zone row whose list is its fish.
local function Fish(name, zones)
    local row = { name = name, zones = zones }
    return { name = name, category = "fishing", providerRow = row,
             childrenOf = function(r)
                 local out = {}
                 for _, z in ipairs(r.zones) do
                     out[#out + 1] = { name = "Zone" .. z, mapID = z, wholeZone = true, note = "50%" }
                 end
                 return out
             end }
end

local function Zone(mapID, fish)
    local row = { name = "Fishing in Zone" .. mapID, mapID = mapID, fish = fish }
    return { name = row.name, category = "fishingZones", providerRow = row, mapID = mapID, wholeZone = true,
             note = "skill 150",
             childrenOf = function(r)
                 local out = {}
                 for _, f in ipairs(r.fish) do out[#out + 1] = { name = f, mapID = r.mapID } end
                 return out
             end }
end

local function Names(list)
    local out = {}
    for i, r in ipairs(list) do out[i] = r.name end
    return table.concat(out, ", ")
end

local function NotOn() return false end

local tests = {}

local function Maps(list)
    local out = {}
    for i, r in ipairs(list) do out[i] = r.mapID end
    return table.concat(out, ", ")
end

-- A kind found in several zones is listed once: its zones keep their names
-- and say whose they are, for the list to head them with the kind.
function tests.aKind_keepsItsZones_underItself()
    local Lists = Load()
    local albacore = Fish("Albacore", { 10, 20 })
    local localList, globalList = {}, { albacore }
    Lists.Expand(localList, globalList, NotOn)
    H.assertEq(Names(globalList), "Zone10, Zone20")
    H.assertTrue(globalList[1].kindOf == albacore and globalList[2].kindOf == albacore, "each under its kind")
    H.assertTrue(globalList[1].isChild, "a place of its own")
    H.assertEq(globalList[1].note, "50%", "a zone's own note stays with it")
    H.assertEq(globalList[1].category, "fishing", "the fish's provider answers its clicks and tooltip")
end

-- One place alone is no list: it reads as the kind, in This Zone too.
function tests.onePlaceAlone_takesTheKindsName()
    local Lists = Load()
    local localList, globalList = {}, { Fish("Albacore", { 10, 20 }) }
    Lists.Expand(localList, globalList, function(p) return p.mapID == 20 end)
    H.assertEq(Names(globalList), "Albacore")
    H.assertEq(Maps(globalList), "10")
    H.assertEq(Names(localList), "Albacore", "the viewed zone's, in This Zone")
    H.assertEq(Maps(localList), "20")
    H.assertTrue(not globalList[1].kindOf and not localList[1].kindOf and not localList[1].wholeZone,
        "a row of its zone, heading nothing")
end

-- A continent viewed: its zones are a list of their own, apart from the rest.
function tests.theViewedMapsZones_andTheRest_areTwoLists()
    local Lists = Load()
    local albacore = Fish("Albacore", { 10, 11, 20, 21 })
    local localList, globalList = {}, { albacore }
    Lists.Expand(localList, globalList, function(p) return p.mapID < 20 end)
    H.assertEq(Names(localList), "Zone10, Zone11")
    H.assertEq(Names(globalList), "Zone20, Zone21")
    H.assertTrue(localList[1].kindOf == albacore and globalList[1].kindOf == albacore)
end

function tests.severalKinds_eachKeepsItsOwnZones()
    local Lists = Load()
    local albacore, snapper = Fish("Albacore", { 10, 20 }), Fish("Snapper", { 20, 30 })
    local localList, globalList = {}, { albacore, snapper, Fish("Eel", { 40 }) }
    Lists.Expand(localList, globalList, NotOn)
    H.assertEq(Names(globalList), "Zone10, Zone20, Zone20, Zone30, Eel", "Zone20 twice, each under its own fish")
    H.assertEq(Maps(globalList), "10, 20, 20, 30, 40")
    H.assertTrue(globalList[2].kindOf == albacore and globalList[3].kindOf == snapper)
    H.assertTrue(globalList[5].kindOf == nil, "a fish of one zone is a row")
end

-- Two kinds of one name (two chests both named Solid Chest) stay two kinds.
function tests.twoKindsOfOneName_areTwoLists()
    local Lists = Load()
    local first, second = Fish("Solid Chest", { 10, 20 }), Fish("Solid Chest", { 20, 30 })
    local localList, globalList = {}, { first, second }
    Lists.Expand(localList, globalList, NotOn)
    H.assertEq(Maps(globalList), "10, 20, 20, 30")
    H.assertTrue(globalList[1].kindOf == first and globalList[4].kindOf == second, "each kind its own zones")
end

function tests.aRenamedPlace_takesItsZoneNameBack()
    local Lists = Load()
    local albacore = Fish("Albacore", { 10, 20 })
    local globalList = { albacore }
    Lists.Expand({}, globalList, function(p) return p.mapID == 20 end)
    H.assertEq(globalList[1].name, "Albacore")
    local again = { albacore }
    Lists.Expand({}, again, NotOn)
    H.assertEq(Names(again), "Zone10, Zone20")
    H.assertTrue(again[1].wholeZone and again[1].kindOf == albacore, "as its provider made it, under its kind")
end

-- A fish under a zone whose own list is up would stand there twice.
function tests.aKindAZonesListNames_isNotListedThereAgain()
    local Lists = Load()
    local localList = {}
    local snapper = Fish("Snapper", { 20, 30 })
    local globalList = { Zone(20, { "Albacore", "Oily" }), Fish("Albacore", { 10, 20 }), snapper }
    Lists.Expand(localList, globalList, NotOn)
    H.assertEq(Names(globalList), "Fishing in Zone20, Albacore, Oily, Albacore, Zone20, Zone30")
    H.assertEq(Maps(globalList), "20, 20, 20, 10, 20, 30", "Albacore in Zone20 once, from the zone's list")
    H.assertTrue(globalList[5].kindOf == snapper, "a fish the zone's list does not name keeps its zones")
end

function tests.twoRowsForOneZone_eachHeadsItsList()
    local Lists = Load()
    local globalList = { Zone(20, { "Albacore" }), Zone(20, { "Oily" }) }
    Lists.Expand({}, globalList, NotOn)
    H.assertEq(Names(globalList), "Fishing in Zone20, Albacore, Fishing in Zone20, Oily")
end

function tests.aZone_headsItsFish_andItsOtherRowsDrop()
    local Lists = Load()
    local sub = { name = "Fishing in Bay", category = "fishingZones", mapID = 10 }
    local elsewhere = { name = "Fishing in Coast", category = "fishingZones", mapID = 99 }
    local otherKind = { name = "Bay Inn", category = "inn", mapID = 10 }
    local localList = { Zone(10, { "Albacore", "Oily" }), sub, otherKind }
    local globalList = { elsewhere }
    Lists.Expand(localList, globalList, NotOn)
    H.assertEq(Names(localList), "Fishing in Zone10, Albacore, Oily, Bay Inn",
        "the zone's own row first, its fish under it; its subzone's row covered, an inn kept")
    H.assertEq(Names(globalList), "Fishing in Coast", "another zone's row stays")
end

function tests.aListKeepsItsPlaces_acrossSearches()
    local Lists = Load()
    local fish = Fish("Albacore", { 10 })
    local first = Lists.Children(fish)[1]
    H.assertTrue(Lists.Children(fish)[1] == first, "the same place, so a pick and its pin hold")
end

function tests.aNumber_andARange_answerALevel()
    local Lists = Load()
    local at75, at150 = { level = 75 }, { level = 150 }
    H.assertTrue(Lists.LevelMatch(at75, "150"), "a lone number: at or under it")
    H.assertFalse(Lists.LevelMatch(at150, "100"))
    H.assertTrue(Lists.LevelMatch(at75, "50-100"))
    H.assertFalse(Lists.LevelMatch(at150, "50-100"))
    H.assertTrue(Lists.LevelMatch(at150, "200-100"), "a range either way round")
    H.assertNil(Lists.LevelMatch(at75, "fishing"), "words decide the rest")
    H.assertNil(Lists.LevelMatch({}, "150"), "a row with no level: its words decide")
end

function tests.aLoneNumber_keepsTheHighestLevelUnderIt_aRange_lowestFirst()
    local Lists = Load()
    local trainer = { name = "Trainer" }
    local rows = { { name = "A", level = 75 }, { name = "B", level = 150 }, trainer, { name = "C", level = 150 } }
    H.assertEq(Names(Lists.KeepLevels(rows, { "fishing", "150" })), "B, C, Trainer")
    local ranged = { { name = "A", level = 75 }, { name = "D", level = 25 }, { name = "E", level = 75 } }
    H.assertEq(Names(Lists.KeepLevels(ranged, { "fishing", "20-80" })), "D, A, E", "lowest first, as matched within a level")
    H.assertEq(Names(Lists.KeepLevels(rows, { "fishing" })), "A, B, Trainer, C", "no number: as matched")
    -- This Zone's part held only a 75 while the world's had 150s (Orgrimmar, 2026-12-09).
    local here = { { name = "Orgrimmar", level = 75 } }
    H.assertEq(#Lists.KeepLevels(here, { "fishing", "150" }, Lists.BestLevel(rows, Lists.BestLevel(here))), 0,
        "the best over both parts")
end

-- A row's tooltip over the map hid the water it was hovered for (2026-12-09).
function tests.aRowsTooltip_opensBesideTheMap_neverOverIt()
    local f = assert(io.open(H.ADDON_ROOT .. "/MapSearch/PlaceList.lua", "rb"))
    local src = f:read("*a")
    f:close()
    H.assertTrue(src:find("local function TooltipBeside", 1, true) ~= nil, "one placement for the list's tooltips")
    H.assertNil(src:find("ANCHOR_LEFT", 1, true), "no tooltip opened toward the map")
    H.assertNil(src:find("ANCHOR_CURSOR", 1, true), "nor at the cursor over it")
end

-- A gear catch's worn piece covered the list beside its tooltip (2026-12-09):
-- the map tab keeps the bar's rule, the compare only while Shift is held.
function tests.aMapRowsCompare_onlyOnTheKey_outward()
    local function Read(path)
        local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
        local src = f:read("*a"):gsub("\r\n", "\n")
        f:close()
        return src
    end
    local src = Read("MapSearch/PlaceList.lua")
    H.assertTrue(src:find('GameTooltip:SetOwner(row, "ANCHOR_PRESERVE")', 1, true) ~= nil, "the slide keeps its points")
    H.assertNil(src:find("ANCHOR_NONE", 1, true), "never ANCHOR_NONE")
    H.assertTrue(src:find('ns.ResultTooltips:KeepCompareOutward(GameTooltip, beside, "right", compareAlways)', 1, true) ~= nil,
        "the bar's compare rule")
    H.assertTrue(src:find("if data.providerRow.itemID then ns.WatchCompareKey() end", 1, true) ~= nil,
        "an item's tooltip watches the key")
    H.assertTrue(src:find("row._efRedrawTooltip = RedrawTooltip", 1, true) ~= nil, "and is drawn again on it")
    local rows = Read("Search/Results/Rows/Tooltips.lua")
    H.assertTrue(rows:find("local row = GameTooltip:GetOwner()\n    if row and row._efRedrawTooltip then WatchHeldKeys(row) end",
        1, true) ~= nil, "the key watch follows the tooltip's owner, a map row too")
end

-- Blue water hid on the map's own blue (2026-12-09): violet, or the
-- provider's areaColor read at each drawing (a color picked in its settings).
function tests.theWatersColor_violetOrTheProviders()
    local function Read(path)
        local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
        local src = f:read("*a"):gsub("\r\n", "\n")
        f:close()
        return src
    end
    local regions = Read("MapSearch/Regions.lua")
    H.assertTrue(regions:find("local FILL_R, FILL_G, FILL_B, FILL_A = 0.67, 0.35, 0.94, 0.6", 1, true) ~= nil, "violet")
    H.assertTrue(regions:find("t:SetColorTexture(color[1], color[2], color[3], FILL_A)", 1, true) ~= nil,
        "each strip colored at its drawing")
    H.assertTrue(regions:find("Draw(regions, FillOf(data))", 1, true) ~= nil, "in the row's provider's color")
    H.assertTrue(regions:find("ns.Extensions.Run(provider.areaColor, data.providerRow)", 1, true) ~= nil,
        "asked guarded, of the row")
    local api = Read("Core/API.lua")
    H.assertTrue(api:find('areaColor = "function"', 1, true) ~= nil, "a provider field")
    H.assertTrue(api:find("function kit.Color(parent, label, get, set, tooltip, default)", 1, true) ~= nil, "the kit's row")
    H.assertTrue(api:find("ns.CreateRingedWell(swatch, 4)", 1, true) ~= nil, "a small swatch keeps its ring")
end

-- A fishing school's spots stood nowhere apart from open water (2026-12-09):
-- a region's dots, gold discs on a dark rim, a set size on screen.
function tests.aRegionsDots_areGoldDiscs()
    local f = assert(io.open(H.ADDON_ROOT .. "/MapSearch/Regions.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    H.assertTrue(src:find("local spots = region.dots or NONE", 1, true) ~= nil, "a region's dots")
    H.assertTrue(src:find("d.core:SetVertexColor(1, 0.77, 0.16, 1)", 1, true) ~= nil, "gold")
    H.assertTrue(src:find("local dot = ns.UIToCanvas and ns.UIToCanvas(DOT_PX) or DOT_PX", 1, true) ~= nil,
        "sized for the screen at the map's zoom")
    H.assertTrue(src:find("local any = s > 0 or n > 0 or m > 0", 1, true) ~= nil, "dots alone still show the layer")
    H.assertTrue(src:find("return layer and layer:IsShown() or false, s, n, previewing or picked, m", 1, true) ~= nil,
        "the probe's count after the row it already reads")
end

-- A row's noteState paints its note (MINOR 18): a fishing zone's skill
-- range green within reach, yellow while fish still get away, red below.
function tests.aNotesState_paintsIt_carriedToChildRows()
    local function Read(path)
        local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
        local src = f:read("*a"):gsub("\r\n", "\n")
        f:close()
        return src
    end
    local list = Read("MapSearch/PlaceList.lua")
    H.assertTrue(list:find("local c = NOTE_COLORS[data.noteState] or NOTE_GRAY", 1, true) ~= nil, "painted by state")
    H.assertTrue(list:find("row.sideNote:SetTextColor(c[1], c[2], c[3])", 1, true) ~= nil, "every draw, a reused row too")
    H.assertTrue(list:find("local c = NOTE_COLORS[navigateData and navigateData.noteState] or HEADER_NOTE", 1, true) ~= nil
        and list:find("hdr.note:SetTextColor(c[1], c[2], c[3])", 1, true) ~= nil,
        "a zone heading its group, its note too (Silverpine above its recipe seller, 2026-12-10)")
    H.assertTrue(Read("MapSearch/ProviderLists.lua"):find("place.noteState = row.noteState", 1, true) ~= nil, "a child row's")
    H.assertTrue(Read("MapSearch/Search/Results.lua"):find("poi.noteState = d.noteState", 1, true) ~= nil, "a row's own")
end

-- An extension opens an item's sources page (MINOR 18), as an item row's click does.
function tests.showItemSources_opensTheItemsPage()
    local f = assert(io.open(H.ADDON_ROOT .. "/Core/API.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local at = assert(src:find("local function OpenItemSources(itemID, name)", 1, true))
    local body = src:sub(at, assert(src:find("\nend\n", at, true)))
    H.assertTrue(body:find("ns.ItemSources:Show({ itemID = itemID, name = name })", 1, true) ~= nil)
    H.assertTrue(body:find("Utils.SafeAfter(0", 1, true) ~= nil, "a frame later, as ShowScope")
end

-- Called before the game sent the item's name (a list row asked cold): the
-- item is asked for and its page opens when the name arrives.
function tests.showItemSources_waitsForANameNotYetSent()
    local env = H.newEnv()
    local names, asked, frames = {}, {}, {}
    env.C_Item = {
        GetItemNameByID = function(id) return names[id] end,
        RequestLoadItemDataByID = function(id) asked[#asked + 1] = id end,
        DoesItemExistByID = function(id) return id ~= 999 end,
    }
    local make = env.CreateFrame
    env.CreateFrame = function(...)
        local f = make(...)
        frames[#frames + 1] = f
        return f
    end
    local ns = H.newNs(env)
    local shown
    ns.ItemSources = { Show = function(_, d) shown = d end }
    ns.Search = { Show = function() end, GetSearchFrame = function() return { IsShown = function() return true end } end }
    local API = env.EasyFind.API
    H.assertEq(API.ShowItemSources(999), false, "no such item")
    H.assertEq(API.ShowItemSources(6361), true, "a name on its way")
    H.assertEq(asked[1], 6361, "the item is asked for")
    local onEvent = frames[#frames]:GetScript("OnEvent")
    onEvent(frames[#frames], "ITEM_DATA_LOAD_RESULT", 1234, true)
    env._clock:advance(0)
    H.assertEq(shown, nil, "another item's arrival opens nothing")
    names[6361] = "Raw Rainbow Fin Albacore"
    onEvent(frames[#frames], "ITEM_DATA_LOAD_RESULT", 6361, true)
    env._clock:advance(0)
    H.assertEq(shown and shown.name, "Raw Rainbow Fin Albacore", "its page opens when the name arrives")
    shown = nil
    names[7000] = nil
    API.ShowItemSources(7000)
    env._clock:advance(6)
    names[7000] = "Late"
    onEvent(frames[#frames], "ITEM_DATA_LOAD_RESULT", 7000, true)
    env._clock:advance(0)
    H.assertEq(shown, nil, "a name arriving after the wait opens nothing")
end

function tests.theWatersFill_isStrips_anIslandAHole()
    local env = H.newEnv()
    local ns = H.newNs(env)
    H.loadModule("MapSearch/Regions.lua", env, ns)
    local Regions = ns.MapRegions
    local square = { 0.2, 0.2, 0.8, 0.2, 0.8, 0.8, 0.2, 0.8 }
    local spans = Regions.Spans({ square }, 10)
    H.assertEq(#spans / 4, 6, "rows 2 to 7 of 10")
    H.assertEq(spans[3], 0.2)
    H.assertEq(spans[4], 0.8)
    local island = { 0.4, 0.4, 0.6, 0.4, 0.6, 0.6, 0.4, 0.6 }
    local holed = Regions.Spans({ square, island }, 10)
    H.assertEq(#holed / 4, 8, "two strips each in rows 4 and 5, around the island")
    local row4 = {}
    for k = 1, #holed, 4 do
        if holed[k] == 0.4 then row4[#row4 + 1] = holed[k + 2] .. "-" .. holed[k + 3] end
    end
    H.assertEq(table.concat(row4, " "), "0.2-0.4 0.6-0.8")
    H.assertEq(#Regions.Spans({}, 10), 0)
end

-- A row whose spots lie in several zones (a chest found all over): one
-- same-named place a zone, the viewed zone's under This Zone, each with its
-- zone's spots (2026-12-09: "only showing a fraction of the actual zones").
local function Chest(spotsByMap)
    local spots = {}
    for _, m in ipairs(spotsByMap) do
        for i = 1, m[2] do spots[#spots + 1] = { coordMapID = m[1], x = i / 10, y = i / 10 } end
    end
    return { name = "Battered Chest", category = "gathering", providerRow = {}, matchNote = "Gathering",
             icon = 1, score = 90, spots = spots }
end

function tests.aRowFoundAllOver_isAPlaceInEachZone()
    local Lists = Load()
    local chest = Chest({ { 1411, 3 }, { 1420, 5 }, { 1438, 2 } })
    local localList, globalList = { chest }, {}
    Lists.SplitSpots(localList, globalList, function(place) return place.mapID == 1411 end)
    H.assertEq(#localList, 1, "the viewed zone's under This Zone")
    H.assertEq(localList[1].mapID, 1411)
    H.assertEq(#localList[1].allInstances, 3, "its own zone's spots")
    H.assertEq(#globalList, 2, "each other zone across the world")
    H.assertEq(Names(globalList), "Battered Chest, Battered Chest", "same-named places")
    H.assertEq(globalList[1].mapID .. "," .. globalList[2].mapID, "1420,1438", "each under its zone")
    H.assertEq(#globalList[1].allInstances, 5)
    H.assertEq(globalList[2].matchNote, "Gathering", "its provider's label")
    H.assertTrue(globalList[1].zonePartOf == chest and globalList[1].placeOf == nil,
        "its own spots decide, never the provider's one place")
end

function tests.aRowInOneZone_staysOneRow()
    local Lists = Load()
    local chest = Chest({ { 1411, 4 } })
    local localList, globalList = {}, { chest }
    Lists.SplitSpots(localList, globalList, NotOn)
    H.assertEq(#globalList, 1)
    H.assertTrue(globalList[1] == chest)
end

function tests.zoneParts_areKeptAcrossSearches()
    local Lists = Load()
    local chest = Chest({ { 1411, 1 }, { 1420, 1 } })
    local a, b = {}, { chest }
    Lists.SplitSpots(a, b, NotOn)
    local first = b[1]
    local c, d = {}, { chest }
    Lists.SplitSpots(c, d, NotOn)
    H.assertTrue(d[1] == first, "the same part, so a pick or a hover keeps its row")
end

local pass, fail, failures = H.runSuite("ProviderLists", tests)
return { pass = pass, fail = fail, failures = failures }
