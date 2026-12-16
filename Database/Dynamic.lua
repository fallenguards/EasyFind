local _, ns = ...

local Database = ns.Database
local Utils = ns.Utils
local L = ns.L

-- Wall-clock cap for run-now provider steps when a live query waits.
-- Larger than the pump's idle budget (results are being watched for), but
-- bounded PER FRAME: one keystroke can request ~10 providers, each calling
-- RunDynamicProvider, so a per-call budget still stacked 10 jobs into one
-- 300-500ms frame (bench-measured). GetTime() is constant within a frame,
-- which makes it the frame stamp for the shared spend accumulator.
local URGENT_STEP_BUDGET = 0.008
local GetTime = GetTime
local dps = rawget(_G, "debugprofilestop")
local urgentFrameStamp, urgentSpentThisFrame = -1, 0

local function UrgentBudgetLeft()
    local now = GetTime and GetTime() or 0
    if now ~= urgentFrameStamp then
        urgentFrameStamp = now
        urgentSpentThisFrame = 0
    end
    return URGENT_STEP_BUDGET - urgentSpentThisFrame
end

local function AddUrgentSpend(seconds)
    urgentSpentThisFrame = urgentSpentThisFrame + (seconds or 0)
end

if not Database then return end

-- Scheduler is loaded earlier in the .toc. ns.Scheduler is the singleton
-- used by the addon at runtime. Tests can pre-populate ns.Scheduler with
-- a per-test instance before loading this file to assert deterministic
-- behavior via scheduler:Step.
local function getScheduler()
    return ns.Scheduler
end

-- eager = true providers are small enough to load up front (on search focus)
-- so they are searchable by name without the user first typing a category
-- keyword. Heavy providers (mounts/abilities/loot/appearances/...) stay lazy:
-- loading them would bloat the full-scan set and slow every keystroke, so they
-- load on query intent (a trigger word or quick filter) instead.
-- Categories come from the shared map (Shared/CategoryMap.lua) keyed by
-- provider key, so a renamed category cannot silently detach a provider
-- from the filter menu or the query skip set.
local providerCategory = ns.CategoryMap.ProviderCategory
local dynamicProviders = {
    { key = "currencies", category = providerCategory["currencies"],             fn = "PopulateDynamicCurrencies", eager = true },
    { key = "reputations", category = providerCategory["reputations"],           fn = "PopulateDynamicReputations", eager = true },
    { key = "achievements", category = providerCategory["achievements"], fn = "PopulateDynamicAchievements" },
    { key = "statistics", category = providerCategory["statistics"],            fn = "PopulateDynamicStatistics", asyncFn = "PopulateDynamicStatisticsAsync" },
    { key = "charRows", category = providerCategory["charRows"],     fn = "PopulateDynamicCharRows", eager = true },
    { key = "charPlayed", category = providerCategory["charPlayed"], fn = "PopulateDynamicCharPlayed", eager = true },
    { key = "charSeen", category = providerCategory["charSeen"],     fn = "PopulateDynamicCharSeen", eager = true },
    { key = "charGold", category = providerCategory["charGold"],     fn = "PopulateDynamicCharGold", eager = true },
    { key = "charLevel", category = providerCategory["charLevel"],   fn = "PopulateDynamicCharLevel", eager = true },
    { key = "charRested", category = providerCategory["charRested"], fn = "PopulateDynamicCharRested", eager = true },
    { key = "charWorth", category = providerCategory["charWorth"],   fn = "PopulateDynamicCharWorth" },
    { key = "mounts", category = providerCategory["mounts"],          fn = "PopulateDynamicMounts", asyncFn = "PopulateDynamicMountsAsync", keepOnTrim = true },
    { key = "toys", category = providerCategory["toys"],            fn = "PopulateDynamicToys" },
    -- first: while a query waits on it, its slices come before the other
    -- background work's (Utils.RunSliced).
    { key = "housing", category = providerCategory["housing"],      asyncFn = "PopulateDynamicHousingAsync", first = true },
    { key = "pets", category = providerCategory["pets"],            fn = "PopulateDynamicPets" },
    { key = "outfits", category = providerCategory["outfits"],         fn = "PopulateDynamicOutfits" },
    { key = "heirlooms", category = providerCategory["heirlooms"],       fn = "PopulateDynamicHeirlooms" },
    { key = "titles", category = providerCategory["titles"],          fn = "PopulateDynamicTitles", eager = true },
    { key = "gearSets", category = providerCategory["gearSets"],       fn = "PopulateDynamicGearSets", eager = true },
    { key = "skills", category = providerCategory["skills"],          fn = "PopulateDynamicSkills", eager = true },
    { key = "holidays", category = providerCategory["holidays"],      fn = "PopulateDynamicHolidays", eager = true },
    { key = "calendarEvents", category = providerCategory["calendarEvents"], fn = "PopulateDynamicCalendarEvents", eager = true },
    { key = "addons", category = providerCategory["addons"],          fn = "PopulateDynamicAddOns", eager = true },
    { key = "friends", category = providerCategory["friends"],        fn = "PopulateDynamicFriends" },
    { key = "guildMembers", category = providerCategory["guildMembers"], fn = "PopulateDynamicGuildMembers" },
    { key = "macros", category = providerCategory["macros"],          fn = "PopulateDynamicMacros", eager = true },
    { key = "abilities", category = providerCategory["abilities"],        fn = "PopulateDynamicAbilities", post = "AddSpellWords" },
    { key = "talents", category = providerCategory["talents"],         fn = "PopulateDynamicTalents", post = "AddSpellWords" },
    { key = "bags", category = providerCategory["bags"],            fn = "PopulateDynamicBags" },
    { key = "bank", category = providerCategory["bank"],            fn = "PopulateDynamicBank" },
    { key = "mail", category = providerCategory["mail"],            fn = "PopulateDynamicMail" },
    { key = "guildBank", category = providerCategory["guildBank"],  fn = "PopulateDynamicGuildBank" },
    { key = "transmogSets", category = providerCategory["transmogSets"], fn = "PopulateDynamicTransmogSets", asyncFn = "PopulateDynamicTransmogSetsAsync", pre = "SyncTransmogSetFiltersFromUI", keepOnTrim = true },
    { key = "appearanceItems", category = providerCategory["appearanceItems"], fn = "PopulateDynamicAppearanceItems", asyncFn = "PopulateDynamicAppearanceItemsAsync", pre = "SyncAppearanceItemFiltersFromUI" },
    { key = "loot", category = providerCategory["loot"],           fn = "PopulateDynamicLoot", asyncFn = "PopulateDynamicLootAsync" },
    -- first while restoring its saved list only, never the journal walk.
    { key = "bosses", category = providerCategory["bosses"],           fn = "PopulateDynamicBosses", asyncFn = "PopulateDynamicBossesAsync",
      first = "IsRestoringBosses" },
    { key = "commands", category = providerCategory["commands"],        fn = "PopulateDynamicCommands", eager = true },
    { key = "professions", category = providerCategory["professions"],  fn = "PopulateDynamicProfessions", eager = true },
}

