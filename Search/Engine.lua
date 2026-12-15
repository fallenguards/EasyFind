local _, ns = ...

local Engine = {}
ns.SearchEngine = Engine

local Utils = ns.Utils
local SearchText = ns.SearchText
local Database = ns.Database

local slower = SearchText.Normalize
local sfind = Utils.sfind
local GetTime = GetTime

local OPTION_WORDS = {
    accessibility = true, audio = true, camera = true, chat = true, combat = true,
    control = true, controls = true, display = true, graphics = true, interface = true,
    keybind = true, keybinds = true, keybinding = true, keybindings = true,
    nameplate = true, nameplates = true, sound = true, video = true,
    addon = true, addons = true, bind = true, binding = true, bindings = true,
    config = true, cvar = true, option = true, options = true, setting = true,
    settings = true,
    ambience = true, antialiasing = true, brightness = true, clutter = true,
    colorblind = true, contrast = true, cursor = true, density = true,
    detail = true, dialog = true, distance = true, environment = true,
    filtering = true, fxaa = true, gamma = true, latency = true,
    liquid = true, monitor = true, mouse = true, msaa = true, music = true,
    particle = true, quality = true, render = true, resolution = true,
    scale = true, shadow = true, sfx = true, subtitle = true, sync = true,
    texture = true, tooltip = true, ui = true, vertical = true, view = true,
    volume = true,
}

local STATISTICS_WORDS = ns.STAT_QUERY_WORDS
local BOSS_WORDS = ns.BOSS_QUERY_WORDS

local COLLECTION_PARENT = {
    appearanceItems = true, appearanceSets = true, heirlooms = true,
    mounts = true, outfits = true, pets = true, toys = true,
}

local OPTION_PARENT = {
    addonOptions = true, gameOptions = true,
}

local EXPLICIT_FILTER_OVERRIDE = {
    bosses = true,
    statistics = true,
}

