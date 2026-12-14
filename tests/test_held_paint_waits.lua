-- A search whose paint is held for the loads it asked for (Search/Query.lua,
-- the paint hold) is run again once the last of them lands, not at each:
-- the first search of a session scored everything again at every landing
-- only to hold again (/efd searchwait, 2026-12-14). The hold's cap still
-- forces a paint; a search not held reruns at a landing as before.
local H = require("Harness")

local function World()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local searchRefreshQueued = false", 1, true))
    local e = assert(src:find("-- GET_ITEM_INFO_RECEIVED arrives async", s, true))
    local w = { typed = "stutter", pending = 0, reruns = 0, clock = 0 }
    local env = setmetatable({
        ns = {},
        Search = {
            GetTypedQuery = function() return w.typed end,
            RefreshActiveSearch = function() w.reruns = w.reruns + 1 end,
        },
        SearchEngine = { HasPendingProviders = function() return w.pending > 0 end },
        Utils = { SafeAfter = function(_, fn) fn() end },
        GetTime = function() w.clock = w.clock + 1 return w.clock end,
        strtrim = function(t) return (t:gsub("^%s+", ""):gsub("%s+$", "")) end,
    }, { __index = _G })
    local chunk = src:sub(s, e - 1) .. [[
return RefreshSearchAfterProviderLoad, function(held, forced) paintHoldText, paintHoldForcedFor = held, forced end
]]
    w.Landed, w.Hold = assert(load(chunk, "=Query.lua", "t", env))()
    return w
end

local tests = {}

function tests.aHeldSearch_runsAgainOnceTheLastLoadLands()
    local w = World()
    w.Hold("stutter", nil)
    w.pending = 3
    w.pending = 2
    w.Landed(true)
    w.pending = 1
    w.Landed(true)
    H.assertEq(w.reruns, 0, "two loads still out: no rerun")
    w.pending = 0
    w.Landed(true)
    H.assertEq(w.reruns, 1, "the last one: one rerun")
end

function tests.aSearchNotHeld_runsAgainAtEachLanding()
    local w = World()
    w.pending = 1
    w.Landed(true)
    H.assertEq(w.reruns, 1, "nothing held: a landing reruns")
end

function tests.aHoldOnAnotherText_orForcedAlready_doesNotWait()
    local w = World()
    w.Hold("stut", nil)
    w.pending = 1
    w.Landed(true)
    H.assertEq(w.reruns, 1, "held for an older text: this one reruns")
    w.Hold("stutter", "stutter")
    w.Landed(true)
    H.assertEq(w.reruns, 2, "its hold already ran out: it painted, a landing reruns")
end

function tests.trailingSpaces_areTheSameSearch()
    local w = World()
    w.typed = "decor vendor "
    w.Hold("decor vendor", nil)
    w.pending = 1
    w.Landed(true)
    H.assertEq(w.reruns, 0, "the search trims its text; so does the check")
end

local pass, fail, failures = H.runSuite("HeldPaintWaits", tests)
return { pass = pass, fail = fail, failures = failures }
