-- The item catalogs hold no item a player cannot have: the transmog window's
-- slot placeholders ("Transmog UI Feet Item" filled "transmogrification" on
-- retail, 2026-12-06), [DNT] rows, NPC weapons, QA relics.
local H = require("Harness")

local MARKERS = { "transmog ui ", "[dnt", "(dnt", "dnt]", "[dnd]", "monster - ", "qa functionality",
                  "[daon test]", "[ph]", "(ph)", "[test]", "(test)", "[deprecated", "(deprecated",
                  "[depricated", "[nyi]", "- nyi", "[reuse me]", "do not use", "do not localize",
                  "placeholder", "zzz old" }
local CATALOGS = { "Data.lua", "Data_Forever.lua", "Data_Era.lua", "Data_TBC.lua", "Data_Mists.lua" }

local tests = {}

for _, file in ipairs(CATALOGS) do
    tests["noDeveloperItems_" .. file:gsub("%.lua$", "")] = function()
        local fh = assert(io.open(H.ADDON_ROOT .. "/Apps/Items/" .. file, "rb"))
        local text = fh:read("a")
        fh:close()
        local blob = text:match("ITEM_SEARCH_BLOB = %[%[\n(.-)\n%]%]")
        H.assertTrue(blob ~= nil, file .. " holds its blob")
        local found = {}
        for line in blob:gmatch("[^\n]+") do
            local name = line:match("^[^\t]*")
            for i = 1, #MARKERS do
                if name:find(MARKERS[i], 1, true) then
                    found[#found + 1] = name
                    break
                end
            end
        end
        H.assertEq(#found, 0, file .. " developer items: " .. table.concat(found, "; ", 1, math.min(#found, 5)))
    end
end

local pass, fail, failures = H.runSuite("ItemCatalogDevItems", tests)
return { pass = pass, fail = fail, failures = failures }
