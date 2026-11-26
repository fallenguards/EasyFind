-- Forever's own quests (its new dungeons') are in no classic world
-- database: their rewards come from the item pages. A Ruins of Lordaeron
-- quest's Shift listed no rewards (2026-11-26): the data held only the
-- classic quests'.
local H = require("Harness")

local function Data()
    local f = assert(io.open(H.ADDON_ROOT .. "/Apps/Sources/Data_Forever.lua", "rb"))
    local src = f:read("*a")
    f:close()
    return src
end

local tests = {}

function tests.foreversOwnQuests_haveTheirRewards()
    local src = Data()
    local items = src:sub(assert(src:find("ns.SOURCE_DATA.items = {", 1, true)), src:find("ns.SOURCE_DATA.recipes", 1, true))
    local own = {}
    for line in items:gmatch('%] = "([^"]*)"') do
        local q = line:match("^q([%d,]+)") or line:match(";q([%d,]+)")
        for id in (q or ""):gmatch("%d+") do
            if tonumber(id) > 90000 then own[tonumber(id)] = true end
        end
    end
    local n = 0
    for _ in pairs(own) do n = n + 1 end
    H.assertTrue(n >= 300, "Forever's own quests with rewards: " .. n)
    H.assertTrue(own[95204], "Crest of Lordaeron's reward")
end

function tests.aRewardingQuest_hasItsName()
    local src = Data()
    H.assertNotNil(src:find('[95204] = "Crest of Lordaeron|', 1, true), "the quest's line, for the sources page")
end

local pass, fail, failures = H.runSuite("ForeverQuestRewards", tests)
return { pass = pass, fail = fail, failures = failures }
