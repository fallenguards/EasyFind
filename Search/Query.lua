local _, ns = ...

local Search = ns.Search
local Results = ns.Results
local Tooltips = ns.ResultTooltips
local Filters = ns.Filters
local Utils = ns.Utils
local UIPins = ns.UIPins
local SearchText = ns.SearchText

local pairs = Utils.pairs
local InCombatLockdown = InCombatLockdown
local GetTime = GetTime
local slower = SearchText.Normalize
local tinsert = Utils.tinsert
local tsort = table.sort
local wipe = wipe
local Steer = ns.SearchSteer

local IsUIItemPinned = UIPins.IsPinned
local collapsedNodes = Results._collapsedNodes
local flatEntries = Results._flatEntries
local flatCombined = Results._flatCombined
local SCRATCH = Results._SCRATCH
local SearchEngine = ns.SearchEngine

-- What is out in the world and not the player's (creatures, loot, the
-- catalog) after everything else, places included: places behind own
-- rows put 250 fishing spots over the Fishing Trainer at "fishing", and
-- creatures beside them put Nefaru over Nefarian at "nef" (the Era
-- audit, 2026-11-01).
local function KindRank(d)
    if d.catalogItem or d.category == "Loot" or d.category == "npc" then return 1 end
    return 0
end

-- Unless its whole name was typed, a row from a big catalog or out in the
-- world counts for less than the player's own and the game's rows: the
-- item catalog, loot, creatures, other addons' settings, housing decor,
-- subzones and an extension's catalog rows (API `catalog`) filled the rows
-- above what was meant (the retail and Forever audits, 2026-12-08).
local BULK_WEIGHT = 0.45
local BULK_CATEGORY = { Loot = true, npc = true, ["AddOn Settings"] = true, Housing = true, subzone = true }
local function Relevance(r)
    local s = r.score or 0
    if s >= 1000 or r.keyed then return s end
    local d = r.data
    -- A creature standing in for the icons of the kind the query names
    -- ("inn") ranks as those icons, never as one of the bulk creatures.
    local stands = d.standsFor and SCRATCH.standKind and d.standsFor[SCRATCH.standKind]
    if d.catalogItem or (BULK_CATEGORY[d.category] and not stands) then return s * BULK_WEIGHT end
    local ext = ns.Extensions
    local p = ext and ext.ProviderOf and ext.ProviderOf(d)
    if p and p.catalog then return s * BULK_WEIGHT end
    return s
end

