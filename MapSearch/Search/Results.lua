local _, ns = ...

local MapSearch = ns.MapSearch
local Utils = ns.Utils
local Search = ns.MapSearchSearch
local L = ns.L

local pairs, ipairs = Utils.pairs, Utils.ipairs
local tinsert, tsort, tremove, tconcat = Utils.tinsert, Utils.tsort, Utils.tremove, Utils.tconcat
local slower = Utils.slower
local mmin, mmax = Utils.mmin, Utils.mmax
local wipe = wipe

local GetBestMapForUnit = C_Map.GetBestMapForUnit

local GetCategoryIcon = Search.GetCategoryIcon
local GetMapPinKey = Search.GetMapPinKey
local FlightPathsEnabledAnywhere = Search.FlightPathsEnabledAnywhere
local WipeScratchTables = Search.WipeScratchTables
local GetNameLower = Search.GetNameLower
local PreparePOI = Search.PreparePOI
local POICouldMatch = Search.POICouldMatch
local BuildEntranceLookup = Search.BuildEntranceLookup
local EnrichZoneWithEntrance = Search.EnrichZoneWithEntrance
local AppendLocalSearchSources = Search.AppendLocalSearchSources
local AppendWorldStaticLocations = Search.AppendWorldStaticLocations
local AppendZoneSearchResults = Search.AppendZoneSearchResults
local AppendGlobalInstanceSearchSources = Search.AppendGlobalInstanceSearchSources
local AppendAlwaysFindableLocations = Search.AppendAlwaysFindableLocations
local AppendSubzones = Search.AppendSubzones
local ReleaseGlobalMapCaches = Search.ReleaseGlobalMapCaches
local CollectMapGarbage = Search.CollectMapGarbage

local reuseAllPOIs = Search.reuseAllPOIs
local reuseZoneNames = Search.reuseZoneNames
local reuseExistingNames = Search.reuseExistingNames
local reuseFilteredResults = Search.reuseFilteredResults
local reusePinnedKeys = Search.reusePinnedKeys
local reusePinned = Search.reusePinned
local reuseFiltered = Search.reuseFiltered
local reuseSearchResults = Search.reuseSearchResults
local reuseSearchSeen = Search.reuseSearchSeen
local reuseSearchDuplicates = Search.reuseSearchDuplicates
local reuseUISearchPOIs = Search.reuseUISearchPOIs
local reuseUISearchExistingNames = Search.reuseUISearchExistingNames
local reuseUISearchZoneNames = Search.reuseUISearchZoneNames
local reuseUISearchFiltered = Search.reuseUISearchFiltered
local reuseUISearchResults = Search.reuseUISearchResults
local reuseUISearchResultData = Search.reuseUISearchResultData
local reuseFreshRows = Search.reuseFreshRows
local reuseUIFreshRows = Search.reuseUIFreshRows
local reuseUIScored = Search.reuseUIScored
local reuseUICategoryRows = Search.reuseUICategoryRows
local reuseUICategoryData = Search.reuseUICategoryData
local reuseUIHereEntrances = {}
local UI_MAP_RESULT_CAP = Search.UI_MAP_RESULT_CAP

local function RequestUISearchGlobalInstances(self)
    if not self.RequestGlobalInstanceCache then return end
    if Search.uiGlobalInstanceRefreshPending then
        self:RequestGlobalInstanceCache()
        return
    end

    Search.uiGlobalInstanceRefreshPending = true
    self:RequestGlobalInstanceCache(function(ready)
        Search.uiGlobalInstanceRefreshPending = nil
        if ready and ns.MapSearch.ResetSearchPoisCache then ns.MapSearch.ResetSearchPoisCache() end
        if ready and ns.Search and ns.Search.RefreshActiveSearch then
            ns.Search:RefreshActiveSearch()
        end
    end)
end

-- Every spot a provider's row stands for (places(row)), as map places of
-- the row's name and category, read once per row.
local function ProviderSpots(p, d)
    local ok, list = Utils.Unsliced(pcall, p.places, d)
    if not (ok and type(list) == "table") then return nil end
    local spots
    for i = 1, #list do
        local s = list[i]
        if type(s) == "table" and s.mapID and s.x and s.y then
            local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(s.mapID)
            spots = spots or {}
            spots[#spots + 1] = { name = d.name, category = p.category, icon = s.icon or d.icon, providerRow = d,
                mapID = s.mapID, coordMapID = s.mapID, x = s.x, y = s.y, step = s.step, destName = s.name,
                zoneName = info and info.name or nil }
        end
    end
    return spots
end
MapSearch.ProviderSpots = ProviderSpots

local function AnySpotOn(spots, mapID)
    for i = 1, #spots do
        if spots[i].coordMapID == mapID then return true end
    end
    return false
end

-- Rows of extensions whose provider knows where a row is (place(row) ->
-- { name, mapID, x, y, step }, or places(row), every spot it stands for):
-- offered to the map search by name and keywords, the spot asked for when
-- one is picked. onlyMap: those the row says are on that map. One map row
-- per search row, kept across queries; its spots fold under it as
-- same-named places do. Its water (areas) and its list (children) go
-- with it (MINOR 17).
local providerPOIs = setmetatable({}, { __mode = "k" })

-- A provider with water or a list (MINOR 17) loads its rows for the map's
-- search too, when eager or one of its words is typed: the bar's words
-- never ran it there. Its rows join a frame after they come.
local loadingForMap = {}
local function LoadForMap(p, query)
    local Database = ns.Database
    if loadingForMap[p.key] or not (Database and Database.IsDynamicProviderLoaded)
       or Database:IsDynamicProviderLoaded(p.key) then return end
    local wanted = p.eager
    if not wanted and p.words then
        local padded = " " .. slower(query) .. " "
        for i = 1, #p.words do
            if padded:find(" " .. p.words[i] .. " ", 1, true) then wanted = true break end
        end
    end
    if not wanted then return end
    loadingForMap[p.key] = true
    Database:EnsureDynamicProviderLoaded(p.key, function()
        loadingForMap[p.key] = nil
        Utils.SafeAfter(0, function()
            if ns.MapTab and ns.MapTab.RefreshSearch then ns.MapTab:RefreshSearch() end
        end)
    end)
end

-- Each placed provider's rows, kept between queries until its rows change
-- (Database.rowsGen): one walk of the whole search data per query, two to
-- six of them per map tab search, was a part of its 150-550 ms frames.
local providerRows = {}   -- category -> { gen, rows }
local wantedOrder = {}

-- Every category's rows generation summed: changes when any category's
-- rows do (Database.rowsGen).
local function GensTotal(gens)
    local total = 0
    for _, g in pairs(gens) do total = total + g end
    return total
end

