-- A refresh of the active search (Search/Query.lua RefreshActiveSearch)
-- while a run of the same text is in flight lets that run finish, then
-- runs once: restarting threw each run away, six times after the last key
-- of the first search after a reload (/efd searchwait, 2026-12-13). A key,
-- a filter change or another text still cancels the run.
local H = require("Harness")

local function World()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a")
    f:close()
    local s = assert(src:find("-- Every dispatch runs sliced", 1, true), "the dispatch")
    local e = assert(src:find("-- end of the dispatch", s, true), "its end")
    local w = { typed = "stutter", slices = 3, started = {}, painted = {}, stale = 0, errors = 0, pumps = {} }
    local Search = {}
    local bar = { IsShown = function() return true end }
    function Search:GetSearchFrame() return bar end
    function Search:GetTypedQuery() return w.typed end
    function Search:GetQuickFilter() return nil end
    -- The paint hold's own (test_achievement_wait_in_run.lua drives it).
    function Search:RetirePaintHold() end
    function Search:OnSearchTextChangedNow(text)
        w.started[#w.started + 1] = text
        for _ = 1, w.slices do coroutine.yield() end
        if w.fail then error("run failed") end
        w.painted[#w.painted + 1] = text
    end
    local Utils = {
        ErrorHandler = function() w.errors = w.errors + 1 end,
        -- One slice a frame; a canceled run never reports.
        RunSliced = function(fn, onDone)
            local co = coroutine.create(fn)
            local handle = {}
            function handle.Cancel() handle.cancelled = true end
            local function step()
                if handle.cancelled then return end
                local ok, err = coroutine.resume(co)
                if not ok or coroutine.status(co) == "dead" then return onDone(ok, err) end
                w.pumps[#w.pumps + 1] = step
            end
            step()
            return handle
        end,
    }
    local ns = { ResultRender = { IsSearching = function() end },
                 SearchEngine = { HasPendingProviders = function() return w.pending end } }
    local env = setmetatable({
        ns = ns, Search = Search, Utils = Utils,
        MapPassStale = function() w.stale = w.stale + 1 end,
        HeldForLoads = function() return w.held or false end,
    }, { __index = _G })
    local chunk = "local ns, Search, Utils, MapPassStale = ns, Search, Utils, MapPassStale\n"
        .. "local runRowsOnly = false\n" .. src:sub(s, e - 1)
    assert(load(chunk, "=Query.lua dispatch", "t", env))()
    w.Search = Search
    function w.Frame()
        local due = w.pumps
        w.pumps = {}
        for i = 1, #due do due[i]() end
    end
    function w.Frames(n) for _ = 1, n do w.Frame() end end
    return w
end

local tests = {}

function tests.aRefresh_letsTheRunOfItsTextFinish_thenRunsOnce()
    local w = World()
    w.Search:OnSearchTextChanged("stutter")
    w.Frame()
    w.Search:RefreshActiveSearch(true)
    w.Search:RefreshActiveSearch(true)
    w.Frame()
    w.Search:RefreshActiveSearch(true)
    H.assertEq(#w.started, 1, "no run started for the refreshes")
    w.Frames(2)
    H.assertEq(w.painted[1], "stutter", "the run in flight finished")
    H.assertEq(#w.started, 2, "then one run for the three refreshes")
    H.assertEq(w.stale, 1, "rows only: the map pass is kept")
    w.Frames(5)
    H.assertEq(#w.painted, 2)
    H.assertEq(#w.started, 2, "nothing more")
end

function tests.aRefreshNotRowsOnly_amongThem_marksTheMapPassStale()
    local w = World()
    w.Search:OnSearchTextChanged("stutter")
    w.Search:RefreshActiveSearch(true)
    w.Search:RefreshActiveSearch()
    w.Search:RefreshActiveSearch(true)
    w.Frames(4)
    H.assertEq(#w.started, 2)
    H.assertEq(w.stale, 2, "one refresh was not rows only")
end

function tests.anotherText_aKey_aFilter_stillCancel()
    local w = World()
    w.typed = "stutte"
    w.Search:OnSearchTextChanged("stutte")
    w.typed = "stutter"
    w.Search:RefreshActiveSearch(true)
    H.assertEq(#w.started, 2, "the bar holds another text: the run restarts")
    w.Frame()
    w.Search:RefreshActiveSearch(true)
    w.Search:OnSearchTextChanged("stutter", true)
    H.assertEq(#w.started, 3, "a direct dispatch (a key, a filter) cancels")
    w.Frames(6)
    H.assertEq(#w.painted, 1, "only the last run painted")
    H.assertEq(#w.started, 3, "its start came after the data change: the queued refresh is dropped")
end

function tests.aFailedRun_dropsItsQueue()
    local w = World()
    w.fail = true
    w.Search:OnSearchTextChanged("stutter")
    w.Search:RefreshActiveSearch(true)
    w.Frames(6)
    H.assertEq(w.errors, 1, "the run failed mid-way")
    H.assertEq(#w.started, 1, "its queued refresh is dropped")
end

function tests.aRunThatFitsItsFirstSlice_leavesNothingBehind()
    local w = World()
    w.slices = 0
    w.Search:OnSearchTextChanged("stutter")
    H.assertFalse(w.Search:IsSearchRunning())
    w.Search:RefreshActiveSearch(true)
    H.assertEq(#w.started, 2, "nothing in flight: the refresh runs at once")
end

-- A finished search is settled: data changing behind it reruns it with no
-- Searching line (it came back seconds after the rows at each of
-- HandyNotes' name refreshes, 2026-12-14). A key, a filter or another
-- text unsettles it; a run ending while a provider still loads is not.
function tests.aFinishedSearch_staysSettledThroughARefresh()
    local w = World()
    w.Search:OnSearchTextChanged("stutter")
    H.assertFalse(w.Search:IsSearchSettled(), "in flight")
    w.Frames(3)
    H.assertTrue(w.Search:IsSearchSettled(), "ended, nothing loading")
    w.Search:RefreshActiveSearch(true)
    H.assertTrue(w.Search:IsSearchRunning(), "the refresh's rerun is in flight")
    H.assertTrue(w.Search:IsSearchSettled(), "and still settled")
    w.Search:OnSearchTextChanged("stutter", true)
    H.assertFalse(w.Search:IsSearchSettled(), "a filter or a key: a search again")
    w.Frames(3)
    w.typed = "stutters"
    H.assertFalse(w.Search:IsSearchSettled(), "another text in the bar")
end

function tests.aRunEndingWhileAProviderLoads_settlesAtItsRerun()
    local w = World()
    w.pending = true
    w.Search:OnSearchTextChanged("stutter")
    w.Frames(3)
    H.assertFalse(w.Search:IsSearchSettled(), "rows still on the way")
    w.pending = false
    w.Search:RefreshActiveSearch(true)
    H.assertFalse(w.Search:IsSearchSettled(), "the rerun bringing them")
    w.Frames(3)
    H.assertTrue(w.Search:IsSearchSettled())
end

-- A text whose paint is held for loads still out reruns once, at the last
-- landing or the hold's cap: the refresh queued behind its run and each
-- landing's refresh are dropped (/efd searchwait, 2026-12-14: two runs of
-- three after the last key, both queued behind the run in flight).
function tests.aHeldText_dropsTheRefreshQueuedBehindItsRun()
    local w = World()
    w.Search:OnSearchTextChanged("stutter")
    w.Search:RefreshActiveSearch(true)
    w.held = true
    w.Frames(4)
    H.assertEq(#w.started, 1, "the run ended held: its queued refresh waits")
    w.Search:RefreshActiveSearch(true)
    H.assertEq(#w.started, 1, "a landing with loads still out: no run")
    w.held = false
    w.Search:RefreshActiveSearch(true)
    H.assertEq(#w.started, 2, "the last landing, or the cap: one run")
end

function tests.aHeldText_skippingARefreshNotRowsOnly_marksTheMapPassStale()
    local w = World()
    w.held = true
    w.Search:RefreshActiveSearch()
    H.assertEq(#w.started, 0)
    H.assertEq(w.stale, 1, "its later run passes the map again")
end

local pass, fail, failures = H.runSuite("RefreshWaitsForRun", tests)
return { pass = pass, fail = fail, failures = failures }
