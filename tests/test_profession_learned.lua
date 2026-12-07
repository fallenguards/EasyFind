-- A profession learned (Core/Main.lua's dirty events): on a client with a
-- Skills tab the skill list's event refreshes the profession rows too.
-- Forever showed "Engineering 1/75" from the Skills tab and no profession
-- row to drag or open the window with until that window opened (2026-12-07).
local H = require("Harness")

local function Load(caps)
    local fh = assert(io.open(H.ADDON_ROOT .. "/Core/Main.lua", "rb"))
    local src = fh:read("*a"):gsub("\r\n", "\n")
    fh:close()
    local s = assert(src:find("\nlocal DIRTY_EVENT_CATEGORY = {", 1, true), "the dirty events table")
    local e = assert(src:find('\n    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then', s, true))
    local clock, timers, marked, handler = 0, {}, {}, nil
    local eventFrame = {
        RegisterEvent = function() end,
        RegisterUnitEvent = function() end,
        SetScript = function(_, _, fn) handler = fn end,
    }
    local env = setmetatable({
        ns = { Caps = caps, Database = { WasProviderRecentlyRun = function() return false end } },
        eventFrame = eventFrame,
        GetTime = function() return clock end,
        C_Timer = { NewTimer = function(_, fn) timers[#timers + 1] = fn return {} end },
        dirtyDue = {}, dirtyTimers = {},
        MarkDynamicCategoryDirty = function(key) marked[key] = (marked[key] or 0) + 1 end,
    }, { __index = _G })
    local chunk = src:sub(s, e) .. "end)\n"
    assert(load(chunk, "=Main.lua dirty events", "t", env))()
    local function Fire(event)
        handler(eventFrame, event)
        clock = clock + 2
        while #timers > 0 do
            local due = timers
            timers = {}
            for _, fn in ipairs(due) do fn() end
        end
    end
    return Fire, marked, env
end

local tests = {}

function tests.skillsTab_aProfessionLearned_refreshesItsProfessionRow()
    local Fire, marked = Load({ skills = true, forever = true })
    Fire("SKILL_LINES_CHANGED")
    H.assertEq(marked.skills, 1, "its skill row")
    H.assertEq(marked.professions, 1, "its profession row")
end

function tests.retail_theEventStillRefreshesProfessions()
    local Fire, marked = Load({})
    Fire("SKILL_LINES_CHANGED")
    H.assertEq(marked.professions, 1)
    H.assertNil(marked.skills, "no Skills tab")
end

-- The skills read unfolds headers itself: its own event refreshes nothing.
function tests.theSkillsReadsOwnEvent_refreshesNeither()
    local Fire, marked, env = Load({ skills = true, forever = true })
    env.ns.skillHeadersToggledAt = 0
    env.GetTime = function() return 0.5 end
    Fire("SKILL_LINES_CHANGED")
    H.assertNil(marked.skills)
    H.assertNil(marked.professions)
end

local pass, fail, failures = H.runSuite("ProfessionLearned", tests)
return { pass = pass, fail = fail, failures = failures }
