-- With only the achievement answer left to wait for, the paint decision
-- (Search/Query.lua HoldThisPaint) waits inside the search's own run until
-- one deadline and merges the answer: no hold, no timer, no second search
-- (retail 2026-12-15). Loads that land during that wait are read again; a
-- caller outside a run keeps the old two-frame hold.
local H = require("Harness")

-- answerAt: the frame the answer lands (nil: never); sliced: inside a run.
local function World(answerAt, sliced)
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local searchRefreshQueued = false", 1, true))
    local e = assert(src:find("-- GET_ITEM_INFO_RECEIVED arrives async", s, true))
    local w = { frame = 0, waits = {}, timers = {}, timerFns = {}, pending = 0, refreshes = 0 }
    local Search = {
        GetTypedQuery = function() return "lore" end,
        RefreshActiveSearch = function() w.refreshes = w.refreshes + 1 end,
        IsAchievementSearchPending = function() return not (answerAt and w.frame >= answerAt) end,
        AwaitAchievementAnswer = function(_, q) w.waits[#w.waits + 1] = "await " .. q end,
        EndAchievementWait = function() w.waits[#w.waits + 1] = "end" end,
        CachedAchievementAnswer = function() return { "Loremaster" } end,
    }
    local env = setmetatable({
        ns = {}, Search = Search,
        SearchEngine = { HasPendingProviders = function() return w.pending > 0 end,
                         LastPendingRequestAt = function() return w.askedAt end },
        GetTime = function() return w.frame * 0.016 end,
        Utils = {
            SafeAfter = function(delay, fn)
                w.timers[#w.timers + 1] = delay
                w.timerFns[#w.timers] = fn
            end,
            InSlicedRun = function() return sliced end,
            SliceYield = function()
                w.frame = w.frame + 1
                if w.onFrame then w.onFrame(w.frame) end
                return true
            end,
        },
        strtrim = function(t) return (t:gsub("^%s+", ""):gsub("%s+$", "")) end,
    }, { __index = _G })
    local chunk = src:sub(s, e - 1) .. "\nreturn function(forced) paintHoldForcedFor = forced end"
    w.Force = assert(load(chunk, "=Query.lua", "t", env))()
    function w.Paint() return Search:HoldThisPaint("lore", true, nil) end
    function w.PaintText(text) return Search:HoldThisPaint(text, false, nil) end
    w.Search = Search
    return w
end

local tests = {}

function tests.aPromptAnswer_isMergedAndPainted_noTimer()
    local w = World(1, true)
    local held, hits = w.Paint()
    H.assertFalse(held, "painted now")
    H.assertEq(hits and hits[1], "Loremaster", "with its rows")
    H.assertEq(#w.timers, 0, "no timer")
    H.assertEq(table.concat(w.waits, ","), "await lore,end", "its refresh left out only while waiting")
end

function tests.noAnswerByTheDeadline_paintsNow_noSecondWait()
    local w = World(nil, true)
    local held, hits = w.Paint()
    H.assertFalse(held, "painted now: a late answer refreshes on its own")
    H.assertNil(hits)
    H.assertEq(#w.timers, 0, "no second timer after the wait")
    H.assertTrue(w.frame <= 3, "one deadline: " .. w.frame .. " frames")
    H.assertEq(w.waits[#w.waits], "end", "the wait ended")
end

-- Housing overdue at the start lands during the wait, unchanged: read again,
-- it holds nothing (the stale reading armed a new quarter-second timer).
function tests.aLoadLandingDuringTheWait_isReadAgain()
    local w = World(1, true)
    w.pending, w.askedAt = 1, -1
    w.onFrame = function() w.pending, w.askedAt = 0, nil end
    local held = w.Paint()
    H.assertFalse(held, "painted now")
    H.assertEq(#w.timers, 0, "no timer for a load already landed")
end

function tests.outsideARun_keepsTheTwoFrameHold()
    local w = World(1, false)
    local held = w.Paint()
    H.assertTrue(held, "held")
    H.assertEq(w.frame, 0, "no frame waited")
    H.assertEq(w.timers[1], 0.035, "the old two-frame timer")
end

function tests.aForcedPaint_waitsForNothing()
    local w = World(1, true)
    w.Force("lore")
    local held = w.Paint()
    H.assertFalse(held, "painted")
    H.assertEq(w.frame, 0, "no wait once forced")
    H.assertEq(#w.waits, 0)
end

-- Loads with hold left: the hold covers the achievement answer too, as before.
function tests.loadsWithHoldLeft_holdAsBefore()
    local w = World(1, true)
    w.pending, w.askedAt = 1, 0
    local held = w.Paint()
    H.assertTrue(held, "held for the loads")
    H.assertEq(w.frame, 0, "no in-run wait")
    H.assertTrue(w.timers[1] and w.timers[1] > 0.2, "the loads' quarter second")
end

-- A hold released early, its old timer firing late, a key, then the same
-- text held again for a new load: the new hold arms its own timer (the old
-- identity stayed set and the second hold waited with no timer at all).
function tests.aSecondHoldOfTheSameText_armsItsOwnTimer()
    local w = World(nil, true)
    w.pending, w.askedAt = 1, 0
    H.assertTrue((w.PaintText("flight")), "held for its load")
    H.assertEq(#w.timers, 1)
    w.pending, w.askedAt = 0, nil
    H.assertFalse((w.PaintText("flight")), "the load landed early: painted")
    H.assertFalse((w.PaintText("fligh")), "a key back: painted")
    w.frame = 5
    w.pending, w.askedAt = 1, w.frame * 0.016
    H.assertTrue((w.PaintText("flight")), "held again for a new load")
    H.assertEq(#w.timers, 2, "with a timer of its own")
    w.timerFns[1]()
    H.assertEq(w.refreshes, 0, "the old timer, firing late, forces nothing")
    w.timerFns[2]()
    H.assertEq(w.refreshes, 1, "which forces the paint")
end

-- The load lands and its rerun starts: the hold retires there, so the old
-- timer firing during that rerun queues nothing. Still waiting, it stays.
function tests.aRerunWithNothingPending_retiresTheHold()
    local w = World(nil, true)
    w.pending, w.askedAt = 1, 0
    H.assertTrue((w.PaintText("flight")), "held for its load")
    w.pending, w.askedAt = 0, nil
    w.Search:RetirePaintHold("flight")
    w.timerFns[1]()
    H.assertEq(w.refreshes, 0, "the old timer, firing during the rerun, queues nothing")
    w.frame = 5
    w.pending, w.askedAt = 1, w.frame * 0.016
    H.assertTrue((w.PaintText("flight")), "held again")
    w.Search:RetirePaintHold("flight")
    w.timerFns[2]()
    H.assertEq(w.refreshes, 1, "still waiting: the hold and its timer stay")
end

-- A key changes the text while the load is still out: the old text's timer
-- forces nothing.
function tests.aChangedText_retiresTheOldHold()
    local w = World(nil, true)
    w.pending, w.askedAt = 1, 0
    H.assertTrue((w.PaintText("flight")), "held for its load")
    w.Search:RetirePaintHold("flights")
    w.timerFns[1]()
    H.assertEq(w.refreshes, 0, "the old text's timer forces nothing")
end

local pass, fail, failures = H.runSuite("AchievementWaitInRun", tests)
return { pass = pass, fail = fail, failures = failures }
