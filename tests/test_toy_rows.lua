-- Toy rows hold the toys the player owns, each once its name loads. Retail
-- 12.x lists unowned toys whatever SetUncollectedShown says, and a toy whose
-- item data the game has not loaded gives no name: the login read kept 8 to
-- 692 of 1003 toys and nothing read again (`/efd toys`, 2026-12-09).
local H = require("Harness")

local function Load(opts)
    opts = opts or {}
    local f = assert(io.open(H.ADDON_ROOT .. "/Database/Main.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("Database.LateNames = {", 1, true))
    local e = select(2, assert(src:find("function Database:PopulateDynamicToys()", s, true)))
    e = select(2, assert(src:find("\n    return true\nend\n", e, true)))

    local toys = opts.toys or {
        { id = 1, name = "Orb of Deception", owned = true },
        { id = 2, name = "Mystical Orb", owned = false },
        { id = 3, name = "Cave Torch", owned = true },
    }
    local byID = {}
    for _, toy in ipairs(toys) do byID[toy.id] = toy end
    local state = { searches = {}, requested = {}, dirty = {}, later = {}, handler = nil, now = 0 }
    local TB = {
        GetToyInfo = function(id)
            local toy = byID[id]
            return id, toy and toy.name, "icon" .. id
        end,
        GetNumFilteredToys = function() return #toys end,
        GetToyFromIndex = function(i) return toys[i] and toys[i].id end,
        GetNumToys = function() return #toys end,
        IsToyUsable = function(id) return byID[id].usable ~= false end,
        GetNumLearnedDisplayedToys = function() return opts.learned end,
        SetFilterString = function(text) state.searches[#state.searches + 1] = text end,
        SetCollectedShown = function() end,
        SetUncollectedShown = function() end,
        SetUnusableShown = function() end,
        ForceToyRefilter = function() end,
    }
    local rows = {}
    local frame = {
        SetScript = function(self, _, fn) state.handler, state.frame = fn, self end,
        RegisterEvent = function() end,
        UnregisterEvent = function() end,
    }
    local env = setmetatable({
        C_ToyBox = TB,
        C_Item = { RequestLoadItemDataByID = function(id) state.requested[#state.requested + 1] = id end },
        PlayerHasToy = function(id) return byID[id].owned end,
        CreateFrame = function() return frame end,
        GetTime = function() return state.now end,
        ToyBox = opts.toyBox,
        EasyFind = { db = opts.db or {} },
        uiSearchData = rows,
        TOY_MT = { __index = { category = "Toy" } },
        slower = string.lower,
        GetNumExpansions = function() return 2 end,
        Utils = {
            SliceCheckpoint = function() end,
            SafeAfter = function(delay, fn) state.later[#state.later + 1] = { delay = delay, fn = fn } end,
            RegisterEventIfValid = function() return true end,
        },
        RemoveEntriesByCategory = function(cat)
            for i = #rows, 1, -1 do if rows[i].category == cat then table.remove(rows, i) end end
        end,
    }, { __index = _G })
    env._G = env
    env.Database = { MarkDynamicCategoryDirty = function(_, key) state.dirty[#state.dirty + 1] = key end }
    assert(load(src:sub(s, e), "=Main.lua toys", "t", env))()
    return env.Database, rows, state, byID
end

local function Names(rows)
    local out = {}
    for _, row in ipairs(rows) do out[#out + 1] = row.name .. (row.isToyboxOnly and "*" or "") end
    table.sort(out)
    return table.concat(out, ", ")
end

local function RunLater(state)
    local due = state.later
    state.later = {}
    for _, job in ipairs(due) do job.fn() end
end

local tests = {}

function tests.ownedToysOnly_whateverTheListHolds()
    local Database, rows = Load()
    H.assertTrue(Database:PopulateDynamicToys())
    H.assertEq(Names(rows), "Cave Torch, Orb of Deception", "the unowned toy the list holds has no row")
end

function tests.notCollectedOn_addsTheUnownedOnes()
    local Database, rows = Load({ db = { toyFilterNotCollected = true } })
    Database:PopulateDynamicToys()
    H.assertEq(Names(rows), "Cave Torch, Mystical Orb, Orb of Deception")
end

function tests.aNamelessToy_isAskedForOnce_andItsArrivalRebuilds()
    local Database, rows, state, byID = Load()
    byID[1].name = nil
    Database:PopulateDynamicToys()
    H.assertEq(Names(rows), "Cave Torch", "no row while the name is not loaded")
    H.assertEq(table.concat(state.requested, ","), "1", "the game is asked for that toy")
    state.handler(state.frame, "ITEM_DATA_LOAD_RESULT", 999)
    H.assertEq(#state.later, 0, "another item's arrival is not ours")
    state.handler(state.frame, "ITEM_DATA_LOAD_RESULT", 1)
    state.now = 0.5
    RunLater(state)
    H.assertEq(#state.dirty, 0, "names may still be coming: no rebuild yet")
    state.now = 2
    RunLater(state)
    H.assertEq(table.concat(state.dirty, ","), "toys", "once they stop, the toy rows rebuild")
    byID[1].name = "Orb of Deception"
    Database:PopulateDynamicToys()
    H.assertEq(Names(rows), "Cave Torch, Orb of Deception", "the rebuild has it")
    H.assertEq(#state.requested, 1, "never asked twice")
end

function tests.unusableToys_followTheirFilter()
    local Database, rows, _, byID = Load()
    byID[3].usable = false
    Database:PopulateDynamicToys()
    H.assertEq(Names(rows), "Cave Torch*, Orb of Deception", "shown by default, marked for the Toy Box")
    local hidden, hiddenRows = Load({ db = { toyFilterUnusable = false }, toys = {
        { id = 1, name = "Orb of Deception", owned = true },
        { id = 3, name = "Cave Torch", owned = true, usable = false },
    } })
    hidden:PopulateDynamicToys()
    H.assertEq(Names(hiddenRows), "Orb of Deception", "left out with the unusable filter off")
end

function tests.thePlayersToyBoxSearch_isPutBack()
    local Database, _, state = Load({ toyBox = { searchString = "orb" } })
    Database:PopulateDynamicToys()
    H.assertEq(state.searches[1], "", "cleared for the read")
    H.assertEq(state.searches[#state.searches], "orb", "the Toy Box's own search text put back")
end

function tests.aShortRead_isReadAgain_aFewTimesAtMost()
    local Database, _, state = Load({ learned = 5 })
    for _ = 1, 5 do
        Database:PopulateDynamicToys()
        RunLater(state)
    end
    H.assertEq(#state.dirty, 3, "2 owned of 5 learned: read again, three times at most")
end

local pass, fail, failures = H.runSuite("ToyRows", tests)
return { pass = pass, fail = fail, failures = failures }
