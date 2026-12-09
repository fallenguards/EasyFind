-- Pet rows never write the pet journal's filters. Saved, flipped and put
-- back on each load, they were left unchecked for good (a retail player's
-- journal went blank), and the list read right after the flip came back
-- empty: `/efd petlist` (retail 12.1.7, 2026-12-08) found 0 pet rows, the
-- journal's Collected filter off, and EasyFind's two writes at each login.
-- Now: owned pets by GetOwnedPetIDs, the rest by species, EasyFind's own
-- pet filters on its rows.
local H = require("Harness")

local function Load(opts)
    opts = opts or {}
    local f = assert(io.open(H.ADDON_ROOT .. "/Database/Main.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("function Database.PetSourceIndex(text)", 1, true))
    local e = select(2, assert(src:find("function Database:PopulateDynamicPets()", s, true)))
    e = select(2, assert(src:find("\n    return true\nend\n", e, true)))
    local writes = 0
    local species = {
        [10] = { "Cat", 1, 1, "|cFFFFD200Vendor:|r Donni", true },
        [11] = { "Dog", 2, 2, "|cFFFFD200Drop:|r anywhere", true },
        [12] = { "Ghost Hound", 3, 6, "Promotion: gone", false },
        [13] = { "Moth", 4, 3, "|cFFFFD200Drop:|r zone", true },
    }
    local owned = opts.owned or { 101, 102, 103 }
    local petSpecies = { [101] = 10, [102] = 10, [103] = 11 }
    local PJ = {
        GetOwnedPetIDs = function() return owned end,
        GetNumPets = function() return 0, opts.numOwned or #owned end,
        GetPetInfoByPetID = function(id) return petSpecies[id] end,
        GetPetInfoBySpeciesID = function(id)
            local sp = species[id]
            if not sp then return nil end
            return sp[1], "icon" .. sp[2], sp[3], nil, sp[4], nil, nil, nil, nil, nil, sp[5]
        end,
    }
    for _, name in ipairs({ "SetFilterChecked", "SetPetSourceChecked", "SetPetTypeFilter", "SetSearchFilter",
                            "SetAllPetSourcesChecked", "SetAllPetTypesChecked", "SetDefaultFilters" }) do
        PJ[name] = function() writes = writes + 1 end
    end
    local rows = opts.rows or {}
    local env = setmetatable({
        C_PetJournal = PJ,
        EasyFind = { db = opts.db or {} },
        uiSearchData = rows,
        PET_MT = { __index = { category = "Pet" } },
        Utils = { SliceCheckpoint = function() end },
        slower = string.lower,
        ssub = string.sub,
        BATTLE_PET_SOURCE_1 = "Drop", BATTLE_PET_SOURCE_3 = "Vendor", BATTLE_PET_SOURCE_8 = "Promotion",
        RemoveEntriesByCategory = function(cat)
            for i = #rows, 1, -1 do if rows[i].category == cat then table.remove(rows, i) end end
        end,
        Database = {},
    }, { __index = _G })
    env._G = env
    assert(load(src:sub(s, e), "=Main.lua pets", "t", env))()
    return env.Database, rows, function() return writes end
end

local function Names(rows)
    local out = {}
    for _, r in ipairs(rows) do out[#out + 1] = r.name .. (r.isCollected and "+" or "-") end
    table.sort(out)
    return table.concat(out, ", ")
end

local tests = {}

function tests.ownedSpeciesOnce_noJournalWrite()
    local Database, rows, writes = Load()
    H.assertTrue(Database:PopulateDynamicPets())
    H.assertEq(Names(rows), "Cat+, Dog+", "two Cats owned, one row")
    H.assertEq(writes(), 0, "the journal's filters untouched")
end

function tests.notCollectedOn_obtainableSpeciesToo()
    local Database, rows = Load({ db = { petFilterNotCollected = true } })
    Database:PopulateDynamicPets()
    H.assertEq(Names(rows), "Cat+, Dog+, Moth-", "Ghost Hound cannot be had: left out")
end

function tests.easyFindsOwnFilters_onItsRows()
    local Database, rows = Load({ db = { petFilterCollected = false, petFilterNotCollected = true } })
    Database:PopulateDynamicPets()
    H.assertEq(Names(rows), "Moth-", "collected off")
    Database, rows = Load({ db = { petTypeFilters = { [2] = false } } })
    Database:PopulateDynamicPets()
    H.assertEq(Names(rows), "Cat+", "the Dog's type off")
    Database, rows = Load({ db = { petSourceFilters = { [3] = false } } })
    Database:PopulateDynamicPets()
    H.assertEq(Names(rows), "Dog+", "Vendor (source 3) off, read from the source text")
end

function tests.journalNotLoaded_rowsKept()
    local old = { { name = "Old", category = "Pet" } }
    local Database, rows = Load({ owned = {}, numOwned = 0, rows = old })
    H.assertFalse(Database:PopulateDynamicPets(), "not ready")
    H.assertEq(#rows, 1, "nothing wiped")
end

local pass, fail, failures = H.runSuite("PetProvider", tests)
return { pass = pass, fail = fail, failures = failures }
