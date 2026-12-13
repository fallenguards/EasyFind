-- The map tab's search runs sliced (a query over many places held a retail
-- frame 150-550 ms, 2026-12-13): the bar's search or another caller's stops
-- a run in flight, which starts over behind it; only the newest run draws.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

-- The runner cut from MapTab.lua, a slicer the test steps by hand.
local function Runner()
    local src = Read("MapSearch/MapTab.lua")
    local s = assert(src:find("-- The map tab's searches run sliced", 1, true))
    local e = assert(src:find("-- The map tab's places for text, as it lists them", s, true))
    local w = { pending = {}, later = {}, mode = false, bar = false, cancels = 0 }
    local Utils = {
        ErrorHandler = function(err) error(err) end,
        SafeAfter = function(_, fn) w.later[#w.later + 1] = fn end,
        RunSliced = function(fn, onDone)
            local co = coroutine.create(fn)
            local handle = {}
            function handle.Cancel() handle.cancelled = true; w.cancels = w.cancels + 1 end
            local function step()
                if handle.cancelled then return end
                local res = table.pack(coroutine.resume(co))
                if coroutine.status(co) == "dead" then
                    onDone(table.unpack(res, 1, res.n))
                else
                    w.pending[#w.pending + 1] = step
                end
            end
            step()
            return handle
        end,
    }
    local MapTab = {}
    -- A search long enough to be paused once, inside its map's scope.
    function MapTab.Results(text, viewedMapID)
        if viewedMapID then w.mapSearch.searchUnder = viewedMapID end
        coroutine.yield()
        return { text }, {}, {}
    end
    w.mapSearch = {
        IsGlobalSearchActive = function() return w.mode end,
        SetGlobalSearchActive = function(on) w.mode = on end,
    }
    local env = setmetatable({
        Utils = Utils, MapTab = MapTab, coroutine = coroutine,
        ns = {
            Search = { IsSearchRunning = function() return w.bar end },
            MapSearch = w.mapSearch,
        },
    }, { __index = _G })
    w.MapRun = assert(load(src:sub(s, e - 1) .. "\nreturn MapRun", "=MapTab.lua", "t", env))()
    w.MapTab = MapTab
    function w.Step()
        local list = w.pending
        w.pending = {}
        for i = 1, #list do list[i]() end
    end
    function w.Later()
        local list = w.later
        w.later = {}
        for i = 1, #list do list[i]() end
    end
    return w
end

local tests = {}

function tests.aRun_drawsWhenItEnds()
    local w = Runner()
    local drawn = {}
    w.MapRun.Start({ text = "rainbow", onDone = function(raw) drawn[#drawn + 1] = raw[1] end })
    H.assertEq(#drawn, 0, "paused, not drawn yet")
    w.Step()
    H.assertEq(drawn[1], "rainbow", "drawn when it ends")
end

function tests.aNewerRun_stopsTheOneInFlight()
    local w = Runner()
    local drawn = {}
    local function Draw(raw) drawn[#drawn + 1] = raw[1] end
    w.MapRun.Start({ text = "rain", onDone = Draw })
    w.MapRun.Start({ text = "rainbow", onDone = Draw })
    H.assertEq(w.cancels, 1, "the older run stopped")
    w.Step()
    w.Step()
    H.assertEq(#drawn, 1, "one list drawn")
    H.assertEq(drawn[1], "rainbow", "the newest")
end

function tests.theBarsSearch_stopsARunWhichStartsOverBehindIt()
    local w = Runner()
    local drawn = {}
    w.MapRun.Start({ text = "oily", onDone = function(raw) drawn[#drawn + 1] = raw[1] end })
    w.mode = true   -- the run sits inside a world search
    w.bar = true
    w.MapTab.YieldToBar()
    H.assertEq(w.cancels, 1, "the run stopped")
    H.assertEq(w.mode, false, "its mode put back")
    w.Step()
    H.assertEq(#drawn, 0, "nothing drawn by the stopped run")
    w.Later()
    w.Step()
    H.assertEq(#drawn, 0, "the new run waits while the bar's runs")
    w.bar = false
    w.Step()
    w.Step()
    H.assertEq(drawn[1], "oily", "then it runs and draws")
end

-- The GPS's list under the player's map: a run stopped there puts the
-- search's scope back as it found it.
function tests.aStoppedRun_putsTheScopeBack()
    local w = Runner()
    local got
    w.mapSearch.searchUnder = 1415
    w.MapTab.ResultsSliced("inn", 1429, function(raw) got = raw[1] end)
    H.assertEq(w.mapSearch.searchUnder, 1429, "inside the player's map while it runs")
    w.MapTab.YieldToBar()
    H.assertEq(w.mapSearch.searchUnder, 1415, "put back when stopped")
    w.Later()
    w.Step()
    H.assertEq(got, "inn", "and it answers once run again")
end

-- MapTab.Results called outside the run (the GPS's list) stops it first.
function tests.anotherCallersSearch_stopsTheRunFirst()
    local src = Read("MapSearch/MapTab.lua")
    local at = assert(src:find("function MapTab.Results(text, viewedMapID, aliasMatches)", 1, true))
    local body = src:sub(at, assert(src:find("\n    local function Run()", at, true)))
    H.assertTrue(body:find("if MapRun.handle and coroutine.running() ~= MapRun.co then MapTab.YieldToBar() end", 1, true)
        ~= nil, "a caller outside the run stops it")
    local tail = src:sub(at, assert(src:find("\nend\n", at, true)))
    H.assertTrue(tail:find("if MapRun.co and coroutine.running() == MapRun.co then", 1, true) ~= nil
        and tail:find("MapSearch.searchUnder = viewedMapID", 1, true) ~= nil, "in the run, no pcall'd scope")
    local query = Read("Search/Query.lua")
    at = assert(query:find("function Search:OnSearchTextChanged(text, force, rowsOnly)", 1, true))
    H.assertTrue(query:find("ns.MapTab.YieldToBar()", at, true) ~= nil, "and so does the bar's search")
end

local pass, fail, failures = H.runSuite("MapTabSliced", tests)
return { pass = pass, fail = fail, failures = failures }
