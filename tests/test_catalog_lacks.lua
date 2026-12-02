-- The item catalog's filter menu offers only what a client's catalog holds:
-- Forever listed the client's class 3 name "Jewelry(OBSOLETE)", Housing,
-- Glyph and retail's crafting ranks, none of which it has. LACKS in
-- Search/Filters/CatalogOptions.lua is recounted here from each client's data.
local H = require("Harness")

local DATA = { forever = "Data_Forever.lua", era = "Data_Era.lua", tbc = "Data_TBC.lua", mists = "Data_Mists.lua" }
local CLASSES = { gem = 3, glyph = 16, housing = 20 }

local function Lacks()
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.Filters = {}
    ns.Utils = ns.Utils or {}
    ns.Utils.ipairs, ns.Utils.sformat = ipairs, string.format
    H.loadModule("Search/Filters/CatalogOptions.lua", env, ns)
    return assert(ns.Filters.CATALOG_LACKS, "CatalogOptions.lua gives CATALOG_LACKS")
end

-- Per bucket the items of its class, and the items with a crafting rank.
-- Fields: name, id, quality, expansion, item level, class, rank.
local function Count(file)
    local f = assert(io.open(H.ADDON_ROOT .. "/Apps/Items/" .. file, "rb"))
    local counts = { gem = 0, glyph = 0, housing = 0, tiers = 0 }
    for line in f:lines() do
        local class, rank = line:match("^[^\t]*\t%d+\t%d*\t%d*\t%d*\t(%d+)\t?(%d*)")
        if class then
            class = tonumber(class)
            for key, id in pairs(CLASSES) do
                if class == id then counts[key] = counts[key] + 1 end
            end
            if tonumber(rank) and tonumber(rank) > 0 then counts.tiers = counts.tiers + 1 end
        end
    end
    f:close()
    return counts
end

local tests = {}

function tests.eachClientsLacks_matchItsCatalog()
    local lacks = Lacks()
    local wrong = {}
    for client, file in pairs(DATA) do
        local counts = Count(file)
        for key, n in pairs(counts) do
            local said = (lacks[client] or {})[key] == true
            if said ~= (n == 0) then wrong[#wrong + 1] = client .. " " .. key .. " (" .. n .. " items)" end
        end
    end
    table.sort(wrong)
    H.assertEq(table.concat(wrong, ", "), "", "LACKS against the data")
end

function tests.retailLacksNothing()
    local counts = Count("Data.lua")
    for key, n in pairs(counts) do H.assertTrue(n > 0, "retail has " .. key) end
    H.assertNil(Lacks().retail)
end

local pass, fail, failures = H.runSuite("CatalogLacks", tests)
return { pass = pass, fail = fail, failures = failures }
