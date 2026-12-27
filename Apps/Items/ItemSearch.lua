-- Part of the EasyFind_Items LoadOnDemand companion: loaded on demand
-- via ns.RequestItemCatalog(), never at login.
local EasyFind = EasyFind
local ns = EasyFind and EasyFind._ns
if not ns or select(2, ...).stale then return end

-- Catalog item search over the packed item blob (Data.lua, Data_Forever.lua):
-- one string, one line per item in byte order, tab-separated fields. Only
-- the matches that place become tables; no table per item.
-- English-primary names; display name and icon resolve live per row (C_Item).

local ItemSearch = {}
ns.ItemSearch = ItemSearch

local Utils = ns.Utils
local sfind, ssub = Utils.sfind, Utils.ssub
local sbyte, sgmatch = string.byte, string.gmatch
local slower = Utils.slower or string.lower
local pairs = Utils.pairs or pairs
local tonumber = tonumber
local CreateFrame = CreateFrame
local C_Item = C_Item

local wipe = wipe
local SliceCheckpoint = Utils.SliceCheckpoint

local MIN_QUERY = 3      -- below this the catalog matches too much to be useful
local SCAN_CAP = 250     -- mid-word matches scored per keystroke, after every word start
local KEEP = 32          -- the best kept of a scan, more than the bar shows
local LEVELS_KEEP = 100  -- the best kept of a level range with no name typed
local LEVELS_UNDER = 2048  -- their scores sit this far under every other row's
local REMEMBER = 2048    -- match positions kept for the next keystroke to narrow over
-- ScoreName's best for a query not starting the name (initials 135, word
-- start 120, all words 110, typo 85): kept rows all above it end the scan.
local NOT_PREFIX_MAX = 135

-- Name bytes GetWords keeps inside a word; any other byte before a match
-- may start a word there.
local WORD_BYTE = { [39] = true }
for b = 48, 57 do WORD_BYTE[b] = true end
for b = 65, 90 do WORD_BYTE[b] = true end
for b = 97, 122 do WORD_BYTE[b] = true end

local blob, blobLen
-- Leading punctuation runs of names ('"', '[', ...): the first word starts
-- after one, which a stopword query scores as a name start.
local leads

-- Filter flyout buckets -> Item.ClassID; small classes fold into "misc".
-- Keep in sync with the flyout order in CatalogOptions.lua.
local BUCKETS = {
    armor      = { 4 },
    weapon     = { 2 },
    consumable = { 0 },
    tradegoods = { 7, 5 },   -- Trade Goods + Reagent (crafting mats)
    recipe     = { 9 },
    gem        = { 3 },
    quest      = { 12 },
    housing    = { 20 },
    glyph      = { 16 },
    container  = { 1 },
    misc       = { 15, 8, 13, 6, 10, 17, 18, 19 },
}
ns.CATALOG_TYPE_BUCKETS = BUCKETS

-- Filter state, rebuilt from db on change (and lazily on first scan).
-- classDisabled[classID]=true hides that class; qualityTier>0 keeps only tiered
-- reagents of that tier (non-tiered items always pass). filtersActive gates the
-- extra per-candidate field parse so the all-on default stays on the fast path.
local classDisabled, qualityTier, filtersActive, filtersReady

function ItemSearch:RefreshFilters()
    local db = EasyFind and EasyFind.db
    local typeFilters = db and db.catalogTypeFilters
    classDisabled = {}
    local anyDisabled = false
    for key, classes in pairs(BUCKETS) do
        if typeFilters and typeFilters[key] == false then
            anyDisabled = true
            for i = 1, #classes do classDisabled[classes[i]] = true end
        end
    end
    qualityTier = (db and db.catalogQualityTier) or 0
    filtersActive = anyDisabled or qualityTier > 0
    filtersReady = true
end

-- Rows showing the blob's fallback name: their data is requested, and one
-- re-render per burst of loads puts the client's name in.
local pendingLoads, attemptedLoads, loadListener, refreshTimer
local pendingCount = 0

