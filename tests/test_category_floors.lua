-- A category's rows are removed by a walk that starts where its rows can
-- first be, not at row 1: the same rows go as with the whole walk, through
-- every way the list changes. Runs the real code from Database/Main.lua.
local H = require("Harness")

local function read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a")
    f:close()
    return src
end

local function cut(src, startText, endText)
    local s = assert(src:find(startText, 1, true), startText)
    local _, e = src:find(endText, s, true)
    assert(e, "end of " .. startText)
    return src:sub(s, e)
end

local CHUNK = cut(read("Database/Main.lua"), "local Corpora = { packedLive = {} }", "\nfunction Database:_RemoveEntriesByCategory")
    :gsub("\nfunction Database:_RemoveEntriesByCategory$", "")
    .. "\nreturn Corpora, RemoveEntriesByCategory, RemoveEntriesWithField"

-- The list with every read of a row counted.
local function Session()
    local store, s = {}, { reads = 0, removed = {} }
    local data = setmetatable({}, {
        __index = function(_, i)
            s.reads = s.reads + 1
            return store[i]
        end,
        __newindex = function(_, i, v) store[i] = v end,
        __len = function() return #store end,
    })
    local Database = {}
    local Index = {}
    function Index:NoteRemoved(entry) s.removed[#s.removed + 1] = entry end
    function Index:NoteCompacted(_, floorsKept)
        if not floorsKept then Database.RowsMoved() end
    end
    local env = setmetatable({ Database = Database, uiSearchData = data, ns = { SearchIndex = Index }, wipe = function(t)
        for k in pairs(t) do t[k] = nil end
        return t
    end }, { __index = _G })
    s.Corpora, s.Remove, s.RemoveField = assert(load(CHUNK, "=Main.lua removal", "t", env))()
    s.store, s.Database, s.Index = store, Database, Index
    function s.Add(category, n, field)
        for _ = 1, n or 1 do store[#store + 1] = { category = category, [field or "plain"] = true } end
    end
    function s.Count(category)
        local n = 0
        for i = 1, #store do
            if store[i].category == category then n = n + 1 end
        end
        return n
    end
    return s
end

local tests = {}

function tests.aSecondRefresh_readsOnlyTheRowsFromItsOwn()
    local s = Session()
    s.Add("Static", 5000)
    s.Add("Friend", 20)
    s.Remove("Friend")
    H.assertEq(s.Count("Friend"), 0)
    H.assertEq(#s.store, 5000)
    s.Add("Friend", 20)
    s.reads = 0
    s.Remove("Friend")
    H.assertEq(s.Count("Friend"), 0, "all of them gone again")
    H.assertEq(#s.store, 5000)
    H.assertTrue(s.reads <= 20, "the walk kept to the 20 rows at the end, read " .. s.reads)
end

function tests.aCategoryNeverSeen_isNotWalkedFor()
    local s = Session()
    s.Add("Static", 5000)
    s.Remove("Friend")
    s.reads = 0
    s.Remove("Guild Member")
    H.assertEq(s.reads, 0, "a category with no rows costs no walk once the list was read")
    s.Add("Guild Member", 3)
    s.Remove("Guild Member")
    H.assertEq(s.Count("Guild Member"), 0)
end

function tests.rowsMovedDownByAnotherRemoval_areStillFound()
    local s = Session()
    s.Add("Static", 100)
    s.Add("Bag", 50)
    s.Remove("Friend")
    s.Add("Friend", 10)
    s.Add("Guild Member", 10)
    s.Remove("Bag")
    s.Remove("Friend")
    H.assertEq(s.Count("Friend"), 0, "the friends that moved down 50 rows")
    s.Remove("Guild Member")
    H.assertEq(s.Count("Guild Member"), 0)
    H.assertEq(#s.store, 100)
end

function tests.aRemovalByField_keepsLaterWalksRight()
    local s = Session()
    s.Add("Static", 100)
    s.Add("Appearance", 30, "appearanceItemID")
    s.Remove("Friend")
    s.Add("Friend", 5)
    s.RemoveField("appearanceItemID")
    H.assertEq(#s.store, 105)
    s.Remove("Friend")
    H.assertEq(s.Count("Friend"), 0)
    H.assertEq(#s.store, 100)
end

function tests.aCompactionElsewhere_sendsTheNextWalkFromTheTop()
    local s = Session()
    s.Add("Static", 100)
    s.Add("Feed", 30)
    s.Remove("Friend")
    s.Add("Friend", 5)
    -- Another file's own compaction: it reports only the new length.
    local kept = 0
    for i = 1, #s.store do
        if s.store[i].category ~= "Feed" then
            kept = kept + 1
            s.store[kept] = s.store[i]
        end
    end
    for i = #s.store, kept + 1, -1 do s.store[i] = nil end
    s.Index:NoteCompacted(kept)
    s.Remove("Friend")
    H.assertEq(s.Count("Friend"), 0)
    H.assertEq(#s.store, 100)
end

function tests.aRowSwappedIntoAnOlderSlot_isFound()
    local s = Session()
    s.Add("Game Settings", 50)
    s.Add("Static", 50)
    s.Remove("AddOn Settings")
    s.Add("AddOn Settings", 5)
    s.store[10] = { category = "AddOn Settings" }
    s.Database.RowPlaced("AddOn Settings")
    s.Remove("AddOn Settings")
    H.assertEq(s.Count("AddOn Settings"), 0, "the row in slot 10 too")
    H.assertEq(#s.store, 99)
end

function tests.everyRemovedRow_isToldToTheIndex()
    local s = Session()
    s.Add("Static", 10)
    s.Add("Friend", 4)
    s.Remove("Friend")
    H.assertEq(#s.removed, 4)
    s.Add("Friend", 3)
    s.Remove("Friend")
    H.assertEq(#s.removed, 7)
end

-- Random runs against the whole walk, row for row.
function tests.randomRuns_matchTheWholeWalk()
    local CATS = { "Static", "Friend", "Guild Member", "Bag", "Mail", "Loot", "Feed" }
    local seed = 20261229
    local function rnd(n)
        seed = (seed * 1103515245 + 12345) % 2147483648
        return seed % n + 1
    end
    for run = 1, 40 do
        local s, model = Session(), {}
        local function Same(what)
            H.assertEq(#s.store, #model, what .. ": length, run " .. run)
            for i = 1, #model do
                if s.store[i] ~= model[i] then error(what .. ": row " .. i .. " differs, run " .. run) end
            end
        end
        for step = 1, 120 do
            local op, category = rnd(10), CATS[rnd(#CATS)]
            if op <= 4 then
                for _ = 1, rnd(6) do
                    local row = { category = category, marked = rnd(4) == 1 or nil }
                    s.store[#s.store + 1] = row
                    model[#model + 1] = row
                end
            elseif op <= 8 then
                s.Remove(category)
                local kept = {}
                for i = 1, #model do
                    if model[i].category ~= category then kept[#kept + 1] = model[i] end
                end
                model = kept
                Same("remove " .. category .. " at step " .. step)
            elseif op == 9 then
                s.RemoveField("marked")
                local kept = {}
                for i = 1, #model do
                    if not model[i].marked then kept[#kept + 1] = model[i] end
                end
                model = kept
                Same("remove by field at step " .. step)
            elseif #model > 0 then
                local slot = rnd(#model)
                local row = { category = category }
                s.store[slot], model[slot] = row, row
                s.Database.RowPlaced(category)
            end
        end
        for _, category in ipairs(CATS) do
            s.Remove(category)
        end
        H.assertEq(#s.store, 0, "every category removed leaves nothing, run " .. run)
    end
end

local pass, fail, failures = H.runSuite("CategoryFloors", tests)
return { pass = pass, fail = fail, failures = failures }
