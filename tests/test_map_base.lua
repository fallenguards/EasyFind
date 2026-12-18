-- The main bar, Fishing and the saved key when Map Search is absent.
local H = require("Harness")
local tests = {}

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local text = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return text
end

local function Base()
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.MapSearchData = { CATEGORIES = {}, CATEGORY_ICONS = {} }
    H.loadModule("MapSearch/Main.lua", env, ns)
    H.loadModule("MapSearch/MapTab.lua", env, ns)
    H.loadModule("MapSearch/UINavigation.lua", env, ns)
    return env, ns, ns.MapSearch
end

function tests.placesStillOpenFromTheBar()
    local env, ns, map = Base()
    local listed = Read("EasyFind.toc"):find("MapSearch/MapTab.lua", 1, true)
    H.assertNotNil(listed, "the tab's frame is the base's")
    H.assertNil(ns.MapTab.Focus, "the search list and its key come with their extension")
    local viewed, pins, tracked = nil, 0, 0
    map.OpenMap = function(id) viewed = id end
    map.TurnMap = map.OpenMap
    map.WaypointOnly = function() return false end
    map.SetActivePinState = function(_, data) H.assertEq(data.mapID, 99) end
    map.RefreshAllClearButtons = function() end
    map.ShowWaypointAt = function() pins = pins + 1 end
    map.TrackActivePin = function() tracked = tracked + 1 end
    map:HandleUISearchClick({ query = "zone", isZone = true, zoneMapID = 77 })
    H.assertEq(viewed, 77)
    map:HandleUISearchClick({ query = "raid", isDungeonEntrance = true, entranceMapID = 88, entranceX = .2, entranceY = .3 })
    H.assertEq(viewed, 88)
    H.assertEq(pins, 1)
    env.EasyFind.db.localMapDirectOpen = true
    map:HandleUISearchClick({ query = "flight master", category = "npc", mapID = 99, x = .2, y = .5 })
    H.assertEq(viewed, 99)
    H.assertEq(pins, 2)
    H.assertEq(tracked, 1)
end

function tests.fishingCanStillHighlightWater()
    local env, ns, map = Base()
    local viewed, selected
    env.WorldMapFrame = { IsShown = function() return true end, GetMapID = function() return 88 end }
    map.OpenMap = function() end
    map.TurnMap = function(id) viewed = id end
    map.ResolvePlace = function() end
    ns.MapRegions = { Pick = function(data) selected = data end }
    local p = { category = "fishing", areas = function(row) return row.water end }
    ns.Extensions.Providers.byKey.fishing = p
    local catch = { name = "Snapper", mapID = 99, water = {} }
    H.assertTrue(env.EasyFind.API.ShowPlaces("fishing", catch))
    H.assertEq(viewed, 99)
    H.assertEq(selected.areasOf(selected.providerRow), catch.water)
end

function tests.aSavedKeyStaysDormantUntilTheTabLoads()
    local env, ns = Base()
    local src = Read("Core/Main.lua")
    local start = assert(src:find("local EASYFIND_BINDINGS =", 1, true))
    local stop = assert(src:find("-- The search bar, results and map re-read", start, true))
    local store = { EASYFIND_MAP_FOCUS = "ALT-G", EASYFIND_TOGGLE_FOCUS = "CTRL-SPACE" }
    local bound
    env.EasyFindDB, env.ns = { accountKeybinds = store }, ns
    env.ClearOverrideBindings = function() bound = {} end
    env.SetOverrideBindingClick = function(_, _, key, button) bound[key] = button end
    assert(load(src:sub(start, stop - 1), "=account keys", "t", env))()
    env.EasyFind:ApplyAccountKeybinds()
    H.assertNil(bound["ALT-G"])
    H.assertEq(bound["CTRL-SPACE"], "EasyFindKeybindToggleButton")
    H.assertEq(store.EASYFIND_MAP_FOCUS, "ALT-G")
    ns.MapTab.Focus = function() end
    env.EasyFind:ApplyAccountKeybinds()
    H.assertEq(bound["ALT-G"], "EasyFindKeybindMapButton")
    env.EasyFind.db.enableMapSearch = false
    env.EasyFind:ApplyAccountKeybinds()
    H.assertNil(bound["ALT-G"])
    H.assertNil(src:match('local SUGGESTED_KEYBINDS = {(.-)\n}'):find("EASYFIND_MAP_FOCUS", 1, true))
end

local pass, fail, failures = H.runSuite("BaseMap", tests)
return { pass = pass, fail = fail, failures = failures }