-- Items the server refused to describe: the client tables list them, the
-- server does not serve them (Season of Discovery's on Forever, content not
-- open yet), so their rows could only say "Retrieving item information"
-- (measured 2026-11-23). Left out per game build for a few days, so
-- what the server opens later comes back.
local REFUSAL_SECONDS = 3 * 86400
local refusedIDs

local function Refusals()
    if refusedIDs then return refusedIDs end
    local db = EasyFind and EasyFind.db
    local build = select(2, GetBuildInfo())
    local saved = db and db.itemRefusals
    if type(saved) ~= "table" or saved.build ~= build or type(saved.ids) ~= "table" then
        saved = { build = build, ids = {} }
        if db then db.itemRefusals = saved end
    end
    local now = time()
    for id, at in pairs(saved.ids) do
        if type(at) ~= "number" or now - at > REFUSAL_SECONDS then saved.ids[id] = nil end
    end
    refusedIDs = saved.ids
    return refusedIDs
end

local function ScheduleCatalogRefresh()
    if refreshTimer then return end
    refreshTimer = true
    Utils.SafeAfter(0.15, function()
        refreshTimer = nil
        -- Names streaming in WHILE the user scrolls must not each trigger a
        -- full re-search + re-render mid-scroll (six full rebuilds in one
        -- 6s scroll spam, measured): hold the refresh until the scroll
        -- settles, then one rebuild paints every name that arrived.
        if ns.Results and ns.Results.IsResultsScrollBusy
           and ns.Results:IsResultsScrollBusy() then
            ScheduleCatalogRefresh()
            return
        end
        if ns.Search then ns.Search:RefreshActiveSearch(true) end
    end)
end

-- An id this build does not know (no name, icon or link ever) is dropped.
function ItemSearch:IsResolvable(itemID)
    if not itemID then return false end
    if not (C_Item and C_Item.GetItemInfoInstant) then return true end
    return C_Item.GetItemInfoInstant(itemID) ~= nil
end

function ItemSearch:NoteUncachedItem(itemID)
    if not itemID then return end
    -- One request per item per session: a name that never resolves would
    -- otherwise re-render the search every 0.15 s forever.
    attemptedLoads = attemptedLoads or {}
    if attemptedLoads[itemID] then return end
    attemptedLoads[itemID] = true
    pendingLoads = pendingLoads or {}
    pendingLoads[itemID] = true
    -- ITEM_DATA_LOAD_RESULT fires for every load game-wide: listen only while
    -- our own requests are out.
    pendingCount = pendingCount + 1
    if not loadListener then
        loadListener = CreateFrame("Frame")
        loadListener:SetScript("OnEvent", function(_, _, loadedID, success)
            if pendingLoads and pendingLoads[loadedID] then
                pendingLoads[loadedID] = nil
                pendingCount = pendingCount - 1
                if pendingCount <= 0 then
                    pendingCount = 0
                    loadListener:UnregisterEvent("ITEM_DATA_LOAD_RESULT")
                end
                -- A refused item leaves the results now and in later searches.
                if success == false then Refusals()[loadedID] = time() end
                ScheduleCatalogRefresh()
            end
        end)
    end
    if pendingCount == 1 then
        loadListener:RegisterEvent("ITEM_DATA_LOAD_RESULT")
    end
    if C_Item and C_Item.RequestLoadItemDataByID then
        C_Item.RequestLoadItemDataByID(itemID)
    end
end

local function EnsureBlob()
    if blob then return blob end
    blob = ns.ITEM_SEARCH_BLOB
    if type(blob) ~= "string" then blob = nil; return nil end
    blobLen = #blob
    return blob
end