-- A row at a spot (its own mapID, x and y, else its provider's place):
-- its world spot, made once, false for none. Spots off the player's
-- continent compare by where they lie on the Azeroth map, after every
-- spot on it.
-- Squared yards on one continent stay under 1e10; the Azeroth map's 0-1
-- distances, scaled, past it.
local FAR, OTHER_CONTINENT, AZEROTH_SCALE = math.huge, 1e10, 1e9
local AZEROTH = 947
local spotOf = setmetatable({}, { __mode = "k" })
local nearOf, nearGen = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
local azRect = {}
-- The player's spot, read once a search (SCRATCH.nearGen), at its first need.
local player = {}

-- The point on the Azeroth map, through the nearest map over it there
-- (its middle when that is not the point's own map); nil for Outland,
-- Draenor and the other worlds.
local function AzerothPoint(m, x, y)
    local own = true
    for _ = 1, 8 do
        local r = azRect[m]
        if r == nil then
            local ok, left, right, top, bottom = pcall(C_Map.GetMapRectOnMap, m, AZEROTH)
            r = ok and left and right and right > left and { left, right, top, bottom } or false
            azRect[m] = r
        end
        if r then
            if not own then x, y = 0.5, 0.5 end
            return r[1] + x * (r[2] - r[1]), r[3] + y * (r[4] - r[3])
        end
        local info = C_Map.GetMapInfo(m)
        m, own = info and info.parentMapID, false
        if not m or m == 0 or m == AZEROTH then return nil end
    end
end

local function WorldSpot(d)
    local s = spotOf[d]
    if s ~= nil then return s end
    local m, x, y = d.mapID, d.x, d.y
    if not x then
        local ext = ns.Extensions
        local p = ext and ext.ProviderOf and ext.ProviderOf(d)
        if p and p.place then
            -- A provider's call never pauses under its pcall in a sliced run.
            local ok, where = Utils.Unsliced(pcall, p.place, d)
            if ok and type(where) == "table" then m, x, y = where.mapID, where.x, where.y end
        end
    end
    s = false
    if type(m) == "number" and type(x) == "number" and type(y) == "number" then
        local ok, ci, pos = pcall(C_Map.GetWorldPosFromMapPos, m, CreateVector2D(x, y))
        s = { ci = ok and pos and ci or nil }
        if s.ci then s.wx, s.wy = pos:GetXY() end
        s.ax, s.ay = AzerothPoint(m, x, y)
    end
    spotOf[d] = s
    return s
end

-- Squared yards from the player on the player's continent; past those,
-- OTHER_CONTINENT plus the Azeroth map's squared distance; FAR when the
-- two cannot be compared. s: the row's spot.
local function Nearness(d, s)
    local gen = SCRATCH and SCRATCH.nearGen or 0
    if player.at ~= gen then
        player.at, player.ci, player.ax = gen, nil, nil
        local m = C_Map.GetBestMapForUnit("player")
        local pos = m and C_Map.GetPlayerMapPosition(m, "player")
        if pos then
            local ok, ci, wp = pcall(C_Map.GetWorldPosFromMapPos, m, pos)
            if ok and ci and wp then player.ci, player.x, player.y = ci, wp:GetXY() end
            player.ax, player.ay = AzerothPoint(m, pos:GetXY())
        end
    end
    if nearGen[d] == gen then return nearOf[d] end
    local dist = FAR
    if s.ci and s.ci == player.ci then
        dist = (s.wx - player.x) ^ 2 + (s.wy - player.y) ^ 2
    elseif s.ax and player.ax then
        dist = OTHER_CONTINENT + ((s.ax - player.ax) ^ 2 + (s.ay - player.ay) ^ 2) * AZEROTH_SCALE
    end
    nearOf[d], nearGen[d] = dist, gen
    return dist
end

-- Other addons' settings that repeat an earlier one's name (each plugin's
-- "Rares"): after every other row, the first kept in its place.
local listedLast = {}

local function FlatNameLess(ra, rb)
    local la, lb = listedLast[ra] or false, listedLast[rb] or false
    if la ~= lb then return lb end
    local sa, sb = Relevance(ra), Relevance(rb)
    if sa ~= sb then return sa > sb end
    -- Rows a provider ordered itself (the clipboard list, newest or
    -- oldest first) keep that order among equal scores; a name sort
    -- would shuffle a timeline.
    local oa, ob = ra.data.clipOrder, rb.data.clipOrder
    if oa and ob and oa ~= ob then return oa < ob end
    -- Map rows keep the map search's order among equal scores: nearest first.
    local ma, mb = ra.data.mapRank, rb.data.mapRank
    if ma and mb and ma ~= mb then return ma < mb end
    -- Two equal matches at spots: the nearer is the likelier pick
    -- (HandyNotes' 226 Treasure Chests came in its walk's order, 2026-12-14).
    local pa, pb = spotOf[ra.data], spotOf[rb.data]
    if pa == nil then pa = WorldSpot(ra.data) end
    if pb == nil then pb = WorldSpot(rb.data) end
    if pa and pb then
        local da, db = Nearness(ra.data, pa), Nearness(rb.data, pb)
        if da ~= db then return da < db end
    end
    -- Then by kind: what the player owns or can do, places, loot, the
    -- catalog ("scar": the Scarlet Monastery before its drops).
    local ka, kb = KindRank(ra.data), KindRank(rb.data)
    if ka ~= kb then return ka < kb end
    local na, nb = ra.data.name or "", rb.data.name or ""
    if #na ~= #nb then return #na < #nb end
    if na ~= nb then return na < nb end
    -- Same name: the Database's fixed category order (talents first), so
    -- the pair never flips with load order.
    local tie = ns.Database and ns.Database.TieCategoryLess
    return tie and tie(ra.data, rb.data) or false
end

-- Marks the AddOn Settings rows of combined whose name one ordered before
-- them holds.
local firstSetting = {}
local function MarkSettingsRepeats(combined)
    wipe(listedLast)
    wipe(firstSetting)
    for ri = 1, #combined do
        local entry = combined[ri]
        local d = entry.data
        local name = d and d.category == "AddOn Settings" and d.name
        if name then
            local first = firstSetting[name]
            if not first then
                firstSetting[name] = entry
            elseif FlatNameLess(entry, first) then
                listedLast[first] = true
                firstSetting[name] = entry
            else
                listedLast[entry] = true
            end
        end
    end
end

-- Alias boost band: far above any natural score so alias rows always sort
-- on top. GetMatches returns matches best-first (ranked by the shared name
-- scorer), so each match gets a score descending by its position and the
-- sort preserves that order. A learned pick (Learned:GetBoost) sits one
-- band below: an explicit alias always beats a learned habit.
local ALIAS_SCORE_BASE = 1e9
-- One band below aliases: a learned pick is a habit the addon inferred, so
-- any alias the user set up deliberately must outrank it.
local LEARNED_SCORE = 1e8
-- Category-word injection (typing "dungeon" surfaces a few dungeons): the
-- rows sit below any row whose NAME the word matches exactly or as a
-- prefix (1000 / 500, "Dungeon Finder"), and above the substring, keyword
-- and typo tiers. Injecting them above everything put three arbitrary
-- dungeons over the Dungeon Finder the moment the word completed, and the
-- list reshuffled at the next letter.
local CATEGORY_ROW_SCORE = 450
-- An extension's launcher: its name typed sits above every natural row; one
-- of its words typed sits between a name prefix (500) and an exact name
-- (1000), so "auction house" is the place before the auction extension.
local LAUNCHER_NAME_SCORE = 2e6
local LAUNCHER_WORD_SCORE = 900
-- Rows that are the item itself: the catalog's copy of it stays out.
local ITEM_ROW_CATEGORY = { Bag = true, Bank = true, Warband = true, Loot = true }

-- Identity of a map row across the pooled copies the map search hands out:
-- boosted injections record theirs so the same POI is not shown again when
-- the regular map results append below. One table: the bar's search
-- function is at Lua's 60 upvalues.
local MapRow = {}
function MapRow.Key(d)
    return (d.nameLower or d.name or "") .. "\1" .. tostring(d.mapID or "")
end
-- A remembered map pick's row in this search: the same place, whichever
-- map listed it then (a Kalimdor pick and the Barrens row were two
-- Wailing Caverns, 2026-11-18).
function MapRow.SamePlace(learned, mapResults)
    local name = learned.nameLower or slower(learned.name or "")
    for ri = 1, mapResults and #mapResults or 0 do
        local d = mapResults[ri].data
        if d and d.nameLower == name and d.category == learned.category and d.npcID == learned.npcID then
            return d
        end
    end
    return nil
end
-- The row an extension answers a whole kind of creature with (flight
-- master, org repair), placed under the first of those creatures in the
-- joined list, a copy a category word lifted too; nil with no such
-- extension, no such search, or its filter off.
function MapRow.KindEntry(combined, text, filters)
    local make = ns.MapSearch.KindRow
    local row = make and make(text)
    if not row then return nil end
    local p = ns.Extensions and ns.Extensions.ProviderOf(row)
    if p and filters and ns.CategoryMap.IsProviderFilterOff(filters, p.key) then return nil end
    local first, firstRel
    for ri = 1, #combined do
        local r = combined[ri]
        if r.data and r.data.category == "npc" then
            local rel = Relevance(r)
            if not first or rel > firstRel
               or (rel == firstRel and (r.data.mapRank or 0) < (first.data.mapRank or 0)) then
                first, firstRel = r, rel
            end
        end
    end
    if not first then return nil end
    row.mapRank = (first.data.mapRank or 0) + 0.5
    return { data = row, score = firstRel }
end
-- A map row put on top (an alias, a category word, a learned pick): one
-- copy a place. The same place again lifts the copy already there to the
-- higher score instead of adding a second. Returns that result.
function MapRow.OnTop(results, seen, wrapped, score)
    local key = MapRow.Key(wrapped)
    if seen[key] then
        for i = 1, #results do
            local r = results[i]
            if r.isAlias and r.data and MapRow.Key(r.data) == key then
                if score > (r.score or 0) then r.score = score end
                return r
            end
        end
    end
    seen[key] = true
    local r = { data = wrapped, score = score, isAlias = true }
    tinsert(results, 1, r)
    return r
end
-- end of the map row identity

-- The bar's last map pass, for a rerun only search rows asked for (a
-- provider landing): the same text moments later, no pass since, the
-- same zone, gets the same rows, so the pass is not run again.
local MAP_REUSE_S = 1
local mapMemo = { valid = false }
local function MapPass(text, rowsOnly, levelLow, levelHigh)
    local count = ns.MapSearchSearch and ns.MapSearchSearch.uiSearchCount
    local zone = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local m = mapMemo
    if rowsOnly and m.valid and m.text == text and m.count == count and m.zone == zone
       and m.low == levelLow and m.high == levelHigh and GetTime() - m.at < MAP_REUSE_S then
        return m.rows
    end
    local rows = ns.MapSearch:SearchForUI(text, nil, levelLow, levelHigh)
    m.valid, m.text, m.rows, m.zone, m.at = true, text, rows, zone, GetTime()
    m.low, m.high = levelLow, levelHigh
    m.count = ns.MapSearchSearch and ns.MapSearchSearch.uiSearchCount
    return rows
end
-- A pass of a boost's own replaces the rows the memo holds.
local function MapPassRedone(rows)
    mapMemo.rows, mapMemo.count = rows, ns.MapSearchSearch and ns.MapSearchSearch.uiSearchCount
end
local function MapPassStale() mapMemo.valid = false end
-- end of the map pass memo
local runRowsOnly = false
local tipText   -- the text the row tooltips were last cleared for

local searchRefreshQueued = false
-- Paint hold (see the provider request in OnSearchTextChangedNow): the
-- query whose paint is being held, and the query whose hold already timed
-- out (painted anyway, never held again).
local PAINT_HOLD_MAX = 0.25
-- A pending achievement answer holds for about two frames at most: the
-- ACHIEVEMENT_SEARCH_UPDATED event lands in 12-15 ms (measured), so the
-- cap only matters when the client is late.
local ACH_HOLD_MAX = 0.035
-- paintHoldGen: the armed timer's; an older one forces nothing.
local paintHoldText, paintHoldForcedFor, paintHoldTimerFor, paintHoldGen = nil, nil, nil, 0
-- What is left of the hold's quarter second, counted from the latest load
-- still out: one asked for keystrokes ago used its share ("innkeeper":
-- mounts had been out 0.3 s when the hold began, and it waited 0.26 s more,
-- Forever 2026-12-14). Zero or less: no hold.
local function HoldLeft()
    local askedAt = SearchEngine.LastPendingRequestAt and SearchEngine:LastPendingRequestAt()
    if not askedAt then return PAINT_HOLD_MAX end
    return askedAt + PAINT_HOLD_MAX - GetTime()
end
-- The typed text's paint is held for loads it asked for, still out: a data
-- refresh of it waits for the last landing or the hold's cap.
local function HeldForLoads()
    local typed = strtrim(Search:GetTypedQuery())
    return paintHoldText ~= nil and paintHoldText == typed and paintHoldForcedFor ~= typed
        and SearchEngine.HasPendingProviders and SearchEngine:HasPendingProviders() or false
end
-- Repaint only. Providers that changed the dataset already invalidated
-- through Database:ResetSearchCache, whose coalesced deferred re-run is
-- the single ordered repaint path. Routing THIS callback through the
-- reset nuked the incremental-narrowing caches on every async arrival --
-- item-info responses stream in bursts for seconds after a loot query,
-- so each burst forced full rescans and repaints: visible keystroke lag
-- and result lists swapping after they were already shown.
local lastProviderRefreshAt = 0
local function RefreshSearchAfterProviderLoad(anyChanged)
    if not anyChanged then return end
    if searchRefreshQueued then return end
    searchRefreshQueued = true
    -- Leading edge paints next frame; arrivals inside the trailing window
    -- coalesce into one paint. The staggered warm chain lands one provider
    -- per frame, and the old per-frame coalesce still re-rendered per
    -- provider (41 renders, 3.7MB, in the warmledger); a 0.3s window turns
    -- the chain into a handful of paints without delaying the first one.
    local delay = (GetTime() - lastProviderRefreshAt) > 0.5 and 0 or 0.3
    Utils.SafeAfter(delay, function()
        searchRefreshQueued = false
        lastProviderRefreshAt = GetTime()
        Search:RefreshActiveSearch(true)
        -- A provider finishing may have added the row a shortkey points at;
        -- rebind any shortkeys skipped because their provider had not loaded
        -- yet. No-op once every shortkey resolves.
        if ns.Shortkeys and ns.Shortkeys.ReapplyIfPending then
            ns.Shortkeys:ReapplyIfPending()
        end
    end)
end

-- Only the achievement answer left to wait for: waited for inside the
-- search's own run until one deadline, and merged there, instead of a hold
-- and the whole search again (retail 2026-12-15: a 99 ms second scan).
-- Returns the hits and whether the answer is still out; outside a sliced
-- run it waits for nothing.
function Search:AwaitAchievementsInRun(text)
    if not Utils.InSlicedRun() then return nil, true end
    self:AwaitAchievementAnswer(text)
    local untilAt = GetTime() + ACH_HOLD_MAX
    while self:IsAchievementSearchPending(text) and GetTime() < untilAt and Utils.SliceYield() do end
    self:EndAchievementWait()
    if self:IsAchievementSearchPending(text) then return nil, true end
    return self:CachedAchievementAnswer(text), false
end

-- The paint decision for text: held (a timer forces the paint) while loads
-- it asked for have hold left, else painted now. A pending achievement
-- answer is waited for in the run; outside one, for the old two frames.
-- Returns held and the achievement hits.
function Search:HoldThisPaint(text, achPending, achHits)
    local pendingLoad = SearchEngine.HasPendingProviders and SearchEngine:HasPendingProviders()
    local waited = false
    if achPending and paintHoldForcedFor ~= text and not (pendingLoad and HoldLeft() > 0)
       and Utils.InSlicedRun() then
        achHits, achPending = self:AwaitAchievementsInRun(text)
        waited = true
        -- Loads may have landed during the wait.
        pendingLoad = SearchEngine.HasPendingProviders and SearchEngine:HasPendingProviders()
    end
    local wait = pendingLoad and HoldLeft() or nil
    if achPending and not waited and not (wait and wait > ACH_HOLD_MAX) then wait = ACH_HOLD_MAX end
    if wait and paintHoldForcedFor ~= text then
        if wait <= 0 then
            -- Its loads used their share already: painted now, never held again.
            paintHoldForcedFor = text
        else
            paintHoldText = text
            if paintHoldTimerFor ~= text then
                paintHoldTimerFor = text
                paintHoldGen = paintHoldGen + 1
                local held, gen = text, paintHoldGen
                Utils.SafeAfter(wait, function()
                    if gen ~= paintHoldGen then return end
                    paintHoldTimerFor = nil
                    if paintHoldText == held then
                        paintHoldForcedFor = held
                        Search:RefreshActiveSearch()
                    end
                end)
            end
            return true, achHits
        end
    end
    -- Released: a later hold of the same text arms its own timer.
    paintHoldText, paintHoldTimerFor = nil, nil
    return false, achHits
end

-- A new run of text: the last hold retires when the text changed or no load
-- is left to wait for, so its timer queues no whole search behind this one
-- (retail 2026-12-15: a third search after the paint). A forced paint stays.
function Search:RetirePaintHold(text)
    if not paintHoldText then return end
    if paintHoldText ~= text or not (SearchEngine.HasPendingProviders and SearchEngine:HasPendingProviders()) then
        paintHoldText, paintHoldTimerFor = nil, nil
    end
end

-- GET_ITEM_INFO_RECEIVED arrives async after the client requests item
-- data from the server. Loot stat enrichment ("haste ring") queues the
-- item when GetItemStats returns nil for an uncached item; this handler
-- retries enrichment and refreshes the active search so newly-matchable
-- loot surfaces without the user having to retype.
--
-- Throttled with SafeAfter(0.75) so a burst of arrivals coalesces into
-- one search refresh instead of N. Not snappier: each refresh is a full
-- cold re-score plus render, and a fresh loot cache enriches hundreds of
-- items in a stream; a short coalesce window turns that into a sustained
-- frame-rate collapse while a loot search is open.
local itemInfoFrame = CreateFrame("Frame")
local pendingItemRefresh = false
local function RefreshSearchAfterItemInfo()
    pendingItemRefresh = false
    RefreshSearchAfterProviderLoad(true)
end
-- Listening only while an item's stats are awaited: the event fires for
-- every item the client loads, all session.
function ns.OnStatEnrichmentQueued()
    itemInfoFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
end
itemInfoFrame:SetScript("OnEvent", function(self, _, itemID, success)
    if not ns.Database or not ns.Database.ResolvePendingStatEnrichment then return end
    local enriched = ns.Database:ResolvePendingStatEnrichment(itemID, success)
    if enriched and not pendingItemRefresh then
        pendingItemRefresh = true
        Utils.SafeAfter(0.75, RefreshSearchAfterItemInfo)
    end
    local pending = ns.Database._pendingStatEnrichment
    if not (pending and next(pending)) then self:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
end)

-- The user-typed query, excluding any inline-autocomplete suffix. Every
-- programmatic re-search must use this instead of editBox:GetText(): with
-- a suggestion showing, GetText() returns the completed candidate ("amani
-- battle bear" for typed "amani"), and re-searching the completed text
-- silently narrows the live results to the suggestion.
function Search:GetTypedQuery()
    local sf = self:GetSearchFrame()
    local eb = sf and sf.editBox
    if not eb then return "" end
    if eb.HasAutocomplete and eb.HasAutocomplete() and eb.GetTypedText then
        return eb.GetTypedText() or ""
    end
    return eb:GetText() or ""
end

-- Stable partition: pinned matches float to the top, non-pinned follow.
-- Each group keeps its score-sorted order. ONE implementation for every
-- rendered list (main results and the "/" command palette) so pin
-- behavior cannot drift between them.
local function FloatPinnedFirst(list, n)
    if n <= 1 then return end
    local pinnedBuf = SCRATCH.pinnedFlat or {}
    SCRATCH.pinnedFlat = pinnedBuf
    local otherBuf = SCRATCH.otherFlat or {}
    SCRATCH.otherFlat = otherBuf
    wipe(pinnedBuf)
    wipe(otherBuf)
    for i = 1, n do
        local e = list[i]
        if e.isPinned then
            pinnedBuf[#pinnedBuf + 1] = e
        else
            otherBuf[#otherBuf + 1] = e
        end
    end
    if #pinnedBuf > 0 and #pinnedBuf < n then
        local out = 0
        for i = 1, #pinnedBuf do
            out = out + 1
            list[out] = pinnedBuf[i]
        end
        for i = 1, #otherBuf do
            out = out + 1
            list[out] = otherBuf[i]
        end
    end
end

-- Every dispatch runs sliced; a new one cancels the run in flight.
-- It yields in SearchUI, the index and the item and creature scans.
local sliceHandle, sliceCo, runEnded
local pendingSliceText, pendingSliceForce, pendingSliceRowsOnly
-- A refresh queued behind the run in flight: nil, or whether every one
-- queued was rows only.
local refreshQueued
-- The text whose run ended with nothing it waits on still loading: a
-- refresh's rerun of it is no search the player waits for (the Searching
-- line came back seconds after the rows, at each of HandyNotes' name
-- refreshes, 2026-12-14). refreshing: the dispatch is a refresh's.
local settledText, refreshing
local function RunPendingSearch()
    sliceCo = coroutine.running()
    runRowsOnly = pendingSliceRowsOnly
    Search:OnSearchTextChangedNow(pendingSliceText, pendingSliceForce)
end

local function CancelSearchRun()
    if not sliceHandle then return end
    if Search.EndAchievementWait then Search:EndAchievementWait() end
    sliceHandle:Cancel()
    sliceHandle = nil
    if ns.SearchIndex then ns.SearchIndex:ReadCanceled() end
end

-- A run that stops early may sit between index reads, which holds the
-- index build until the next search.
local function SearchRunEnded(ok, err)
    runEnded = true
    sliceHandle = nil
    local queued = refreshQueued
    refreshQueued = nil
    if ok then
        local engine, db = ns.SearchEngine, ns.Database
        if not ((engine and engine.HasPendingProviders and engine:HasPendingProviders())
                or (db and db.IsWarmingProviders and db:IsWarmingProviders())) then
            settledText = pendingSliceText
        end
        if queued ~= nil then Search:RefreshActiveSearch(queued) end
        return
    end
    if ns.SearchIndex then ns.SearchIndex:ReadCanceled() end
    Utils.ErrorHandler(err)
end

function Search:OnSearchTextChanged(text, force, rowsOnly)
    -- A typed key cutting a search short: the next one builds the index a
    -- little first (SearchIndex NoteSearchCut). A refresh, or a filter or
    -- focus change over the same text, does not count.
    local cut = sliceHandle ~= nil and not refreshing and text ~= pendingSliceText
    CancelSearchRun()
    Search:RetirePaintHold(text)
    if ns.SearchIndex then ns.SearchIndex:NoteSearchCut(cut) end
    if not refreshing then settledText = nil end
    -- This run starts after the data change a queued refresh was for.
    refreshQueued = nil
    -- The map tab's run in flight shares the map scorer's tables: it waits.
    if ns.MapTab and ns.MapTab.YieldToBar then ns.MapTab.YieldToBar() end
    -- Anything but a rows-only rerun may have changed what the map pass reads.
    if not rowsOnly then MapPassStale() end
    pendingSliceText, pendingSliceForce, pendingSliceRowsOnly = text, force, rowsOnly
    -- A run that fits its first slice ends before the handle comes back.
    runEnded = false
    local handle = Utils.RunSliced(RunPendingSearch, SearchRunEnded, 6, "search", true)
    if not runEnded then sliceHandle = handle end
    -- The Searching line's wait starts here, not at a draw: a slow run draws
    -- nothing until its rows.
    if sliceHandle then ns.ResultRender:IsSearching() end
end

-- A sliced run is paused between slices (dev probes wait for it).
function Search:IsSearchRunning()
    return sliceHandle ~= nil
end

-- A run in flight, asked from outside it: its rows are still on the way.
-- Its own paint is drawing them.
function Search:IsAwaitingRun()
    return sliceHandle ~= nil and coroutine.running() ~= sliceCo
end

-- The typed search finished with nothing left to load; data changing
-- behind it reruns it unseen until the next key or filter.
function Search:IsSearchSettled()
    return settledText ~= nil and settledText == Search:GetTypedQuery()
end

-- Re-run the active search after async data changes (provider loads,
-- item-info arrivals, Database cache resets). A quick-filter browse
-- ("@outfits") has empty text but still needs the re-search once its
-- data finishes loading in the background. rowsOnly: only search rows
-- changed, nothing the map pass reads. A run of the same text in flight
-- goes on and this runs once after it: restarting it threw it away, six
-- times after the last key of the first search after a reload. A text held
-- for its loads reruns once, at the last landing or the hold's cap: each
-- landing's rerun scored it again only to hold again.
function Search:RefreshActiveSearch(rowsOnly)
    local frame = Search:GetSearchFrame()
    if not (frame and frame:IsShown()) then return end
    local typed = Search:GetTypedQuery()
    if typed == "" and not Search:GetQuickFilter() then return end
    if HeldForLoads() then
        if not rowsOnly then MapPassStale() end
        return
    end
    if sliceHandle and pendingSliceText == typed then
        if refreshQueued == nil then
            refreshQueued = rowsOnly and true or false
        elseif not rowsOnly then
            refreshQueued = false
        end
        return
    end
    refreshing = true
    Search:OnSearchTextChanged(typed, true, rowsOnly)
    refreshing = false
end
-- end of the dispatch

local topBuf = {}   -- the top-15 selection's scratch

-- Each search's phases in ms of work, for the lag probe: the frames the
-- slicer paused the run for are left out.
local timings = {}
Search.lastTimings = timings
local markAt = 0
local function WorkClock()
    local dps = debugprofilestop
    if not dps then return 0 end
    return dps() - (Utils.SlicePausedMs and Utils.SlicePausedMs() or 0)
end
local function Mark(phase)
    if not debugprofilestop then return end
    local now = WorkClock()
    timings[phase] = (timings[phase] or 0) + now - markAt
    markAt = now
end

-- Catalog lines are scored and dropped: no per-name cache entries.
local function ScoreCatalogName(nameLower, ql, qLen)
    return ns.Database:ScoreTransientName(nameLower, ql, qLen)
end

-- One flat entry per row, a divider where its group label changes (the
-- clipboard history's Today and Yesterday, @map's This Zone). pinned nil:
-- a row past the head learns it when laid out.
-- The entry tables past a list's end wait here for the next list: a
-- long tail trimmed to the next head would be garbage every keystroke.
local flatSpare = {}
local function FlatEntry(n)
    local e = flatEntries[n]
    if not e then
        local m = #flatSpare
        if m > 0 then
            e = flatSpare[m]
            flatSpare[m] = nil
        else
            e = {}
        end
        flatEntries[n] = e
    end
    return e
end

local function TrimFlatEntries(n)
    for i = #flatEntries, n + 1, -1 do
        flatSpare[#flatSpare + 1] = flatEntries[i]
        flatEntries[i] = nil
    end
end

-- A row drops only when the row standing in for it is in the same list:
-- a boss's creature shows as its boss row (same name and model), and with
-- bosses filtered out, or where no boss row is listed (the map's search),
-- its own row stays. Every such removal goes here, never at a provider.
-- On MapRow: the search's run is at its 60 upvalues.
-- An extension's row for a console variable (its cvar, MINOR 16) drops
-- beside EasyFind's own row for the game's setting of it.
function MapRow.DropStoodInFor(combined)
    local bosses, any = SCRATCH.standIns, false
    SCRATCH.settingCVars = SCRATCH.settingCVars or {}
    local settings = SCRATCH.settingCVars
    local cvarOf = ns.BlizzOptionsSearch and ns.BlizzOptionsSearch.CVarOf
    for ri = 1, #combined do
        local d = combined[ri].data
        if d and d.category == "Boss" and d.encounterID and d.name then
            -- Under both spellings: the corpus folds names ("gahzranka"),
            -- a creature row only lowers them.
            local model, lowered = d.displayID or true, d.name:lower()
            bosses[d.nameLower or lowered], bosses[lowered] = model, model
            any = true
        elseif d and cvarOf and d.settingVariable and not d.cvar then
            local cvar = cvarOf(d.settingVariable)
            if cvar then
                settings[cvar:lower()] = true
                any = true
            end
        end
    end
    if not any then return end
    local n = 0
    for ri = 1, #combined do
        local entry = combined[ri]
        local d = entry.data
        local boss = d and d.npcID and d.mapSearchResult and bosses[d.nameLower]
        local setting = d and type(d.cvar) == "string" and settings[d.cvar:lower()]
        if not (setting or (boss and (boss == true or not d.displayID or boss == d.displayID))) then
            n = n + 1
            combined[n] = entry
        end
    end
    for ri = #combined, n + 1, -1 do combined[ri] = nil end
    wipe(bosses)
    wipe(settings)
end

local function AppendFlat(d, n, lastGroup, mapSplit, pinned)
    -- The history's date groups head its own list only, never plain results.
    local group = (SCRATCH.clipGroups and d.clipGroup) or (mapSplit and d.sectionLabel)
    if group and group ~= lastGroup then
        lastGroup = group
        n = n + 1
        local h = FlatEntry(n)
        h.name = group
        h.depth = 0
        h.isPathNode = false
        h.isSectionHeader = true
        h.isMatch = false
        h.isFlat = true
        h.flatCatKey = nil
        h.isPinned = false
        h.data = nil
    end
    -- A divider-only entry (the clipboard list's empty state) is its
    -- divider and nothing else: no row to select or click.
    if not d.clipDividerOnly then
        n = n + 1
        local e = FlatEntry(n)
        e.name = d.name
        e.depth = 0
        e.isPathNode = false
        e.isSectionHeader = false
        e.isMatch = true
        e.isFlat = true
        e.flatCatKey = nil
        e.isPinned = pinned
        e.data = d
    end
    return n, lastGroup
end

-- The rows the head left out, sorted and listed under it a frame after
-- the paint: a yield in a sliced run, this frame's next update otherwise.
-- A search begun since drops them.
local searchGen, tailGen, tailLastGroup, tailMapSplit = 0, 0, nil, nil
local tailFrame = CreateFrame("Frame")
tailFrame:Hide()

-- The tail's rows, sorted, onto the flat list after its n rows: the new
-- count and group. An inconsistent triple in the comparator (a map row
-- between plain ones) leaves the tail in score order rather than failing
-- the search.
local function AppendTailRows(n, lastGroup, mapSplit)
    local tail = SCRATCH.tail
    pcall(tsort, tail, FlatNameLess)
    local blacklist = ns.Blacklist and ns.Blacklist:HasAny() and ns.Blacklist
    for i = 1, #tail do
        local d = tail[i].data
        if d and not (d.catalogItem and ns.ItemSearch and not ns.ItemSearch:IsResolvable(d.itemID))
           and not (blacklist and blacklist:Contains(d)) then
            n, lastGroup = AppendFlat(d, n, lastGroup, mapSplit, nil)
        end
    end
    wipe(tail)
    return n, lastGroup
end

local function AppendTail()
    local tail = SCRATCH.tail
    if tailGen ~= searchGen or #tail == 0 then return end
    local t0 = WorkClock()
    local from = #flatEntries + 1
    AppendTailRows(#flatEntries, tailLastGroup, tailMapSplit)
    timings.tail = WorkClock() - t0
    ns.ResultRender:ExtendResults(flatEntries, from)
end

-- With the General Catalog off and few or no item rows found: a row that
-- turns it on. New saves have it on; older ones keep their filters.
local ITEM_CATEGORIES = { Item = true, Bag = true, Bank = true, Warband = true }
local catalogOffRow
local function CatalogOffRow()
    if not catalogOffRow then
        catalogOffRow = {
            name = ns.L["CATALOG_OFF_ROW"], category = "Item", searchCommandDesc = ns.L["CATALOG_OFF_ROW_SUB"],
            glyph = { tex = ns.ITEMS_CATEGORY_ICON_TEX, coords = ns.ITEMS_CATEGORY_ICON_COORDS,
                      aspect = ns.ITEMS_CATEGORY_ICON_ASPECT },
            noPin = true, noLearn = true, noMenu = true, turnOnFilter = "catalog",
        }
    end
    return catalogOffRow
end

-- The text and scope of the last list painted: a run of the same ones is
-- a repaint (a provider landed, an item's data arrived, a row's state
-- changed), never a new search.
local lastPaintText, lastPaintFilter
Utils.SafeOnUpdate(tailFrame, function(self)
    self:Hide()
    AppendTail()
end)

function Search:OnSearchTextChangedNow(text, force)
    -- SCRATCH.impliedNext: set for the call a search makes of itself after
    -- its text as typed found nothing; that pass alone reads the text as
    -- an item's sources.
    local impliedPass = SCRATCH.impliedNext
    SCRATCH.impliedNext = false
    -- The search UI is dormant in combat (the bar hides at combat start
    -- and cannot reopen), and rendering results would resize/show frames
    -- that ancestor secure row buttons -- protected operations. Any stray
    -- programmatic call in combat is a silent no-op.
    if InCombatLockdown() then return end
    -- A direct call refills the shared results list; a run paused between
    -- slices would resume into holes (the score sort's nil data).
    if sliceHandle and coroutine.running() ~= sliceCo then CancelSearchRun() end
    -- Only a dispatched rows-only rerun is one; a direct call never is.
    local rowsOnly = runRowsOnly
    runRowsOnly = false
    searchGen = searchGen + 1
    wipe(SCRATCH.tail)
    wipe(timings)
    timings.text = text
    markAt = WorkClock()
    -- Central guard for the whole caller class: if the incoming text is
    -- the autocomplete-COMPLETED editbox text while a suggestion is live,
    -- search what the user actually typed instead. Callers that pass
    -- editBox:GetText() during a suggestion would otherwise narrow the
    -- results to the suggestion. Accepted suggestions are unaffected
    -- (accepting updates the typed text, so HasAutocomplete is false).
    if text and text ~= "" then
        local guardFrame = Search:GetSearchFrame()
        local guardBox = guardFrame and guardFrame.editBox
        if guardBox and guardBox.HasAutocomplete and guardBox.HasAutocomplete()
           and guardBox.GetTypedText and text == (guardBox:GetText() or "") then
            text = guardBox.GetTypedText() or text
        end
    end
    -- An @tag still being typed shows the tag suggestions, never a search
    -- of its letters: a provider landing mid-tag ran "@alts" as text and
    -- its rows replaced them.
    if text and not Search:GetQuickFilter() and Search:IsQuickFilterSuggestionsActive()
       and text:match("^%s*@" .. Filters.TAG_TEXT .. "*$") then
        Search:UpdateQuickFilterSuggestions()
        return
    end
    -- Suppress re-renders while SelectResult is clearing text/focus
    if Search:IsSelectingResult() then return end
    -- A pending OnTextChanged timer can fire after focus has shifted
    -- away from the editbox (user clicked outside, OR clicked an
    -- inline child widget like a slider that StripAutocomplete then
    -- triggers a SetText on via the focus-loss hook). Just bail:
    -- don't re-render, but also don't hide. The outside-click paths
    -- (GLOBAL_MOUSE_DOWN, OnEditFocusLost) decide whether to actually
    -- hide based on cursor position. Calling HideResults here also
    -- tore down the panel during slider drags, which is exactly what
    -- we want to avoid.
    -- `force` lets internal callers (pin/unpin from the right-click
    -- menu) re-render after the pin popup briefly stole focus.
    if not force and Search:GetSearchFrame() and Search:GetSearchFrame().editBox
        and not Search:GetSearchFrame().editBox:HasFocus() then
        return
    end
    -- Treat whitespace-only as empty (pins show on focus, not on blank spaces)
    if text then text = strtrim(text) end
    -- A rows-only rerun (a chat line) keeps the hovered row's tooltip, and
    -- so does a rerun of the same text (the bags changing under a hovered
    -- recipe row): the redraw draws it again; hidden here, it blinked out
    -- while the search ran (measured 2026-11-17).
    if not rowsOnly and text ~= tipText then Tooltips:ClearResultTooltips() end
    tipText = text
    local quickFilter = self:GetQuickFilter()
    -- A rows page drawn again for the same text and pill stays where it is
    -- scrolled: each late verdict of a ranking threw it back to the top
    -- (2026-12-11). Any other draw forgets it.
    local resultsNow = Search:GetResultsFrame()
    local pageAgain = SCRATCH.pageText == text and SCRATCH.pageFilter == (quickFilter or false)
        and resultsNow ~= nil and resultsNow:IsShown()
    SCRATCH.pageText, SCRATCH.pageFilter = nil, nil
    -- @icons owns the whole dropdown: the icon grid renders instead of the
    -- row pipeline, filtered live by whatever follows the token. The grid
    -- lives in the LoadOnDemand companion; first use pulls it in here.
    if quickFilter and quickFilter.key == "icons" then
        if ns.RequestIconSearch and ns.RequestIconSearch() then
            Results:ShowIconGrid(text or "")
        end
        return
    end
    -- A quicklist's pill shows that list's own rows; typing narrows them.
    if quickFilter and quickFilter.quicklistID then
        if ns.Quicklists then ns.Quicklists:ShowView(quickFilter.quicklistID, text) end
        return
    end
    -- @alts, a character's page, a character's item grid.
    if quickFilter and quickFilter.charView then
        if ns.Characters then ns.Characters:ShowView(quickFilter, text) end
        return
    end
    -- @skillups: the recipes that still give a point (Database/SkillUps.lua).
    if quickFilter and quickFilter.skillUpsView then
        if ns.SkillUps then ns.SkillUps:ShowView(quickFilter, text) end
        return
    end
    -- An item's sources page (Search/ItemSources.lua).
    if quickFilter and quickFilter.sourcesItem then
        if ns.ItemSources then ns.ItemSources:ShowView(quickFilter, text) end
        return
    end
    -- A dungeon's page (Search/InstancePage.lua).
    if quickFilter and quickFilter.instancePage then
        if ns.InstancePage then ns.InstancePage:ShowView(quickFilter, text) end
        return
    end
    -- A recipe's mats page (Search/RecipeMats.lua).
    if quickFilter and quickFilter.recipeMats then
        if ns.RecipeMats then ns.RecipeMats:ShowView(quickFilter, text) end
        return
    end
    -- A quest's rewards page (Search/QuestRewards.lua).
    if quickFilter and quickFilter.questRewards then
        if ns.QuestRewards then ns.QuestRewards:ShowView(quickFilter, text) end
        return
    end
    -- A creature's loot page (Search/CreatureLoot.lua).
    if quickFilter and quickFilter.creatureLoot then
        if ns.CreatureLoot then ns.CreatureLoot:ShowView(quickFilter, text) end
        return
    end
    -- An extension's rows in its order (Search/RowsPage.lua, API.ShowRows).
    if quickFilter and quickFilter.rowsPage then
        if ns.RowsPage then ns.RowsPage:ShowView(quickFilter, text, pageAgain) end
        SCRATCH.pageText, SCRATCH.pageFilter = text, quickFilter
        return
    end
    -- A scope's pages by an @ word ("@feet" on @bis), or one by its own
    -- word there or after the scope's typed plain ("bis neck").
    if quickFilter and quickFilter.pages and ns.ScopePages:ShowView(quickFilter, text or "", pageAgain) then
        SCRATCH.pageText, SCRATCH.pageFilter = text, quickFilter
        return
    end
    if not quickFilter and text and ns.ScopePages:ShowPlain(text, pageAgain) then
        SCRATCH.pageText, SCRATCH.pageFilter = text, false
        return
    end
    -- A vendor's wares page (Search/ItemSources.lua).
    if quickFilter and quickFilter.vendorWares then
        if ns.ItemSources then ns.ItemSources:ShowWaresView(quickFilter, text) end
        return
    end
    -- "copper ore sources": the other words are searched; the item they
    -- name shows its sources under the bar.
    local typedText = text
    local sourcesOf, sourcesNarrow, impliedSources
    if not quickFilter and ns.ItemSources then
        sourcesOf, sourcesNarrow = ns.ItemSources.SourcesQuery(text)
        -- "linen cloth reagent": no sources word, read so by the pass before
        -- this one after the text as typed found nothing (see the end).
        if not sourcesOf and impliedPass then
            sourcesOf, sourcesNarrow = ns.ItemSources.ImpliedTry(text)
            impliedSources = sourcesOf ~= nil
        end
    end
    if sourcesOf then text = sourcesOf end
    -- "wolf 30-35": a level range narrows the list to the rows of those levels.
    local levelLow, levelHigh, levelWord
    if text and ns.LevelRange then
        local rest, low, high, word = ns.LevelRange.Take(text, quickFilter ~= nil)
        -- A sum holding a range ("10 + 30-35") stays the calculator's.
        if low and (quickFilter or not self:EvaluateCalculatorExpression(text)) then
            text, levelLow, levelHigh, levelWord = rest, low, high, word
        end
        if not levelLow then ns.LevelRange.Forget() end
    end
    -- "level 25": the zones and dungeons that fit it (Search/LevelPlaces.lua).
    local placesLevel = not quickFilter and ns.LevelPlaces and ns.LevelPlaces.Query(text)
    if placesLevel then
        ns.LevelPlaces:Show(placesLevel)
        return
    end
    if (not text or text == "") and not quickFilter then
        if ns.Database and ns.Database.CancelDynamicWarmup then
            ns.Database:CancelDynamicWarmup()
        end
        -- Pins stay visible whenever there ARE pins, not only while focused:
        -- they show on bar-open before any typing, and clicking a bar control
        -- (filter or apps button) drops editbox focus and re-runs this path --
        -- which must not then hide the pins the user is looking at. A truly
        -- outside click is handled by the results panel's own click closer.
        local hasFocus = Search:GetSearchFrame() and Search:GetSearchFrame().editBox
            and Search:GetSearchFrame().editBox:HasFocus()
        local hasPins = Results.HasPinnedItems and Results:HasPinnedItems()
        if force or hasFocus or hasPins then
            self:ShowPinnedItems()
        else
            self:HideResults()
        end
        return
    end

    local activeFilters = EasyFind.db.uiSearchFilters
    -- NOT `quickFilter and nil or activeFilters`: `x and nil or y` always
    -- yields y in Lua, which silently fed the filter menu into the engine
    -- under a quick filter and blocked its provider from loading.
    local providerFilters = not quickFilter and activeFilters or nil
    local providerContext = SearchEngine and SearchEngine:BuildContext(text, quickFilter, providerFilters)
    local explicitStatistics = providerContext and SearchEngine
        and SearchEngine.LooksLikeStatistics and SearchEngine:LooksLikeStatistics(providerContext)
    local explicitBosses = providerContext and SearchEngine
        and SearchEngine.LooksLikeBosses and SearchEngine:LooksLikeBosses(providerContext)

    local commandsOff = activeFilters and activeFilters.commands == false
    local commandEntries = (not quickFilter) and (not commandsOff)
        and self:GetSearchBarCommandSuggestionEntries(text)
    if commandEntries then
        FloatPinnedFirst(commandEntries, #commandEntries)
        self:ShowHierarchicalResults(commandEntries)
        return
    end

    wipe(collapsedNodes)
    local calculatorData = (not quickFilter) and self:EvaluateCalculatorExpression(text) or nil
    local calculatorLauncher = (not quickFilter and not calculatorData)
        and self:GetCalculatorLauncherMatch(text) or nil
    -- Inline answers ("gold", "ilvl", "durability"): a live value pinned
    -- above the results, which keep flowing beneath it.
    local answerEntry = (not quickFilter and not calculatorData) and ns.Answers
        and ns.Answers.GetAnswerEntry
        and ns.Answers:GetAnswerEntry(text) or nil
    -- Build skip set from filters so SearchUI avoids scoring/copying filtered categories.
    -- Collection items (mounts/toys/pets/outfits/appearance sets) are
    -- skipped when their own filter is off OR the parent Collections
    -- toggle is off. Loot is independent. Same nil-under-quick-filter
    -- value the engine got: a quick filter ignores the filter menu.
    local filters = providerFilters
    local optionsOff = filters and filters.options == false
    local statisticsOff = filters and filters.statistics == false and not explicitStatistics
    local achHits, achPending
    local skipCategories
    if filters then
        -- Category skip set derives from the shared map so the filter menu,
        -- the providers, and this cascade cannot drift apart.
        if ns.CategoryMap.BuildSkipCategories(filters, SCRATCH.skipCategories,
                explicitStatistics, explicitBosses) then
            skipCategories = SCRATCH.skipCategories
        end
    end
    local results
    if calculatorData or calculatorLauncher then
        results = SCRATCH.calculatorResults
        wipe(results)
    elseif quickFilter and (not text or text == "") then
        -- Quick-filter browse: no query text, so surface the whole category
        -- (e.g. "@outfits" lists every outfit). SearchUI returns nothing for an
        -- empty query, so collect the category's entries directly here.
        SCRATCH.browseResults = SCRATCH.browseResults or {}
        results = SCRATCH.browseResults
        wipe(results)
        local data = ns.Database.uiSearchData
        local ProviderOf = ns.Extensions and ns.Extensions.ProviderOf
        local decorator = quickFilter.decorator
        -- A decorator's sortKey orders its scope's list, the highest first.
        local sortKey = decorator and decorator.sortKey and ns.Extensions.DecoratorSortKey
        for i = 1, #data do
            local d = data[i]
            if self:QuickFilterAllowsData(d, quickFilter) then
                -- A provider's browse says which of its rows an empty scope
                -- lists (the quest log, not every quest); every row without it.
                -- A decorator's scope asks the decorator's browse instead.
                local listed
                if levelLow then
                    -- A range alone: every row of those levels, past what browse lists.
                    listed = ns.LevelRange.Stays(d, levelLow, levelHigh, levelWord)
                elseif decorator and not (quickFilter.joined and quickFilter.categoryLookup[d.category]) then
                    listed = ns.Extensions.DecoratorBrowses(decorator, d)
                else
                    local provider = ProviderOf and ProviderOf(d)
                    local browse = provider and provider.browse
                    listed = not browse or browse(d)
                end
                if listed then
                    results[#results + 1] = { data = d, score = sortKey and sortKey(decorator, d) or 0,
                                              keyed = sortKey and true or nil }
                end
            end
        end
    else
        -- The early providers (housing) are asked before the scan: landed at
        -- once, the scan has their rows; later, their arrival reruns it.
        if providerContext then
            local early = true
            SearchEngine:RequestProviders(providerContext, function(changed)
                if not early then RefreshSearchAfterProviderLoad(changed) end
            end, nil, true)
            early = false
        end
        results = ns.Database:SearchUI(text, skipCategories, quickFilter and quickFilter.categories)
        -- A name looked up in its scope: the provider's own rows lead.
        if quickFilter then ns.Extensions.AddTyped(quickFilter, text, results) end
        -- Achievement rows come from Blizzard's search string API, which
        -- answers through ACHIEVEMENT_SEARCH_UPDATED about a frame later
        -- (12-15 ms measured). Ask before the paint decision so a pending
        -- answer can hold THIS paint: painting without the rows and again
        -- with them merged in re-sorted the list on nearly every keystroke.
        if text ~= "" and ((quickFilter and quickFilter.key == "achievements")
            or (not quickFilter and (not filters or filters.achievements ~= false))) then
            achHits = self:RequestAchievementSearch(text)
            achPending = achHits == nil and self.IsAchievementSearchPending
                and self:IsAchievementSearchPending(text) or false
        end
    end
    Mark("searchUI")
    if providerContext and not calculatorData and not calculatorLauncher then
        -- A provider this query needs (its trigger word, the low-result
        -- fallback) loads through the urgent scheduler budget: what fits
        -- completes inside this call, the rest lands over the next frames
        -- and repaints via RefreshSearchAfterProviderLoad. Painting first
        -- and again on arrival was a visible reshuffle after typing had
        -- stopped ("bran": the toys, then the teleport jumped to the top).
        -- So a load that completed here re-runs the query into THIS paint,
        -- and a load still pending holds the paint back (the previous
        -- results stay up) until the arrival repaints, or the hold times
        -- out and paints what there is.
        local syncPhase, syncChanged = true, false
        SearchEngine:RequestProviders(providerContext, function(changed)
            if syncPhase then
                if changed then syncChanged = true end
            else
                RefreshSearchAfterProviderLoad(changed)
            end
        end, #results)
        syncPhase = false
        if syncChanged then
            results = ns.Database:SearchUI(text, skipCategories, quickFilter and quickFilter.categories)
            if quickFilter then ns.Extensions.AddTyped(quickFilter, text, results) end
            timings.searchedAgain = true
        end
        Mark("providers")
        -- Never held for the first-focus warm chain: on a fresh install
        -- with cold caches that chain runs for seconds, and holding every
        -- keystroke behind it made the search feel a second late (zip test,
        -- 2026-09-05). A load the query itself triggered is held for a
        -- quarter second at most; a pending achievement answer for the
        -- two-frame cap (its event repaints well inside one).
        local held
        held, achHits = self:HoldThisPaint(text, achPending, achHits)
        if held then return end
    end

    -- Inject user-defined alias hits at the front. Aliases bypass
    -- bucket filters so a saved shortcut is always reachable, even if
    -- the user has the underlying category turned off in the filter
    -- menu. A target that ALSO matched naturally is still injected (the
    -- alias must promote it to the top, not leave it at its natural
    -- rank; skipping here was GitHub #20) and its natural duplicate is
    -- dropped when `combined` is built, keyed by data identity in
    -- SCRATCH.aliasSeen, which must stay populated until then.
    wipe(SCRATCH.aliasSeen)
    SCRATCH.aliasSeenKeys = SCRATCH.aliasSeenKeys or {}
    wipe(SCRATCH.aliasSeenKeys)
    -- A promoted row (alias or learned pick) is remembered by object AND
    -- by row key: a pick resolved through the key index or a snapshot can
    -- be a different table than the natural row for the same thing, and
    -- identity alone then let the natural copy through (the pick at the
    -- top and the row again in its place, zip test 2026-09-05).
    local function MarkPromoted(promoted, data)
        promoted[data] = true
        local key = ns.Aliases and ns.Aliases.GetEntryKey and ns.Aliases:GetEntryKey(data)
        if key then SCRATCH.aliasSeenKeys[key] = true end
    end
    local function IsPromoted(promoted, data)
        if promoted[data] then return true end
        if next(SCRATCH.aliasSeenKeys) == nil then return false end
        local key = ns.Aliases and ns.Aliases.GetEntryKey and ns.Aliases:GetEntryKey(data)
        return key and SCRATCH.aliasSeenKeys[key] or false
    end
    -- The map pass first: a category boost below reads its rows instead
    -- of running a pass of its own. A decorator's scope keeps the map
    -- rows it takes (creatures, places).
    local mapResults
    if not calculatorData and not calculatorLauncher and ns.MapSearch and ns.MapSearch.SearchForUI
       and ((quickFilter and (quickFilter.key == "map" or quickFilter.decorator))
            or (not quickFilter and filters and filters.map ~= false)) then
        mapResults = MapPass(text, rowsOnly, levelLow, levelHigh)
    end
    Mark("map")
    local mapPass = ns.MapSearchSearch and ns.MapSearchSearch.uiSearchCount
    wipe(SCRATCH.mapBoostSeen)
    wipe(SCRATCH.catalogBoostSeen)
    local seenMapRows = SCRATCH.mapBoostSeen
    -- Catalog rows are rebuilt per query (never shared tables), so identity
    -- dedupe in aliasSeen cannot catch them; promoted catalog picks register
    -- their itemID here and the natural ItemSearch hit is skipped.
    local seenCatalogItems = SCRATCH.catalogBoostSeen
    if ns.Aliases then
        local aliasMatches = ns.Aliases:GetMatches(slower(text))
        if aliasMatches then
            local promoted = SCRATCH.aliasSeen
            for i = #aliasMatches, 1, -1 do
                local hit = aliasMatches[i]
                local data = hit.data
                -- Stride of 10 leaves room for a category alias to expand
                -- into several rows that stay together, in order, inside
                -- this alias's slot of the band.
                local aliasScore = ALIAS_SCORE_BASE - i * 10
                if data and data.mapCategoryAlias then
                    -- Expand to the nearest rows of the category. The rows
                    -- are pooled by the map search, so inject copies.
                    local catRows = ns.MapSearch and ns.MapSearch.GetCategoryResultsForUI
                        and ns.MapSearch:GetCategoryResultsForUI(data.mapCategoryAlias, 3, nil, nil, text)
                    if catRows then
                        for j = #catRows, 1, -1 do
                            local wrapped = {}
                            for k, v in pairs(catRows[j]) do wrapped[k] = v end
                            wrapped.query = (hit.alias and hit.alias.text) or text
                            MapRow.OnTop(results, seenMapRows, wrapped, aliasScore - j)
                        end
                    end
                elseif data and data.mapSearchResult then
                    local wrapped = {}
                    for k, v in pairs(data) do wrapped[k] = v end
                    wrapped.query = (hit.alias and hit.alias.text) or text
                    MapRow.OnTop(results, seenMapRows, wrapped, aliasScore)
                elseif data and not IsPromoted(promoted, data) then
                    MarkPromoted(promoted, data)
                    if data.catalogItem and data.itemID then
                        seenCatalogItems[data.itemID] = true
                    end
                    tinsert(results, 1, { data = data, score = aliasScore, isAlias = true })
                end
            end
        end
    end

    -- Default local-category boost (GitHub #21): a query that IS a category
    -- keyword ("flight", "fm", "delve") surfaces that category with your
    -- current zone's results first, no setup. Always on for category words
    -- (the ambiguous-word exclusions in KEYWORD_TO_CATEGORY are the hijack
    -- guard); the flyout scope decides breadth: "all" pins up to 3 rows,
    -- zone-local first, above the normal world list; "local" injects only
    -- the current zone's rows and suppresses the category's other-zone rows
    -- from the list below (a deliberate "just what's around me" mode).
    -- Skipped under a quick filter, when the map bucket is off, or for
    -- calculator queries; rows an alias already injected are not repeated.
    local suppressMapCategory
    SCRATCH.standKind = nil
    if not quickFilter
       and (not filters or filters.map ~= false)
       and not calculatorData and not calculatorLauncher then
        local boostCat = ns.MapSearchData and ns.MapSearchData.KEYWORD_TO_CATEGORY
            and ns.MapSearchData.KEYWORD_TO_CATEGORY[slower(text)]
        SCRATCH.standKind = boostCat or nil
        local localScope = boostCat and ns.MapSearch and ns.MapSearch.ZoneOnlyForCategory(boostCat) or false
        local catRows = boostCat and ns.MapSearch and ns.MapSearch.GetCategoryResultsForUI
            and ns.MapSearch:GetCategoryResultsForUI(boostCat, localScope and 8 or 3, true, localScope, text)
        if localScope then
            suppressMapCategory = boostCat
        end
        if catRows then
            -- The band lifts rows and never lowers one: a boosted row whose
            -- name is the word itself keeps its natural score (Bank, 1000),
            -- or the catalog's "bank voucher" (500) would sit above it.
            local natural = wipe(SCRATCH.mapNaturalScore)
            for ri = 1, mapResults and #mapResults or 0 do
                local r = mapResults[ri]
                if r.data then natural[MapRow.Key(r.data)] = r.score or 0 end
            end
            for j = #catRows, 1, -1 do
                local src = catRows[j]
                local rowKey = MapRow.Key(src)
                if not seenMapRows[rowKey] then
                    seenMapRows[rowKey] = true
                    local wrapped = {}
                    for k, v in pairs(src) do wrapped[k] = v end
                    local score = CATEGORY_ROW_SCORE - j
                    local own = natural[rowKey]
                    if own and own > score then score = own end
                    tinsert(results, 1, { data = wrapped, score = score, isAlias = true })
                end
            end
        end
    end

    -- Learned pick: the result chosen the last time this exact query was
    -- typed boosts to the top, one band below aliases. Rides the same
    -- promotion/dedupe machinery, so an alias to the same row wins and the
    -- natural duplicate drops at the combined build. A learned MAP row
    -- registers in seenMapRows (2.4.2 machinery, newer than this feature's
    -- base) so the pooled natural copy is deduped like any other boost.
    if ns.Learned then
        local learned, olderPicks = ns.Learned:GetBoost(slower(text))
        -- A remembered pick obeys the filter menu like any natural hit: a
        -- category the user has unchecked (or the General Catalog, for a
        -- catalog item) stays hidden however often it was picked, and a
        -- quick filter admits only what it admits.
        local function LearnedAllowed(e)
            if not e then return false end
            if quickFilter and not self:QuickFilterAllowsData(e, quickFilter) then return false end
            if skipCategories and e.category and skipCategories[e.category] then return false end
            if e.catalogItem and filters
               and ns.CategoryMap.IsProviderFilterOff(filters, "catalog") then
                return false
            end
            return true
        end
        if learned then
            local promoted = SCRATCH.aliasSeen
            -- The query's other remembered picks sit right under the
            -- first-ranked one, in frecency order (how often and how
            -- recently each was chosen); inserted first so the lead lands
            -- above them.
            if olderPicks and not learned.mapSearchResult then
                for i = #olderPicks, 1, -1 do
                    local e = olderPicks[i]
                    if not e.mapSearchResult and LearnedAllowed(e) and not IsPromoted(promoted, e) then
                        MarkPromoted(promoted, e)
                        if e.catalogItem and e.itemID then seenCatalogItems[e.itemID] = true end
                        tinsert(results, 1, { data = e, score = LEARNED_SCORE - i, isAlias = true })
                    end
                end
            end
            if learned.mapSearchResult then
                -- Picked for a kind of place (inn, repair): the nearest of
                -- its kind among this search's map rows, not the one picked
                -- somewhere else; none of it here, no boost.
                local src
                if ns.MapSearch.IsKindQuery and ns.MapSearch:IsKindQuery(text) then
                    local best = math.huge
                    for ri = 1, mapResults and #mapResults or 0 do
                        local d = mapResults[ri].data
                        if d and (d.category == learned.category or (d.standsFor and d.standsFor[learned.category])) then
                            local near = d.mapNear or math.huge
                            if not src or near < best then src, best = d, near end
                        end
                    end
                else
                    src = MapRow.SamePlace(learned, mapResults) or learned
                end
                if src then
                    local wrapped = {}
                    for k, v in pairs(src) do wrapped[k] = v end
                    -- The nearest of a kind is the category word's row too:
                    -- that row is lifted and stands for the pick.
                    local r = MapRow.OnTop(results, seenMapRows, wrapped, LEARNED_SCORE)
                    r.data.query = text
                    -- The pick it stands for, for Forget this pick.
                    r.data.learnedFrom = learned
                end
            elseif LearnedAllowed(learned) and not IsPromoted(promoted, learned) then
                MarkPromoted(promoted, learned)
                if learned.catalogItem and learned.itemID then
                    seenCatalogItems[learned.itemID] = true
                end
                tinsert(results, 1, { data = learned, score = LEARNED_SCORE, isAlias = true })
            end
        end
    end

    -- Feature-owned query: typing toward "Snippets" ITSELF (the query is
    -- a prefix of the feature's name) orders the feature rows first --
    -- the Snippets menu, then Create snippet -- above any learned
    -- individual snippet, which otherwise sits oddly on top of its own
    -- feature's front door. A snippet searched by its OWN name or keyword
    -- takes no part in this: the override only ever touches the two
    -- feature rows, and only for feature-name queries.
    do
        local q = slower(text)
        local featureName = slower(ns.L and ns.L["FILTER_SNIPPETS"] or "snippets")
        if #q >= 3 and (featureName:sub(1, #q) == q or ("snippets"):sub(1, #q) == q) then
            for ri = 1, #results do
                local d = results[ri].data
                if d and d.snippetsLauncher then
                    results[ri].score = LEARNED_SCORE + 2
                elseif d and d.createRow and d.category == "Snippet" then
                    results[ri].score = LEARNED_SCORE + 1
                end
            end
        end
    end

    if quickFilter then
        wipe(SCRATCH.quickFilterResults)
        local filtered = SCRATCH.quickFilterResults
        local fi = 0
        for ri = 1, #results do
            local r = results[ri]
            if r and self:QuickFilterAllowsData(r.data, quickFilter) then
                fi = fi + 1
                filtered[fi] = r
            end
        end
        for i = fi + 1, #filtered do filtered[i] = nil end
        results = filtered
    end

    -- Bucket-aware Search filter: drop Search entries whose bucket
    -- (abilities / achievements / currencies / reputations / bags /
    -- options) is unchecked. Base Search entries have no bucket and are
    -- always searchable. Options is a parent toggle: when off, both
    -- gameOptions and addonOptions buckets are treated as off.
    -- abilityHidePassives also drops isPassive ability rows here so
    -- the filter applies regardless of which bucket is on.
    local hidePassives = EasyFind.db.abilityHidePassives
    local hideAchievementHeaders = EasyFind.db.hideAchievementHeaders
    local hideGuildAchievements = EasyFind.db.hideGuildAchievements
    local macroGeneralOff = EasyFind.db.macroFilterGeneral == false
    local macroCharOff = EasyFind.db.macroFilterChar == false
    local bossDungeonOff = EasyFind.db.bossFilterDungeon == false
    local bossRaidOff = EasyFind.db.bossFilterRaid == false
    local hideJunk = EasyFind.db.bagHideJunk == true
    local upgradesOnly = EasyFind.db.lootUpgradesOnly == true and ns.Caps.itemLevel and ns.LootUpgrade ~= nil
    if upgradesOnly then ns.LootUpgrade.Begin() end
    -- Statistics carry a live value, so this is filtered HERE rather than at
    -- populate: the populate path also writes the persisted statistic cache,
    -- and filtering there would bake the choice into the cache and force a
    -- re-scan on every change. Query-time also keeps it honest as values
    -- change during play. "all" costs nothing -- the gate below stays off.
    local statMode = EasyFind.db.statisticFilterMode
    if statMode == "all" then statMode = nil end
    local specRowsOff = EasyFind.db.talentShowSpecs == false
    local loadoutRowsOff = EasyFind.db.talentShowLoadouts == false
    local commandNativeOff = EasyFind.db.commandShowNative == false
    local commandCustomOff = EasyFind.db.commandShowCustom == false
    -- The switches under AddOn Options: a settings row carries its addon.
    local addonFilters = EasyFind.db.addonOptionsFilters
    local anyAddonOff = addonFilters ~= nil and next(addonFilters) ~= nil
    -- The Skills flyout's switches: a skill row carries its heading.
    local skillSwitches = EasyFind.db.skillFilters
    local anySkillOff = type(skillSwitches) == "table" and next(skillSwitches) ~= nil
    local bossesFilterOff = filters and filters.bosses == false and not explicitBosses
    local statisticsFilterOff = filters and filters.statistics == false and not explicitStatistics
    if filters and (filters.abilities == false or bossesFilterOff
                    or filters.achievements == false or statisticsFilterOff
                    or filters.currencies == false or filters.reputations == false
                    or filters.bags == false or filters.bank == false
                    or filters.macros == false
                    or filters.options == false
                    or filters.gameOptions == false or filters.addonOptions == false
                    or filters.titles == false or filters.gearSets == false
                    or filters.skills == false
                    or filters.talents == false or filters.commands == false
                    or hidePassives or hideAchievementHeaders or hideGuildAchievements
                    or macroGeneralOff or macroCharOff or bossDungeonOff or bossRaidOff
                    or hideJunk or upgradesOnly or commandNativeOff or commandCustomOff
                    or statMode or specRowsOff or loadoutRowsOff or anyAddonOff or anySkillOff) then
        wipe(SCRATCH.filteredResults)
        local filtered = SCRATCH.filteredResults
        local fi = 0
        for ri = 1, #results do
            local r = results[ri]
            if r.isAlias then
                fi = fi + 1
                filtered[fi] = r
            else
                local d = r.data
                -- Read once: on a packed row every field read is a call.
                local cat = d and d.category
                local bucket = Filters.GetUIBucket(d)
                local bucketOff = bucket and filters[bucket] == false
                if (explicitStatistics and bucket == "statistics")
                   or (explicitBosses and bucket == "bosses") then
                    bucketOff = false
                end
                local parentOff = optionsOff
                    and (bucket == "gameOptions" or bucket == "addonOptions")
                local passiveOff = hidePassives and cat == "Ability" and d.isPassive
                local headerOff = hideAchievementHeaders and cat == "Achievement Category"
                local guildAchievementOff = hideGuildAchievements and self:IsGuildAchievementData(d)
                local macroTypeOff = cat == "Macro"
                    and ((d.macroIsChar and macroCharOff) or (not d.macroIsChar and macroGeneralOff))
                local bossTypeOff = cat == "Boss"
                    and ((d.isRaidBoss and bossRaidOff) or (not d.isRaidBoss and bossDungeonOff))
                local junkOff = hideJunk and cat == "Bag" and d.quality == 0
                local upgradeOff = upgradesOnly and cat == "Loot" and not ns.LootUpgrade.Is(d)
                local statOff = false
                if statMode and d and d.statisticID then
                    local _, hasValue = ns.GetStatisticValue(d.statisticID)
                    statOff = (statMode == "recorded") ~= hasValue
                end
                local talentSwapOff = d and ((specRowsOff and d.specSetIndex)
                    or (loadoutRowsOff and d.loadoutConfigID))
                local commandTypeOff = cat == "Command"
                    and ((d.isNativeCommand and commandNativeOff) or (not d.isNativeCommand and commandCustomOff))
                local addonOff = anyAddonOff and d and d.addon ~= nil and addonFilters["addon:" .. d.addon] == false
                local skillOff = anySkillOff and d and d.skillHeader ~= nil and skillSwitches[d.skillHeader] == false
                if not passiveOff and not headerOff and not guildAchievementOff
                   and not macroTypeOff and not bossTypeOff and not junkOff and not upgradeOff
                   and not commandTypeOff and not statOff and not talentSwapOff and not addonOff and not skillOff
                   and (not bucket or (not bucketOff and not parentOff)) then
                    fi = fi + 1
                    filtered[fi] = r
                end
            end
        end
        for i = fi + 1, #filtered do filtered[i] = nil end
        results = filtered
    end

    -- A character's fact (Search/Characters.lua) shows for its own word
    -- ("gold", "played"), never for the name alone: the name finds the
    -- character's own row.
    local anyFact = false
    for ri = 1, #results do
        local d = results[ri].data
        if d and d.factWords then
            anyFact = true
            break
        end
    end
    if anyFact then
        local asked = SCRATCH.factAsked
        wipe(asked)
        for _, word in ipairs(SearchText.NormalizeAndTokenize(text)) do asked[word] = true end
        wipe(SCRATCH.factResults)
        local kept, fi = SCRATCH.factResults, 0
        for ri = 1, #results do
            local r = results[ri]
            local words = r.data and r.data.factWords
            local show = not words
            for wi = 1, words and #words or 0 do
                if asked[words[wi]] then
                    show = true
                    break
                end
            end
            if show then
                fi = fi + 1
                kept[fi] = r
            end
        end
        results = kept
    end

    -- Currency filter mode: kept in DB so it can drive bidirectional
    -- sync with the in-game CurrencyFrame's filter dropdown later, but
    -- we deliberately don't prune our own search results here. The
    -- in-game tab shows every currency the character has discovered
    -- (zero-quantity warband-transferable ones included), and an
    -- earlier per-cache `isAccountTransferable` check was hiding some
    -- of those because the flag's truthiness varied across builds.
    -- Showing everything keeps search at least as inclusive as the
    -- in-game tab regardless of what mode is selected.

    -- A boost that ran a pass of its own rewrote the pooled map rows.
    if mapResults and ns.MapSearchSearch.uiSearchCount ~= mapPass then
        Mark("rows")
        mapResults = ns.MapSearch:SearchForUI(text, nil, levelLow, levelHigh)
        MapPassRedone(mapResults)
        Mark("mapAgain")
    end

    wipe(flatCombined)
    local combined = flatCombined
    if calculatorData then
        -- Math row at the top; launcher row sits beneath it so the user
        -- can open the popup with the current expression. Two distinct
        -- scores so the math row always sorts above (math.huge - 1 is
        -- still math.huge in IEEE doubles, so use a finite huge instead).
        combined[#combined + 1] = { data = calculatorData, score = math.huge }
        combined[#combined + 1] = { data = ns.Calculator._calculator.LAUNCHER, score = 1e308 }
    elseif calculatorLauncher then
        combined[#combined + 1] = { data = calculatorLauncher, score = math.huge }
    end
    if answerEntry then
        combined[#combined + 1] = { data = answerEntry, score = math.huge }
    end
    -- Skip the natural copy of any alias-promoted row (see the alias
    -- injection above); the isAlias wrapper at the front is the one shown.
    local promoted = SCRATCH.aliasSeen
    for ri = 1, #results do
        local r = results[ri]
        local d = r.data
        if r.isAlias or not IsPromoted(promoted, d) then
            combined[#combined + 1] = r
            local itemID = d and d.itemID
            -- A row acting as the item's (sources on a click) stands in for
            -- it; the player's own bag row does not (use, bags, drag), so
            -- a stand-in, when there is one too, is the one kept.
            if itemID and ITEM_ROW_CATEGORY[d.category] then
                local seen = seenCatalogItems[itemID]
                if not seen or (seen ~= true and seen.data.category == "Bag" and not seen.data.storedRemote) then
                    seenCatalogItems[itemID] = r
                end
            end
        end
    end
    if mapResults then
        -- Skip POIs a boost already put on top (alias or local-category);
        -- the same place twice in one list reads as a bug. In "this zone
        -- only" scope, also drop the boosted category's rows from other
        -- zones: the injection above holds the complete local set, so
        -- anything of that category left here is by definition elsewhere.
        local boostedMapRows = SCRATCH.mapBoostSeen
        local anyBoosted = next(boostedMapRows) ~= nil
        local decorated = quickFilter and quickFilter.decorator and quickFilter
        for ri = 1, #mapResults do
            local r = mapResults[ri]
            if not (r.data and ((anyBoosted and boostedMapRows[MapRow.Key(r.data)])
                    or (suppressMapCategory and r.data.category == suppressMapCategory)
                    or (decorated and not self:QuickFilterAllowsData(r.data, decorated)))) then
                combined[#combined + 1] = r
            end
        end
    end
    -- Catalog items: the full game item DB (Search/ItemSearch.lua scans the
    -- packed blob). Appended BEFORE the sort/cap so they compete for the
    -- TOP_N slots by the same ScoreName relevance rather than flooding past
    -- it. Gated on the General Catalog sub-filter (@gen, or its @items
    -- umbrella parent); IsProviderFilterOff walks the items-parent cascade
    -- so unchecking Items hides all three overlays. English-primary; display
    -- name and icon resolve live at render.
    if not calculatorData and not calculatorLauncher and (text ~= "" or levelLow) and ns.ItemSearch
       and ns.Database and ns.Database.ScoreTransientName
       and ((quickFilter and (quickFilter.key == "items" or quickFilter.key == "catalog"))
            or (not quickFilter and (not filters
                 or not ns.CategoryMap.IsProviderFilterOff(filters, "catalog")))) then
        Mark("rows")
        -- "item linen cloth": the catalog scans the cut query, a match
        -- of it one under the same match of the whole query.
        local cut = Steer and Steer.Strip(text, "Item")
        -- "sword 30-35": picked inside the scan, whose best few of every
        -- level would hold none. "@items 30-35": the range's own list.
        local itemHits
        if text ~= "" then
            itemHits = ns.ItemSearch:Search(cut or text, ScoreCatalogName, levelLow, levelHigh, levelWord)
        else
            itemHits = ns.ItemSearch:Levels(levelLow, levelHigh)
        end
        Mark("catalog")
        if itemHits then
            for ii = 1, #itemHits do
                local hit = itemHits[ii]
                local hitData = hit.data
                -- "sword 30-35": Broadsword over the vendors of swords.
                if levelLow then hit.score = ns.LevelRange.NameScore(hit.score) end
                if cut then hit.score = hit.score - 1 end
                local twin = hitData and hitData.itemID and seenCatalogItems[hitData.itemID]
                if twin ~= true and twin and levelLow and twin.data.reqLevel == nil then
                    -- The row standing for the item asks for the item's level.
                    twin.data.reqLevel = hitData.reqLevel
                end
                if twin ~= true and twin and (twin.score or 0) < hit.score then
                    -- The row standing for the item ranks as the catalog would.
                    twin.score = hit.score
                end
                -- Beside the player's own bag row the item row shows too: what
                -- you do with one in your bags is not what you do with the item
                -- ("they should have separate rows", 2026-12-09).
                if not twin or (twin ~= true and twin.data.category == "Bag" and not twin.data.storedRemote) then
                    combined[#combined + 1] = hit
                end
            end
        end
    end

    -- Extension launcher rows (GitHub #22): typing an extension's name or
    -- one of its words offers the row that opens it. Scored into the band
    -- above natural matches but below aliases and learned picks.
    if not quickFilter and not calculatorData and not calculatorLauncher and ns.Extensions then
        local launchers = ns.Extensions.LauncherMatches(text, wipe(SCRATCH.launchers))
        local lowerText = slower(text)
        for li = 1, #launchers do
            local launcher = launchers[li]
            local byName = launcher.nameLower and ns.Extensions.StartsWord(launcher.nameLower, lowerText)
            combined[#combined + 1] = { data = launcher, score = byName and LAUNCHER_NAME_SCORE or LAUNCHER_WORD_SCORE }
        end
    end
    -- "settings", "gps settings": the row opening EasyFind's window or that
    -- extension's page, in the launchers' name band.
    if not quickFilter and not calculatorData and not calculatorLauncher and ns.SettingsRows then
        local openers = ns.SettingsRows.OpenerMatches(text, wipe(SCRATCH.settingOpeners))
        for oi = 1, #openers do combined[#combined + 1] = { data = openers[oi], score = LAUNCHER_NAME_SCORE } end
    end
    -- Under @notes a query that is no note's title offers to make one so
    -- titled, last in the list.
    if quickFilter and quickFilter.key == "notes" and typedText ~= "" and ns.Notes and ns.Notes.NewFromSearch then
        local lower = slower(typedText)
        local titled = false
        for ri = 1, #combined do
            local d = combined[ri].data
            if d and d.noteID and d.nameLower == lower then titled = true break end
        end
        if not titled then
            local title = typedText
            combined[#combined + 1] = { score = 1, data = {
                name = Utils.sformat(ns.L["NOTES_ROW_NEW_FMT"], title), category = "Notes",
                searchCommandDesc = ns.L["NOTES_ROW_NEW_SUB"], icon = ns.NOTES_ICON_TEX,
                createRow = true, noPin = true, noLearn = true,
                nativeRun = function() ns.Notes.NewFromSearch(title) end,
            } }
        end
    end
    -- The client's achievement hits, ranked by name with the rest before the cap.
    if achHits then
        if ns.Database and ns.Database.ScoreName then
            local lowerQ = slower(text)
            local qLen = #lowerQ
            -- Name hits only (the index also matches descriptions); the cache
            -- can predate the stats data, so statistics are checked again.
            for ai = 1, #achHits do
                local entry = achHits[ai]
                local score = ns.Database:ScoreName(entry.nameLower, lowerQ, qLen)
                if score and score > 0
                   and not IsPromoted(SCRATCH.aliasSeen, entry)
                   and not (hideGuildAchievements and self:IsGuildAchievementData(entry))
                   and not (statisticsOff and entry.achievementID
                            and ns.Database:IsStatisticAchievement(entry.achievementID)) then
                    combined[#combined + 1] = { data = entry, score = score }
                end
            end
        end
    end

    -- The catalog off and under three item rows: the offer to turn it on, last.
    if not quickFilter and not calculatorData and not calculatorLauncher and #text >= 3
       and ns.Caps.itemCatalog and filters and ns.CategoryMap.IsProviderFilterOff(filters, "catalog") then
        local itemRows = 0
        for ri = 1, #combined do
            local d = combined[ri].data
            if d and ITEM_CATEGORIES[d.category] then itemRows = itemRows + 1 end
        end
        if itemRows < 3 then combined[#combined + 1] = { score = 1, data = CatalogOffRow() } end
    end
    if mapResults and not quickFilter and not levelLow then
        local kindEntry = MapRow.KindEntry(combined, text, filters)
        if kindEntry then combined[#combined + 1] = kindEntry end
    end
    if levelLow then ns.LevelRange.Keep(combined, levelLow, levelHigh, levelWord) end
    MapRow.DropStoodInFor(combined)

    Mark("joins")
    -- Hard cap on visible results: the scoring step already ranks by
    -- relevance; everything past the cap is noise. Pinned items are not in
    -- this set. The top 15 come from a bounded insertion (a full sort of
    -- hundreds of rows cost up to half a millisecond a keystroke). Every
    -- source has joined by now (map rows, catalog items, launchers): rows
    -- blacklisted or unresolvable on this client are skipped as they would
    -- enter, freeing their slot, so those checks run on few rows.
    -- @map: the map tab's This Zone and Across the World parts, one list.
    local mapSplit = quickFilter and quickFilter.key == "map" and ns.MapSearch and ns.MapSearch.SplitUIRowsByZone
    SCRATCH.clipGroups = quickFilter ~= nil and quickFilter.key == "clipboard"
    -- A repaint of the same query lays the whole list at once and keeps
    -- the view where it was. Another level range is another query: the
    -- text left once the range is taken is the same.
    local resultsFrame = Search:GetResultsFrame()
    local repaint = text == lastPaintText and quickFilter == lastPaintFilter
        and resultsFrame ~= nil and resultsFrame:IsShown()
        and levelLow == SCRATCH.paintLow and levelHigh == SCRATCH.paintHigh
    local TOP_N = mapSplit and #combined or 15
    SCRATCH.nearGen = (SCRATCH.nearGen or 0) + 1
    MarkSettingsRepeats(combined)
    local kept = 0
    local blacklist = ns.Blacklist and ns.Blacklist:HasAny() and ns.Blacklist
    -- The rows the head leaves out wait in the tail, sorted a frame later.
    local tail = SCRATCH.tail
    for ri = 1, #combined do
        local entry = combined[ri]
        local d = entry.data
        if kept < TOP_N or FlatNameLess(entry, topBuf[kept]) then
            if not (d and d.catalogItem and ns.ItemSearch
                    and not ns.ItemSearch:IsResolvable(d.itemID))
               and not (blacklist and blacklist:Contains(d)) then
                local displaced = kept == TOP_N and topBuf[kept] or nil
                local at = kept < TOP_N and kept + 1 or kept
                while at > 1 and FlatNameLess(entry, topBuf[at - 1]) do
                    topBuf[at] = topBuf[at - 1]
                    at = at - 1
                end
                topBuf[at] = entry
                if kept < TOP_N then kept = kept + 1 end
                if displaced then tail[#tail + 1] = displaced end
            end
        else
            tail[#tail + 1] = entry
        end
    end
    for ri = 1, kept do combined[ri] = topBuf[ri] end
    for ri = #combined, kept + 1, -1 do combined[ri] = nil end
    wipe(topBuf)

    local sourcesItem = sourcesOf and ns.ItemSources.PickItem(combined, sourcesOf, impliedSources)
    if sourcesItem and ns.ItemSources:ShowTyped(sourcesItem, sourcesNarrow, impliedSources) then
        lastPaintText, lastPaintFilter = nil, nil
        Mark("render")
        return
    end
    -- Nothing as typed: read as an item and words that narrow its sources
    -- ("linen cloth reagent", "ek linen cloth"), each way a pass of its
    -- own, taken only when it names an item exactly. None does: nothing,
    -- as the text as typed found.
    local readAgain
    if impliedSources then
        readAgain = ns.ItemSources.ImpliedAfterMiss(typedText)
        if not readAgain then
            -- The item's words are not the text in the bar: no rows,
            -- nothing remembered as painted.
            wipe(tail)
            TrimFlatEntries(0)
            self:ShowHierarchicalResults(flatEntries)
            lastPaintText, lastPaintFilter = nil, nil
            Mark("render")
            return
        end
    elseif #combined == 0 and typedText and not quickFilter and not sourcesOf and not calculatorData
           and not calculatorLauncher and not answerEntry and ns.ItemSources then
        readAgain = ns.ItemSources.ImpliedFirst(typedText)
    end
    -- The next pass, inside this run: no other search is started.
    if readAgain then
        SCRATCH.impliedNext = true
        return self:OnSearchTextChangedNow(typedText, force)
    end

    if mapSplit then ns.MapSearch:SplitUIRowsByZone(combined) end

    local n, lastGroup = 0, nil
    for ri = 1, #combined do
        local d = combined[ri] and combined[ri].data
        if d then
            n, lastGroup = AppendFlat(d, n, lastGroup, mapSplit, (not d.noPin and IsUIItemPinned(d)) and true or false)
        end
    end
    if repaint and #tail > 0 then n, lastGroup = AppendTailRows(n, lastGroup, mapSplit) end
    TrimFlatEntries(n)

    FloatPinnedFirst(flatEntries, n)
    Mark("combine")

    self:ShowHierarchicalResults(flatEntries, repaint)
    lastPaintText, lastPaintFilter = text, quickFilter
    SCRATCH.paintLow, SCRATCH.paintHigh = levelLow, levelHigh
    Mark("render")
    if #tail > 0 then
        tailGen, tailLastGroup, tailMapSplit = searchGen, lastGroup, mapSplit
        if Utils.SliceYield() then AppendTail() else tailFrame:Show() end
    end
end
