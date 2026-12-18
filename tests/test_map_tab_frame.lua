-- The world map's tab frame (MapSearch/MapTab.lua): asleep until an
-- extension registers a page or the search list, and enabled by either.
local H = require("Harness")
local tests = {}

local function Frame(over)
    over = over or {}
    local env = H.newEnv()
    local ns = H.newNs(env)
    local w = { frames = {}, after = {}, env = env, ns = ns }
    env.CreateFrame = function(kind, name)
        local f = { kind = kind, name = name, events = {} }
        function f:RegisterEvent(event) self.events[event] = true end
        function f:SetScript(_, fn) self.onEvent = fn end
        w.frames[#w.frames + 1] = f
        return f
    end
    env.IsLoggedIn = function() return over.inWorld or false end
    env.C_AddOns = { IsAddOnLoaded = function(name)
        return name == "Blizzard_WorldMap" and (over.mapLoaded or false)
    end }
    ns.Utils.SafeAfter = function(delay, fn) w.after[#w.after + 1] = { delay = delay, fn = fn } end
    H.loadModule("MapSearch/MapTab.lua", env, ns)
    w.tab = ns.MapTab
    return w
end

function tests.asleepUntilAPageIsRegistered()
    local w = Frame()
    H.assertEq(#w.frames, 0, "no frame at load")
    H.assertFalse(w.tab:IsEnabled(), "nothing in it: no tab")
    w.tab:RegisterPage({ id = "gps", title = "GPS" })
    H.assertEq(#w.frames, 1, "its event frame, and nothing else before the map is in")
    H.assertTrue(w.frames[1].events.PLAYER_LOGIN and w.frames[1].events.ADDON_LOADED)
    H.assertTrue(w.tab:IsEnabled(), "a page is enough for a tab")
    w.tab:RegisterPage({ id = "other", title = "Other" })
    H.assertEq(#w.frames, 1, "woken once")
end

function tests.theSearchListWakesItToo()
    local w = Frame()
    w.tab:SetSearch({})
    H.assertEq(#w.frames, 1)
    H.assertTrue(w.tab:IsEnabled())
    w.env.EasyFind.db.enableMapSearch = false
    H.assertFalse(w.tab:IsEnabled(), "its switch off and no page: no tab")
    w.tab:RegisterPage({ id = "gps" })
    H.assertTrue(w.tab:IsEnabled(), "the switch is the list's: a page keeps its tab")
end

function tests.setUpWaitsForTheWorldMap()
    local w = Frame()
    w.tab:RegisterPage({ id = "gps" })
    H.assertEq(#w.after, 0, "not in the world yet")
    local events = w.frames[1]
    events.onEvent(events, "ADDON_LOADED", "SomeAddon")
    H.assertEq(#w.after, 0, "another addon's load")
    events.onEvent(events, "PLAYER_LOGIN")
    H.assertEq(#w.after, 0, "the map's code is not in")
    local late = Frame({ inWorld = true, mapLoaded = true })
    late.tab:RegisterPage({ id = "gps" })
    H.assertEq(#late.after, 1, "a page added in the world, the map in: set up next frame")
end

local pass, fail, failures = H.runSuite("Map tab frame", tests)
return { pass = pass, fail = fail, failures = failures }
