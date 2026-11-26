local _, ns = ...

-- A quest's item rewards as a page in the bar, as a boss's loot: the
-- item sources data's quest rewards read the other way (Forever, Era,
-- TBC; 2026-11-25). Each reward is EasyFind's item row (a click opens its
-- sources page) saying its slot and kind. Typing narrows the rows.
local QuestRewards = {}
ns.QuestRewards = QuestRewards

local Utils = ns.Utils
local ipairs, type = Utils.ipairs, Utils.type
local slower, sfind = Utils.slower, Utils.sfind

local def = { key = "questRewards", canonical = "rewards", token = "", label = "", nestedParent = true,
              categoryLookup = {}, bucketLookup = {} }
local entries, words, waiting = {}, {}, {}
local loads = CreateFrame("Frame")
local refreshPending = false
-- A name still out is asked for again this often, this many times.
local RECHECK_SECONDS, RECHECK_TRIES = 0.5, 20
local recheckRun = 0

-- Either call names it: a Forever item of its own was named by neither
-- when the page drew and by no load event after (rows read "Item #279874",
-- 2026-11-26), while its tooltip had it.
local function NameOf(id)
    local name = C_Item.GetItemNameByID(id)
    if (type(name) ~= "string" or name == "") and C_Item.GetItemInfo then name = C_Item.GetItemInfo(id) end
    return type(name) == "string" and name ~= "" and name or nil
end

-- "Head, Leather"; a reward that is no gear: its kind ("Consumable").
local function Kind(id)
    local read = C_Item and C_Item.GetItemInfoInstant
    if not read then return nil end
    local _, kind, sub, equipLoc = read(id)
    local slot = type(equipLoc) == "string" and equipLoc ~= "" and _G[equipLoc]
    if slot and type(sub) == "string" and sub ~= "" then return slot .. ", " .. sub end
    return slot or kind
end

-- Named by the game, or until it answers by the data's own name for it.
local function ItemRow(id, data)
    local name = NameOf(id)
    local shipped
    if not name then
        waiting[id] = true
        C_Item.RequestLoadItemDataByID(id)
        shipped = data.ItemName and data.ItemName(id) or nil
    end
    local shown = name or shipped or ""
    return { itemID = id, catalogItem = true, lookupRow = true, category = "Item", name = shown,
             nameLower = slower(shown), shippedName = shipped, quality = C_Item.GetItemQualityByID(id), noPin = true,
             sourceNote = Kind(id) }
end

-- The data is read in here, on the player's Shift, never at login.
function QuestRewards:Show(questID, title)
    local data = ns.RequestSourceData and ns.RequestSourceData() and ns.SourceData
    local ids = data and data.QuestRewards and data.QuestRewards(questID) or {}
    local rows = {}
    for id in pairs(waiting) do waiting[id] = nil end
    for i, id in ipairs(ids) do rows[i] = ItemRow(id, data) end
    def.questRewards = { questID = questID, rows = rows }
    QuestRewards.AwaitNames()
    def.token = "@" .. title
    def.label = title
    ns.Filters:ApplyQuickFilter(def, "")
end

local function Matches(row)
    if #words == 0 then return true end
    local note = row.sourceNote and slower(row.sourceNote)
    for w = 1, #words do
        if not (sfind(row.nameLower, words[w], 1, true) or (note and sfind(note, words[w], 1, true))) then
            return false
        end
    end
    return true
end

local function SetEntry(n, name, data, header)
    local e = entries[n] or {}
    entries[n] = e
    e.name, e.depth, e.isPathNode, e.isMatch, e.isPinned, e.isFlat, e.data = name, 0, false, not header, false, true, data
    e.isSectionHeader = header
    e.section, e.toggle, e.collapsed = nil, nil, nil
end

-- The heading, then each reward that matches; a quest with none says so.
function QuestRewards:ShowView(view, text)
    local page = view.questRewards
    if not page then return end
    for w = #words, 1, -1 do words[w] = nil end
    for word in slower(text or ""):gmatch("%S+") do words[#words + 1] = word end
    local heading = _G["QUEST_REWARDS"] or "Rewards"
    local n = 1
    SetEntry(1, #page.rows > 0 and heading or (heading .. ": " .. (_G["NONE"] or "None")), nil, true)
    for _, row in ipairs(page.rows) do
        if Matches(row) then
            n = n + 1
            SetEntry(n, row.name, row, false)
        end
    end
    for i = n + 1, #entries do entries[i] = nil end
    ns.Results:ShowHierarchicalResults(entries)
end

-- The rewards whose names are in by now: named, and the page drawn again
-- once the burst of answers settles.
local function Settle()
    local page, named = def.questRewards, false
    for id in pairs(waiting) do
        local name = NameOf(id)
        if name then
            waiting[id] = nil
            named = true
            for _, row in ipairs(page and page.rows or {}) do
                if row.itemID == id then row.name, row.nameLower, row.shippedName = name, slower(name), nil end
            end
        end
    end
    if next(waiting) == nil then
        loads:UnregisterEvent("ITEM_DATA_LOAD_RESULT")
        loads:UnregisterEvent("GET_ITEM_INFO_RECEIVED")
    end
    if not named or refreshPending then return end
    refreshPending = true
    C_Timer.After(0.3, function()
        refreshPending = false
        if ns.Filters:GetQuickFilter() == def and ns.Search then ns.Search:RefreshActiveSearch(true) end
    end)
end

-- Names still out: the load events, and a look of our own while the page
-- shows, since an event that says "not loaded" is the last one sent.
function QuestRewards.AwaitNames()
    if next(waiting) == nil then return end
    loads:RegisterEvent("ITEM_DATA_LOAD_RESULT")
    loads:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    recheckRun = recheckRun + 1
    local run, tries = recheckRun, 0
    local function Recheck()
        if run ~= recheckRun or next(waiting) == nil or ns.Filters:GetQuickFilter() ~= def then return end
        Settle()
        tries = tries + 1
        if tries < RECHECK_TRIES and next(waiting) ~= nil then Utils.SafeAfter(RECHECK_SECONDS, Recheck) end
    end
    Utils.SafeAfter(RECHECK_SECONDS, Recheck)
end

loads:SetScript("OnEvent", function(_, _, itemID)
    if waiting[itemID] then Settle() end
end)
