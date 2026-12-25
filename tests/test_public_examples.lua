-- A search printed for players as an example (`raptor 30-35` in the newest
-- changelog entry, raptor 30-35 in What's New) lists real creatures: at
-- least three on every client whose catalog has levels.
local H = require("Harness")

local MIN_ROWS = 3
local CATALOGS = { forever = "Database/Npcs_Forever.lua", era = "Database/Npcs_Era.lua", tbc = "Database/Npcs_TBC.lua" }

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

-- A client's creatures as { name, low, high }, lowercase names.
local loaded = {}
local function Creatures(client)
    if loaded[client] then return loaded[client] end
    local ns = { Caps = { [client] = true } }
    assert(loadfile(H.ADDON_ROOT .. "/" .. CATALOGS[client]))("EasyFind", ns)
    local data = assert(ns.NPC_DATA, client .. ": the catalog did not load")
    local count = math.floor(#data.rec / 12)
    assert(data.levels and #data.levels == count * 2, client .. ": no levels in the catalog")
    local list, i = {}, 0
    -- The names text opens with a newline: the first line is empty.
    for name in data.names:sub(2):gmatch("([^\n]*)\n") do
        i = i + 1
        local low = data.levels:byte(i)
        list[i] = { name = name:lower(), low = low, high = low + data.levels:byte(count + i) }
    end
    assert(i == count, client .. ": " .. i .. " names for " .. count .. " creatures")
    loaded[client] = list
    return list
end

local function Count(client, word, low, high)
    local n = 0
    for _, c in ipairs(Creatures(client)) do
        if c.low > 0 and c.low <= high and c.high >= low and c.name:find(word, 1, true) then n = n + 1 end
    end
    return n
end

-- The examples in a text: a lowercase word and a range, "raptor 30-35".
-- A scope's example (@quest 30-35) is its extension's to answer.
local function Examples(text, out)
    for at, word, low, high in text:gmatch("()%f[%a](%l+) (%d+)%-(%d+)%f[^%d]") do
        local before = text:sub(math.max(1, at - 1), at - 1)
        if before ~= "@" then out[#out + 1] = { word = word, low = tonumber(low), high = tonumber(high) } end
    end
    return out
end

local tests = {}

function tests.theReader_findsAnExampleAndCountsRealCreatures()
    local found = Examples("typed with a name, like `raptor 30-35`, or `@quest 30-35`. Level 33-34 Beast", {})
    H.assertEq(#found, 1, "the plain example, not the scope's and not a row's text")
    H.assertEq(found[1].word, "raptor")
    H.assertTrue(Count("forever", "raptor", 30, 35) >= MIN_ROWS, "raptors of 30 to 35 on WoW Forever")
    H.assertEq(Count("forever", "zzzz", 1, 100), 0, "a word no creature carries")
end

function tests.everyPrintedExample_listsCreaturesOnEachClient()
    local changelog = Read("CHANGELOG.md")
    local from = assert(changelog:find("\n## [", 1, true), "the newest entry")
    local entry = changelog:sub(from, (changelog:find("\n---", from + 1, true) or #changelog))
    local locale = Read("Locales/enUS.lua")
    local bodyAt = assert(locale:find('L["WHATSNEW_BODY"]', 1, true), "What's New")
    local body = locale:sub(bodyAt, (locale:find("\n\n", bodyAt, true) or #locale))
    local thin = {}
    for _, example in ipairs(Examples(body, Examples(entry, {}))) do
        for client in pairs(CATALOGS) do
            local n = Count(client, example.word, example.low, example.high)
            if n < MIN_ROWS then
                thin[#thin + 1] = ("%s %d-%d lists %d on %s"):format(example.word, example.low, example.high, n, client)
            end
        end
    end
    table.sort(thin)
    H.assertEq(#thin, 0, "an example that lists too few creatures to show anything:\n  " .. table.concat(thin, "\n  "))
end

local pass, fail, failures = H.runSuite("PublicExamples", tests)
return { pass = pass, fail = fail, failures = failures }