local PROVIDERS = {
    -- teleportTriggers: dungeon-name words (see Database/TeleportData.lua)
    -- also load abilities, so "karazhan" surfaces its teleport spell cold.
    { key = "abilities", words = { "ability", "abilities", "spell", "spells" }, teleportTriggers = true, loadOnLowResults = true },
    { key = "talents", words = { "talent", "talents", "spec", "specialization" }, loadOnLowResults = true },
    { key = "macros", words = { "macro", "macros" }, loadOnLowResults = true },
    { key = "currencies", words = { "currency", "currencies", "cur" }, loadOnLowResults = true },
    { key = "reputations", words = { "rep", "reps", "reputation", "reputations", "faction" }, loadOnLowResults = true },
    { key = "achievements", words = { "ach", "achievement", "achievements" }, loadOnLowResults = true },
    { key = "statistics", lookup = STATISTICS_WORDS, loadWhenEnabled = true },
    { key = "charRows", words = { "alt", "alts", "character", "characters" }, loadWhenEnabled = true },
    { key = "charPlayed", words = { "played", "playtime" }, loadWhenEnabled = true },
    { key = "charSeen", words = { "last", "seen", "online" }, loadWhenEnabled = true },
    { key = "charGold", words = { "gold", "money" }, loadWhenEnabled = true },
    { key = "charLevel", words = { "level", "lvl" }, loadWhenEnabled = true },
    { key = "charRested", words = { "rested", "rest" }, loadWhenEnabled = true },
    { key = "charWorth", words = { "worth", "networth", "wealth" } },
    { key = "mounts", words = { "mount", "mounts" }, loadOnLowResults = true },
    { key = "toys", words = { "toy", "toys" }, loadOnLowResults = true },
    -- loadWhenEnabled: decor is searched by arbitrary item names ("cozy
    -- chair"), which trip neither trigger words nor the low-result fallback
    -- when other categories match. While the Housing filter is on, any query
    -- loads the provider once; after that IsDynamicProviderLoaded short-circuits.
    -- early: asked before the scan (RequestProviders' earlyOnly pass).
    { key = "housing", words = { "housing", "house", "decor", "decoration", "decorations", "furniture" }, loadOnLowResults = true, loadWhenEnabled = true, early = true },
    { key = "pets", words = { "pet", "pets", "battlepet", "battlepets" }, loadOnLowResults = true },
    { key = "outfits", words = { "outfit", "outfits" }, loadOnLowResults = true },
    { key = "heirlooms", words = { "heirloom", "heirlooms" }, loadOnLowResults = true },
    { key = "titles", words = { "title", "titles" }, loadOnLowResults = true },
    { key = "gearSets", words = { "gearset", "gearsets", "equipment", "equipmentset" }, loadOnLowResults = true },
    { key = "skills", words = { "skill", "skills" }, loadOnLowResults = true },
    -- Searched by a holiday's own name ("darkmoon"): loaded with the filter on.
    { key = "holidays", words = { "holiday", "holidays", "event", "events" }, loadWhenEnabled = true },
    { key = "bags", words = { "bag", "bags", "inventory" }, loadOnLowResults = true },
    { key = "bank", words = { "bank", "banked", "vault", "warband" }, loadWhenEnabled = true },
    { key = "mail", words = { "mail", "mailbox" }, loadWhenEnabled = true },
    { key = "addons", words = { "addon", "addons", "enable", "disable" }, loadWhenEnabled = true },
    -- People are searched by name: loaded with their filter on.
    { key = "friends", words = { "friend", "friends" }, loadWhenEnabled = true },
    { key = "guildMembers", words = { "guildie", "guildies", "member", "members" }, loadWhenEnabled = true },
    { key = "guildBank", words = { "gbank", "guildbank" }, loadWhenEnabled = true },
    { key = "transmogSets", words = { "appearance", "appearances", "appset", "appsets", "set", "sets", "tmog", "transmog", "xmog" }, loadOnLowResults = true },
    { key = "appearanceItems", words = { "appearance", "appearances", "item", "items", "tmog", "transmog", "xmog" }, explicitOnly = true },
    -- instanceTriggers: an instance's or a boss's name, or the shorthand
    -- players use ("sm", "smgy"), loads its loot and its bosses.
    { key = "loot", words = { "gear", "item", "items", "loot" }, heavyQuery = true, instanceTriggers = true },
    -- early only while a saved list waits to be restored (quick; the journal
    -- walk waits for the pass after the scan): its landing resets the search
    -- (new instance words), so it lands while the keys are still coming.
    { key = "bosses", lookup = BOSS_WORDS, loadWhenEnabled = true, instanceTriggers = true,
      early = function() return Database.HasSavedBossCache and Database:HasSavedBossCache() or false end },
    -- Loaded on demand like the rest: only the first-focus warm chains
    -- loaded it before, and on a fresh profile those run for a long
    -- time, so turning the filter on showed nothing (3.1.2 zip test).
    { key = "professions", words = { "profession", "professions", "recipe", "recipes", "crafting", "tradeskill", "trade" }, loadOnLowResults = true, loadWhenEnabled = true },
}

local pendingDynamic = {}
local LOW_RESULT_PROVIDER_THRESHOLD = 3

local function makeLookup(words)
    local lookup = {}
    for i = 1, #words do
        lookup[words[i]] = true
    end
    return lookup
end

-- With no mount journal (before Wrath) a mount is an item in the bags:
-- "mount" loads them.
if ns.Caps and ns.Caps.mounts == false then
    for i = 1, #PROVIDERS do
        local words = PROVIDERS[i].key == "bags" and PROVIDERS[i].words
        if words then
            words[#words + 1], words[#words + 2] = "mount", "mounts"
            words[#words + 1], words[#words + 2] = slower(_G["MOUNT"] or "mount"), slower(_G["MOUNTS"] or "mounts")
        end
    end
end

-- A provider's trigger words steer a search to its rows ("spell frostbolt").
local function SteerToProvider(spec)
    local Steer, CategoryMap = ns.SearchSteer, ns.CategoryMap
    local cats = spec.words and Steer and CategoryMap and CategoryMap.CategoriesOf
        and CategoryMap.CategoriesOf(spec.key)
    if not cats then return end
    for i = 1, #spec.words do
        for c = 1, #cats do Steer.Add(cats[c], spec.words[i]) end
    end
end

for i = 1, #PROVIDERS do
    if not PROVIDERS[i].lookup then
        PROVIDERS[i].lookup = makeLookup(PROVIDERS[i].words)
    end
    SteerToProvider(PROVIDERS[i])
end

-- An extension's trigger words (EasyFind.API.RegisterSearchProvider).
function Engine:AddProvider(spec)
    for i = 1, #PROVIDERS do
        if PROVIDERS[i].key == spec.key then return end
    end
    spec.lookup = spec.lookup or makeLookup(spec.words or {})
    PROVIDERS[#PROVIDERS + 1] = spec
    SteerToProvider(spec)
end

local function cleanWord(word)
    return word and word:gsub("^%p+", ""):gsub("%p+$", "") or ""
end

function Engine:BuildContext(text, quickFilter, filters)
    local query = slower(text or "")
    if Database and Database.NormalizeSearchQuery then
        query = Database:NormalizeSearchQuery(query)
    end
    local words = {}
    for word in query:gmatch("%S+") do
        local cleaned = cleanWord(word)
        if cleaned ~= "" then words[#words + 1] = cleaned end
    end
    return {
        text = text or "",
        query = query,
        words = words,
        quickFilter = quickFilter,
        filters = filters,
    }
end

function Engine:LooksLikeStatistics(ctx)
    return self:QuickFilterIncludes(ctx, "statistics")
        or self:HasAnyWord(ctx, STATISTICS_WORDS)
end

function Engine:LooksLikeBosses(ctx)
    return self:QuickFilterIncludes(ctx, "bosses")
        or self:HasAnyWord(ctx, BOSS_WORDS)
end

function Engine:FilterAllows(ctx, key, explicit)
    local filters = ctx and ctx.filters
    if not filters then return true end
    if explicit and EXPLICIT_FILTER_OVERRIDE[key] then
        if COLLECTION_PARENT[key] and filters.collections == false then return false end
        if OPTION_PARENT[key] and filters.options == false then return false end
        return true
    end
    if filters[key] == false then return false end
    if COLLECTION_PARENT[key] and filters.collections == false then return false end
    if OPTION_PARENT[key] and filters.options == false then return false end
    return true
end

function Engine:QuickFilterIncludes(ctx, key)
    local def = ctx and ctx.quickFilter
    if not def then return false end
    if def.key == key then return true end
    if key == "appearanceItems" and def.key == "collections" then return false end
    return def.bucketLookup and def.bucketLookup[key] or false
end

function Engine:HasAnyWord(ctx, lookup)
    local words = ctx and ctx.words
    if not words then return false end
    for i = 1, #words do
        local word = words[i]
        if lookup[word] then return true end
        if #word >= 4 then
            for candidate in pairs(lookup) do
                if sfind(candidate, word, 1, true) == 1 then
                    return true
                end
            end
        end
    end
    return false
end

function Engine:LooksLikeOptions(ctx)
    if self:QuickFilterIncludes(ctx, "gameOptions")
       or self:QuickFilterIncludes(ctx, "addonOptions")
       or self:QuickFilterIncludes(ctx, "options") then
        return true
    end
    return self:HasAnyWord(ctx, OPTION_WORDS)
end

function Engine:RequestDynamicProvider(key, onChanged)
    if pendingDynamic[key] then return false end
    if not (Database and Database.RequestDynamicProviderLoaded) then return false end
    if Database.IsDynamicProviderLoaded and Database:IsDynamicProviderLoaded(key) then return false end

    -- When it was asked for: the paint hold's quarter second counts from it.
    pendingDynamic[key] = GetTime()
    local started = Database:RequestDynamicProviderLoaded(key, function(changed)
        pendingDynamic[key] = nil
        -- Always report, changed or not: the query pipeline counts on one
        -- callback per started load to know when nothing is pending.
        if onChanged then onChanged(changed and true or false) end
    end)
    if not started then pendingDynamic[key] = nil end
    return started
end

-- Any dynamic provider load still in flight (requested by a query and not
-- yet reported back). The query pipeline holds its paint while this is
-- true so results never reshuffle after the user has stopped typing.
function Engine:HasPendingProviders()
    return next(pendingDynamic) ~= nil
end

-- The latest request among the loads still out, or nil.
function Engine:LastPendingRequestAt()
    local latest
    for _, at in pairs(pendingDynamic) do
        if not latest or at > latest then latest = at end
    end
    return latest
end

function Engine:RequestOptions(ctx, onChanged, resultCount)
    local gameAllowed = self:FilterAllows(ctx, "gameOptions")
    local addonAllowed = self:FilterAllows(ctx, "addonOptions")
    if not gameAllowed and not addonAllowed then
        return false
    end
    local options = ns.BlizzOptionsSearch

    local explicit = self:LooksLikeOptions(ctx)
    local queryLen = #(ctx.query or "")
    local wordCount = #(ctx.words or {})
    local lowResultFallback = resultCount
        and queryLen >= 5
        and wordCount >= 1
        and resultCount == 0
    if not explicit and not lowResultFallback then return false end
    local needsMoreOptions = lowResultFallback or explicit
    if not needsMoreOptions then return false end

    -- The settings bridge is a LoadOnDemand companion; an explicit or
    -- zero-result settings query is the load signal. Announce only on
    -- explicit asks so a disabled companion explains itself.
    if not options then
        if not (ns.RequestSettingsSearch and ns.RequestSettingsSearch(explicit)) then
            return false
        end
        options = ns.BlizzOptionsSearch
        if not options then return false end
    end

    local addonOnlyQuickFilter = self:QuickFilterIncludes(ctx, "addonOptions")
        and not self:QuickFilterIncludes(ctx, "gameOptions")
        and not self:QuickFilterIncludes(ctx, "options")
    local requested = false
    if options.EnsurePopulatedAsync then
        requested = options:EnsurePopulatedAsync(onChanged) or requested
    elseif options.EnsurePopulated then
        options:EnsurePopulated()
        requested = true
    end
    -- The live layout walk is the only source for settings that carry no
    -- option-trigger word in their name ("Click to Move"): a zero-result
    -- query must request it too, or those settings stay unfindable until
    -- some option-word query happens to run first.
    if gameAllowed and (explicit or lowResultFallback) and not addonOnlyQuickFilter
       and options.EnsureLivePopulatedAsync then
        requested = options:EnsureLivePopulatedAsync(onChanged) or requested
    end
    return requested
end

function Engine:ShouldLoadForLowResults(ctx, spec, resultCount)
    if not spec.loadOnLowResults then return false end
    if ctx.quickFilter then return false end
    if not resultCount or resultCount > LOW_RESULT_PROVIDER_THRESHOLD then return false end
    if #(ctx.query or "") < 4 then return false end
    return true
end

-- earlyOnly: the run's pass before its scan, for the early providers (a
-- run the next key cuts never reached the pass after it, so a first search
-- asked for housing only once the typing stopped, retail 2026-12-15). The
-- pass after the scan, with the count, leaves what it asked: kept on the
-- run's own context, so a run cut between its passes leaves nothing behind.
function Engine:RequestProviders(ctx, onChanged, resultCount, earlyOnly)
    if not ctx then return false end
    local askedEarly = ctx.askedEarly
    if earlyOnly and not askedEarly then
        askedEarly = {}
        ctx.askedEarly = askedEarly
    end
    -- A quick filter (e.g. "@outfits") is an explicit request for a whole
    -- category, so load its provider even with no extra query text -- the
    -- point of "@" is to see that category regardless of the filter menu.
    if #(ctx.query or "") < 2 and not ctx.quickFilter then return false end

    -- Dev gate (perf A/B, Database:SetCategoryMinLen): defer LOADING a
    -- gated category's provider while the query is under its threshold, so
    -- the cold build waits for the same boundary that admits its entries.
    -- Quick-filter pills bypass: "@statistics" is explicit intent.
    local gateMap = Database and Database.categoryMinLenActive
    local gateCategories = gateMap and ns.CategoryMap and ns.CategoryMap.ProviderCategory
    local gateQueryLen = gateMap and #(ctx.query or "") or 0

    local requested = false
    local optionsGate = gateMap
        and (gateMap["Game Settings"] or gateMap["AddOn Settings"])
    if not earlyOnly and not (optionsGate and not ctx.quickFilter and gateQueryLen < optionsGate) then
        requested = self:RequestOptions(ctx, onChanged, resultCount)
    end

    for i = 1, #PROVIDERS do
        local spec = PROVIDERS[i]
        local key = spec.key
        local early = spec.early
        if earlyOnly and type(early) == "function" then early = early() end
        if (earlyOnly and not early) or (not earlyOnly and askedEarly and askedEarly[key]) then spec = nil end
        if spec then
            -- A quick-filter pill for this key overrides the filter menu
            -- entirely, even if a caller passes ctx.filters by mistake.
            local viaPill = self:QuickFilterIncludes(ctx, key)
            local explicit = viaPill or self:HasAnyWord(ctx, spec.lookup)
                or (spec.teleportTriggers and ns.DUNGEON_TELEPORT_TRIGGERS
                    and self:HasAnyWord(ctx, ns.DUNGEON_TELEPORT_TRIGGERS))
            if viaPill or self:FilterAllows(ctx, key, explicit) then
                -- Wanted: the query itself asks for this provider.
                local wanted = explicit or self:ShouldLoadForLowResults(ctx, spec, resultCount)
                if spec.heavyQuery and Database and Database.QueryNeedsHeavySearchData then
                    wanted = wanted or Database:QueryNeedsHeavySearchData(ctx.text)
                end
                if spec.instanceTriggers and Database and Database.QueryNamesAnInstance then
                    wanted = wanted or Database:QueryNamesAnInstance(ctx.text)
                end
                local stale = Database and Database.IsDynamicProviderStale and Database:IsDynamicProviderStale(key)
                local shouldRequest = wanted or stale
                    or (spec.loadWhenEnabled and ctx.filters and ctx.filters[key] == true)
                if shouldRequest and gateCategories and not viaPill then
                    local minLen = gateMap[gateCategories[key]]
                    if minLen and gateQueryLen < minLen then
                        shouldRequest = false
                    end
                end
                if shouldRequest and stale and not wanted and Database.RefreshStaleProvider then
                    -- Rows resident, only out of date: read again behind the
                    -- paint. Held for, every query after a gold change was late.
                    Database:RefreshStaleProvider(key)
                elseif shouldRequest then
                    if earlyOnly then askedEarly[key] = true end
                    requested = self:RequestDynamicProvider(key, onChanged) or requested
                end
            end
        end
    end
    return requested
end

return Engine