-- Providers for systems this client lacks (pets on Forever, the journal
-- when the game rule turns it off) are dropped here, once, so they never
-- register, never warm, and never show a filter row.
if ns.Caps and ns.Caps.PruneRows then ns.Caps.PruneRows(dynamicProviders) end

local dynamicProviderByKey = {}
-- A provider's category: its rows go to its saved index segment.
local providerByCategory = {}
for i = 1, #dynamicProviders do
    local provider = dynamicProviders[i]
    provider.loaded = false
    provider.dirty = true
    dynamicProviderByKey[provider.key] = provider
    if provider.category then providerByCategory[provider.category] = provider end
end

-- Populate bookkeeping per category (async populates overlap): each notes
-- its start once its old rows are gone; removed is false on a first load.
Database.populateMarks = Database.populateMarks or {}
function Database:NotePopulateStart(category, removed)
    local data = self.uiSearchData
    self.populateMarks[category] = { removed = removed, after = data[#data] or false }
    -- The live index waits for these rows: their segment takes them.
    if providerByCategory[category] and ns.SearchIndex then ns.SearchIndex:Hold(category) end
end

-- An older attach settling leaves a newer populate's hold in place.
local function Unhold(category)
    if category and Database.populateMarks[category] then return end
    if ns.SearchIndex then ns.SearchIndex:Unhold(category) end
end
function Database:UnholdPopulated(category) Unhold(category) end

-- The category's rows its populate added, in order: back from the end to
-- the row its appends followed (to the top when that row is gone). Returns
-- removed (nil: no populate ran) and the rows; the record is consumed.
function Database:TakePopulatedRows(category)
    local mark = category and self.populateMarks[category]
    if not mark then return nil, nil end
    self.populateMarks[category] = nil
    local data, rows, n = self.uiSearchData, {}, 0
    local after = mark.after
    for i = #data, 1, -1 do
        local entry = data[i]
        if entry == after then break end
        if entry.category == category then
            n = n + 1
            rows[n] = entry
        end
    end
    for i = 1, math.floor(n / 2) do rows[i], rows[n + 1 - i] = rows[n + 1 - i], rows[i] end
    return mark.removed, rows
end

-- Every completion path consumes the record, so a stale one never reaches
-- a later completion of the same category; only success reads the rows.
local function ConsumePopulateBookkeeping(database, provider, wantRows)
    local category = provider.category
    if wantRows then return database:TakePopulatedRows(category) end
    local mark = category and database.populateMarks[category]
    if mark then database.populateMarks[category] = nil end
    Unhold(category)
    return mark and mark.removed
end

local function FinishDynamicProvider(database, provider, ok, err, changed, onDone)
    if err == "cancelled" then
        provider.loaded = false
        provider.dirty = true
        local removed = ConsumePopulateBookkeeping(database, provider)
        if removed ~= nil and database.ResetSearchCache then
            database:ResetSearchCache()
        end
        onDone(false)
        return
    end
    if not ok then
        provider.loaded = false
        provider.dirty = false
        if EasyFind and EasyFind.Print then
            EasyFind:Print("|cffff4444" .. (L["ERR_SEARCH_DATA_FAILED"]):format(provider.key, tostring(err)) .. "|r")
        end
        -- The failed populate may still have wiped or grown its category
        -- before erroring; consume the bookkeeping and reset so the live
        -- search state cannot reference a half-applied dataset.
        local removed = ConsumePopulateBookkeeping(database, provider)
        if removed ~= nil and database.ResetSearchCache then
            database:ResetSearchCache()
        end
        onDone(false)
        return
    end

    provider.loaded = true
    provider.dirty = false
    local removed, rows = ConsumePopulateBookkeeping(database, provider, true)
    local category = provider.category
    if rows and ns.SearchSegments then
        ns.SearchSegments.Attach(provider.key, rows, function() Unhold(category) end)
    else
        Unhold(category)
    end
    local appendOnly = removed == false
    if changed ~= false then
        if appendOnly and rows and database.NoteAppendedEntries then
            database:NoteAppendedEntries(rows)
        elseif database.ResetSearchCache then
            if database._dynamicBatchLoading then
                database._dynamicBatchChanged = true
            else
                database:ResetSearchCache()
            end
        end
    end
    onDone(changed ~= false)
end

local function NotifyProviderWaiters(provider, changed)
    provider.urgent = nil
    local waiters = provider.waiting
    provider.waiting = nil
    if waiters then
        for i = 1, #waiters do
            waiters[i](changed)
        end
    end
end

-- Per-provider job IDs are namespaced under "dynamic:" so the scheduler
-- can group-cancel them and so they don't collide with future job names.
local function jobIdForProvider(provider)
    return "dynamic:" .. provider.key
end

-- The actual work the scheduler's run() invokes. Behavior matches the
-- old RunDynamicProvider closely: pre-fn, then sync or async dispatch,
-- with FinishDynamicProvider managing loaded/dirty flags.
-- A slice's ms: small while nothing waits, more once a query asks.
local BACKGROUND_SLICE_MS, URGENT_SLICE_MS = 1.5, 4

local function runProviderJob(database, provider, schedDone)
    local function finishWaiters(changed)
        NotifyProviderWaiters(provider, changed)
        schedDone()
    end
    local function Pace() return provider.urgent and URGENT_SLICE_MS or BACKGROUND_SLICE_MS end

    -- Stamped so the dirty-mark handlers can tell a populate's own event
    -- echo from a real external change (see WasProviderRecentlyRun).
    provider.lastRunAt = GetTime()

    local pre = provider.pre and database[provider.pre]
    if pre then pre(database) end

    -- Async providers start sliced too: the cache hydrates and corpus
    -- builds before their first wait yield at the corpus checkpoints.
    local asyncFn = provider.asyncFn and database[provider.asyncFn]
    if asyncFn then
        Utils.RunSliced(function()
            asyncFn(database, function(changed, asyncErr)
                FinishDynamicProvider(database, provider, not asyncErr, asyncErr, changed, finishWaiters)
            end)
        end, function(ok, err)
            if not ok then
                FinishDynamicProvider(database, provider, false, err, false, finishWaiters)
            end
        end, Pace, "provider " .. provider.key, nil, provider.first and function()
            local first = provider.first
            return provider.urgent and (first == true or database[first](database))
        end or nil)
        return
    end

    local fn = type(provider.fn) == "function" and provider.fn or database[provider.fn]
    if not fn then
        NotifyProviderWaiters(provider, false)
        schedDone()
        return
    end

    -- Sync providers run SLICED: the populate executes in a coroutine
    -- under a per-frame budget, yielding at the SliceCheckpoint calls in
    -- its walk loops. The one-frame 300-400ms cold walks the bench
    -- convicted become ~4ms slices; providers without checkpoints just
    -- complete in their first slice.
    -- post: a pass over the rows just made (description words).
    Utils.RunSliced(function()
        local ready = fn(database)
        local post = provider.post and database[provider.post]
        if post and ready ~= false then post(database, provider.category, provider.key) end
        return ready
    end, function(ok, readyOrErr)
        if ok and readyOrErr == false then
            provider.loaded = false
            provider.dirty = true
            -- Backoff: a not-ready provider must not repopulate on every
            -- keystroke (a legitimately empty collection is indistinguishable
            -- from un-streamed data and would otherwise retry all session).
            -- Its dirty event clears this the moment real data arrives.
            provider.notReadyAt = GetTime()
            local removed = ConsumePopulateBookkeeping(database, provider)
            if removed ~= nil and database.ResetSearchCache then
                database:ResetSearchCache()
            end
            NotifyProviderWaiters(provider, false)
            schedDone()
            return
        end
        provider.notReadyAt = nil
        FinishDynamicProvider(database, provider, ok, readyOrErr, true, finishWaiters)
    end, Pace, "provider " .. provider.key)
end

-- Registers all dynamic provider jobs against the active scheduler.
-- Idempotent: re-registering the same id overwrites cleanly so reloading
-- this file in tests doesn't multi-register.
local function ensureJobsRegistered(database)
    local sched = getScheduler()
    if not sched then return nil end
    if database._dynamicJobsRegistered == sched then return sched end
    database._dynamicJobsRegistered = sched
    for i = 1, #dynamicProviders do
        local provider = dynamicProviders[i]
        sched:Register(jobIdForProvider(provider), {
            cancelGroup = "dynamic",
            run = function(_, done)
                runProviderJob(database, provider, done)
            end,
        })
    end
    return sched
end

-- An extension's provider (EasyFind.API.RegisterSearchProvider): its fn
-- is the populate itself. Registered as a job at once when the jobs were.
function Database:AddDynamicProvider(provider)
    if dynamicProviderByKey[provider.key] then return end
    provider.loaded, provider.dirty = false, true
    dynamicProviders[#dynamicProviders + 1] = provider
    dynamicProviderByKey[provider.key] = provider
    if provider.category then providerByCategory[provider.category] = provider end
    local sched = getScheduler()
    if sched and self._dynamicJobsRegistered == sched then
        sched:Register(jobIdForProvider(provider), {
            cancelGroup = "dynamic",
            run = function(_, done) runProviderJob(self, provider, done) end,
        })
    end
end

-- The ONE gate for whether a category's data may load: is its filter unchecked
-- in the filter menu? Checked inside RunDynamicProvider, the single chokepoint
-- every provider load flows through -- so the login loaders, event-driven
-- refreshes, and the pre-warm are all covered in one place, not scattered. The
-- Engine's explicit query path passes bypassGate=true, because it has already
-- honored the filter, quick-filters, and explicit intent itself before asking.
local function IsProviderLoadDisabled(provider)
    local db = EasyFind and EasyFind.db
    local filters = db and db.uiSearchFilters
    if not filters then return false end
    local map = ns.CategoryMap
    if not (map and map.IsProviderFilterOff) then return false end
    return map.IsProviderFilterOff(filters, provider.key)
end

local function RunDynamicProvider(database, provider, onDone, runNow, bypassGate)
    if provider.loaded and not provider.dirty then onDone(false); return end
    if provider.notReadyAt and (GetTime() - provider.notReadyAt) < 3.0 then
        -- Recently reported not-ready: don't repopulate per keystroke.
        -- The category's dirty event clears the stamp when data arrives.
        onDone(false)
        return
    end
    if not bypassGate and IsProviderLoadDisabled(provider) then
        -- Unchecked category on an automatic load (login warm / event refresh):
        -- skip it -- no populate, so no entries and no index weight. Left
        -- unloaded, so an explicit request or a re-check still loads it later.
        onDone(false)
        return
    end

    -- Append to waiters before enqueueing so a synchronous run that fires
    -- waiters inside its done() picks up this caller.
    provider.waiting = provider.waiting or {}
    provider.waiting[#provider.waiting + 1] = onDone

    local sched = ensureJobsRegistered(database)
    if not sched then
        -- Scheduler unavailable (very early load); fall back to immediate
        -- inline run so functionality is preserved.
        runProviderJob(database, provider, function() end)
        return
    end
    local jobId = jobIdForProvider(provider)
    -- Only Reset complete jobs; resetting a "running" async job would let
    -- a second Enqueue start the work concurrently.
    if sched:Status(jobId) == "complete" then
        sched:Reset(jobId)
    end
    sched:Enqueue(jobId)
    if runNow ~= false then
        -- Urgent but BOUNDED per frame: a query is waiting, so spend more
        -- than the pump's idle budget, but across ALL RunDynamicProvider
        -- calls this frame combined. Whatever doesn't fit runs through the
        -- OnUpdate pump over the following frames.
        local left = UrgentBudgetLeft()
        if left > 0 then
            local t0 = dps and dps() or 0
            sched:Step(0, left)
            if dps then AddUrgentSpend((dps() - t0) / 1000) end
        end
    end
end

function Database:CancelDynamicWarmup()
    if self.CancelDynamicScans then self:CancelDynamicScans(false) end
end

function Database:MarkDynamicProviderLoaded(key)
    local provider = dynamicProviderByKey[key]
    if not provider then return end
    provider.loading = false
    provider.loaded = true
    provider.dirty = false
    -- Its waiters hear it, or a query's load stays pending for good.
    NotifyProviderWaiters(provider, true)
end

function Database:MarkDynamicCategoryDirty(key)
    local provider = dynamicProviderByKey[key]
    if not provider then return end
    local wasDirty = provider.dirty
    provider.dirty = true
    provider.notReadyAt = nil
    -- Once per clean-to-dirty edge: its rows stay as they were until it reads
    -- again, so a repeat (friend status, 2026-12-15) dropped a search's cache
    -- for nothing.
    if provider.loaded and not wasDirty and self.ResetSearchCache then self:ResetSearchCache() end
end

function Database:IsDynamicProviderLoaded(key)
    local provider = dynamicProviderByKey[key]
    return provider and provider.loaded and not provider.dirty or false
end

-- Rows resident, their source changed since (a spell learned): the next
-- query re-reads a sync provider; a heavy walk waits for its own request.
function Database:IsDynamicProviderStale(key)
    local provider = dynamicProviderByKey[key]
    return provider and provider.loaded and provider.dirty and not provider.asyncFn or false
end

-- True while a populate for this key ran within the last windowSec. The
-- event-driven dirty-markers use this to ignore the events our own
-- populates echo (journal filter pushes, header expands): without it, any
-- low-result query cycles populate -> event -> dirty -> refresh ->
-- populate forever and pins the frame rate. Known cost: a GENUINE stream
-- completion landing inside the window after a partial populate is also
-- swallowed and only heals on that category's next event.
-- A provider whose own load fires the event it listens to stamps its real
-- start and its landing itself: a queued job's first slice can wait a
-- second, and the echo follows the landing (housing, retail 2026-12-15:
-- its own event marked it 1.7 s after its start, loaded a second time).
function Database:NoteOwnLoad(key)
    local provider = dynamicProviderByKey[key]
    if provider then provider.lastRunAt = GetTime() end
end

-- True while a query waits on this provider's load.
function Database:IsProviderWaited(key)
    local provider = dynamicProviderByKey[key]
    return provider and provider.urgent or false
end

function Database:WasProviderRecentlyRun(key, windowSec)
    local provider = dynamicProviderByKey[key]
    if not (provider and provider.lastRunAt) then return false end
    return (GetTime() - provider.lastRunAt) < (windowSec or 2.0)
end

-- With onDone a caller waits: the urgent pace, run at once. Without, a
-- warm: background work.
function Database:EnsureDynamicProviderLoaded(key, onDone)
    local provider = dynamicProviderByKey[key]
    if not provider then return false end
    if onDone then provider.urgent = true end
    RunDynamicProvider(self, provider, onDone or function() end, onDone ~= nil)
    return true
end

function Database:RequestDynamicProviderLoaded(key, onDone)
    local provider = dynamicProviderByKey[key]
    if not provider then return false end
    -- Explicit query request from the Engine, which already honored the filter /
    -- quick-filters / explicit intent -- so bypass the load-gate.
    provider.urgent = true
    RunDynamicProvider(self, provider, onDone or function() end, false, true)
    return true
end

-- Delegation, not a copy: Search:RefreshActiveSearch is the one owner of
-- "re-run the active query". A local re-implementation of it here is how
-- the autocomplete desync survived a fix aimed at the wrong twin.
local function RefreshActiveSearch()
    local search = ns.Search
    if search and search.RefreshActiveSearch then
        search:RefreshActiveSearch(true)
    end
end

function Database:RefreshDynamicCategory(key, onDone)
    local provider = dynamicProviderByKey[key]
    if not provider then return false end
    provider.dirty = true
    local changed = false
    local returned = false
    RunDynamicProvider(self, provider, function(providerChanged)
        changed = providerChanged
        if onDone then onDone(providerChanged) end
        if returned and providerChanged then RefreshActiveSearch() end
    end)
    returned = true
    return changed
end

-- Rows resident but out of date, read again behind the search: one provider
-- at a time, none under a search in flight, one rerun when the queue empties.
function Database:RefreshStaleProvider(key)
    local provider = dynamicProviderByKey[key]
    if not provider then return false end
    local queue = self._staleQueue or {}
    self._staleQueue = queue
    if queue[key] then return true end
    queue[key] = true
    queue[#queue + 1] = provider
    if self:IsRefreshingStale() then return true end
    -- A run whose provider never answers is replaced by the next one.
    local run = {}
    self._staleRun = run
    local function step()
        if self._staleRun ~= run then return end
        self._staleStepAt = GetTime()
        local search = ns.Search
        if search and search.IsSearchRunning and search:IsSearchRunning() then
            Utils.SafeAfter(0, step)
            return
        end
        local nextUp = table.remove(queue, 1)
        while nextUp and not (nextUp.loaded and nextUp.dirty and not nextUp.asyncFn) do
            queue[nextUp.key] = nil
            nextUp = table.remove(queue, 1)
        end
        if nextUp then
            queue[nextUp.key] = nil
            RunDynamicProvider(self, nextUp, function() Utils.SafeAfter(0, step) end, false)
            return
        end
        self._staleRun = nil
        if self._staleChanged then
            self._staleChanged = nil
            RefreshActiveSearch()
        end
    end
    self._staleStepAt = GetTime()
    Utils.SafeAfter(0, step)
    return true
end

-- The stale queue is being read: a step within the last two seconds.
function Database:IsRefreshingStale()
    return self._staleRun ~= nil and GetTime() - (self._staleStepAt or 0) < 2
end

-- Load the small "eager" providers up front (called on search focus) so they
-- are searchable by name without the user first typing a category keyword. One
-- per frame to avoid a single-frame hitch; already-loaded providers are skipped
-- so repeated focus is cheap. Each load fires ResetSearchCache -> the coalesced
-- active-search refresh, so results fill in on their own.
function Database:LoadEagerDynamicProviders()
    if self._loadingEagerProviders then return end
    self._loadingEagerProviders = true
    local index = 1
    local function step()
        while index <= #dynamicProviders do
            local provider = dynamicProviders[index]
            index = index + 1
            if provider.eager and not (provider.loaded and not provider.dirty) then
                RunDynamicProvider(self, provider, function()
                    -- Index this provider's entries in budgeted slices
                    -- before the next one loads.
                    local function indexSlice()
                        if ns.SearchIndex and ns.SearchIndex.EnsureBudget
                           and not ns.SearchIndex:EnsureBudget(3) then
                            Utils.SafeAfter(0, indexSlice)
                            return
                        end
                        Utils.SafeAfter(0, step)
                    end
                    indexSlice()
                end, false)
                return
            end
        end
        self._loadingEagerProviders = false
        -- A query typed during the chain held its paint (Search/Query.lua
        -- waits while IsWarmingProviders); paint it now the data is whole.
        RefreshActiveSearch()
        if ns.SearchIndex and ns.SearchIndex.EnsureBudget then
            ns.SearchIndex:EnsureBudget(3)
        end
    end
    -- Deferred so the load lands after the login frame (which is kept light)
    -- and after the first few frames of API data settling.
    Utils.SafeAfter(0, step)
end

-- True while either first-focus warm chain (the staggered sync providers,
-- then the eager providers) is still landing categories one per frame.
-- The query pipeline holds its paint meanwhile: painting per arrival was
-- the list reshuffling a moment after the user stopped typing.
function Database:IsWarmingProviders()
    return (self._dynamicBatchLoading or self._loadingEagerProviders) and true or false
end

function Database:LoadDeferredSyncProvidersStaggered()
    -- Suppress per-provider ResetSearchCache; rebuild the prefix index
    -- once at the end of the staggered chain.
    self._dynamicBatchLoading = true
    self._dynamicBatchChanged = false
    local index = 1
    local function step()
        while index <= #dynamicProviders do
            local provider = dynamicProviders[index]
            index = index + 1
            -- lazy: reached by its words or filter only, never the chain.
            if not provider.asyncFn and not provider.lazy
               and not (provider.loaded and not provider.dirty) then
                RunDynamicProvider(self, provider, function()
                    -- Index this provider's entries in budgeted slices
                    -- before the next one loads.
                    local function indexSlice()
                        if ns.SearchIndex and ns.SearchIndex.EnsureBudget
                           and not ns.SearchIndex:EnsureBudget(3) then
                            Utils.SafeAfter(0, indexSlice)
                            return
                        end
                        Utils.SafeAfter(0, step)
                    end
                    indexSlice()
                end, false)
                return
            end
        end
        local changed = self._dynamicBatchChanged
        self._dynamicBatchLoading = false
        self._dynamicBatchChanged = false
        if changed and self.ResetSearchCache then self:ResetSearchCache() end
        if self.WarmSearchHotPath then self:WarmSearchHotPath() end
        -- What a first "mount" search loaded inside its keystrokes, warmed here.
        self:EnsureDynamicProviderLoaded("mounts")
        self:EnsureDynamicProviderLoaded("housing")
        -- Entries the shortkeys point at may have only just loaded; rebind now.
        if ns.Shortkeys and ns.Shortkeys.ApplyAll then ns.Shortkeys:ApplyAll() end
    end
    step()
end


function Database:LoadHeavyDynamicSearchData(onDone)
    if self._loadingHeavyDynamic then return false end
    self._loadingHeavyDynamic = true

    local index = 1
    local anyChanged = false
    local function step()
        while index <= #dynamicProviders do
            local provider = dynamicProviders[index]
            index = index + 1
            if provider.asyncFn then
                RunDynamicProvider(self, provider, function(changed)
                    if changed then anyChanged = true end
                    Utils.SafeAfter(0.05, step)
                end)
                return
            end
        end
        self._loadingHeavyDynamic = false
        if onDone then onDone(anyChanged) end
    end

    step()
    return true
end

function Database:UnloadDynamicSearchData(includeCore)
    if self.CancelDynamicScans then self:CancelDynamicScans(true) end
    for i = 1, #dynamicProviders do
        local provider = dynamicProviders[i]
        -- keepOnTrim: cache-backed corpus providers (mounts, transmogSets)
        -- became asyncFn for the budget-sliced WALK only; their resident
        -- cost is stubs, and a trim-unload would make every post-trim
        -- search re-walk instead of re-hydrating. They keep their old
        -- sync-provider residency.
        if includeCore or (provider.asyncFn and not provider.keepOnTrim) then
            if provider.category then self:_RemoveEntriesByCategory(provider.category) end
            provider.loaded = false
            provider.dirty = true
        end
    end
    if includeCore then
        self:_ResetDynamicProviderCaches()
    elseif self._ResetHeavyProviderCaches then
        self:_ResetHeavyProviderCaches()
    end
    if self.ResetSearchCache then self:ResetSearchCache() end
end

-- Debug peek: the provider registry and every per-provider cache it
-- holds are file-local, invisible to ns walks; exposed for external
-- diagnostics. Shared references; do not mutate.
function Database:_DebugPeekProviders()
    return dynamicProviders
end
