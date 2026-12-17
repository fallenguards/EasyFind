-- A creature standing in for a kind's nameless icons (MapSearch/Npcs.lua
-- STAND_IN) scores as the icon it replaced would (Search/Results.lua
-- ScorePOIForQuery): "repair" listed the "Repair" icons above every item
-- named repair-something, and its named vendors must stand where they did.
local H = require("Harness")

local function Scorer()
    local f = assert(io.open(H.ADDON_ROOT .. "/MapSearch/Search/Results.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local function ScorePOIForQuery(poi, query)", 1, true))
    local e = assert(src:find("\nlocal function AddScoredPOI", s, true))
    local ns = {
        Npcs = { iconOf = {} },
        -- A name the query is scores 1000, a keyword the query is 100.
        Database = {
            ScoreName = function(_, name, query) return name == query and 1000 or 0 end,
            ScoreKeywords = function(_, kws, query)
                for i = 1, #kws do if kws[i] == query then return 100 end end
                return 0
            end,
        },
    }
    local env = setmetatable({
        ns = ns, poiTextScores = {}, poiTextFree = {}, kwListKeys = {}, tremove = table.remove,
        tconcat = table.concat, mmax = math.max,
        GetNameLower = function(p) return p.nameLower or p.name:lower() end,
        PreparePOI = function(p)
            p.kwLower = {}
            for i, k in ipairs(p.keywords or {}) do p.kwLower[i] = k:lower() end
            return p
        end,
    }, { __index = _G })
    local chunk = "local ScorePOIForQuery\n" .. src:sub(s, e):gsub("^local function ScorePOIForQuery", "function ScorePOIForQuery")
        .. "\nreturn ScorePOIForQuery"
    return assert(load(chunk, "=Results.lua ScorePOIForQuery", "t", env))(), ns
end

local VENDOR = { name = "Vincent Randolph", keywords = { "repair" }, standsFor = { repairvendor = true } }

local tests = {}

function tests.aStandIn_scoresAsTheIconItReplaced()
    local Score, ns = Scorer()
    H.assertEq(Score(VENDOR, "repair"), 100, "no icon stood in yet: its own keyword's score")
    ns.Npcs.iconOf.repairvendor = { name = "Repair", keywords = { "repair", "repairs", "vendor", "sell" } }
    H.assertEq(Score(VENDOR, "repair"), 1000, "as the Repair icon: its name is the word")
    H.assertEq(Score(VENDOR, "vincent randolph"), 1000, "its own name still counts")
end

function tests.otherCreatures_keepTheirOwnScore()
    local Score, ns = Scorer()
    ns.Npcs.iconOf.repairvendor = { name = "Repair", keywords = { "repair" } }
    H.assertEq(Score({ name = "Jessica Chambers", keywords = { "inn" } }, "repair"), 0, "no stand-in, no lift")
    H.assertEq(Score({ name = "Jessica Chambers", keywords = { "inn" }, standsFor = { innkeeper = true } }, "repair"), 0,
        "a stand-in for another kind: no icon of its kind, no lift")
end

-- The bar's weight (Search/Query.lua Relevance): creatures are a bulk
-- category, weighed down; one standing in for the kind the query names
-- ranks as the icons did ("inn": an innkeeper at 600 fell under Innervate).
local function Relevance()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local BULK_WEIGHT = ", 1, true))
    local e = assert(src:find("\n-- A row at a spot", s, true))
    local SCRATCH = {}
    local env = setmetatable({ SCRATCH = SCRATCH, ns = {} }, { __index = _G })
    return assert(load(src:sub(s, e) .. "\nreturn Relevance", "=Query.lua Relevance", "t", env))(), SCRATCH
end

function tests.aStandIn_isNoBulkCreature_forItsKindsWord()
    local Rel, SCRATCH = Relevance()
    local innkeeper = { score = 600, data = { category = "npc", standsFor = { innkeeper = true } } }
    local other = { score = 600, data = { category = "npc" } }
    SCRATCH.standKind = "innkeeper"
    H.assertEq(Rel(innkeeper), 600, "\"inn\": the innkeeper as the Innkeeper icon")
    H.assertEq(Rel(other), 600 * 0.45, "another creature stays bulk")
    SCRATCH.standKind = nil
    H.assertEq(Rel(innkeeper), 600 * 0.45, "a query naming no kind: bulk as before")
    SCRATCH.standKind = "bank"
    H.assertEq(Rel(innkeeper), 600 * 0.45, "another kind's word: bulk")
end

local pass, fail, failures = H.runSuite("StandInScore", tests)
return { pass = pass, fail = fail, failures = failures }