local function KeepProviderRows(wanted, data)
    local gens = ns.Database.rowsGen or {}
    local stale
    for category in pairs(wanted) do
        local kept = providerRows[category]
        if not kept or kept.gen ~= gens[category] then
            stale = stale or {}
            stale[category] = { gen = gens[category], rows = {} }
        end
    end
    if not stale then return end
    -- A provider reloading during a pause shrinks the data under the walk
    -- (a row read past its end, rows shifted behind it skipped): walked
    -- again while any category's rows changed during it.
    local settled = false
    for _ = 1, 3 do
        local before = GensTotal(gens)
        for category, s in pairs(stale) do
            s.gen = gens[category]
            wipe(s.rows)
        end
        for i = 1, #data do
            if i % 512 == 0 then Utils.SliceCheckpoint() end
            local d = data[i]
            local s = d and d.category and stale[d.category]
            -- A row that is no place (a list of things, not one of them) stays out.
            if s and d.name and not d.noPlace then s.rows[#s.rows + 1] = d end
        end
        if GensTotal(gens) == before then
            settled = true
            break
        end
    end
    -- Still changing: these rows serve this query, walked again at the next.
    for category, s in pairs(stale) do
        if not settled then s.gen = false end
        providerRows[category] = s
    end
end

-- One provider row's map row, made once and kept; into fresh where onlyMap
-- (nil: everywhere) has it.
local function AppendProviderRow(fresh, p, d, onlyMap)
    local poi = providerPOIs[d]
    if not poi then
        poi = { category = p.category, providerRow = d, placeOf = p.place, areasOf = p.areas,
                childrenOf = p.children }
        if p.places then poi.spots = ProviderSpots(p, d) end
        providerPOIs[d] = poi
    end
    local here = not onlyMap or d.mapID == onlyMap
    if onlyMap and poi.spots then here = AnySpotOn(poi.spots, onlyMap) end
    -- A row with water or a list counts on the continent its zone lies on.
    if not here and d.mapID and (p.areas or p.children) then
        here = ns.MapUtils.GetZoneUnderAncestor(d.mapID, onlyMap) ~= nil
    end
    if not here then return end
    if poi.name ~= d.name then poi.name, poi.nameLower, poi.nameNorm, poi.searchMask = d.name, nil, nil, nil end
    if poi.keywords ~= d.keywords then poi.keywords, poi.kwLower, poi.searchMask = d.keywords, nil, nil end
    poi.icon, poi.matchNote, poi.allInstances = d.icon, p.label, nil
    -- A row with water or a list is listed under its map's continent and zone.
    if p.areas or p.children then
        poi.mapID, poi.level, poi.note, poi.wholeZone = d.mapID, d.level, d.note, d.wholeZone
        poi.noteState = d.noteState
        if d.note then poi.matchNote = nil end
    end
    fresh[#fresh + 1] = poi
end

local function AppendProviderRows(fresh, query, onlyMap)
    local Extensions, data = ns.Extensions, ns.Database and ns.Database.uiSearchData
    if not (Extensions and Extensions.Providers and data and query and #query >= 2) then return end
    local wanted
    wipe(wantedOrder)
    for _, p in pairs(Extensions.Providers.byKey) do
        if p.place or p.places then
            wanted = wanted or {}
            if not wanted[p.category] then wantedOrder[#wantedOrder + 1] = p.category end
            wanted[p.category] = p
            if p.areas or p.children then LoadForMap(p, query) end
        end
    end
    if not wanted then return end
    tsort(wantedOrder)
    KeepProviderRows(wanted, data)
    for c = 1, #wantedOrder do
        local p = wanted[wantedOrder[c]]
        local rows = providerRows[p.category].rows
        for i = 1, #rows do
            if i % 256 == 0 then Utils.SliceCheckpoint() end
            if rows[i].name then AppendProviderRow(fresh, p, rows[i], onlyMap) end
        end
    end
end

-- The spot a provider's row stands for, asked for as the row is picked
-- or offered to the GPS; kept a few seconds. destName: what the
-- destination is called, the row keeping its own name.
function MapSearch.ResolvePlace(data)
    if not (data and data.placeOf) then return data end
    local now = GetTime()
    if data.placedAt and now - data.placedAt < 5 then return data end
    data.placedAt = now
    local ok, place = Utils.Unsliced(pcall, data.placeOf, data.providerRow)
    if ok and type(place) == "table" and place.mapID and place.x and place.y then
        data.mapID, data.coordMapID, data.x, data.y = place.mapID, place.mapID, place.x, place.y
        data.step, data.destName = place.step, place.name
        local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(place.mapID)
        data.zoneName = info and info.name or nil
    else
        -- No spot: a row that names its own map keeps it (its place in the list).
        local own = data.providerRow and data.providerRow.mapID
        data.mapID, data.coordMapID, data.x, data.y, data.step, data.destName = own, nil, nil, nil, nil, nil
    end
    return data
end

-- Pure result computation: takes a query and a global-mode flag, returns the
-- ranked + filtered + pin-merged result list. No rendering. Safe to call
-- from MapTab or any other renderer that wants both local and global sets.
-- Temporarily sets the module-level `Search.isGlobalSearch` so transitively-called
-- helpers (SearchZones, GetGlobalInstanceCache, ...) see the requested mode.
function MapSearch:BuildResults(text, isGlobal, skipPins)
    local savedGlobalFlag = Search.isGlobalSearch
    Search.isGlobalSearch = isGlobal and true or false

    -- Search for zones (works for both local and global mode). Local mode
    -- self-scopes to the viewed map's children plus the viewed map itself,
    -- so this runs from any view, not just continents: searching a zone's
    -- own name while viewing it (or one of its subzones) must match.
    local zoneMatches = self:SearchZones(text)

    wipe(reuseAllPOIs)
    wipe(reuseZoneNames)
    wipe(reuseFreshRows)
    local allPOIs = reuseAllPOIs
    local zoneNames = reuseZoneNames
    -- Zone and creature rows: a set of their own per query, so scored
    -- fresh beside the cached rest.
    local fresh = reuseFreshRows

    local groupedZones = self:GroupZonesByParent(zoneMatches)
    AppendZoneSearchResults(fresh, zoneNames, groupedZones)

    -- Global search: zones + dungeon/raid/delve entrances (skip service POIs)
    --
    -- Instances get ONE authoritative source: the global instance cache.
    -- Dungeon-type zone results from SearchZones are suppressed when the
    -- cache covers them. Cache entries are promoted to zone-style display
    -- (with full breadcrumb paths) using a mapID-to-path lookup.
    if isGlobal then
        AppendGlobalInstanceSearchSources(self, allPOIs, zoneNames, fresh)
        AppendAlwaysFindableLocations(self, allPOIs, zoneNames, MapSearch.ViewedMapID())
        AppendSubzones(self, allPOIs, zoneNames, MapSearch.ViewedMapID(), text)
        if self.AppendNpcRows then self.AppendNpcRows(fresh, zoneNames, text) end
        AppendProviderRows(fresh, text, nil)

        if FlightPathsEnabledAnywhere() then
            local allFMs = self:ScanAllFlightMasters()
            for i = 1, #allFMs do
                local fm = allFMs[i]
                fm.score = nil
                fm.duplicateKey = nil
                fm.allInstances = nil
                if not zoneNames[GetNameLower(fm)] then
                    allPOIs[#allPOIs + 1] = fm
                end
            end
        end
    else
        wipe(reuseExistingNames)
        local existingNames = reuseExistingNames
        local dungeonEntrances = AppendLocalSearchSources(self, allPOIs, existingNames, zoneNames, nil, false)
        if self.AppendNpcRows then
            self.AppendNpcRows(fresh, existingNames, text, MapSearch.ViewedMapID())
        end
        AppendProviderRows(fresh, text, MapSearch.ViewedMapID())

        local entranceLookup = BuildEntranceLookup(dungeonEntrances)
        for _, poi in ipairs(fresh) do
            if poi.isZone and poi.zoneMapID then
                local entrance = entranceLookup[GetNameLower(poi)]
                if entrance then
                    EnrichZoneWithEntrance(poi, entrance)
                end
            end
        end

        -- Local mode normally only sees POIs in the current zone, so
        -- abbreviations like "rfc" -> Ragefire Chasm fall flat unless
        -- the player happens to be standing in Orgrimmar. The UI search
        -- bar always pulls the global instance cache; the map search
        -- bar should match that for consistency. Add globally-cached
        -- dungeon / raid / delve entrances as additional candidates so
        -- a name or abbreviation hit surfaces them regardless of
        -- current zone. They still get scored alongside local POIs.
    end

    local results = self:SearchPOIs(allPOIs, text, fresh)

    -- Blacklist rides the existing filter copy-loops in both branches:
    -- same single suppression predicate as main search (ns.Blacklist).
    local blacklistActive = ns.Blacklist and ns.Blacklist:HasAny()

    -- Apply global search filters (zones / dungeons / raids / delves)
    if isGlobal then
        local filters = EasyFind.db.globalSearchFilters
        wipe(reuseFilteredResults)
        local filteredResults = reuseFilteredResults
        for _, r in ipairs(results) do
            local dominated = false
            if blacklistActive and ns.Blacklist:Contains(r) then
                dominated = true
            elseif (r.isZone or r.category == "subzone") and filters.zones == false then
                dominated = true
            elseif r.category == "dungeon" and filters.dungeons == false then
                dominated = true
            elseif r.category == "raid" and filters.raids == false then
                dominated = true
            elseif r.category == "delve" and filters.delves == false then
                dominated = true
            end
            if not dominated then
                tinsert(filteredResults, r)
            end
        end
        results = filteredResults
    else
        -- Drop any POI whose filter bucket is disabled. Bucketing (including
        -- flightmaster -> flightpath, kept separate from travel) lives in
        -- GetFilterBucket so every filter surface agrees on one mapping.
        local filters = EasyFind.db.localSearchFilters
        wipe(reuseFilteredResults)
        local filteredResults = reuseFilteredResults
        for _, r in ipairs(results) do
            if ns.MapSearch.PassesFilter(r, filters)
               and not (blacklistActive and ns.Blacklist:Contains(r)) then
                tinsert(filteredResults, r)
            end
        end
        results = filteredResults
    end

    -- Prepend pinned items with header (always shown at top regardless of query).
    -- Callers that render their own pinned section (e.g. MapTab) pass skipPins.
    local pins = not skipPins and EasyFind.db.pinnedMapItems or nil
    if pins and #pins > 0 then
        wipe(reusePinnedKeys)
        wipe(reusePinned)
        local pinnedKeys = reusePinnedKeys
        local pinned = reusePinned
        -- Header row
        tinsert(pinned, { isPinHeader = true, name = L["HEADER_PINNED"] })
        if not EasyFind.db.mapPinsCollapsed then
            for _, pin in ipairs(pins) do
                local copy = {}
                for k, v in pairs(pin) do copy[k] = v end
                copy.isPinned = true
                tinsert(pinned, copy)
                pinnedKeys[GetMapPinKey(pin)] = true
            end
        else
            for _, pin in ipairs(pins) do
                pinnedKeys[GetMapPinKey(pin)] = true
            end
        end
        wipe(reuseFiltered)
        local filtered = reuseFiltered
        for _, r in ipairs(results) do
            if not pinnedKeys[GetMapPinKey(r)] then
                tinsert(filtered, r)
            end
        end
        for _, r in ipairs(filtered) do
            tinsert(pinned, r)
        end
        results = pinned
    end

    Search.isGlobalSearch = savedGlobalFlag
    return results
end

-- Per-query cache for SearchPOIs, mirrors the SearchZones cache. Keeps
-- recent queries so backspace re-hits cached results instead of doing
-- a fresh scan. Extension of the last query still narrows from its
-- match set.
local SEARCH_CACHE_MAX = 32
local searchPoisCache = {
    local_  = { entries = {}, order = {}, lastQuery = "", lastCategory = nil },
    global_ = { entries = {}, order = {}, lastQuery = "", lastCategory = nil },
    ui_     = { entries = {}, order = {}, lastQuery = "", lastCategory = nil },
}
-- Names' and keywords' scores by text for one SearchPOIs, per query (the
-- steered and placed cuts are queries too): places repeat both (Retail's
-- 2,066 world places hold 15 names and 66 keywords).
local poiTextScores, poiTextFree = {}, {}

local function ResetSearchPoisCache()
    for _, c in pairs(searchPoisCache) do
        wipe(c.entries); wipe(c.order); c.lastQuery = ""; c.lastCategory = nil
    end
end
ns.MapSearch.ResetSearchPoisCache = ResetSearchPoisCache

local function ClearMapSearchScratch()
    WipeScratchTables()
end

function MapSearch:TrimSearchMemory()
    if self.ResetSearchZonesCache then self.ResetSearchZonesCache() end
    ResetSearchPoisCache()
    poiTextScores, poiTextFree = {}, {}
    ReleaseGlobalMapCaches()
    Search.ClearLocalCaches()
    ClearMapSearchScratch()
    CollectMapGarbage()
end

function MapSearch:ReleaseIdleSearchMemory()
    ReleaseGlobalMapCaches()
    Search.ClearLocalCaches()
    ClearMapSearchScratch()
    CollectMapGarbage()
end

-- Equal matches nearest first: the player's spot, taken once a search, and
-- each place's world spot, kept beside it.
local GetPlayerMapPosition, GetWorldPosFromMapPos = C_Map.GetPlayerMapPosition, C_Map.GetWorldPosFromMapPos
local FAR = math.huge
local worldSpots = setmetatable({}, { __mode = "k" })
local nearOf = setmetatable({}, { __mode = "k" })

local function WorldSpot(poi)
    local m, x, y = poi.coordMapID or poi.entranceMapID or poi.mapID, poi.x, poi.y
    if not (m and x and y) then return nil end
    local s = worldSpots[poi]
    if not (s and s.m == m and s.x == x and s.y == y) then
        s = { m = m, x = x, y = y }
        local ok, ci, pos = pcall(GetWorldPosFromMapPos, m, CreateVector2D(x, y))
        if ok and ci and pos then s.ci, s.wx, s.wy = ci, pos:GetXY() end
        worldSpots[poi] = s
    end
    return s.ci, s.wx, s.wy
end

-- A spot of the other side's: behind its guards.
local Hostile = MapSearch.OtherFaction

-- A folded place's nearest spot of the player's faction or none; the
-- nearest in an enemy capital only when it has no other.
local function Nearest(poi, pci, px, py)
    local d, enemy, usable = FAR, FAR, false
    local list = poi.allInstances
    for i = 1, list and #list or 1 do
        local spot = list and list[i] or poi
        local hostile = Hostile(spot)
        usable = usable or not hostile
        local ci, wx, wy = WorldSpot(spot)
        if ci == pci then
            local e = (wx - px) ^ 2 + (wy - py) ^ 2
            if hostile then enemy = mmin(enemy, e) else d = mmin(d, e) end
        end
    end
    return usable and d or enemy
end

local playerCI, playerX, playerY
local function TakeDistances(results)
    local m = GetBestMapForUnit("player")
    local pos = m and GetPlayerMapPosition(m, "player")
    local ok, pci, wp
    if pos then ok, pci, wp = pcall(GetWorldPosFromMapPos, m, pos) end
    local px, py
    if ok and pci and wp then px, py = wp:GetXY() else pci = nil end
    playerCI, playerX, playerY = pci, px, py
    for i = 1, #results do
        local r = results[i]
        nearOf[r] = (pci and not r.isZone) and Nearest(r, pci, px, py) or FAR
    end
end

-- The nearest of a folded place's spots stands for the row (its zone, its
-- spot), one outside an enemy capital before any in one; with none on the
-- player's continent, whichever zone the table listed first.
local function NearestInstance(r)
    local list = r.isStatic and r.allInstances
    if not list then return r end
    local best, bd, bh = r, FAR, Hostile(r)
    for i = 1, #list do
        local poi = list[i]
        local hostile, d = Hostile(poi), FAR
        if playerCI then
            local ci, wx, wy = WorldSpot(poi)
            if ci == playerCI then d = (wx - playerX) ^ 2 + (wy - playerY) ^ 2 end
        end
        if (bh and not hostile) or (hostile == bh and d < bd) then best, bd, bh = poi, d, hostile end
    end
    return best
end

-- A row stands in a map when its spot, its entrance or its zone is it.
local function InZone(r, mapID)
    return (r.entranceMapID or r.zoneMapID or r.mapID) == mapID
end

local function POIResultLess(a, b)
    local sa, sb = a.score or 0, b.score or 0
    if sa == sb then
        if a.isZone and not b.isZone then return true end
        if b.isZone and not a.isZone then return false end
        local da, db = nearOf[a] or FAR, nearOf[b] or FAR
        if da ~= db then return da < db end
        local an, bn = a.name or "", b.name or ""
        if #an ~= #bn then return #an < #bn end
        return an < bn
    end
    return sa > sb
end

-- A kind of place asked for (mining trainer, inn, tailoring): its rows on the
-- player's continent lead, nearest first, ahead of a better name match far
-- off (a city's own trainer lost to another city's, 2026-12-08). Rows of the
-- kind score within half the best. dist: row -> squared yards, FAR elsewhere.
local KIND_BAND = 0.5
local kindNear, kindRest, kindDist = {}, {}, nil
local function KindNearLess(a, b)
    local da, db = kindDist[a], kindDist[b]
    if da ~= db then return da < db end
    return POIResultLess(a, b)
end
function MapSearch.NearestKindFirst(results, dist)
    local floor = (results[1] and results[1].score or 0) * KIND_BAND
    wipe(kindNear)
    wipe(kindRest)
    for i = 1, #results do
        local r = results[i]
        if (r.score or 0) >= floor and (dist[r] or FAR) < FAR then
            kindNear[#kindNear + 1] = r
        else
            kindRest[#kindRest + 1] = r
        end
    end
    if #kindNear == 0 then return 0 end
    local top = results[1].score or 0
    kindDist = dist
    tsort(kindNear, KindNearLess)
    kindDist = nil
    for i = 1, #kindNear do results[i] = kindNear[i] end
    for i = 1, #kindRest do results[#kindNear + i] = kindRest[i] end
    return #kindNear, top
end

-- Same-named places fold into one row (every auction house); a creature
-- is one of a kind: five NPCs named Thrall are five rows, each at its own.
local function GetPOIDuplicateKey(poi)
    return (poi.name or "") .. (poi.category or "")
        .. (poi.isZone and (poi.pathPrefix or "") or "")
        .. (poi.npcID and ("#" .. poi.npcID) or "")
end

-- The cache's entry for the query, or the candidates: the last query's
-- pool when this one extends it (narrowed = true), else every poi.
local function ResolveSearchCache(cache, query, matchedCategory, defaultCandidates)
    local cachedHit = cache.entries[query]
    if cachedHit and cachedHit.matchedCategory == matchedCategory then
        cache.lastQuery = query
        cache.lastCategory = matchedCategory
        return cachedHit, nil, false
    end

    if cache.lastQuery ~= ""
       and #query > #cache.lastQuery
       and query:sub(1, #cache.lastQuery) == cache.lastQuery
       and cache.lastCategory == matchedCategory then
        local previous = cache.entries[cache.lastQuery]
        if previous then
            return nil, previous.pool, true
        end
    end

    return nil, defaultCandidates, false
end

local function ClearCachedCandidateScores(candidates)
    for i = 1, #candidates do
        local poi = candidates[i]
        poi.score, poi.duplicateKey, poi.allInstances = nil, nil, nil
    end
end

local function ResetPOITextScores()
    for query, memo in pairs(poiTextScores) do
        wipe(memo.names)
        wipe(memo.lists)
        wipe(memo.single)
        for i = 1, #memo.words do wipe(memo.words[i]) end
        poiTextScores[query] = nil
        poiTextFree[#poiTextFree + 1] = memo
    end
end

-- A keyword list's words joined: a list is replaced, never changed in place.
local kwListKeys = setmetatable({}, { __mode = "k" })

local function ScorePOIForQuery(poi, query)
    if poi.isZone and poi.score then return poi.score end

    local memo = poiTextScores[query]
    if not memo then
        memo = tremove(poiTextFree) or { names = {}, lists = {}, single = {}, words = {} }
        memo.query = query
        poiTextScores[query] = memo
    end
    local nameLower = GetNameLower(poi)
    local score = memo.names[nameLower]
    if not score then
        score = ns.Database:ScoreName(nameLower, query, #query)
        memo.names[nameLower] = score
    end
    if poi.keywords or poi.decoratorWords then
        if not poi.kwLower then PreparePOI(poi) end
        local kws = poi.kwLower
        local key = kwListKeys[kws]
        if not key then
            key = tconcat(kws, "\1")
            kwListKeys[kws] = key
        end
        local kwScore = memo.lists[key]
        if not kwScore then
            kwScore = ns.Database:ScoreKeywords(kws, query, #query, nil, nil, memo)
            memo.lists[key] = kwScore
        end
        score = mmax(score, kwScore)
    end
    -- A creature standing in for a kind's nameless icons ("Repair") scores
    -- as the icon it replaced would.
    local stands = poi.standsFor
    if stands then
        local icons = ns.Npcs and ns.Npcs.iconOf
        for category in pairs(stands) do
            local icon = icons and icons[category]
            if icon then score = mmax(score, ScorePOIForQuery(icon, query)) end
        end
    end
    return score
end

local function AddScoredPOI(results, seen, duplicates, poi, key, score)
    local first = seen[key]
    if first then
        -- The same place again: its set of spots, made at the second.
        local dup = duplicates[key]
        if not dup then
            dup = { first }
            duplicates[key] = dup
        end
        dup[#dup + 1] = poi
        return
    end
    seen[key] = poi
    poi.score = score
    poi.duplicateKey = key
    tinsert(results, poi)
end

-- A place named beside other words ("mailbox durotar", "ek decor", "org
-- repair"): the rows on its maps, the maps inside them too, score the
-- other words as well (MINOR 7). Nil when no word or every word names
-- one; kept for the last query.
local placeFor, placeScope = nil, nil
local mapsInside = {}
local function AddPlaceMaps(set, mapID)
    set[mapID] = true
    local inside = mapsInside[mapID]
    if not inside then
        inside = {}
        for _, child in ipairs(C_Map.GetMapChildrenInfo(mapID, nil, true) or {}) do inside[#inside + 1] = child.mapID end
        mapsInside[mapID] = inside
    end
    for i = 1, #inside do set[inside[i]] = true end
end

local function NameHasWord(nameLower, word)
    for w in nameLower:gmatch("%S+") do
        if w == word then return true end
    end
    return false
end

local function PlaceScope(query)
    if placeFor == query then return placeScope end
    placeFor, placeScope = query, nil
    if not (MapSearch.ZonesNamed and query:find(" ", 1, true)) then return nil end
    local words, isPlace, maps = {}, {}, nil
    for w in query:gmatch("%S+") do words[#words + 1] = w end
    for i = 1, #words do
        local zones = not isPlace[i] and MapSearch:ZonesNamed(words[i])
        for z = 1, zones and #zones or 0 do
            local zone = zones[z]
            isPlace[i] = true
            maps = maps or {}
            AddPlaceMaps(maps, zone.mapID)
            -- The rest of its name typed too (eastern kingdoms).
            for j = 1, #words do
                if not isPlace[j] and NameHasWord(zone.nameLower or "", words[j]) then isPlace[j] = true end
            end
        end
    end
    local rest = {}
    for i = 1, #words do
        if not isPlace[i] then rest[#rest + 1] = words[i] end
    end
    if not maps or #rest == 0 then return nil end
    placeScope = { query = table.concat(rest, " "), maps = maps }
    return placeScope
end

local function InPlace(poi, place)
    if poi.isZone then return false end
    local m = poi.entranceMapID or poi.zoneMapID or poi.mapID
    return m ~= nil and place.maps[m] == true
end

-- The bar's search runs sliced: these walks yield there between slices.
local function AppendNameMatches(results, seen, duplicates, candidates, query, scoped, place)
    for i, poi in ipairs(candidates) do
        if i % 64 == 0 then Utils.SliceCheckpoint() end
        -- A steered row ("dungeon deadmines") scores the cut query too.
        local rec = scoped and (scoped[poi.category] or scoped["@map"])
        local here = place and InPlace(poi, place)
        -- Letter-mask gate BEFORE any scoring call: the map corpus'
        -- version of the UI index's candidate pruning. For a typical
        -- non-map query ("glad mount") this skips nearly every POI with
        -- one band(), which was the main bar's per-keystroke map cost.
        if (poi.isZone and poi.score) or POICouldMatch(poi, rec and rec.query or query)
           or (here and POICouldMatch(poi, place.query)) then
            local score = ScorePOIForQuery(poi, query)
            if rec then score = mmax(score, ScorePOIForQuery(poi, rec.query) - 1) end
            if here then score = mmax(score, ScorePOIForQuery(poi, place.query) - 1) end
            if score >= 50 then
                AddScoredPOI(results, seen, duplicates, poi, GetPOIDuplicateKey(poi), score)
            end
        end
    end
end

local function GetCategoryMatchScore(poi, matchedCategory, relatedCategories)
    if poi.category == matchedCategory then return 150 end
    if relatedCategories then
        for _, category in ipairs(relatedCategories) do
            if poi.category == category then return 100 end
        end
    end
    return 0
end

-- place: only the rows in it, one above the same match elsewhere.
local function AppendCategoryMatches(results, seen, duplicates, pois, matchedCategory, relatedCategories, place)
    if not matchedCategory then return end

    for i, poi in ipairs(pois) do
        if i % 64 == 0 then Utils.SliceCheckpoint() end
        if poi.category and not (place and not InPlace(poi, place)) then
            local key = GetPOIDuplicateKey(poi)
            if not seen[key] then
                local score = GetCategoryMatchScore(poi, matchedCategory, relatedCategories)
                if score > 0 then
                    AddScoredPOI(results, seen, duplicates, poi, key, place and score + 1 or score)
                end
            end
        end
    end
end

local function AttachDuplicateSets(results, duplicates)
    for _, result in ipairs(results) do
        if not result.allInstances and result.duplicateKey and duplicates[result.duplicateKey] then
            result.allInstances = duplicates[result.duplicateKey]
        end
    end
end

-- A provider row's spots fold under it: those on the viewed map in the
-- map's own list, all of them in a global search.
local function AttachProviderSpots(results)
    local viewed = not Search.isGlobalSearch and MapSearch.ViewedMapID()
    for i = 1, #results do
        local r = results[i]
        if r.spots and not r.allInstances then
            r.allInstances = viewed and MapSearch.SpotsOnMap(r.spots, viewed) or r.spots
        end
    end
end

-- The rows with their scores, keys and spot sets, so the same query comes
-- back as it was; and every scored place, the other spots included, for
-- a longer query to narrow over.
local function StoreSearchResults(cache, query, matchedCategory, results, duplicates)
    if #results == 0 then return end
    local rows, scores, keys, sets, anyDup = {}, {}, {}, {}, false
    for i = 1, #results do
        local r = results[i]
        rows[i], scores[i], keys[i], sets[i] = r, r.score, r.duplicateKey, r.allInstances or false
        if duplicates[r.duplicateKey] then anyDup = true end
    end
    local pool = rows
    if anyDup then
        pool = {}
        for i = 1, #rows do
            local dup = duplicates[keys[i]]
            if dup then
                for j = 1, #dup do pool[#pool + 1] = dup[j] end
            else
                pool[#pool + 1] = rows[i]
            end
        end
    end
    if cache.entries[query] == nil then
        cache.order[#cache.order + 1] = query
        if #cache.order > SEARCH_CACHE_MAX then
            local oldest = tremove(cache.order, 1)
            cache.entries[oldest] = nil
        end
    end
    cache.entries[query] = { matchedCategory = matchedCategory, rows = rows, scores = scores, keys = keys,
                             sets = sets, pool = pool }
end

-- Scores pois against query (name, keywords, the matched category), equal
-- matches nearest first; the list is pooled. fresh: rows scored the same
-- way but kept out of the cache (zones and creatures, a set of their own
-- per query). cacheKey: local_, global_ or ui_ (nil: by the search mode;
-- false: none). Also the matched category.
local mapSteer = {}
function MapSearch:SearchPOIs(pois, query, fresh, cacheKey)
    -- av, ab, wsg score as the names the rows hold.
    query = ns.MapUtils.SpreadBattlegrounds(slower(query))
    if ns.Database and ns.Database.NormalizeSearchQuery then
        query = ns.Database:NormalizeSearchQuery(query)
    end
    wipe(reuseSearchResults)
    wipe(reuseSearchSeen)
    wipe(reuseSearchDuplicates)
    ResetPOITextScores()
    local results = reuseSearchResults
    local seen = reuseSearchSeen
    local duplicates = reuseSearchDuplicates

    local matchedCategory = self:GetCategoryMatch(query)
    local relatedCategories = matchedCategory and self:GetRelatedCategories(matchedCategory) or nil
    -- A steering word's rows ("zone stormwind") take the cut query; the
    -- scope opens as the word completes, so nothing narrows from "zon".
    local Steer = ns.SearchSteer
    local scoped = Steer and Steer.Scope(mapSteer, query) and mapSteer.byCategory or nil
    local place = PlaceScope(query)
    local placeCategory = place and self:GetCategoryMatch(place.query)
    local placeRelated = placeCategory and self:GetRelatedCategories(placeCategory) or nil

    if cacheKey == nil then
        if MapSearch.searchUnder then
            cacheKey = false
        else
            cacheKey = Search.isGlobalSearch and "global_" or "local_"
        end
    end
    local cache = cacheKey and searchPoisCache[cacheKey]
    local hit, candidates, narrowed
    if cache then
        hit, candidates, narrowed = ResolveSearchCache(cache, query, matchedCategory, pois)
        if narrowed and (scoped or place) then candidates, narrowed = pois, false end
    else
        candidates = pois
    end
    if hit then
        local rows, scores, keys, sets = hit.rows, hit.scores, hit.keys, hit.sets
        for i = 1, #rows do
            local r = rows[i]
            r.score, r.duplicateKey, r.allInstances = scores[i], keys[i], sets[i] or nil
            results[i], seen[keys[i]] = r, r
        end
    else
        if narrowed then ClearCachedCandidateScores(candidates) end
        AppendNameMatches(results, seen, duplicates, candidates, query, scoped, place)
        AppendCategoryMatches(results, seen, duplicates, pois, placeCategory, placeRelated, place)
        AppendCategoryMatches(results, seen, duplicates, pois, matchedCategory, relatedCategories)
        AttachDuplicateSets(results, duplicates)
        if cache then
            StoreSearchResults(cache, query, matchedCategory, results, duplicates)
            cache.lastQuery = query
            cache.lastCategory = matchedCategory
        end
    end
    if fresh and #fresh > 0 then
        AppendNameMatches(results, seen, duplicates, fresh, query, scoped, place)
        AppendCategoryMatches(results, seen, duplicates, fresh, placeCategory, placeRelated, place)
        AppendCategoryMatches(results, seen, duplicates, fresh, matchedCategory, relatedCategories)
        AttachDuplicateSets(results, duplicates)
        AttachProviderSpots(results)
    end

    -- The player has moved since a cached hit: equal matches ranked again.
    TakeDistances(results)
    tsort(results, POIResultLess)
    local liftN, liftTop = 0, nil
    if self:IsKindQuery(query) then liftN, liftTop = MapSearch.NearestKindFirst(results, nearOf) end
    return results, matchedCategory, liftN, liftTop
end

-- Search for the UI search bar, mirroring the real map search pipeline.
-- Gathers the same POI sources (dynamic, static, entrances, flight masters),
-- runs SearchPOIs with the same scoring, and returns results for UI display.
-- The main bar's @map list in the map tab's two parts: the player's zone
-- first under "This Zone (Zone)", the rest under "Across the World", each
-- part in its own order. entries: the bar's { data, score } rows.
-- A query for a kind of place rather than one (inn, repair, mailbox,
-- hunter trainer): a remembered pick stands for the nearest of its kind.
function MapSearch:IsKindQuery(query)
    query = slower(query or "")
    local _, _, exact = self:GetCategoryMatch(query)
    if exact then return true end
    return self.NpcKindQuery ~= nil and self.NpcKindQuery(query)
end

local splitHere, splitThere = {}, {}
function MapSearch:SplitUIRowsByZone(entries)
    local zone = GetBestMapForUnit("player")
    local info = zone and C_Map.GetMapInfo(zone)
    wipe(splitHere)
    wipe(splitThere)
    local here, there = splitHere, splitThere
    for i = 1, #entries do
        local d = entries[i].data
        if d and zone and (d.mapID == zone or d.zoneMapID == zone) then
            here[#here + 1] = entries[i]
        else
            there[#there + 1] = entries[i]
        end
    end
    local hereLabel = info and info.name and string.format(L["MAP_SECTION_THIS_ZONE_NAMED"], info.name)
        or L["MAP_SECTION_THIS_ZONE"]
    local n = 0
    for _, e in ipairs(here) do
        n = n + 1
        entries[n] = e
        if e.data then e.data.sectionLabel = hereLabel end
    end
    for _, e in ipairs(there) do
        n = n + 1
        entries[n] = e
        if e.data then e.data.sectionLabel = L["MAP_SECTION_ACROSS_WORLD"] end
    end
end

-- A bar row's data from a scored map row. showNear: the row says how far
-- it is (a list of a kind of place, nearest first).
local function FillUIRow(d, r, searchMapID, query, showNear)
    local cat = r.category or "location"
    local near = showNear and nearOf[r]
    d.nearYards = near and near < FAR and near ^ 0.5 or nil
    d.name = r.name
    d.nameLower = GetNameLower(r)
    d.category = cat
    d.icon = r.icon or GetCategoryIcon(cat)
    d.displayID = r.displayID
    d.npcID = r.npcID
    d.spotCount = r.allInstances and #r.allInstances or nil
    d.mapSearchResult = true
    d.mapID = r.mapID or r.zoneMapID or r.entranceMapID or searchMapID
    d.zoneName = r.zoneName or r.pathPrefix
    d.matchNote = r.matchNote
    d.npcTitle = r.npcTitle
    d.npcKind = r.npcKind
    d.levelLow, d.levelHigh = r.levelLow, r.levelHigh
    d.soldName = r.soldName
    d.standsFor = r.standsFor
    d.teachesText = r.teachesText
    d.pathPrefix = r.pathPrefix
    d.x = r.x or r.entranceX
    d.y = r.y or r.entranceY
    -- The map its x and y are on: a hover pins it only there.
    d.coordMapID = r.x and (r.coordMapID or r.mapID) or r.entranceMapID
    d.keywords = r.keywords
    d.query = query
    d.isZone = nil
    d.zoneMapType = r.zoneMapType
    d.zoneMapID = nil
    d.entranceMapID = nil
    d.entranceX = nil
    d.entranceY = nil
    d.entranceIcon = nil
    d.entranceCategory = nil
    d.isDungeonEntrance = nil
    if r.isZone then
        d.isZone = true
        d.zoneMapID = r.zoneMapID
        d.entranceMapID = r.entranceMapID
        d.entranceX = r.entranceX
        d.entranceY = r.entranceY
        d.entranceIcon = r.entranceIcon
        d.entranceCategory = r.entranceCategory
    end
    if r.isDungeonEntrance then
        d.isDungeonEntrance = true
        if not d.entranceMapID then
            d.entranceMapID = r.entranceMapID
        end
    end
end

-- A bar row of its own for a map row given from outside a search (the
-- item sources page): clicked as any map row is, its GPS included.
function MapSearch.UIRowOf(r)
    local d = {}
    FillUIRow(d, r, r.mapID)
    return d
end

-- Each part's ms over the bar's map passes, for the lag probe (it wipes).
-- Frames the sliced pass sat paused are left out.
local uiParts = { at = 0 }
MapSearch.uiParts = uiParts
local function WorkClock()
    return debugprofilestop() - Utils.SlicePausedMs()
end
local function Part(name)
    if not debugprofilestop then return end
    local now = WorkClock()
    uiParts[name] = (uiParts[name] or 0) + now - uiParts.at
    uiParts.at = now
end

-- filters: the buckets kept, by default the search bar's own (nil), none
-- (false), or a surface's own table (the GPS's: the map tab's choices).
function MapSearch:SearchForUI(query, filters, levelLow, levelHigh)
    Search.uiSearchCount = (Search.uiSearchCount or 0) + 1
    Search.uiScoredFor = nil
    if not query or query == "" or #query < 2 then return nil end
    -- No zones yet: asked for, its end repaints the search.
    if self.HasWorldZoneCache and not self:HasWorldZoneCache() then
        if self.BuildWorldZoneCache then self:BuildWorldZoneCache() end
        return nil
    end
    uiParts.at = debugprofilestop and WorkClock() or 0

    -- Use the player's current zone as the local anchor so UI-bar map
    -- results reflect what's actually around them rather than wherever
    -- the WorldMapFrame happens to be viewing.
    local searchMapID = GetBestMapForUnit("player") or (WorldMapFrame and WorldMapFrame:GetMapID())

    -- Gather POIs from both local and global sources in a single pass
    -- so the UI bar shows results regardless of zone scope, matching
    -- how the MapTab surfaces both "This Zone" and "Across the World"
    -- content without asking the user to pick.
    wipe(reuseUISearchPOIs)
    wipe(reuseUISearchExistingNames)
    wipe(reuseUIFreshRows)
    local pois = reuseUISearchPOIs
    local existingNames = reuseUISearchExistingNames
    local fresh = reuseUIFreshRows

    do
        -- Static names stay unmarked: same-named places fold after scoring,
        -- so another zone's weapon master is not hidden behind this zone's.
        local entrances = AppendLocalSearchSources(self, pois, existingNames, nil, searchMapID, false)
        AppendWorldStaticLocations(self, pois, existingNames, searchMapID)
        -- This zone's entrances stand for the world's rows of them (one
        -- Wailing Caverns, not one per map listing it).
        wipe(reuseUIHereEntrances)
        for i = 1, entrances and #entrances or 0 do
            reuseUIHereEntrances[GetNameLower(entrances[i])] = true
        end
    end
    Part("local")

    -- Always also pull in global zone + instance results. Dedup against
    -- existingNames so the local sources take priority for any POI that
    -- exists in both (same ownership rule as MapTab's local-first pass).
    do
        local savedGlobalFlag = Search.isGlobalSearch
        Search.isGlobalSearch = true
        local zoneMatches = self:SearchZones(query)
        Search.isGlobalSearch = savedGlobalFlag
        local groupedZones = self:GroupZonesByParent(zoneMatches)
        wipe(reuseUISearchZoneNames)
        local zoneNames = reuseUISearchZoneNames

        AppendZoneSearchResults(fresh, zoneNames, groupedZones, existingNames)
        Part("zones")

        -- Dungeons / raids / delves use a global map walk. The cache is
        -- built in background slices; first search should never do that walk.
        if self.HasGlobalInstanceCache and self:HasGlobalInstanceCache() then
            AppendGlobalInstanceSearchSources(self, pois, zoneNames, fresh, reuseUIHereEntrances)
        else
            RequestUISearchGlobalInstances(self)
        end
        Part("instances")
        AppendAlwaysFindableLocations(self, pois, existingNames, searchMapID)
        Part("findable")
        AppendSubzones(self, pois, existingNames, searchMapID, query)
        Part("subzones")
        if self.AppendNpcRows then self.AppendNpcRows(fresh, existingNames, query, nil, searchMapID, nil, levelLow, levelHigh) end
        Part("creatures")
    end

    if #pois == 0 and #fresh == 0 then return nil end

    -- The map tab's scoring, under the bar's own narrowing cache.
    local scored, matchedCategory, liftN, liftTop = self:SearchPOIs(pois, query, fresh, "ui_")
    Part("score")
    if not scored or #scored == 0 then return nil end
    -- Kept for a category boost in the same keystroke (GetCategoryResultsForUI).
    wipe(reuseUIScored)
    for i = 1, #scored do reuseUIScored[i] = scored[i] end
    Search.uiScoredFor, Search.uiScoredCategory, Search.uiScoredMapID = query, matchedCategory, searchMapID

    -- Apply the search bar's OWN map buckets (uiMapFilters), independent
    -- of the map tab's cog filters, so the bar can stay lean while the
    -- tab shows everything. Any POI whose bucket is explicitly disabled
    -- (filters[bucket] == false) drops out. Buckets without a saved
    -- value default to enabled, same convention DB_DEFAULTS uses.
    do
        local mtFilters = EasyFind.db.uiMapFilters
        if filters ~= nil then mtFilters = filters or nil end
        -- "This zone only": a category so switched keeps to the player's zone.
        local only = EasyFind.db.mapZoneOnly
        local scoped = only ~= nil and next(only) ~= nil
        if mtFilters or scoped then
            wipe(reuseUISearchFiltered)
            local filtered = reuseUISearchFiltered
            local ZoneOnly = ns.MapSearch.ZoneOnly
            for _, r in ipairs(scored) do
                if (not mtFilters or ns.MapSearch.PassesFilter(r, mtFilters))
                   and not (scoped and ZoneOnly(r) and not InZone(r, searchMapID)) then
                    filtered[#filtered + 1] = r
                end
            end
            scored = filtered
            if #scored == 0 then return nil end
        end
    end

    local results = reuseUISearchResults
    local resultCap = mmin(#scored, UI_MAP_RESULT_CAP)
    local kindQuery = self:IsKindQuery(query)
    for ri = 1, resultCap do
        local r = scored[ri]
        local d = reuseUISearchResultData[ri]
        if not d then
            d = {}
            reuseUISearchResultData[ri] = d
        end
        local src = NearestInstance(r)
        FillUIRow(d, src, searchMapID, query, kindQuery)
        if src ~= r and kindQuery then
            local near = nearOf[r]
            d.nearYards = near and near < FAR and near ^ 0.5 or nil
        end
        d.mapRank, d.mapNear = ri, nearOf[r] or FAR
        local out = results[ri]
        if not out then
            out = {}
            results[ri] = out
        end
        -- A kind's near rows keep the map's nearest-first order in the bar,
        -- which sorts by score first (Shattrath's "Tailoring" led at 1000).
        out.score = ri <= liftN and mmax(r.score or 50, liftTop) or r.score or 50
        out.data = d
    end
    for i = resultCap + 1, #results do
        results[i] = nil
    end
    Part("rows")

    return results
end

-- The nearest rows of one map category (GitHub #21): runs the normal UI map
-- search with the category's canonical keyword (so live scans, static data,
-- and instance caches all participate with the usual local-first ordering)
-- and keeps only rows of that category. Category ALIASES bypass the map
-- bucket filters (an explicit alias must always reach its category, same
-- rule row aliases follow); the default keyword boost passes respectFilters
-- so the user's map buckets still apply. Returned rows are the pooled
-- search tables; callers must copy before retaining them.
local function CategoryCovered(matched, category)
    if not matched then return false end
    if matched == category then return true end
    local related = MapSearch:GetRelatedCategories(matched)
    for i = 1, #related do
        if related[i] == category then return true end
    end
    return false
end

-- A kind's rows away from the player's zone, best first: the player's
-- faction's or neutral ones on this continent nearest first, then those
-- elsewhere as the pass ranked them, then those in enemy capitals.
local awayRows, awayRank, awayNear, awayAt, awaySpot = {}, {}, {}, {}, {}
local function AwayLess(a, b)
    local ra, rb = awayRank[a], awayRank[b]
    if ra ~= rb then return ra < rb end
    local da, db = awayNear[a], awayNear[b]
    if da ~= db then return da < db end
    return awayAt[a] < awayAt[b]
end

local function KeepAway(row, spot, near, at)
    awayRows[#awayRows + 1] = row
    awaySpot[row], awayNear[row], awayAt[row] = spot, near, at
    awayRank[row] = Hostile(spot) and 2 or (near < FAR and 0 or 1)
end

local function WipeAway()
    wipe(awayRows)
    wipe(awayRank)
    wipe(awayNear)
    wipe(awayAt)
    wipe(awaySpot)
end

-- The n-th category row from a scored row's spot, near yards from it.
local function CategoryRow(n, spot, near, mapID, text)
    local d = reuseUICategoryData[n]
    if not d then
        d = {}
        reuseUICategoryData[n] = d
    end
    FillUIRow(d, spot, mapID, text, false)
    d.nearYards = near < FAR and near ^ 0.5 or nil
    -- Its place among them, nearest first: the bar keeps it on equal scores.
    d.mapRank, d.mapNear = n, near
    return d
end

-- text: the keystroke's query; its own map pass (SearchForUI) already
-- scored the category's rows when its query matched the category, so
-- those are read instead of running a pass of their own.
-- respectFilters: the search bar's buckets (true), or a table of its own.
function MapSearch:GetCategoryResultsForUI(category, maxN, respectFilters, localOnly, text)
    if not category then return nil end
    maxN = maxN or 3
    local own = type(respectFilters) == "table" and respectFilters or nil
    if text and Search.uiScoredFor == text and CategoryCovered(Search.uiScoredCategory, category) then
        local filters = own or (respectFilters and EasyFind.db.uiMapFilters)
        local stash, mapID = reuseUIScored, Search.uiScoredMapID
        local playerMapID = GetBestMapForUnit("player")
        wipe(reuseUICategoryRows)
        WipeAway()
        local out, n = reuseUICategoryRows, 0
        -- The current zone's rows first, as the pass ranked them; each
        -- folded place by its nearest spot, as the pass's own rows show it.
        for i = 1, #stash do
            local r = stash[i]
            if (r.category == category or (r.standsFor and r.standsFor[category]))
               and (not filters or MapSearch.PassesFilter(r, filters)) then
                local spot, near = NearestInstance(r), nearOf[r] or FAR
                if playerMapID ~= nil and (spot.mapID or spot.zoneMapID or spot.entranceMapID or mapID) == playerMapID then
                    if n < maxN then
                        n = n + 1
                        out[n] = CategoryRow(n, spot, near, mapID, text)
                    end
                elseif not localOnly then
                    KeepAway(r, spot, near, i)
                end
            end
        end
        tsort(awayRows, AwayLess)
        for i = 1, #awayRows do
            if n >= maxN then break end
            local r = awayRows[i]
            n = n + 1
            out[n] = CategoryRow(n, awaySpot[r], awayNear[r], mapID, text)
        end
        WipeAway()
        return n > 0 and out or nil
    end
    local catDef = ns.MapSearchData and ns.MapSearchData.CATEGORIES
        and ns.MapSearchData.CATEGORIES[category]
    local canonical = catDef and catDef.keywords and catDef.keywords[1] or category
    local rows
    if respectFilters then
        rows = self:SearchForUI(canonical, own)
    else
        rows = self:SearchForUI(canonical, false)
    end
    if not rows then return nil end
    -- Categories fed by the global instance cache (delves, dungeons, raids)
    -- match the canonical keyword identically world-wide: the current
    -- zone's rows first (by the row's mapID; a subzone and its parent zone
    -- count as different maps), then the rest as above.
    local playerMapID = GetBestMapForUnit("player")
    wipe(reuseUICategoryRows)
    WipeAway()
    local out, n = reuseUICategoryRows, 0
    for i = 1, #rows do
        local d = rows[i].data
        -- A creature standing in for the kind's places (Npcs.lua STAND_IN) is one.
        if d and (d.category == category or (d.standsFor and d.standsFor[category])) then
            if playerMapID and d.mapID == playerMapID then
                n = n + 1
                out[n] = d
            elseif not localOnly then
                KeepAway(d, d, d.mapNear or FAR, i)
            end
        end
    end
    tsort(awayRows, AwayLess)
    for i = 1, #awayRows do
        if n >= maxN then break end
        n = n + 1
        out[n] = awayRows[i]
    end
    WipeAway()
    for i = n, maxN + 1, -1 do out[i] = nil end
    return n > 0 and out or nil
end

-- A query's place rows as the search bar ranks them (Search/Query.lua): the
-- nearest of a category the query names first, then the bar's map pass.
-- Copies, since both passes hand out pooled rows.
local function CopyRow(src)
    local row = {}
    for k, v in pairs(src) do row[k] = v end
    return row
end

-- The GPS's places: kept by the map tab's choices, not the search bar's
-- leaner ones (which leave creatures and flight masters out).
MapSearch.ALL_SHOWN = {}
function MapSearch:PlacesForQuery(text)
    local filters = EasyFind.db.mapTabFilters or MapSearch.ALL_SHOWN
    -- The pass first, copied: a category lookup may run one of its own.
    local pass = {}
    for _, r in ipairs(self:SearchForUI(text, filters) or {}) do pass[#pass + 1] = CopyRow(r.data) end
    local category = ns.MapSearchData and ns.MapSearchData.KEYWORD_TO_CATEGORY
        and ns.MapSearchData.KEYWORD_TO_CATEGORY[slower(text)]
    local localOnly = category and ns.MapSearch.ZoneOnlyForCategory(category) or false
    local out, seen = {}, {}
    local function Add(row)
        local key = (row.nameLower or row.name or "") .. "\1" .. tostring(row.mapID or "")
        if seen[key] then return end
        seen[key] = true
        out[#out + 1] = row
    end
    for _, r in ipairs(category and self:GetCategoryResultsForUI(category, localOnly and 8 or 3, filters, localOnly, text) or {}) do
        Add(CopyRow(r))
    end
    for i = 1, #pass do
        if not (localOnly and pass[i].category == category) then Add(pass[i]) end
    end
    return out
end

-- For the dev memory audit.
MapSearch._peek = MapSearch._peek or {}
function MapSearch._peek.results() return { poiSearches = searchPoisCache } end
