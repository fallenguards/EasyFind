-- A search whose paint is held for the loads it asked for (Search/Query.lua,
-- the paint hold) is run again once the last of them lands, not at each:
-- the first search of a session scored everything again at every landing
-- only to hold again (/efd searchwait, 2026-12-14). The hold's cap still
-- forces a paint; a search not held reruns at a landing as before. The
-- check is RefreshActiveSearch's (HeldForLoads), so every refresh path
-- waits: test_refresh_waits_for_run.lua drives the dispatch with it.
local H = require("Harness")

local function World()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local searchRefreshQueued = false", 1, true))
    local e = assert(src:find("-- GET_ITEM_INFO_RECEIVED arrives async", s, true))
    local w = { typed = "stutter", pending = 0, refreshes = 0, clock = 0 }
    local env = setmetatable({
        ns = {},
        Search = {
            GetTypedQuery = function() return w.typed end,
            RefreshActiveSearch = function() w.refreshes = w.refreshes + 1 end,
        },
        SearchEngine = { HasPendingProviders = function() return w.pending > 0 end,
                         LastPendingRequestAt = function() return w.askedAt end },
        Utils = { SafeAfter = function(_, fn) fn() end },
        GetTime = function()
            if w.now then return w.now end
            w.clock = w.clock + 1
            return w.clock
        end,
        strtrim = function(t) return (t:gsub("^%s+", ""):gsub("%s+$", "")) end,
    }, { __index = _G })
    local chunk = src:sub(s, e - 1) .. [[
return HeldForLoads, RefreshSearchAfterProviderLoad,
    function(held, forced) paintHoldText, paintHoldForcedFor = held, forced end, HoldLeft
]]
    w.Held, w.Landed, w.Hold, w.HoldLeft = assert(load(chunk, "=Query.lua", "t", env))()
    return w
end

local tests = {}

function tests.aHeldText_isHeldWhileItsLoadsAreOut()
    local w = World()
    w.Hold("stutter", nil)
    w.pending = 2
    H.assertTrue(w.Held(), "two loads out: held")
    w.pending = 0
    H.assertFalse(w.Held(), "the last one landed: no longer held")
end

function tests.nothingHeld_orAnotherText_orForcedAlready_isNotHeld()
    local w = World()
    w.pending = 1
    H.assertFalse(w.Held(), "no hold")
    w.Hold("stut", nil)
    H.assertFalse(w.Held(), "held for an older text")
    w.Hold("stutter", "stutter")
    H.assertFalse(w.Held(), "its hold already ran out: it painted")
end

function tests.trailingSpaces_areTheSameSearch()
    local w = World()
    w.typed = "decor vendor "
    w.Hold("decor vendor", nil)
    w.pending = 1
    H.assertTrue(w.Held(), "the search trims its text; so does the check")
end

function tests.aLanding_asksForARefresh_whichDecides()
    local w = World()
    w.Hold("stutter", nil)
    w.pending = 1
    w.Landed(true)
    H.assertEq(w.refreshes, 1, "the landing's refresh goes to RefreshActiveSearch")
    w.Landed(false)
    H.assertEq(w.refreshes, 1, "nothing changed: no refresh")
end

-- The hold's quarter second counts from the latest load still out: one
-- asked for keystrokes ago has used its share ("innkeeper", Forever,
-- 2026-12-14: mounts out 0.3 s when the hold began, then 0.26 s more).
function tests.theHoldsQuarterSecond_countsFromTheLatestRequest()
    local w = World()
    w.now, w.askedAt = 10, 10
    H.assertEq(w.HoldLeft(), 0.25, "asked just now: the whole quarter second")
    w.askedAt = 9.9
    H.assertTrue(math.abs(w.HoldLeft() - 0.15) < 1e-9, "asked 0.1 s ago: what is left")
    w.askedAt = 9.7
    H.assertTrue(w.HoldLeft() <= 0, "asked 0.3 s ago: no hold")
    w.askedAt = nil
    H.assertEq(w.HoldLeft(), 0.25, "no request time known: the quarter second")
end

local pass, fail, failures = H.runSuite("HeldPaintWaits", tests)
return { pass = pass, fail = fail, failures = failures }
