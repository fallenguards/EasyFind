-- A trainer place is filed under its own kind: Oribos's profession trainers
-- sat under the class trainers, so "alchemy trainer" listed a second row
-- ("Class Trainer: Oribos") beside the Alchemy Trainer row that folds every
-- city's (retail, 2026-12-08).
local H = require("Harness")

local PROFESSIONS = {
    "Alchemy", "Archaeology", "Blacksmithing", "Cooking", "Enchanting", "Engineering", "First Aid", "Fishing",
    "Herbalism", "Inscription", "Jewelcrafting", "Leatherworking", "Mining", "Skinning", "Tailoring",
}
local FILES = {
    "StaticLocations.lua", "StaticLocations_Retail.lua", "StaticLocations_Forever.lua", "StaticLocations_Era.lua",
    "StaticLocations_TBC.lua", "StaticLocations_Mists.lua",
}

local function Want(name)
    if name == "Battle Pet Trainer" then return "pettrainer" end
    for _, p in ipairs(PROFESSIONS) do
        if name == p .. " Trainer" then return "prof_" .. p:lower():gsub(" ", "") end
    end
    return nil
end

local tests = {}

function tests.everyTrainerPlace_underItsOwnKind()
    local wrong, seen = {}, 0
    for _, file in ipairs(FILES) do
        local f = assert(io.open(H.ADDON_ROOT .. "/Database/" .. file, "rb"))
        local n = 0
        for line in f:lines() do
            n = n + 1
            local name, category = line:match('name = POIName%("([^"]+)"%), category = "([^"]+)"')
            local want = name and Want(name)
            if want then
                seen = seen + 1
                if category ~= want then wrong[#wrong + 1] = file .. ":" .. n .. " " .. name .. " is " .. category end
            end
        end
        f:close()
    end
    H.assertTrue(seen > 100, "trainer places read: " .. seen)
    H.assertEq(#wrong, 0, table.concat(wrong, "; "))
end

local pass, fail, failures = H.runSuite("PlaceTrainerCategories", tests)
return { pass = pass, fail = fail, failures = failures }