-- The line holding byte s: names stay under 100 bytes (test_item_catalog).
local function RecordAt(s)
    local e = sfind(blob, "\n", s, true) or (blobLen + 1)
    local from = s - 100
    if from < 1 then from = 1 end
    local lastNL, p = nil, from
    while true do
        local nl = sfind(blob, "\n", p, true)
        if not nl or nl >= s then break end
        lastNL, p = nl, nl + 1
    end
    local start = lastNL and (lastNL + 1) or (from == 1 and 1 or from)
    return start, e - 1
end

-- The best of a scan in the bar's order (score, shorter name, alphabetical),
-- pooled; one data table per item while any row holds it.
local keep, kept = {}, 0
local out = {}
local dataByID = setmetatable({}, { __mode = "v" })
local seenIDs = {}
-- The last scan's query and every position it matched at, when the scan
-- saw them all: a longer query only matches at those, so it skips the blob.
local lastQl, lastComplete = nil, false
local prevRecs, curRecs = { s = {}, n = 0 }, { s = {}, n = 0 }

-- A typed level range: only the items asking for a level in it are kept,
-- and one whose name holds the range as typed (rangeWord).
local rangeLow, rangeHigh, rangeWord
-- How many a scan keeps: KEEP, or LEVELS_KEEP with no name typed.
local keepCap = KEEP

local function Beats(score, nameLower, e)
    if score ~= e.score then return score > e.score end
    local other = e.data.name
    if #nameLower ~= #other then return #nameLower < #other end
    return nameLower < other
end

-- One record of the blob (rStart to rEnd) scored and, when it places, kept.
-- Fields: namelower, id, quality, exp, ilvl, class, tier, [level asked].
local function Record(rStart, rEnd, ql, qLen, scoreName)
    local t1 = sfind(blob, "\t", rStart, true)
    if not (t1 and t1 <= rEnd) then return end
    local nameLower = ssub(blob, rStart, t1 - 1)
    local t2 = sfind(blob, "\t", t1 + 1, true)
    local t3 = t2 and sfind(blob, "\t", t2 + 1, true)
    local itemID = tonumber(ssub(blob, t1 + 1, (t2 or (rEnd + 1)) - 1))
    local quality = t2 and tonumber(ssub(blob, t2 + 1, (t3 or (rEnd + 1)) - 1))
    -- Type, quality tier and level (fields 6 to 8), parsed only under a
    -- filter or a range so the all-on default keeps the 3-field fast path.
    local asks
    if (filtersActive or rangeLow) and t3 then
        local t4 = sfind(blob, "\t", t3 + 1, true)
        local t5 = t4 and sfind(blob, "\t", t4 + 1, true)
        local t6 = t5 and sfind(blob, "\t", t5 + 1, true)
        if t6 then
            local t7 = sfind(blob, "\t", t6 + 1, true)
            if t7 and t7 > rEnd then t7 = nil end
            if filtersActive then
                local class = tonumber(ssub(blob, t5 + 1, t6 - 1))
                if class and classDisabled[class] then
                    return
                elseif qualityTier > 0 then
                    local qt = tonumber(ssub(blob, t6 + 1, (t7 or (rEnd + 1)) - 1))
                    if qt and qt > 0 and qt ~= qualityTier then return end
                end
            end
            asks = t7 and tonumber(ssub(blob, t7 + 1, rEnd))
        end
        if rangeLow and not (asks and asks >= rangeLow and asks <= rangeHigh)
           and not (rangeWord and sfind(nameLower, rangeWord, 1, true)) then
            return
        end
    end
    if not itemID or seenIDs[itemID] or refusedIDs[itemID] then return end
    local score
    if scoreName then
        score = scoreName(nameLower, ql, qLen)
    else
        -- A range alone: the better quality first, then the lower level.
        score = (quality or 0) * 128 + 127 - (asks or 0)
    end
    if not (score and score > 0) then return end
    seenIDs[itemID] = true
    local e
    if kept < keepCap then
        kept = kept + 1
        e = keep[kept]
        if not e then
            e = {}
            keep[kept] = e
        end
    else
        e = keep[keepCap]
        if not Beats(score, nameLower, e) then return end
    end
    local at = kept
    while at > 1 and Beats(score, nameLower, keep[at - 1]) do
        keep[at] = keep[at - 1]
        at = at - 1
    end
    keep[at] = e
    e.score = score
    local d = dataByID[itemID]
    if not d then
        d = { itemID = itemID, catalogItem = true, lookupRow = true, category = "Item",
              name = nameLower,   -- display name resolves live at render
              nameLower = nameLower, quality = quality }
        dataByID[itemID] = d
    end
    if asks then d.reqLevel = asks end
    e.data = d
