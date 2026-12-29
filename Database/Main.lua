local _, ns = ...

local Database = {}
ns.Database = Database

local Utils   = ns.Utils
local L       = ns.L
local SearchText = ns.SearchText
local ipairs, pairs = Utils.ipairs, Utils.pairs
local sfind, ssub = Utils.sfind, Utils.ssub
-- All index-side casing uses SearchText.Normalize so entry.nameLower and
-- entry.keywordsLower for non-English text actually lowercase (string.lower
-- skips bytes >= 0x80, leaving "Übermacht" partly uppercase). The search
-- pipeline uses the same Normalize on queries, so both sides agree.
local slower = SearchText.Normalize
local select, type, tostring = select, type, tostring
local wipe = wipe
local CreateFrame = CreateFrame
local GetTime = GetTime
local C_CurrencyInfo = C_CurrencyInfo
local C_Reputation = C_Reputation
local C_MountJournal = C_MountJournal
local C_ToyBox = C_ToyBox
local C_PetJournal = C_PetJournal
local C_EncounterJournal = C_EncounterJournal
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local band, lshift = bit.band, bit.lshift

local uiSearchData = {}
Database.uiSearchData = uiSearchData
local knownCurrencyIDs = {}

-- Module-wide shared empty keyword table. FlattenTree entries without
-- per-node keywords previously each got a fresh `{}`. Reference-sharing
-- one immutable empty table is safe because nothing tinserts into
-- entry.keywords on these entries (the search prefix index treats it
-- as a list-of-strings; an empty list yields no matches either way).
local EMPTY_KEYWORDS = {}

-- PackedCorpus conversion state and helpers, bundled into ONE container:
-- the main chunk hit Lua's 200-local limit when these were individual
-- file locals (same medicine as the 60-upvalue rule).
-- packedLive: category -> the saved blob its rows on show were built from.
local Corpora = { packedLive = {} }

-- rowsGen[category] changes whenever its rows do: the map search keeps an
-- extension's rows between queries until then (MapSearch/Search/Results.lua).
Database.rowsGen = {}

-- floors[category]: no row of it sits below this index (rows join at the
-- end). newFloor: the same for a category with no rows; nil = list unread.
Corpora.floors = {}

-- Rows from `first` up moved down; with no index, any row may have.
function Database.RowsMoved(first)
    local floors = Corpora.floors
    if not first then
        Corpora.newFloor = nil
        for category in pairs(floors) do floors[category] = nil end
        return
    end
    for category, floor in pairs(floors) do
        if floor > first then floors[category] = first end
    end
    if Corpora.newFloor and Corpora.newFloor > first then Corpora.newFloor = first end
end

-- A row of the category went into a slot that was there already.
function Database.RowPlaced(category)
    if category then Corpora.floors[category] = 1 end
end

local function RemoveEntriesByCategory(category)
    Corpora.packedLive[category] = nil
    Database.rowsGen[category] = (Database.rowsGen[category] or 0) + 1
    local before = #uiSearchData
    local floors, census = Corpora.floors, not Corpora.newFloor
    local from = census and 1 or floors[category] or Corpora.newFloor
    if from > before + 1 then from = before + 1 end
    local writeIdx, firstGone = from - 1, nil
    local index = ns.SearchIndex
    for i = from, before do
        local entry = uiSearchData[i]
        local held = entry.category
        if held ~= category then
            writeIdx = writeIdx + 1
            uiSearchData[writeIdx] = entry
            if census and held and not floors[held] then floors[held] = writeIdx end
        else
            firstGone = firstGone or i
            if index and index.NoteRemoved then index:NoteRemoved(entry) end
        end
    end
    for i = before, writeIdx + 1, -1 do
        uiSearchData[i] = nil
    end
    if census then
        Corpora.newFloor = writeIdx + 1
    elseif firstGone then
        Database.RowsMoved(firstGone)
    end
    floors[category] = writeIdx + 1
    if index and index.NoteCompacted then
        index:NoteCompacted(writeIdx, true)
    end
    -- Every populate calls this before adding, so its start is noted here
    -- (Database/Dynamic.lua): a first load only appends.
    if Database.NotePopulateStart then Database:NotePopulateStart(category, firstGone ~= nil) end
    -- Ref-keyed index: NoteRemoved (above, per dropped entry) already
    -- retired the removed entries from candidacy; no rebuild needed here.
end
-- For providers in other files (Search/Characters.lua).
Database.RemoveEntriesByCategory = RemoveEntriesByCategory

local function RemoveEntriesWithField(field)
    local before = #uiSearchData
    local writeIdx, firstGone = 0, nil
    for i = 1, before do
        local entry = uiSearchData[i]
        if not entry[field] then
            writeIdx = writeIdx + 1
            uiSearchData[writeIdx] = entry
        else
            firstGone = firstGone or i
            if ns.SearchIndex and ns.SearchIndex.NoteRemoved then ns.SearchIndex:NoteRemoved(entry) end
        end
    end
    for i = before, writeIdx + 1, -1 do
        uiSearchData[i] = nil
    end
    if firstGone then Database.RowsMoved(firstGone) end
    if ns.SearchIndex and ns.SearchIndex.NoteCompacted then
        ns.SearchIndex:NoteCompacted(writeIdx, true)
    end
end

function Database:_RemoveEntriesByCategory(category)
    RemoveEntriesByCategory(category)
end

local partialSearchRefreshPending = false
local lastPartialSearchRefreshMs = 0

function Database:SchedulePartialSearchRefresh(minIntervalMs)
    if partialSearchRefreshPending then return end

    local now = debugprofilestop and debugprofilestop() or 0
    minIntervalMs = minIntervalMs or 150
    local delay = 0
    if now > 0 and lastPartialSearchRefreshMs > 0 then
        local elapsed = now - lastPartialSearchRefreshMs
        if elapsed < minIntervalMs then
            delay = (minIntervalMs - elapsed) / 1000
        end
    end

    partialSearchRefreshPending = true
    local function run()
        partialSearchRefreshPending = false
        lastPartialSearchRefreshMs = debugprofilestop and debugprofilestop() or 0
        if Database.ResetSearchCache then Database:ResetSearchCache() end
        if ns.Search and ns.Search.RefreshActiveSearch then
            ns.Search:RefreshActiveSearch(true)
        end
    end

    if Utils.SafeAfter then
        Utils.SafeAfter(delay, run)
    else
        run()
    end
end

function Database:Initialize()
    self:BuildUIDatabase()
    -- The shipped rows, for their saved index segment (Database/Segments.lua).
    local staticRows = {}
    for i = 1, #uiSearchData do staticRows[i] = uiSearchData[i] end
    self.staticRows = staticRows
end

-- WoW has shipped three names/shapes for warband-shared currency; check all so
-- detection doesn't regress when Blizzard renames a field.
function Database:IsCurrencyAccountTransferable(currencyID)
    if not currencyID or not C_CurrencyInfo then return false end
    local fns = {
        C_CurrencyInfo.IsAccountTransferableCurrency,
        C_CurrencyInfo.IsAccountWideCurrency,
    }
    for i = 1, #fns do
        local fn = fns[i]
        if fn then
            local ok, val = pcall(fn, currencyID)
            if ok and val then return true end
        end
    end
    if C_CurrencyInfo.GetCurrencyInfo then
        local ok, info = pcall(C_CurrencyInfo.GetCurrencyInfo, currencyID)
        if ok and type(info) == "table" then
            if info.isAccountTransferable then return true end
            if info.isAccountWide then return true end
            if info.transferPercentage and info.transferPercentage > 0 then return true end
        end
    end
    return false
end

function Database:PopulateDynamicCurrencies()
    -- C_CurrencyInfo, or MoP Classic's currency list, in its fields.
    local Caps = ns.Caps
    if not ((C_CurrencyInfo and C_CurrencyInfo.GetCurrencyListSize) or _G["GetCurrencyListSize"]) then return false end
    if Caps.NumCurrencies() == 0 then
        -- Currency list not streamed yet (CURRENCY_DISPLAY_UPDATE pending):
        -- not-ready, and checked BEFORE the category wipe so a transient
        -- zero read cannot empty previously good entries mid-session.
        return false
    end

    RemoveEntriesByCategory("Currency")
    wipe(knownCurrencyIDs)

    local headersWeExpanded = {}
    for pass = 1, 50 do
        local size = Caps.NumCurrencies()
        local didExpand = false
        for i = 1, size do
            Utils.SliceCheckpoint()
            local info = Caps.CurrencyAt(i)
            if info and info.isHeader and not info.isHeaderExpanded then
                Caps.SetCurrencyHeaderExpanded(i, true)
                headersWeExpanded[info.name] = true
                didExpand = true
                break -- indices shift after expand, restart
            end
        end
        if not didExpand then break end
    end

    local size = Caps.NumCurrencies()
    local injected = 0

    local baseSteps = {
        { buttonFrame = "CharacterMicroButton" },
        { waitForFrame = "CharacterFrame", tabIndex = 3 },
    }

    local headerStack = {}

    local function pushHeader(name, depth)
        while #headerStack > 0 and headerStack[#headerStack].depth >= depth do
            headerStack[#headerStack] = nil
        end
        headerStack[#headerStack + 1] = { name = name, depth = depth }
    end

    -- A header's step and a header group's path are one table for every
    -- row under them.
    local headerStep, sharedPath = {}, {}
    local function buildHeaderSteps()
        local steps = {}
        for _, s in ipairs(baseSteps) do steps[#steps + 1] = s end
        for _, h in ipairs(headerStack) do
            local step = headerStep[h.name]
            if not step then
                step = { waitForFrame = "CharacterFrame", currencyHeader = h.name }
                headerStep[h.name] = step
            end
            steps[#steps + 1] = step
        end
        return steps
    end

    local function buildPath()
        local path = {_G["CHARACTER_BUTTON"] or "Character Info", _G["CURRENCY"] or "Currency"}
        for _, h in ipairs(headerStack) do
            path[#path + 1] = h.name .. L["UITREE_SUFFIX_CURRENCIES"]
        end
        return path
    end
    local function groupPath()
        local names = {}
        for i, h in ipairs(headerStack) do names[i] = h.name end
        local key = table.concat(names, "\1")
        local path = sharedPath[key]
        if not path then
            path = buildPath()
            sharedPath[key] = path
        end
        return path
    end

    local currencyIconMap = {}

    for i = 1, size do
        if i % 16 == 0 then Utils.SliceCheckpoint() end
        local info = Caps.CurrencyAt(i)
        if info then
            local depth = info.currencyListDepth or 0

            if info.currencyID and info.iconFileID then
                currencyIconMap[info.currencyID] = info.iconFileID
            end

            if info.isHeader then
                pushHeader(info.name, depth)

                local headerKey = "header_" .. slower(info.name)
                if not knownCurrencyIDs[headerKey] then
                    knownCurrencyIDs[headerKey] = true

                    local headerNameLower = slower(info.name)
                    local entry = {
                        name = info.name .. L["UITREE_SUFFIX_CURRENCIES"],
                        keywords = {headerNameLower, headerNameLower .. " currencies", headerNameLower .. " currency"},
                        category = "Currency",
                        buttonFrame = "CharacterMicroButton",
                        path = buildPath(),
                        steps = buildHeaderSteps(),
                    }
                    entry.path[#entry.path] = nil
                    entry.nameLower = slower(entry.name)
                    -- Its keywords are lowercase already: one table for both.
                    entry.keywordsLower = entry.keywords
                    uiSearchData[#uiSearchData + 1] = entry
                    injected = injected + 1
                end
            elseif info.currencyID and not knownCurrencyIDs[info.currencyID] then
                local currName = info.name
                local immediateHeader = headerStack[#headerStack]
                local immediateHeaderName = immediateHeader and immediateHeader.name or "Unknown"

                local currSteps = buildHeaderSteps()
                currSteps[#currSteps + 1] = { waitForFrame = "CharacterFrame", currencyID = info.currencyID }

                local words = {}
                local currNameLower = slower(currName)
                for word in currNameLower:gmatch("%S+") do
                    if #word > 2 then
                        words[#words + 1] = word
                    end
                end
                words[#words + 1] = slower(immediateHeaderName) .. " " .. currNameLower
                -- Expansion+currency compound queries ("midnight currencies",
                -- "mid curr"): the header word matches the compound keyword
                -- above; these tokens satisfy the currency word, so every
                -- currency of that expansion lists under the header's own
                -- nav entry (which outranks via the name tier).
                words[#words + 1] = "currency"
                words[#words + 1] = "currencies"
                local currencyGlobal = _G["CURRENCY"]
                if currencyGlobal and slower(currencyGlobal) ~= "currency" then
                    words[#words + 1] = slower(currencyGlobal)
                end

                local isAccountTransferable = Database:IsCurrencyAccountTransferable(info.currencyID)
                local entry = {
                    name = currName,
                    keywords = words,
                    category = "Currency",
                    buttonFrame = "CharacterMicroButton",
                    path = groupPath(),
                    steps = currSteps,
                    icon = info.iconFileID or nil,
                    currencyID = info.currencyID,
                    isAccountTransferable = isAccountTransferable,
                }
                entry.nameLower = slower(entry.name)
                -- Its keywords are lowercase already: one table for both.
                entry.keywordsLower = entry.keywords
                uiSearchData[#uiSearchData + 1] = entry
                knownCurrencyIDs[info.currencyID] = true
                injected = injected + 1
            end
        end
    end

    if injected > 0 then
        Utils.DebugPrint("Injected", injected, "dynamic currency entries")
    end

    -- Use rawget so lazy-hydrated entries (Boss, Statistic) aren't
    -- force-materialized just for an icon scan they can't satisfy:
    -- their steps never reference currencyIDs.
    for idx, item in ipairs(uiSearchData) do
        if idx % 256 == 0 then Utils.SliceCheckpoint() end
        local steps = rawget(item, "steps")
        if not item.icon and steps then
            for _, step in ipairs(steps) do
                if step.currencyID and currencyIconMap[step.currencyID] then
                    item.icon = currencyIconMap[step.currencyID]
                    break
                end
            end
        end
    end

    -- Collapse from deepest first (indices shift after each collapse).
    for pass = 1, 50 do
        local sz = Caps.NumCurrencies()
        local didCollapse = false
        for i = sz, 1, -1 do
            local info = Caps.CurrencyAt(i)
            if info and info.isHeader and info.isHeaderExpanded and headersWeExpanded[info.name] then
                Caps.SetCurrencyHeaderExpanded(i, false)
                headersWeExpanded[info.name] = nil
                didCollapse = true
                break -- indices shift, restart from end
            end
        end
        if not didCollapse then break end
    end

    -- Surface warband-transferable currencies the player has on OTHER characters.
    -- Without this, the "All Warband Transferable" filter only shows currencies
    -- the current character has touched.
    do
        local extraIDs
        if C_CurrencyInfo and C_CurrencyInfo.GetAccountCurrencyTypes then
            local ok, list = pcall(C_CurrencyInfo.GetAccountCurrencyTypes)
            if ok and type(list) == "table" then extraIDs = list end
        end
        if extraIDs then
            for _, cid in ipairs(extraIDs) do
                if not knownCurrencyIDs[cid]
                   and self:IsCurrencyAccountTransferable(cid) then
                    local fok, finfo = pcall(C_CurrencyInfo.GetCurrencyInfo, cid)
                    local cname = (fok and type(finfo) == "table" and finfo.name) or nil
                    if cname and cname ~= "" then
                        local cnameLower = slower(cname)
                        local kw = { cnameLower, "currency", "warband" }
                        local entry = {
                            name = cname,
                            keywords = kw,
                            category = "Currency",
                            buttonFrame = "CharacterMicroButton",
                            path = { _G["CHARACTER_BUTTON"] or "Character Info", _G["CURRENCY"] or "Currency" },
                            steps = {
                                { buttonFrame = "CharacterMicroButton" },
                                { waitForFrame = "CharacterFrame", tabIndex = 3 },
                                { waitForFrame = "CharacterFrame", currencyID = cid },
                            },
                            icon = (fok and finfo.iconFileID) or nil,
                            currencyID = cid,
                            isAccountTransferable = true,
                        }
                        entry.nameLower = cnameLower
                        entry.keywordsLower = { cnameLower, "currency", "warband" }
                        uiSearchData[#uiSearchData + 1] = entry
                        knownCurrencyIDs[cid] = true
                    end
                end
            end
        end
    end

    return true
end

-- The character window's skill list: the classic clients' globals, or
-- Forever's C_SkillInfo (a table a line, its Skills tab's own reader).
do
    local SkillLines = {}
    ns.SkillLines = SkillLines

    function SkillLines.Available()
        return (type(GetNumSkillLines) == "function" and type(GetSkillLineInfo) == "function")
            or (C_SkillInfo ~= nil and C_SkillInfo.GetNumSkillLines ~= nil and C_SkillInfo.GetSkillLineInfo ~= nil)
    end

    function SkillLines.Count()
        if type(GetNumSkillLines) == "function" then return GetNumSkillLines() or 0 end
        return C_SkillInfo and C_SkillInfo.GetNumSkillLines and C_SkillInfo.GetNumSkillLines() or 0
    end

    -- name, isHeader, isExpanded, rank, tempPoints, modifier, maxRank
    function SkillLines.Line(i)
        if type(GetSkillLineInfo) == "function" then
            local name, isHeader, isExpanded, rank, tempPoints, modifier, maxRank = GetSkillLineInfo(i)
            return name, isHeader, isExpanded, rank, tempPoints, modifier, maxRank
        end
        local info = C_SkillInfo.GetSkillLineInfo(i)
        if not info then return nil end
        return info.name, info.isHeader, not info.isCollapsed, info.rank, info.tempPoints, info.modifier, info.maxRank
    end

    function SkillLines.Expand(i)
        if type(ExpandSkillHeader) == "function" then return ExpandSkillHeader(i) end
        C_SkillInfo.ExpandSkillHeader(i)
    end

    function SkillLines.Collapse(i)
        if type(CollapseSkillHeader) == "function" then return CollapseSkillHeader(i) end
        C_SkillInfo.CollapseSkillHeader(i)
    end
end

-- The skill list's headings as the Skills filter's switches.
function Database.SkillHeadings()
    local SkillLines, out = ns.SkillLines, {}
    for i = 1, SkillLines.Available() and SkillLines.Count() or 0 do
        local name, isHeader = SkillLines.Line(i)
        if isHeader and name and name ~= "" then out[#out + 1] = { key = name, label = name } end
    end
    return out
end

-- The character window's Skills tab (classic clients, Forever): one entry per skill.
function Database:PopulateDynamicSkills()
    local SkillLines = ns.SkillLines
    if not SkillLines.Available() then return false end
    if SkillLines.Count() == 0 then return false end

    RemoveEntriesByCategory("Skill")

    -- Skills under a folded header are not listed: unfold, read, fold back.
    local folded
    for i = SkillLines.Count(), 1, -1 do
        local headerName, isHeader, isExpanded = SkillLines.Line(i)
        if isHeader and not isExpanded then
            folded = folded or {}
            folded[headerName] = true
            ns.skillHeadersToggledAt = GetTime()
            SkillLines.Expand(i)
        end
    end

    local characterLabel = _G["CHARACTER_BUTTON"] or "Character Info"
    local skillsLabel = _G["SKILLS"] or "Skills"
    local header, headerLower
    -- Forever's list gives each profession twice in a row (2026-11-26): one row a heading's skill.
    local listed = {}
    for i = 1, SkillLines.Count() do
        local skillName, isHeader, _, rank, tempPoints, modifier, maxRank = SkillLines.Line(i)
        if isHeader then
            header, headerLower = skillName, slower(skillName or "")
            listed = {}
        elseif skillName and skillName ~= "" and not listed[skillName] then
            listed[skillName] = true
            local nameLower = slower(skillName)
            local keywords = { nameLower, "skill", headerLower }
            uiSearchData[#uiSearchData + 1] = {
                name = skillName,
                nameLower = nameLower,
                keywords = keywords,
                keywordsLower = keywords,
                category = "Skill",
                buttonFrame = "CharacterMicroButton",
                path = { characterLabel, skillsLabel, header },
                skillLine = skillName,
                skillHeader = header,
                -- The Skills tab's count: temporary points included.
                skillRank = rank and (rank + (tempPoints or 0)),
                skillMaxRank = maxRank,
                skillModifier = modifier,
                steps = {
                    { buttonFrame = "CharacterMicroButton" },
                    { waitForFrame = "CharacterFrame", tabFrame = "SkillsFrame" },
                    { waitForFrame = "CharacterFrame", skillLine = skillName, skillHeader = header },
                },
            }
        end
    end

    if folded then
        for i = SkillLines.Count(), 1, -1 do
            local headerName, isHeader, isExpanded = SkillLines.Line(i)
            if isHeader and isExpanded and folded[headerName] then SkillLines.Collapse(i) end
        end
    end
    return true
end

function Database:PopulateDynamicReputations()
    -- C_Reputation, or the classic clients' faction list, in its fields.
    local Caps = ns.Caps
    if not ((C_Reputation and C_Reputation.GetNumFactions) or _G["GetNumFactions"]) then return false end
    local liveFactions = Caps.NumFactions()
    if not liveFactions or liveFactions == 0 then
        -- Faction list not streamed yet (UPDATE_FACTION pending): not-ready,
        -- and checked BEFORE the category wipe so a transient zero read
        -- cannot empty previously good entries mid-session.
        return false
    end

    RemoveEntriesByCategory("Reputation")

    local headersWeExpanded = {}
    for pass = 1, 50 do
        local numFactions = Caps.NumFactions()
        local didExpand = false
        for i = 1, numFactions do
            Utils.SliceCheckpoint()
            local factionData = Caps.FactionAt(i)
            if factionData and factionData.isHeader then
                local isCollapsed = false
                if factionData.isHeaderExpanded ~= nil then
                    isCollapsed = not factionData.isHeaderExpanded
                elseif factionData.isCollapsed ~= nil then
                    isCollapsed = factionData.isCollapsed
                end

                if isCollapsed then
                    Caps.SetFactionHeaderExpanded(i, true)
                    headersWeExpanded[factionData.name] = true
                    didExpand = true
                    break -- indices shift after expand, restart
                end
            end
        end
        if not didExpand then break end
    end

    local numFactions = Caps.NumFactions()
    local injected = 0

    local baseSteps = {
        { buttonFrame = "CharacterMicroButton" },
        { waitForFrame = "CharacterFrame", tabIndex = 2 },
    }

    local currentExpansion
    local currentFactionGroup

    -- Per-(expansion, group) MT cache. All factions sharing the same
    -- expansion+group inherit category/buttonFrame/path/header-step-prefix
    -- via __index. Only `name`/`nameLower`/`keywords`/`keywordsLower`/
    -- `factionID`/`factionSide`/`hasRepBar` plus the trailing factionID
    -- step are per-entry; the leading nav steps live on the proto's
    -- `steps` field.
    local repMTByKey = {}
    local function getRepMT()
        local key = (currentExpansion or "") .. "\31" .. (currentFactionGroup or "")
        local cached = repMTByKey[key]
        if cached then return cached end

        local steps = {}
        for _, s in ipairs(baseSteps) do steps[#steps + 1] = s end
        if currentExpansion then
            steps[#steps + 1] = { waitForFrame = "CharacterFrame", factionHeader = currentExpansion }
        end
        if currentFactionGroup then
            steps[#steps + 1] = { waitForFrame = "CharacterFrame", factionHeader = currentFactionGroup }
        end

        local path = { _G["CHARACTER_BUTTON"] or "Character Info", _G["REPUTATION"] or "Reputation" }
        if currentExpansion then path[#path + 1] = currentExpansion end
        if currentFactionGroup then path[#path + 1] = currentFactionGroup end

        local prefixLen = #steps
        local proto = {
            category    = "Reputation",
            buttonFrame = "CharacterMicroButton",
            path        = path,
        }
        local mt = {
            __index = function(t, k)
                if k == "steps" then
                    local v = {}
                    for i = 1, prefixLen do v[i] = steps[i] end
                    v[prefixLen + 1] = {
                        waitForFrame = "CharacterFrame",
                        factionID = t.factionID,
                    }
                    rawset(t, "steps", v)
                    return v
                end
                return proto[k]
            end,
            __index_proto = proto,
        }
        repMTByKey[key] = mt
        return mt
    end

    local ALLIANCE_HEADER = (FACTION_ALLIANCE or "Alliance"):lower()
    local HORDE_HEADER    = (FACTION_HORDE    or "Horde"):lower()

    local function injectFaction(factionData)
        local isDiscovered = factionData.listed or (factionData.currentStanding and factionData.currentStanding > 0) or
                             (factionData.isWatched == true)
        if not isDiscovered then return end

        local keywords = {}
        local factionNameLower = slower(factionData.name)
        for word in factionNameLower:gmatch("%S+") do
            if #word > 2 then
                keywords[#keywords + 1] = word
            end
        end
        keywords[#keywords + 1] = factionNameLower

        local factionSide
        if currentFactionGroup then
            local groupLower = slower(currentFactionGroup)
            if groupLower == ALLIANCE_HEADER then
                factionSide = "alliance"
            elseif groupLower == HORDE_HEADER then
                factionSide = "horde"
            end
        end

        uiSearchData[#uiSearchData + 1] = setmetatable({
            name           = factionData.name,
            nameLower      = factionNameLower,
            keywords       = keywords,
            factionID      = factionData.factionID,
            factionSide    = factionSide,
            hasRepBar      = not factionData.isHeader or factionData.isHeaderWithRep,
        }, getRepMT())
        injected = injected + 1
    end

    for i = 1, numFactions do
        Utils.SliceCheckpoint()
        local factionData = Caps.FactionAt(i)
        if factionData and factionData.name then
            if factionData.isHeader then
                if not factionData.isChild then
                    currentExpansion = factionData.name
                    currentFactionGroup = nil
                else
                    currentFactionGroup = nil
                    if factionData.factionID and factionData.factionID > 0 then
                        injectFaction(factionData)
                    end
                    currentFactionGroup = factionData.name
                end
            elseif factionData.factionID then
                injectFaction(factionData)
            end
        end
    end

    if injected > 0 then
        Utils.DebugPrint("Injected", injected, "dynamic reputation entries")
    end

    for pass = 1, 50 do
        local numFactionsPost = Caps.NumFactions()
        local didCollapse = false
        for i = numFactionsPost, 1, -1 do
            local factionData = Caps.FactionAt(i)
            if factionData and factionData.isHeader and headersWeExpanded[factionData.name] then
                local isExpanded = false
                if factionData.isHeaderExpanded ~= nil then
                    isExpanded = factionData.isHeaderExpanded
                elseif factionData.isCollapsed ~= nil then
                    isExpanded = not factionData.isCollapsed
                end

                if isExpanded then
                    Caps.SetFactionHeaderExpanded(i, false)
                    headersWeExpanded[factionData.name] = nil
                    didCollapse = true
                    break -- indices shift, restart from end
                end
            end
        end
        if not didCollapse then break end
    end
    return true
end

local MOUNT_PROTO = {
    keywords     = {"mount", "ride"},
    keywordsLower = {"mount", "ride"},
    category     = "Mount",
    path         = {},
    steps        = {},
}

-- mountTypeID is static per mount and read only by the type filter. Memoized so
-- a repopulate never re-walks the extra API per mount; only ever fetched when a
-- mount-type filter is actually active (see PopulateDynamicMounts).
local mountTypeCache = {}
local mountCacheHydrated = false

-- Lazy mount-type resolver shared by the walk and the cache hydrate. The extra
-- API is only needed when a mount-type filter is active; the result is static
-- per mount, so it is memoized and never re-fetched.
local function ResolveMountTypeID(mountID, typeFilterActive)
    if not typeFilterActive then return nil end
    local GetExtra = C_MountJournal and C_MountJournal.GetMountInfoExtraByID
    if not GetExtra then return nil end
    local cached = mountTypeCache[mountID]
    if cached == nil then
        cached = select(5, GetExtra(mountID)) or false
        mountTypeCache[mountID] = cached
    end
    return cached or nil
end

local HOUSING_PROTO = {
    keywords      = {"housing", "decor", "decoration", "furniture"},
    keywordsLower = {"housing", "decor", "decoration", "furniture"},
    category      = "Housing",
    path          = {},
    steps         = {},
}
-- Catalog "room shell" entries (Enum.HousingCatalogEntryType.Room) are owned but
-- not placeable from the decor catalog, so a result for one has nothing to open
-- to. Flagged per entry so the housing flyout's Room toggle can hide them.
local HOUSING_ROOM_TYPE = (Enum and Enum.HousingCatalogEntryType and Enum.HousingCatalogEntryType.Room) or 2

local MOUNT_TYPE_GROUND_ONLY = 230
local MOUNT_TYPE_AMPHIBIOUS = 231
local MOUNT_TYPE_AQUATIC = 254
local MOUNT_TYPE_RIDE_ALONG = 412

local function MountTypePassesFilters(mountTypeID, db)
    if not mountTypeID then return true end
    local ground = not db or db.mountTypeGround ~= false
    local flying = not db or db.mountTypeFlying ~= false
    local aquatic = not db or db.mountTypeAquatic ~= false
    local rideAlong = not db or db.mountTypeRideAlong ~= false

    if mountTypeID == MOUNT_TYPE_GROUND_ONLY then return ground end
    if mountTypeID == MOUNT_TYPE_AMPHIBIOUS then return ground or aquatic end
    if mountTypeID == MOUNT_TYPE_AQUATIC then return aquatic end
    if mountTypeID == MOUNT_TYPE_RIDE_ALONG then return rideAlong end
    return flying
end

function Database:MountPassesSearchFilters(data)
    if not data or not data.mountID then return false end
    local db = EasyFind and EasyFind.db
    if not db then return true end

    if data.isCollected then
        if db.mountFilterCollected == false then return false end
    elseif db.mountFilterNotCollected == false then
        return false
    end

    local unusableOnThisChar = data.shouldHideOnChar or (data.isCollected and data.isUsable == false)
    if unusableOnThisChar and not db.mountFilterUnusable then return false end
    if not MountTypePassesFilters(data.mountTypeID, db) then return false end

    local sourceFilters = db.mountSourceFilters
    local sourceType = data.mountSourceType
    if sourceType and type(sourceFilters) == "table" and sourceFilters[sourceType] == false then
        return false
    end

    return true
end

local TOY_PROTO = {
    keywords     = {"toy", "fun"},
    keywordsLower = {"toy", "fun"},
    category     = "Toy",
    path         = {},
    steps        = {},
}
local TOY_MT = { __index = TOY_PROTO }

local PET_PROTO = {
    keywords     = {"pet", "companion", "battle pet"},
    keywordsLower = {"pet", "companion", "battle pet"},
    category     = "Pet",
    path         = {},
    steps        = {},
}
local PET_MT = { __index = PET_PROTO }

local OUTFIT_PROTO = {
    keywords     = {"outfit", "appearance"},
    keywordsLower = {"outfit", "appearance"},
    category     = "Outfit",
    path         = {},
    steps        = {},
}
local OUTFIT_MT = { __index = OUTFIT_PROTO }

local HEIRLOOM_PROTO = {
    keywords     = {"heirloom"},
    keywordsLower = {"heirloom"},
    category     = "Heirloom",
    path         = {},
    steps        = {},
}
local HEIRLOOM_MT = { __index = HEIRLOOM_PROTO }

local LOOT_PROTO = {
    category    = "Loot",
    path        = {},
    steps       = {},
    lootEntry   = true, -- use loot-specific scoring (toggle-aware keyword matching)
    -- Click/drag links it; the action runs on the row's mouse-up. Every lookup
    -- row must carry this or SelectResult dismisses it on the press instead.
    lookupRow   = true,
}

-- Per-encounter MT cache. Every loot drop from the same encounter
-- shares `encounterID`, `instanceID`, `lootSourceName`, `lootInstanceName`,
-- `lootSourceType` plus all the LOOT_PROTO statics. With ~50 unique
-- encounters across ~138 loot entries, hoisting these 5 fields onto a
-- shared proto removes them from per-entry storage.
local lootEncounterMTCache = {}
local function GetLootEncounterMT(encID, instID, encName, instName, isRaid)
    -- A dungeon's trash drops share one, by the dungeon.
    local key = encID or ("trash" .. tostring(instID))
    local cached = lootEncounterMTCache[key]
    if cached then return cached end
    local proto = {
        category         = "Loot",
        path             = LOOT_PROTO.path,
        steps            = LOOT_PROTO.steps,
        lootEntry        = true,
        -- This proto COPIES from LOOT_PROTO rather than inheriting it, so any
        -- field added there must be repeated here or real loot rows never see
        -- it. lookupRow drives click/drag-to-link.
        lookupRow        = true,
        encounterID      = encID,
        instanceID       = instID,
        lootSourceName   = encName,
        lootInstanceName = instName,
        lootSourceType   = isRaid and "Raid" or "Dungeon",
    }
    local mt = { __index = proto }
    lootEncounterMTCache[key] = mt
    return mt
end

local TRANSMOG_SET_PROTO = {
    category = "Appearance Set",
    path     = {},
    steps    = {},
}

local APPEARANCE_ITEM_PROTO = {
    category = "Appearance",
    path     = {},
    steps    = {},
}
local APPEARANCE_ITEM_MT = { __index = APPEARANCE_ITEM_PROTO }

local TITLE_PROTO = {
    keywords     = {"title"},
    keywordsLower = {"title"},
    category     = "Title",
    path         = {},
    steps        = {},
}
local TITLE_MT = { __index = TITLE_PROTO }

local GEAR_SET_PROTO = {
    keywords     = {"gear", "set", "equipment", "equip", "loadout"},
    keywordsLower = {"gear", "set", "equipment", "equip", "loadout"},
    category     = "Gear Set",
    path         = {},
    steps        = {},
}
local GEAR_SET_MT = { __index = GEAR_SET_PROTO }


local SLOT_KEYWORDS = {
    INVTYPE_HEAD            = {"helm", "helmet", "head"},
    INVTYPE_NECK            = {"neck", "necklace", "amulet"},
    INVTYPE_SHOULDER        = {"shoulder", "shoulders", "pauldrons"},
    INVTYPE_CHEST           = {"chest", "chestpiece"},
    INVTYPE_ROBE            = {"chest", "robe", "chestpiece"},
    INVTYPE_WAIST           = {"waist", "belt"},
    INVTYPE_LEGS            = {"legs", "leggings", "pants"},
    INVTYPE_FEET            = {"feet", "boots"},
    INVTYPE_WRIST           = {"wrist", "bracers"},
    INVTYPE_HAND            = {"hands", "gloves", "gauntlets"},
    INVTYPE_FINGER          = {"ring", "finger"},
    INVTYPE_TRINKET         = {"trinket"},
    INVTYPE_CLOAK           = {"cloak", "back", "cape"},
    INVTYPE_WEAPON          = {"weapon", "one hand"},
    INVTYPE_WEAPONMAINHAND  = {"weapon", "main hand"},
    INVTYPE_WEAPONOFFHAND   = {"weapon", "off hand", "offhand"},
    INVTYPE_2HWEAPON        = {"weapon", "two hand", "2h"},
    INVTYPE_SHIELD          = {"shield", "off hand"},
    INVTYPE_RANGED          = {"ranged", "weapon"},
    INVTYPE_RANGEDRIGHT     = {"ranged", "weapon", "wand"},
    INVTYPE_HOLDABLE        = {"off hand", "held"},
}

-- Weapon types by weapon subclass id, so "@loot sword" finds swords. On a
-- non-English client the item's own subtype name adds its words too.
Database.WEAPON_KEYWORDS = {
    [0] = {"axe", "axes"}, [1] = {"axe", "axes"},
    [2] = {"bow", "bows"}, [3] = {"gun", "guns"},
    [4] = {"mace", "maces"}, [5] = {"mace", "maces"},
    [6] = {"polearm", "polearms"},
    [7] = {"sword", "swords"}, [8] = {"sword", "swords"},
    [9] = {"warglaive", "warglaives", "glaive", "glaives"},
    [10] = {"staff", "staves"},
    [13] = {"fist", "fists"},
    [15] = {"dagger", "daggers"},
    [16] = {"thrown"},
    [17] = {"spear", "spears"},
    [18] = {"crossbow", "crossbows"},
    [19] = {"wand", "wands"},
}

local STAT_KEYWORD_MAP = {
    ITEM_MOD_CRIT_RATING_SHORT    = {"crit", "critical strike"},
    ITEM_MOD_HASTE_RATING_SHORT   = {"haste"},
    ITEM_MOD_MASTERY_RATING_SHORT = {"mastery"},
    ITEM_MOD_VERSATILITY          = {"vers", "versatility"},
    ITEM_MOD_INTELLECT_SHORT      = {"int", "intellect"},
    ITEM_MOD_AGILITY_SHORT        = {"agi", "agility"},
    ITEM_MOD_STRENGTH_SHORT       = {"str", "strength"},
}

-- Bump when STAT_KEYWORD_MAP or the enrichment logic changes so the persisted
-- lootStatCache rebuilds (v2 clears entries cemented empty by incomplete reads).
ns.LOOT_STAT_CACHE_VER = 2

-- Shared tokenizer for the lazy search-word vocabularies below: splits a
-- phrase into words, dedupes into the lookup, optionally collecting a list.
local function AddLookupWords(lookup, phrase, list)
    for part in phrase:gmatch("%S+") do
        if not lookup[part] then
            lookup[part] = true
            if list then list[#list + 1] = part end
        end
    end
end

local slotSearchWordLookup, slotSearchWordList
local function IsLootSlotSearchWord(word)
    if not slotSearchWordLookup then
        slotSearchWordLookup = {}
        slotSearchWordList = {}
        for _, words in pairs(SLOT_KEYWORDS) do
            for i = 1, #words do
                AddLookupWords(slotSearchWordLookup, words[i], slotSearchWordList)
            end
        end
        for _, words in pairs(Database.WEAPON_KEYWORDS) do
            for i = 1, #words do
                AddLookupWords(slotSearchWordLookup, words[i], slotSearchWordList)
            end
        end
    end
    if slotSearchWordLookup[word] then return true end
    -- The loot scorer accepts a query word that is a PREFIX of a slot keyword
    -- ("boot" scores against "boots"), so gear-context detection must too, or
    -- "haste boot" is vetoed while "haste boots" matches. 1-char words stay
    -- out to avoid mid-type context flicker.
    if #word < 2 then return false end
    for i = 1, #slotSearchWordList do
        if sfind(slotSearchWordList[i], word, 1, true) == 1 then return true end
    end
    return false
end

function Database:IsLootSlotSearchWord(word)
    return IsLootSlotSearchWord(word)
end

local lockGen = 0
local function BumpLockGen()
    lockGen = lockGen + 1
end

local GetAvailableLFGCategories = C_LFGList and C_LFGList.GetAvailableCategories
local lfgAvailableCategories

function Database:InvalidateLFGAvailability()
    lfgAvailableCategories = nil
    BumpLockGen()
end

-- Level-gated LFG categories (rated arenas on a low-level character) are
-- absent from C_LFGList.GetAvailableCategories(), so guides into them
-- dead-end. Fail open while the list is empty (early login) so nothing is
-- wrongly locked before the API is ready.
local function IsLFGCategoryLocked(categoryID)
    if not GetAvailableLFGCategories then return false end
    if not lfgAvailableCategories then
        local categories = GetAvailableLFGCategories()
        if not categories or #categories == 0 then return false end
        lfgAvailableCategories = {}
        for i = 1, #categories do lfgAvailableCategories[categories[i]] = true end
    end
    return not lfgAvailableCategories[categoryID]
end

function Database:IsLFGCategoryLocked(categoryID)
    return IsLFGCategoryLocked(categoryID)
end

-- Lockedness is fully generic: the guide's own step probe reports targets it
-- can observe right now (existing-but-disabled buttons, categories absent
-- from a populated list), and a per-character learned set remembers step
-- signatures whose execution dead-ended, so entries behind a UI the client
-- has not loaded this session still gray after one failed attempt. Learned
-- locks clear on level-up, the main unlock vector. No per-feature rules.
local STEP_TARGET_KEYS = {
    "lfgCategoryID", "pvpSideTabIndex", "sideTabIndex", "tabIndex",
    "searchButtonText", "sidebarButtonFrame", "currencyID", "factionID",
    "achievementID", "statisticID",
}

-- Steps are static, shared table objects (FlattenTree reuses parent step
-- arrays across entries), so signatures and lock verdicts memoize on the step
-- itself. lockGen bumps whenever lock state can actually change; between
-- bumps a probe costs one field compare per step instead of a finder walk
-- per visible row per keystroke (the bench log caught that as a 40% warm
-- regression).
local function StepSignature(step)
    local sig = step._efSig
    if sig == nil then
        sig = false
        for i = 1, #STEP_TARGET_KEYS do
            local key = STEP_TARGET_KEYS[i]
            local value = step[key]
            if value ~= nil then
                sig = key .. ":" .. tostring(value)
                break
            end
        end
        step._efSig = sig
    end
    if sig then return sig end
    return nil
end

local function CharKey()
    return ns.CurrentCharacterKey()
end

local function LearnedLocks()
    local db = EasyFind and EasyFind.db
    if not db then return nil end
    db.learnedStepLocks = db.learnedStepLocks or {}
    local key = CharKey()
    db.learnedStepLocks[key] = db.learnedStepLocks[key] or {}
    return db.learnedStepLocks[key]
end

function Database:LearnStepLock(step)
    local sig = StepSignature(step)
    if not sig then return end
    local locks = LearnedLocks()
    if locks then locks[sig] = true end
    BumpLockGen()
end

function Database:OnPlayerLevelUp()
    lfgAvailableCategories = nil
    local db = EasyFind and EasyFind.db
    if db and db.learnedStepLocks then
        db.learnedStepLocks[CharKey()] = nil
    end
    BumpLockGen()
end

function Database:IsStepLocked(step)
    if step._efLockGen == lockGen then
        return step._efLockState
    end
    step._efLockGen = lockGen
    local locked = false
    local highlight = ns.Highlight
    if highlight and highlight.GetStepLockState
       and highlight:GetStepLockState(step) == "locked" then
        locked = true
    else
        local sig = StepSignature(step)
        if sig then
            local locks = LearnedLocks()
            locked = (locks and locks[sig]) == true
        end
    end
    step._efLockState = locked
    return locked
end

---Reason a result cannot be navigated on this character, or nil when it can.
---Resolved at render time for visible rows only, so cost is O(visible rows).
function Database:GetEntryLockedReason(entry)
    local steps = entry.steps
    if not steps then return nil end
    for i = 1, #steps do
        if self:IsStepLocked(steps[i]) then
            return L["TOOLTIP_RESULT_LOCKED"]
        end
    end
    return nil
end
-- v2: slot keywords rebuilt with the journal filterType fallback; older caches
-- carry entries with missing/stale lootSlotKw and must re-scan.
-- v3: amnesty for caches poisoned by cold-journal scans. The journal fills
-- from the server asynchronously; scans used to mark specs as fully scanned
-- even when encounters returned no data yet, permanently sticking an empty
-- or partial cache. Discarding forces one clean re-scan under the fixed
-- scan (which now waits for EJ_LOOT_DATA_RECIEVED and refuses to mark
-- specs complete on unresolved reads).
ns.LOOT_ITEM_CACHE_VER = 7 -- 7: TBC's heroic loot apart from its normal
ns.BOSS_CACHE_VER = 4 -- 3: rows packed into one string instead of per-row tables; 4: a boss's display id
ns.STATISTIC_CACHE_VER = 3 -- 3: path/chain once per category; rows packed into one string
ns.MOUNT_CACHE_VER = 2 -- 2: rows packed into one string instead of per-row tables
ns.HOUSING_CACHE_VER = 3 -- 3: isRoom for the Room filter; rows packed into one string
ns.TMOG_SET_CACHE_VER = 1 -- 1: base-set rows packed into one string; icons resolve lazily
-- Title -> source achievement. Deliberately separate from the achievement
-- index: that index is large and has needed careful rebuilds before, while
-- this is one packed string of ~500 id pairs. Account-wide, since achievement
-- rewards do not vary per character.
-- 2: reward text is "Title: <name>", so v1's bare compare matched almost
-- nothing and cached a near-empty map.
-- 3: also parse multi-title ("Titles: A and B") and gendered ("A/B") rewards.
-- 4: walk superseded achievements (GetPreviousAchievement) -- a series only
-- lists its current tier, hiding earlier ones that granted a title.
ns.TITLE_SOURCE_CACHE_VER = 4
-- Bank contents, keyed by character. Unlike every other provider this data
-- cannot be queried on demand: the client only reports bank slots while a
-- bank is open, and never reports another character's at all. So the bank is
-- scanned whenever one is open and the result persisted, which is also what
-- makes the interesting search possible ("which alt is holding my flasks").
-- Rows are per-character packed strings so one character rescanning does not
-- rewrite the others.
ns.BANK_CACHE_VER = 1
-- Bag contents, keyed by character. The logged-in character's bags are always
-- read live; this exists so the OTHER characters' bags are searchable, which
-- is the same problem the bank cache solves and uses the same row layout.
ns.BAG_CACHE_VER = 1

local heavySearchWordLookup
local function AddHeavySearchWord(word)
    if not word or word == "" then return end
    word = slower(word)
    heavySearchWordLookup[word] = true
    if #word > 2 and ssub(word, #word, #word) ~= "s" then
        heavySearchWordLookup[word .. "s"] = true
    end
end

local function AddHeavySearchWords(words)
    for i = 1, #words do
        for word in words[i]:gmatch("%S+") do
            AddHeavySearchWord(word)
        end
    end
end

local function GetHeavySearchWordLookup()
    if heavySearchWordLookup then return heavySearchWordLookup end
    heavySearchWordLookup = {}
    AddHeavySearchWords({
        "loot", "item", "gear", "armor", "boss", "bosses",
        "dungeon", "raid", "weapon",
    })
    for equipLoc, words in pairs(SLOT_KEYWORDS) do
        AddHeavySearchWord(_G[equipLoc])
        AddHeavySearchWords(words)
    end
    for statKey, words in pairs(STAT_KEYWORD_MAP) do
        AddHeavySearchWord(_G[statKey])
        AddHeavySearchWords(words)
    end
    Database.AddGearAndInstanceSearchWords(AddHeavySearchWord)
    return heavySearchWordLookup
end

local statSearchWordLookup
local function IsLootStatSearchWord(word)
    if not statSearchWordLookup then
        statSearchWordLookup = {}
        for statKey, words in pairs(STAT_KEYWORD_MAP) do
            local label = _G[statKey]
            if label then
                AddLookupWords(statSearchWordLookup, slower(label))
            end
            for i = 1, #words do
                AddLookupWords(statSearchWordLookup, words[i])
            end
        end
    end
    return statSearchWordLookup[word] or false
end

function Database:IsLootStatSearchWord(word)
    return IsLootStatSearchWord(word)
end

function Database:QueryNeedsHeavySearchData(text)
    if not text then return false end
    local lookup = GetHeavySearchWordLookup()
    local query = slower(text)
    if self.NormalizeSearchQuery then
        query = self:NormalizeSearchQuery(query)
    end
    for word in query:gmatch("%S+") do
        word = word:gsub("^%p+", ""):gsub("%p+$", "")
        if lookup[word] then return true end
    end
    return false
end

local SLOT_DISPLAY = {
    INVTYPE_HEAD = "Head", INVTYPE_NECK = "Neck", INVTYPE_SHOULDER = "Shoulder",
    INVTYPE_CHEST = "Chest", INVTYPE_ROBE = "Chest", INVTYPE_WAIST = "Waist",
    INVTYPE_LEGS = "Legs", INVTYPE_FEET = "Feet", INVTYPE_WRIST = "Wrist",
    INVTYPE_HAND = "Hands", INVTYPE_FINGER = "Ring", INVTYPE_TRINKET = "Trinket",
    INVTYPE_CLOAK = "Cloak", INVTYPE_WEAPON = "Weapon", INVTYPE_WEAPONMAINHAND = "Main Hand",
    INVTYPE_WEAPONOFFHAND = "Off Hand", INVTYPE_2HWEAPON = "Two-Hand",
    INVTYPE_SHIELD = "Shield", INVTYPE_RANGED = "Ranged", INVTYPE_RANGEDRIGHT = "Ranged",
    INVTYPE_HOLDABLE = "Off Hand",
}

-- The journal's own slot classification (EncounterJournalItemInfo.filterType)
-- mapped to the INVTYPE keys SLOT_KEYWORDS/SLOT_DISPLAY use. Fallback for loot
-- whose GetItemInfoInstant equipLoc is empty (tier tokens and other non-equip
-- items the journal still files under a slot) so they stay findable by slot word.
local FILTER_TO_INVTYPE = {}
do
    local slotFilter = Enum and Enum.ItemSlotFilterType
    if slotFilter then
        local byName = {
            Head = "INVTYPE_HEAD", Neck = "INVTYPE_NECK", Shoulder = "INVTYPE_SHOULDER",
            Cloak = "INVTYPE_CLOAK", Chest = "INVTYPE_CHEST", Wrist = "INVTYPE_WRIST",
            Hand = "INVTYPE_HAND", Waist = "INVTYPE_WAIST", Legs = "INVTYPE_LEGS",
            Feet = "INVTYPE_FEET", MainHand = "INVTYPE_WEAPONMAINHAND",
            OffHand = "INVTYPE_WEAPONOFFHAND", Finger = "INVTYPE_FINGER",
            Trinket = "INVTYPE_TRINKET",
        }
        for enumName, invType in pairs(byName) do
            local enumValue = slotFilter[enumName]
            if enumValue then FILTER_TO_INVTYPE[enumValue] = invType end
        end
    end
end

-- C_EncounterJournal functions may not exist until EncounterJournal_LoadUI(),
-- so resolve at call time. Prefer the C_ namespace over stale EJ_* globals.
local function EJ(name)
    return (C_EncounterJournal and C_EncounterJournal[name]) or _G["EJ_" .. name]
end

local lootEntries = {}
local lootScanGeneration = 0
local bossScanGeneration = 0
local lootItemCache = {}
Database._lootItemCache = lootItemCache
local lootSpecsScanned = {}
-- Journal loot data arrives from the server per encounter; the permanent
-- listener flags the active scan so its state machine re-reads a cell it
-- was holding on instead of misreading "not loaded yet" as "no loot".
local lootEventFrame
local activeLootScan
local lootItemCacheHydrated = false
local lootSearchDataHydrated = false
local bossCacheHydrated = false
local statisticCacheHydrated = false

local function CopyArray(src)
    local out = {}
    if type(src) ~= "table" then return out end
    for i = 1, #src do out[i] = src[i] end
    return out
end

-- itemID is carried as a field so the map collapses to a packed array.
local LOOT_ROW_SPEC = {
    { "itemID" }, { "name" }, { "icon" },
    { "lootSlotKw", "list" }, { "lootSourceKw", "list" }, { "lootStatKw", "list" },
    { "lootItemLinks", "map" }, { "lootSlotName" },
    { "_cachedSpecs", "list" }, { "_cachedDiffs", "list" }, { "_statsEnriched" },
    { "encounterID" }, { "instanceID" },
    { "lootSourceName" }, { "lootInstanceName" }, { "lootSourceType" },
}

-- The per-encounter fields the old per-encounter metatables carried are all
-- IN the row spec, so corpus stubs only need the static shared proto; the
-- encounter data hydrates from the blob like any other field.
-- LOOT_CORPUS_PROTO is built lazily: LOOT_PROTO is declared above but its
-- path/steps tables must be shared by reference, not re-created.
Corpora.LOOT_COMPUTED = {
    -- Empty maps round-trip through the pack as nil; consumers index the
    -- links table unconditionally.
    lootItemLinks = function() return {} end,
}


function Corpora.HasLootCache()
    if next(lootItemCache) ~= nil then return true end
    return Corpora.lootCorpus ~= nil and Corpora.lootCorpus.count > 0
end

local function HydratePersistedLootCache()
    if lootItemCacheHydrated then return end
    lootItemCacheHydrated = true
    local db = EasyFind and EasyFind.db
    local saved = db and db.lootItemCache
    if type(saved) ~= "table" or db.lootItemCacheVer ~= ns.LOOT_ITEM_CACHE_VER then return end
    if type(saved.packed) ~= "string" or saved.packed == "" then return end

    if not Corpora.LOOT_CORPUS_PROTO then
        Corpora.LOOT_CORPUS_PROTO = {
            category  = "Loot",
            path      = LOOT_PROTO.path,
            steps     = LOOT_PROTO.steps,
            lootEntry = true,
            lookupRow = true,
            keywords  = EMPTY_KEYWORDS,
        }
    end

    -- The blob stays the store: stubs hydrate on demand. Loot MUTATES its
    -- entries (stat enrichment, link accrual) and persists them back, so
    -- this corpus is noShed; it is also ungated (the scoring gate must
    -- never skip loot). lootItemCache becomes a lazy map: itemID lookups
    -- materialize the stub on first access.
    Corpora.lootCorpus = Utils.NewPackedCorpus(saved.packed, LOOT_ROW_SPEC, Corpora.LOOT_CORPUS_PROTO,
        { ungated = true, noShed = true, computed = Corpora.LOOT_COMPUTED, sliced = true })
    Utils.RegisterCorpus("loot", Corpora.lootCorpus)
    -- lootItemRi builds inside RebuildLootSearchData's first corpus pass
    -- (one decode walk instead of two at warm).
    Corpora.lootItemRi = nil
    setmetatable(lootItemCache, {
        __index = function(t, itemID)
            local ri = Corpora.lootItemRi and Corpora.lootItemRi[itemID]
            if not ri or not Corpora.lootCorpus then return nil end
            local stub = Corpora.lootCorpus:StubAt(ri)
            rawset(t, itemID, stub)
            return stub
        end,
    })

    if type(saved.specsScanned) == "table" then
        for key, value in pairs(saved.specsScanned) do
            if value then lootSpecsScanned[key] = true end
        end
    end
end

local function PersistLootCache()
    local db = EasyFind and EasyFind.db
    if not db then return end

    local specsScanned = {}
    for key in pairs(lootSpecsScanned) do
        specsScanned[key] = true
    end
    -- The lazy map only holds materialized stubs; corpus rows never touched
    -- this session must still round-trip, so materialize them first (their
    -- hydration cost lands here, on the already-heavy persist moment).
    if Corpora.lootCorpus and Corpora.lootItemRi then
        for itemID, ri in pairs(Corpora.lootItemRi) do
            if rawget(lootItemCache, itemID) == nil then
                lootItemCache[itemID] = Corpora.lootCorpus:StubAt(ri)
            end
        end
    end
    -- Rows reference the live entry's own fields directly; PackRows only reads
    -- them, so no defensive copy is needed on the way out.
    local rows, n = {}, 0
    for itemID, entry in pairs(lootItemCache) do
        n = n + 1
        rows[n] = {
            itemID = itemID,
            name = entry.name,
            icon = entry.icon,
            lootSlotKw = entry.lootSlotKw,
            lootSourceKw = entry.lootSourceKw,
            lootStatKw = entry.lootStatKw,
            lootItemLinks = entry.lootItemLinks,
            lootSlotName = entry.lootSlotName,
            _cachedSpecs = entry._cachedSpecs,
            _cachedDiffs = entry._cachedDiffs,
            _statsEnriched = entry._statsEnriched == true,
            encounterID = entry.encounterID,
            instanceID = entry.instanceID,
            lootSourceName = entry.lootSourceName,
            lootInstanceName = entry.lootInstanceName,
            lootSourceType = entry.lootSourceType,
        }
    end
    db.lootItemCache = {
        version = ns.LOOT_ITEM_CACHE_VER,
        specsScanned = specsScanned,
        packed = Utils.PackRows(rows, LOOT_ROW_SPEC),
    }
    db.lootItemCacheVer = ns.LOOT_ITEM_CACHE_VER
end

local LOOT_DIFF_IDS = {
    lfr     = { raid = 17 },
    normal  = { dungeon = 1,  raid = 14 },
    heroic  = { dungeon = 2,  raid = 15 },
    mythic  = { dungeon = 23, raid = 16 },
}

-- The chosen loot difficulty where this client has it, else Normal.
function Database.LootDifficulty()
    local key = EasyFind.db.lootDifficulty or "normal"
    local offered = ns.Caps and ns.Caps.lootDifficulties or {}
    for i = 1, #offered do
        if offered[i] == key then return key end
    end
    return "normal"
end

function Database:GetEJDifficultyID(sourceType)
    local diffKey = Database.LootDifficulty()
    local diffIDs = LOOT_DIFF_IDS[diffKey]
    if not diffIDs then return nil end
    local srcKey = sourceType == "Raid" and "raid" or "dungeon"
    return diffIDs[srcKey]
end

function Database:SetEJDifficulty(diffID)
    if not diffID then return end
    local setDiff = EJ("SetDifficulty")
    if setDiff then setDiff(diffID) end
end

function Database:SyncEJLootFilter()
    local setFilter = EJ("SetLootFilter")
    if not setFilter then return end
    -- Suppress so our own push doesn't re-trigger the loot forward hook.
    EasyFind._lootFilterHookSuppress = true
    local lf = EasyFind.db.lootFilter
    if not lf then
        local _, _, cid = UnitClass("player")
        local si = GetSpecialization and GetSpecialization()
        local sid = si and GetSpecializationInfo and GetSpecializationInfo(si)
        if cid and sid then
            setFilter(cid, sid)
        end
    elseif lf == "all" then
        setFilter(0, 0)
    elseif lf.specID then
        setFilter(lf.classID, lf.specID)
    elseif lf.classID then
        setFilter(lf.classID, 0)
    end
    EasyFind._lootFilterHookSuppress = false
end

-- Push our heirloom class/spec choice into the Heirlooms Journal so its list
-- (and ours, which reads searchFiltered) line up. Suppressed flag keeps the
-- journal->db hook from echoing back during our own write.
function Database:SyncHeirloomJournalFilter()
    if not C_Heirloom or not C_Heirloom.SetClassAndSpecFilters then return end
    local f = EasyFind.db and EasyFind.db.heirloomFilter
    local classID, specID
    if not f then
        local _, _, cid = UnitClass("player")
        local si = GetSpecialization and GetSpecialization()
        local sid = si and GetSpecializationInfo and GetSpecializationInfo(si)
        classID, specID = cid or 0, sid or 0
    elseif f == "all" then
        classID, specID = 0, 0
    elseif f.specID then
        classID, specID = f.classID, f.specID
    else
        classID, specID = f.classID, 0
    end
    EasyFind._heirloomHookSuppress = true
    pcall(C_Heirloom.SetClassAndSpecFilters, classID, specID)
    EasyFind._heirloomHookSuppress = false
end

-- All spec IDs for a class; shared by the scan planner (BuildLootSpecPairs)
-- and the rebuild filter (RebuildLootSearchData) so their class-wide
-- expansions can never drift apart.
local function ClassSpecIDs(classID)
    local specs = {}
    if not (ns.Caps and ns.Caps.specs) then return specs end
    for specIdx = 1, GetNumSpecializationsForClassID(classID) do
        local specID = GetSpecializationInfoForClassID(classID, specIdx)
        if specID then specs[#specs + 1] = specID end
    end
    return specs
end

local function RebuildLootSearchData()
    -- Filter in place to avoid O(n^2) tremove. Dropped entries retire
    -- from the index (re-added stubs revive via IndexEntry idempotence);
    -- the compaction notice keeps the append watermark honest when the
    -- re-add restores the same array length before any query runs.
    local writeIdx, firstGone = 0, nil
    for i = 1, #uiSearchData do
        local entry = uiSearchData[i]
        if entry.category ~= "Loot" then
            writeIdx = writeIdx + 1
            uiSearchData[writeIdx] = entry
        else
            firstGone = firstGone or i
            if ns.SearchIndex and ns.SearchIndex.NoteRemoved then ns.SearchIndex:NoteRemoved(entry) end
        end
    end
    for i = #uiSearchData, writeIdx + 1, -1 do
        uiSearchData[i] = nil
    end
    if firstGone then Database.RowsMoved(firstGone) end
    if ns.SearchIndex and ns.SearchIndex.NoteCompacted then
        ns.SearchIndex:NoteCompacted(writeIdx, true)
    end
    wipe(lootEntries)

    -- lootFilter: nil = current spec, "all" = all classes,
    --   {classID=N} = whole class, {classID=N, specID=M} = specific spec
    local lootFilter = EasyFind.db.lootFilter
    local wantSpec = {}
    local wantAll = false
    if not lootFilter then
        local _, _, cid = UnitClass("player")
        local si = GetSpecialization and GetSpecialization()
        local sid = si and GetSpecializationInfo and GetSpecializationInfo(si)
        if cid and sid then
            wantSpec[cid .. "-" .. sid] = true
        elseif cid then
            -- Unspecced character: class-wide.
            for _, specID in ipairs(ClassSpecIDs(cid)) do
                wantSpec[cid .. "-" .. specID] = true
            end
        end
    elseif lootFilter == "all" then
        wantAll = true
    elseif lootFilter.specID then
        wantSpec[lootFilter.classID .. "-" .. lootFilter.specID] = true
    elseif lootFilter.classID then
        for _, specID in ipairs(ClassSpecIDs(lootFilter.classID)) do
            wantSpec[lootFilter.classID .. "-" .. specID] = true
        end
    end

    local wantDiff = Database.LootDifficulty()
    -- Shipped loot has no spec lists: the class wears or wields it.
    local wantClass
    if not wantAll then
        if type(lootFilter) == "table" then wantClass = lootFilter.classID
        else wantClass = select(3, UnitClass("player")) end
    end

    -- "*" is every spec or difficulty: the shipped loot of the clients
    -- with no journal.
    local function wanted(specs, diffs, itemID)
        local specMatch = wantAll
        if not specMatch and specs then
            for i = 1, #specs do
                if specs[i] == "*" then
                    specMatch = not wantClass or Database.LootForClass(itemID, wantClass)
                    break
                elseif wantSpec[specs[i]] then
                    specMatch = true
                    break
                end
            end
        end
        if not specMatch then return false end
        if diffs then
            for i = 1, #diffs do
                if diffs[i] == "*" or diffs[i] == wantDiff then return true end
            end
        end
        return false
    end

    -- Corpus rows filter on transient scratch decodes; a stub is only
    -- created for included rows. Materialized stubs may carry session
    -- mutations (a scan appended a spec/diff), so their LIVE lists win
    -- over the blob's. Rows added live by EJ scans this session (absent
    -- from the corpus) come from the map afterwards.
    if Corpora.lootCorpus then
        local corpus = Corpora.lootCorpus
        local ri2item = Corpora.lootItemRi
        local building = ri2item == nil
        if building then
            ri2item = {}
            Corpora.lootItemRi = ri2item
        end
        -- First pass doubles as the validity/itemRi build (extra fields
        -- decoded once); later rebuilds trust the map and decode less.
        local wantedFields = building
            and { itemID = true, name = true, encounterID = true, instanceID = true,
                  _cachedSpecs = true, _cachedDiffs = true }
            or { itemID = true, _cachedSpecs = true, _cachedDiffs = true }
        corpus:EachRow(function(ri, row)
            local itemID = row.itemID
            if building then
                if itemID and row.name and row.name ~= "" and row.encounterID and row.instanceID then
                    ri2item[itemID] = ri
                else
                    itemID = nil
                end
            end
            if itemID and ri2item[itemID] == ri then
                local live = rawget(lootItemCache, itemID)
                local specs = live and live._cachedSpecs or row._cachedSpecs
                local diffs = live and live._cachedDiffs or row._cachedDiffs
                if wanted(specs, diffs, itemID) then
                    local entry = live or corpus:StubAt(ri)
                    uiSearchData[#uiSearchData + 1] = entry
                    lootEntries[#lootEntries + 1] = entry
                end
            end
        end, wantedFields, true)
    end
    for itemID, entry in pairs(lootItemCache) do
        if not (Corpora.lootItemRi and Corpora.lootItemRi[itemID])
           and wanted(entry._cachedSpecs, entry._cachedDiffs, itemID) then
            uiSearchData[#uiSearchData + 1] = entry
            lootEntries[#lootEntries + 1] = entry
        end
    end
    lootSearchDataHydrated = true
    EasyFind.API.Fire("loot", "changed")
end

local DIFF_PRIORITY = { "mythic", "heroic", "normal", "lfr" }

-- Every entry into the wardrobe goes through these. The category and
-- source calls take the transmog location the client's own wardrobe
-- passes; without it Forever's client asserts and aborts, past pcall.
-- Methods on Database, not file locals: this chunk is at Lua's limit.
function Database.NoWardrobe()
    return ns.Caps ~= nil and ns.Caps.transmog == false
end

-- Armor categories (Enum.TransmogCollectionType) to equipment slots.
Database.CATEGORY_SLOT = {
    [1] = 1, [2] = 3, [3] = 15, [4] = 5, [5] = 4, [6] = 19,
    [7] = 9, [8] = 10, [9] = 6, [10] = 7, [11] = 8,
}

-- Weapons take the hand the category allows, as the wardrobe's slot
-- picker does.
function Database.TransmogLocation(category)
    local C = C_TransmogCollection
    local slotID = Database.CATEGORY_SLOT[category]
    if not slotID and C and C.GetCategoryInfo then
        local name, isWeapon, _, canMainHand, canOffHand, canRanged = C.GetCategoryInfo(category)
        if name and isWeapon then
            slotID = (canMainHand and (INVSLOT_MAINHAND or 16))
                or (canOffHand and (INVSLOT_OFFHAND or 17))
                or (canRanged and (INVSLOT_RANGED or 18))
        end
    end
    if not slotID then return nil end
    return {
        slotID = slotID,
        type = (Enum.TransmogType and Enum.TransmogType.Appearance) or 0,
        modification = (Enum.TransmogModification and Enum.TransmogModification.Main) or 0,
    }
end

function Database.CategoryAppearances(category)
    local C = C_TransmogCollection
    if Database.NoWardrobe() or not (C and C.GetCategoryAppearances) then return nil end
    local location = Database.TransmogLocation(category)
    if not location then return nil end
    local ok, list = pcall(C.GetCategoryAppearances, category, location)
    if ok then return list end
    return nil
end

function Database.AppearanceSources(visualID, category)
    local C = C_TransmogCollection
    if Database.NoWardrobe() or not (C and C.GetAppearanceSources) then return nil end
    local location = Database.TransmogLocation(category)
    if not location then return nil end
    local ok, list = pcall(C.GetAppearanceSources, visualID, category, location)
    if ok then return list end
    return nil
end

function Database.AllTransmogSets()
    if Database.NoWardrobe() or not (C_TransmogSets and C_TransmogSets.GetAllSets) then return nil end
    local ok, sets = pcall(C_TransmogSets.GetAllSets)
    if ok then return sets end
    return nil
end

-- Recovers setID for pinned sets saved before transmogSetID was persisted.
function Database:GetTransmogSetIDByName(name)
    if not name or not C_TransmogSets or not C_TransmogSets.GetAllSets then return nil end
    local allSets = Database.AllTransmogSets()
    if not allSets then return nil end
    for i = 1, #allSets do
        local s = allSets[i]
        if s and s.name == name then return s.setID end
    end
    return nil
end

function Database:GetLootItemLink(entry)
    local links = entry.lootItemLinks
    -- Serialized pins lose lootItemLinks, so fall back to the live cache.
    if not links and entry.itemID then
        local live = lootItemCache[entry.itemID]
        if live then links = live.lootItemLinks end
    end
    local selected = Database.LootDifficulty()
    if links and links[selected] then return links[selected] end
    for _, dk in ipairs(links and DIFF_PRIORITY or {}) do
        if links[dk] then return links[dk] end
    end
    -- Loot with no journal link (WoW Forever's shipped table): the item's own.
    if entry.itemID and C_Item and C_Item.GetItemInfo then
        return (select(2, C_Item.GetItemInfo(entry.itemID)))
    end
    return nil
end

-- Forever's loot facts, read once: each item's packed facts, each boss's
-- wing (its first word) by encounter, each trash drop's wings (dot-joined).
function Corpora.StaticLootIndex()
    local index = Corpora.staticLootIndex
    if index then return index end
    index = { items = {}, boss = {}, trash = {} }
    for id, packed in (ns.STATIC_LOOT_ITEMS or ""):gmatch("(%d+):(%d+)") do
        index.items[tonumber(id)] = tonumber(packed)
    end
    local byBoss = Database.BOSS_WING_WORDS or {}
    for _, boss in ipairs(ns.STATIC_LOOT or {}) do
        local words = boss.boss and byBoss[slower(boss.boss)]
        if words then index.boss[boss.enc] = words[1] end
    end
    for _, list in pairs(ns.STATIC_TRASH or {}) do
        for id, held in list:gmatch("(%d+):?([%a.]*)") do
            if held ~= "" then index.trash[tonumber(id)] = held end
        end
    end
    Corpora.staticLootIndex = index
    return index
end

-- Forever's facts on a drop (Database/LootTrash_Forever.lua): the item's
-- quality, binding and set, its boss's creature, and the lowest level of its
-- boss's wing (a trash drop's lowest wing), else of its instance.
function Corpora.AddStaticLootFacts(row)
    if not ns.STATIC_LOOT_ITEMS then return end
    local index = Corpora.StaticLootIndex()
    local packed = index.items[row.itemID]
    if packed then
        row.quality, row.boe = packed % 8, math.floor(packed / 8) % 8 == 2 or nil
        row.setID = packed >= 64 and math.floor(packed / 64) or nil
    end
    local enc = row.encounterID
    row.npcID = enc and ns.STATIC_LOOT_NPCS and ns.STATIC_LOOT_NPCS[enc]
    local levels = ns.STATIC_LOOT_LEVELS and ns.STATIC_LOOT_LEVELS[row.instanceID]
    if not levels then return end
    local wing = enc and index.boss[enc]
    local lowest = wing and levels[wing]
    if not enc then
        for held in (index.trash[row.itemID] or ""):gmatch("[^.]+") do
            local level = levels[held]
            if level and (not lowest or level < lowest) then lowest = level end
        end
    end
    row.minLevel = lowest or levels[1]
end

-- The loot actions other extensions call (EasyFind.API, id "loot"): a
-- load that calls back once the provider is in, the cached drops as
-- plain copies, the link a row shows, and the row's own click. The
-- "changed" event follows every rebuild and a difficulty change.
EasyFind.API.RegisterAction("loot", "ensure", function(fn)
    return Database:EnsureDynamicProviderLoaded("loot", type(fn) == "function" and fn or nil)
end)
EasyFind.API.RegisterAction("loot", "entries", function()
    if not Corpora.HasLootCache() then return nil end
    if Corpora.lootCorpus and Corpora.lootItemRi then
        for itemID, ri in pairs(Corpora.lootItemRi) do
            if rawget(lootItemCache, itemID) == nil then lootItemCache[itemID] = Corpora.lootCorpus:StubAt(ri) end
        end
    end
    local out = {}
    for itemID, e in pairs(lootItemCache) do
        local links = {}
        for k, v in pairs(e.lootItemLinks or {}) do links[k] = v end
        local row = { itemID = itemID, name = e.name, icon = e.icon, slotName = e.lootSlotName, links = links,
            bossName = e.lootSourceName, encounterID = e.encounterID, instanceName = e.lootInstanceName,
            instanceID = e.instanceID, isRaid = e.lootSourceType == "Raid" }
        Corpora.AddStaticLootFacts(row)
        out[#out + 1] = row
    end
    return out
end)
EasyFind.API.RegisterAction("loot", "link", function(itemID)
    local e = itemID and lootItemCache[itemID]
    return e and Database:GetLootItemLink(e) or nil
end)
EasyFind.API.RegisterAction("loot", "open", function(itemID)
    local e = itemID and lootItemCache[itemID]
    if not (e and ns.ResultHandlers and ns.ResultHandlers.OpenLootSource) then return false end
    ns.ResultHandlers:OpenLootSource(e, true)
    return true
end)

-- Loot entries whose stats weren't in the client cache when we tried
-- to enrich them. GET_ITEM_INFO_RECEIVED retries these once the server
-- replies, then refreshes the active search so newly-enriched matches
-- surface without the user having to retype.
local pendingStatEnrichment = {}
Database._pendingStatEnrichment = pendingStatEnrichment

function Database:EnrichLootStats(entry)
    if entry._statsEnriched then return end
    local itemID = entry.itemID
    -- Item stats are immutable, so a persisted result is always valid and skips
    -- the async item-data fetch entirely (makes gear/stat search instant on
    -- every login after the first, even with a cold client item cache).
    local cache = EasyFind.db and EasyFind.db.lootStatCache
    if itemID and cache and cache[itemID] then
        entry.lootStatKw = cache[itemID]
        entry._statsEnriched = true
        return
    end
    local link = Database:GetLootItemLink(entry)
    local GetItemStatsFn = (C_Item and C_Item.GetItemStats) or GetItemStats
    if not GetItemStatsFn then return end
    local stats = link and GetItemStatsFn(link)
    if not stats and itemID then
        stats = GetItemStatsFn("item:" .. itemID)
    end
    if not stats or not next(stats) then
        -- Item data not fully loaded (nil or empty stats table). Queue for
        -- retry on GET_ITEM_INFO_RECEIVED and nudge the client to fetch, so we
        -- never cache an incomplete read and cement gear out of stat search.
        if itemID then
            pendingStatEnrichment[itemID] = entry
            if ns.OnStatEnrichmentQueued then ns.OnStatEnrichmentQueued() end
            if C_Item and C_Item.RequestLoadItemDataByID then
                pcall(C_Item.RequestLoadItemDataByID, itemID)
            end
        end
        return
    end
    local statKw = entry.lootStatKw or {}
    for statKey, searchWords in pairs(STAT_KEYWORD_MAP) do
        if stats[statKey] then
            for _, word in ipairs(searchWords) do
                statKw[#statKw + 1] = word
            end
        end
    end
    entry.lootStatKw = statKw
    entry._statsEnriched = true
    if itemID and cache then
        cache[itemID] = statKw   -- persist for instant enrichment next login
    end
end

-- Called from the GET_ITEM_INFO_RECEIVED event handler. Returns true
-- when at least one queued entry successfully enriched, so the caller
-- can decide whether to re-run the active search.
function Database:ResolvePendingStatEnrichment(itemID, success)
    if not success then
        -- Failed fetch: drop the pending entry so we don't retry forever.
        pendingStatEnrichment[itemID] = nil
        return false
    end
    local entry = pendingStatEnrichment[itemID]
    if not entry then return false end
    pendingStatEnrichment[itemID] = nil
    Database:EnrichLootStats(entry)
    return entry._statsEnriched == true
end

local function MountTypeFilterActive(db)
    return db ~= nil and (db.mountTypeGround == false or db.mountTypeFlying == false
        or db.mountTypeAquatic == false or db.mountTypeRideAlong == false)
end

-- Mount entries are PackedCorpus stubs: the packed cache blob stays the
-- store and fields decode on first read. mountTypeID is not in the blob
-- (API-derived), so it resolves lazily as a computed field.
Corpora.MOUNT_COMPUTED = {
    mountTypeID = function(stub)
        local db = EasyFind and EasyFind.db
        return ResolveMountTypeID(stub.mountID, MountTypeFilterActive(db))
    end,
}

-- Persisted mount cache. A walk calls GetMountInfoByID for every mount in the
-- journal (the bulk of this provider's reload cost). Those results are stable
-- between logins for a character until a mount is learned, so store the raw
-- rows and rebuild from them on reload instead of re-walking. Filters run at
-- hydrate (Lua only, no API), so a filter change re-hydrates without touching
-- the journal. Character-keyed: isUsable/shouldHideOnChar are class-specific,
-- so the cache holds one character and re-walks on a GUID mismatch;
-- NEW_MOUNT_ADDED clears it (Core/Main.lua) so a learned mount forces a walk.
local MOUNT_ROW_SPEC = {
    { "name" }, { "icon" }, { "mountID" }, { "spellID" },
    { "isCollected" }, { "isUsable" }, { "shouldHideOnChar" }, { "mountSourceType" },
}

local function PersistMountCache(packed, guid)
    local db = EasyFind and EasyFind.db
    if not db or not packed then return end
    db.mountCache = {
        version = ns.MOUNT_CACHE_VER,
        guid = guid,
        packed = packed,
    }
    db.mountCacheVer = ns.MOUNT_CACHE_VER
end

function Database:InvalidateMountCache()
    local db = EasyFind and EasyFind.db
    if not db then return end
    db.mountCache = nil
    db.mountCacheVer = nil
    if self._BumpMountWalkGen then self._BumpMountWalkGen() end
end

-- Registry-memoized: a repopulate over the same packed blob reuses the
-- corpus and its stubs, so entry identity survives unload/reload cycles.
function Corpora.MountCorpusFor(packed)
    local corpus = Utils.GetCorpus("mounts")
    if not (corpus and corpus.packed == packed) then
        corpus = Utils.NewPackedCorpus(packed, MOUNT_ROW_SPEC, MOUNT_PROTO,
            { computed = Corpora.MOUNT_COMPUTED, sliced = true })
        Utils.RegisterCorpus("mounts", corpus)
    end
    return corpus
end

function Corpora.MountIncludeRow(corpus, ri, row, typeFilterActive)
    if not (row.name and row.mountID) then return 0 end
    row.mountTypeID = ResolveMountTypeID(row.mountID, typeFilterActive)
    if not Database:MountPassesSearchFilters(row) then return 0 end
    uiSearchData[#uiSearchData + 1] = corpus:StubAt(ri)
    return 1
end

-- Runs the search filters over transient scratch rows and appends a stub
-- per included row; no entry tables are built.
function Corpora.InsertMountStubs(corpus)
    local db = EasyFind and EasyFind.db
    local typeFilterActive = MountTypeFilterActive(db)
    local inserted = 0
    corpus:EachRow(function(ri, row)
        inserted = inserted + Corpora.MountIncludeRow(corpus, ri, row, typeFilterActive)
    end, { name = true, mountID = true, isCollected = true, isUsable = true,
           shouldHideOnChar = true, mountSourceType = true }, true)
    return inserted
end

local function HydratePersistedMountCache()
    if mountCacheHydrated then return false end
    mountCacheHydrated = true

    local db = EasyFind and EasyFind.db
    local saved = db and db.mountCache
    if type(saved) ~= "table" or db.mountCacheVer ~= ns.MOUNT_CACHE_VER then
        return false
    end
    if saved.guid ~= (UnitGUID and UnitGUID("player")) then return false end
    if type(saved.packed) ~= "string" or saved.packed == "" then return false end
    local corpus = Corpora.MountCorpusFor(saved.packed)
    if corpus.count == 0 then return false end

    RemoveEntriesByCategory("Mount")

    local inserted = Corpora.InsertMountStubs(corpus)
    if inserted == 0 then return false end
    if Database.ResetSearchCache then Database:ResetSearchCache() end
    return true
end

function Database:PopulateDynamicMounts()
    if not C_MountJournal or not C_MountJournal.GetMountIDs then return false end
    -- Reload restore: rebuild from the persisted rows and skip the journal walk.
    if HydratePersistedMountCache() then return true end

    -- Guards precede the wipe: bailing after RemoveEntriesByCategory leaves
    -- the dataset without the category and no cache invalidation behind it.
    local mountIDs = C_MountJournal.GetMountIDs()
    if not mountIDs then return false end

    RemoveEntriesByCategory("Mount")

    -- Store every named mount unfiltered so a later filter change re-includes
    -- from the corpus without walking; mountTypeID stays off the row (lazy,
    -- resolved per stub only when a type filter is active). The walk's rows
    -- are transient: they pack into the blob and the corpus serves the rest.
    local GetMountInfoByID = C_MountJournal.GetMountInfoByID

    local rows = {}
    for _, mountID in ipairs(mountIDs) do
        local name, spellID, icon, _, isUsable, sourceType, _,
              _, _, shouldHideOnChar, isCollected = GetMountInfoByID(mountID)
        if name then
            rows[#rows + 1] = {
                name             = name,
                icon             = icon,
                mountID          = mountID,
                spellID          = spellID,
                isCollected      = isCollected and true or false,
                isUsable         = isUsable and true or false,
                shouldHideOnChar = shouldHideOnChar and true or false,
                mountSourceType  = sourceType,
            }
        end
    end
    local packed = Utils.PackRows(rows, MOUNT_ROW_SPEC)
    PersistMountCache(packed, UnitGUID and UnitGUID("player"))
    Corpora.InsertMountStubs(Corpora.MountCorpusFor(packed))
    return true
end

-- Budget-sliced walk: the sync version's 1668 GetMountInfoByID calls in
-- one frame were the single worst cold stall in the bench (407ms). The
-- scheduler runs this variant; the sync one remains for the bench probe
-- and as the no-scheduler fallback. Invalidation mid-walk cancels via the
-- generation (a fresh populate restarts clean).
local mountWalkGen = 0
Database._BumpMountWalkGen = function() mountWalkGen = mountWalkGen + 1 end

function Database:PopulateDynamicMountsAsync(done)
    if not C_MountJournal or not C_MountJournal.GetMountIDs then
        done(false)
        return
    end
    if HydratePersistedMountCache() then
        done(true)
        return
    end

    local mountIDs = C_MountJournal.GetMountIDs()
    if not mountIDs then
        done(false)
        return
    end

    RemoveEntriesByCategory("Mount")

    local GetMountInfoByID = C_MountJournal.GetMountInfoByID
    mountWalkGen = mountWalkGen + 1
    local myGen = mountWalkGen
    local rows = {}
    local i = 1
    local total = #mountIDs
    local budgetMs = 4
    local dps = debugprofilestop
    local function slice()
        if myGen ~= mountWalkGen then
            done(false, "cancelled")
            return
        end
        local start = dps and dps() or 0
        local processed = 0
        while i <= total do
            local mountID = mountIDs[i]
            i = i + 1
            local name, spellID, icon, _, isUsable, sourceType, _,
                  _, _, shouldHideOnChar, isCollected = GetMountInfoByID(mountID)
            if name then
                rows[#rows + 1] = {
                    name             = name,
                    icon             = icon,
                    mountID          = mountID,
                    spellID          = spellID,
                    isCollected      = isCollected and true or false,
                    isUsable         = isUsable and true or false,
                    shouldHideOnChar = shouldHideOnChar and true or false,
                    mountSourceType  = sourceType,
                }
            end
            processed = processed + 1
            if (dps and (dps() - start) >= budgetMs) or (not dps and processed >= 80) then
                Utils.SafeAfter(0, slice)
                return
            end
        end
        local packed = Utils.PackRows(rows, MOUNT_ROW_SPEC)
        PersistMountCache(packed, UnitGUID and UnitGUID("player"))
        Corpora.InsertMountStubs(Corpora.MountCorpusFor(packed))
        done(true)
    end
    slice()
end

-- Dev probe (bench CACHE section): time a fresh walk against the cache hydrate
-- in the same session, with an entry-count identity check. Self-contained --
-- clears the populate bookkeeping the direct calls set so it cannot leak into
-- a later real load, and leaves the Mount category in its hydrated state.
function Database:_MeasureMountCache()
    local dps = debugprofilestop
    if not (dps and C_MountJournal and C_MountJournal.GetMountIDs) then return end
    local function countMounts()
        local n = 0
        for i = 1, #uiSearchData do
            if uiSearchData[i].category == "Mount" then n = n + 1 end
        end
        return n
    end

    self:InvalidateMountCache()
    mountCacheHydrated = false
    local t0 = dps()
    self:PopulateDynamicMounts()
    local walkMs = dps() - t0
    local walkN = countMounts()

    mountCacheHydrated = false
    t0 = dps()
    local hydrated = self:PopulateDynamicMounts()
    local hydrateMs = dps() - t0
    local hydrateN = countMounts()

    self:TakePopulatedRows("Mount")
    self:UnholdPopulated("Mount")
    mountCacheHydrated = true
    if self.ResetSearchCache then self:ResetSearchCache() end
    return { walkMs = walkMs, hydrateMs = hydrateMs,
             walkN = walkN, hydrateN = hydrateN, hydrated = hydrated }
end

-- Housing decor catalog: one entry per owned catalog entry, enumerated via
-- the async catalog searcher (results arrive through a callback after
-- RunSearch). The searcher and its callback are created once and reused;
-- a repopulate while a search is in flight cancels the older request.
local housingSearcher
local housingSearchDone
local housingCacheHydrated = false

-- Persisted housing cache. Housing is the one collection whose list comes from
-- a server-side catalog search (RunSearch), so after a reload it is blank until
-- the server streams the catalog (up to the 4s watchdog in the populate). Store
-- the last result set and rebuild it instantly on reload; the search still runs
-- to revalidate, and its fresh results swap in atomically when they arrive.
-- Keyed per character (placed counts are per-character) and always revalidated,
-- so a stale hydrate self-corrects within one search.
local HOUSING_ROW_SPEC = {
    { "name" }, { "icon" }, { "housingEntryID" },
    { "housingRecordID" }, { "housingNumStored" }, { "housingNumPlaced" },
    { "housingQuality" }, { "housingSourceText" }, { "isRoom" },
}

local function PersistHousingCache(packed, guid)
    local db = EasyFind and EasyFind.db
    if not db then return end
    db.housingCache = {
        version = ns.HOUSING_CACHE_VER,
        guid = guid,
        packed = packed,
    }
    db.housingCacheVer = ns.HOUSING_CACHE_VER
end

local function HydratePersistedHousingCache()
    if housingCacheHydrated then return false end
    housingCacheHydrated = true
    local db = EasyFind and EasyFind.db
    local saved = db and db.housingCache
    if type(saved) ~= "table" or db.housingCacheVer ~= ns.HOUSING_CACHE_VER then
        return false
    end
    if saved.guid ~= (UnitGUID and UnitGUID("player")) then return false end
    if type(saved.packed) ~= "string" or saved.packed == "" then return false end

    -- The blob stays the store: stubs hydrate on demand (the whole
    -- category is small, but the unpack transient and repopulate churn
    -- are not).
    local corpus = Utils.NewPackedCorpus(saved.packed, HOUSING_ROW_SPEC, HOUSING_PROTO, { sliced = true })
    if corpus.count == 0 then return false end

    -- Built aside over the slices, then added in one slice with the
    -- completion: a search between slices never sees part of them, so the
    -- open search adds them to its last matches instead of a full search
    -- again (Database/Dynamic.lua NoteAppendedEntries).
    local stubs = {}
    corpus:EachRow(function(ri, row)
        if row.name and row.housingEntryID then stubs[#stubs + 1] = corpus:StubAt(ri) end
    end, { name = true, housingEntryID = true }, true)
    if #stubs == 0 then return false end
    Utils.RegisterCorpus("housing", corpus)
    RemoveEntriesByCategory("Housing")
    for i = 1, #stubs do uiSearchData[#uiSearchData + 1] = stubs[i] end
    Corpora.packedLive.Housing = saved.packed
    return true
end

function Database:FinishHousingResults(done)
    local searcher = housingSearcher
    if not (C_HousingCatalog and searcher) then
        done(false)
        return
    end
    local okIDs, entryIDs = pcall(searcher.GetCatalogSearchResults, searcher)
    if not okIDs or type(entryIDs) ~= "table" then
        done(false, "cancelled")
        return
    end
    -- Its own sliced run: the client can deliver results inside our
    -- pcall'd RunSearch, where nothing may yield. A newer result set
    -- supersedes one still building.
    Corpora.housingFinishGen = (Corpora.housingFinishGen or 0) + 1
    local gen = Corpora.housingFinishGen
    Utils.RunSliced(function()
        -- Build the replacement set fully before touching uiSearchData. A
        -- repopulate can land mid-search (HOUSING_STORAGE_UPDATED marks the
        -- provider dirty liberally), and wiping before the searcher proves it
        -- has data made live results vanish until the next retry.
        local GetCatalogEntryInfo = C_HousingCatalog.GetCatalogEntryInfo
        -- The client's entry id is a table: packed as its fields joined, so
        -- the same catalog packs the same (packed as an address, it never
        -- did, and every check swapped all the rows).
        local keyOrder, keyParts = nil, {}
        local function EntryKey(id)
            if type(id) ~= "table" then return id end
            if not keyOrder then
                keyOrder = {}
                for k, v in pairs(id) do
                    if type(v) ~= "table" then keyOrder[#keyOrder + 1] = k end
                end
                table.sort(keyOrder, function(a, b) return tostring(a) < tostring(b) end)
            end
            for k = 1, #keyOrder do keyParts[k] = tostring(id[keyOrder[k]]) end
            return table.concat(keyParts, ":", 1, #keyOrder)
        end
        local fresh = {}
        for i = 1, #entryIDs do
            if i % 64 == 0 then Utils.SliceCheckpoint() end
            local okInfo, info = pcall(GetCatalogEntryInfo, entryIDs[i])
            if okInfo and info and info.name and info.name ~= "" then
                fresh[#fresh + 1] = {
                    name = info.name,
                    icon = info.iconTexture,
                    housingEntryID = EntryKey(entryIDs[i]),
                    housingRecordID = info.recordID,
                    housingNumStored = info.totalNumStored,
                    housingNumPlaced = info.totalNumPlaced,
                    housingQuality = info.quality,
                    housingSourceText = info.sourceText,
                    isRoom = info.entryType == HOUSING_ROOM_TYPE or nil,
                }
            end
        end
        -- Zero entries usually means the catalog wasn't streamed in yet (login
        -- warm path). Keep the existing entries and report "cancelled" so the
        -- provider stays dirty and retries on the next query instead of caching
        -- an empty category all session.
        if #fresh == 0 or gen ~= Corpora.housingFinishGen then return "cancelled" end
        local packed = Utils.PackRows(fresh, HOUSING_ROW_SPEC, true)
        if gen ~= Corpora.housingFinishGen then return "cancelled" end
        -- The rows on show came from this same catalog: they stay.
        if packed == Corpora.packedLive.Housing then return "unchanged" end
        PersistHousingCache(packed, UnitGUID and UnitGUID("player"))
        local corpus = Utils.NewPackedCorpus(packed, HOUSING_ROW_SPEC, HOUSING_PROTO, { sliced = true })
        local stubs = {}
        for ri = 1, corpus.count do
            if ri % 256 == 0 then Utils.SliceCheckpoint() end
            stubs[ri] = corpus:StubAt(ri)
        end
        if gen ~= Corpora.housingFinishGen then return "cancelled" end
        -- The swap and the completion share one slice, so the populate
        -- bookkeeping is never left set across frames.
        Utils.RegisterCorpus("housing", corpus)
        RemoveEntriesByCategory("Housing")
        for i = 1, #stubs do
            uiSearchData[#uiSearchData + 1] = stubs[i]
        end
        Corpora.packedLive.Housing = packed
    end, function(ok, result)
        if not ok then
            done(false, result)
        elseif result == "cancelled" then
            done(false, "cancelled")
        else
            done(result ~= "unchanged")
        end
    end, Corpora.packedLive.Housing and 1.5 or nil, "housingRows", nil,
        function() return Database:IsProviderWaited("housing") end)
end

-- Blizzard's live catalog searcher exists only while the housing catalog UI is
-- loaded (Blizzard_HousingDashboard). It carries the player's current catalog
-- filter state; EasyFind mirrors it so housing search matches the catalog window.
local function BlizzardCatalogSearcher()
    local dash = _G["HousingDashboardFrame"]
    local content = dash and dash.CatalogContent
    local s = content and content.catalogSearcher
    if type(s) ~= "userdata" then return nil end
    local ok, hasGetter = pcall(function() return s.GetSortType ~= nil end)
    if ok and hasGetter then return s end
    return nil
end

-- Iterate every (groupID, tagID) across the catalog's filter tag groups,
-- calling fn(groupID, tagID). Shared by the read/apply filter paths.
local function ForEachHousingFilterTag(fn)
    if not (C_HousingCatalog and C_HousingCatalog.GetAllFilterTagGroups) then return end
    local ok, groups = pcall(C_HousingCatalog.GetAllFilterTagGroups)
    if not ok or type(groups) ~= "table" then return end
    for gi = 1, #groups do
        local grp = groups[gi]
        local gid = grp and grp.groupID
        local tags = grp and grp.tags
        if gid and tags then
            for ti = 1, #tags do
                local tid = tags[ti] and tags[ti].tagID
                if tid then fn(gid, tid) end
            end
        end
    end
end

-- Copy the live catalog filter state (Blizzard UI -> EasyFind DB). Returns false
-- and leaves EasyFind's stored filters untouched when the catalog UI isn't loaded.
-- Mirrors the transmog SyncTransmogSetFiltersFromUI read pattern (run on menu
-- open + before each populate; no polling). Category is deliberately not synced:
-- it is the catalog's left-sidebar navigation, not part of the Filter menu.
function Database:SyncHousingFiltersFromBlizzard()
    return ns.ControlSync.Sync("housing")
end

-- Apply EasyFind's stored housing filter state to a searcher (Blizzard's shared
-- one or our own). Does not RunSearch. Category is left untouched (navigation).
local function ApplyHousingFilters(searcher, db)
    if not (searcher and db) then return end
    local mode = db.housingCollection or "collected"
    if searcher.SetCollected then searcher:SetCollected(mode ~= "uncollected") end
    if searcher.SetUncollected then searcher:SetUncollected(mode ~= "collected") end
    if searcher.SetCustomizableOnly then searcher:SetCustomizableOnly(db.housingDyeableOnly == true) end
    if searcher.SetFirstAcquisitionBonusOnly then
        searcher:SetFirstAcquisitionBonusOnly(db.housingCollectionBonusOnly == true)
    end
    if searcher.SetAllowedIndoors then searcher:SetAllowedIndoors(db.housingIndoors ~= false) end
    if searcher.SetAllowedOutdoors then searcher:SetAllowedOutdoors(db.housingOutdoors ~= false) end
    if searcher.SetSortType then searcher:SetSortType(db.housingSortType or 0) end
    if searcher.SetFilterTagStatus then
        local tags = db.housingTags
        ForEachHousingFilterTag(function(gid, tid)
            -- Missing group = no stored preference; leave the searcher's
            -- default (all tags on) instead of forcing the group off.
            local grpState = tags and tags[gid]
            if grpState then
                pcall(searcher.SetFilterTagStatus, searcher, gid, tid, grpState[tid] == true)
            end
        end)
    end
end

ns.ControlSync.Register{
    key = "housing",
    pendingKey = "housingFiltersPendingPush",
    state = function() return EasyFind.db end,
    available = function() return BlizzardCatalogSearcher() ~= nil end,
    push = function(db)
        local s = BlizzardCatalogSearcher()
        if not s then return end
        pcall(function()
            ApplyHousingFilters(s, db)
            if s.RunSearch then s:RunSearch() end
        end)
    end,
    pull = function(db)
        local s = BlizzardCatalogSearcher()
        if not (s and db) then return end
        local function readState(method)
            local ok, v = pcall(s[method], s)
            if ok then return v end
        end
        local collected = readState("IsCollectedActive")
        local uncollected = readState("IsUncollectedActive")
        db.housingCollection = (collected and uncollected and "all")
            or (uncollected and "uncollected") or "collected"
        db.housingDyeableOnly = readState("IsCustomizableOnlyActive") and true or false
        db.housingCollectionBonusOnly = readState("IsFirstAcquisitionBonusOnlyActive") and true or false
        db.housingIndoors = readState("IsAllowedIndoorsActive") ~= false
        db.housingOutdoors = readState("IsAllowedOutdoorsActive") ~= false
        db.housingSortType = readState("GetSortType") or 0
        local tags = {}
        db.housingTags = tags
        -- Record every group explicitly: a present-but-empty group table means
        -- "all tags off" (real user state), while a missing group means "no
        -- stored preference" and the write path leaves the searcher's default.
        ForEachHousingFilterTag(function(gid, tid)
            local grpState = tags[gid]
            if not grpState then grpState = {}; tags[gid] = grpState end
            local okS, active = pcall(s.GetFilterTagStatus, s, gid, tid)
            if okS and active then
                grpState[tid] = true
            end
        end)
        return true
    end,
}

function Database:ArmHousingPendingPushIfNeeded()
    ns.ControlSync.ArmAtLoginIfNeeded("housing")
end

-- EasyFind -> Blizzard: push EasyFind's stored filter state onto the live
-- catalog searcher (engine handles pending/watcher when it is absent).
function Database:WriteHousingFiltersToBlizzard()
    return ns.ControlSync.Push("housing")
end

function Database:PopulateDynamicHousingAsync(done)
    if not (C_HousingCatalog and C_HousingCatalog.CreateCatalogSearcher) then
        done(false)
        return
    end
    self:NoteOwnLoad("housing")

    -- Instant display: rebuild the last catalog from the persisted cache so
    -- housing is not blank while the server search round-trips. When a cache is
    -- shown the provider is reported loaded now, and the search below becomes a
    -- background revalidation whose fresh results swap in and refresh the open
    -- query. With no cache, `completion` is just `done` and the flow below is
    -- byte-for-byte the pre-cache behavior.
    local hydrated = HydratePersistedHousingCache()
    if hydrated then
        done(true)
    end

    local completion = function(changed, err)
        -- Its landing fires HOUSING_STORAGE_UPDATED: the echo guard counts from here.
        if not err then Database:NoteOwnLoad("housing") end
        if not hydrated then
            done(changed, err)
            return
        end
        -- The detached FinishHousingResults replaced the rows: their saved
        -- index segment, then the open search if the set changed.
        local _, rows = Database:TakePopulatedRows("Housing")
        local function Settled() Database:UnholdPopulated("Housing") end
        if rows and ns.SearchSegments then ns.SearchSegments.Attach("housing", rows, Settled) else Settled() end
        -- Rows replaced: the last matches hold the old ones (the reset
        -- queues the rerun).
        if changed then Database:ResetSearchCache() end
    end

    if housingSearchDone then
        local cancelled = housingSearchDone
        housingSearchDone = nil
        cancelled(false, "cancelled")
    end
    if not housingSearcher then
        local okCreate, searcher = pcall(C_HousingCatalog.CreateCatalogSearcher)
        if not okCreate or not searcher then
            -- "cancelled", not a plain false: a plain completion marks the
            -- provider loaded-and-empty for the whole session, and searcher
            -- creation can fail early in a fresh session before the housing
            -- subsystem is up. Cancelled keeps it retryable per search.
            completion(false, "cancelled")
            return
        end
        housingSearcher = searcher
        pcall(function()
            if searcher.SetAutoUpdateOnParamChanges then
                searcher:SetAutoUpdateOnParamChanges(false)
            end
            searcher:SetResultsUpdatedCallback(function()
                local finish = housingSearchDone
                housingSearchDone = nil
                if finish then
                    Database:FinishHousingResults(finish)
                end
            end)
        end)
    end
    housingSearchDone = completion
    -- Mirror the live catalog filter state (Blizzard UI -> EasyFind DB) so our
    -- housing results match what the player has filtered in the catalog window.
    self:SyncHousingFiltersFromBlizzard()
    local okRun = pcall(function()
        local searcher = housingSearcher
        searcher:SetSearchText("")
        ApplyHousingFilters(searcher, EasyFind.db)
        if searcher.SetBaseVariantOnly then searcher:SetBaseVariantOnly(true) end
        searcher:RunSearch()
    end)
    if not okRun then
        housingSearchDone = nil
        completion(false, "cancelled")
        return
    end
    -- Watchdog: on a fresh session the catalog can stay silent (the
    -- results callback never fires until the server sends data), which
    -- would leave this provider's scheduler job "running" forever and
    -- housing absent all session. Time out as cancelled so the next
    -- search retries; a late callback is a no-op because the pending
    -- completion is cleared here first.
    if Utils.SafeAfter then
        Utils.SafeAfter(4, function()
            if housingSearchDone == completion then
                housingSearchDone = nil
                completion(false, "cancelled")
            end
        end)
    end
end

-- Toys and heirlooms whose names the game had not loaded when their list was
-- read: each is asked for once a session, and their arrival rebuilds that list.
-- A toy read shorter than the Toy Box's own collected count caught the
-- collection still loading at login: read again shortly, a few times at most.
Database.LateNames = { pending = {}, asked = {}, due = {}, SETTLE = 1, toyRereads = 0, REREAD_DELAY = 3, REREADS = 3 }

function Database.LateNames.OnItemData(self, event, itemID)
    local pending = Database.LateNames.pending
    if event == "ITEM_DATA_LOAD_RESULT" and not pending[itemID] then return end
    local key = pending[itemID]
    pending[itemID] = nil
    if not next(pending) then self:UnregisterEvent("ITEM_DATA_LOAD_RESULT") end
    -- One rebuild once the names stop coming, without waiting for a search.
    local late = Database.LateNames
    local first = not late.due[key]
    late.due[key] = GetTime() + late.SETTLE
    if first then Utils.SafeAfter(late.SETTLE, function() late.Rebuild(key) end) end
end

function Database.LateNames.Rebuild(key)
    local late = Database.LateNames
    local left = (late.due[key] or 0) - GetTime()
    if left > 0.05 then
        Utils.SafeAfter(left, function() late.Rebuild(key) end)
        return
    end
    late.due[key] = nil
    Database:MarkDynamicCategoryDirty(key)
    if Database.RefreshStaleProvider then Database:RefreshStaleProvider(key) end
end

function Database.LateNames.Await(itemID, key)
    local load = C_Item and C_Item.RequestLoadItemDataByID
    if Database.LateNames.asked[itemID] or not load then return end
    Database.LateNames.asked[itemID] = true
    if not Database.LateNames.frame then
        Database.LateNames.frame = CreateFrame("Frame")
        Database.LateNames.frame:SetScript("OnEvent", Database.LateNames.OnItemData)
    end
    if not next(Database.LateNames.pending) and not Utils.RegisterEventIfValid(Database.LateNames.frame, "ITEM_DATA_LOAD_RESULT") then
        return
    end
    Database.LateNames.pending[itemID] = key
    load(itemID)
end

function Database.LateNames.ToyFiltersAreDefault(db)
    if db.toyFilterCollected == false or db.toyFilterUnusable == false then return false end
    for _, on in pairs(db.toySourceFilters or {}) do
        if on == false then return false end
    end
    for _, on in pairs(db.toyExpansionFilters or {}) do
        if on == false then return false end
    end
    return true
end

function Database:PopulateDynamicToys()
    if not C_ToyBox then return false end

    local GetToyInfo = C_ToyBox.GetToyInfo
    local GetNumFilteredToys = C_ToyBox.GetNumFilteredToys
    local GetToyFromIndex = C_ToyBox.GetToyFromIndex
    if not GetToyInfo or not GetNumFilteredToys or not GetToyFromIndex then return false end

    -- Filter OUR results by the toy filter menu WITHOUT changing the player's
    -- toy box: GetToyInfo carries no per-toy source/expansion, so the only way
    -- to filter toys is to drive the C-side filter and re-enumerate. Save the
    -- window's current filters, set them to our db values, enumerate, then
    -- restore -- so the toy box is left exactly as the player had it. The ONLY
    -- place we deliberately change the toy box is the reveal
    -- (Handlers.ApplyToyBoxFilter widens filters so a clicked result shows).
    local db = EasyFind and EasyFind.db or {}
    local maxExp = (GetNumExpansions and GetNumExpansions()) or 11
    -- This client has no GetFilterString: the Toy Box keeps its own search text.
    local savedString = C_ToyBox.GetFilterString and C_ToyBox.GetFilterString()
        or (_G.ToyBox and _G.ToyBox.searchString) or ""
    local savedCollected = C_ToyBox.GetCollectedShown and C_ToyBox.GetCollectedShown()
    local savedUncollected = C_ToyBox.GetUncollectedShown and C_ToyBox.GetUncollectedShown()
    local savedUnusable = C_ToyBox.GetUnusableShown and C_ToyBox.GetUnusableShown()
    local savedSources, savedExps
    if C_ToyBox.IsSourceTypeFilterChecked then
        savedSources = {}
        for i = 1, 12 do savedSources[i] = C_ToyBox.IsSourceTypeFilterChecked(i) end
    end
    if C_ToyBox.IsExpansionTypeFilterChecked then
        savedExps = {}
        for i = 0, maxExp do savedExps[i] = C_ToyBox.IsExpansionTypeFilterChecked(i) end
    end

    -- Owned and usable are ours to decide per toy: retail 12.x lists unowned
    -- toys whatever SetUncollectedShown says (measured 2026-12-09).
    local dbSources, dbExps = db.toySourceFilters, db.toyExpansionFilters
    local wantOwned, wantUnowned = db.toyFilterCollected ~= false, db.toyFilterNotCollected == true
    local wantUnusable = db.toyFilterUnusable ~= false
    if C_ToyBox.SetCollectedShown then C_ToyBox.SetCollectedShown(true) end
    if C_ToyBox.SetUncollectedShown then C_ToyBox.SetUncollectedShown(true) end
    if C_ToyBox.SetUnusableShown then C_ToyBox.SetUnusableShown(true) end
    if C_ToyBox.SetSourceTypeFilter then
        for i = 1, 12 do C_ToyBox.SetSourceTypeFilter(i, not (dbSources and dbSources[i] == false)) end
    end
    if C_ToyBox.SetExpansionTypeFilter then
        for i = 0, maxExp do C_ToyBox.SetExpansionTypeFilter(i, not (dbExps and dbExps[i] == false)) end
    end
    if C_ToyBox.SetFilterString then C_ToyBox.SetFilterString("") end
    if C_ToyBox.ForceToyRefilter then C_ToyBox.ForceToyRefilter() end

    local function restoreFilters()
        if savedCollected ~= nil and C_ToyBox.SetCollectedShown then C_ToyBox.SetCollectedShown(savedCollected) end
        if savedUncollected ~= nil and C_ToyBox.SetUncollectedShown then C_ToyBox.SetUncollectedShown(savedUncollected) end
        if savedUnusable ~= nil and C_ToyBox.SetUnusableShown then C_ToyBox.SetUnusableShown(savedUnusable) end
        if savedSources and C_ToyBox.SetSourceTypeFilter then
            for i = 1, 12 do C_ToyBox.SetSourceTypeFilter(i, savedSources[i]) end
        end
        if savedExps and C_ToyBox.SetExpansionTypeFilter then
            for i = 0, maxExp do C_ToyBox.SetExpansionTypeFilter(i, savedExps[i]) end
        end
        if C_ToyBox.SetFilterString then C_ToyBox.SetFilterString(savedString) end
        if C_ToyBox.ForceToyRefilter then C_ToyBox.ForceToyRefilter() end
    end

    local numToys = GetNumFilteredToys()
    if not numToys or numToys == 0 then
        -- Zero filtered toys can mean the toy box has not streamed yet
        -- (TOYS_UPDATED pending) OR the user filtered everything out. Only the
        -- former is "not ready"; distinguish by the total toy count. Returning
        -- not-ready BEFORE the category wipe keeps a transient login zero from
        -- emptying previously good entries.
        local total = C_ToyBox.GetNumToys and C_ToyBox.GetNumToys() or 0
        if total == 0 then
            restoreFilters()
            return false
        end
    end

    -- Read whole before the first slice yields: filters held across frames
    -- let other code refilter the list mid-read.
    local ids = {}
    for i = 1, numToys or 0 do
        local itemID = GetToyFromIndex(i)
        if itemID and itemID > 0 then ids[#ids + 1] = itemID end
    end
    restoreFilters()

    local hasToy = PlayerHasToy or C_ToyBox.PlayerHasToy
    local owned, ownedCount = {}, 0
    for i = 1, #ids do
        local mine = not hasToy or hasToy(ids[i]) and true or false
        owned[i] = mine
        if mine then ownedCount = ownedCount + 1 end
    end

    local late = Database.LateNames
    local learned = C_ToyBox.GetNumLearnedDisplayedToys and C_ToyBox.GetNumLearnedDisplayedToys()
    if learned and ownedCount < learned and late.toyRereads < late.REREADS and late.ToyFiltersAreDefault(db) then
        late.toyRereads = late.toyRereads + 1
        Utils.SafeAfter(late.REREAD_DELAY, function() Database:MarkDynamicCategoryDirty("toys") end)
    end

    RemoveEntriesByCategory("Toy")

    local isToyUsable = C_ToyBox.IsToyUsable
    for i = 1, #ids do
        Utils.SliceCheckpoint()
        local itemID = ids[i]
        if owned[i] and wantOwned or not owned[i] and wantUnowned then
            -- IsToyUsable matches the Toy Box's Use button; an unusable toy's
            -- row routes to the Toy Box instead of a use that does nothing.
            local isUsable = true
            if isToyUsable then
                local ok, usable = pcall(isToyUsable, itemID)
                if ok and usable == false then isUsable = false end
            end
            local _, toyName, toyIcon = GetToyInfo(itemID)
            if isUsable or wantUnusable then
                if not toyName or toyName == "" then
                    late.Await(itemID, "toys")
                else
                    local entry = setmetatable({
                        name = toyName,
                        icon = toyIcon,
                        toyItemID = itemID,
                        nameLower = slower(toyName),
                    }, TOY_MT)
                    if not isUsable then entry.isToyboxOnly = true end
                    uiSearchData[#uiSearchData + 1] = entry
                end
            end
        end
    end

    return true
end

-- A pet's source (1..12, the journal's source filters) from its source
-- text's leading label; nil when the text names none.
function Database.PetSourceIndex(text)
    text = (text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    for i = 1, 12 do
        local label = _G["BATTLE_PET_SOURCE_" .. i]
        if label and label ~= "" and ssub(text, 1, #label) == label then return i end
    end
    return nil
end

-- Owned pets by GetOwnedPetIDs, the rest by species, EasyFind's own pet
-- filters applied to its rows. The journal's filters are never written:
-- saved, flipped and put back on each load, a read before the journal's
-- state was in put "unchecked" back for good (a player's journal went
-- blank), and the list read right after the flip came back empty, so no
-- pet had a row (measured on retail 12.1.7: 0 rows, 392 now).
function Database:PopulateDynamicPets()
    local PJ = C_PetJournal
    if not (PJ and PJ.GetOwnedPetIDs and PJ.GetPetInfoByPetID and PJ.GetPetInfoBySpeciesID and PJ.GetNumPets) then
        return false
    end
    local db = EasyFind and EasyFind.db or {}
    local wantColl, wantNot = db.petFilterCollected ~= false, db.petFilterNotCollected == true
    local dbSources, dbTypes = db.petSourceFilters, db.petTypeFilters
    local ownedIDs = PJ.GetOwnedPetIDs() or {}
    local _, numOwned = PJ.GetNumPets()
    -- Not streamed yet: checked BEFORE the wipe so a login zero cannot
    -- empty good rows.
    if #ownedIDs == 0 and (numOwned or 0) == 0 then return false end

    RemoveEntriesByCategory("Pet")
    local ownedBy = {}
    for i = 1, #ownedIDs do
        Utils.SliceCheckpoint()
        local petID = ownedIDs[i]
        local speciesID = PJ.GetPetInfoByPetID(petID)
        if speciesID and not ownedBy[speciesID] then ownedBy[speciesID] = petID end
    end
    local function Add(speciesID, petID)
        local name, icon, petType, _, source, _, _, _, _, _, obtainable = PJ.GetPetInfoBySpeciesID(speciesID)
        if not name or name == "" or not (petID or obtainable) then return end
        if dbTypes and petType and dbTypes[petType] == false then return end
        local sourceIndex = Database.PetSourceIndex(source)
        if dbSources and sourceIndex and dbSources[sourceIndex] == false then return end
        uiSearchData[#uiSearchData + 1] = setmetatable({
            name = name,
            icon = icon,
            petID = petID,
            speciesID = speciesID,
            isCollected = petID ~= nil,
            nameLower = slower(name),
        }, PET_MT)
    end
    if wantColl then
        for speciesID, petID in pairs(ownedBy) do
            Utils.SliceCheckpoint()
            Add(speciesID, petID)
        end
    end
    if wantNot then
        for speciesID = 1, 6000 do   -- past the highest species id on any client
            if speciesID % 200 == 0 then Utils.SliceCheckpoint() end
            if not ownedBy[speciesID] then Add(speciesID, nil) end
        end
    end
    return true
end


function Database:PopulateDynamicHeirlooms()
    if not C_Heirloom then return false end
    -- MoP Classic lists them only as the journal shows them.
    local byIndex = C_Heirloom.GetNumDisplayedHeirlooms and C_Heirloom.GetHeirloomItemIDFromDisplayedIndex
    if not (C_Heirloom.GetHeirloomItemIDs or byIndex) then return false end

    -- Align the journal's class/spec filter with our saved choice first, so the
    -- searchFiltered flag below reflects it.
    self:SyncHeirloomJournalFilter()

    local ids
    if C_Heirloom.GetHeirloomItemIDs then
        ids = C_Heirloom.GetHeirloomItemIDs()
    else
        ids = {}
        for i = 1, C_Heirloom.GetNumDisplayedHeirlooms() or 0 do
            ids[#ids + 1] = C_Heirloom.GetHeirloomItemIDFromDisplayedIndex(i)
        end
    end
    if type(ids) ~= "table" then return false end

    local hasHeirloom = C_Heirloom.PlayerHasHeirloom
    local getInfo = C_Heirloom.GetHeirloomInfo
    if not getInfo then return false end

    -- Readiness = streamed item names, NOT post-filter survivors: a user
    -- filter that legitimately hides every heirloom must still count as
    -- loaded, or the provider re-runs forever. Checked BEFORE the wipe so
    -- a not-ready read cannot empty previously good entries.
    local streamed = 0
    for _, itemID in ipairs(ids) do
        if getInfo(itemID) then streamed = streamed + 1 end
    end
    if streamed == 0 then return false end

    RemoveEntriesByCategory("Heirloom")

    local getItemIcon = C_Item and C_Item.GetItemIconByID
    for _, itemID in ipairs(ids) do
        -- searchFiltered (7th return) reflects the journal's class/spec filter:
        -- true means this heirloom isn't usable by the selected class/spec, so it
        -- would be hidden in the journal and can't be navigated to. Skip it so
        -- our results stay in sync with the Heirlooms Journal class dropdown.
        local name, _, _, icon, _, source, searchFiltered = getInfo(itemID)
        if not searchFiltered then
            if (not icon or icon == 0) and getItemIcon then
                icon = getItemIcon(itemID)
            end
            if name and name ~= "" then
                local entry = setmetatable({
                    name = name,
                    nameLower = slower(name),
                    icon = icon,
                    heirloomItemID = itemID,
                    isCollected = ((not hasHeirloom) or hasHeirloom(itemID)) and true or false,
                    heirloomSourceType = source,
                }, HEIRLOOM_MT)
                if self:HeirloomPassesSearchFilters(entry) then
                    uiSearchData[#uiSearchData + 1] = entry
                end
            else
                Database.LateNames.Await(itemID, "heirlooms")
            end
        end
    end
    return true
end

function Database:HeirloomPassesSearchFilters(data)
    if not data or not data.heirloomItemID then return false end
    local db = EasyFind and EasyFind.db
    if not db then return true end

    if data.isCollected then
        if db.heirloomFilterCollected == false then return false end
    elseif db.heirloomFilterNotCollected == false then
        return false
    end

    local sourceFilters = db.heirloomSourceFilters
    local sourceType = data.heirloomSourceType
    if sourceType and type(sourceFilters) == "table" and sourceFilters[sourceType] == false then
        return false
    end

    return true
end

-- Title names contain a "%s" placeholder for the player name; strip it so
-- "the Insane" displays instead of "%s the Insane".
function Database:PopulateDynamicTitles()
    local getNum = GetNumTitles
    local getName = GetTitleName
    local isKnown = IsTitleKnown
    if not getNum or not getName or not isKnown then return false end

    local total = getNum()
    if not total or total <= 0 then return false end

    -- GetNumTitles is static client data, but IsTitleKnown reads the
    -- server-sent known list (KNOWN_TITLES_UPDATE): zero known titles at
    -- login means it has not arrived, not that the character has none.
    -- Checked BEFORE the wipe so a not-ready read cannot empty previously
    -- good entries mid-session.
    local known = 0
    for titleID = 1, total do
        Utils.SliceCheckpoint()
        if isKnown(titleID) then known = known + 1 end
    end
    if known == 0 then return false end

    RemoveEntriesByCategory("Title")

    -- Which titles to inject. Unearned titles outnumber earned ones roughly
    -- 7:1 (615 vs 88 on a mature character), so they are opt-in: the default
    -- stays earned-only and every search behaves as it always did.
    local mode = (EasyFind and EasyFind.db and EasyFind.db.titleFilterMode) or "earned"
    -- Unearned titles are listed by source achievement; none without them.
    if ns.Caps and ns.Caps.achievements == false then mode = "earned" end
    local wantEarned = mode ~= "incomplete"
    local wantUnearned = mode == "incomplete" or mode == "all"
    local needSources = false

    -- The map has to be ready before unearned titles can be filtered by it.
    if wantUnearned then self:EnsureTitleSourceCache() end

    for titleID = 1, total do
        Utils.SliceCheckpoint()
        local titleKnown = isKnown(titleID)
        if (titleKnown and wantEarned) or (not titleKnown and wantUnearned) then
            local raw = getName(titleID)
            -- An unearned title is only worth listing if we can say how it is
            -- earned. Without a source achievement the row has no tooltip, no
            -- click, and no hint -- it just tells the player a title exists,
            -- which is not what the Incomplete filter is for. PvP ranks, quest
            -- and event titles have no achievement at all, so they never
            -- appear. Earned titles are always listed: they are applyable.
            local sourceAch = (not titleKnown)
                and self:GetTitleSourceAchievement(titleID) or nil
            if raw and raw ~= "" and (titleKnown or sourceAch) then
                local display = raw:gsub("%%s", ""):gsub("^%s+", ""):gsub("%s+$", "")
                if display == "" then display = raw end
                local entry = setmetatable({
                    name = display,
                    titleID = titleID,
                    nameLower = slower(display),
                }, TITLE_MT)
                -- Unearned titles cannot be applied, so they render inert
                -- (desaturated) and their click opens the source achievement.
                if not titleKnown then entry.titleUnearned = true end
                uiSearchData[#uiSearchData + 1] = entry
                needSources = needSources or not titleKnown
            end
        end
    end
    -- Warm the title -> achievement map only when unearned titles are actually
    -- listed, so the earned-only default never pays for the walk.
    if needSources then self:EnsureTitleSourceCache() end
    return true
end


function Database:PopulateDynamicGearSets()
    if not C_EquipmentSet or not C_EquipmentSet.GetEquipmentSetIDs then return false end

    local ids = C_EquipmentSet.GetEquipmentSetIDs()
    if type(ids) ~= "table" then return false end

    RemoveEntriesByCategory("Gear Set")

    local getInfo = C_EquipmentSet.GetEquipmentSetInfo
    if not getInfo then return false end

    -- Spec assignment is a spec INDEX (1..GetNumSpecializations), or nil when
    -- the set is not assigned to one. Verified:
    -- GetEquipmentSetAssignedSpec(setID) is the per-set getter;
    -- GetEquipmentSetForSpec is the reverse lookup and is not what we want.
    local getAssignedSpec = C_EquipmentSet.GetEquipmentSetAssignedSpec
    -- "all" (or unset) shows every set; a spec index shows only sets assigned
    -- to it. An unassigned set belongs to no spec, so it is not shown under
    -- one. Filtered here, at build time, like the mount filters.
    local specFilter = EasyFind and EasyFind.db and EasyFind.db.gearSetSpecFilter
    if specFilter == "all" then specFilter = nil end
    for _, setID in ipairs(ids) do
        Utils.SliceCheckpoint()
        local name, iconFileID = getInfo(setID)
        if name and name ~= "" then
            local assignedSpec
            if getAssignedSpec then
                local ok, spec = pcall(getAssignedSpec, setID)
                if ok then assignedSpec = spec end
            end
            if not specFilter or assignedSpec == specFilter then
                -- The spec's own icon, badged onto the set icon exactly as the
                -- Equipment Manager does it.
                local specIcon
                if assignedSpec and GetSpecializationInfo then
                    specIcon = select(4, GetSpecializationInfo(assignedSpec))
                end
                uiSearchData[#uiSearchData + 1] = setmetatable({
                    name = name,
                    icon = iconFileID,
                    gearSetID = setID,
                    gearSetSpec = assignedSpec,
                    gearSetSpecIcon = specIcon,
                    nameLower = slower(name),
                }, GEAR_SET_MT)
            end
        end
    end
    if self.ResetSearchCache then self:ResetSearchCache() end
    return true
end

function Database:PopulateDynamicOutfits()
    if not C_TransmogOutfitInfo or not C_TransmogOutfitInfo.GetOutfitsInfo then return false end

    RemoveEntriesByCategory("Outfit")
    local outfits = C_TransmogOutfitInfo.GetOutfitsInfo()
    if not outfits then return false end

    -- The player can give several outfits the same name; identical result
    -- rows then look like equipping picks the "wrong" one even though the
    -- click equips exactly the row's outfit. Suffix duplicates so each row
    -- is distinguishable and verifiable.
    local nameCounts = {}
    for i = 1, #outfits do
        local info = outfits[i]
        if info and not info.isDisabled and info.name then
            nameCounts[info.name] = (nameCounts[info.name] or 0) + 1
        end
    end
    local nameSeen = {}

    for index, info in ipairs(outfits) do
        if not info.isDisabled then
            local displayName = info.name
            if displayName and (nameCounts[displayName] or 0) > 1 then
                nameSeen[displayName] = (nameSeen[displayName] or 0) + 1
                displayName = displayName .. " (" .. nameSeen[displayName] .. ")"
            end
            local entry = setmetatable({
                name = displayName,
                icon = info.icon,
                outfitID = info.outfitID,
                outfitIndex = index,
                nameLower = slower(displayName),
            }, OUTFIT_MT)
            uiSearchData[#uiSearchData + 1] = entry
        end
    end
    return true
end

-- An extension's rows replace its category's (EasyFind.API providers);
-- none yet (its addon not loaded) leaves the category empty. scopedName:
-- some row's name is searched only under the provider's @scope.
function Database:ReplaceCategoryEntries(category, entries, scopedName)
    self.nameScopedCategories[category] = scopedName or nil
    RemoveEntriesByCategory(category)
    if not entries then return false end
    for i = 1, #entries do
        uiSearchData[#uiSearchData + 1] = entries[i]
    end
    self.rowsGen[category] = self.rowsGen[category] + 1
    return true
end

function Database:PopulateDynamicCommands()
    RemoveEntriesByCategory("Command")
    local entries = ns.SearchCommands and ns.SearchCommands.BuildCommandSearchData
        and ns.SearchCommands:BuildCommandSearchData()
    if not entries then return false end
    for i = 1, #entries do
        uiSearchData[#uiSearchData + 1] = entries[i]
    end
    return true
end

function Database:SyncTransmogSetFiltersFromUI()
    local db = EasyFind and EasyFind.db
    if not db then return end
    local getFilter = C_TransmogSets and (C_TransmogSets.GetBaseSetsFilter or C_TransmogSets.GetSetsFilter)
    if getFilter then
        -- Enum: 1=Collected, 2=Not Collected, 3=PvE, 4=PvP
        local ok1, v1 = pcall(getFilter, 1)
        local ok2, v2 = pcall(getFilter, 2)
        local ok3, v3 = pcall(getFilter, 3)
        local ok4, v4 = pcall(getFilter, 4)
        if ok1 then db.appearanceSetCollected = v1 end
        if ok2 then db.appearanceSetNotCollected = v2 end
        if ok3 then db.appearanceSetPvE = v3 end
        if ok4 then db.appearanceSetPvP = v4 end
    end
    -- Class is intentionally NOT read here. This runs on filter-menu open and as
    -- the Sets populate `pre`, both BEFORE our own class push settles, so reading
    -- the game's (stale, player-class) Sets filter would overwrite the user's
    -- chosen class every time -- the Items/Sets flip-flop. Game->db for the class
    -- comes from the SetTransmogSetsClassFilter forward hook instead.
end

-- Persisted transmog-set cache: the GetAllSets walk allocates a large
-- API-side table per set plus a per-set primary-appearance lookup for the
-- icon -- the single fattest provider in the warmledger. Base-set rows now
-- persist unfiltered (account-wide collection, so no guid key) and the
-- first populate of a session hydrates corpus stubs from the blob with
-- ZERO API calls; icons resolve lazily at render through the computed
-- field. Dirty repopulates after that (a real collection change, a filter
-- change) walk fresh and re-persist, exactly like the mount cache.
Corpora.TMOG_SET_ROW_SPEC = {
    { "transmogSetID" }, { "name" }, { "labelLower" }, { "descKw" },
    { "classMask" }, { "collected" },
}

-- Bug-compatible with the walk's old kw build (kwLen started at 3, so a
-- label overwrote "xmog" and a description overwrote "appearance"); the
-- bench identity gate holds only if the corpus reproduces it exactly.
Corpora.tmogKwBuf = {}
function Corpora.TmogSetRowKeywords(row)
    Corpora.tmogKwBuf[1] = "set"
    Corpora.tmogKwBuf[2] = "transmog"
    Corpora.tmogKwBuf[3] = "tmog"
    Corpora.tmogKwBuf[4] = "xmog"
    Corpora.tmogKwBuf[5] = "appearance"
    local n = 3
    local label = row.labelLower
    if label and label ~= "" then
        n = n + 1
        Corpora.tmogKwBuf[n] = label
    end
    if row.descKw then
        n = n + 1
        Corpora.tmogKwBuf[n] = row.descKw
    end
    if n < 5 then n = 5 end
    for i = #Corpora.tmogKwBuf, n + 1, -1 do Corpora.tmogKwBuf[i] = nil end
    return Corpora.tmogKwBuf
end

Corpora.TMOG_SET_COMPUTED = {
    keywords = function(stub)
        local kws = Corpora.TmogSetRowKeywords(stub)
        local copy = {}
        for i = 1, #kws do copy[i] = kws[i] end
        return copy
    end,
    icon = function(stub)
        local C = C_TransmogSets
        local GetSetPrimaryAppearances = C and C.GetSetPrimaryAppearances
        local GetSourceIcon = C_TransmogCollection and C_TransmogCollection.GetSourceIcon
        if not (GetSetPrimaryAppearances and GetSourceIcon) then return nil end
        local ok, appearances = pcall(GetSetPrimaryAppearances, stub.transmogSetID)
        local sourceID = ok and appearances and appearances[1] and appearances[1].appearanceID
        return sourceID and GetSourceIcon(sourceID) or nil
    end,
}

Corpora.tmogSetCacheHydrated = false

function Corpora.IsTransmogLabelPvP(labelLower)
    return sfind(labelLower, "pvp") or sfind(labelLower, "season")
        or sfind(labelLower, "gladiator") or sfind(labelLower, "aspirant")
        or sfind(labelLower, "combatant")
end

-- Push our filter choices into the wardrobe UI so the Sets panel matches;
-- runs on every populate, cache-hydrated or walked. Guarded against the
-- Core/Main.lua hooksecurefunc re-entering Populate.
function Corpora.SyncTransmogWardrobeFilters(classFilter, showCollected, showNotCollected, showPvE, showPvP)
    if C_TransmogSets.SetTransmogSetsClassFilter then
        EasyFind._tmogClassHookSuppress = true
        if not classFilter then
            local _, _, cid = UnitClass("player")
            if cid then C_TransmogSets.SetTransmogSetsClassFilter(cid) end
        elseif classFilter ~= "all" and type(classFilter) == "table" and classFilter.classID then
            C_TransmogSets.SetTransmogSetsClassFilter(classFilter.classID)
        end
        EasyFind._tmogClassHookSuppress = false
    end

    -- BaseSetsFilter enum: 1=Collected, 2=Not Collected, 3=PvE, 4=PvP
    local syncFilter = C_TransmogSets.SetBaseSetsFilter or C_TransmogSets.SetSetsFilter
    if syncFilter then
        pcall(syncFilter, 1, showCollected)
        pcall(syncFilter, 2, showNotCollected)
        pcall(syncFilter, 3, showPvE)
        pcall(syncFilter, 4, showPvP)
    end

    local wcf = _G["WardrobeCollectionFrame"]
    local scf = wcf and wcf.SetsCollectionFrame
    if scf and scf:IsShown() then
        if scf.SetDataSource then pcall(scf.SetDataSource, scf) end
        if scf.UpdateUI then pcall(scf.UpdateUI, scf) end
        if scf.Refresh then pcall(scf.Refresh, scf) end
    end
    if wcf and wcf.ClassDropdown and wcf.ClassDropdown.Update then
        pcall(wcf.ClassDropdown.Update, wcf.ClassDropdown)
    end
end

function Corpora.TransmogWantMask(classFilter)
    if not classFilter then
        local _, _, cid = UnitClass("player")
        return cid and lshift(1, cid - 1) or 0
    elseif classFilter == "all" then
        return nil
    elseif type(classFilter) == "table" and classFilter.classID then
        return lshift(1, classFilter.classID - 1)
    end
    return 0
end

-- The include filters over one row's plain fields; shared by the corpus
-- pass and the walk.
function Corpora.TmogRowWanted(row, wantMask, showCollected, showNotCollected, showPvE, showPvP)
    local cm = row.classMask or 0
    if wantMask and cm ~= 0 and cm >= 0 and band(cm, wantMask) == 0 then return false end
    local isPvP = Corpora.IsTransmogLabelPvP(row.labelLower or "")
    if not ((isPvP and showPvP) or (not isPvP and showPvE)) then return false end
    if not (showCollected and showNotCollected) then
        if row.collected and not showCollected then return false end
        if not row.collected and not showNotCollected then return false end
    end
    return true
end

function Corpora.InsertTransmogSetStubs(packed, wantMask, showCollected, showNotCollected, showPvE, showPvP)
    local corpus = Utils.GetCorpus("transmogSets")
    if not (corpus and corpus.packed == packed) then
        corpus = Utils.NewPackedCorpus(packed, Corpora.TMOG_SET_ROW_SPEC, TRANSMOG_SET_PROTO,
            { computed = Corpora.TMOG_SET_COMPUTED, keywordsFor = Corpora.TmogSetRowKeywords,
              keywordFields = { labelLower = true, descKw = true }, sliced = true })
        Utils.RegisterCorpus("transmogSets", corpus)
    end
    local inserted = 0
    corpus:EachRow(function(ri, row)
        if row.transmogSetID and row.name
           and Corpora.TmogRowWanted(row, wantMask, showCollected, showNotCollected, showPvE, showPvP) then
            uiSearchData[#uiSearchData + 1] = corpus:StubAt(ri)
            inserted = inserted + 1
        end
    end, nil, true)
    return inserted
end

function Database:PopulateDynamicTransmogSets()
    if not C_TransmogSets or not C_TransmogSets.GetAllSets then return false end

    RemoveEntriesWithField("transmogSetID")
    -- Without this, a query typed before repopulate (e.g. "cauldron" while
    -- Druid sets were active) reuses prevCandidates and misses the new entries.
    if self.ResetSearchCache then self:ResetSearchCache() end

    local db = EasyFind and EasyFind.db
    if not db then return false end
    local classFilter = db.appearanceSetClass
    local showCollected = not db or db.appearanceSetCollected ~= false
    local showNotCollected = not db or db.appearanceSetNotCollected ~= false
    local showPvE = not db or db.appearanceSetPvE ~= false
    local showPvP = not db or db.appearanceSetPvP ~= false

    Corpora.SyncTransmogWardrobeFilters(classFilter, showCollected, showNotCollected, showPvE, showPvP)

    local wantMask = Corpora.TransmogWantMask(classFilter)

    -- First populate of the session: serve from the persisted blob, no
    -- GetAllSets walk at all. Later dirty repopulates walk fresh.
    if not Corpora.tmogSetCacheHydrated then
        Corpora.tmogSetCacheHydrated = true
        local saved = db.transmogSetCache
        if type(saved) == "table" and db.transmogSetCacheVer == ns.TMOG_SET_CACHE_VER
           and type(saved.packed) == "string" and saved.packed ~= "" then
            if Corpora.InsertTransmogSetStubs(saved.packed, wantMask,
                showCollected, showNotCollected, showPvE, showPvP) > 0 then
                return true
            end
        end
    end

    local allSets = Database.AllTransmogSets()
    if not allSets then return false end

    local rows = {}
    for i = 1, #allSets do
        local setInfo = allSets[i]
        -- Variants share visuals with their base set and are not navigable
        -- in the Sets list.
        local isBaseSet = true
        if C_TransmogSets.GetBaseSetID then
            local bid = C_TransmogSets.GetBaseSetID(setInfo.setID)
            isBaseSet = not bid or bid == setInfo.setID
        end
        if isBaseSet and setInfo.name and setInfo.name ~= "" and not setInfo.hiddenUntilCollected then
            local labelLower = slower(setInfo.label or "")
            local descKw
            if setInfo.description and setInfo.description ~= "" then
                local descLower = slower(setInfo.description)
                if descLower ~= slower(setInfo.name) then descKw = descLower end
            end
            rows[#rows + 1] = {
                transmogSetID = setInfo.setID,
                name          = setInfo.name,
                labelLower    = labelLower,
                descKw        = descKw,
                classMask     = setInfo.classMask or 0,
                collected     = setInfo.collected and true or false,
            }
        end
    end

    local packed = Utils.PackRows(rows, Corpora.TMOG_SET_ROW_SPEC)
    db.transmogSetCache = { version = ns.TMOG_SET_CACHE_VER, packed = packed }
    db.transmogSetCacheVer = ns.TMOG_SET_CACHE_VER
    Corpora.InsertTransmogSetStubs(packed, wantMask, showCollected, showNotCollected, showPvE, showPvP)
    return true
end

-- Budget-sliced walk (the GetBaseSetID + row-build loop over every set in
-- the game); cache-hit sessions never reach it. Same generation-cancel
-- shape as the mount walk.
local tmogWalkGen = 0

function Database:PopulateDynamicTransmogSetsAsync(done)
    if not C_TransmogSets or not C_TransmogSets.GetAllSets then
        done(false)
        return
    end

    RemoveEntriesWithField("transmogSetID")
    if self.ResetSearchCache then self:ResetSearchCache() end

    local db = EasyFind and EasyFind.db
    if not db then
        done(false)
        return
    end
    local classFilter = db.appearanceSetClass
    local showCollected = not db or db.appearanceSetCollected ~= false
    local showNotCollected = not db or db.appearanceSetNotCollected ~= false
    local showPvE = not db or db.appearanceSetPvE ~= false
    local showPvP = not db or db.appearanceSetPvP ~= false

    Corpora.SyncTransmogWardrobeFilters(classFilter, showCollected, showNotCollected, showPvE, showPvP)

    local wantMask = Corpora.TransmogWantMask(classFilter)

    if not Corpora.tmogSetCacheHydrated then
        Corpora.tmogSetCacheHydrated = true
        local saved = db.transmogSetCache
        if type(saved) == "table" and db.transmogSetCacheVer == ns.TMOG_SET_CACHE_VER
           and type(saved.packed) == "string" and saved.packed ~= "" then
            if Corpora.InsertTransmogSetStubs(saved.packed, wantMask,
                showCollected, showNotCollected, showPvE, showPvP) > 0 then
                done(true)
                return
            end
        end
    end

    local allSets = Database.AllTransmogSets()
    if not allSets then
        done(false)
        return
    end

    tmogWalkGen = tmogWalkGen + 1
    local myGen = tmogWalkGen
    local rows = {}
    local i = 1
    local total = #allSets
    local budgetMs = 4
    local dps = debugprofilestop
    local function slice()
        if myGen ~= tmogWalkGen then
            done(false, "cancelled")
            return
        end
        local start = dps and dps() or 0
        local processed = 0
        while i <= total do
            local setInfo = allSets[i]
            i = i + 1
            local isBaseSet = true
            if C_TransmogSets.GetBaseSetID then
                local bid = C_TransmogSets.GetBaseSetID(setInfo.setID)
                isBaseSet = not bid or bid == setInfo.setID
            end
            if isBaseSet and setInfo.name and setInfo.name ~= "" and not setInfo.hiddenUntilCollected then
                local labelLower = slower(setInfo.label or "")
                local descKw
                if setInfo.description and setInfo.description ~= "" then
                    local descLower = slower(setInfo.description)
                    if descLower ~= slower(setInfo.name) then descKw = descLower end
                end
                rows[#rows + 1] = {
                    transmogSetID = setInfo.setID,
                    name          = setInfo.name,
                    labelLower    = labelLower,
                    descKw        = descKw,
                    classMask     = setInfo.classMask or 0,
                    collected     = setInfo.collected and true or false,
                }
            end
            processed = processed + 1
            if (dps and (dps() - start) >= budgetMs) or (not dps and processed >= 80) then
                Utils.SafeAfter(0, slice)
                return
            end
        end
        local packed = Utils.PackRows(rows, Corpora.TMOG_SET_ROW_SPEC)
        db.transmogSetCache = { version = ns.TMOG_SET_CACHE_VER, packed = packed }
        db.transmogSetCacheVer = ns.TMOG_SET_CACHE_VER
        Corpora.InsertTransmogSetStubs(packed, wantMask, showCollected, showNotCollected, showPvE, showPvP)
        done(true)
    end
    slice()
end


-- One transmog slot (default Head) is enumerated per populate. The whole-game
-- list is far too large (~3600 head visuals alone), so the slot + class + source
-- filters from the Appearances > Items menu scope it down to a searchable set.
function Database:PopulateDynamicAppearanceItems()
    local C = C_TransmogCollection
    if not C or not C.GetCategoryAppearances then return false end

    RemoveEntriesWithField("appearanceItemID")
    if self.ResetSearchCache then self:ResetSearchCache() end

    local db = EasyFind and EasyFind.db
    if not db then return false end

    local showCollected = db.appearanceItemCollected ~= false
    local showNotCollected = db.appearanceItemNotCollected == true
    if not showCollected and not showNotCollected then return true end

    local classFilter = db.appearanceItemClass
    local sourceFilters = db.appearanceItemSourceFilters

    -- An all-off source filter (every type disabled) would hide the entire
    -- collection -- never intended, usually an accidental Toggle All. Treat it
    -- as no filter and clear the stale state so the menu reflects all-on again.
    if type(sourceFilters) == "table" then
        local anyEnabled = false
        for st = 1, 12 do
            if _G["TRANSMOG_SOURCE_" .. st] and sourceFilters[st] ~= false then
                anyEnabled = true
                break
            end
        end
        if not anyEnabled then
            db.appearanceItemSourceFilters = nil
            sourceFilters = nil
        end
    end

    -- Push our class choice into the journal filter so the list matches the Items
    -- tab. Changing it refreshes the collection ASYNCHRONOUSLY: reading
    -- GetCategoryAppearances right after returns a stale/empty list (the wardrobe
    -- is mid-rebuild). So only set it when it actually differs, then DEFER -- the
    -- change fires TRANSMOG_COLLECTION_UPDATED, whose handler re-runs us once the
    -- per-class list has settled. Guarded against the Core hooksecurefunc re-entry.
    if C.SetClassFilter and C.GetClassFilter then
        local _, _, playerClassID = UnitClass("player")
        local targetClass = playerClassID
        if classFilter == "all" then
            targetClass = 0
        elseif type(classFilter) == "table" and classFilter.classID then
            targetClass = classFilter.classID
        end
        local okCur, currentClass = pcall(C.GetClassFilter)
        if targetClass and okCur and currentClass ~= targetClass then
            EasyFind._appItemClassHookSuppress = true
            pcall(C.SetClassFilter, targetClass)
            EasyFind._appItemClassHookSuppress = false
            -- Reverse sync: the transmog wardrobe does NOT auto-refresh on
            -- SetClassFilter (unlike the EJ on SetLootFilter), so push the change
            -- into the open Appearances > Items panel ourselves. Mirrors the Sets
            -- provider's wardrobe refresh (scf:UpdateUI + ClassDropdown:Update).
            local wcf = _G["WardrobeCollectionFrame"]
            if wcf then
                if wcf.ClassDropdown and wcf.ClassDropdown.Update then
                    pcall(wcf.ClassDropdown.Update, wcf.ClassDropdown)
                end
                local icf = wcf.ItemsCollectionFrame
                if icf and icf.RefreshVisualsList and icf.IsShown and icf:IsShown() then
                    pcall(icf.RefreshVisualsList, icf)
                end
            end
            -- Data now refreshing; the event re-run builds the settled list.
            -- Fallback in case TRANSMOG_COLLECTION_UPDATED doesn't arrive.
            EasyFind._appItemClassDeferred = true
            local database = self
            if Utils and Utils.SafeAfter then
                Utils.SafeAfter(0.7, function()
                    if EasyFind._appItemClassDeferred and database.RefreshDynamicCategory then
                        database:RefreshDynamicCategory("appearanceItems")
                    end
                end)
            end
            return true
        end
    end
    EasyFind._appItemClassDeferred = nil

    -- One slot at a time (default Head) so the slot filter keeps results
    -- focused. Stale/non-numeric saved values fall back to Head.
    local slot = db.appearanceItemSlot
    if type(slot) ~= "number" then
        slot = (Enum.TransmogCollectionType and Enum.TransmogCollectionType.Head) or 1
    end
    local slotCats = { slot }

    -- Appearance data is gated behind the on-demand Collections addon; until it
    -- loads, GetCategoryAppearances returns nothing. Load it once so search works
    -- even if the player never opened the Appearances journal this session. The
    -- TRANSMOG_COLLECTION_UPDATED handler re-runs us once the data settles.
    local probe = Database.CategoryAppearances(slotCats[1])
    if (not probe or #probe == 0) and C_AddOns and C_AddOns.LoadAddOn
       and not C_AddOns.IsAddOnLoaded("Blizzard_Collections") then
        pcall(C_AddOns.LoadAddOn, "Blizzard_Collections")
        probe = Database.CategoryAppearances(slotCats[1])
    end
    if not probe or #probe == 0 then return false end

    -- Arm the reverse slot-sync hooks now that Collections is loaded.
    if ns.Filters and ns.Filters.EnsureWardrobeItemSlotHooks then
        ns.Filters:EnsureWardrobeItemSlotHooks()
    end

    local GetSourceInfo = C.GetSourceInfo
    local GetSourceIcon = C.GetSourceIcon
    local getCatInfo = C.GetCategoryInfo

    for ci = 1, #slotCats do
        local catID = slotCats[ci]
        local appearances = Database.CategoryAppearances(catID)
        if appearances and #appearances > 0 then
            local slotName
            if getCatInfo then
                local okN, n = pcall(getCatInfo, catID)
                if okN and type(n) == "string" and n ~= "" then slotName = n end
            end
            local kw = { "appearance", "transmog", "tmog", "xmog" }
            if slotName then kw[#kw + 1] = slower(slotName) end

            for i = 1, #appearances do
                local app = appearances[i]
                -- Pre-skip appearances that can contribute no visible source
                -- (e.g. collected-only and this whole appearance is uncollected).
                local appOk = (app.isCollected and showCollected)
                    or (not app.isCollected and showNotCollected)
                if appOk and app.visualID then
                    local sources = Database.AppearanceSources(app.visualID, catID)
                    if sources then
                        -- One entry per source item, not per appearance. Items
                        -- that share a visual (e.g. "Cowl of Sina's Stalwarts"
                        -- and another cowl) are each searchable by their own
                        -- name, all navigating to the same appearance.
                        for s = 1, #sources do
                            local src = sources[s]
                            local collectedOk = (src.isCollected and showCollected)
                                or (not src.isCollected and showNotCollected)
                            local st = src.sourceType
                            local srcOk = not sourceFilters or not st or sourceFilters[st] ~= false
                            if collectedOk and srcOk then
                                local name
                                if GetSourceInfo and src.sourceID then
                                    local info = GetSourceInfo(src.sourceID)
                                    if info and info.name and info.name ~= "" then name = info.name end
                                end
                                if not name and src.itemID and GetItemInfo then
                                    name = GetItemInfo(src.itemID)
                                end
                                if name and name ~= "" then
                                    local icon = GetSourceIcon and src.sourceID and GetSourceIcon(src.sourceID)
                                    uiSearchData[#uiSearchData + 1] = setmetatable({
                                        name = name,
                                        nameLower = slower(name),
                                        appearanceItemID = src.sourceID,
                                        appearanceVisualID = app.visualID,
                                        appearanceSlot = catID,
                                        appearanceSlotName = slotName,
                                        icon = icon,
                                        keywords = kw,
                                    }, APPEARANCE_ITEM_MT)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return true
end

function Database:PopulateDynamicAppearanceItemsAsync(done)
    done = done or function() end
    if not Utils.SafeAfter then
        local ready = self:PopulateDynamicAppearanceItems()
        done(ready ~= false, ready == false and "cancelled" or nil)
        return
    end

    local C = C_TransmogCollection
    if not C or not C.GetCategoryAppearances then done(false, "cancelled"); return end

    RemoveEntriesWithField("appearanceItemID")
    if self.ResetSearchCache then self:ResetSearchCache() end

    local db = EasyFind and EasyFind.db
    if not db then done(false, "cancelled"); return end

    local showCollected = db.appearanceItemCollected ~= false
    local showNotCollected = db.appearanceItemNotCollected == true
    if not showCollected and not showNotCollected then done(true); return end

    local classFilter = db.appearanceItemClass
    local sourceFilters = db.appearanceItemSourceFilters

    if type(sourceFilters) == "table" then
        local anyEnabled = false
        for st = 1, 12 do
            if _G["TRANSMOG_SOURCE_" .. st] and sourceFilters[st] ~= false then
                anyEnabled = true
                break
            end
        end
        if not anyEnabled then
            db.appearanceItemSourceFilters = nil
            sourceFilters = nil
        end
    end

    if C.SetClassFilter and C.GetClassFilter then
        local _, _, playerClassID = UnitClass("player")
        local targetClass = playerClassID
        if classFilter == "all" then
            targetClass = 0
        elseif type(classFilter) == "table" and classFilter.classID then
            targetClass = classFilter.classID
        end
        local okCur, currentClass = pcall(C.GetClassFilter)
        if targetClass and okCur and currentClass ~= targetClass then
            EasyFind._appItemClassHookSuppress = true
            pcall(C.SetClassFilter, targetClass)
            EasyFind._appItemClassHookSuppress = false
            local wcf = _G["WardrobeCollectionFrame"]
            if wcf then
                if wcf.ClassDropdown and wcf.ClassDropdown.Update then
                    pcall(wcf.ClassDropdown.Update, wcf.ClassDropdown)
                end
                local icf = wcf.ItemsCollectionFrame
                if icf and icf.RefreshVisualsList and icf.IsShown and icf:IsShown() then
                    pcall(icf.RefreshVisualsList, icf)
                end
            end
            EasyFind._appItemClassDeferred = true
            local database = self
            Utils.SafeAfter(0.7, function()
                if EasyFind._appItemClassDeferred and database.RefreshDynamicCategory then
                    database:RefreshDynamicCategory("appearanceItems")
                end
            end)
            done(true)
            return
        end
    end
    EasyFind._appItemClassDeferred = nil

    local slot = db.appearanceItemSlot
    if type(slot) ~= "number" then
        slot = (Enum.TransmogCollectionType and Enum.TransmogCollectionType.Head) or 1
    end

    local probe = Database.CategoryAppearances(slot)
    if (not probe or #probe == 0) and C_AddOns and C_AddOns.LoadAddOn
       and not C_AddOns.IsAddOnLoaded("Blizzard_Collections") then
        pcall(C_AddOns.LoadAddOn, "Blizzard_Collections")
        probe = Database.CategoryAppearances(slot)
    end
    if not probe or #probe == 0 then done(false, "cancelled"); return end

    if ns.Filters and ns.Filters.EnsureWardrobeItemSlotHooks then
        ns.Filters:EnsureWardrobeItemSlotHooks()
    end

    local GetSourceInfo = C.GetSourceInfo
    local GetSourceIcon = C.GetSourceIcon
    local getCatInfo = C.GetCategoryInfo
    if not C.GetAppearanceSources then done(false, "cancelled"); return end

    local appearances = Database.CategoryAppearances(slot)
    if not appearances or #appearances == 0 then done(false, "cancelled"); return end

    local slotName
    if getCatInfo then
        local okN, n = pcall(getCatInfo, slot)
        if okN and type(n) == "string" and n ~= "" then slotName = n end
    end
    local kw = { "appearance", "transmog", "tmog", "xmog" }
    if slotName then kw[#kw + 1] = slower(slotName) end

    local appIndex = 1
    local sources
    local sourceIndex = 1
    local app
    local budgetMs = 3

    local function scheduleStep(step)
        Utils.SafeAfter(0, function()
            local ok, err = xpcall(step, Utils.ErrorHandler)
            if not ok then done(false, err) end
        end)
    end

    local function step()
        local start = debugprofilestop and debugprofilestop() or 0
        while appIndex <= #appearances do
            if not sources then
                app = appearances[appIndex]
                local appOk = app and ((app.isCollected and showCollected)
                    or (not app.isCollected and showNotCollected))
                sources = appOk and app.visualID and Database.AppearanceSources(app.visualID, slot) or false
                sourceIndex = 1
            end

            if sources and sources ~= false then
                while sourceIndex <= #sources do
                    local src = sources[sourceIndex]
                    sourceIndex = sourceIndex + 1
                    local collectedOk = src and ((src.isCollected and showCollected)
                        or (not src.isCollected and showNotCollected))
                    local st = src and src.sourceType
                    local srcOk = not sourceFilters or not st or sourceFilters[st] ~= false
                    if collectedOk and srcOk then
                        local name
                        if GetSourceInfo and src.sourceID then
                            local info = GetSourceInfo(src.sourceID)
                            if info and info.name and info.name ~= "" then name = info.name end
                        end
                        if not name and src.itemID and GetItemInfo then
                            name = GetItemInfo(src.itemID)
                        end
                        if name and name ~= "" then
                            local icon = GetSourceIcon and src.sourceID and GetSourceIcon(src.sourceID)
                            uiSearchData[#uiSearchData + 1] = setmetatable({
                                name = name,
                                nameLower = slower(name),
                                appearanceItemID = src.sourceID,
                                appearanceVisualID = app.visualID,
                                appearanceSlot = slot,
                                appearanceSlotName = slotName,
                                icon = icon,
                                keywords = kw,
                            }, APPEARANCE_ITEM_MT)
                        end
                    end
                    if debugprofilestop and (debugprofilestop() - start) >= budgetMs then
                        scheduleStep(step)
                        return
                    end
                end
            end

            appIndex = appIndex + 1
            sources = nil
            app = nil
            if debugprofilestop and (debugprofilestop() - start) >= budgetMs then
                scheduleStep(step)
                return
            end
        end
        done(true)
    end

    scheduleStep(step)
end

local function AppendClassSpecPairs(specPairs, classID)
    for _, specID in ipairs(ClassSpecIDs(classID)) do
        specPairs[#specPairs + 1] = { classID = classID, specID = specID }
    end
end

local function AppendAllClassSpecPairs(specPairs)
    for classIdx = 1, GetNumClasses() do
        local _, _, classID = GetClassInfo(classIdx)
        if classID then
            AppendClassSpecPairs(specPairs, classID)
        end
    end
end

local function BuildLootSpecPairs(scanAllSpecs)
    local specPairs = {}
    if scanAllSpecs then
        AppendAllClassSpecPairs(specPairs)
    else
        local lootFilter = EasyFind.db.lootFilter
        if not lootFilter then
            local _, _, cid = UnitClass("player")
            local si = GetSpecialization and GetSpecialization()
            local sid = si and GetSpecializationInfo and GetSpecializationInfo(si)
            if cid and sid then
                specPairs[1] = { classID = cid, specID = sid }
            elseif cid then
                -- Unspecced character (below level 10): class-wide, so low
                -- alts still get loot results instead of an empty scan plan.
                AppendClassSpecPairs(specPairs, cid)
            end
        elseif lootFilter == "all" then
            AppendAllClassSpecPairs(specPairs)
        elseif lootFilter.specID then
            specPairs[1] = { classID = lootFilter.classID, specID = lootFilter.specID }
        elseif lootFilter.classID then
            AppendClassSpecPairs(specPairs, lootFilter.classID)
        end
    end
    return specPairs
end

local function GetLootSpecsToScan(specPairs)
    local needScan = {}
    for _, sp in ipairs(specPairs) do
        local key = sp.classID .. "-" .. sp.specID
        if not lootSpecsScanned[key] then
            needScan[#needScan + 1] = sp
        end
    end
    return needScan
end

local function GetLootDiffPairs(isRaid)
    local diffPairs = {}
    local st = isRaid and "raid" or "dungeon"
    for diffKey, ids in pairs(LOOT_DIFF_IDS) do
        if ids[st] then
            diffPairs[#diffPairs + 1] = { key = diffKey, id = ids[st] }
        end
    end
    return diffPairs
end

function Database:HydrateCachedLoot()
    if lootSearchDataHydrated then return false end
    HydratePersistedLootCache()
    if not Corpora.HasLootCache() then return false end

    local specPairs = BuildLootSpecPairs(false)
    if #specPairs == 0 then return false end

    local needScan = GetLootSpecsToScan(specPairs)
    RebuildLootSearchData()
    if #needScan == 0 and self.MarkDynamicProviderLoaded then
        self:MarkDynamicProviderLoaded("loot")
    end
    return true
end

local function CacheLootInfo(database, lootInfo, inst, encName, encID, diff, sp, spKey, GetItemInfoInstantFn)
    local itemID = lootInfo.itemID
    if not itemID then return end
    local cached = lootItemCache[itemID]
    if cached then
        local changed = false
        local foundSp = false
        for _, sk in ipairs(cached._cachedSpecs) do
            if sk == spKey then foundSp = true; break end
        end
        if not foundSp then
            cached._cachedSpecs[#cached._cachedSpecs + 1] = spKey
            changed = true
        end

        local foundDf = false
        for _, dk in ipairs(cached._cachedDiffs) do
            if dk == diff.key then foundDf = true; break end
        end
        if not foundDf then
            cached._cachedDiffs[#cached._cachedDiffs + 1] = diff.key
            if lootInfo.link and cached.lootItemLinks then
                cached.lootItemLinks[diff.key] = lootInfo.link
            end
            changed = true
        end
        return changed
    end

    local itemName = lootInfo.name
    if not itemName or itemName == "" then return end
    local _, _, subTypeName, equipLoc, instIcon, classID, subclassID = GetItemInfoInstantFn(itemID)
    if not (equipLoc and SLOT_KEYWORDS[equipLoc]) and lootInfo.filterType then
        equipLoc = FILTER_TO_INVTYPE[lootInfo.filterType] or equipLoc
    end
    local slotKws = {}
    local slotKwVals = equipLoc and SLOT_KEYWORDS[equipLoc]
    if slotKwVals then
        for _, w in ipairs(slotKwVals) do slotKws[#slotKws + 1] = w end
    end
    if classID == 2 then   -- Enum.ItemClass.Weapon
        local weaponWords = Database.WEAPON_KEYWORDS[subclassID]
        if weaponWords then
            for _, w in ipairs(weaponWords) do slotKws[#slotKws + 1] = w end
        end
        if type(subTypeName) == "string" and GetLocale() ~= "enUS" then
            for w in slower(subTypeName):gmatch("[^%s%-]+") do slotKws[#slotKws + 1] = w end
        end
    end

    local sourceKws = {}
    if encName then
        for w in encName:lower():gmatch("%a+") do sourceKws[#sourceKws + 1] = w end
    end
    if inst.name then
        for w in inst.name:lower():gmatch("%a+") do sourceKws[#sourceKws + 1] = w end
        local abbrs = Database.InstanceAbbrs(slower(inst.name))
        if abbrs then
            for i = 1, #abbrs do sourceKws[#sourceKws + 1] = abbrs[i] end
        end
    end
    local wings = encName and Database.BOSS_WING_WORDS[slower(encName)]
    if wings then
        for i = 1, #wings do sourceKws[#sourceKws + 1] = wings[i] end
    end

    local itemLinks = {}
    if lootInfo.link then itemLinks[diff.key] = lootInfo.link end
    local entry = setmetatable({
        name = itemName,
        nameLower = slower(itemName),
        icon = lootInfo.icon or instIcon,
        itemID = itemID,
        keywords = EMPTY_KEYWORDS,
        lootSlotKw = slotKws,
        lootSourceKw = sourceKws,
        lootStatKw = {},
        lootItemLinks = itemLinks,
        lootSlotName = equipLoc and SLOT_DISPLAY[equipLoc],
        _cachedSpecs = { spKey },
        _cachedDiffs = { diff.key },
    }, GetLootEncounterMT(encID, inst.id, encName, inst.name, inst.isRaid))

    if lootInfo.link then
        database:EnrichLootStats(entry)
    end
    lootItemCache[itemID] = entry
    return true
end

function Database:CancelDynamicScans(includeBosses)
    lootScanGeneration = lootScanGeneration + 1
    if includeBosses then
        bossScanGeneration = bossScanGeneration + 1
    end
end

-- scanAllSpecs=true pre-caches every class/spec combo (loading screen path).
-- The clients with no journal ship bosses and loot in Database/Loot_*.lua.
function Corpora.StaticInstances()
    local insts = {}
    for _, e in ipairs(ns.FOREVER_INSTANCES or {}) do insts[e.id] = insts[e.id] or e end
    return insts
end

function Corpora.StaticInstanceName(inst, e)
    local zone = GetRealZoneText and GetRealZoneText(inst)
    return (zone and zone ~= "") and zone or (e and e.n)
end

function Corpora.StaticBossName(boss)
    local names = ns.STATIC_LOOT_BOSS_NAMES
    return names and names[boss.enc] or boss.boss
end

-- A boss with a heroic mode (TBC's dungeons) lists each mode's loot.
Corpora.STATIC_DIFF = { any = { key = "*" }, normal = { key = "normal" }, heroic = { key = "heroic" } }
local function PopulateStaticLoot(database)
    local names = ns.STATIC_LOOT_NAMES or {}
    local insts = Corpora.StaticInstances()
    local GetName = C_Item and C_Item.GetItemNameByID
    for _, boss in ipairs(ns.STATIC_LOOT) do
        Utils.SliceCheckpoint()
        local e = insts[boss.inst]
        local inst = { id = boss.inst, name = Corpora.StaticInstanceName(boss.inst, e), isRaid = e and e.raid or false }
        local bossName = Corpora.StaticBossName(boss)
        local diffs = Corpora.STATIC_DIFF
        for _, list in ipairs({ { boss.items, boss.heroic and diffs.normal or diffs.any }, { boss.heroic or {}, diffs.heroic } }) do
            for _, itemID in ipairs(list[1]) do
                local name = (GetName and GetName(itemID)) or names[itemID]
                CacheLootInfo(database, { itemID = itemID, name = name }, inst, bossName, boss.enc, list[2], nil, "*",
                    GetItemInfoInstant)
            end
        end
    end
    -- A dungeon's own trash drops, each with its wings' words ("armory
    -- priest loot": the Armory's only boss drops no caster gear).
    local trashNames = ns.STATIC_TRASH_NAMES or {}
    local wingWords = Database.WING_WORDS or {}
    for instID, list in pairs(ns.STATIC_TRASH or {}) do
        Utils.SliceCheckpoint()
        local e = insts[instID]
        local inst = { id = instID, name = Corpora.StaticInstanceName(instID, e), isRaid = e and e.raid or false }
        for id, wings in list:gmatch("(%d+):?([%a.]*)") do
            local itemID = tonumber(id)
            if not rawget(lootItemCache, itemID) then
                local name = (GetName and GetName(itemID)) or trashNames[itemID]
                CacheLootInfo(database, { itemID = itemID, name = name }, inst, L["LOOT_TRASH"], nil,
                    Corpora.STATIC_DIFF.any, nil, "*", GetItemInfoInstant)
                local entry = rawget(lootItemCache, itemID)
                local kws = entry and entry.lootSourceKw
                if kws then
                    for wing in wings:gmatch("[^.]+") do
                        for _, word in ipairs(wingWords[wing] or {}) do kws[#kws + 1] = word end
                    end
                end
            end
        end
    end
    RebuildLootSearchData()
end

function Database:PopulateDynamicLoot(scanAllSpecs)
    if InCombatLockdown() then return false end
    if ns.STATIC_LOOT and not (ns.Caps and ns.Caps.journal) then
        PopulateStaticLoot(self)
        return
    end
    HydratePersistedLootCache()

    local specPairs = BuildLootSpecPairs(scanAllSpecs)
    if #specPairs == 0 then return false end

    local needScan = GetLootSpecsToScan(specPairs)

    if #needScan == 0 then
        RebuildLootSearchData()
        return
    end

    -- EJ loot tables require the UI loaded first.
    if not EncounterJournal then
        if not (ns.Caps and ns.Caps.journal) then return end
        EncounterJournal_LoadUI()
    end

    local EJ_GetCurrentTier     = EJ("GetCurrentTier")
    local EJ_SelectTier         = EJ("SelectTier")
    local EJ_GetInstanceByIndex = EJ("GetInstanceByIndex")
    local EJ_SelectInstance     = EJ("SelectInstance")
    local EJ_GetEncounterInfoByIndex = EJ("GetEncounterInfoByIndex")
    local EJ_SelectEncounter    = EJ("SelectEncounter")
    local EJ_SetDifficulty      = EJ("SetDifficulty")
    local EJ_SetLootFilter      = EJ("SetLootFilter")
    local EJ_SetSlotFilter      = EJ("SetSlotFilter")
    local EJ_GetLootInfoByIndex = EJ("GetLootInfoByIndex")
    local EJ_GetNumLoot         = EJ("GetNumLoot")

    if not EJ_GetCurrentTier or not EJ_GetInstanceByIndex or not EJ_GetLootInfoByIndex then
        Utils.DebugPrint("Loot scan aborted: EJ APIs not available")
        return false
    end

    -- Bump generation so any in-flight staggered scan aborts.
    lootScanGeneration = lootScanGeneration + 1
    local myGen = lootScanGeneration

    -- Suppress EJ UI events during scan.
    local ejFrame = _G["EncounterJournal"]
    local savedOnEvent
    if ejFrame then
        savedOnEvent = ejFrame:GetScript("OnEvent")
        ejFrame:SetScript("OnEvent", nil)
    end

    local savedTier = EJ_GetCurrentTier and EJ_GetCurrentTier()

    local instances = {}
    local function collectInstances(isRaid)
        local idx = 1
        while true do
            local instID, instName = EJ_GetInstanceByIndex(idx, isRaid)
            if not instID then break end
            instances[#instances + 1] = { id = instID, name = instName, isRaid = isRaid }
            idx = idx + 1
        end
    end
    collectInstances(false)
    collectInstances(true)

    for _, inst in ipairs(instances) do
        if myGen ~= lootScanGeneration then break end
        EJ_SelectInstance(inst.id)
        local diffPairs = GetLootDiffPairs(inst.isRaid)

        local encIdx = 1
        while true do
            local encName, _, encID = EJ_GetEncounterInfoByIndex(encIdx)
            if not encName then break end

            for _, diff in ipairs(diffPairs) do
                for _, sp in ipairs(needScan) do
                    local spKey = sp.classID .. "-" .. sp.specID
                    EJ_SelectInstance(inst.id)
                    EJ_SelectEncounter(encID)
                    if EJ_SetDifficulty then
                        EJ_SetDifficulty(diff.id)
                    end
                    if EJ_SetSlotFilter then
                        EJ_SetSlotFilter(Enum.ItemSlotFilterType.NoFilter)
                    end
                    if EJ_SetLootFilter then
                        EasyFind._lootFilterHookSuppress = true
                        EJ_SetLootFilter(sp.classID, sp.specID)
                        EasyFind._lootFilterHookSuppress = false
                    end

                    -- Count-driven like Blizzard's own reader: the count call
                    -- also issues the server request for this encounter's
                    -- loot, so even a cold pass primes a later attempt.
                    local numLoot = EJ_GetNumLoot and EJ_GetNumLoot() or 0
                    for li = 1, numLoot do
                        local lootInfo = EJ_GetLootInfoByIndex(li)
                        if lootInfo and lootInfo.name then
                            CacheLootInfo(Database, lootInfo, inst, encName, encID, diff, sp, spKey, GetItemInfoInstant)
                        end
                    end
                end
            end
            encIdx = encIdx + 1
        end
    end

    if savedTier and EJ_SelectTier then EJ_SelectTier(savedTier) end
    if ejFrame and savedOnEvent then ejFrame:SetScript("OnEvent", savedOnEvent) end
    -- This synchronous fallback cannot wait for EJ_LOOT_DATA_RECIEVED, so it
    -- cannot tell a cold journal from genuinely empty loot. It keeps what it
    -- caches but never marks specs as scanned; the async path (the one that
    -- always runs in practice) certifies them once its reads resolve.
    PersistLootCache()
    RebuildLootSearchData()
    -- Restore the EJ loot filter to the user's choice; the scan swept it across
    -- specs, so the journal would otherwise show the last-scanned spec.
    Database:SyncEJLootFilter()
    Utils.SafeAfter(0, function()
        Utils.GCStep(1)
    end)
end

function Database:PopulateDynamicLootAsync(done, scanAllSpecs)
    if InCombatLockdown() then done(false, "cancelled"); return end
    if ns.STATIC_LOOT and not (ns.Caps and ns.Caps.journal) then
        PopulateStaticLoot(self)
        done(true)
        return
    end
    HydratePersistedLootCache()
    if not Utils.SafeAfter then
        local ready = self:PopulateDynamicLoot(scanAllSpecs)
        done(ready ~= false, ready == false and "cancelled" or nil)
        return
    end

    local specPairs = BuildLootSpecPairs(scanAllSpecs)
    if #specPairs == 0 then
        done(false, "cancelled")
        return
    end

    local needScan = GetLootSpecsToScan(specPairs)
    if #needScan == 0 then
        RebuildLootSearchData()
        done(true)
        return
    end

    if not EncounterJournal then
        if not (ns.Caps and ns.Caps.journal) then return end
        EncounterJournal_LoadUI()
    end

    local EJ_GetCurrentTier     = EJ("GetCurrentTier")
    local EJ_SelectTier         = EJ("SelectTier")
    local EJ_GetInstanceByIndex = EJ("GetInstanceByIndex")
    local EJ_SelectInstance     = EJ("SelectInstance")
    local EJ_GetEncounterInfoByIndex = EJ("GetEncounterInfoByIndex")
    local EJ_SelectEncounter    = EJ("SelectEncounter")
    local EJ_SetDifficulty      = EJ("SetDifficulty")
    local EJ_SetLootFilter      = EJ("SetLootFilter")
    local EJ_SetSlotFilter      = EJ("SetSlotFilter")
    local EJ_GetLootInfoByIndex = EJ("GetLootInfoByIndex")
    -- EJ_GetNumLoot is what makes the client REQUEST the selected
    -- encounter's loot list from the server; reading items blind never
    -- triggers the fetch, which is how scans stayed cold forever.
    -- EJ_IsLootListOutOfDate disambiguates "empty" from "still loading".
    local EJ_GetNumLoot         = EJ("GetNumLoot")
    local EJ_IsLootListOutOfDate = EJ("IsLootListOutOfDate")

    if not EJ_GetCurrentTier or not EJ_GetInstanceByIndex or not EJ_GetLootInfoByIndex
       or not EJ_GetNumLoot then
        done(false, "cancelled")
        return
    end

    lootScanGeneration = lootScanGeneration + 1
    local myGen = lootScanGeneration
    local ejFrame = _G["EncounterJournal"]
    local savedOnEvent
    if ejFrame then
        savedOnEvent = ejFrame:GetScript("OnEvent")
        ejFrame:SetScript("OnEvent", nil)
    end
    local savedTier = EJ_GetCurrentTier and EJ_GetCurrentTier()

    local instances = {}
    local function collectInstances(isRaid)
        local idx = 1
        while true do
            local instID, instName = EJ_GetInstanceByIndex(idx, isRaid)
            if not instID then break end
            instances[#instances + 1] = { id = instID, name = instName, isRaid = isRaid }
            idx = idx + 1
        end
    end
    collectInstances(false)
    collectInstances(true)

    local state = {
        instIdx = 1,
        encIdx = 1,
        diffIdx = 1,
        specIdx = 1,
        lootIdx = 1,
        diffPairs = nil,
        encName = nil,
        encID = nil,
        prepared = false,
        waiting = false,
        waitDeadline = nil,
        lootDataDirty = false,
    }
    local GetItemInfoInstantFn = GetItemInfoInstant
    local budgetMs = 4
    local partialLootChanged = false
    -- Cumulative, unlike partialLootChanged which resets on every budget
    -- flush: did this sweep cache anything at all?
    local sweepCachedAny = false
    -- True when any cell gave up waiting for journal data or had pending
    -- item slots: the sweep's results are kept (partial data is real data)
    -- but the specs are NOT marked scanned, so a later session retries
    -- instead of permanently trusting a cold-journal snapshot.
    local scanIncomplete = false

    if not lootEventFrame then
        lootEventFrame = CreateFrame("Frame")
        lootEventFrame:RegisterEvent("EJ_LOOT_DATA_RECIEVED")
        lootEventFrame:SetScript("OnEvent", function()
            if activeLootScan then activeLootScan.lootDataDirty = true end
        end)
    end
    activeLootScan = state

    local function finish(changed, err)
        if activeLootScan == state then activeLootScan = nil end
        if savedTier and EJ_SelectTier then EJ_SelectTier(savedTier) end
        if ejFrame and savedOnEvent then ejFrame:SetScript("OnEvent", savedOnEvent) end
        if changed and scanIncomplete and not sweepCachedAny
           and not Corpora.HasLootCache() then
            -- Entirely cold sweep AND no usable cache at all: report a
            -- transient failure so the provider is not marked loaded for
            -- the session pinned to an empty category; a later search
            -- retries the scan. When a hydrated cache exists, fall through
            -- instead: its data must be rebuilt into search even if this
            -- sweep added nothing new.
            Database:SyncEJLootFilter()
            done(false, "cancelled")
            return
        end
        if changed then
            if not scanIncomplete then
                for _, sp in ipairs(needScan) do
                    lootSpecsScanned[sp.classID .. "-" .. sp.specID] = true
                end
            end
            PersistLootCache()
            RebuildLootSearchData()
            Database:SyncEJLootFilter()
            Utils.GCStep(1)
        end
        done(changed, err)
    end

    local function step()
        if myGen ~= lootScanGeneration then
            finish(false, "cancelled")
            return
        end

        local start = debugprofilestop and debugprofilestop() or 0
        while true do
            local inst = instances[state.instIdx]
            if not inst then
                finish(true)
                return
            end

            if not state.diffPairs then
                EJ_SelectInstance(inst.id)
                state.diffPairs = GetLootDiffPairs(inst.isRaid)
                state.encIdx = 1
                state.diffIdx = 1
                state.specIdx = 1
                state.lootIdx = 1
                state.prepared = false
            end

            if not state.encName then
                local encName, _, encID = EJ_GetEncounterInfoByIndex(state.encIdx)
                if not encName then
                    state.instIdx = state.instIdx + 1
                    state.diffPairs = nil
                    state.encName = nil
                    state.encID = nil
                    state.prepared = false
                else
                    state.encName = encName
                    state.encID = encID
                end
            elseif not state.diffPairs[state.diffIdx] then
                state.encIdx = state.encIdx + 1
                state.diffIdx = 1
                state.specIdx = 1
                state.lootIdx = 1
                state.encName = nil
                state.encID = nil
                state.prepared = false
            elseif not needScan[state.specIdx] then
                state.diffIdx = state.diffIdx + 1
                state.specIdx = 1
                state.lootIdx = 1
                state.prepared = false
            elseif state.waiting then
                -- Holding on a cell whose loot list the client reported as
                -- out of date: the EJ_GetNumLoot call in prepare requested
                -- it from the server, now wait for the arrival event.
                if state.lootDataDirty then
                    -- Data landed: re-assert the selection and re-evaluate
                    -- this same cell.
                    state.lootDataDirty = false
                    state.waiting = false
                    state.prepared = false
                elseif GetTime() > state.waitDeadline then
                    -- Nothing arrived in time: skip the cell, keep whatever
                    -- the sweep does collect, but refuse to certify the
                    -- specs as scanned.
                    scanIncomplete = true
                    state.waiting = false
                    state.waitDeadline = nil
                    state.specIdx = state.specIdx + 1
                    state.lootIdx = 1
                    state.prepared = false
                else
                    Utils.SafeAfter(0.1, function()
                        local ok, err = xpcall(step, Utils.ErrorHandler)
                        if not ok then finish(false, err) end
                    end)
                    return
                end
            else
                local diff = state.diffPairs[state.diffIdx]
                local sp = needScan[state.specIdx]
                local spKey = sp.classID .. "-" .. sp.specID
                if not state.prepared then
                    EJ_SelectInstance(inst.id)
                    EJ_SelectEncounter(state.encID)
                    if EJ_SetDifficulty then EJ_SetDifficulty(diff.id) end
                    if EJ_SetSlotFilter then EJ_SetSlotFilter(Enum.ItemSlotFilterType.NoFilter) end
                    if EJ_SetLootFilter then
                        EasyFind._lootFilterHookSuppress = true
                        EJ_SetLootFilter(sp.classID, sp.specID)
                        EasyFind._lootFilterHookSuppress = false
                    end
                    state.lootIdx = 1
                    -- The count call doubles as the server request for this
                    -- encounter's loot list (this is how Blizzard's own UI
                    -- reads it; item probes alone never trigger the fetch).
                    state.cellNum = EJ_GetNumLoot()
                    state.cellStale = EJ_IsLootListOutOfDate and EJ_IsLootListOutOfDate() or false
                    state.cellPending = false
                    state.prepared = true
                end

                if state.cellStale then
                    -- List not authoritative yet: hold for the event. The
                    -- deadline is set once per cell and survives retries.
                    state.waiting = true
                    if not state.waitDeadline then
                        state.waitDeadline = GetTime() + 1.5
                    end
                else
                    local processed = 0
                    while processed < 8 do
                        if state.lootIdx > (state.cellNum or 0) then
                            -- Cell complete. A fresh list with count 0 is
                            -- PROVABLY empty (spec/difficulty with no
                            -- loot), so it neither waits nor taints the
                            -- certification.
                            if state.cellPending then scanIncomplete = true end
                            state.waitDeadline = nil
                            state.specIdx = state.specIdx + 1
                            state.lootIdx = 1
                            state.prepared = false
                            break
                        end
                        local lootInfo = EJ_GetLootInfoByIndex(state.lootIdx)
                        if lootInfo and lootInfo.name and lootInfo.itemID then
                            if CacheLootInfo(self, lootInfo, inst, state.encName, state.encID, diff, sp, spKey, GetItemInfoInstantFn) then
                                partialLootChanged = true
                                sweepCachedAny = true
                            end
                        else
                            -- Slot exists per the count but its item data
                            -- is still pending: keep going, remember the
                            -- gap so the specs are not certified.
                            state.cellPending = true
                        end
                        state.lootIdx = state.lootIdx + 1
                        processed = processed + 1
                    end
                end
            end

            if debugprofilestop and (debugprofilestop() - start) >= budgetMs then
                if partialLootChanged then
                    partialLootChanged = false
                    RebuildLootSearchData()
                    if self.SchedulePartialSearchRefresh then
                        -- 750ms, not snappier: each refresh is a full cold
                        -- re-score plus render (the cache is reset), and a
                        -- first-time scan flushes for minutes; at 150ms the
                        -- refresh stream alone drags the frame rate down
                        -- while a loot search is open.
                        self:SchedulePartialSearchRefresh(750)
                    end
                end
                Utils.SafeAfter(0, function()
                    local ok, err = xpcall(step, Utils.ErrorHandler)
                    if not ok then finish(false, err) end
                end)
                return
            end
        end
    end

    Utils.SafeAfter(0, function()
        local ok, err = xpcall(step, Utils.ErrorHandler)
        if not ok then finish(false, err) end
    end)
end

-- Shipped profession data (Database/ProfessionData.lua) stores recipe IDs
-- grouped by expansion page. recipeIDs are
-- spellIDs, so a recipe's name, icon, and learned-status resolve live. Search
-- only materializes recipes on the pages the character OWNS, filtered by the
-- Show Learned / Show Unlearned toggles -- so a Midnight-only crafter never
-- sees recipes from expansions they don't have, and unlearned-but-trainable
-- recipes DO show when Show Unlearned is on.
local C_SpellBook = C_SpellBook
local IsPlayerSpell = IsPlayerSpell
local getRecipeInfo = C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo

-- Measured across crafting AND gathering:
-- C_SpellBook.IsSpellKnown and IsPlayerSpell both scored 0 false pos / 0 false
-- neg vs the window's own learned flag; bare IsSpellKnown and
-- IsRecipeProfessionLearned did NOT. Fail OPEN (treat as learned) if neither
-- exists.
local function IsRecipeLearned(recipeID)
    if C_SpellBook and C_SpellBook.IsSpellKnown then
        local ok, known = pcall(C_SpellBook.IsSpellKnown, recipeID)
        if ok then return known end
    end
    if IsPlayerSpell then
        local ok, known = pcall(IsPlayerSpell, recipeID)
        if ok then return known end
    end
    return true
end
Database.IsRecipeLearned = IsRecipeLearned

-- Decode (and memoize) one expansion page's comma-joined recipe-ID string into
-- a number array. Only ever called for OWNED pages, so decode cost is bounded
-- to what the character actually has.
local function PageRecipeIDs(profData, pageID)
    local byPage = profData.recipesByPage
    if not byPage then return nil end
    profData._pageCache = profData._pageCache or {}
    local cached = profData._pageCache[pageID]
    if cached then return cached end
    local packed = byPage[pageID]
    if not packed then return nil end
    local ids = {}
    for id in packed:gmatch("%d+") do
        ids[#ids + 1] = tonumber(id)
    end
    profData._pageCache[pageID] = ids
    -- The item each recipe makes, in the same order (Forever ships them).
    local made = profData.makesByPage and profData.makesByPage[pageID]
    if made then
        local items = {}
        for id in made:gmatch("%d+") do items[#items + 1] = tonumber(id) end
        profData._makesCache = profData._makesCache or {}
        profData._makesCache[pageID] = items
    end
    return ids
end
Database.PageRecipeIDs = PageRecipeIDs

-- One entry per profession this character knows (GetProfessions covers the two
-- primaries plus archaeology, fishing, cooking). Selecting a row opens that
-- profession's window; the 12.0 crawl verified OpenProfessionUIToSkillLine and
-- GetProfessionInfo's skillLine return live.
local professionPageRetries = 0

-- How many owned professions with recipe data resolve a page list yet (no
-- recipe scan; KnownExpansionPages caches once one does).
local function ProfessionPagesResolved()
    local resolved = 0
    if not (GetProfessions and GetProfessionInfo and ns.KnownExpansionPages) then return resolved end
    local p1, p2, arch, fish, cook = GetProfessions()
    local idxs = { p1, p2, arch, fish, cook }
    for i = 1, 5 do
        local idx = idxs[i]
        if idx then
            local _, _, _, _, _, _, skillLine = GetProfessionInfo(idx)
            if skillLine and ns.PROFESSION_RECIPES and ns.PROFESSION_RECIPES[skillLine] then
                local pages = ns.KnownExpansionPages(skillLine)
                if pages and #pages > 0 then resolved = resolved + 1 end
            end
        end
    end
    return resolved
end

-- Re-populates only when another profession's pages landed, and the tries
-- count across re-populates: a profession whose pages never resolve
-- (Forever) stops it after six instead of a rebuild every 3s all session.
-- Each rebuild forces a search-index rebuild (Perfy, 2026-09-06).
local function ScheduleProfessionRetry(self)
    if professionPageRetries >= 6 then professionPageRetries = 0; return end
    professionPageRetries = professionPageRetries + 1
    local before = ProfessionPagesResolved()
    Utils.SafeAfter(3, function()
        if ProfessionPagesResolved() > before then
            if self.RefreshDynamicCategory then self:RefreshDynamicCategory("professions") end
        else
            ScheduleProfessionRetry(self)
        end
    end)
end

-- The classic clients list a profession's recipes only while its window is
-- open: each window's list is kept on the character as it shows, with the
-- spell that opened it (cast within a moment of the window showing; the
-- events come in either order). Linked windows of other players are skipped.
-- True when the character's list changed.
Database.CLASSIC_OPEN_WINDOW_S = 1.5
Database.CLASSIC_SKILL_LEVEL = { optimal = 0, medium = 1, easy = 2, trivial = 3 }

function Database.ClassicRecipeBook()
    local db = EasyFind and EasyFind.db
    if not db then return nil end
    db.classicRecipes = db.classicRecipes or {}
    local key = ns.CurrentCharacterKey()
    db.classicRecipes[key] = db.classicRecipes[key] or {}
    return db.classicRecipes[key]
end

function Database:NoteClassicOpener(profName, spellID)
    local book = Database.ClassicRecipeBook()
    local prof = book and book[profName]
    local spellName = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID)
    if not prof or not spellName or prof.recipes[spellName] then return false end
    if prof.spellID == spellID then return false end
    prof.spellID = spellID
    return true
end

function Database:NoteClassicCast(spellID)
    local now = GetTime()
    self.classicLastCast = self.classicLastCast or {}
    self.classicLastCast.spellID, self.classicLastCast.at = spellID, now
    local shownAt = self.classicWindowShown
    if shownAt and now - shownAt.at < Database.CLASSIC_OPEN_WINDOW_S then
        return self:NoteClassicOpener(shownAt.profession, spellID)
    end
    return false
end

function Database:CaptureClassicRecipes(isCraft, isShow)
    local lineFn = _G[isCraft and "GetCraftDisplaySkillLine" or "GetTradeSkillLine"]
    local countFn = _G[isCraft and "GetNumCrafts" or "GetNumTradeSkills"]
    local infoFn = _G[isCraft and "GetCraftInfo" or "GetTradeSkillInfo"]
    local iconFn = _G[isCraft and "GetCraftIcon" or "GetTradeSkillIcon"]
    if not (lineFn and countFn and infoFn) then return false end
    local linked = _G["IsTradeSkillLinked"]
    if not isCraft and linked and linked() then return false end
    local profName = lineFn()
    if isCraft and (not profName or profName == "" or profName == "UNKNOWN") and _G["GetCraftName"] then
        profName = _G["GetCraftName"]()
    end
    if not profName or profName == "" or profName == "UNKNOWN" then return false end
    local book = Database.ClassicRecipeBook()
    if not book then return false end
    local prof = book[profName]
    local changed = false
    if not prof then
        prof = { recipes = {} }
        book[profName] = prof
        changed = true
    end
    -- Each recipe's difficulty as the window colors it now (ns.SkillUps).
    prof.levels = prof.levels or {}
    for i = 1, countFn() or 0 do
        local name, second, third = infoFn(i)
        local kind = isCraft and third or second
        if name and name ~= "" and kind ~= "header" then
            if not prof.recipes[name] then
                prof.recipes[name] = (iconFn and iconFn(i)) or true
                changed = true
            end
            prof.levels[name] = Database.CLASSIC_SKILL_LEVEL[kind] or prof.levels[name]
        end
    end
    if isShow then
        local now = GetTime()
        self.classicWindowShown = self.classicWindowShown or {}
        self.classicWindowShown.profession, self.classicWindowShown.at = profName, now
        local cast = self.classicLastCast
        if cast and now - cast.at < Database.CLASSIC_OPEN_WINDOW_S and self:NoteClassicOpener(profName, cast.spellID) then
            changed = true
        end
    end
    if not prof.spellID and C_Spell and C_Spell.GetSpellInfo then
        local info = C_Spell.GetSpellInfo(profName)
        if info and info.spellID then
            prof.spellID = info.spellID
            changed = true
        end
    end
    return changed
end

-- Rows for the kept lists: each profession, then its recipes. A click
-- casts the profession's spell (the row's secure action) and selects the
-- recipe once the window is up.
function Database:PopulateClassicProfessions()
    RemoveEntriesByCategory("Profession")
    if self.ResetSearchCache then self:ResetSearchCache() end
    local book = Database.ClassicRecipeBook()
    if not book then return false end
    local getTexture = C_Spell and C_Spell.GetSpellTexture
    -- The filter flyout's per-profession switches, by name here.
    local off = EasyFind.db.professionFilters or {}
    for profName, prof in pairs(book) do
        if off[profName] ~= false then
            local profLower = slower(profName)
            local profIcon = prof.spellID and getTexture and getTexture(prof.spellID) or nil
            ns.ProfessionGlyphs = ns.ProfessionGlyphs or {}
            ns.ProfessionGlyphs[profName] = profIcon and { tex = profIcon } or nil
            uiSearchData[#uiSearchData + 1] = {
                name = profName, nameLower = profLower, icon = profIcon, category = "Profession",
                keywords = { profLower, "profession" }, keywordsLower = { profLower, "profession" },
                classicProfession = profName, spellID = prof.spellID,
            }
            for recipe, icon in pairs(prof.recipes) do
                Utils.SliceCheckpoint()
                local lower = slower(recipe)
                uiSearchData[#uiSearchData + 1] = {
                    name = recipe, nameLower = lower, icon = icon ~= true and icon or profIcon,
                    category = "Profession", keywords = { lower, profLower }, keywordsLower = { lower, profLower },
                    classicProfession = profName, classicRecipe = true, professionName = profName,
                    spellID = prof.spellID,
                }
            end
        end
    end
    return true
end

function Database:HasClassicProfessions()
    local book = Database.ClassicRecipeBook()
    return book ~= nil and next(book) ~= nil
end

-- The professions besides the character's own the Professions filter's
-- scope lets in, by name as the character records keep them: none
-- ("mine"), the chosen characters', the whole account's, or nil for every
-- one ("all", the default).
function Database.ScopedProfessions()
    local scope = EasyFind.db.professionScope
    if scope == "mine" then return {} end
    if scope ~= "chosen" and scope ~= "account" then return nil end
    local picked = scope == "chosen" and EasyFind.db.professionScopeChars or nil
    local out = {}
    local Data = ns.CharacterData
    for _, entry in ipairs(Data and Data.List() or {}) do
        if not entry.isCurrent and (not picked or picked[entry.key]) and type(entry.profs) == "table" then
            for _, prof in ipairs(entry.profs) do
                if type(prof.name) == "string" then out[prof.name] = true end
            end
        end
    end
    return out
end

-- WoW Forever: the recipes of the professions the character lacks that
-- the scope lets in, ranked under its own (a player could not look an
-- enchant up, 2026-11-23). The game's recipe tooltip lists the reagents;
-- a click shows the made item's sources (Handlers), as the character
-- cannot craft it; Shift lists the mats (Search/RecipeMats.lua).
Database.OTHER_PROFESSION_RANK = -60
-- Whose they are is the scope's alone: Show Unlearned mirrors the game's
-- own window and is about the character's professions (off, it hid every
-- enchant from "crusader enchant", measured 2026-11-24).
-- Every profession takes in the character's own too: the recipes Show
-- Learned/Unlearned kept off its own rows (shown), an unlearned enchant.
function Database.AddOtherProfessionRecipes(known, shown)
    local recipes, TS = ns.PROFESSION_RECIPES, C_TradeSkillUI
    local getSpell = C_Spell and C_Spell.GetSpellInfo
    local getItemIcon = C_Item and C_Item.GetItemIconByID
    if not (recipes and TS and TS.GetTradeSkillDisplayName and getSpell) then return false end
    local profFilters = EasyFind.db.professionFilters
    local scoped = Database.ScopedProfessions()
    local added = false
    for skillLine, profData in pairs(recipes) do
        local pageID = (not known[skillLine] or not scoped) and not (profFilters and profFilters[skillLine] == false)
            and profData.recipesByPage and next(profData.recipesByPage)
        local profName = pageID and TS.GetTradeSkillDisplayName(skillLine)
        if type(profName) == "string" and profName ~= "" and (not scoped or scoped[profName]) then
            local profLower = slower(profName)
            local pageIDs = PageRecipeIDs(profData, pageID)
            local made = profData._makesCache and profData._makesCache[pageID]
            for ri = 1, pageIDs and #pageIDs or 0 do
                if ri % 32 == 0 then Utils.SliceCheckpoint() end
                local recipeID = pageIDs[ri]
                local ok, info
                if not (shown and shown[recipeID]) then ok, info = pcall(getSpell, recipeID) end
                local name = ok and type(info) == "table" and info.name
                if name and name ~= "" then
                    local item = made and made[ri]
                    if item == 0 then item = nil end
                    local nameLower = slower(name)
                    uiSearchData[#uiSearchData + 1] = {
                        name = name,
                        nameLower = nameLower,
                        icon = (item and getItemIcon and getItemIcon(item)) or info.iconID,
                        category = "Profession",
                        keywords = { nameLower, profLower },
                        professionName = profName,
                        professionRecipeID = recipeID,
                        professionMakes = item,
                        otherProfession = true,
                        scoreBonus = Database.OTHER_PROFESSION_RANK,
                    }
                    added = true
                end
            end
        end
    end
    return added
end

function Database:PopulateDynamicProfessions()
    if ns.Caps and ns.Caps.classic then return self:PopulateClassicProfessions() end
    if not (GetProfessions and GetProfessionInfo) then return false end
    local pagesUnresolved = false

    RemoveEntriesByCategory("Profession")
    if self.ResetSearchCache then self:ResetSearchCache() end

    local prof1, prof2, archaeology, fishing, cooking = GetProfessions()
    local profIndexes = { prof1, prof2, archaeology, fishing, cooking }
    local profFilters = EasyFind.db.professionFilters
    local added = false
    local known, shown = {}, {}
    for i = 1, 5 do
        local profIndex = profIndexes[i]
        if profIndex then
            local profName, profIcon, _, _, numAbilities, spellOffset, skillLine = GetProfessionInfo(profIndex)
            if skillLine then known[skillLine] = true end
            if profName and profName ~= "" and skillLine
               and not (profFilters and profFilters[skillLine] == false) then
                local nameLower = slower(profName)
                -- A recipe row's left glyph: its profession's own icon.
                ns.ProfessionGlyphs = ns.ProfessionGlyphs or {}
                ns.ProfessionGlyphs[profName] = profIcon and { tex = profIcon } or nil
                -- The row is a SECURE CAST button armed with the spell ID of
                -- the profession's SPELLBOOK ITEM -- the same ID dragging
                -- Blizzard's book button to a bar casts (its buttons index
                -- slot spellOffset + button ID in the player bank). That
                -- cast->open path is immune to the half-initialized-window
                -- class entirely. Cast by ID ONLY, never by name: the
                -- passive skill-line spell and the castable journal spell
                -- SHARE a display name, so any name lookup (profession name
                -- or spellbook item name) can resolve the passive dud, and a
                -- secure spell attribute holding a string casts by name.
                -- Slots are scanned because the first can be the passive;
                -- numAbilities == 0 hides Blizzard's own buttons, and slots
                -- past it belong to the NEXT profession.
                local profSpellID
                if spellOffset and numAbilities and numAbilities > 0
                   and C_SpellBook and C_SpellBook.GetSpellBookItemType
                   and Enum and Enum.SpellBookSpellBank and Enum.SpellBookItemType then
                    for slot = spellOffset + 1, spellOffset + numAbilities do
                        local okType, itemType, actionID, slotSpellID =
                            pcall(C_SpellBook.GetSpellBookItemType,
                                slot, Enum.SpellBookSpellBank.Player)
                        if okType and itemType == Enum.SpellBookItemType.Spell then
                            local okPassive, passive = pcall(C_SpellBook.IsSpellBookItemPassive,
                                slot, Enum.SpellBookSpellBank.Player)
                            if okPassive and not passive then
                                profSpellID = slotSpellID or actionID
                                if profSpellID then break end
                            end
                        end
                    end
                end
                uiSearchData[#uiSearchData + 1] = {
                    name = profName,
                    nameLower = nameLower,
                    icon = profIcon,
                    category = "Profession",
                    keywords = { nameLower, "profession" },
                    professionSkillLine = skillLine,
                    spellID = profSpellID,
                    professionOpenID = ns.PROFESSION_RECIPES
                        and ns.PROFESSION_RECIPES[skillLine]
                        and ns.PROFESSION_RECIPES[skillLine].childSkillLine,
                }
                added = true
                -- Recipes materialize ONLY for the character's OWNED expansion
                -- pages (KnownExpansionPages), filtered by the Show Learned /
                -- Show Unlearned toggles. So a Midnight-only crafter never sees
                -- recipes from expansions they lack, and unlearned-but-trainable
                -- recipes show when Show Unlearned is on. Name and icon resolve
                -- live per shown recipe: GetRecipeInfo gives the localized name
                -- AND the real recipe-list icon, C_Spell is the fallback.
                local profData = ns.PROFESSION_RECIPES and ns.PROFESSION_RECIPES[skillLine]
                if profData and profData.recipesByPage then
                    local getSpell = C_Spell and C_Spell.GetSpellInfo
                    local getItemIcon = C_Item and C_Item.GetItemIconByID
                    local pfState = EasyFind.db.professionRecipeFilters
                    local showLearned = not (pfState and pfState.learned == false)
                    local showUnlearned = not (pfState and pfState.unlearned == false)
                    -- Owned pages, or -- if the resolver is unavailable -- every
                    -- page filtered to LEARNED only (a learned recipe proves the
                    -- character has that expansion), so it degrades safely.
                    local ownedPages = ns.KnownExpansionPages and ns.KnownExpansionPages(skillLine)
                    -- Forever: one page per profession, owned by knowing it.
                    if not (ownedPages and #ownedPages > 0) and ns.Caps and ns.Caps.forever then
                        local only = next(profData.recipesByPage)
                        if only and next(profData.recipesByPage, only) == nil then
                            ownedPages = { { professionID = only } }
                        end
                    end
                    local fallbackLearnedOnly = not (ownedPages and #ownedPages > 0)
                    if fallbackLearnedOnly then pagesUnresolved = true end
                    local pageIDsToScan = {}
                    if fallbackLearnedOnly then
                        for pageID in pairs(profData.recipesByPage) do
                            pageIDsToScan[#pageIDsToScan + 1] = pageID
                        end
                    else
                        for pi = 1, #ownedPages do
                            pageIDsToScan[#pageIDsToScan + 1] = ownedPages[pi].professionID
                        end
                    end
                    for pi = 1, #pageIDsToScan do
                        local pageID = pageIDsToScan[pi]
                        local pageIDs = PageRecipeIDs(profData, pageID)
                        local made = profData._makesCache and profData._makesCache[pageID]
                        if pageIDs then
                            for ri = 1, #pageIDs do
                                if ri % 32 == 0 then Utils.SliceCheckpoint() end
                                local recipeID = pageIDs[ri]
                                local show
                                if fallbackLearnedOnly then
                                    show = IsRecipeLearned(recipeID)
                                elseif showLearned and showUnlearned then
                                    show = true
                                elseif showLearned or showUnlearned then
                                    local learned = IsRecipeLearned(recipeID)
                                    show = (learned and showLearned) or (not learned and showUnlearned)
                                end
                                if show then
                                    -- Name/icon from the SPELL system first,
                                    -- never the trade-skill window: recipe IDs
                                    -- are spell IDs, and C_Spell.GetSpellInfo
                                    -- answers without touching C_TradeSkillUI.
                                    -- GetRecipeInfo is window-scoped, and poking
                                    -- it per recipe made the game do a ~370ms
                                    -- trade-skill refresh the next frame, six
                                    -- times over the populate retry loop (the
                                    -- startup stutter, measured 2026-09-06). It
                                    -- stays only as the fallback for a recipe
                                    -- the spell system does not name.
                                    local rName, rIcon
                                    if getSpell then
                                        local ok, spellInfo = pcall(getSpell, recipeID)
                                        if ok and type(spellInfo) == "table" then
                                            rName = spellInfo.name
                                            rIcon = spellInfo.iconID
                                        end
                                    end
                                    if (not rName) and getRecipeInfo then
                                        local ok, info = pcall(getRecipeInfo, recipeID)
                                        if ok and type(info) == "table" then
                                            rName = info.name
                                            rIcon = rIcon or info.icon
                                        end
                                    end
                                    -- The spell's icon is the craft's generic
                                    -- one on Forever: the made item's instead.
                                    local item = made and made[ri]
                                    if item and item > 0 and getItemIcon then
                                        rIcon = getItemIcon(item) or rIcon
                                    end
                                    if rName and rName ~= "" then
                                        local rNameLower = slower(rName)
                                        shown[recipeID] = true
                                        uiSearchData[#uiSearchData + 1] = {
                                            name = rName,
                                            nameLower = rNameLower,
                                            icon = rIcon or profIcon,
                                            category = "Profession",
                                            keywords = { rNameLower, nameLower },
                                            professionSkillLine = skillLine,
                                            professionName = profName,
                                            professionOpenID = pageID,
                                            professionRecipeID = recipeID,
                                        }
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    if ns.Caps and ns.Caps.forever then
        added = Database.AddOtherProfessionRecipes(known, shown) or added
    end
    -- Pages unknown yet (the trade-skill data is not in right after
    -- login), so only learned recipes were listed, usually none. Retry a
    -- few times so the recipe rows land once the page list resolves; a
    -- fresh profile otherwise never got its recipes (zip test, 2026-09-05).
    -- Pages still unresolved: wait for them to arrive before repopulating,
    -- so we do not rebuild the index on identical rows every 3s.
    if pagesUnresolved then
        ScheduleProfessionRetry(self)
    else
        professionPageRetries = 0
    end
    return added
end

-- Macro rows: the path per account or character list, the steps on first read.
Corpora.MACRO_PATHS = {}
Corpora.MACRO_MT = Utils.LeanRowMT({ category = "Macro", buttonFrame = "MainMenuMicroButton" }, { steps = function(row)
    local macros = _G["MACROS"] or "Macros"
    return {
        { buttonFrame = "MainMenuMicroButton" },
        { gameMenuText = macros },
        { waitForFrame = "MacroFrame", tabIndex = row.macroIsChar and 2 or 1 },
        { waitForFrame = "MacroFrame", macroIndex = row.macroIndex },
    }
end })

function Database:PopulateDynamicMacros()
    if not GetNumMacros or not GetMacroInfo then return false end

    RemoveEntriesByCategory("Macro")
    if self.ResetSearchCache then self:ResetSearchCache() end

    local numGlobal, numPerChar = GetNumMacros()
    local MAX_ACCOUNT = MAX_ACCOUNT_MACROS or 120

    -- The macro window saves a blank name as a space: its first command
    -- names the row (a blank row sorted first as the shortest name).
    local function MacroBodyTitle(body)
        for line in (body or ""):gmatch("[^\n]+") do
            local text = line:match("^%s*(.-)%s*$")
            if text ~= "" and text:sub(1, 1) ~= "#" then return text end
        end
    end

    local function injectMacro(macroIdx, isCharSpecific)
        local name, iconTexture, body = GetMacroInfo(macroIdx)
        if name and not name:find("%S") then name = MacroBodyTitle(body) end
        if not name then return end
        local nameLower = slower(name)
        local kw = { "macro", nameLower }
        -- Index macro body words so "/castsequence Hearthstone" is reachable by "hearthstone".
        if body and body ~= "" then
            local cleanBody = body:gsub("#show[^\n]*", ""):gsub("/", " ")
            for word in cleanBody:gmatch("[%w']+") do
                local wl = slower(word)
                if #wl >= 3 then kw[#kw + 1] = wl end
            end
        end
        local paths = Corpora.MACRO_PATHS
        local path = paths[isCharSpecific]
        if not path then
            path = { _G["MACROS"] or "Macros", isCharSpecific and (_G["CHARACTER"] or "Character") or (_G["GENERAL"] or "General") }
            paths[isCharSpecific] = path
        end
        uiSearchData[#uiSearchData + 1] = setmetatable({
            name = name,
            nameLower = nameLower,
            keywords = kw,
            plainKeywords = true,
            icon = iconTexture,
            macroIndex = macroIdx,
            macroBody = body,
            macroIsChar = isCharSpecific,
            path = path,
        }, Corpora.MACRO_MT)
    end

    for i = 1, numGlobal do
        injectMacro(i, false)
    end
    for i = 1, numPerChar do
        injectMacro(MAX_ACCOUNT + i, true)
    end
    return true
end

Corpora.ABILITY_MT = Utils.LeanRowMT({ category = "Ability" }, {
    steps = function(row) return { { spellID = row.spellID } } end,
})

function Database:PopulateDynamicAbilities()
    RemoveEntriesByCategory("Ability")
    if self.ResetSearchCache then self:ResetSearchCache() end

    local SBOOK = C_SpellBook
    local modern = SBOOK and SBOOK.GetSpellBookItemInfo and SBOOK.GetNumSpellBookSkillLines
        and SBOOK.GetSpellBookSkillLineInfo
    -- The classic clients' spellbook: tabs of slots, read slot by slot.
    local classic = not modern and GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemName
        and GetSpellBookItemInfo
    if not (modern or classic) then return false end
    local BANK = classic and "spell" or (Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or 0
    local SPELL_TYPE = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
    local FLYOUT_TYPE = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Flyout
    local GetFlyoutInfoFn = GetFlyoutInfo
    local GetFlyoutSlotInfoFn = GetFlyoutSlotInfo

    local seen = {}

    local function injectAbility(name, subName, spellID, iconID, lineName, lineSpecID, isOffSpec, isPassive, slotIndex)
        if not name or name == "" or not spellID then return end
        local displayName = (subName and subName ~= "") and (name .. " (" .. subName .. ")") or name
        local nameLower = slower(displayName)
        local kw = { slower(name), "ability", "abilities" }
        if lineName and lineName ~= "" then
            kw[#kw + 1] = slower(lineName)
        end
        -- M+ dungeon teleports answer to their dungeon's name, not just
        -- their flavor name. The dungeon name scores as the row's second
        -- name (typed out, it ranks like an exact name hit) and nicknames
        -- stay ordinary keywords, so bare "bran" ranks the teleport below
        -- rows NAMED Bran... The lift applies only when the query asks for
        -- a teleport ("teleport kara", "tp bran"): then it outranks the
        -- catalog's name matches inside the result cap.
        local isTeleport, teleportName, teleportNameEn
        if ns.AppendDungeonTeleportKeywords then
            isTeleport, teleportName, teleportNameEn = ns.AppendDungeonTeleportKeywords(kw, spellID)
        end
        -- 15 fields listed: a 16-slot table, not 32.
        local row = setmetatable({
            name = displayName,
            nameLower = nameLower,
            keywords = kw,
            treeName = lineName,
            isOffSpec = isOffSpec or false,
            isPassive = isPassive,
            isSpellbookOnly = isOffSpec or isPassive,
            icon = iconID,
            spellID = spellID,
            spellBookSpellID = spellID,
            spellBookIndex = slotIndex,
            spellBookBank = BANK,
            spellBookCategoryName = lineName,
            spellBookSpecID = lineSpecID,
            spellName = name,
        }, Corpora.ABILITY_MT)
        if isTeleport then
            row.scoreBonus = 500
            row.scoreBonusWords = ns.DUNGEON_TELEPORT_ASK_WORDS
            row.teleportNameLower = teleportName
            row.teleportNameEnLower = teleportNameEn
        end
        uiSearchData[#uiSearchData + 1] = row
        return row
    end

    if classic then
        -- A spell once, at its highest rank: the last of its slots.
        local order, best = {}, {}
        for tab = 1, GetNumSpellTabs() or 0 do
            local lineName, _, offset, numSlots = GetSpellTabInfo(tab)
            offset = offset or 0
            for slot = offset + 1, offset + (numSlots or 0) do
                Utils.SliceCheckpoint()
                local slotType, spellID = GetSpellBookItemInfo(slot, BANK)
                local name, rank = GetSpellBookItemName(slot, BANK)
                if slotType == "SPELL" and spellID and name and name ~= "" then
                    if not best[name] then order[#order + 1] = name end
                    best[name] = { rank = rank, spellID = spellID, slot = slot, line = lineName }
                end
            end
        end
        for i = 1, #order do
            local name = order[i]
            local b = best[name]
            local icon = GetSpellBookItemTexture and GetSpellBookItemTexture(b.slot, BANK)
            local isPassive = _G["IsPassiveSpell"]
            local passive = isPassive and isPassive(b.slot, BANK) and true or false
            injectAbility(name, b.rank, b.spellID, icon, b.line, nil, false, passive, b.slot)
        end
        return true
    end

    local numLines = SBOOK.GetNumSpellBookSkillLines() or 0
    for tab = 1, numLines do
        local lineInfo = SBOOK.GetSpellBookSkillLineInfo(tab)
        local offset = lineInfo and lineInfo.itemIndexOffset or 0
        local numSpells = lineInfo and lineInfo.numSpellBookItems or 0
        local lineName = lineInfo and lineInfo.name
        local lineSpecID = lineInfo and lineInfo.specID
        local offSpecID = lineInfo and lineInfo.offSpecID
        if (lineSpecID == nil or lineSpecID == 0)
            and offSpecID and offSpecID ~= 0 then
            lineSpecID = offSpecID
        end
        local isOffSpec = lineInfo and lineInfo.offSpecID
            and lineInfo.offSpecID ~= 0 or false
        for s = offset + 1, offset + numSpells do
            Utils.SliceCheckpoint()
            local itemInfo = SBOOK.GetSpellBookItemInfo(s, BANK)
            if itemInfo and itemInfo.name and itemInfo.name ~= "" and itemInfo.actionID then
                if (not SPELL_TYPE or itemInfo.itemType == SPELL_TYPE) then
                    local seenKey = itemInfo.actionID .. ":" .. tab .. ":" .. (lineSpecID or "")
                    if not seen[seenKey] then
                        seen[seenKey] = true
                        injectAbility(itemInfo.name, itemInfo.subName, itemInfo.actionID,
                            itemInfo.iconID, lineName, lineSpecID, isOffSpec, itemInfo.isPassive, s)
                    end
                elseif FLYOUT_TYPE and itemInfo.itemType == FLYOUT_TYPE
                       and GetFlyoutInfoFn and GetFlyoutSlotInfoFn then
                    -- The flyout itself isn't castable; inject its slot spells
                    -- and keep the flyout name as a keyword so "switch flight" works.
                    local flyoutID = itemInfo.actionID
                    local flyoutName, _, numSlots, isKnown = GetFlyoutInfoFn(flyoutID)
                    if isKnown and numSlots and numSlots > 0 then
                        local flyoutKw = flyoutName and flyoutName ~= ""
                            and slower(flyoutName) or nil
                        for slot = 1, numSlots do
                            local slotSpellID, _, slotIsKnown, slotSpellName = GetFlyoutSlotInfoFn(flyoutID, slot)
                            if slotIsKnown and slotSpellID and slotSpellName then
                                local slotIcon = C_Spell and C_Spell.GetSpellTexture
                                    and C_Spell.GetSpellTexture(slotSpellID)
                                local seenKey = tostring(slotSpellID) .. ":" .. tostring(tab)
                                    .. ":" .. tostring(lineSpecID or "")
                                if not seen[seenKey] then
                                    seen[seenKey] = true
                                    injectAbility(slotSpellName, nil, slotSpellID,
                                        slotIcon, lineName, lineSpecID, isOffSpec, false, s)
                                    if flyoutKw then
                                        local injected = uiSearchData[#uiSearchData]
                                        injected.keywords[#injected.keywords + 1] = flyoutKw
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- Profession actions (Fishing, Survey, Cooking Fire, Disenchant) sit in
    -- the professions book, outside the skill lines. Each profession's first
    -- castable slot opens its window: that one is the profession row.
    if GetProfessions and GetProfessionInfo then
        for _, profIndex in pairs({ GetProfessions() }) do
            local profName, _, _, _, numAbilities, spellOffset = GetProfessionInfo(profIndex)
            if profName and spellOffset and numAbilities and numAbilities > 0 then
                local opener = true
                for s = spellOffset + 1, spellOffset + numAbilities do
                    local itemInfo = SBOOK.GetSpellBookItemInfo(s, BANK)
                    if itemInfo and itemInfo.itemType == SPELL_TYPE and not itemInfo.isPassive then
                        if opener then
                            opener = false
                        else
                            -- Cast by ID: a profession's spells share names with its passive.
                            local row = injectAbility(itemInfo.name, nil, itemInfo.spellID or itemInfo.actionID,
                                itemInfo.iconID, profName, nil, false, false, s)
                            if row then
                                row.spellName = nil
                                row.professionAbility = true
                            end
                        end
                    end
                end
            end
        end
    end
    return true
end

-- Dungeon/raid initialisms that pick non-leading letters (e.g. "BWL" from
-- blackWing) which the standard prefix scoring can't reach. Exposed so
-- MapSearch can inject the same aliases on dungeon-entrance POIs.

-- Boss entries are the biggest single category in uiSearchData (~3 MB
-- on a fully-loaded EJ tier set). path is only read at render time for
-- entries currently in view; steps is only read on click. Stripping both
-- from the stored entry and hydrating lazily on first access (cached
-- back onto the entry afterward) drops the cold per-entry footprint
-- substantially while keeping data.path / data.steps callers unchanged.
-- Per-instance metatable cache. Every Boss entry in the same instance
-- shares everything except name/nameLower/encounterID/icon, so the
-- proto+lazy-step factory is built once per instance and reused. Cache
-- is wiped at the start of each Boss scan to handle EJ patches that
-- re-id an instance.
local bossInstanceMTCache = {}

local function ClearBossInstanceCache()
    wipe(bossInstanceMTCache)
end

-- ONE builder for a boss's guide steps, shared by the live-scan metatables
-- and the persisted-cache corpus so the two paths cannot drift.
function Corpora.BuildBossSteps(tier, isRaid, instID, instName, bossName, encounterID)
    return {
        { buttonFrame = "EJMicroButton" },
        { waitForFrame = "EncounterJournal", ejTier = tier, ejTabIsRaid = isRaid },
        { waitForFrame = "EncounterJournal", ejInstance = instName, ejInstanceID = instID },
        { waitForFrame = "EncounterJournal", ejBoss = bossName, ejEncounterID = encounterID },
    }
end

-- entrance: the shipped instance row where there is no journal (GPS to
-- its door, no journal steps).
local function GetBossInstanceMT(tier, isRaid, instID, instName, entrance)
    local cached = bossInstanceMTCache[instID]
    if cached then return cached end

    local instLower = slower(instName or "")
    -- The instance's name is scored as a name (Search.lua), its
    -- abbreviations as keywords; the index reads instanceNameLower.
    local kw = { "boss", "bosses" }
    local abbrs = Database.InstanceAbbrs(instLower)
    if abbrs then
        for ai = 1, #abbrs do kw[#kw + 1] = abbrs[ai] end
    end

    local pathArr = { isRaid and "Raid" or "Dungeon", instName }

    local proto = {
        category          = "Boss",
        isRaidBoss        = isRaid,
        ejTier            = tier,
        instanceID        = instID,
        instanceName      = instName,
        instanceNameLower = instLower,
        keywords          = kw,
        path              = pathArr,
    }
    if entrance then
        proto.gpsDest = { name = instName, mapID = entrance.m, x = entrance.x, y = entrance.y,
                          isDungeonEntrance = true, category = isRaid and "raid" or "dungeon" }
    end
    local mt = {
        __index = function(t, k)
            if k == "steps" then
                if entrance then return nil end
                local v = Corpora.BuildBossSteps(tier, isRaid, instID, instName, t.name, t.encounterID)
                rawset(t, "steps", v)
                return v
            end
            return proto[k]
        end,
        __index_proto = proto,
    }
    bossInstanceMTCache[instID] = mt
    return mt
end

local function BuildBossEntry(tier, isRaid, instID, instName, encName, encID, icon, entrance, displayID)
    local mt = GetBossInstanceMT(tier, isRaid, instID, instName, entrance)
    local entry = setmetatable({
        name = encName,
        nameLower = slower(encName),
        encounterID = encID,
        icon = icon,
        displayID = displayID,
    }, mt)
    -- A boss with a wing keeps its own keyword list: the instance's and the wing's.
    local wings = Database.BOSS_WING_WORDS[entry.nameLower]
    if wings then
        local kw = {}
        for _, w in ipairs(mt.__index_proto.keywords) do kw[#kw + 1] = w end
        for _, w in ipairs(wings) do kw[#kw + 1] = w end
        entry.keywords = kw
    end
    Database.AddInstanceSearchWords(instName, encName)
    return entry
end

-- A boss's picture from the journal's creature call: its icon, and the
-- display id its face is drawn from where the journal has no icons (the
-- classic clients answer the call with no journal to open).
local function BossFace(getCreatureInfo, encID)
    if not (getCreatureInfo and encID) then return nil, nil end
    local ok, _, _, _, displayInfo, iconImage = pcall(getCreatureInfo, 1, encID)
    if not ok then return nil, nil end
    return (iconImage and iconImage ~= 0) and iconImage or nil, (displayInfo and displayInfo ~= 0) and displayInfo or nil
end

-- The clients with no journal: a row per boss of Database/Loot_*.lua.
function Corpora.PopulateStaticBosses(database)
    RemoveEntriesByCategory("Boss")
    ClearBossInstanceCache()
    local insts = Corpora.StaticInstances()
    local getCreatureInfo = EJ("GetCreatureInfo")
    local seen = {}
    for _, boss in ipairs(ns.STATIC_LOOT) do
        local e = insts[boss.inst]
        local instName = Corpora.StaticInstanceName(boss.inst, e)
        if instName and not seen[boss.enc] then
            seen[boss.enc] = true
            -- No entrance of its own: a world boss, a raid's worth.
            local isRaid = e == nil or e.raid or false
            -- The journal's creature call answers nothing on Classic Era: the
            -- face comes with the table (its creature's display id, d).
            local icon, displayID = BossFace(getCreatureInfo, boss.enc)
            local entry = BuildBossEntry(1, isRaid, boss.inst, instName,
                Corpora.StaticBossName(boss), boss.enc, icon, e, displayID or boss.d)
            entry.lootCount = boss.items and #boss.items or nil
            uiSearchData[#uiSearchData + 1] = entry
        end
    end
    if database.ResetSearchCache then database:ResetSearchCache() end
    return true
end

local function AddBossEntry(tier, isRaid, instID, instName, encName, encID, getCreatureInfo)
    local icon, displayID = BossFace(getCreatureInfo, encID)
    local entry = BuildBossEntry(tier, isRaid, instID, instName, encName, encID, icon, nil, displayID)
    uiSearchData[#uiSearchData + 1] = entry
    return entry
end

local BOSS_ROW_SPEC = {
    { "tier" }, { "isRaid" }, { "instanceID" },
    { "instanceName" }, { "name" }, { "encounterID" }, { "icon" }, { "displayID" },
}

local function AddBossCacheRow(cacheRows, tier, isRaid, instID, instName, encName, encID, entry)
    if not cacheRows then return end
    cacheRows[#cacheRows + 1] = {
        tier = tier,
        isRaid = isRaid and true or false,
        instanceID = instID,
        instanceName = instName,
        name = encName,
        encounterID = encID,
        icon = entry and entry.icon,
        displayID = entry and entry.displayID,
    }
end

local function PersistBossCache(cacheRows)
    local db = EasyFind and EasyFind.db
    if not db or not cacheRows then return end
    db.bossCache = {
        version = ns.BOSS_CACHE_VER,
        packed = Utils.PackRows(cacheRows, BOSS_ROW_SPEC),
    }
    db.bossCacheVer = ns.BOSS_CACHE_VER
end

-- Boss rows carry PER-ROW keywords (instance name + abbreviations), so the
-- corpus gets keywordsFor: the gate masks and the index see the same
-- keyword set a hydrated entry's list would carry. The buffer is reused;
-- callers consume it before the next call.
Corpora.bossKwBuf = {}
function Corpora.BossRowKeywords(row)
    local instName = row.instanceName
    local instLower = type(instName) == "string" and slower(instName) or nil
    local n = 0
    if instLower then
        n = n + 1
        Corpora.bossKwBuf[n] = instLower
    end
    n = n + 1
    Corpora.bossKwBuf[n] = "boss"
    n = n + 1
    Corpora.bossKwBuf[n] = "bosses"
    local abbrs = instLower and Database.InstanceAbbrs(instLower)
    if abbrs then
        for i = 1, #abbrs do
            n = n + 1
            Corpora.bossKwBuf[n] = abbrs[i]
        end
    end
    local wings = row.name and Database.BOSS_WING_WORDS[slower(row.name)]
    if wings then
        for i = 1, #wings do
            n = n + 1
            Corpora.bossKwBuf[n] = wings[i]
        end
    end
    for i = #Corpora.bossKwBuf, n + 1, -1 do Corpora.bossKwBuf[i] = nil end
    return Corpora.bossKwBuf
end

Corpora.BOSS_CORPUS_PROTO = { category = "Boss" }

Corpora.BOSS_COMPUTED = {
    isRaidBoss = function(stub) return stub.isRaid == true end,
    ejTier = function(stub) return stub.tier or 1 end,
    instanceNameLower = function(stub)
        local instName = stub.instanceName
        return type(instName) == "string" and slower(instName) or nil
    end,
    keywords = function(stub)
        -- Own memoized copy: scoring iterates the list per candidate, so
        -- the reused build buffer cannot be handed out. The instance's
        -- name leads the index's list only: scoring takes it as a name.
        local kws = Corpora.BossRowKeywords(stub)
        local copy = {}
        for i = type(stub.instanceName) == "string" and 2 or 1, #kws do copy[#copy + 1] = kws[i] end
        return copy
    end,
    keywordsLower = function(stub) return stub.keywords end,
    path = function(stub)
        return { stub.isRaid and "Raid" or "Dungeon", stub.instanceName }
    end,
    steps = function(stub)
        return Corpora.BuildBossSteps(stub.ejTier, stub.isRaid == true, stub.instanceID,
            stub.instanceName, stub.name, stub.encounterID)
    end,
}

local function HydratePersistedBossCache()
    if bossCacheHydrated then return false end
    bossCacheHydrated = true

    local db = EasyFind and EasyFind.db
    local saved = db and db.bossCache
    if type(saved) ~= "table" or db.bossCacheVer ~= ns.BOSS_CACHE_VER then
        return false
    end
    if type(saved.packed) ~= "string" or saved.packed == "" then return false end

    -- While restoring, a search waiting on bosses gives it first use of the
    -- background share (Database:IsRestoringBosses).
    Corpora.bossRestoring = true
    -- The blob stays the store: stubs hydrate on demand, instance-dependent
    -- fields resolve through the computed table.
    local corpus = Utils.NewPackedCorpus(saved.packed, BOSS_ROW_SPEC, Corpora.BOSS_CORPUS_PROTO,
        { computed = Corpora.BOSS_COMPUTED, keywordsFor = Corpora.BossRowKeywords,
          keywordFields = { instanceName = true }, sliced = true })
    if corpus.count == 0 then
        Corpora.bossRestoring = nil
        return false
    end
    Utils.RegisterCorpus("bosses", corpus)

    RemoveEntriesByCategory("Boss")
    ClearBossInstanceCache()

    local inserted = 0
    corpus:EachRow(function(ri, row)
        if row.name and row.name ~= ""
           and row.encounterID and row.instanceID and row.instanceName then
            uiSearchData[#uiSearchData + 1] = corpus:StubAt(ri)
            Database.AddInstanceSearchWords(row.instanceName, row.name)
            inserted = inserted + 1
        end
    end, { name = true, encounterID = true, instanceID = true, instanceName = true }, true)
    Corpora.bossRestoring = nil
    if inserted == 0 then return false end

    if Database.ResetSearchCache then Database:ResetSearchCache() end
    return true
end

function Database:IsRestoringBosses()
    return Corpora.bossRestoring == true
end

-- A saved boss list waiting to be restored this session (the checks
-- HydratePersistedBossCache makes first; it restores once a session).
function Database:HasSavedBossCache()
    if bossCacheHydrated then return false end
    local db = EasyFind and EasyFind.db
    local saved = db and db.bossCache
    return type(saved) == "table" and db.bossCacheVer == ns.BOSS_CACHE_VER
        and type(saved.packed) == "string" and saved.packed ~= ""
end

function Database:HydrateCachedBosses()
    local changed = HydratePersistedBossCache()
    if changed and self.MarkDynamicProviderLoaded then
        self:MarkDynamicProviderLoaded("bosses")
    end
    return changed
end

function Database:PopulateDynamicBosses()
    if ns.STATIC_LOOT and not (ns.Caps and ns.Caps.journal) then return Corpora.PopulateStaticBosses(self) end
    if HydratePersistedBossCache() then return true end

    RemoveEntriesByCategory("Boss")
    ClearBossInstanceCache()
    if self.ResetSearchCache then self:ResetSearchCache() end

    if not EncounterJournal then
        if not (ns.Caps and ns.Caps.journal) then return end
        EncounterJournal_LoadUI()
    end

    local getNumTiers       = EJ("GetNumTiers") or _G.EJ_GetNumTiers
    local getCurrentTier    = EJ("GetCurrentTier") or _G.EJ_GetCurrentTier
    local selectTier        = EJ("SelectTier") or _G.EJ_SelectTier
    local getInstanceByIdx  = EJ("GetInstanceByIndex")
    local selectInstance    = EJ("SelectInstance")
    local getEncounterByIdx = EJ("GetEncounterInfoByIndex")
    local getCreatureInfo   = EJ("GetCreatureInfo") or _G.EJ_GetCreatureInfo
    if not getInstanceByIdx or not getEncounterByIdx or not selectTier then
        return
    end

    -- Suppress EJ UI events so opening the journal mid-scan can't fight us.
    local ejFrame = _G["EncounterJournal"]
    local savedOnEvent
    if ejFrame then
        savedOnEvent = ejFrame:GetScript("OnEvent")
        ejFrame:SetScript("OnEvent", nil)
    end

    local savedTier = getCurrentTier and getCurrentTier()
    local numTiers = (getNumTiers and getNumTiers()) or 10
    local cacheRows = {}

    for tier = 1, numTiers do
        selectTier(tier)
        for _, isRaid in ipairs({ false, true }) do
            local idx = 1
            while true do
                local instID, instName = getInstanceByIdx(idx, isRaid)
                if not instID then break end
                if selectInstance then selectInstance(instID) end

                local encIdx = 1
                while true do
                    local encName, _, encID = getEncounterByIdx(encIdx)
                    if not encName then break end

                    local entry = AddBossEntry(tier, isRaid, instID, instName, encName, encID, getCreatureInfo)
                    AddBossCacheRow(cacheRows, tier, isRaid, instID, instName, encName, encID, entry)
                    encIdx = encIdx + 1
                end

                idx = idx + 1
            end
        end
    end

    if savedTier and selectTier then selectTier(savedTier) end
    if ejFrame and savedOnEvent then ejFrame:SetScript("OnEvent", savedOnEvent) end
    PersistBossCache(cacheRows)
    return true
end

function Database:PopulateDynamicBossesAsync(done)
    if not Utils.SafeAfter or (ns.STATIC_LOOT and not (ns.Caps and ns.Caps.journal)) then
        self:PopulateDynamicBosses()
        done(true)
        return
    end
    if HydratePersistedBossCache() then
        done(true)
        return
    end
    -- The journal walk is never first, even after a restore that failed.
    Corpora.bossRestoring = nil

    RemoveEntriesByCategory("Boss")
    ClearBossInstanceCache()
    if self.ResetSearchCache then self:ResetSearchCache() end

    if not EncounterJournal then
        if not (ns.Caps and ns.Caps.journal) then return end
        EncounterJournal_LoadUI()
    end

    local getNumTiers       = EJ("GetNumTiers") or _G.EJ_GetNumTiers
    local getCurrentTier    = EJ("GetCurrentTier") or _G.EJ_GetCurrentTier
    local selectTier        = EJ("SelectTier") or _G.EJ_SelectTier
    local getInstanceByIdx  = EJ("GetInstanceByIndex")
    local selectInstance    = EJ("SelectInstance")
    local getEncounterByIdx = EJ("GetEncounterInfoByIndex")
    local getCreatureInfo   = EJ("GetCreatureInfo") or _G.EJ_GetCreatureInfo
    if not getInstanceByIdx or not getEncounterByIdx or not selectTier then
        done(false)
        return
    end

    bossScanGeneration = bossScanGeneration + 1
    local myGen = bossScanGeneration
    local ejFrame = _G["EncounterJournal"]
    local savedOnEvent
    if ejFrame then
        savedOnEvent = ejFrame:GetScript("OnEvent")
        ejFrame:SetScript("OnEvent", nil)
    end

    local savedTier = getCurrentTier and getCurrentTier()
    local numTiers = (getNumTiers and getNumTiers()) or 10
    local state = { tier = 1, raidIdx = 1, instIdx = 1, encIdx = 1, instID = nil, instName = nil }
    local raidModes = { false, true }
    local budgetMs = 4
    local cacheRows = {}
    -- Instances repeat across EJ tiers (original expansion plus current
    -- roster tiers), which would emit the same encounter once per tier
    -- and double every row downstream (search results, pin matching).
    -- First tier wins.
    local seenEncounters = {}
    local emittedSinceRefresh = false

    local function finish(changed, err)
        if savedTier and selectTier then selectTier(savedTier) end
        if ejFrame and savedOnEvent then ejFrame:SetScript("OnEvent", savedOnEvent) end
        if changed then PersistBossCache(cacheRows) end
        done(changed, err)
    end

    local function step()
        if myGen ~= bossScanGeneration then
            finish(false, "cancelled")
            return
        end

        local start = debugprofilestop and debugprofilestop() or 0
        while state.tier <= numTiers do
            selectTier(state.tier)
            local isRaid = raidModes[state.raidIdx]
            if isRaid == nil then
                state.tier = state.tier + 1
                state.raidIdx = 1
                state.instIdx = 1
                state.encIdx = 1
                state.instID = nil
                state.instName = nil
            elseif not state.instID then
                local instID, instName = getInstanceByIdx(state.instIdx, isRaid)
                if not instID then
                    state.raidIdx = state.raidIdx + 1
                    state.instIdx = 1
                    state.encIdx = 1
                else
                    state.instID = instID
                    state.instName = instName
                    state.encIdx = 1
                    if selectInstance then selectInstance(instID) end
                end
            else
                local processed = 0
                while processed < 10 do
                    local encName, _, encID = getEncounterByIdx(state.encIdx)
                    if not encName then
                        state.instIdx = state.instIdx + 1
                        state.instID = nil
                        state.instName = nil
                        state.encIdx = 1
                        break
                    end
                    if not (encID and seenEncounters[encID]) then
                        if encID then seenEncounters[encID] = true end
                        local entry = AddBossEntry(state.tier, isRaid, state.instID, state.instName, encName, encID, getCreatureInfo)
                        AddBossCacheRow(cacheRows, state.tier, isRaid, state.instID, state.instName, encName, encID, entry)
                        emittedSinceRefresh = true
                    end
                    state.encIdx = state.encIdx + 1
                    processed = processed + 1
                end
            end

            if debugprofilestop and (debugprofilestop() - start) >= budgetMs then
                if emittedSinceRefresh and self.SchedulePartialSearchRefresh then
                    emittedSinceRefresh = false
                    self:SchedulePartialSearchRefresh(150)
                end
                Utils.SafeAfter(0, function()
                    local ok, err = xpcall(step, Utils.ErrorHandler)
                    if not ok then finish(false, err) end
                end)
                return
            end
        end

        finish(true)
    end

    Utils.SafeAfter(0, function()
        local ok, err = xpcall(step, Utils.ErrorHandler)
        if not ok then finish(false, err) end
    end)
end

function Database:PopulateDynamicTalents()
    RemoveEntriesByCategory("Talent")
    if self.ResetSearchCache then self:ResetSearchCache() end

    local SI = C_SpecializationInfo
    local Caps = ns.Caps
    -- MoP Classic: six tiers of three on the window's Talents tab, one
    -- chosen a tier.
    if Caps and Caps.talentTiers then
        local group = SI.GetActiveSpecGroup and SI.GetActiveSpecGroup() or 1
        local talents = _G["TALENTS"] or "Talents"
        local tierInfo = _G["GetTalentTierInfo"]
        local consts = _G["Constants"] and _G["Constants"].TalentConsts
        local columns = consts and consts.NumTalentColumns or 3
        for tier = 1, _G["MAX_NUM_TALENT_TIERS"] or 6 do
            local level = tierInfo and select(3, tierInfo(tier, group))
            local tierName = level and ((_G["LEVEL"] or "Level") .. " " .. level) or nil
            local kw = { "talent", "talents", "tier" }
            for column = 1, columns do
                Utils.SliceCheckpoint()
                local ok, info = pcall(SI.GetTalentInfo, { tier = tier, column = column, groupIndex = group })
                if ok and type(info) == "table" and info.name and info.name ~= "" then
                    uiSearchData[#uiSearchData + 1] = {
                        name = info.name,
                        nameLower = slower(info.name),
                        keywords = kw,
                        keywordsLower = kw,
                        category = "Talent",
                        icon = info.icon,
                        spellID = (info.spellID or 0) > 0 and info.spellID or nil,
                        spellName = info.name,
                        talentTab = 2,
                        talentTier = tier,
                        talentColumn = column,
                        talentID = info.talentID,
                        talentGroup = group,
                        talentIsAllocated = info.selected or info.known or false,
                        buttonFrame = "TalentMicroButton",
                        path = { talents, tierName },
                        steps = { { buttonFrame = "TalentMicroButton" }, { waitForFrame = "PlayerTalentFrame", tabIndex = 2 } },
                    }
                end
            end
        end
        return true
    end

    -- Era and Anniversary: tabs of talents read by index.
    local numTabs, numTalents = _G["GetNumTalentTabs"], _G["GetNumTalents"]
    if Caps and Caps.talentTrees and numTabs and numTalents then
        local group = SI.GetActiveSpecGroup and SI.GetActiveSpecGroup() or 1
        local talents = _G["TALENTS"] or "Talents"
        local treeKw = { "talent", "talents", "tree", "spec" }
        for tab = 1, numTabs() or 0 do
            local spec = SI.GetSpecializationInfo and { SI.GetSpecializationInfo(tab) } or {}
            local tabName, tabIcon = spec[2], spec[4]
            local kw = { "talent", "talents" }
            if tabName and tabName ~= "" then
                kw[3] = slower(tabName)
                -- The tree itself: the window opens on it.
                uiSearchData[#uiSearchData + 1] = {
                    name = tabName,
                    nameLower = slower(tabName),
                    keywords = treeKw,
                    keywordsLower = treeKw,
                    category = "Talent",
                    icon = tabIcon,
                    talentTab = tab,
                    talentGroup = group,
                    buttonFrame = "TalentMicroButton",
                    path = { talents },
                    steps = { { buttonFrame = "TalentMicroButton" }, { waitForFrame = "PlayerTalentFrame", tabIndex = tab } },
                }
            end
            for index = 1, numTalents(tab) or 0 do
                Utils.SliceCheckpoint()
                local ok, info = pcall(SI.GetTalentInfo, { specializationIndex = tab, talentIndex = index, groupIndex = group })
                if ok and type(info) == "table" and info.name and info.name ~= "" then
                    uiSearchData[#uiSearchData + 1] = {
                        name = info.name,
                        nameLower = slower(info.name),
                        keywords = kw,
                        keywordsLower = kw,
                        category = "Talent",
                        icon = info.icon,
                        spellID = info.spellID,
                        spellName = info.name,
                        talentTab = tab,
                        talentIndex = index,
                        talentID = info.talentID,
                        talentGroup = group,
                        talentRank = info.rank,
                        talentMaxRank = info.maxRank,
                        talentIsAllocated = (info.rank or 0) > 0,
                        buttonFrame = "TalentMicroButton",
                        path = { talents, tabName },
                        steps = { { buttonFrame = "TalentMicroButton" }, { waitForFrame = "PlayerTalentFrame", tabIndex = tab } },
                    }
                end
            end
        end
        return true
    end

    if not C_ClassTalents or not C_ClassTalents.GetActiveConfigID
       or not C_Traits or not C_Traits.GetConfigInfo
       or not C_Traits.GetTreeNodes or not C_Traits.GetNodeInfo
       or not C_Traits.GetEntryInfo or not C_Traits.GetDefinitionInfo then
        return false
    end
    local configID = C_ClassTalents.GetActiveConfigID()
    if not configID then return false end

    local cfgOk, configInfo = pcall(C_Traits.GetConfigInfo, configID)
    if not cfgOk or type(configInfo) ~= "table" or type(configInfo.treeIDs) ~= "table" then
        return false
    end

    -- Per-tree proto. Talents in the same tree share category, keywords,
    -- buttonFrame, path, talentConfigID, talentTreeID, and the first two
    -- navigation steps. With ~3 trees driving ~140 entries, each entry
    -- shrinks from 15 fields to 7.
    local treeMTByID = {}
    local SHARED_TALENT_KW = { "talent", "talents", "spec" }
    local function getTreeMT(treeID)
        local cached = treeMTByID[treeID]
        if cached then return cached end
        local baseStep1 = { buttonFrame = "PlayerSpellsMicroButton" }
        local baseStep2 = { waitForFrame = "PlayerSpellsFrame", tabIndex = 2 }
        local proto = {
            category       = "Talent",
            buttonFrame    = "PlayerSpellsMicroButton",
            keywords       = SHARED_TALENT_KW,
            keywordsLower  = SHARED_TALENT_KW,
            path           = { _G["TALENTS"] or "Talents" },
            talentConfigID = configID,
            talentTreeID   = treeID,
        }
        local mt = {
            __index = function(t, k)
                if k == "steps" then
                    local v = {
                        baseStep1, baseStep2,
                        { talentNodeID = t.talentNodeID, talentTreeID = treeID },
                    }
                    rawset(t, "steps", v)
                    return v
                end
                return proto[k]
            end,
            __index_proto = proto,
        }
        treeMTByID[treeID] = mt
        return mt
    end

    local seen = {}

    local function injectEntry(treeID, nodeID, entryID, isChoice, nodeInfo)
        local eok, entryInfo = pcall(C_Traits.GetEntryInfo, configID, entryID)
        if not eok or type(entryInfo) ~= "table" then return end
        local defID = entryInfo.definitionID
        if not defID then return end
        local dok, defInfo = pcall(C_Traits.GetDefinitionInfo, defID)
        if not dok or type(defInfo) ~= "table" then return end

        local spellID = defInfo.spellID or defInfo.overriddenSpellID
        local name = defInfo.overrideName
        local icon
        if spellID and C_Spell and C_Spell.GetSpellInfo then
            local sok, spellInfo = pcall(C_Spell.GetSpellInfo, spellID)
            if sok and spellInfo then
                if not name or name == "" then name = spellInfo.name end
                icon = spellInfo.iconID
            end
        end
        if not name or name == "" then return end
        if seen[name .. "|" .. (spellID or 0)] then return end
        seen[name .. "|" .. (spellID or 0)] = true

        -- Row renderer desaturates the icon for unspecced talents.
        local isAllocated
        if isChoice then
            isAllocated = nodeInfo.activeEntry and nodeInfo.activeEntry.entryID == entryID
        else
            isAllocated = (nodeInfo.activeRank or 0) > 0
        end

        uiSearchData[#uiSearchData + 1] = setmetatable({
            name = name,
            nameLower = slower(name),
            icon = icon,
            spellID = spellID,
            spellName = name,
            talentNodeID = nodeID,
            talentEntryID = entryID,
            talentIsChoice = isChoice or false,
            talentIsAllocated = isAllocated and true or false,
        }, getTreeMT(treeID))
    end

    for _, treeID in ipairs(configInfo.treeIDs) do
        local nok, nodeIDs = pcall(C_Traits.GetTreeNodes, treeID)
        if nok and type(nodeIDs) == "table" then
            for _, nodeID in ipairs(nodeIDs) do
                Utils.SliceCheckpoint()
                local niok, nodeInfo = pcall(C_Traits.GetNodeInfo, configID, nodeID)
                if niok and type(nodeInfo) == "table" and type(nodeInfo.entryIDs) == "table" then
                    local isChoice = #nodeInfo.entryIDs > 1
                    for _, entryID in ipairs(nodeInfo.entryIDs) do
                        injectEntry(treeID, nodeID, entryID, isChoice, nodeInfo)
                    end
                end
            end
        end
    end
    self:InjectTalentSwapRows()
    return true
end

-- A cached row keeps whatever icon the container reported, but a row written
-- before the client had the item cached carries none. Resolving from the id
-- costs nothing here and is the difference between a real icon and a blank.
-- Bank and bag storage share one subsystem. Bundled onto a single table
-- rather than ~17 file-scope locals: a Lua chunk caps at 200 locals and this
-- file was already close, so each loose helper here is a real cost.
local Stored = {}
ns.Stored = Stored

function Stored.ItemIcon(itemID)
    if not itemID then return nil end
    if C_Item and C_Item.GetItemIconByID then
        return C_Item.GetItemIconByID(itemID)
    end
    return nil
end

-- One layout for every stored-item cache (bank tabs, bag slots): "tab" is the
-- container id in both cases. Shared deliberately -- a field added for one has
-- to exist in the other or the two caches drift apart silently.
-- bound: any copy soulbound or warbound, so it has no auction price (last:
-- a record from before it reads nil).
Stored.STORED_ITEM_ROW_SPEC = {
    { "itemID" }, { "count" }, { "tab" }, { "slot" },
    { "name" }, { "icon" }, { "quality" }, { "bound" },
}

-- A container's name for a grid header: the bag's own item, or the bank.
function Stored.ContainerName(bagID)
    if BANK_CONTAINER and bagID == BANK_CONTAINER then return _G["BANK"] or "Bank" end
    local getName = (C_Container and C_Container.GetBagName) or GetBagName
    return getName and getName(bagID) or nil
end

-- Every container's slots, sizes and names, so the item grid shows bags
-- and bank as they look opened. One string per container, a slot a few
-- bytes: "3*20,,1" is the record's third row twenty times, an empty slot,
-- then its first row once (no byte a saved file escapes).
function Stored.Layout(slots, sizes, names)
    local boxes = {}
    for i = 1, #slots do
        local s = slots[i]
        local box = boxes[s.tab] or {}
        boxes[s.tab] = box
        box[s.slot] = (s.count or 1) > 1 and (s.row .. "*" .. s.count) or tostring(s.row)
    end
    local packed = {}
    for tab, box in pairs(boxes) do
        local last = 0
        for slot in pairs(box) do
            if slot > last then last = slot end
        end
        for slot = 1, last do box[slot] = box[slot] or "" end
        packed[tab] = Utils.tconcat(box, ",", 1, last)
    end
    return { slots = packed, sizes = sizes, names = names }
end

Stored.BAG_STORED_KEYWORDS = { "bag", "item", "inventory" }
Stored.BANK_STORED_KEYWORDS = { "bank", "storage", "vault" }
-- Deliberately without "bank": @bank means a character's own bank, and the
-- warband bank answers to its own name instead. The localized label's words
-- are appended at first use so this matches on non-enUS clients too.
Stored.WARBAND_STORED_KEYWORDS = { "warband", "storage", "vault" }
local warbandKeywordsBuilt = false
local function WarbandKeywords()
    if not warbandKeywordsBuilt then
        warbandKeywordsBuilt = true
        local label = ns.WarbandBankLabel()
        local words = label and SearchText.Tokenize(slower(label))
        if words then
            local kw = Stored.WARBAND_STORED_KEYWORDS
            for i = 1, #words do
                local w = words[i]
                local dup = false
                for k = 1, #kw do
                    if kw[k] == w then dup = true break end
                end
                if not dup then kw[#kw + 1] = w end
            end
        end
    end
    return Stored.WARBAND_STORED_KEYWORDS
end

-- Merges one cached character's rows into an item-keyed accumulator shared by
-- the bank and bag providers, so an item held by several characters becomes a
-- single result that names all of them.
function Stored.AbsorbStoredRows(record, holderName, charKey, itemMap, order)
    if type(record) ~= "table" or type(record.packed) ~= "string" then return end
    local tabs = type(record.tabs) == "table" and record.tabs
    local rows = Utils.UnpackRows(record.packed, Stored.STORED_ITEM_ROW_SPEC)
    for i = 1, #rows do
        local row = rows[i]
        local itemID = row.itemID
        if itemID then
            local entry = itemMap[itemID]
            if not entry then
                entry = { row = row, total = 0, holders = {} }
                itemMap[itemID] = entry
                order[#order + 1] = entry
            end
            entry.total = entry.total + (row.count or 1)
            entry.holders[#entry.holders + 1] = {
                charKey = charKey,
                name = holderName,
                class = record.class,
                count = row.count or 1,
                tab = row.tab,
                tabName = tabs and tabs[row.tab],
                slot = row.slot,
            }
        end
    end
end

function Stored.StoredCacheStore(cacheField, verField, ver)
    local db = EasyFind and EasyFind.db
    if not db then return nil end
    if type(db[cacheField]) ~= "table" or db[verField] ~= ver then
        db[cacheField] = { chars = {} }
        db[verField] = ver
    end
    db[cacheField].chars = db[cacheField].chars or {}
    return db[cacheField]
end

function Stored.StoredCharRecord(packed, tabs)
    return {
        name = ns.PlayerName() or "?",
        realm = ns.RealmName() or "?",
        class = select(2, UnitClass("player")),
        scannedAt = time and time() or 0,
        tabs = tabs,
        packed = packed,
    }
end

-- One search row for an item held in storage. storedHolders/storedCount carry
-- who has it; storedRemote marks the ones this character cannot reach, which is
-- the single fact every click/icon/tooltip consumer needs (see
-- Handlers:IsRemoteStoredItem). Subtext is built here, once per populate,
-- rather than per row per keystroke in the render loop.
-- One per category and remote flag; the holder line is built on first read.
Stored.ROW_MTS = {}
local function StoredRowMT(category, remote)
    local key = category .. (remote and "+" or "")
    local mt = Stored.ROW_MTS[key]
    if not mt then
        mt = Utils.LeanRowMT({ category = category, lookupRow = true, storedRemote = remote or nil }, {
            storedSubtext = function(row) return ns.StoredHoldersText(row.storedHolders, category) end,
        })
        Stored.ROW_MTS[key] = mt
    end
    return mt
end

-- A mount kept as an item (every one before Wrath): the client's Mount
-- subclass, or on Era, which files them as Junk, its own list.
function Stored.IsMountItem(itemID)
    if ns.ERA_MOUNT_ITEMS then return ns.ERA_MOUNT_ITEMS[itemID] == true end
    local getInfo = C_Item and C_Item.GetItemInfoInstant
    if not (getInfo and itemID) then return false end
    local _, _, _, _, _, classID, subclassID = getInfo(itemID)
    local misc = Enum and Enum.ItemClass and Enum.ItemClass.Miscellaneous or 15
    local mount = Enum and Enum.ItemMiscellaneousSubclass and Enum.ItemMiscellaneousSubclass.Mount or 5
    return classID == misc and subclassID == mount
end

-- Words an item answers to past its name: a mount item, "mount".
function Stored.AddItemKindWords(kw, itemID)
    if not Stored.IsMountItem(itemID) then return end
    kw[#kw + 1] = slower(_G["MOUNT"] or "Mount")
    kw[#kw + 1] = slower(_G["MOUNTS"] or "Mounts")
end

function Stored.EmitStoredRow(entry, category, keywords, remote)
    local row = entry.row
    local itemID = row.itemID
    local name = row.name or (GetItemInfo and GetItemInfo(itemID))
        or ((_G["ITEM"] or "Item") .. " " .. itemID)
    local equipLoc = Utils.GetItemEquipLoc(itemID)
    local nameLower = slower(name)
    local kw = { nameLower }
    for i = 1, #keywords do kw[#kw + 1] = keywords[i] end
    Stored.AddItemKindWords(kw, itemID)
    return setmetatable({
        name = name,
        nameLower = nameLower,
        keywords = kw,
        icon = row.icon or Stored.ItemIcon(itemID),
        itemID = itemID,
        quality = row.quality,
        equipLoc = equipLoc,
        isEquippable = Utils.IsRealEquipLoc(equipLoc),
        storedCount = entry.total,
        storedHolders = entry.holders,
    }, StoredRowMT(category, remote))
end

-- Which characters a storage scope admits. "current" and a specific key are
-- both single-character; "all" admits every cached character.
function Stored.ScopeAdmits(scope, charKey, currentKey)
    if scope == "current" then return charKey == currentKey end
    if type(scope) == "string" and scope ~= "" and scope ~= "all" then
        return charKey == scope
    end
    return true
end

-- Forward declaration: the live provider below folds the other characters'
-- cached rows in, but that helper needs the live walk's item map, so it is
-- defined after the provider it serves.

-- NUM_BAG_SLOTS counts only the four general bags, so a walk bounded by it
-- skips the reagent bag entirely. Exported: any walk over "the bags I am
-- carrying" must use this, or it silently misses a container.
function ns.MaxCarriedBagIndex()
    local maxBag = NUM_BAG_SLOTS or 4
    if NUM_TOTAL_EQUIPPED_BAG_SLOTS and NUM_TOTAL_EQUIPPED_BAG_SLOTS > maxBag then
        maxBag = NUM_TOTAL_EQUIPPED_BAG_SLOTS
    end
    local reagentBag = Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag
    if reagentBag and reagentBag > maxBag then maxBag = reagentBag end
    return maxBag
end

-- Reads the carried bags into an item-keyed map. Shared by the search provider
-- and the logout snapshot, so the cache is written even in a session where the
-- player never searched their bags.
function Stored.WalkPlayerBags()
    local CONT = C_Container
    local getNumSlots = (CONT and CONT.GetContainerNumSlots) or GetContainerNumSlots
    local getItemInfo = (CONT and CONT.GetContainerItemInfo)  or GetContainerItemInfo
    if not getNumSlots or not getItemInfo then return nil, nil end

    local itemMap = {}
    local order = {}
    local sizes = {}
    local slotsSeen = 0
    for bag = 0, ns.MaxCarriedBagIndex() do
        local slots = getNumSlots(bag) or 0
        slotsSeen = slotsSeen + slots
        if slots > 0 then sizes[bag] = slots end
        for slot = 1, slots do
            local raw = getItemInfo(bag, slot)
            if raw then
                local itemID, texture, link, count, bound
                if type(raw) == "table" then
                    itemID, texture, link, count = raw.itemID, raw.iconFileID, raw.hyperlink, raw.stackCount
                    bound = raw.isBound
                else
                    -- Classic-era multi-return layout.
                    texture = raw
                    local _
                    _, count, _, _, _, _, link, _, _, itemID, bound = getItemInfo(bag, slot)
                end
                if itemID then
                    local entry = itemMap[itemID]
                    if not entry then
                        entry = { texture = texture, link = link, totalCount = 0, locations = {} }
                        itemMap[itemID] = entry
                        order[#order + 1] = itemID
                    end
                    entry.totalCount = entry.totalCount + (count or 1)
                    entry.bound = entry.bound or bound or nil
                    entry.locations[#entry.locations + 1] = { bag = bag, slot = slot, count = count or 1 }
                end
            end
        end
    end
    return itemMap, order, slotsSeen, sizes
end

-- Spec switching and saved talent loadouts as Talents-category rows: typing
-- "holy" or "spec" swaps specialization, a loadout name loads it. Both row
-- kinds carry stable IDs (specSetIndex / loadoutConfigID) so they dispatch
-- field-based like window commands, staying pinnable and bindable. Names and
-- icons come localized from the APIs.
local TALENT_SPEC_KW = { "spec", "specialization", "swap", "switch", "talents" }
local TALENT_LOADOUT_KW = { "loadout", "loadouts", "build", "talents", "swap", "switch" }

function Database:InjectTalentSwapRows()
    -- Forever answers one "specialization" named after the class.
    if ns.Caps and ns.Caps.specs == false then return end
    local specPath = { _G["TALENTS"] or "Talents" }
    local getNumSpecs = (C_SpecializationInfo and C_SpecializationInfo.GetNumSpecializations)
        or GetNumSpecializations
    local getSpec = (C_SpecializationInfo and C_SpecializationInfo.GetSpecialization)
        or GetSpecialization
    local getSpecInfo = (C_SpecializationInfo and C_SpecializationInfo.GetSpecializationInfo)
        or GetSpecializationInfo
    if not (getNumSpecs and getSpecInfo) then return end

    local activeSpec = getSpec and getSpec()
    -- Green matching the outfit rows' currently-equipped tint (0.3, 1, 0.3).
    local activeLabel = "|cff4dff4d" .. L["TALENT_CURRENTLY_ACTIVE"] .. "|r"
    for i = 1, getNumSpecs() or 0 do
        local ok, specID, specName, _, specIcon = pcall(getSpecInfo, i)
        if ok and specID and specName and specName ~= "" then
            local isActive = (i == activeSpec) or nil
            uiSearchData[#uiSearchData + 1] = {
                name = specName,
                nameLower = slower(specName),
                icon = specIcon,
                category = "Talent",
                path = specPath,
                keywords = TALENT_SPEC_KW,
                keywordsLower = TALENT_SPEC_KW,
                specSetIndex = i,
                specIsActive = isActive,
                searchCommandDesc = isActive and activeLabel
                    or L["TALENT_SPEC_SUBTEXT"],
            }
        end
    end

    if not (C_ClassTalents and C_ClassTalents.GetConfigIDsBySpecID
            and C_Traits and C_Traits.GetConfigInfo) then
        return
    end
    -- ONLY the active spec's loadouts. Loading one auto-commits (measured:
    -- LoadConfig starts the ~5s commit cast itself), so each row is a clean
    -- one-click action. Another spec's loadout would need a spec swap plus a
    -- gated second commit; the spec rows above cover that -- swap first, and
    -- the new spec's loadouts appear (the spec-change event re-dirties this
    -- provider).
    if not activeSpec then return end
    local okID, specID, specName, _, specIcon = pcall(getSpecInfo, activeSpec)
    if not (okID and specID) then return end
    local okCfg, configIDs = pcall(C_ClassTalents.GetConfigIDsBySpecID, specID)
    if not (okCfg and type(configIDs) == "table") then return end
    -- The loadout the talent UI considers selected, i.e. the one the player
    -- is "in". Same record LoadTalentConfig maintains after every load.
    local lastSelected
    if C_ClassTalents.GetLastSelectedSavedConfigID then
        local okSel, sel = pcall(C_ClassTalents.GetLastSelectedSavedConfigID, specID)
        if okSel then lastSelected = sel end
    end
    for i = 1, #configIDs do
        local loadoutID = configIDs[i]
        local infoOk, info = pcall(C_Traits.GetConfigInfo, loadoutID)
        if infoOk and type(info) == "table" and info.name and info.name ~= "" then
            -- Keywords: the shared loadout words plus the spec's name, so
            -- "frost loadout" finds it.
            local kw = { slower(specName or "") }
            for k = 1, #TALENT_LOADOUT_KW do kw[#kw + 1] = TALENT_LOADOUT_KW[k] end
            local isActive = (loadoutID == lastSelected) or nil
            uiSearchData[#uiSearchData + 1] = {
                name = info.name,
                nameLower = slower(info.name),
                icon = specIcon,
                category = "Talent",
                path = specPath,
                keywords = kw,
                keywordsLower = kw,
                loadoutConfigID = loadoutID,
                loadoutIsActive = isActive,
                searchCommandDesc = isActive and activeLabel
                    or L["TALENT_LOADOUT_SUBTEXT"],
            }
        end
    end
end

-- LoadConfig applies the BUILD but not which saved loadout the talent UI
-- considers selected; with the frame closed nothing else updates it, so the
-- frame later shows the wrong loadout ("Default Loadout") and treats the live
-- tree as a staged diff (red Apply Changes after a reload). Blizzard's talent
-- frame pairs every load with UpdateLastSelectedSavedConfigID(specID,
-- configID); the call is VERIFIED via the getter and falls back to the
-- single-argument form, so a signature drift surfaces as a wrong dropdown at
-- worst, never silently.
local function UpdateLastSelectedLoadout(configID)
    local CT = C_ClassTalents
    if not (CT and CT.UpdateLastSelectedSavedConfigID) then return end
    local getSpec = (C_SpecializationInfo and C_SpecializationInfo.GetSpecialization)
        or GetSpecialization
    local getSpecInfo = (C_SpecializationInfo and C_SpecializationInfo.GetSpecializationInfo)
        or GetSpecializationInfo
    local specIndex = getSpec and getSpec()
    local specID = specIndex and getSpecInfo and getSpecInfo(specIndex)
    local function selectedNow()
        if not (CT.GetLastSelectedSavedConfigID and specID) then return nil end
        local ok, id = pcall(CT.GetLastSelectedSavedConfigID, specID)
        if ok then return id end
        return nil
    end
    if specID then
        pcall(CT.UpdateLastSelectedSavedConfigID, specID, configID)
        local sel = selectedNow()
        if sel == configID or sel == nil then return end
    end
    pcall(CT.UpdateLastSelectedSavedConfigID, configID)
end

local function LoadTalentConfig(configID)
    if not (C_ClassTalents and C_ClassTalents.LoadConfig) then return false end
    local ok = (xpcall(C_ClassTalents.LoadConfig, Utils.ErrorHandler, configID, true))
    if ok then UpdateLastSelectedLoadout(configID) end
    return ok
end

-- Executes a spec/loadout row. Combat is a hard veto for both APIs; the
-- localized combat error keeps the refusal visible instead of silent.
-- Loadouts are always the active spec's (rows only inject for it), and
-- LoadConfig auto-commits, so both actions are single calls.
function ns.RunTalentSwap(specIndex, loadoutConfigID)
    if InCombatLockdown() then
        if EasyFind and EasyFind.Print then
            EasyFind:Print(_G["ERR_NOT_IN_COMBAT"] or "")
        end
        return false
    end
    if specIndex then
        local setSpec = (C_SpecializationInfo and C_SpecializationInfo.SetSpecialization)
            or SetSpecialization
        if setSpec then
            return (xpcall(setSpec, Utils.ErrorHandler, specIndex))
        end
    elseif loadoutConfigID then
        return LoadTalentConfig(loadoutConfigID)
    end
    return false
end

Corpora.BAG_MT = Utils.LeanRowMT({ category = "Bag" }, { steps = function(row)
    return {
        { buttonFrame = row.buttonFrame },
        { containerBag = row.bagID, containerSlot = row.bagSlot, allLocations = row.bagLocations },
    }
end })

function Database:PopulateDynamicBags()
    local isRealEquipLoc = Utils.IsRealEquipLoc
    local getEquipLoc = Utils.GetItemEquipLoc
    local getQuality = C_Item and C_Item.GetItemQualityByID

    local itemMap, order, _, sizes = Stored.WalkPlayerBags()
    if not itemMap then return false end

    RemoveEntriesByCategory("Bag")
    if self.ResetSearchCache then self:ResetSearchCache() end

    for _, itemID in ipairs(order) do
        Utils.SliceCheckpoint()
        local info = itemMap[itemID]
        local name = info.link and info.link:match("%[(.-)%]") or (GetItemInfo and GetItemInfo(itemID)) or ((_G["ITEM"] or "Item") .. " " .. itemID)
        local quality
        if getQuality then
            quality = getQuality(itemID)
        elseif GetItemInfo then
            quality = select(3, GetItemInfo(itemID))
        end
        -- Kept on the map entry too: the persist pass below reads it from
        -- there rather than resolving every item's quality a second time.
        info.quality = quality
        local equipLoc = getEquipLoc(itemID)
        local isEquippable = isRealEquipLoc(equipLoc)
        local first = info.locations[1]
        local bagBtn = first.bag == 0 and "MainMenuBarBackpackButton"
            or ("CharacterBag" .. (first.bag - 1) .. "Slot")
        local nameLower = slower(name)
        local kw = { "bag", "item", "inventory", nameLower }
        Stored.AddItemKindWords(kw, itemID)
        local searchEntry = setmetatable({
            name = name,
            nameLower = nameLower,
            keywords = kw,
            icon = info.texture,
            itemID = itemID,
            quality = quality,
            equipLoc = equipLoc,
            isEquippable = isEquippable,
            bagID = first.bag,
            bagSlot = first.slot,
            bagItemLink = info.link,
            bagCount = info.totalCount,
            bagLocations = info.locations,
            buttonFrame = bagBtn,
        }, Corpora.BAG_MT)
        uiSearchData[#uiSearchData + 1] = searchEntry
        -- Kept so the cross-character pass below can hang other holders off
        -- this row; the emitted row is a different table from the walk entry.
        info.searchEntry = searchEntry
    end

    -- This character's bags were just read live; record them so the OTHER
    -- characters can be searched from anywhere, then fold those in.
    self:PersistBagContents(itemMap, order, sizes)
    Stored.AppendOtherCharacterBagRows(itemMap)
    return true
end

-- Rows for items held only by other characters, plus holder lists attached to
-- the live rows above for items this character also has. Nothing here is
-- clickable: an alt's bag slot cannot be opened, so these rows carry no steps
-- and behave as a lookup (link, drag, tooltip) like catalog rows.
function Stored.AppendOtherCharacterBagRows(liveItemMap)
    local db = EasyFind and EasyFind.db
    local store = db and type(db.bagCache) == "table" and db.bagCache
    if not store or db.bagCacheVer ~= ns.BAG_CACHE_VER then return end
    local chars = store.chars
    if type(chars) ~= "table" then return end

    local scope = db.bagScope
    if scope == "current" then return end

    local currentKey = CharKey()
    local itemMap, order = {}, {}
    for charKey, record in pairs(chars) do
        if charKey ~= currentKey and Stored.ScopeAdmits(scope, charKey, currentKey) then
            Stored.AbsorbStoredRows(record, record.name, charKey, itemMap, order)
        end
    end

    for i = 1, #order do
        local entry = order[i]
        -- Already on screen as a live row: hang the other holders off it
        -- instead of emitting a duplicate the player has to reconcile. The
        -- player's own stack leads the list, or the row would read as though
        -- only the alts had any.
        local live = liveItemMap and liveItemMap[entry.row.itemID]
        if live and live.searchEntry then
            local holders = { {
                charKey = currentKey,
                name = ns.PlayerName() or "?",
                class = select(2, UnitClass("player")),
                count = live.totalCount or 1,
            } }
            for h = 1, #entry.holders do holders[#holders + 1] = entry.holders[h] end
            live.searchEntry.storedHolders = holders
            live.searchEntry.storedSubtext = ns.StoredHoldersText(holders, "Bag")
        elseif not live then
            uiSearchData[#uiSearchData + 1] =
                Stored.EmitStoredRow(entry, "Bag", Stored.BAG_STORED_KEYWORDS, true)
        end
    end
end

function Stored.BagCacheStore()
    return Stored.StoredCacheStore("bagCache", "bagCacheVer", ns.BAG_CACHE_VER)
end

-- Records the carried bags for later cross-character searches. Takes the walk
-- the caller already did rather than re-reading every container. An empty
-- result is still persisted: unlike the bank, empty bags are a real state, and
-- refusing to store it would leave a stale list forever.
function Database:PersistBagContents(itemMap, order, sizes)
    if not itemMap or not order then
        local slotsSeen
        itemMap, order, slotsSeen, sizes = Stored.WalkPlayerBags()
        -- Zero SLOTS (not zero items) means the containers have not reported
        -- yet, which happens on the login-time record. Writing that would
        -- replace a good snapshot with an empty one and quietly lose the
        -- character. Zero items across real slots IS persisted -- empty bags
        -- are a state the player can actually be in.
        if slotsSeen == 0 then return false end
    end
    local store = Stored.BagCacheStore()
    if not store or type(order) ~= "table" then return false end

    local getQuality = C_Item and C_Item.GetItemQualityByID
    local rows, slots = {}, {}
    for i = 1, #order do
        local itemID = order[i]
        local info = itemMap[itemID]
        local first = info.locations and info.locations[1]
        for _, loc in ipairs(info.locations) do
            slots[#slots + 1] = { tab = loc.bag, slot = loc.slot, row = i, count = loc.count or 1 }
        end
        -- Already resolved when the search provider did the walk; resolved here
        -- when the logout snapshot did it instead.
        local quality = info.quality
        if quality == nil and getQuality then quality = getQuality(itemID) end
        rows[i] = {
            itemID = itemID,
            count = info.totalCount,
            tab = first and first.bag,
            slot = first and first.slot,
            name = info.link and info.link:match("%[(.-)%]"),
            icon = info.texture,
            quality = quality,
            bound = info.bound,
        }
    end

    local record = Stored.StoredCharRecord(Utils.PackRows(rows, Stored.STORED_ITEM_ROW_SPEC))
    local names = {}
    for bag in pairs(sizes) do names[bag] = Stored.ContainerName(bag) end
    record.layout = Stored.Layout(slots, sizes, names)
    store.chars[CharKey()] = record
    return true
end

-- Retail and Forever bank in tabs: C_Bank reports which are purchased for
-- each bank type, and WHICH TYPE each tab is. Character tabs hold one
-- character's items; account tabs are shared by the whole warband, so
-- storing those per character would report one warband stack as though
-- every alt owned its own copy. The classic clients have no tabs: their
-- bank is BANK_CONTAINER plus the bank bag slots (GetCharacterBankTabs).
function Stored.CollectBankTabs(bankType, out)
    if not (C_Bank and C_Bank.FetchPurchasedBankTabData and bankType) then return out end
    local ok, tabs = pcall(C_Bank.FetchPurchasedBankTabData, bankType)
    if not ok or type(tabs) ~= "table" then return out end
    for i = 1, #tabs do
        local tab = tabs[i]
        if type(tab) == "table" and tab.ID then
            out[#out + 1] = { id = tab.ID, name = tab.name }
        end
    end
    return out
end

function Stored.GetCharacterBankTabs()
    if C_Bank and C_Bank.FetchPurchasedBankTabData then
        return Stored.CollectBankTabs(Enum and Enum.BankType and Enum.BankType.Character, {})
    end
    if not BANK_CONTAINER then return {} end
    local tabs = { { id = BANK_CONTAINER, name = Stored.ContainerName(BANK_CONTAINER) } }
    local first = (NUM_BAG_SLOTS or 4) + 1
    for bag = first, first + (NUM_BANKBAGSLOTS or 0) - 1 do
        tabs[#tabs + 1] = { id = bag, name = Stored.ContainerName(bag) }
    end
    return tabs
end

function Stored.GetAccountBankTabs()
    return Stored.CollectBankTabs(Enum and Enum.BankType and Enum.BankType.Account, {})
end


-- Walks a set of tabs into aggregated per-item rows. Returns the rows, the
-- tab-id -> tab-name map for subtext, and how many slots were seen at all:
-- zero means the bank was not really open and the caller must discard the
-- result rather than persist an empty bank over a good scan.
function Stored.WalkBankTabs(tabs)
    local getNumSlots = C_Container and C_Container.GetContainerNumSlots
    local getItemInfo = C_Container and C_Container.GetContainerItemInfo
    if not (getNumSlots and getItemInfo) then return nil, nil, 0 end

    local itemMap, order, tabNames = {}, {}, {}
    local slotRows, sizes, rowOf = {}, {}, {}
    local slotsSeen = 0
    for t = 1, #tabs do
        local tabID = tabs[t].id
        tabNames[tabID] = tabs[t].name
        local slots = getNumSlots(tabID) or 0
        slotsSeen = slotsSeen + slots
        if slots > 0 then sizes[tabID] = slots end
        for slot = 1, slots do
            local info = getItemInfo(tabID, slot)
            local itemID = type(info) == "table" and info.itemID or nil
            if itemID then
                local row = itemMap[itemID]
                if not row then
                    local quality = info.quality
                    if quality == nil and C_Item and C_Item.GetItemQualityByID then
                        quality = C_Item.GetItemQualityByID(itemID)
                    end
                    row = {
                        itemID = itemID,
                        count = 0,
                        tab = tabID,
                        slot = slot,
                        name = info.hyperlink and info.hyperlink:match("%[(.-)%]"),
                        icon = info.iconFileID,
                        quality = quality,
                    }
                    itemMap[itemID] = row
                    order[#order + 1] = row
                    rowOf[itemID] = #order
                end
                row.count = row.count + (info.stackCount or 1)
                row.bound = row.bound or info.isBound or nil
                slotRows[#slotRows + 1] = { tab = tabID, slot = slot, row = rowOf[itemID], count = info.stackCount or 1 }
            end
        end
    end
    return order, tabNames, slotsSeen, Stored.Layout(slotRows, sizes, tabNames)
end

function Stored.BankCacheStore()
    return Stored.StoredCacheStore("bankCache", "bankCacheVer", ns.BANK_CACHE_VER)
end

-- What each character held of an item at its last scan, from the stored bag,
-- bank, mail and guild bank records: { [charKey] = { name, class, bags,
-- bank, mail, guild } }, then a
-- stamp that moves when some character's scan time does (the index is
-- rebuilt only then).
do
    local index, stamp = {}, nil
    -- A guild's bank is one more holder, under the guild's own key.
    local SOURCES = { { "bagCache", "bagCacheVer", "BAG_CACHE_VER", "bags" }, { "bankCache", "bankCacheVer", "BANK_CACHE_VER", "bank" },
                      { "mailCache", "mailCacheVer", "MAIL_CACHE_VER", "mail" },
                      { "guildBankCache", "guildBankCacheVer", "GUILD_BANK_CACHE_VER", "guild" } }

    local function Stores()
        local db = EasyFind and EasyFind.db
        local out = {}
        for i, src in ipairs(SOURCES) do
            local store = db and type(db[src[1]]) == "table" and db[src[2]] == ns[src[3]] and db[src[1]]
            out[i] = store and type(store.chars) == "table" and store.chars or nil
        end
        return out
    end

    local function Stamp(stores)
        local sum = 0
        for _, chars in pairs(stores) do
            for _, record in pairs(chars) do sum = sum + (type(record.scannedAt) == "number" and record.scannedAt or 0) + 1 end
        end
        return sum
    end

    function ns.StoredItemCounts(itemID)
        local stores = Stores()
        local now = Stamp(stores)
        if now ~= stamp then
            stamp = now
            wipe(index)
            for i, src in ipairs(SOURCES) do
                for charKey, record in pairs(stores[i] or {}) do
                    if type(record) == "table" and type(record.packed) == "string" then
                        for _, row in ipairs(Utils.UnpackRows(record.packed, Stored.STORED_ITEM_ROW_SPEC)) do
                            local id = row.itemID
                            if id then
                                local byChar = index[id] or {}
                                index[id] = byChar
                                local c = byChar[charKey] or { name = record.name, class = record.class, bags = 0, bank = 0 }
                                byChar[charKey] = c
                                c[src[4]] = (c[src[4]] or 0) + (row.count or 1)
                            end
                        end
                    end
                end
            end
        end
        return index[itemID], stamp
    end
end

-- Records what is in the bank while one is open, which is the only time the
-- client will say. The character tabs and the shared account tabs are stored
-- separately so the warband bank is counted once for the account instead of
-- once per alt that happened to visit a bank.
function Database:ScanBankContents()
    local store = Stored.BankCacheStore()
    if not store then return false end

    local scanned = false

    local charRows, charTabs, charSlots, charLayout = Stored.WalkBankTabs(Stored.GetCharacterBankTabs())
    if charSlots > 0 then
        local record = Stored.StoredCharRecord(Utils.PackRows(charRows, Stored.STORED_ITEM_ROW_SPEC), charTabs)
        record.layout = charLayout
        store.chars[CharKey()] = record
        scanned = true
    end

    local acctRows, acctTabs, acctSlots, acctLayout = Stored.WalkBankTabs(Stored.GetAccountBankTabs())
    if acctSlots > 0 then
        store.account = {
            scannedAt = time and time() or 0,
            tabs = acctTabs,
            packed = Utils.PackRows(acctRows, Stored.STORED_ITEM_ROW_SPEC),
            layout = acctLayout,
        }
        scanned = true
    end

    return scanned
end

-- Rows aggregate one item across every scanned character, so a single result
-- answers "who is holding this and how many", instead of one row per alt.
function Database:PopulateDynamicBank()
    local db = EasyFind and EasyFind.db
    local store = db and type(db.bankCache) == "table" and db.bankCache
    RemoveEntriesByCategory("Bank")
    RemoveEntriesByCategory("Warband")
    if self.ResetSearchCache then self:ResetSearchCache() end
    if not store or db.bankCacheVer ~= ns.BANK_CACHE_VER then return true end

    local chars = store.chars
    if type(chars) ~= "table" then return true end

    local scope = db.bankScope
    local currentKey = CharKey()
    -- Character banks and the warband bank are separate places, so they are
    -- separate categories and separate quick filters (@bank vs @warband).
    -- An item held in both yields a row for each, which is the honest answer
    -- to "where is this".
    local itemMap, order = {}, {}
    for charKey, record in pairs(chars) do
        if Stored.ScopeAdmits(scope, charKey, currentKey) then
            Stored.AbsorbStoredRows(record, record.name, charKey, itemMap, order)
        end
    end
    for i = 1, #order do
        uiSearchData[#uiSearchData + 1] =
            Stored.EmitStoredRow(order[i], "Bank", Stored.BANK_STORED_KEYWORDS, true)
    end

    -- The warband bank belongs to no single character, so no character scope
    -- excludes it: whoever is logged in can walk to a bank and take from it.
    local acctMap, acctOrder = {}, {}
    Stored.AbsorbStoredRows(store.account, ns.WarbandBankLabel(), nil, acctMap, acctOrder)
    for i = 1, #acctOrder do
        uiSearchData[#uiSearchData + 1] =
            Stored.EmitStoredRow(acctOrder[i], "Warband", WarbandKeywords(), true)
    end
    return true
end

function Database:_ResetDynamicProviderCaches()
    wipe(knownCurrencyIDs)
    wipe(lootEntries)
    wipe(lootItemCache)
    setmetatable(lootItemCache, nil)
    Corpora.lootCorpus = nil
    Corpora.lootItemRi = nil
    Utils.RegisterCorpus("loot", nil)
    wipe(lootSpecsScanned)
    wipe(lootEncounterMTCache)
    wipe(pendingStatEnrichment)
    lootItemCacheHydrated = false
    lootSearchDataHydrated = false
    bossCacheHydrated = false
    statisticCacheHydrated = false
end

function Database:_ResetHeavyProviderCaches()
    wipe(lootEntries)
    wipe(lootItemCache)
    setmetatable(lootItemCache, nil)
    Corpora.lootCorpus = nil
    Corpora.lootItemRi = nil
    Utils.RegisterCorpus("loot", nil)
    wipe(lootSpecsScanned)
    wipe(lootEncounterMTCache)
    wipe(pendingStatEnrichment)
    lootItemCacheHydrated = false
    lootSearchDataHydrated = false
    bossCacheHydrated = false
    statisticCacheHydrated = false
end

-- Aliases the API category names don't carry. Words from the name itself
-- are auto-tokenized; only put acronyms and shortenings here.
local CATEGORY_KEYWORD_OVERLAY = {
    ["rated battlegrounds"]      = {"rbg", "rated bg"},
    ["alterac valley"]           = {"av"},
    ["arathi basin"]             = {"ab"},
    ["eye of the storm"]         = {"eots"},
    ["warsong gulch"]            = {"wsg"},
    ["wintergrasp"]              = {"wg"},
    ["strand of the ancients"]   = {"sota"},
    ["isle of conquest"]         = {"ioc"},
    ["temple of kotmogu"]        = {"tok"},
    ["silvershard mines"]        = {"ssm"},
    ["the burning crusade"]      = {"tbc", "burning crusade"},
    ["wrath of the lich king"]   = {"wotlk", "wrath", "lich king"},
    ["mists of pandaria"]        = {"mop", "pandaria"},
    ["warlords of draenor"]      = {"wod", "draenor"},
    ["battle for azeroth"]       = {"bfa"},
    ["shadowlands"]              = {"sl"},
    ["dragonflight"]             = {"df"},
    ["the war within"]           = {"tww", "war within"},
    ["feats of strength"]        = {"fos"},
    ["player vs. player"]        = {"pvp"},
    ["dungeons & raids"]         = {"dungeons", "raids"},
}

local CATEGORY_FLAG_GUILD = 0x00000001
local RefreshStatisticsCategoryIDs
local IsInStatisticsCategoryTree
local MarkID
local HasID

-- Steps walk the parent rows up to the root, each one a category click.
Corpora.ACH_CATEGORY_MT = Utils.LeanRowMT(
    { category = "Achievement Category", buttonFrame = "AchievementMicroButton" },
    { steps = function(row)
        local chain, node = {}, row
        while node do
            chain[#chain + 1] = node
            node = rawget(node, "parentRow")
        end
        local steps = {
            { buttonFrame = "AchievementMicroButton" },
            { waitForFrame = "AchievementFrame", tabIndex = row.isGuildAchievement and 2 or 1 },
        }
        for i = #chain, 1, -1 do
            node = chain[i]
            steps[#steps + 1] = {
                waitForFrame = "AchievementFrame",
                achievementCategory = rawget(node, "categoryName") or node.name,
                achievementCategoryID = node.achievementCategoryID,
            }
        end
        return steps
    end })

local function buildCategoryEntry(cat, displayName, path, parentRow, isGuild)
    local nameLower = slower(cat.name)
    local kw = { nameLower }
    local words = SearchText.Tokenize(nameLower)
    for i = 1, #words do
        local w = words[i]
        if #w > 2 and w ~= nameLower then kw[#kw + 1] = w end
    end
    local overlay = CATEGORY_KEYWORD_OVERLAY[nameLower]
    if overlay then
        for i = 1, #overlay do kw[#kw + 1] = overlay[i] end
    end
    -- Seven fields listed (an 8-slot table); guild rows add two.
    local row = setmetatable({
        name = displayName,
        nameLower = slower(displayName),
        keywords = kw,
        -- Its keywords are lowercase already: one table for both.
        keywordsLower = kw,
        path = path,
        achievementCategoryID = cat.id,
        parentRow = parentRow,
    }, Corpora.ACH_CATEGORY_MT)
    if isGuild then
        row.isGuildAchievement = true
        row.categoryName = cat.name
    end
    return row
end

-- Title -> source achievement.
--
-- The client exposes no title source API (there is no C_Title), but an
-- achievement that grants a title says so in its reward text. So the mapping
-- is derived, never bundled: build a lookup of every title name, then walk the
-- achievements once and record any whose reward text names one. Titles from
-- quests, PvP ranks, professions and events have no achievement and simply get
-- no source -- a blank is honest, a guess is not.
--
-- Persisted as one packed string keyed by its own version, so it never forces
-- a rebuild of the (much larger) achievement index.
local TITLE_SOURCE_ROW_SPEC = { { "titleID" }, { "achievementID" } }
local titleSourceByID

local function NormalizeTitleText(raw)
    if not raw or raw == "" then return nil end
    local t = raw:gsub("%%s", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if t == "" then return nil end
    return slower(t)
end

local function HydrateTitleSourceCache()
    if titleSourceByID then return true end
    local db = EasyFind and EasyFind.db
    local cache = db and db.titleSourceCache
    if not cache or cache.version ~= ns.TITLE_SOURCE_CACHE_VER or not cache.packed then
        return false
    end
    local rows = Utils.UnpackRows(cache.packed, TITLE_SOURCE_ROW_SPEC)
    titleSourceByID = {}
    for i = 1, #rows do
        local row = rows[i]
        local tid, aid = tonumber(row.titleID), tonumber(row.achievementID)
        if tid and aid then titleSourceByID[tid] = aid end
    end
    return true
end

-- Chunked build. The walk touches every achievement in the game (~5k), so it
-- must never run on a hot path: hovering a title used to trigger it inline,
-- and because a failed build left the table nil it re-ran on EVERY hover.
-- Now it runs at most once per session, a slice per frame, and records that it
-- ran even when it finds nothing.
-- Module-level, NOT a closure per achievement: the walk visits ~6k
-- achievements, and building a closure for each was pure garbage.
local function Claim(found, rows, titleID, achID)
    if titleID and not found[titleID] then
        found[titleID] = achID
        rows[#rows + 1] = { titleID = titleID, achievementID = achID }
    end
end

-- Match an achievement's reward text against the title lookup and record any
-- titles it grants. Reward text reads "Title: Arena Master", not the bare
-- name, and the label is localized, so whatever precedes the first colon is
-- stripped rather than hardcoding an English prefix.
local function MatchRewardTitles(byName, found, rows, achID, rewardText)
    if not achID then return end
    local key = NormalizeTitleText(rewardText)
    if not key then return end
    if byName[key] then
        Claim(found, rows, byName[key], achID)
        return
    end
    local afterLabel = key:match("^[^:]*:%s*(.+)$")
    if not afterLabel then return end
    if byName[afterLabel] then
        Claim(found, rows, byName[afterLabel], achID)
        return
    end
    -- Two shapes a single compare cannot see, both observed in live data: one
    -- achievement granting two titles ("Titles: Starcaller and The Astral
    -- Walker") and gendered variants ("Title: The Crazy Cat Lady/Man"). Each
    -- part is matched EXACTLY. Substring matching was measured and is
    -- unusable -- it bound the PvP rank "Knight" to "Knight of Feathersworth"
    -- and "Warlord" to "Lumberjack Warlord"; a wrong link is worse than none.
    -- The length floor drops fragments like the "Man" half of "Lady/Man".
    for segment in (afterLabel .. " and "):gmatch("(.-) and ") do
        for part in segment:gmatch("[^/]+") do
            part = part:gsub("^%s+", ""):gsub("%s+$", "")
            if #part >= 4 then Claim(found, rows, byName[part], achID) end
        end
    end
end

local titleSourceBuilding, titleSourceAttempted = false, false
-- Budget the walk by TIME, not by a count of achievements. A count assumes
-- every call costs the same; it does not, and once the predecessor chain was
-- added one "slice" could balloon by 12x and rip frames. A millisecond budget
-- cannot, whatever the API does.
local TITLE_SOURCE_MS_PER_SLICE = 1.5
local TITLE_SOURCE_START_DELAY = 3

local function StartTitleSourceBuild()
    if titleSourceBuilding or titleSourceAttempted then return end
    if not (GetNumTitles and GetTitleName and GetCategoryList
            and GetCategoryNumAchievements and GetAchievementInfo) then
        titleSourceAttempted = true
        return
    end

    -- Title name -> titleID, so each achievement costs one hash lookup rather
    -- than a scan over every title.
    local byName, anyTitle = {}, false
    local totalTitles = GetNumTitles() or 0
    for titleID = 1, totalTitles do
        local key = NormalizeTitleText(GetTitleName(titleID))
        if key then byName[key] = titleID; anyTitle = true end
    end
    local categories = anyTitle and GetCategoryList() or nil
    if not categories then
        titleSourceAttempted = true
        return
    end

    titleSourceBuilding = true
    local found, rows, ci = {}, {}, 1

    local function finish()
        titleSourceBuilding = false
        titleSourceAttempted = true
        titleSourceByID = found
        local db = EasyFind and EasyFind.db
        if db and #rows > 0 then
            db.titleSourceCache = {
                version = ns.TITLE_SOURCE_CACHE_VER,
                packed = Utils.PackRows(rows, TITLE_SOURCE_ROW_SPEC),
            }
        end
        -- Unearned titles are filtered BY this map, so the list built before
        -- it landed is wrong (empty on a cold cache). Rebuild it now that the
        -- sources are known.
        if db and db.titleFilterMode and db.titleFilterMode ~= "earned" then
            Database:RefreshDynamicCategory("titles")
        end
    end

    -- Position is carried across categories, so a large one is split over
    -- several frames rather than landing whole in one.
    local ai = 1
    -- Series share predecessors, so without this the same chain is re-walked
    -- from every tier that references it.
    local seenPrev = {}
    local function slice()
        local sliceStart = debugprofilestop()
        while ci <= #categories do
            local catID = categories[ci]
            -- includeAll: without it the count omits achievements (the other
            -- two walks in this file already compensate for exactly this), and
            -- the title-granting ones sit in categories that hide them.
            local total = GetCategoryNumAchievements(catID, true) or 0
            while ai <= total do
                -- The category form returns the SAME tuple as the id form, so
                -- reward text comes from this one call; looking the id up a
                -- second time doubled the cost for nothing.
                local achID, _, _, _, _, _, _, _, _, _, rewardText =
                    GetAchievementInfo(catID, ai)
                MatchRewardTitles(byName, found, rows, achID, rewardText)
                -- A series only shows its CURRENT tier in the category list,
                -- so an earlier tier that granted the title is never
                -- enumerated -- clearing Heroic Lich King hides the normal
                -- kill that awarded "the Kingslayer". Walk back through the
                -- chain and read each predecessor's own reward text, which is
                -- authoritative for that achievement. Bounded, and still exact
                -- matching, so it can only add correct links.
                local prev, guard = achID, 0
                while prev and guard < 12 do
                    guard = guard + 1
                    prev = GetPreviousAchievement and GetPreviousAchievement(prev)
                    if prev and not seenPrev[prev] then
                        seenPrev[prev] = true
                        MatchRewardTitles(byName, found, rows, prev,
                            select(11, GetAchievementInfo(prev)))
                    elseif prev then
                        break  -- chain already walked from another tier
                    end
                end
                ai = ai + 1
                if debugprofilestop() - sliceStart >= TITLE_SOURCE_MS_PER_SLICE then
                    if ai > total then ci = ci + 1; ai = 1 end
                    Utils.SafeAfter(0, slice)
                    return
                end
            end
            if ai > total then
                ci = ci + 1
                ai = 1
            end
        end
        if ci > #categories then
            finish()
        else
            Utils.SafeAfter(0, slice)
        end
    end

    -- The FIRST slice waits: the map is warmed from PopulateDynamicTitles,
    -- which is an eager provider, so starting immediately put a ~6k-achievement
    -- walk in the middle of login while everything else was still initialising.
    -- Nothing needs the map until a title is hovered or clicked.
    Utils.SafeAfter(TITLE_SOURCE_START_DELAY, slice)
end

-- Pure read: never builds. Kicks off the one-time background build if the
-- mapping is not loaded yet, and returns nil until it lands.
function Database:GetTitleSourceAchievement(titleID)
    if not titleID then return nil end
    if not titleSourceByID then
        if not HydrateTitleSourceCache() then
            StartTitleSourceBuild()
            return nil
        end
    end
    return titleSourceByID[titleID]
end

-- Called when titles populate with unearned rows shown, so the mapping is
-- ready before the user hovers one.
function Database:EnsureTitleSourceCache()
    if titleSourceByID then return end
    if not HydrateTitleSourceCache() then StartTitleSourceBuild() end
end

function Database:PopulateDynamicAchievements()
    if not GetCategoryList or not GetCategoryInfo then return false end
    -- Midnight's GetCategoryList can include statistic tracker IDs. Filter
    -- them out here; the async Statistics pass refreshes us later with the
    -- full row-ID set as a backup.

    RemoveEntriesByCategory("Achievement Category")

    local categories = GetCategoryList()
    if not categories then return false end

    local statsCatSet = RefreshStatisticsCategoryIDs()

    local catMap = {}
    for i = 1, #categories do
        Utils.SliceCheckpoint()
        local catID = categories[i]
        if not HasID(statsCatSet, catID) and not HasID(Database.statisticIDs, catID) then
            local name, parentID, flags = GetCategoryInfo(catID)
            if name and name ~= ""
               and not IsInStatisticsCategoryTree(catID, parentID)
               and not Database:IsStatisticAchievement(catID) then
                catMap[catID] = {
                    id = catID, name = name, parentID = parentID,
                    isGuild = band(flags or 0, CATEGORY_FLAG_GUILD) == 1,
                    children = {},
                }
            end
        end
    end

    local roots = {}
    for _, cat in pairs(catMap) do
        Utils.SliceCheckpoint()
        local parent = cat.parentID and cat.parentID ~= -1 and catMap[cat.parentID]
        if parent then
            parent.children[#parent.children + 1] = cat
        else
            roots[#roots + 1] = cat
        end
    end

    -- path: the parent's path plus the parent, one table for all its children.
    local function emit(cat, path, parentRow, isGuildBranch)
        local prefix = isGuildBranch and "Guild: " or ""
        local row = buildCategoryEntry(cat, prefix .. cat.name, path, parentRow, isGuildBranch)
        uiSearchData[#uiSearchData + 1] = row

        if #cat.children > 0 then
            local childPath = {}
            for i = 1, #path do childPath[i] = path[i] end
            childPath[#childPath + 1] = cat.name
            for i = 1, #cat.children do emit(cat.children[i], childPath, row, isGuildBranch) end
        end
    end

    local personalRoot = { _G["ACHIEVEMENTS"] or "Achievements", L["UITREE_PERSONAL_ACHIEVEMENTS"] }
    local guildRoot = { _G["ACHIEVEMENTS"] or "Achievements", _G["GUILD_ACHIEVEMENTS_TITLE"] or "Guild Achievements" }
    for i = 1, #roots do
        local root = roots[i]
        emit(root, root.isGuild and guildRoot or personalRoot, nil, root.isGuild)
    end
    return true
end

-- statisticIDs: achievement IDs that are statistic trackers. Populated by
-- PopulateDynamicStatistics so consumers that enumerate achievements via
-- Blizzard APIs can filter trackers out (they show under Statistics, not as
-- duplicate Achievement rows).
Database.statisticIDs = Database.statisticIDs or {}
Database.statisticsCategoryIDs = Database.statisticsCategoryIDs or {}
Database.statisticsCategoryChildIDs = Database.statisticsCategoryChildIDs or {}
Database.statisticsComplete = Database.statisticsComplete or false
Database.statisticsVersion = Database.statisticsVersion or 0

MarkID = function(set, id)
    if id == nil then return end
    set[id] = true
    local numericID = tonumber(id)
    if numericID then set[numericID] = true end
end

HasID = function(set, id)
    if id == nil then return false end
    if set[id] == true then return true end
    local numericID = tonumber(id)
    return numericID and set[numericID] == true or false
end

RefreshStatisticsCategoryIDs = function(statCats)
    wipe(Database.statisticsCategoryIDs)
    wipe(Database.statisticsCategoryChildIDs)
    if not statCats and GetStatisticsCategoryList then
        statCats = GetStatisticsCategoryList()
    end
    if statCats then
        for i = 1, #statCats do
            MarkID(Database.statisticsCategoryIDs, statCats[i])
        end
    end
    return Database.statisticsCategoryIDs
end

IsInStatisticsCategoryTree = function(categoryID, parentID)
    if not categoryID then return false end
    local statCats = Database.statisticsCategoryIDs
    if HasID(statCats, categoryID) then return true end
    if HasID(statCats, parentID) then return true end

    local cached = Database.statisticsCategoryChildIDs[categoryID]
    if cached ~= nil then return cached end

    local current = parentID
    local seen
    while current and current ~= -1 do
        if HasID(statCats, current) then
            Database.statisticsCategoryChildIDs[categoryID] = true
            return true
        end
        if not GetCategoryInfo then break end
        seen = seen or {}
        if seen[current] then break end
        seen[current] = true
        local _, nextParentID = GetCategoryInfo(current)
        current = nextParentID
    end

    Database.statisticsCategoryChildIDs[categoryID] = false
    return false
end

function Database:IsStatisticAchievement(achievementID)
    if not achievementID then return false end
    if HasID(Database.statisticIDs, achievementID) then return true end
    if not GetCategoryInfo then return false end
    if not next(Database.statisticsCategoryIDs) then RefreshStatisticsCategoryIDs() end
    local getAchievementCategory = _G["GetAchievementCategory"]
    if getAchievementCategory then
        local categoryID = getAchievementCategory(achievementID)
        if IsInStatisticsCategoryTree(categoryID, nil) then return true end
        local categoryParentID
        if categoryID then
            local _
            _, categoryParentID = GetCategoryInfo(categoryID)
        end
        if IsInStatisticsCategoryTree(categoryID, categoryParentID) then return true end
    end
    local _, parentID = GetCategoryInfo(achievementID)
    return IsInStatisticsCategoryTree(achievementID, parentID)
end

-- Bumping during a scan causes the in-flight time-sliced loop to bail.
local statsScanGeneration = 0
local STAT_KEYWORDS_EMPTY = {}
local STAT_CHAIN_EMPTY = {}
local STAT_DEFAULT_PATH = { _G["ACHIEVEMENTS"] or "Achievements", _G["STATISTICS"] or "Statistics" }
local statisticMTCache = {}

local function CopyStatisticChain(src)
    local out = {}
    if type(src) ~= "table" then return out end
    for i = 1, #src do
        local cat = src[i]
        if type(cat) == "table" then
            out[i] = { id = cat.id, name = cat.name }
        end
    end
    return out
end

local function StatisticChainKey(chain)
    local key = ""
    if type(chain) ~= "table" then return key end
    for i = 1, #chain do
        local cat = chain[i]
        key = key .. "\30" .. tostring(cat and cat.id or "") .. "\31" .. tostring(cat and cat.name or "")
    end
    return key
end

-- ONE builder for a statistic's guide steps, shared by the live-scan
-- metatables and the persisted-cache corpus so the two paths cannot drift.
function Corpora.BuildStatisticSteps(categoryChain, statisticID, statisticName)
    local steps = {
        { buttonFrame = "AchievementMicroButton" },
        { waitForFrame = "AchievementFrame", tabIndex = 3 },
    }
    for i = 1, #categoryChain do
        local cat = categoryChain[i]
        steps[#steps + 1] = {
            waitForFrame = "AchievementFrame",
            statisticsCategory = cat.name,
            statisticsCategoryID = cat.id,
        }
    end
    steps[#steps + 1] = {
        waitForFrame = "AchievementFrame",
        statisticID = statisticID,
        statisticName = statisticName,
    }
    return steps
end

local function GetStatisticMT(path, categoryChain)
    local key = StatisticChainKey(categoryChain)
    local cached = statisticMTCache[key]
    if cached then return cached end

    local proto = {
        category      = "Statistic",
        buttonFrame   = "AchievementMicroButton",
        keywords      = STAT_KEYWORDS_EMPTY,
        keywordsLower = STAT_KEYWORDS_EMPTY,
        path          = path,
    }
    local mt = {
        __index = function(t, k)
            if k == "steps" then
                local steps = Corpora.BuildStatisticSteps(categoryChain, t.statisticID, t.name)
                rawset(t, "steps", steps)
                return steps
            end
            return proto[k]
        end,
        __index_proto = proto,
    }
    statisticMTCache[key] = mt
    return mt
end

-- path and categoryChain are read only to resolve the shared MT (which already
-- caches them per chain), so callers pass their category's single table rather
-- than a per-row copy, and the entry stores neither.
local function BuildStatisticEntry(name, id, path, categoryChain)
    return setmetatable({
        name = name,
        nameLower = slower(name),
        statisticID = id,
    }, GetStatisticMT(path or STAT_DEFAULT_PATH, categoryChain or STAT_CHAIN_EMPTY))
end

-- Every statistic in a category shares one path and one categoryChain, so the
-- cache stores each exactly once and rows reference it by index. Storing them
-- per row cost ~1 KB per statistic (a path array, a chain array, and a table
-- per category in the chain) for data that is identical across the category.
local function NewStatisticCache()
    return { rows = {}, chains = {}, byChain = {} }
end

local function AddStatisticCacheRow(cache, id, name, path, categoryChain)
    if not cache then return end
    local chainIndex = cache.byChain[categoryChain]
    if not chainIndex then
        cache.chains[#cache.chains + 1] = {
            path = CopyArray(path),
            chain = CopyStatisticChain(categoryChain),
        }
        chainIndex = #cache.chains
        cache.byChain[categoryChain] = chainIndex
    end
    cache.rows[#cache.rows + 1] = { id = id, name = name, chain = chainIndex }
end

-- Rows pack; the ~30 shared chain definitions stay as tables (they carry the
-- path/chain arrays every row in a category points at).
local STAT_ROW_SPEC = { { "id" }, { "name" }, { "chain" } }

local function PersistStatisticsCache(cache, categories)
    local db = EasyFind and EasyFind.db
    if not db or not cache then return end
    db.statisticCache = {
        version = ns.STATISTIC_CACHE_VER,
        categoryIDs = CopyArray(categories),
        chains = cache.chains,
        packed = Utils.PackRows(cache.rows, STAT_ROW_SPEC),
    }
    db.statisticCacheVer = ns.STATISTIC_CACHE_VER
end

-- Chains table of the active statistics corpus; the computed fields below
-- resolve a stub's chain index through it on demand.

Corpora.STAT_CORPUS_PROTO = {
    category      = "Statistic",
    buttonFrame   = "AchievementMicroButton",
    keywords      = STAT_KEYWORDS_EMPTY,
    keywordsLower = STAT_KEYWORDS_EMPTY,
}

Corpora.STAT_COMPUTED = {
    statisticID = function(stub) return stub.id end,
    path = function(stub)
        local def = Corpora.statChainsRef and Corpora.statChainsRef[stub.chain]
        return def and def.path or STAT_DEFAULT_PATH
    end,
    steps = function(stub)
        local def = Corpora.statChainsRef and Corpora.statChainsRef[stub.chain]
        return Corpora.BuildStatisticSteps(def and def.chain or STAT_CHAIN_EMPTY,
            stub.statisticID, stub.name)
    end,
}

local function HydratePersistedStatisticsCache()
    if statisticCacheHydrated then return false end
    statisticCacheHydrated = true

    local db = EasyFind and EasyFind.db
    local saved = db and db.statisticCache
    if type(saved) ~= "table" or db.statisticCacheVer ~= ns.STATISTIC_CACHE_VER then
        return false
    end
    local chains = saved.chains
    if type(saved.packed) ~= "string" or saved.packed == "" then return false end
    if type(chains) ~= "table" or #chains == 0 then return false end

    -- The blob stays the store: stubs hydrate on demand, chain-dependent
    -- path/steps resolve through the computed fields.
    local corpus = Utils.NewPackedCorpus(saved.packed, STAT_ROW_SPEC, Corpora.STAT_CORPUS_PROTO,
        { computed = Corpora.STAT_COMPUTED, sliced = true })
    if corpus.count == 0 then return false end
    Utils.RegisterCorpus("statistics", corpus)
    Corpora.statChainsRef = chains

    RemoveEntriesByCategory("Statistic")
    wipe(Database.statisticIDs)
    Database.statisticsComplete = true
    RefreshStatisticsCategoryIDs(saved.categoryIDs)

    local inserted = 0
    corpus:EachRow(function(ri, row)
        if row.id and row.name and row.name ~= "" and chains[row.chain] then
            uiSearchData[#uiSearchData + 1] = corpus:StubAt(ri)
            MarkID(Database.statisticIDs, row.id)
            inserted = inserted + 1
        end
    end, nil, true)
    if inserted == 0 then return false end

    Database.statisticsVersion = Database.statisticsVersion + 1
    if Database.ResetSearchCache then Database:ResetSearchCache() end
    return true
end

function Database:HydrateCachedStatistics()
    local changed = HydratePersistedStatisticsCache()
    if changed and self.MarkDynamicProviderLoaded then
        self:MarkDynamicProviderLoaded("statistics")
    end
    return changed
end

function Database:PopulateDynamicStatisticsAsync(done)
    if not GetStatisticsCategoryList or not GetCategoryInfo
       or not Utils.SafeAfter then
        local ok = self:PopulateDynamicStatistics()
        done(ok)
        return
    end
    if HydratePersistedStatisticsCache() then
        done(true)
        return
    end

    RemoveEntriesByCategory("Statistic")
    wipe(Database.statisticIDs)
    Database.statisticsComplete = false
    statsScanGeneration = statsScanGeneration + 1
    local myGen = statsScanGeneration

    local categories = GetStatisticsCategoryList()
    if not categories then done(false); return end
    RefreshStatisticsCategoryIDs(categories)

    local catMap = {}
    for i = 1, #categories do
        local catID = categories[i]
        local name, parentID = GetCategoryInfo(catID)
        if name and name ~= "" then
            catMap[catID] = { id = catID, name = name, parentID = parentID, children = {} }
        end
    end

    local roots = {}
    for _, cat in pairs(catMap) do
        local parent = cat.parentID and cat.parentID ~= -1 and catMap[cat.parentID]
        if parent then
            parent.children[#parent.children + 1] = cat
        else
            roots[#roots + 1] = cat
        end
    end

    local queue = {}

    local function enqueueCategory(cat, parentChain)
        local path = { _G["ACHIEVEMENTS"] or "Achievements", _G["STATISTICS"] or "Statistics" }
        local categoryChain = {}
        for i = 1, #parentChain do
            local parent = parentChain[i]
            categoryChain[#categoryChain + 1] = { id = parent.id, name = parent.name }
            path[#path + 1] = parent.name
        end
        categoryChain[#categoryChain + 1] = { id = cat.id, name = cat.name }
        path[#path + 1] = cat.name

        if GetCategoryNumAchievements then
            local total = GetCategoryNumAchievements(cat.id) or 0
            if total == 0 and #cat.children == 0 then
                total = GetCategoryNumAchievements(cat.id, true) or 0
            end
            for i = 1, total do
                queue[#queue + 1] = {
                    catID = cat.id, rowIndex = i,
                    path = path,
                    categoryChain = categoryChain,
                }
            end
        end

        if #cat.children > 0 then
            local nextChain = {}
            for i = 1, #parentChain do nextChain[i] = parentChain[i] end
            nextChain[#nextChain + 1] = cat
            for i = 1, #cat.children do enqueueCategory(cat.children[i], nextChain) end
        end
    end
    for i = 1, #roots do enqueueCategory(roots[i], {}) end

    -- Keywords skipped; the unique stat name is enough for the scorer.
    local seenStatisticIDs = {}
    local cache = NewStatisticCache()
    local function processRow(item)
        if not GetAchievementInfo then return end
        local id, title = GetAchievementInfo(item.catID, item.rowIndex)
        if not (id and title and title ~= "") then return end
        if HasID(seenStatisticIDs, id) then
            MarkID(Database.statisticIDs, id)
            return
        end
        MarkID(seenStatisticIDs, id)
        MarkID(Database.statisticIDs, id)
        local entry = BuildStatisticEntry(title, id, item.path, item.categoryChain)
        uiSearchData[#uiSearchData + 1] = entry
        AddStatisticCacheRow(cache, id, title, item.path, item.categoryChain)
        return true
    end

    -- Wider budget for the post-login scan: 2ms left stats unsearchable for seconds.
    local BUDGET_MS = 6
    local cursor = 1
    local emittedSinceRefresh = 0
    local function step()
        if myGen ~= statsScanGeneration then
            done(false, "cancelled")
            return
        end
        local startMs = debugprofilestop and debugprofilestop() or 0
        while cursor <= #queue do
            if processRow(queue[cursor]) then
                emittedSinceRefresh = emittedSinceRefresh + 1
            end
            cursor = cursor + 1
            if debugprofilestop and (debugprofilestop() - startMs) > BUDGET_MS then
                if emittedSinceRefresh > 0 and Database.SchedulePartialSearchRefresh then
                    emittedSinceRefresh = 0
                    Database:SchedulePartialSearchRefresh(150)
                end
                Utils.SafeAfter(0, step)
                return
            end
        end
        -- Refresh achievements so the full stat row-ID set is available
        -- as a backup to the live category-tree filter.
        Database.statisticsComplete = true
        Database.statisticsVersion = Database.statisticsVersion + 1
        PersistStatisticsCache(cache, categories)
        if Database.RefreshDynamicCategory then
            Database:RefreshDynamicCategory("achievements")
        end
        done(true)
    end
    step()
end

function Database:PopulateDynamicStatistics()
    if not GetStatisticsCategoryList or not GetCategoryInfo then return false end
    if HydratePersistedStatisticsCache() then return true end

    RemoveEntriesByCategory("Statistic")
    wipe(Database.statisticIDs)
    Database.statisticsComplete = false
    statsScanGeneration = statsScanGeneration + 1

    local categories = GetStatisticsCategoryList()
    if not categories then return false end
    RefreshStatisticsCategoryIDs(categories)

    local catMap = {}
    for i = 1, #categories do
        local catID = categories[i]
        local name, parentID = GetCategoryInfo(catID)
        if name and name ~= "" then
            catMap[catID] = {
                id = catID, name = name, parentID = parentID, children = {},
            }
        end
    end

    local roots = {}
    for _, cat in pairs(catMap) do
        local parent = cat.parentID and cat.parentID ~= -1 and catMap[cat.parentID]
        if parent then
            parent.children[#parent.children + 1] = cat
        else
            roots[#roots + 1] = cat
        end
    end

    -- Sync fallback path when timers are unavailable.
    local seenStatisticIDs = {}
    local cache = NewStatisticCache()
    local function emit(cat, parentChain)
        local pathBase = { _G["ACHIEVEMENTS"] or "Achievements", _G["STATISTICS"] or "Statistics" }
        local categoryChain = {}
        for i = 1, #parentChain do
            local parent = parentChain[i]
            local pn = parent.name
            categoryChain[#categoryChain + 1] = { id = parent.id, name = pn }
            pathBase[#pathBase + 1] = pn
        end
        categoryChain[#categoryChain + 1] = { id = cat.id, name = cat.name }
        pathBase[#pathBase + 1] = cat.name

        if GetCategoryNumAchievements and GetAchievementInfo then
            local total = GetCategoryNumAchievements(cat.id)
            if (total or 0) == 0 and #cat.children == 0 then
                total = GetCategoryNumAchievements(cat.id, true)
            end
            for i = 1, (total or 0) do
                local id, title = GetAchievementInfo(cat.id, i)
                if id and title and title ~= "" then
                    if HasID(seenStatisticIDs, id) then
                        MarkID(Database.statisticIDs, id)
                    else
                        MarkID(seenStatisticIDs, id)
                        MarkID(Database.statisticIDs, id)
                        local entry = BuildStatisticEntry(title, id, pathBase, categoryChain)
                        uiSearchData[#uiSearchData + 1] = entry
                        AddStatisticCacheRow(cache, id, title, pathBase, categoryChain)
                    end
                end
            end
        end

        if #cat.children > 0 then
            local nextChain = {}
            for i = 1, #parentChain do nextChain[i] = parentChain[i] end
            nextChain[#nextChain + 1] = cat
            for i = 1, #cat.children do emit(cat.children[i], nextChain) end
        end
    end

    for i = 1, #roots do emit(roots[i], {}) end
    Database.statisticsComplete = true
    Database.statisticsVersion = Database.statisticsVersion + 1
    PersistStatisticsCache(cache, categories)
    return true
end

-- Children inherit buttonFrame/category and accumulate path + steps.
-- The five shared fields (category, buttonFrame, path, steps, keywords)
-- live on a per-(category, buttonFrame, path, steps, keywords) proto MT
-- so each entry only stores its unique fields (name + optional icon/etc).
-- Most siblings collapse to the same MT, dropping hash slots from 6-7
-- to 1-2 per entry. With Lua's power-of-2 hash sizing that's cap=8 to
-- cap=2 (~192 bytes per entry × ~500 static entries).
local flattenMTCache = {}
local function GetFlattenMT(category, buttonFrame, path, steps, keywords)
    local key = (category or "") .. "\31"
             .. (buttonFrame or "") .. "\31"
             .. tostring(path) .. "\31"
             .. tostring(steps) .. "\31"
             .. tostring(keywords)
    local cached = flattenMTCache[key]
    if cached then return cached end
    local proto = {
        category    = category,
        buttonFrame = buttonFrame,
        path        = path,
        steps       = steps,
        keywords    = keywords,
    }
    local mt = { __index = proto }
    flattenMTCache[key] = mt
    return mt
end

function Database:FlattenTree(tree, parentPath, parentSteps, parentButtonFrame, parentCategory, parentIsPvP, parentIsPvE)
    parentPath = parentPath or {}
    parentSteps = parentSteps or {}

    for _, node in ipairs(tree) do
        local myButtonFrame = node.buttonFrame or parentButtonFrame
        local myCategory = node.category or parentCategory
        -- isPvP/isPvE propagate from any ancestor node that set the flag.
        -- Defining the flag at the tree level avoids the previous post-
        -- flatten loop that string-matched path elements ("Group Finder",
        -- "Dungeons & Raids", "Player vs. Player") and broke on non-
        -- English clients.
        local myIsPvP = node.isPvP or parentIsPvP or nil
        local myIsPvE = node.isPvE or parentIsPvE or nil

        -- Reuse parent array when node adds nothing.
        local mySteps
        if node.steps then
            mySteps = {}
            for _, s in ipairs(parentSteps) do mySteps[#mySteps + 1] = s end
            for _, s in ipairs(node.steps) do mySteps[#mySteps + 1] = s end
        else
            mySteps = parentSteps
        end

        local myKeywords = node.keywords or EMPTY_KEYWORDS
        local mt = GetFlattenMT(myCategory, myButtonFrame, parentPath, mySteps, myKeywords)
        local entry = setmetatable({ name = node.name }, mt)
        if node.icon then entry.icon = node.icon end
        -- Copied explicitly like every other per-node field: a node's own
        -- artwork is not inherited through the metatable, so anything missing
        -- from this list is silently dropped and the row renders a question
        -- mark instead (which is what happened to the Bags node's atlas).
        if node.iconAtlas then entry.iconAtlas = node.iconAtlas end
        if node.available then entry.available = node.available end
        if node.caps then entry.caps = node.caps end
        if node.canQueue then entry.canQueue = true end
        if node.slashCommand then entry.slashCommand = node.slashCommand end
        if myIsPvP then entry.isPvP = true end
        if myIsPvE then entry.isPvE = true end

        uiSearchData[#uiSearchData + 1] = entry

        if node.children then
            local childPath = {}
            for i = 1, #parentPath do childPath[i] = parentPath[i] end
            childPath[#childPath + 1] = node.name
            self:FlattenTree(node.children, childPath, mySteps, myButtonFrame, myCategory, myIsPvP, myIsPvE)
        end
    end
end

local GROUP_FINDER_SUBCATEGORY_ICONS = {
    dungeonFinder = { icon = 133076, frame = "GroupFinderFrameGroupButton1" },
    raidFinder = { icon = 341547, frame = "GroupFinderFrameGroupButton2" },
    premadeGroups = { icon = 464820, frame = "GroupFinderFrameGroupButton3" },
    pvpQuickMatch = { icon = 236396, frame = "PVPQueueFrame.CategoryButton1" },
    pvpRated = { icon = 236368, frame = "PVPQueueFrame.CategoryButton2" },
    pvpPremade = { icon = 464820, frame = "PVPQueueFrame.CategoryButton3" },
    pvpTraining = { icon = 236179, frame = "PVPQueueFrame.CategoryButton4" },
}

-- Under retail's button or MoP Classic's.
local function EntryIsUnderGroupFinder(item)
    local bf = item and item.buttonFrame
    if bf == "LFDMicroButton" or bf == "LFGMicroButton" then return true end
    local steps = item and item.steps
    if not steps then return false end
    for i = 1, #steps do
        bf = steps[i] and steps[i].buttonFrame
        if bf == "LFDMicroButton" or bf == "LFGMicroButton" then return true end
    end
    return false
end

local function GetGroupFinderSubcategoryIcon(item)
    local steps = item and item.steps
    if not steps then return nil end
    for i = 1, #steps do
        local step = steps[i]
        if step then
            if step.pvpSideTabIndex == 1 then return GROUP_FINDER_SUBCATEGORY_ICONS.pvpQuickMatch end
            if step.pvpSideTabIndex == 2 then return GROUP_FINDER_SUBCATEGORY_ICONS.pvpRated end
            if step.pvpSideTabIndex == 3 then return GROUP_FINDER_SUBCATEGORY_ICONS.pvpPremade end
            if step.pvpSideTabIndex == 4 then return GROUP_FINDER_SUBCATEGORY_ICONS.pvpTraining end
            if step.sideTabIndex == 1 then return GROUP_FINDER_SUBCATEGORY_ICONS.dungeonFinder end
            if step.sideTabIndex == 2 then return GROUP_FINDER_SUBCATEGORY_ICONS.raidFinder end
            if step.sideTabIndex == 3 then return GROUP_FINDER_SUBCATEGORY_ICONS.premadeGroups end
        end
    end
    return nil
end

local function ApplyGroupFinderSubcategoryIcon(item)
    if item.specificIcon or item.specificIconFrame or not EntryIsUnderGroupFinder(item) then return end
    local iconDef = GetGroupFinderSubcategoryIcon(item)
    if iconDef then
        item.specificIcon = iconDef.icon
        item.specificIconFrame = iconDef.frame
    end
end

function Database:BuildUIDatabase()
    -- Each node: { name, keywords, [category], [buttonFrame], [steps], [children] }
    -- category and buttonFrame inherit from parent; steps prepends parent steps;
    -- path is auto-built from ancestor names.
    local uiTree = {

        {
            name = _G["CHARACTER_BUTTON"] or "Character Info",
            keywords = {"character", "char", "attributes"},
            category = "Menu Bar",
            buttonFrame = "CharacterMicroButton",
            steps = {{ buttonFrame = "CharacterMicroButton" }},
            children = {
                {
                    name = _G["PAPERDOLL_SIDEBAR_STATS"] or "Character Stats",
                    keywords = {"character stats", "character sheet", "paperdoll", "equipment", "gear stats", "item level"},
                    category = "Character Info",
                    steps = {
                        { waitForFrame = "CharacterFrame", tabIndex = 1 },
                        { waitForFrame = "CharacterFrame", sidebarButtonFrame = "CharacterFrameTab1", sidebarIndex = 1 },
                    },
                },
                {
                    name = _G["PAPERDOLL_SIDEBAR_TITLES"] or "Titles",
                    keywords = {"titles", "title", "name title"},
                    category = "Character Info",
                    steps = {
                        { waitForFrame = "CharacterFrame", tabIndex = 1 },
                        { waitForFrame = "CharacterFrame", sidebarButtonFrame = "CharacterFrameTab1", sidebarIndex = 2 },
                    },
                },
                {
                    name = _G["EQUIPMENT_MANAGER"] or "Equipment Manager",
                    keywords = {"equipment manager", "gear sets", "equipment sets", "outfitter", "save gear", "load gear", "gear manager"},
                    category = "Character Info",
                    steps = {
                        { waitForFrame = "CharacterFrame", tabIndex = 1 },
                        { waitForFrame = "CharacterFrame", sidebarButtonFrame = "CharacterFrameTab1", sidebarIndex = 3 },
                    },
                },
                {
                    name = _G["REPUTATION"] or "Reputation",
                    keywords = {"reputation", "rep", "faction", "factions", "standing", "renown"},
                    category = "Character Info",
                    steps = {
                        { waitForFrame = "CharacterFrame", tabIndex = 2 },
                    },
                },
                {
                    name = _G["CURRENCY"] or "Currency",
                    keywords = {"currency", "currencies", "tokens", "money"},
                    category = "Character Info",
                    steps = {
                        { waitForFrame = "CharacterFrame", tabIndex = 3 },
                    },
                },
                -- Tabs only some clients draw (WoW Forever): each names the
                -- frame it opens and hides where that tab does not exist.
                {
                    name = _G["SKILLS"] or "Skills",
                    keywords = {"skills", "weapon skills", "armor proficiencies", "languages", "defense", "skill"},
                    category = "Character Info",
                    steps = {
                        { waitForFrame = "CharacterFrame", tabFrame = "SkillsFrame" },
                    },
                },
                {
                    name = _G["PET"] or "Pet",
                    keywords = {"pet", "pet tab", "pet stats", "pet happiness", "pet training"},
                    category = "Character Info",
                    -- Hunters and warlocks with a pet out.
                    available = function() local hasPet = _G["HasPetUI"]; return hasPet and hasPet() or false end,
                    steps = {
                        { waitForFrame = "CharacterFrame", tabFrame = "PetPaperDollFrame" },
                    },
                },
                {
                    name = ns.Caps.era and _G["HONOR"] or _G["PVP"] or "PvP",
                    keywords = {"pvp", "honor", "rank", "player vs player", "battlegrounds"},
                    category = "Character Info",
                    steps = {
                        { waitForFrame = "CharacterFrame", tabFrame = "PVPRankFrame" },
                    },
                },
                {
                    name = _G["STATISTICS"] or "Statistics",
                    keywords = {"statistics", "stats", "records", "kills", "deaths"},
                    category = "Character Info",
                    steps = {
                        { waitForFrame = "CharacterFrame", tabFrame = "StatisticsFrame" },
                    },
                },
            },
        },

        {
            name = _G["TRADE_SKILLS"] or _G["PROFESSIONS_BUTTON"] or "Professions",
            keywords = {"professions", "profession", "crafting", "trade skills", "skills"},
            category = "Menu Bar",
            buttonFrame = "ProfessionMicroButton",
            steps = {{ buttonFrame = "ProfessionMicroButton" }},
        },

        -- The classic clients' own windows, each on its own button (the
        -- 12.x clients keep hidden copies of those buttons: classic only).
        {
            name = _G["SPELLBOOK"] or "Spellbook",
            keywords = {"spellbook", "spell book", "spells", "abilities"},
            category = "Menu Bar",
            caps = "classic",
            buttonFrame = "SpellbookMicroButton",
            steps = {{ buttonFrame = "SpellbookMicroButton" }},
        },

        {
            name = _G["TALENTS"] or "Talents",
            keywords = {"talents", "talent", "talent tree", "talent points"},
            category = "Menu Bar",
            caps = "classic",
            buttonFrame = "TalentMicroButton",
            steps = {{ buttonFrame = "TalentMicroButton" }},
            -- MoP Classic's window has tabs of its own; Era's and
            -- Anniversary's trees come from the talents themselves.
            children = {
                { name = _G["SPECIALIZATION"] or "Specialization", keywords = {"specialization", "spec", "change spec"}, category = "Talents", caps = "mists", steps = {{ waitForFrame = "PlayerTalentFrame", tabIndex = 1 }} },
                { name = _G["TALENTS"] or "Talents", keywords = {"talents", "talent tiers"}, category = "Talents", caps = "mists", steps = {{ waitForFrame = "PlayerTalentFrame", tabIndex = 2 }} },
                { name = _G["GLYPHS"] or "Glyphs", keywords = {"glyphs", "glyph", "major glyph", "minor glyph"}, category = "Talents", caps = "mists", steps = {{ waitForFrame = "PlayerTalentFrame", tabIndex = 3 }} },
                { name = _G["PET_SPECIALIZATION"] or "Pet Specialization", keywords = {"pet specialization", "pet spec", "hunter pet"}, category = "Talents", caps = "mists", steps = {{ waitForFrame = "PlayerTalentFrame", tabIndex = 4 }} },
            },
        },

        {
            name = _G["WORLDMAP_BUTTON"] or _G["WORLD_MAP"] or "World Map",
            keywords = {"map", "world map", "worldmap"},
            category = "Menu Bar",
            caps = "classic",
            buttonFrame = "WorldMapMicroButton",
            steps = {{ buttonFrame = "WorldMapMicroButton" }},
        },

        -- The classic clients' Social window, on its own button.
        {
            name = _G["SOCIAL_BUTTON"] or "Social",
            keywords = {"social", "friends", "friend list", "who", "guild", "raid"},
            category = "Menu Bar",
            caps = "classic",
            buttonFrame = "SocialsMicroButton",
            steps = {{ buttonFrame = "SocialsMicroButton" }},
            children = {
                { name = _G["FRIENDS"] or "Friends", keywords = {"friends", "friend list", "friends list", "add friend"}, category = "Social", steps = {{ waitForFrame = "FriendsFrame", tabIndex = 1 }} },
                { name = _G["WHO"] or "Who", keywords = {"who", "who list", "player search", "find player"}, category = "Social", steps = {{ waitForFrame = "FriendsFrame", tabIndex = 2 }} },
                { name = _G["GUILD"] or "Guild", keywords = {"guild", "guild roster", "guild members"}, category = "Social", steps = {{ waitForFrame = "FriendsFrame", tabIndex = 3 }} },
                { name = _G["RAID"] or "Raid", keywords = {"raid", "raid group", "raid info", "raid roster"}, category = "Social", steps = {{ waitForFrame = "FriendsFrame", tabIndex = 4 }} },
            },
        },

        -- Era's and Anniversary's Looking For Group window, opened on the
        -- minimap's eye (shown once the character may list).
        {
            name = _G["LFG_BUTTON"] or "Looking For Group",
            keywords = {"lfg", "lfm", "looking for group", "group finder", "find group", "group browser"},
            category = "Menu Bar",
            caps = "lfgWindow",
            buttonFrame = "LFGMinimapFrame",
            steps = {{ buttonFrame = "LFGMinimapFrame" }},
            children = {
                {
                    name = _G["LFG_LIST_TAB_1"] or "Create Listing",
                    keywords = {"create listing", "list yourself", "list group", "advertise group", "lfg listing"},
                    category = "Group Finder",
                    steps = {{ waitForFrame = "LFGParentFrame", tabIndex = 1 }},
                },
                {
                    name = _G["LFG_LIST_TAB_2"] or "Browse Groups",
                    keywords = {"browse groups", "group browser", "search groups", "find group", "lfm"},
                    category = "Group Finder",
                    steps = {{ waitForFrame = "LFGParentFrame", tabIndex = 2 }},
                },
            },
        },

        {
            name = _G["PLAYERSPELLS_BUTTON"] or "Talents & Spellbook",
            keywords = {"talents and spellbook", "class abilities"},
            category = "Menu Bar",
            buttonFrame = "PlayerSpellsMicroButton",
            steps = {{ buttonFrame = "PlayerSpellsMicroButton" }},
            children = {
                {
                    name = _G["SPECIALIZATION"] or "Specialization",
                    keywords = {"specialization", "spec", "class spec", "change spec", "switch spec"},
                    category = "Talents",
                    steps = {{ waitForFrame = "PlayerSpellsFrame", tabIndex = 1 }},
                },
                {
                    name = _G["TALENTS"] or "Talents",
                    keywords = {"talent tree", "talent points", "class talents", "hero talents", "talents"},
                    category = "Talents",
                    steps = {{ waitForFrame = "PlayerSpellsFrame", tabIndex = 2 }},
                    children = {
                        {
                            name = _G["PVP_TALENTS"] or "PvP Talents",
                            isPvP = true,
                            keywords = {"pvp talents", "pvp abilities", "battleground talents", "pvp"},
                            steps = {{ waitForFrame = "PlayerSpellsFrame", regionFrames = { "PlayerSpellsFrame.TalentsFrame.PvPTalentSlotTray" } }},
                        },
                        {
                            name = _G["PVP_LABEL_WAR_MODE"] or "War Mode",
                            isPvP = true,
                            keywords = {"war mode", "warmode", "pvp toggle", "world pvp", "pvp on", "pvp off", "pvp"},
                            steps = {{ waitForFrame = "PlayerSpellsFrame", regionFrames = { "PlayerSpellsFrame.TalentsFrame.WarmodeButton" } }},
                        },
                    },
                },
                {
                    name = _G["SPELLBOOK"] or "Spellbook",
                    keywords = {"spellbook", "spells", "abilities", "skills", "spell book"},
                    category = "Menu Bar",
                    steps = {{ waitForFrame = "PlayerSpellsFrame", tabIndex = 3 }},
                },
            },
        },

        {
            name = _G["ACHIEVEMENTS"] or "Achievements",
            keywords = {"achievement", "achievements", "achieve", "points"},
            category = "Menu Bar",
            buttonFrame = "AchievementMicroButton",
            steps = {{ buttonFrame = "AchievementMicroButton" }},
            children = {
                {
                    name = _G["STATISTICS"] or "Statistics",
                    keywords = {"statistics", "stats tab", "player statistics"},
                    category = "Statistics",
                    steps = {{ waitForFrame = "AchievementFrame", tabIndex = 3 }},
                },
            },
        },

        {
            name = _G["QUESTLOG_BUTTON"] or _G["QUEST_LOG"] or "Quest Log",
            keywords = {"quest", "quests", "objectives", "log", "journal"},
            category = "Menu Bar",
            buttonFrame = "QuestLogMicroButton",
            steps = {{ buttonFrame = "QuestLogMicroButton" }},
        },

        {
            name = _G["HOUSING_DASHBOARD_FRAMETITLE"] or _G["HOUSING_MICRO_BUTTON"] or "Housing Dashboard",
            keywords = {"housing", "house", "home", "dashboard", "player housing"},
            category = "Menu Bar",
            buttonFrame = "HousingMicroButton",
            steps = {{ buttonFrame = "HousingMicroButton" }},
        },

        {
            name = _G["GUILD_AND_COMMUNITIES"] or "Guild & Communities",
            keywords = {"guild", "communities", "social", "clan"},
            category = "Menu Bar",
            buttonFrame = "GuildMicroButton",
            steps = {{ buttonFrame = "GuildMicroButton" }},
        },

        -- MoP Classic's Group Finder, on its own button: Dungeon Finder, Raid
        -- Finder, Premade Groups and Scenarios, then its PvP categories.
        {
            name = _G["GROUP_FINDER"] or "Group Finder",
            keywords = {"lfg", "lfd", "lfr", "finder", "queue", "group finder", "dungeon finder"},
            category = "Menu Bar",
            caps = "mists",
            buttonFrame = "LFGMicroButton",
            steps = {{ buttonFrame = "LFGMicroButton" }},
            children = {
                { name = _G["LOOKING_FOR_DUNGEON_PVEFRAME"] or _G["LOOKING_FOR_DUNGEON"] or "Dungeon Finder", isPvE = true, keywords = {"dungeon finder", "lfd", "random dungeon", "heroic dungeon", "dungeon queue"}, category = "Group Finder", steps = {{ waitForFrame = "PVEFrame", tabIndex = 1 }, { waitForFrame = "PVEFrame", sideTabIndex = 1 }} },
                { name = _G["RAID_FINDER_PVEFRAME"] or _G["RAID_FINDER"] or "Raid Finder", isPvE = true, keywords = {"raid finder", "lfr", "looking for raid", "raid queue"}, category = "Group Finder", steps = {{ waitForFrame = "PVEFrame", tabIndex = 1 }, { waitForFrame = "PVEFrame", sideTabIndex = 2 }} },
                { name = _G["LFGLIST_NAME"] or "Premade Groups", isPvE = true, keywords = {"premade", "premade groups", "group browser", "find group", "lfm"}, category = "Group Finder", steps = {{ waitForFrame = "PVEFrame", tabIndex = 1 }, { waitForFrame = "PVEFrame", sideTabIndex = 3 }} },
                { name = _G["SCENARIOS_PVEFRAME"] or _G["SCENARIOS"] or "Scenarios", isPvE = true, keywords = {"scenario", "scenarios", "scenario queue"}, category = "Group Finder", steps = {{ waitForFrame = "PVEFrame", tabIndex = 1 }, { waitForFrame = "PVEFrame", sideTabIndex = 4 }} },
                {
                    name = _G["PLAYER_V_PLAYER"] or _G["PVP"] or "Player vs. Player",
                    isPvP = true,
                    keywords = {"pvp", "player vs player", "battleground", "arena", "bg"},
                    category = "Group Finder",
                    steps = {{ waitForFrame = "PVEFrame", tabIndex = 2 }},
                    children = {
                        { name = _G["PVP_TAB_HONOR"] or "Honor", keywords = {"honor", "random bg", "random battleground", "battleground", "skirmish"}, category = "PvP", steps = {{ waitForFrame = "PVEFrame", pvpSideTabIndex = 1 }} },
                        { name = _G["PVP_TAB_CONQUEST"] or "Conquest", keywords = {"conquest", "rated", "arena", "rated battleground", "2v2", "3v3", "5v5"}, category = "PvP", steps = {{ waitForFrame = "PVEFrame", pvpSideTabIndex = 2 }} },
                        { name = _G["WARGAMES"] or "War Games", keywords = {"war games", "wargame", "wargames"}, category = "PvP", steps = {{ waitForFrame = "PVEFrame", pvpSideTabIndex = 3 }} },
                        { name = (_G["LFGLIST_NAME"] or "Premade Groups") .. L["UITREE_SUFFIX_PVP_GROUP"], keywords = {"pvp premade", "arena group", "bg premade", "premade"}, category = "PvP", steps = {{ waitForFrame = "PVEFrame", pvpSideTabIndex = 4 }} },
                    },
                },
                { name = _G["CHALLENGES"] or "Challenges", keywords = {"challenges", "challenge mode", "challenge modes"}, category = "Group Finder", steps = {{ waitForFrame = "PVEFrame", tabIndex = 3 }} },
            },
        },

        {
            name = _G["LFG_TITLE"] or _G["GROUP_FINDER"] or "Group Finder",
            keywords = {"lfg", "lfd", "lfr", "finder", "queue", "group finder"},
            category = "Menu Bar",
            buttonFrame = "LFDMicroButton",
            steps = {{ buttonFrame = "LFDMicroButton" }},
            children = {
                {
                    name = _G["GROUP_FINDER"] or "Dungeons & Raids",
                    isPvE = true,
                    keywords = {"dungeons", "raids", "dungeons and raids"},
                    category = "Group Finder",
                    steps = {{ waitForFrame = "PVEFrame", tabIndex = 1 }},
                    children = {
                        { name = _G["LOOKING_FOR_DUNGEON"] or "Dungeon Finder", keywords = {"dungeon finder", "lfd", "random dungeon", "heroic dungeon", "normal dungeon", "dungeon queue"}, canQueue = true, steps = {{ waitForFrame = "PVEFrame", sideTabIndex = 1 }} },
                        { name = _G["RAID_FINDER"] or _G["LOOKING_FOR_RAID"] or "Raid Finder", keywords = {"raid finder", "lfr", "looking for raid", "raid queue", "random raid"}, canQueue = true, steps = {{ waitForFrame = "PVEFrame", sideTabIndex = 2 }} },
                        { name = (_G["GUILD_INTEREST_QUEST"] or "Questing") .. L["UITREE_SUFFIX_PREMADE"], keywords = {"questing", "quest", "quest group", "quest lfg", "find quest group", "premade questing", "premade"}, steps = {{ waitForFrame = "PVEFrame", sideTabIndex = 3 }, { waitForFrame = "PVEFrame", lfgCategoryID = 1 }} },
                        { name = (_G["DELVES_LABEL"] or "Delves") .. L["UITREE_SUFFIX_PREMADE"], keywords = {"delves", "delve group", "delve lfg", "find delve group", "premade delves", "delve", "premade"}, steps = {{ waitForFrame = "PVEFrame", sideTabIndex = 3 }, { waitForFrame = "PVEFrame", lfgCategoryID = 121 }} },
                        { name = (_G["DUNGEONS"] or "Dungeons") .. L["UITREE_SUFFIX_PREMADE"], keywords = {"dungeons", "dungeon group", "dungeon lfg", "find dungeon group", "premade dungeons", "m+ group", "mythic group", "premade"}, steps = {{ waitForFrame = "PVEFrame", sideTabIndex = 3 }, { waitForFrame = "PVEFrame", lfgCategoryID = 2 }} },
                        { name = (_G["RAIDS"] or "Raids") .. " - " .. (_G["EXPANSION_NAME10"] or "The War Within") .. L["UITREE_SUFFIX_PREMADE"], keywords = {"raids", "raids the war within", "raid group", "raid lfg", "find raid group", "premade raids", "tww raid", "war within raid", "nerub-ar", "liberation of undermine", "premade"}, steps = {{ waitForFrame = "PVEFrame", sideTabIndex = 3 }, { waitForFrame = "PVEFrame", lfgCategoryID = 3, lfgFilters = (Enum and Enum.LFGListFilter and Enum.LFGListFilter.Recommended) or 0x1 }} },
                        { name = (_G["RAIDS"] or "Raids") .. " - " .. L["UITREE_LEGACY"] .. L["UITREE_SUFFIX_PREMADE"], keywords = {"raids", "raids legacy", "legacy raid", "old raid", "legacy raid group", "legacy lfg", "transmog raid", "tmog raid", "mount run", "premade"}, steps = {{ waitForFrame = "PVEFrame", sideTabIndex = 3 }, { waitForFrame = "PVEFrame", lfgCategoryID = 3, lfgFilters = (Enum and Enum.LFGListFilter and Enum.LFGListFilter.NotRecommended) or 0x2 }} },
                        { name = (_G["CUSTOM"] or "Custom") .. L["UITREE_SUFFIX_PVE_GROUP"], keywords = {"custom", "custom pve", "custom group", "custom lfg", "pve custom", "premade"}, steps = {{ waitForFrame = "PVEFrame", sideTabIndex = 3 }, { waitForFrame = "PVEFrame", lfgCategoryID = 6 }} },
                    },
                },

                {
                    name = _G["PVP"] or _G["PLAYER_V_PLAYER"] or "Player vs. Player",
                    isPvP = true,
                    keywords = {"pvp", "player vs player", "battleground", "arena", "bg"},
                    category = "Group Finder",
                    steps = {{ waitForFrame = "PVEFrame", tabIndex = 2 }},
                    children = {
                        {
                            name = _G["PVP_TAB_HONOR"] or "Quick Match",
                            keywords = {"quick match", "random bg", "random battleground", "casual pvp", "unrated", "pvp"},
                            steps = {{ waitForFrame = "PVEFrame", pvpSideTabIndex = 1 }},
                            children = {
                                { name = _G["SKIRMISH"] or "Arena Skirmish", keywords = {"arena skirmish", "skirmish", "unrated arena", "casual arena", "arena"}, category = "PvP", canQueue = true, steps = {{ waitForFrame = "PVEFrame", regionFrames = {"HonorFrame.BonusFrame.Arena1Button", "HonorFrame.ArenaSkirmish"}, searchButtonText = "Arena Skirmish" }} },
                                { name = _G["RANDOM_BATTLEGROUND"] or "Random Battleground", keywords = {"random bg", "random battleground", "casual bg", "unrated bg", "battleground"}, category = "PvP", canQueue = true, steps = {{ waitForFrame = "PVEFrame", regionFrames = {"HonorFrame.BonusFrame.RandomBGButton", "HonorFrame.RandomBG"}, searchButtonText = "Random Battlegrounds" }} },
                                { name = _G["RANDOM_EPIC_BATTLEGROUND"] or "Random Epic Battleground", keywords = {"random epic bg", "random epic battleground", "epic bg", "epic battleground", "ashran", "alterac", "isle of conquest"}, category = "PvP", canQueue = true, steps = {{ waitForFrame = "PVEFrame", regionFrames = {"HonorFrame.BonusFrame.RandomEpicBGButton", "HonorFrame.RandomEpicBG"}, searchButtonText = "Random Epic Battlegrounds" }} },
                                { name = _G["LFG_CATEGORY_BATTLEFIELD"] or "Brawl", keywords = {"brawl", "pvp brawl", "weekly brawl", "packed house"}, category = "PvP", canQueue = true, steps = {{ waitForFrame = "PVEFrame", regionFrames = {"HonorFrame.BonusFrame.BrawlButton"}, searchButtonText = "Brawl" }} },
                            },
                        },
                        {
                            name = _G["PVP_TAB_CONQUEST"] or "Rated",
                            keywords = {"rated", "rated pvp", "conquest", "pvp"},
                            steps = {{ waitForFrame = "PVEFrame", pvpSideTabIndex = 2 }},
                            children = {
                                { name = _G["PVP_RATED_SOLO_SHUFFLE"] or "Solo Shuffle", keywords = {"solo shuffle", "shuffle", "solo arena", "arena"}, category = "PvP", canQueue = true, steps = {{ waitForFrame = "PVEFrame", regionFrames = {"ConquestFrame.RatedSoloShuffle"}, searchButtonText = "Solo Arena" }} },
                                { name = _G["CONQUEST_BRACKET_NAME_2V2"] or _G["PVP_BRACKET_1"] or "2v2 Arena", keywords = {"2v2", "2s", "twos", "2v2 arena", "two vs two", "arena"}, category = "PvP", canQueue = true, steps = {{ waitForFrame = "PVEFrame", regionFrames = {"ConquestFrame.Arena2v2"}, searchButtonText = "2v2" }} },
                                { name = _G["PVP_BRACKET_2"] or "3v3 Arena", keywords = {"3v3", "3s", "threes", "3v3 arena", "three vs three", "arena"}, category = "PvP", canQueue = true, steps = {{ waitForFrame = "PVEFrame", regionFrames = {"ConquestFrame.Arena3v3"}, searchButtonText = "3v3" }} },
                                { name = _G["PVP_RATED_BATTLEGROUNDS"] or "Rated Battlegrounds", keywords = {"rbg", "rated bg", "rated battleground", "rated battlegrounds", "10v10", "ten vs ten"}, category = "PvP", canQueue = true, steps = {{ waitForFrame = "PVEFrame", regionFrames = {"ConquestFrame.RatedBG"} }} },
                                { name = L["UITREE_SOLO_BATTLEGROUNDS"] .. L["UITREE_SUFFIX_BLITZ"], keywords = {"solo bg", "solo battleground", "solo battlegrounds", "battleground", "blitz", "battleground blitz"}, category = "PvP", canQueue = true, steps = {{ waitForFrame = "PVEFrame", regionFrames = {"ConquestFrame.RatedBGBlitz"}, searchButtonText = "Solo Battlegrounds" }} },
                            },
                        },
                        { name = L["UITREE_ARENAS"] .. L["UITREE_SUFFIX_PREMADE"], keywords = {"arena premade", "arena group", "arena lfg", "find arena", "arena", "premade"}, category = "PvP", steps = {{ waitForFrame = "PVEFrame", pvpSideTabIndex = 3 }, { waitForFrame = "PVEFrame", lfgCategoryID = 4 }} },
                        { name = (_G["SKIRMISH"] or "Arena Skirmish") .. L["UITREE_SUFFIX_PREMADE"], keywords = {"arena skirmish premade", "skirmish group", "skirmish lfg", "skirmish", "premade"}, category = "PvP", steps = {{ waitForFrame = "PVEFrame", pvpSideTabIndex = 3 }, { waitForFrame = "PVEFrame", lfgCategoryID = 7 }} },
                        { name = (_G["BATTLEGROUNDS"] or "Battlegrounds") .. L["UITREE_SUFFIX_PREMADE"], keywords = {"bg premade", "battleground group", "bg lfg", "find bg", "battleground", "premade"}, category = "PvP", steps = {{ waitForFrame = "PVEFrame", pvpSideTabIndex = 3 }, { waitForFrame = "PVEFrame", lfgCategoryID = 8 }} },
                        { name = (_G["PVP_RATED_BATTLEGROUNDS"] or "Rated Battlegrounds") .. L["UITREE_SUFFIX_PREMADE"], keywords = {"rated bg premade", "rbg premade", "rbg group", "rbg lfg", "rated battleground", "premade"}, category = "PvP", steps = {{ waitForFrame = "PVEFrame", pvpSideTabIndex = 3 }, { waitForFrame = "PVEFrame", lfgCategoryID = 9 }} },
                        { name = (_G["CUSTOM"] or "Custom") .. L["UITREE_SUFFIX_PVP_GROUP"], keywords = {"custom pvp", "custom group", "custom lfg", "pvp custom", "custom", "premade"}, category = "PvP", steps = {{ waitForFrame = "PVEFrame", pvpSideTabIndex = 3 }, { waitForFrame = "PVEFrame", lfgCategoryID = 6 }} },
                        {
                            name = _G["PVP_TAB_TRAINING_GROUNDS"] or "Training Grounds",
                            keywords = {"training", "training grounds", "practice", "pvp"},
                            steps = {{ waitForFrame = "PVEFrame", pvpSideTabIndex = 4 }},
                            children = {
                                { name = L["UITREE_RANDOM_BATTLEGROUNDS"] .. L["UITREE_SUFFIX_TRAINING_GROUNDS"], keywords = {"random bg", "random battleground", "random battlegrounds", "training battleground", "bonus battleground"}, category = "PvP", steps = {{ waitForFrame = "PVEFrame", regionFrames = {"TrainingGroundsFrame.BonusTrainingGroundList.RandomTrainingGroundButton"}, searchButtonText = "Random Battlegrounds" }} },
                            },
                        },
                    },
                },

                {
                    name = _G["CHALLENGES"] or "Mythic+ Dungeons",
                    isPvE = true,
                    keywords = {"mythic", "mythic+", "m+", "keystone", "mythic plus", "keys"},
                    category = "Group Finder",
                    steps = {{ waitForFrame = "PVEFrame", tabIndex = 3 }},
                },
            },
        },

        {
            name = _G["COLLECTIONS"] or "Warband Collections",
            keywords = {"collections", "warband"},
            category = "Menu Bar",
            buttonFrame = "CollectionsMicroButton",
            steps = {{ buttonFrame = "CollectionsMicroButton" }},
            children = {
                { name = _G["MOUNTS"] or "Mounts", keywords = {"mounts", "mount", "riding", "mount collection", "flying"}, category = "Warband Collections", caps = "mounts", steps = {{ waitForFrame = "CollectionsJournal", tabIndex = 1 }} },
                { name = _G["PET_JOURNAL"] or _G["PETS"] or "Pet Journal", keywords = {"pets", "pet", "battle pets", "companion", "pet collection", "critter", "pet journal"}, category = "Warband Collections", caps = "pets", steps = {{ waitForFrame = "CollectionsJournal", tabIndex = 2 }} },
                { name = _G["TOY_BOX"] or "Toy Box", keywords = {"toys", "toy", "toybox", "toy box", "fun items"}, category = "Warband Collections", caps = "toys", steps = {{ waitForFrame = "CollectionsJournal", tabIndex = 3 }} },
                { name = _G["HEIRLOOMS"] or "Heirlooms", keywords = {"heirlooms", "heirloom", "leveling gear", "bind on account", "boa"}, category = "Warband Collections", caps = "heirlooms", steps = {{ waitForFrame = "CollectionsJournal", tabIndex = 4 }} },
                { name = _G["WARDROBE"] or "Appearances", keywords = {"transmog", "tmog", "xmog", "transmogrification", "appearance", "appearances", "wardrobe", "cosmetic", "looks", "mog"}, category = "Warband Collections", steps = {{ waitForFrame = "CollectionsJournal", tabIndex = 5 }} },
                { name = _G["WARBAND_SCENES"] or "Campsites", keywords = {"campsites", "campsite", "camp", "camping", "rest area"}, category = "Warband Collections", caps = "campsites", steps = {{ waitForFrame = "CollectionsJournal", tabIndex = 6 }} },
            },
        },

        {
            name = _G["TRANSMOGRIFICATION"] or "Transmogrification",
            keywords = {"transmogrification", "transmog", "tmog", "xmog", "mog", "wardrobe", "appearance"},
            category = "Transmogrification",
            caps = "transmog",
            icon = { file = ns.ART.transmog.tex, coords = ns.ART.transmog.coords },
            steps = {{ loadTransmog = true }},
        },

        {
            name = _G["ADVENTURE_JOURNAL"] or "Adventure Guide",
            keywords = {"adventure", "guide", "dungeon journal", "encounters", "loot", "boss", "journal"},
            category = "Menu Bar",
            buttonFrame = "EJMicroButton",
            steps = {{ buttonFrame = "EJMicroButton" }},
            children = {
                { name = _G["JOURNEYS_LABEL"] or "Journeys", keywords = {"journeys", "journey", "adventure journeys"}, category = "Adventure Guide", caps = "journalTabs", steps = {{ waitForFrame = "EncounterJournal", tabIndex = 1 }}, children = {
                    { name = L["UITREE_GREAT_VAULT"] .. L["UITREE_SUFFIX_REWARDS"], keywords = {"great vault", "vault", "weekly rewards", "weekly chest", "rewards"}, category = "Adventure Guide", icon = { file = ns.ART.great_vault.tex, coords = ns.ART.great_vault.coords }, steps = {{ buttonFrame = "EncounterJournalInstanceSelect.GreatVaultButton" }} },
                }},
                { name = _G["MONTHLY_ACTIVITIES_TAB"] or "Traveler's Log", keywords = {"traveler", "travelers log", "traveler log", "travel log"}, category = "Adventure Guide", caps = "journalTabs", steps = {{ waitForFrame = "EncounterJournal", tabIndex = 2 }} },
                { name = _G["AJ_SUGGESTED_CONTENT_TAB"] or "Suggested Content", keywords = {"suggested", "suggested content", "recommendations"}, category = "Adventure Guide", caps = "journalTabs", steps = {{ waitForFrame = "EncounterJournal", tabIndex = 3 }} },
                { name = (_G["DUNGEONS"] or "Dungeons") .. L["UITREE_SUFFIX_JOURNAL"], keywords = {"dungeon journal", "dungeon guide", "dungeon encounters", "dungeon bosses"}, category = "Adventure Guide", caps = "journal", steps = {{ waitForFrame = "EncounterJournal", tabIndex = 4 }} },
                { name = (_G["RAIDS"] or "Raids") .. L["UITREE_SUFFIX_JOURNAL"], keywords = {"raid journal", "raid guide", "raid encounters", "raid bosses"}, category = "Adventure Guide", caps = "journal", steps = {{ waitForFrame = "EncounterJournal", tabIndex = 5 }} },
                { name = _G["LOOT_JOURNAL_ITEM_SETS"] or "Item Sets", keywords = {"item sets", "tier sets", "set bonuses", "class sets"}, category = "Adventure Guide", caps = "journalTabs", steps = {{ waitForFrame = "EncounterJournal", tabIndex = 6 }} },
                { name = _G["EJ_TUTORIALS"] or "Tutorials", keywords = {"tutorials", "tutorial", "help guide", "how to"}, category = "Adventure Guide", caps = "journalTabs", steps = {{ waitForFrame = "EncounterJournal", tabIndex = 7 }} },
            },
        },

        -- /click routes through secure dispatch so the micro button's OnClick
        -- fires from a hardware event; ToggleGameMenu's ClearTarget needs that.
        -- /run ShowUIPanel(GameMenuFrame) here forbid-errors on ClearTarget.
        {
            name = _G["MAINMENU_BUTTON"] or "Game Menu",
            -- "options"/"settings" belong to the guided Options child below;
            -- carrying them here made the direct-open menu row outrank it.
            keywords = {"menu", "escape", "esc", "logout", "quit", "exit", "interface"},
            category = "Menu Bar",
            buttonFrame = "MainMenuMicroButton",
            slashCommand = "/click MainMenuMicroButton",
            children = {
                {
                    name = _G["GAMEMENU_OPTIONS"] or _G["OPTIONS"] or "Options",
                    keywords = {"options", "game options", "settings", "game settings", "system"},
                    steps = {
                        { buttonFrame = "MainMenuMicroButton" },
                        { gameMenuText = _G["GAMEMENU_OPTIONS"] or _G["OPTIONS"] or "Options" },
                    },
                },
                -- The macro window has no micro button of its own.
                {
                    name = _G["MACROS"] or "Macros",
                    keywords = {"macros", "macro", "macro window", "new macro", "create macro", "edit macro"},
                    steps = {
                        { buttonFrame = "MainMenuMicroButton" },
                        { gameMenuText = _G["MACROS"] or "Macros" },
                    },
                },
            },
        },
        {
            name = _G["HELP_BUTTON"] or _G["HELP_LABEL"] or "Help",
            keywords = {"help", "support", "ticket", "bug", "report", "gm"},
            category = "Menu Bar",
            buttonFrame = "HelpMicroButton",
            steps = {{ buttonFrame = "HelpMicroButton" }},
        },
        {
            name = _G["BLIZZARD_STORE"] or _G["STORE"] or "Shop",
            keywords = {"shop", "store", "blizzard shop", "cash shop", "buy", "purchase", "micro transaction"},
            category = "Menu Bar",
            buttonFrame = "StoreMicroButton",
            -- ToggleStoreUI is protected; programmatic
            -- StoreMicroButton:Click() raises ADDON_ACTION_FORBIDDEN.
            -- Routing through /click treats the press as a hardware
            -- event in secure code, matching the Game Menu entry.
            slashCommand = "/click StoreMicroButton",
        },

        {
            name = L["UITREE_PORTRAIT_MENU"],
            keywords = {"portrait", "portrait menu", "right click portrait", "player frame menu"},
            category = "Portrait Menu",
            buttonFrame = "PlayerFrame",
            steps = {{ portraitMenu = true }},
            children = {
                { name = _G["SET_FOCUS"] or "Set Focus", keywords = {"set focus", "focus target", "focus frame", "focus"}, steps = {{ portraitMenuOption = _G["SET_FOCUS"] or "Set Focus" }} },
                { name = _G["SELF_HIGHLIGHT_OPTION"] or "Self Highlight", caps = "selfHighlight", keywords = {"self highlight", "highlight self", "outline", "self outline"}, steps = {{ portraitMenuOption = _G["SELF_HIGHLIGHT_OPTION"] or "Self Highlight" }} },
                { name = _G["RAID_TARGET_ICON"] or "Target Marker Icon", keywords = {"target marker", "raid marker", "skull", "cross", "star", "moon", "marker icon", "raid icon", "world marker"}, steps = {{ portraitMenuOption = _G["RAID_TARGET_ICON"] or "Target Marker Icon" }} },
                { name = _G["SELECT_LOOT_SPECIALIZATION"] or "Loot Specialization", caps = "specs", keywords = {"loot spec", "loot specialization", "loot preference"}, steps = {{ portraitMenuOption = _G["SELECT_LOOT_SPECIALIZATION"] or "Loot Specialization" }} },
                { name = _G["DUNGEON_DIFFICULTY"] or "Dungeon Difficulty", keywords = {"dungeon difficulty", "normal dungeon", "heroic dungeon", "mythic dungeon", "instance difficulty"}, steps = {{ portraitMenuOption = _G["DUNGEON_DIFFICULTY"] or "Dungeon Difficulty" }} },
                { name = _G["RAID_DIFFICULTY"] or "Raid Difficulty", keywords = {"raid difficulty", "normal raid", "heroic raid", "mythic raid", "raid size"}, steps = {{ portraitMenuOption = _G["RAID_DIFFICULTY"] or "Raid Difficulty" }} },
                {
                    name = _G["RESET_INSTANCES"] or "Reset All Instances",
                    keywords = {"reset instances", "reset all instances", "instance reset", "dungeon reset"},
                    available = function()
                        local inInstance = IsInInstance()
                        if inInstance then return false end
                        if IsInGroup() and not UnitIsGroupLeader("player") then return false end
                        return true
                    end,
                    steps = {{ portraitMenuOption = _G["RESET_INSTANCES"] or "Reset All Instances" }},
                },
                { name = _G["HUD_EDIT_MODE_MENU"] or _G["EDIT_MODE"] or "Edit Mode", caps = "editMode", keywords = {"edit mode", "ui layout", "customize ui", "move frames", "hud edit", "ui editor"}, steps = {{ portraitMenuOption = _G["HUD_EDIT_MODE_MENU"] or _G["EDIT_MODE"] or "Edit Mode" }} },
                { name = _G["VOICE_CHAT"] or "Voice Chat", keywords = {"voice chat", "voice", "voip", "talk", "microphone", "mic"}, steps = {{ portraitMenuOption = _G["VOICE_CHAT"] or "Voice Chat" }} },
                { name = _G["PVP_FLAG"] or "PvP Flag", isPvP = true, keywords = {"pvp flag", "pvp toggle", "player vs player flag", "pvp enable", "war mode"}, steps = {{ portraitMenuOption = _G["PVP_FLAG"] or "PvP Flag" }} },
            },
        },

        {
            name = _G["BAGSLOT"] or _G["INVENTORY_TOOLTIP"] or "Bags / Inventory",
            keywords = {"bags", "bag", "inventory", "backpack", "items", "storage"},
            category = "Inventory",
            iconAtlas = ns.BAG_ICON_ATLAS,
            icon = ns.BAG_ICON_TEX,
            steps = {{ buttonFrame = "MainMenuBarBackpackButton" }},
        },
        {
            name = L["UITREE_CALENDAR"],
            keywords = {"calendar", "events", "holidays", "schedule"},
            category = "Social",
            icon = ns.ART.calendar.tex,
            -- Era and Anniversary have no calendar behind the clock.
            available = function() return ns.Caps.calendar end,
            slashCommand = "/click GameTimeFrame",
        },

        -- /dismisspet only handles hunter/warlock pets; the second line
        -- toggles the active battle-pet companion (dismissing it).
        {
            name = L["UITREE_DISMISS_PET"],
            caps = "pets",
            keywords = {"dismiss", "dismiss pet", "pet", "companion", "summon",
                        "battle pet", "critter", "minion"},
            category = "Action",
            icon = 631719,
            slashCommand = "/dismisspet\n/run local g = C_PetJournal and C_PetJournal.GetSummonedPetGUID and C_PetJournal.GetSummonedPetGUID(); if g then C_PetJournal.SummonPetByGUID(g) end",
        },
    }

    self:FlattenTree(uiTree)

    for _, item in ipairs(uiSearchData) do
        item.nameLower = slower(item.name)
        if item.keywords then
            local kws = item.keywords
            local needsCopy = false
            for i = 1, #kws do
                local k = kws[i]
                if k ~= slower(k) then needsCopy = true; break end
            end
            if needsCopy then
                local lowered = {}
                for i = 1, #kws do lowered[i] = slower(kws[i]) end
                item.keywordsLower = lowered
            end
            -- When `kws` is already lowercase, leave keywordsLower nil.
            -- Readers fall back to entry.keywords, saving one hash slot
            -- per entry. Across ~5000 entries that's ~160 KB.
        end
        if not item.icon and not item.buttonFrame then
            item.icon = 134400
        end
    end

    -- isPvP / isPvE are set during FlattenTree from explicit flags on the
    -- uiTree nodes; see "Player vs. Player", "Dungeons & Raids", etc.
    -- Entries with category="PvP" (individual PvP queue rows like Arena
    -- Skirmish) also count as PvP for filter purposes.
    for _, item in ipairs(uiSearchData) do
        ApplyGroupFinderSubcategoryIcon(item)
        if not item.isPvP and item.category == "PvP" then
            item.isPvP = true
        end
    end

    -- Entries into panels this client does not have (Shared/Caps.lua:
    -- disabled Blizzard addons, bindings that do not exist) answer
    -- unavailable at search time, on top of whatever the node itself said.
    if ns.Caps and ns.Caps.UIEntryBlocked then
        local blocked = ns.Caps.UIEntryBlocked
        for _, item in ipairs(uiSearchData) do
            if item.buttonFrame or item.steps then
                local own = rawget(item, "available")
                item.available = function()
                    if blocked(item) then return false end
                    if own then return own() end
                    return true
                end
            end
        end
    end
end

-- Build at load time (before ADDON_LOADED) so other modules can reference
-- uiSearchData during their own init. Not routed through SafeInit, so wrap.
local initOk, initErr = xpcall(Database.Initialize, Utils.ErrorHandler, Database)
if not initOk then
    print((ns.CHAT_LOGO or "") .. "|cffff4444" .. L["ERR_DATABASE_INIT_FAILED"] .. tostring(initErr) .. "|r")
end
