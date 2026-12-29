local _, ns = ...

---@class AliasInfo
---@field text string original (untrimmed) alias text
---@field key string canonical entry key produced by Aliases:GetEntryKey
---@field name string display name of the aliased entry
---@field snapshot table? captured fields for map/zone and catalog-item aliases (see Aliases:Add)

---@class Aliases
local Aliases = {}
if ns then ns.Aliases = Aliases end

local Utils = ns.Utils
local SearchText = ns.SearchText
local strtrim = strtrim
local sformat = string.format
local mfloor = Utils.mfloor
local sfind = Utils.sfind
local smatch = Utils.smatch
local tinsert = Utils.tinsert
local tsort = Utils.tsort
local time = time

-- All alias keys go through SearchText.Normalize so non-English user input
-- ("Münzen", "Élune", etc.) lowercases consistently. WoW's string.lower
-- is ASCII-only and leaves non-ASCII bytes untouched, which would make
-- "MÜNZEN" and "münzen" hash to different keys.
local normalize = SearchText.Normalize

-- An extension row with no spot (a quest under its zone's map) is no map
-- place: kept and found by its provider and name.
local function PlacelessProviderRow(data)
    if not data or data.x ~= nil then return false end
    local Extensions = ns.Extensions
    return Extensions ~= nil and Extensions.ProviderOf ~= nil and Extensions.ProviderOf(data) ~= nil
end

local function IsMapAliasTarget(data)
    if not data or data.providerRow or PlacelessProviderRow(data) then return false end
    return data.mapSearchResult or data.isZone or data.isDungeonEntrance
        or data.zoneMapID or data.entranceMapID
        or (data.category and (data.x or data.entranceX or data.mapID or data.coordMapID))
end

local function MapAliasKey(data)
    local name = normalize(data.name or "")
    if name == "" then return nil end
    local mapID = data.mapID or data.coordMapID or data.zoneMapID
        or data.entranceMapID or data.parentMapID
        or (WorldMapFrame and WorldMapFrame.GetMapID and WorldMapFrame:GetMapID())
        or 0
    local x = data.x or data.entranceX or 0
    local y = data.y or data.entranceY or 0
    return sformat("map:%s:%d:%s:%d:%d",
        data.category or "location", mapID, name,
        mfloor(x * 10000 + 0.5), mfloor(y * 10000 + 0.5))
end

-- The icon a live map row of this category wears (zones: the map).
local function MapRowIcon(category)
    if category == "zone" then return ns.ZONE_ICON end
    return ns.MapSearch and ns.MapSearch.GetCategoryIcon and ns.MapSearch.GetCategoryIcon(category) or nil
end

-- A map row rebuilt from its key (map rows never live in uiSearchData).
-- A dungeon entrance's key names only its zone: it degrades to a map jump.
local function ReconstructMapData(key)
    if type(key) ~= "string" then return nil end
    local body = key:match("^map:(.+)$")
    if not body then return nil end
    local category, mapID, rest = body:match("^([^:]*):(%d+):(.+)$")
    if not category or not rest then return nil end
    local name, xi, yi = rest:match("^(.-):(%d+):(%d+)$")
    if not name then return nil end
    mapID = tonumber(mapID)
    local isZone = category == "zone"
    -- The key's name is lowercased: the display name from C_Map or the POI table.
    local properName, mapInfo
    if isZone and mapID then
        mapInfo = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
        if mapInfo and mapInfo.name and mapInfo.name ~= "" then properName = mapInfo.name end
    elseif mapID and ns.STATIC_LOCATIONS then
        local locs = ns.STATIC_LOCATIONS[mapID]
        if locs then
            local xn, yn = tonumber(xi), tonumber(yi)
            for i = 1, #locs do
                local poi = locs[i]
                if mfloor((poi.x or 0) * 10000 + 0.5) == xn
                   and mfloor((poi.y or 0) * 10000 + 0.5) == yn then
                    properName = poi.name
                    break
                end
            end
        end
    end
    -- A creature: its name, portrait and zone from the creature catalog.
    local creature = category == "npc" and ns.Npcs and ns.Npcs.ByName and ns.Npcs.ByName(name)
    local zoneInfo = creature and mapID and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
    return {
        name = (creature and creature.name) or properName or name,
        nameLower = name,
        category = category,
        icon = MapRowIcon(category),
        mapSearchResult = true,
        mapID = mapID,
        x = tonumber(xi) / 10000,
        y = tonumber(yi) / 10000,
        isZone = isZone or nil,
        zoneMapID = isZone and mapID or nil,
        zoneMapType = mapInfo and mapInfo.mapType or nil,
        zoneParentMapID = mapInfo and mapInfo.parentMapID or nil,
        zoneName = zoneInfo and zoneInfo.name or nil,
        npcID = creature and creature.npcID or nil,
        displayID = creature and creature.displayID or nil,
    }
end

-- A saved map row copied from a rebuilt one (lowercase name, no kind or
-- icon) takes them from the client's map, once.
local function FillMapRow(entry)
    if not (entry and entry.mapSearchResult) then return entry end
    if not entry.icon or entry.category == "zone" then
        entry.icon = MapRowIcon(entry.category) or entry.icon
    end
    if entry.isZone and entry.zoneMapID and not entry.zoneMapType then
        local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(entry.zoneMapID)
        if info then
            if entry.name == entry.nameLower and info.name and info.name ~= "" then entry.name = info.name end
            entry.zoneMapType = info.mapType
            entry.zoneParentMapID = entry.zoneParentMapID or info.parentMapID
        end
    end
    return entry
end

-- A corpus stub is read through this view, which peeks its fields instead
-- of decoding them onto it.
local viewCorpus, viewStub
local stubView = setmetatable({}, {
    __index = function(_, key) return viewCorpus:Peek(viewStub, key) end,
})

---Returns the canonical key for an entry, used to dedupe aliases and to
---look an entry up later. Returns nil if the entry has no identifying fields.
---@param data table?
---@return string?
function Aliases:GetEntryKey(data)
    if not data then return nil end
    local mt = getmetatable(data)
    if mt and mt.__pcCorpus then
        viewCorpus, viewStub = mt.__pcCorpus, data
        data = stubView
    end
    if data.mountID       then return "mount:"          .. data.mountID end
    if data.toyItemID     then return "toy:"            .. data.toyItemID end
    if data.petID         then return "pet:"            .. data.petID end
    if data.outfitID      then return "outfit:"         .. data.outfitID end
    if data.transmogSetID then return "appearanceSet:"  .. data.transmogSetID end
    if data.macroIndex    then return "macro:"          .. data.macroIndex end
    if data.factionID     then return "reputation:"     .. data.factionID end
    if data.achievementID then return "achievement:"    .. data.achievementID end
    if data.itemID and data.category == "Loot" then return "loot:" .. data.itemID end
    if data.catalogItem and data.itemID then return "catalogitem:" .. data.itemID end
    -- A recipe is not the item it makes: by name the two were one key, and a
    -- pick of the bag item hid the recipe for that search (2026-11-17).
    if data.professionRecipeID then return "recipe:" .. data.professionRecipeID end
    if data.noteID         then return "note:"           .. data.noteID end
    if data.quicklistID    then return "quicklist:"      .. data.quicklistID end
    if data.category == "Currency" and data.steps then
        for i = 1, #data.steps do
            local cid = data.steps[i].currencyID
            if cid then return "currency:" .. cid end
        end
    end
    -- The map search's copy of an extension's row is that row.
    if data.providerRow then return Aliases:GetEntryKey(data.providerRow) end
    if PlacelessProviderRow(data) and data.name then return "ext:" .. data.category .. ":" .. data.name end
    if IsMapAliasTarget(data) then
        return MapAliasKey(data)
    end
    local path = data.path
    if path and #path > 0 then
        return "ui:" .. table.concat(path, ">") .. ">" .. (data.name or "")
    end
    if data.name then return "ui:" .. data.name end
    return nil
end

-- key -> entry index over uiSearchData. FindEntryByKey is hit per shortkey on
-- every populate and per alias on every keystroke; a linear scan there lagged the
-- search bar. The index is built lazily, reused across calls, and dropped by
-- InvalidateKeyIndex when search data changes (ResetSearchCache), with a length
-- guard as a backstop, so lookups are O(1).
local keyIndex
local keyIndexLen

-- A row in uiSearchData keeps its key for life (a refresh brings new
-- tables), so a rebuild reads keys back instead of working each out
-- again. Map rows stay out: their pools reuse tables.
local keyMemo = setmetatable({}, { __mode = "k" })

local function MemoKey(entry)
    local k = keyMemo[entry]
    if k == nil then
        k = Aliases:GetEntryKey(entry) or false
        if not IsMapAliasTarget(entry) then keyMemo[entry] = k end
    end
    return k
end

-- Something saved that is looked up by its row's key: an alias, a learned
-- pick, a shortkey or macro button, a pin, a quicklist. A new install has
-- none, and keying every row for no lookup was 90 ms of its first search.
local function NonEmpty(t) return type(t) == "table" and next(t) ~= nil end
local function AnyKeyedSaves()
    local db = EasyFind and EasyFind.db
    if not db then return false end
    if NonEmpty(db.aliases) or NonEmpty(db.shortkeys) or NonEmpty(db.pinnedUIItems) or NonEmpty(db.quicklists)
       or NonEmpty(db.macroButtons and db.macroButtons.byID) then return true end
    if db.learnFromPicks ~= false and NonEmpty(db.queryLearn) then return true end
    for _, store in pairs(db.shortkeysPerChar or {}) do
        if NonEmpty(store) then return true end
    end
    for _, store in pairs(db.pinnedUIItemsPerChar or {}) do
        if NonEmpty(store) then return true end
    end
    return false
end

-- Keys for new rows are worked out in slices once search is in use and
-- something saved will be looked up, so the lookup after a category load
-- never does it in one frame. One pass at a time: a change during it only
-- sends it round once more, and rows already keyed are skipped, so each
-- row is keyed once.
local warming, warmAgain = false, false
local function WarmKeys()
    local sf = ns.Search and ns.Search.GetSearchFrame and ns.Search:GetSearchFrame()
    if not (sf and sf._efProvidersWarmed) or not AnyKeyedSaves() then return end
    if warming then
        warmAgain = true
        return
    end
    warming = true
    Utils.SafeAfter(0, function()
        Utils.RunSliced(function()
            repeat
                warmAgain = false
                local data = ns.Database and ns.Database.uiSearchData
                for i = 1, data and #data or 0 do
                    local entry = data[i]
                    if entry and keyMemo[entry] == nil then MemoKey(entry) end
                    if i % 64 == 0 then Utils.SliceCheckpoint() end
                end
            until not warmAgain
        end, function() warming = false end, 2, "aliasIndex")
    end)
end

-- For the dev memory audit.
function Aliases._DebugPeek() return { keyMemo = keyMemo, keyIndex = keyIndex } end

-- Counts the row changes: a build paused across one is made again.
local keyGen = 0

function Aliases:InvalidateKeyIndex()
    keyIndex = nil
    keyGen = keyGen + 1
    WarmKeys()
end

-- A first thing saved by key: its lookups come soon, keyed ahead in slices
-- (next frame: a caller may store it after this call).
function Aliases:WarmKeys()
    Utils.SafeAfter(0, WarmKeys)
end

local KEY_PASSES = 3

-- pauses: the caller is a sliced run with no protected call above it.
local function EntryKeyIndex(data, pauses)
    if keyIndex and keyIndexLen == #data then return keyIndex end
    local idx
    for _ = 1, KEY_PASSES do
        local gen = keyGen
        idx = {}
        for i = 1, #data do
            local entry = data[i]
            local k = entry and MemoKey(entry)
            if k and idx[k] == nil then idx[k] = entry end
            if pauses and i % 64 == 0 then Utils.SliceCheckpoint() end
        end
        if gen == keyGen then
            keyIndex = idx
            keyIndexLen = #data
            break
        end
    end
    return idx
end

-- Rows that never live in uiSearchData (built per query by a provider)
-- resolve through a registered resolver for their key prefix. The provider
-- registers next to its own code; this file stays ignorant of provider
-- internals. History demands it: map rows, catalog items, and achievements
-- each shipped as bespoke branches here, and each was a silent learn/alias
-- bug first.
local keyResolvers = {}

function Aliases:RegisterKeyResolver(prefix, resolver)
    keyResolvers[prefix] = resolver
end

-- The key index made ahead, pausing between a sliced run's slices.
function Aliases:BuildKeyIndexSliced()
    local data = ns.Database and ns.Database.uiSearchData
    if data then EntryKeyIndex(data, true) end
end

-- The search's own row under a key, or nil: never a copy rebuilt from it.
function Aliases:LiveEntryByKey(key)
    local data = key and ns.Database and ns.Database.uiSearchData
    return data and EntryKeyIndex(data)[key] or nil
end

function Aliases:FindEntryByKey(key)
    if not key then return nil end
    local hit = self:LiveEntryByKey(key)
    if hit then return hit end
    -- Aliases keep a snapshot (it preserves the proper-case name and icon for
    -- display); honour it first so aliased map rows render exactly as captured.
    if EasyFind and EasyFind.db and EasyFind.db.aliases then
        for _, info in pairs(EasyFind.db.aliases) do
            if info.key == key and info.snapshot then
                return FillMapRow(info.snapshot)
            end
        end
    end
    local prefix = smatch(key, "^([%w_%-]+):")
    local resolver = prefix and keyResolvers[prefix]
    if resolver then
        return resolver(key)
    end
    return nil
end

-- Map rows are generated live from the map APIs; their resolver is the key
-- inverse defined above.
Aliases:RegisterKeyResolver("map", ReconstructMapData)

-- Map/zone/POI rows come from the live map search, not uiSearchData, so a saved
-- reference (alias or shortkey) can't look them up later by key. Capture the
-- fields needed to reproduce the row so resolution can fall back to this. Returns
-- nil for rows that resolve normally from uiSearchData (collections, abilities,
-- panels), which intentionally bind only where they currently exist.
function Aliases:BuildSnapshot(data)
    -- Catalog items never live in uiSearchData (their rows are built per
    -- query from the packed item blob), so FindEntryByKey can never resolve
    -- them; the snapshot IS the row. Mirror the exact field set ItemSearch
    -- builds so the captured row renders and acts like a natural one.
    if data and data.catalogItem and data.itemID then
        return {
            itemID = data.itemID,
            catalogItem = true,
            lookupRow = true,
            category = data.category,
            name = data.name,
            nameLower = data.nameLower,
            quality = data.quality,
        }
    end
    if not IsMapAliasTarget(data) then return nil end
    local currentMapID = WorldMapFrame and WorldMapFrame.GetMapID and WorldMapFrame:GetMapID()
    return {
        name = data.name,
        nameLower = data.nameLower,
        category = data.category,
        icon = data.icon,
        mapSearchResult = true,
        mapID = data.mapID or data.coordMapID or data.entranceMapID or data.zoneMapID or currentMapID,
        zoneName = data.zoneName,
        pathPrefix = data.pathPrefix,
        x = data.x, y = data.y,
        keywords = data.keywords,
        isZone = data.isZone,
        zoneMapID = data.zoneMapID,
        zoneMapType = data.zoneMapType,
        zoneParentMapID = data.zoneParentMapID,
        parentMapID = data.parentMapID,
        coordMapID = data.coordMapID,
        entranceMapID = data.entranceMapID,
        entranceX = data.entranceX,
        entranceY = data.entranceY,
        entranceIcon = data.entranceIcon,
        entranceCategory = data.entranceCategory,
        isDungeonEntrance = data.isDungeonEntrance,
        npcID = data.npcID,
        displayID = data.displayID,
    }
end

-- A saved creature row without its portrait (saved before rows carried
-- one) takes it from the creature catalog by name, once.
local function FillCreature(entry)
    if not (entry and entry.category == "npc" and not entry.displayID) then return entry end
    local npcs = ns.Npcs
    local hit = npcs and npcs.ByName and npcs.ByName(entry.nameLower or entry.name)
    if hit then
        entry.name = hit.name
        entry.displayID = hit.displayID
        entry.npcID = entry.npcID or hit.npcID
    end
    return entry
end

-- An old pick of a placeless row, saved as a map place: its live row.
local function LiveProviderRow(snapshot)
    local data = ns.Database and ns.Database.uiSearchData
    for i = 1, data and #data or 0 do
        local d = data[i]
        if d.category == snapshot.category and d.name == snapshot.name then return d end
    end
    return nil
end

-- A saved map row: the snapshot first (it keeps the zone it was picked in).
local function SavedEntry(key, snapshot)
    if snapshot and smatch(key or "", "^map:") and PlacelessProviderRow(snapshot) then
        return LiveProviderRow(snapshot)
    end
    if snapshot and smatch(key or "", "^map:") then return FillMapRow(FillCreature(snapshot)) end
    return FillMapRow(FillCreature(Aliases:FindEntryByKey(key) or snapshot))
end
Aliases.SavedEntry = SavedEntry

---Stores an alias pointing at the given entry. Returns true on success,
---false if the alias text or entry is unsuitable.
---@param aliasText string
---@param data table
---@return boolean
function Aliases:Add(aliasText, data)
    if not EasyFind or not EasyFind.db then return false end
    aliasText = strtrim(aliasText or "")
    if aliasText == "" then return false end
    local key = Aliases:GetEntryKey(data)
    if not key then return false end
    if type(EasyFind.db.aliases) ~= "table" then
        EasyFind.db.aliases = {}
    end
    local snapshot = self:BuildSnapshot(data)
    EasyFind.db.aliases[normalize(aliasText)] = {
        text = aliasText,
        key  = key,
        name = data.name or aliasText,
        snapshot = snapshot,
    }
    WarmKeys()
    return true
end

function Aliases:Remove(aliasText)
    if not EasyFind or not EasyFind.db or not EasyFind.db.aliases then return end
    EasyFind.db.aliases[normalize(strtrim(aliasText or ""))] = nil
end

-- Category alias (GitHub #21): the trigger binds to a whole map category
-- ("mapcat:flightmaster") instead of one row. When it matches, the query
-- pipeline expands it to the nearest results of that category, so "fm" can
-- surface the local flight masters on top no matter what else matches.
function Aliases:AddCategory(aliasText, category, name)
    if not (EasyFind and EasyFind.db) then return false end
    aliasText = strtrim(aliasText or "")
    if aliasText == "" or not category then return false end
    if type(EasyFind.db.aliases) ~= "table" then
        EasyFind.db.aliases = {}
    end
    EasyFind.db.aliases[normalize(aliasText)] = {
        text = aliasText,
        key  = "mapcat:" .. category,
        name = name or category,
    }
    return true
end

-- Add/replace an alias by stable row key (used by the options table, where the
-- live entry may not be present to call Add).
function Aliases:AddByKey(aliasText, key, name)
    if not (EasyFind and EasyFind.db and key) then return false end
    aliasText = strtrim(aliasText or "")
    if aliasText == "" then return false end
    EasyFind.db.aliases = EasyFind.db.aliases or {}
    EasyFind.db.aliases[normalize(aliasText)] = { text = aliasText, key = key, name = name or aliasText }
    WarmKeys()
    return true
end

-- Remove every alias pointing at a given row key.
function Aliases:RemoveByKey(key)
    if not (EasyFind and EasyFind.db and EasyFind.db.aliases and key) then return end
    for storedKey, info in pairs(EasyFind.db.aliases) do
        if info.key == key then EasyFind.db.aliases[storedKey] = nil end
    end
end

function Aliases:ClearAll()
    if not EasyFind or not EasyFind.db then return end
    EasyFind.db.aliases = {}
end

function Aliases:ForEach(cb)
    if not EasyFind or not EasyFind.db or not EasyFind.db.aliases then return end
    for _, info in pairs(EasyFind.db.aliases) do
        cb(info.text, info)
    end
end

-- Flat list of {text, key, name} for import/export.
function Aliases:ExportList()
    local out = {}
    if EasyFind and EasyFind.db and EasyFind.db.aliases then
        for _, info in pairs(EasyFind.db.aliases) do
            out[#out + 1] = { text = info.text, key = info.key, name = info.name }
        end
    end
    return out
end

-- True if an alias for this trigger text already exists.
function Aliases:HasAlias(text)
    if not (EasyFind and EasyFind.db and EasyFind.db.aliases) then return false end
    if type(text) ~= "string" then return false end
    return EasyFind.db.aliases[normalize(text)] ~= nil
end

function Aliases:ImportList(list, skipExisting)
    if type(list) ~= "table" or not (EasyFind and EasyFind.db) then return 0 end
    EasyFind.db.aliases = EasyFind.db.aliases or {}
    local n = 0
    for i = 1, #list do
        local r = list[i]
        if r and r.text and strtrim(r.text) ~= "" and r.key then
            local normKey = normalize(r.text)
            if not (skipExisting and EasyFind.db.aliases[normKey]) then
                EasyFind.db.aliases[normKey] = {
                    text = r.text, key = r.key, name = r.name or r.text,
                }
                n = n + 1
            end
        end
    end
    return n
end

-- Blacklist: rows the user never wants in any search results, keyed by
-- the same stable row keys as aliases and shortkeys (one identity scheme,
-- one owner: GetEntryKey). Stored as db.blacklist[key] = {name, category}
-- so the options tab can list and restore entries without the live row.
-- Suppression happens at ONE gate per surface via Blacklist:Contains.
local Blacklist = {}
ns.Blacklist = Blacklist

-- Cached count so the per-keystroke HasAny gate is a number compare;
-- invalidated on every mutation and lazily recounted.
local blacklistCount

function Blacklist:HasAny()
    if blacklistCount == nil then
        local store = EasyFind and EasyFind.db and EasyFind.db.blacklist
        local n = 0
        if type(store) == "table" then
            for _ in pairs(store) do n = n + 1 end
        end
        blacklistCount = n
    end
    return blacklistCount > 0
end

-- Hot path (result emit, per row): the entry key is computed once per
-- entry lifetime and cached on the entry (false = unkeyable), so steady
-- state is one rawget and one table lookup, no allocations.
function Blacklist:Contains(data)
    if not data then return false end
    local store = EasyFind and EasyFind.db and EasyFind.db.blacklist
    if not store then return false end
    local key = rawget(data, "_efBLKey")
    if key == nil then
        key = Aliases:GetEntryKey(data) or false
        rawset(data, "_efBLKey", key)
    end
    return key ~= false and store[key] ~= nil
end

-- A result list ({data, ...} rows) without its blacklisted rows, in place.
function Blacklist:FilterRows(list)
    if not self:HasAny() then return list end
    local kept = 0
    for i = 1, #list do
        local r = list[i]
        if not self:Contains(r.data) then
            kept = kept + 1
            list[kept] = r
        end
    end
    for i = #list, kept + 1, -1 do list[i] = nil end
    return list
end

function Blacklist:Add(data)
    if not (EasyFind and EasyFind.db) then return false end
    local key = Aliases:GetEntryKey(data)
    if not key then return false end
    if type(EasyFind.db.blacklist) ~= "table" then
        EasyFind.db.blacklist = {}
    end
    EasyFind.db.blacklist[key] = { name = data.name or key, category = data.category }
    blacklistCount = nil
    -- A pin is a standing search result; keeping it while blacklisted
    -- would make the blacklist look broken. Shortkeys stay: they fire
    -- without search and killing a bind silently is worse.
    if ns.UIPins and ns.UIPins.IsPinned(data) then
        ns.UIPins.Unpin(data)
    end
    return true
end

function Blacklist:RemoveByKey(key)
    local store = EasyFind and EasyFind.db and EasyFind.db.blacklist
    if not (store and key) then return end
    store[key] = nil
    blacklistCount = nil
end

function Blacklist:ClearAll()
    if not (EasyFind and EasyFind.db) then return end
    EasyFind.db.blacklist = {}
    blacklistCount = nil
end

function Blacklist:ForEach(cb)
    local store = EasyFind and EasyFind.db and EasyFind.db.blacklist
    if not store then return end
    for key, info in pairs(store) do
        cb(key, info)
    end
end

-- Flat list of {key, name, category} for import/export (same shape family
-- as Aliases:ExportList).
function Blacklist:ExportList()
    local out = {}
    local store = EasyFind and EasyFind.db and EasyFind.db.blacklist
    if store then
        for key, info in pairs(store) do
            out[#out + 1] = { key = key, name = info.name, category = info.category }
        end
    end
    return out
end

-- True if this row key is already blacklisted.
function Blacklist:Has(key)
    local store = EasyFind and EasyFind.db and EasyFind.db.blacklist
    return type(store) == "table" and key ~= nil and store[key] ~= nil
end

function Blacklist:ImportList(list, skipExisting)
    if type(list) ~= "table" or not (EasyFind and EasyFind.db) then return 0 end
    if type(EasyFind.db.blacklist) ~= "table" then
        EasyFind.db.blacklist = {}
    end
    local n = 0
    for i = 1, #list do
        local r = list[i]
        if r and r.key then
            if not (skipExisting and EasyFind.db.blacklist[r.key]) then
                EasyFind.db.blacklist[r.key] = { name = r.name or r.key, category = r.category }
                n = n + 1
            end
        end
    end
    blacklistCount = nil
    return n
end

-- Learned picks: choosing a result after typing a query teaches the ranking,
-- so that result surfaces on top the next time the same query is typed (below
-- explicit aliases, which are deliberate and must win). Same identity scheme
-- as aliases/shortkeys/blacklist: one stable key per row via GetEntryKey.
-- Stored as db.queryLearn[query] = { key, n, at, w, snapshot?, prev, last }:
-- the top-level fields are the pick that ranks first for the query, prev
-- holds up to two more picks in rank order, each { key, n, at, w,
-- snapshot? }, and last is the time of the latest pick (LRU cap). Rank is
-- frecency, the rule launchers use: every pick adds one to a weight w that
-- halves for each week the row goes unpicked, so a row chosen often stays
-- first through an occasional stray pick, while a row chosen once and then
-- abandoned fades under newer choices. Between rows picked equally often
-- the more recent one ranks first. Map rows carry a snapshot like aliases
-- do, so a learned map pick renders as captured.
local Learned = {}
ns.Learned = Learned

local LEARN_CAP = 200
local LEARN_PICKS_MAX = 3
local LEARN_HALF_LIFE = 7 * 86400

-- The weight a pick carries now: what it had when last picked, halved for
-- every week since. Exponential decay keeps the order between two picks
-- the same no matter when it is read, so ranking once at write time is exact.
local function PickScore(p, now)
    local w = p.w or p.n or 1
    local age = now - (p.at or now)
    if age <= 0 then return w end
    return w * 2 ^ (-age / LEARN_HALF_LIFE)
end

local function TrimLearned(store)
    local count = 0
    for _ in pairs(store) do count = count + 1 end
    while count > LEARN_CAP do
        local oldestQuery, oldestAt
        for query, rec in pairs(store) do
            local at = rec.last or rec.at or 0
            if not oldestAt or at < oldestAt then
                oldestAt = at
                oldestQuery = query
            end
        end
        store[oldestQuery] = nil
        count = count - 1
    end
end

function Learned:RecordPick(data, typedQuery)
    if not (EasyFind and EasyFind.db) then return end
    if EasyFind.db.learnFromPicks == false then return end
    local query = normalize(strtrim(typedQuery or ""))
    if query == "" then return end
    local key = Aliases:GetEntryKey(data)
    if not key then return end
    if type(EasyFind.db.queryLearn) ~= "table" then
        EasyFind.db.queryLearn = {}
    end
    local store = EasyFind.db.queryLearn
    local now = time()
    local rec = store[query]
    -- Every pick the query knows, then the one just made (bumped if it is
    -- one of them), re-ranked by frecency and capped.
    local picks = {}
    if rec and rec.key then
        picks[1] = { key = rec.key, n = rec.n, at = rec.at, w = rec.w, snapshot = rec.snapshot }
        for i = 1, #(rec.prev or {}) do picks[#picks + 1] = rec.prev[i] end
    end
    -- A pick for a kind of place stands for the nearest of its kind, so
    -- one is kept per kind: the query's others of it go.
    local kind = data.mapSearchResult and data.category and ns.MapSearch and ns.MapSearch.IsKindQuery
        and ns.MapSearch:IsKindQuery(query) and data.category
    if kind then
        for i = #picks, 1, -1 do
            local s = picks[i].snapshot
            if picks[i].key ~= key and s and s.mapSearchResult and s.category == kind then
                table.remove(picks, i)
            end
        end
    end
    local made
    for i = 1, #picks do
        if picks[i].key == key then made = picks[i] break end
    end
    if made then
        made.w = PickScore(made, now) + 1
        made.n = (made.n or 0) + 1
        made.at = now
        made.snapshot = Aliases:BuildSnapshot(data) or made.snapshot
    else
        made = { key = key, n = 1, at = now, w = 1, snapshot = Aliases:BuildSnapshot(data) }
        picks[#picks + 1] = made
    end
    tsort(picks, function(a, b)
        local sa, sb = PickScore(a, now), PickScore(b, now)
        if sa ~= sb then return sa > sb end
        if (a.at or 0) ~= (b.at or 0) then return (a.at or 0) > (b.at or 0) end
        return a == made and b ~= made
    end)
    local lead = picks[1]
    local prev
    for i = 2, LEARN_PICKS_MAX do
        if picks[i] then
            prev = prev or {}
            prev[#prev + 1] = picks[i]
        end
    end
    store[query] = { key = lead.key, n = lead.n, at = lead.at, w = lead.w, snapshot = lead.snapshot,
        prev = prev, last = now }
    TrimLearned(store)
    WarmKeys()
end

---Returns the entry learned for this (already-normalized) query, or nil.
---Exact match wins; otherwise a prefix relation in either direction counts
---("glad mo" surfaces the pick learned under "glad mount", and typing past
---it to "glad mounts" keeps it). The longest learned query wins ties.
---Typing LESS than a learned query only counts from 4 characters: shorter
---fragments ("gl") are on the way to too many things for one taught habit
---to own them, and the natural ranking should win there. Typing past a
---learned query has no such floor -- it is always at least as specific as
---what was taught.
local LEARN_PREFIX_MIN = 4

-- Typing PAST a learned query keeps its pick only while the pick still
-- matches what was typed: a launcher ranks a remembered choice first among
-- the rows the text matches, it never keeps showing a row the text has
-- left behind ("rated battlegrounds (premade)" is not "Well Decorated").
-- Name and keyword scoring are the search's own, so "still matches" means
-- exactly what a natural hit means. Without a scorer (unit stubs) the pick
-- is kept.
local function LearnedStillMatches(entry, queryLower)
    local db = ns.Database
    if not (db and db.ScoreName) then return true end
    local nameLower = (entry.nameLower or entry.name or ""):lower()
    if nameLower == "" then return true end
    local words = {}
    for w in queryLower:gmatch("%S+") do words[#words + 1] = w end
    if db:ScoreName(nameLower, queryLower, #queryLower, words) > 0 then return true end
    local kws = entry.keywordsLower or entry.keywords or entry.kwLower
    if kws and db.ScoreKeywords
       and db:ScoreKeywords(kws, queryLower, #queryLower, words) > 0 then
        return true
    end
    return false
end

-- The record a query resolves to (exact, else the prefix relation above),
-- the query it is stored under, and whether the typed text runs past it.
local function ResolveRecord(store, queryLower)
    local rec, learnedQuery, typedPast = store[queryLower], queryLower, false
    if not rec and #queryLower >= 2 then
        local bestLen = 0
        for storedQuery, storedRec in pairs(store) do
            local ll, ql = #storedQuery, #queryLower
            if ll > bestLen and ll ~= ql and (ql > ll or ql >= LEARN_PREFIX_MIN) then
                -- A plain find at position 1: "is a prefix", no substrings.
                local isPrefix
                if ll < ql then isPrefix = sfind(queryLower, storedQuery, 1, true) == 1
                else isPrefix = sfind(storedQuery, queryLower, 1, true) == 1 end
                if isPrefix then
                    bestLen = ll
                    rec = storedRec
                    learnedQuery = storedQuery
                    typedPast = ql > ll
                end
            end
        end
    end
    if not rec or not rec.key then return nil end
    return rec, learnedQuery, typedPast
end

function Learned:GetBoost(queryLower)
    if not (EasyFind and EasyFind.db) then return nil end
    if EasyFind.db.learnFromPicks == false then return nil end
    local store = EasyFind.db.queryLearn
    if type(store) ~= "table" then return nil end
    local rec, _, typedPast = ResolveRecord(store, queryLower)
    if not rec then return nil end
    -- The search run asks: a first keying of every row spreads over slices.
    Aliases:BuildKeyIndexSliced()
    local entry = SavedEntry(rec.key, rec.snapshot)
    if entry and typedPast and not LearnedStillMatches(entry, queryLower) then
        return nil
    end
    -- The query's other picks, in rank order, still matching what was typed.
    local extras
    if entry and rec.prev then
        for i = 1, #rec.prev do
            local p = rec.prev[i]
            local e = SavedEntry(p.key, p.snapshot)
            if e and e ~= entry and not (typedPast and not LearnedStillMatches(e, queryLower)) then
                extras = extras or {}
                extras[#extras + 1] = e
            end
        end
    end
    -- A pick whose target this client lacks stays out, as the entry
    -- itself does; the next pick in rank takes the lead.
    if extras then
        for i = #extras, 1, -1 do
            local e = extras[i]
            if e.available and not e.available() then table.remove(extras, i) end
        end
    end
    if entry and entry.available and not entry.available() then
        entry = extras and table.remove(extras, 1) or nil
    end
    if extras and #extras == 0 then extras = nil end
    return entry, extras
end

---The query this row is remembered under when the given text is typed
---(resolved the way GetBoost resolves it), or nil when the row is not one
---of that query's picks. The context menu's Forget this pick row shows
---exactly when this answers.
function Learned:FindPick(data, typedQuery)
    if not (EasyFind and EasyFind.db) then return nil end
    local store = EasyFind.db.queryLearn
    if type(store) ~= "table" then return nil end
    local key = Aliases:GetEntryKey(data)
    local query = normalize(strtrim(typedQuery or ""))
    if not key or query == "" then return nil end
    local rec, learnedQuery = ResolveRecord(store, query)
    if not rec then return nil end
    if rec.key == key then return learnedQuery end
    for i = 1, #(rec.prev or {}) do
        if rec.prev[i].key == key then return learnedQuery end
    end
    return nil
end

---Drops one row from the picks remembered for the typed text (a misclick,
---or a habit that changed), so it falls back to its natural rank at once.
---The other picks keep their order; a record left with no picks goes away.
---Returns true when something was forgotten.
function Learned:Forget(data, typedQuery)
    local learnedQuery = self:FindPick(data, typedQuery)
    if not learnedQuery then return false end
    local store = EasyFind.db.queryLearn
    local rec = store[learnedQuery]
    local key = Aliases:GetEntryKey(data)
    local picks = {}
    if rec.key ~= key then
        picks[1] = { key = rec.key, n = rec.n, at = rec.at, w = rec.w, snapshot = rec.snapshot }
    end
    for i = 1, #(rec.prev or {}) do
        if rec.prev[i].key ~= key then picks[#picks + 1] = rec.prev[i] end
    end
    local lead = picks[1]
    if not lead then
        store[learnedQuery] = nil
        return true
    end
    local prev
    for i = 2, #picks do
        prev = prev or {}
        prev[#prev + 1] = picks[i]
    end
    store[learnedQuery] = { key = lead.key, n = lead.n, at = lead.at, w = lead.w, snapshot = lead.snapshot,
        prev = prev, last = rec.last }
    return true
end

function Learned:ClearAll()
    if EasyFind and EasyFind.db then EasyFind.db.queryLearn = {} end
end

local function ScoreDesc(a, b) return a.score > b.score end

---Returns aliases matching the (already-lowered) query, best match first.
---An alias is scored against the query with the SAME name scorer the rest
---of search uses (Database:ScoreName -- exact, prefix, word-boundary,
---substring, initials, fuzzy typo tolerance with its length thresholds).
---Being an alias decides how high the row is boosted, never whether it
---matches, so aliases get the identical spell protection result names do:
---typos hit at the scorer's tolerance (5+ char queries, name within the
---edit window), gibberish past the alias scores zero and drops the boost,
---and an exact alias outscores a prefix one (GitHub #20).
---Non-exact matches honour the search's 2-character minimum; an exact
---alias fires at any length so a 1-character alias keeps working.
---Nil if no matches or no query.
---@param queryLower string?
---@return { data: table, alias: AliasInfo, score: number }[]?
function Aliases:GetMatches(queryLower)
    if not queryLower or queryLower == "" then return nil end
    if not EasyFind or not EasyFind.db or not EasyFind.db.aliases then return nil end
    local db = ns.Database
    if not (db and db.ScoreName) then return nil end
    local qLen = #queryLower
    local out
    for storedKey, info in pairs(EasyFind.db.aliases) do
        local score
        if storedKey == queryLower or qLen >= 2 then
            score = db:ScoreName(storedKey, queryLower, qLen)
        end
        if score and score > 0 then
            -- Category aliases resolve to a marker the query pipeline
            -- expands into the nearest rows of that category at inject
            -- time; there is no single row to look up here.
            local mapCat = info.key and info.key:match("^mapcat:(.+)$")
            local entry
            if mapCat then
                entry = { mapCategoryAlias = mapCat, name = info.name }
            else
                entry = Aliases:FindEntryByKey(info.key)
            end
            -- An alias to an entry this client lacks stays out, as the
            -- entry itself does.
            if entry and not (entry.available and not entry.available()) then
                out = out or {}
                tinsert(out, { data = entry, alias = info, score = score })
            end
        end
    end
    if out and #out > 1 then tsort(out, ScoreDesc) end
    return out
end

return Aliases
