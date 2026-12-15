-- HOUSING_STORAGE_UPDATED goes through the debounced dirty mark with the
-- self-echo guard (Core/Main.lua MarkDirtyDebounced), as the other lists'
-- events do: the catalog search a housing load runs fires it, and marked at
-- once it dropped the rows just loaded and ran the whole search again 22 ms
-- after they landed (retail, searchwait 2026-12-15).
local H = require("Harness")

local function Source()
    local f = assert(io.open(H.ADDON_ROOT .. "/Core/Main.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

-- MarkDirtyDebounced as Core/Main.lua has it, on a clock the test turns.
local function Debouncer()
    local src = Source()
    local s = assert(src:find("local dirtyTimers = {}", 1, true))
    local e = assert(src:find("eventFrame:SetScript(\"OnEvent\"", s, true))
    local w = { now = 100, timers = {}, marked = 0, ranAt = nil }
    local env = setmetatable({
        GetTime = function() return w.now end,
        C_Timer = { NewTimer = function(delay, fn)
            local t = { at = w.now + delay, fn = fn }
            w.timers[#w.timers + 1] = t
            return t
        end },
        MarkDynamicCategoryDirty = function() w.marked = w.marked + 1 end,
        ns = { Database = { WasProviderRecentlyRun = function(_, _, window)
            return w.ranAt ~= nil and w.now - w.ranAt < window
        end } },
    }, { __index = _G })
    w.Mark = assert(load(src:sub(s, e - 1) .. "\nreturn MarkDirtyDebounced", "=Main.lua", "t", env))()
    function w.Advance(sec)
        w.now = w.now + sec
        local ran = true
        while ran do
            ran = false
            for i, t in ipairs(w.timers) do
                if t.at <= w.now then
                    table.remove(w.timers, i)
                    t.fn()
                    ran = true
                    break
                end
            end
        end
    end
    return w
end

local tests = {}

function tests.theHousingEvent_takesTheDebouncedPath()
    local src = Source()
    local s = assert(src:find('event == "HOUSING_STORAGE_UPDATED" then', 1, true))
    local branch = src:sub(s, assert(src:find("elseif event", s + 10, true)))
    H.assertTrue(branch:find("MarkDirtyDebounced(\"housing\")", 1, true) ~= nil, "debounced, echo-guarded")
    H.assertNil(branch:find("MarkDynamicCategoryDirty(", 1, true), "never marked at once")
end

function tests.aBurst_marksOnce_aSecondAfterItsLastEvent()
    local w = Debouncer()
    w.Mark("housing")
    w.Advance(0.3)
    w.Mark("housing")
    w.Advance(0.7)
    H.assertEq(w.marked, 0, "a second after the first event, the burst still settling")
    w.Advance(0.6)
    H.assertEq(w.marked, 1, "a second after its last event: one mark")
    w.Advance(5)
    H.assertEq(w.marked, 1, "and no more")
end

function tests.theEchoOfOurOwnLoad_marksNothing()
    local w = Debouncer()
    w.ranAt = w.now   -- the housing load just ran
    w.Mark("housing")
    w.Advance(2)
    H.assertEq(w.marked, 0, "its own echo")
    w.Advance(5)
    w.Mark("housing")
    w.Advance(2)
    H.assertEq(w.marked, 1, "a change after the window still marks")
end

local pass, fail, failures = H.runSuite("HousingEventDebounced", tests)
return { pass = pass, fail = fail, failures = failures }