end

-- The record end for a match at the start of a record.
local function LineEnd(s)
    local e = sfind(blob, "\n", s, true)
    return e and e - 1 or blobLen
end

-- Under a range: the line holding byte s ends in a level inside it.
local function InRange(s)
    local nl = LineEnd(s) + 1
    local b0, b1, b2 = sbyte(blob, nl - 3, nl - 1)
    local level
    if b1 == 9 then level = b2 - 48
    elseif b0 == 9 then level = (b1 - 48) * 10 + b2 - 48
    elseif sbyte(blob, nl - 4) == 9 then level = (b0 - 48) * 100 + (b1 - 48) * 10 + b2 - 48 end
    return level ~= nil and level >= rangeLow and level <= rangeHigh
end

-- The first line start at or after byte p, nil past the end.
local function LineStartAt(p)
    if p <= 1 then return 1 end
    local e = sfind(blob, "\n", p - 1, true)
    return e and e < blobLen and e + 1 or nil
end

-- The blob's bytes from p sort before q (byte order, never the locale's).
local function BeforeQuery(p, q, qLen)
    for i = 1, qLen do
        local a, b = sbyte(blob, p + i - 1), sbyte(q, i)
        if not a then return true end
        if a ~= b then return a < b end
    end
    return false
end

-- The first line not sorting before q: a binary search over byte offsets,
-- each probe moved to the next line start; about 23 probes for retail.
local function FirstLineFrom(q, qLen)
    local lo, hi = 1, blobLen + 1
    while lo < hi do
        local mid = lo + (hi - lo - (hi - lo) % 2) / 2
        local L = LineStartAt(mid)
        if L and BeforeQuery(L, q, qLen) then lo = mid + 1 else hi = mid end
    end
    return LineStartAt(lo)
end

-- Scores every line starting with q, from L on; the count scored.
local function RecordRun(L, q, qLen, ql, scoreName, n)
    local qlLen = #ql
    while L and ssub(blob, L, L + qLen - 1) == q do
        local e = LineEnd(L)
        Record(L, e, ql, qlLen, scoreName)
        L = e + 2 <= blobLen and e + 2 or nil
        n = n + 1
        if n % 64 == 0 then SliceCheckpoint() end
    end
    return n
end

-- Every leading punctuation run, read once from the lines sorting before
-- "a" (punctuation and digits sort first in byte order).
local function Leads()
    if leads then return leads end
    leads = {}
    local seen = {}
    local headEnd = FirstLineFrom("a", 1) or (blobLen + 1)
    local L = 1
    while L and L < headEnd do
        local p = L
        local b = sbyte(blob, p)
        while p < headEnd and b ~= 9 and not WORD_BYTE[b] do
            p = p + 1
            b = sbyte(blob, p)
        end
        if p > L then
            local run = ssub(blob, L, p - 1)
            if not seen[run] then
                seen[run] = true
                leads[#leads + 1] = run
            end
        end
        local e = LineEnd(L)
        L = e + 2 <= blobLen and e + 2 or nil
    end
    return leads
end

-- One scan's state, module-level so the per-match step is no closure.
local midBuf = {}
local scanQl, scanLen, scanScore, prefixDone
local hits, hn, mn, complete
local function KeepBestOut()
    for k = 1, kept do out[k] = keep[k] end
    for k = #out, kept + 1, -1 do out[k] = nil end
end

-- A match at s: kept for narrowing; scored now when it may start a word,
-- else queued behind every word start (the first SCAN_CAP only).
local function Visit(s)
    if hn < REMEMBER then
        hn = hn + 1
        hits[hn] = s
    else
        complete = false
    end
    local prev = s > 1 and sbyte(blob, s - 1) or 10
    if prev == 10 then
        if not prefixDone then Record(s, LineEnd(s), scanQl, scanLen, scanScore) end
    elseif not WORD_BYTE[prev] then
        local rStart, rEnd = RecordAt(s)
        Record(rStart, rEnd, scanQl, scanLen, scanScore)
    elseif mn < SCAN_CAP and (not rangeLow or InRange(s)) then
        mn = mn + 1
        midBuf[mn] = s
    end
end

local function Placed()
    return kept >= KEEP and keep[KEEP].score > NOT_PREFIX_MAX
end

-- Several words in any order ("cloth linen"): the longest word's starts,
-- a name kept where every other word starts a word of it too, scored by
-- the shared name scorer. Capped per keystroke: the longest word's starts
-- visited, and the names scored.
local WORD_HITS, WORD_SCORED = 4000, 256
local wordBuf = {}

-- Searched in the name itself: a find over the blob runs on to the word's
-- next use anywhere in it.
local function StartsWordOf(name, w)
    local p = 1
    while true do
        local s = sfind(name, w, p, true)
        if not s then return false end
        if s == 1 or not WORD_BYTE[sbyte(name, s - 1)] then return true end
        p = s + 1
    end
end

local function WordsScore(nameLower, q, qLen)
    return ns.Database:ScoreName(nameLower, q, qLen, wordBuf)
end

local function WordPass(ql, qLen)
    local n, longest = 0, 1
    for w in sgmatch(ql, "%S+") do
        n = n + 1
        wordBuf[n] = w
        if #w > #wordBuf[longest] then longest = n end
    end
    for k = #wordBuf, n + 1, -1 do wordBuf[k] = nil end
    if n < 2 or #wordBuf[longest] < MIN_QUERY then return end
    local w = wordBuf[longest]
    local pos, visited, scored = 1, 0, 0
    while visited < WORD_HITS and scored < WORD_SCORED do
        local s = sfind(blob, w, pos, true)
        if not s then break end
        visited = visited + 1
        local prev = s > 1 and sbyte(blob, s - 1) or 10
        if prev == 10 or not WORD_BYTE[prev] then
            local rStart, rEnd
            if prev == 10 then rStart, rEnd = s, LineEnd(s) else rStart, rEnd = RecordAt(s) end
            local t1 = sfind(blob, "\t", rStart, true)
            local name = ssub(blob, rStart, t1 and t1 - 1 or rEnd)
            local all = true
            for i = 1, n do
                if i ~= longest and not StartsWordOf(name, wordBuf[i]) then
                    all = false
                    break
                end
            end
            if all then
                scored = scored + 1
                Record(rStart, rEnd, ql, qLen, WordsScore)
            end
            -- Past this name: its word met again is the same name.
            pos = rEnd + 2
        else
            pos = s + 1
        end
        if visited % 64 == 0 then SliceCheckpoint() end
    end
end

-- A typo in the first word, when nothing matched and the word is long
-- enough for the fuzzy tier: the names starting with its first four
-- letters (five from seven), or with them after one adjacent swap inside
-- ("lnien", "balck", "ocntrol"), or with an apostrophe after one of them
-- ("kel'th" for "kelthuzad"), scored by the shared name scorer (one edit,
-- a swap counted as one; apostrophes optional). Each run capped.
local TYPO_MIN, TYPO_RUN = 5, 200
local typoBuf = {}

local function TypoScore(nameLower, q, qLen)
    return ns.Database:ScoreName(nameLower, q, qLen, wordBuf)
end

local function TypoPass(ql, qLen)
    local n = 0
    for w in sgmatch(ql, "%S+") do
        n = n + 1
        wordBuf[n] = w
    end
    for k = #wordBuf, n + 1, -1 do wordBuf[k] = nil end
    local first = wordBuf[1]
    if not first or #first < TYPO_MIN then return end
    local P = #first >= 7 and 5 or 4
    typoBuf[1] = ssub(first, 1, P)
    for i = 1, P do
        -- The last swap brings the next letter in: cut back to the prefix.
        local swapped = ssub(first, 1, i - 1) .. ssub(first, i + 1, i + 1) .. ssub(first, i, i) .. ssub(first, i + 2, P)
        typoBuf[i + 1] = ssub(swapped, 1, P)
    end
    local runs = P + 1
    if not sfind(first, "'", 1, true) then
        for i = 1, P - 1 do
            runs = runs + 1
            typoBuf[runs] = ssub(first, 1, i) .. "'" .. ssub(first, i + 1, P)
        end
    end
    for k = #typoBuf, runs + 1, -1 do typoBuf[k] = nil end
    for i = 1, runs do
        local p = typoBuf[i]
        local pLen = #p
        local fresh = true
        for j = 1, i - 1 do
            if typoBuf[j] == p then fresh = false end
        end
        if fresh then
            local L, m = FirstLineFrom(p, pLen), 0
            while L and ssub(blob, L, L + pLen - 1) == p and m < TYPO_RUN do
                local e = LineEnd(L)
                Record(L, e, ql, qLen, TypoScore)
                L = e + 2 <= blobLen and e + 2 or nil
                m = m + 1
                if m % 64 == 0 then SliceCheckpoint() end
            end
        end
    end
end

-- low, high: a typed level range, only its items kept (word: the range
-- as typed, which a name may hold).
function ItemSearch:Search(query, scoreName, low, high, word)
    if not query or #query < MIN_QUERY then return nil end
    if not EnsureBlob() then return nil end
    if not filtersReady then self:RefreshFilters() end
    Refusals()
    local ql = slower(query)
    local qLen = #ql
    wipe(seenIDs)
    kept, keepCap = 0, KEEP
    rangeLow, rangeHigh, rangeWord = low, high, low and word or nil
    scanQl, scanLen, scanScore, prefixDone = ql, qLen, scoreName, false
    local narrow = lastComplete and lastQl and qLen > #lastQl and ssub(ql, 1, #lastQl) == lastQl
    -- 1. A fresh query: the names starting with it are one run of sorted
    -- lines; when they fill KEEP above every other score, done.
    if not narrow then
        prefixDone = true
        local n = RecordRun(FirstLineFrom(ql, qLen), ql, qLen, ql, scoreName, 0)
        local runs = Leads()
        for k = 1, #runs do
            local q = runs[k] .. ql
            n = RecordRun(FirstLineFrom(q, #q), q, #q, ql, scoreName, n)
        end
        if Placed() then
            lastQl, lastComplete = ql, false
            scanScore = nil
            KeepBestOut()
            return out
        end
    end
    -- 2. Every match position: the last keystroke's when it saw them all
    -- (a longer query only matches where the shorter one did), else the blob.
    hits, hn, mn, complete = curRecs.s, 0, 0, true
    if narrow then
        -- Each position holds the last query: compare only the new bytes.
        local ps, base = prevRecs.s, #lastQl
        for k = 1, prevRecs.n do
            local s = ps[k]
            local i = base + 1
            while i <= qLen and sbyte(blob, s + i - 1) == sbyte(ql, i) do i = i + 1 end
            if i > qLen then Visit(s) end
            if k % 128 == 0 then SliceCheckpoint() end
        end
    else
        -- Visit inlined: this loop runs once per match in the blob.
        local h, mb, wb = hits, midBuf, WORD_BYTE
        local pos, n, hc, mc = 1, 0, 0, 0
        while true do
            local s = sfind(blob, ql, pos, true)
            if not s then break end
            if hc < REMEMBER then
                hc = hc + 1
                h[hc] = s
            end
            local prev = s > 1 and sbyte(blob, s - 1) or 10
            if prev ~= 10 then
                if not wb[prev] then
                    local rStart, rEnd = RecordAt(s)
                    Record(rStart, rEnd, ql, qLen, scoreName)
                elseif mc < SCAN_CAP and (not low or InRange(s)) then
                    mc = mc + 1
                    mb[mc] = s
                end
            elseif not prefixDone then
                Record(s, LineEnd(s), ql, qLen, scoreName)
            end
            pos = s + 1
            n = n + 1
            if n % 64 == 0 then SliceCheckpoint() end
        end
        hn, mn = hc, mc
        if n > REMEMBER then complete = false end
    end
    -- 3. Mid-word matches in blob order, as many as the cap allows.
    if not Placed() then
        for k = 1, mn do
            local rStart, rEnd = RecordAt(midBuf[k])
            Record(rStart, rEnd, ql, qLen, scoreName)
            if k % 64 == 0 then SliceCheckpoint() end
        end
    end
    -- 4. Several words in any order, while the whole string has not placed.
    if not Placed() and sfind(ql, " ", 1, true) then WordPass(ql, qLen) end
    -- 5. A typo in the first word, when nothing matched at all.
    if kept == 0 and qLen >= TYPO_MIN then TypoPass(ql, qLen) end
    for k = #midBuf, mn + 1, -1 do midBuf[k] = nil end
    for k = #hits, hn + 1, -1 do hits[k] = nil end
    curRecs.n = hn
    lastQl, lastComplete = ql, complete
    prevRecs, curRecs = curRecs, prevRecs
    scanScore = nil
    KeepBestOut()
    return kept > 0 and out or nil
end

-- A level range alone: its items, best first, from one pass over the
-- line ends; their scores are negative, so every other row leads.
function ItemSearch:Levels(low, high)
    if not (low and high) or not EnsureBlob() then return nil end
    if not filtersReady then self:RefreshFilters() end
    Refusals()
    wipe(seenIDs)
    kept, keepCap = 0, LEVELS_KEEP
    rangeLow, rangeHigh, rangeWord = low, high, nil
    lastQl, lastComplete = nil, false
    local pos, n = 1, 0
    while pos <= blobLen do
        local nl = sfind(blob, "\n", pos, true) or (blobLen + 1)
        -- The last field's digits; a tier line fails Record's field count.
        local b0, b1, b2 = sbyte(blob, nl - 3, nl - 1)
        local level
        if b1 == 9 then
            level = b2 - 48
        elseif b0 == 9 then
            level = (b1 - 48) * 10 + b2 - 48
        elseif sbyte(blob, nl - 4) == 9 then
            level = (b0 - 48) * 100 + (b1 - 48) * 10 + b2 - 48
        end
        if level and level >= low and level <= high then
            local places = kept < keepCap
            if not places then
                -- A line that would not place is left unread: its
                -- quality is the one digit after the second tab.
                local t1 = sfind(blob, "\t", pos, true)
                local t2 = t1 and sfind(blob, "\t", t1 + 1, true)
                places = not t2 or (sbyte(blob, t2 + 1) - 48) * 128 + 127 - level >= keep[keepCap].score
            end
            if places then Record(pos, nl - 1, nil, 0, nil) end
        end
        pos = nl + 1
        n = n + 1
        if n % 256 == 0 then SliceCheckpoint() end
    end
    KeepBestOut()
    -- The player's own rows of those levels come first.
    for k = 1, kept do out[k].score = out[k].score - LEVELS_UNDER end
    return kept > 0 and out or nil
end

-- Debug peek: blob and scratch live in file-locals invisible to ns
-- walks, exposed for external diagnostics. Shared references; do not mutate.
function ItemSearch:_DebugPeek()
    return { blob = blob, attemptedLoads = attemptedLoads, pendingLoads = pendingLoads }
end

return ItemSearch
