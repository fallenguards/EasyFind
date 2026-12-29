local _, ns = ...

local Utils = ns.Utils
local MapUtils = {}
ns.MapUtils = MapUtils

local pairs = Utils.pairs
local ipairs = Utils.ipairs
local slower = Utils.slower
local pcall = Utils.pcall
local C_Map = C_Map
local GetMapInfo = C_Map and C_Map.GetMapInfo
local GetMapChildrenInfo = C_Map and C_Map.GetMapChildrenInfo
local GetMapInfoAtPosition = C_Map and C_Map.GetMapInfoAtPosition
local GetMapRectOnMap = C_Map and C_Map.GetMapRectOnMap
local GetWorldPosFromMapPos = C_Map and C_Map.GetWorldPosFromMapPos

-- The battlegrounds by their letters and bm, spelled as their battlemasters' titles are.
local BATTLEGROUND_WORDS = { av = "alterac valley", ab = "arathi basin", wsg = "warsong gulch", bm = "battlemaster" }

-- A lowercase query with those letters spelled out; itself when it holds none.
function MapUtils.SpreadBattlegrounds(low)
    if not (low:find("av", 1, true) or low:find("ab", 1, true) or low:find("wsg", 1, true) or low:find("bm", 1, true)) then
        return low
    end
    return (low:gsub("%a+", BATTLEGROUND_WORDS))
end

local PARENT_OVERRIDES = {
    [2346] = 2274,
}

local ZONE_ABBREVIATIONS = {
    sw = "stormwind city",
    stormwind = "stormwind city",
    og = "orgrimmar",
    org = "orgrimmar",
    ["if"] = "ironforge",
    tb = "thunder bluff",
    uc = "undercity",
    darn = "darnassus",
    exo = "the exodar",
    smc = "silvermoon city",
    silvermoon = "silvermoon city",
    dal = "dalaran",
    bb = "booty bay",
    sh = "shattrath city",
    shatt = "shattrath city",
    shat = "shattrath city",
    daz = "dazar'alor",
    bor = "boralus",
    orib = "oribos",
    vald = "valdrakken",
    zand = "zandalar",
    kt = "kul tiras",
    ek = "eastern kingdoms",
    kali = "kalimdor",
    dk = "acherus: the ebon hold",
    nr = "northrend",
    ol = "outland",
    tbc = "outland",
    sl = "shadowlands",
    wod = "draenor",
    di = "dragon isles",
    df = "dragon isles",
    bi = "broken isles",
    leg = "broken isles",
    mop = "pandaria",
    tww = "khaz algar",
    -- Zones as players shorten them.
    epl = "eastern plaguelands",
    wpl = "western plaguelands",
    stv = "stranglethorn vale",
    ungoro = "un'goro crater",
    hfp = "hellfire peninsula",
    bem = "blade's edge mountains",
    smv = "shadowmoon valley",
}

MapUtils.PARENT_OVERRIDES = PARENT_OVERRIDES
MapUtils.ZONE_ABBREVIATIONS = ZONE_ABBREVIATIONS
-- The cities those names stand for, by map id (retail's, then the classic
-- clients' and Forever's): a shorthand finds its city in every language.
MapUtils.CITY_MAP_IDS = {
    ["stormwind city"] = { 84, 1453 }, orgrimmar = { 85, 1454 }, ironforge = { 87, 1455 },
    ["thunder bluff"] = { 88, 1456 }, undercity = { 90, 1458 }, darnassus = { 89, 1457 },
    ["the exodar"] = { 103, 1947 }, ["silvermoon city"] = { 110, 1954 }, ["shattrath city"] = { 111, 1955 },
    dalaran = { 125, 627 },
}

-- The top of the map tree, as the children of the Cosmic map (946) on
-- retail. A client whose Cosmic map lists nothing (the WoW Forever beta)
-- answers with the root above the player's own map, found by climbing
-- parents, so every walk that starts "from the world" still starts
-- somewhere real. Each entry looks like a GetMapChildrenInfo row.
function MapUtils.WorldRoots()
    local kids = C_Map.GetMapChildrenInfo(946, nil, false)
    if kids and #kids > 0 then return kids, 946 end
    local mapID = C_Map.GetBestMapForUnit("player")
    local guard = 0
    while mapID and guard < 12 do
        local info = C_Map.GetMapInfo(mapID)
        if not info then break end
        local parent = info.parentMapID
        if not parent or parent == 0 then
            if info.mapType == Enum.UIMapType.Cosmic then
                local k = C_Map.GetMapChildrenInfo(mapID, nil, false)
                if k and #k > 0 then return k, mapID end
            end
            return { { mapID = mapID, name = info.name, mapType = info.mapType } }, mapID
        end
        mapID = parent
        guard = guard + 1
    end
    return {}, 946
end

function MapUtils.GetParentMapID(mapID, info)
    return PARENT_OVERRIDES[mapID] or (info and info.parentMapID)
end

function MapUtils.GetContinentForMap(mapID)
    local id = mapID
    for _ = 1, 10 do
        local info = GetMapInfo and GetMapInfo(id)
        if not info then return nil end
        if info.mapType == Enum.UIMapType.Continent then return id end
        id = MapUtils.GetParentMapID(id, info)
        if not id or id == 0 then return nil end
    end
end

-- Handles zones not in a direct parent-child relationship (e.g. Stormwind
-- projected onto Elwynn Forest) via their shared continent.
function MapUtils.GetMapRectViaContinent(mapID, viewMapID)
    if not GetMapRectOnMap then return nil end
    local c1 = MapUtils.GetContinentForMap(mapID)
    local c2 = MapUtils.GetContinentForMap(viewMapID)
    if not c1 or c1 ~= c2 then return nil end

    local ok1, tL, tR, tT, tB = pcall(GetMapRectOnMap, mapID, c1)
    local ok2, vL, vR, vT, vB = pcall(GetMapRectOnMap, viewMapID, c1)
    if not ok1 or not tL or not ok2 or not vL then return nil end

    local vW, vH = vR - vL, vB - vT
    if vW == 0 or vH == 0 then return nil end

    return (tL - vL) / vW, (tR - vL) / vW, (tT - vT) / vH, (tB - vT) / vH
end

-- The world a map's middle is in (the instance GetWorldPosFromMapPos names).
local worldOf = {}
local function WorldOf(mapID)
    local w = worldOf[mapID]
    if w == nil then
        local ok, inst = pcall(GetWorldPosFromMapPos, mapID, CreateVector2D(0.5, 0.5))
        w = ok and inst or false
        worldOf[mapID] = w
    end
    return w
end

-- A zone-typed child in a world of its own, named like a sibling that is
-- on its parent's world: a story's copy of the zone (two more Arathi
-- Highlands under the Eastern Kingdoms), not a place to list. A zone in
-- its own world with no such sibling stays (old Quel'Thalas under it).
function MapUtils.IsWorldCopy(child, siblings, parentID)
    local T = Enum.UIMapType
    if child.mapType ~= T.Zone or not (siblings and GetWorldPosFromMapPos and CreateVector2D) then return false end
    local home
    for i = 1, #siblings do
        local s = siblings[i]
        if s ~= child and s.name == child.name and s.mapType == T.Zone then
            if home == nil then home = WorldOf(parentID) end
            if home and WorldOf(s.mapID) == home then return WorldOf(child.mapID) ~= home end
        end
    end
    return false
end

-- A child map (GetMapChildrenInfo's) that is a place of its parent's: a
-- dungeon-typed one under a zone, or drawn on or navbar-listed by a continent;
-- never a copy of a sibling (siblings: the parent's children, when known).
function MapUtils.IsPlaceMap(child, parentID, parentType, siblings)
    local T, mt = Enum.UIMapType, child.mapType
    if mt == T.Micro or mt == T.Orphan then return false end
    if MapUtils.IsWorldCopy(child, siblings, parentID) then return false end
    if mt ~= T.Dungeon or parentType == T.Zone then return true end
    if parentType ~= T.Continent then return false end
    -- Oribos, one building, has no rect on its continent; old copies of a
    -- city under another world (Dalaran in the Eastern Kingdoms) have neither.
    local navbar = Enum.UIMapFlag and Enum.UIMapFlag.ForceOnNavbar
    if navbar and bit.band(child.flags or 0, navbar) ~= 0 then return true end
    local ok, left, right = pcall(GetMapRectOnMap, child.mapID, parentID)
    return ok and left ~= nil and right - left > 0
end

-- Orphan zones (Vision of Stormwind, etc.) return all zeros from
-- GetMapRectOnMap and have no continent projection. Bugged zones (Uldum,
-- Vale) return valid rects, so this won't match them.
function MapUtils.IsOrphanZone(mapID)
    if not GetMapInfo or not GetMapRectOnMap then return false end
    local info = GetMapInfo(mapID)
    if not info or not info.parentMapID then return false end
    local ok, left, right, top, bottom = pcall(GetMapRectOnMap, mapID, info.parentMapID)
    if not ok or not left then return true end
    if left ~= 0 or right ~= 0 or top ~= 0 or bottom ~= 0 then return false end
    local pL, pR, pT, pB = MapUtils.GetMapRectViaContinent(mapID, info.parentMapID)
    if not pL then return true end
    return pL == 0 and pR == 0 and pT == 0 and pB == 0
end

-- A zone may exist under multiple mapIDs (TBC IQD 122 vs Midnight versions).
-- Find a same-named child of viewMapID that has a valid rect, else return
-- the original mapID unchanged.
function MapUtils.ResolveZoneForMap(mapID, viewMapID)
    if not GetMapInfo or not GetMapRectOnMap then return mapID end
    local info = GetMapInfo(mapID)
    if not info or not info.name then return mapID end

    local ok, left, right = pcall(GetMapRectOnMap, mapID, viewMapID)
    if ok and left and (right - left) > 0 then return mapID end

    local children = GetMapChildrenInfo and GetMapChildrenInfo(viewMapID, nil, false)
    if not children then return mapID end

    local targetName = slower(info.name)
    for _, child in ipairs(children) do
        if child.mapID ~= mapID and slower(child.name) == targetName then
            local ok2, cL, cR = pcall(GetMapRectOnMap, child.mapID, viewMapID)
            if ok2 and cL and (cR - cL) > 0 then
                Utils.DebugPrint("ResolveZoneForMap:", mapID, "->", child.mapID, "on", viewMapID)
                return child.mapID
            end
        end
    end

    return mapID
end

-- minCount=2 finds a zone on 2+ sides (catches cities like Ironforge where
-- Dun Morogh surrounds 3/4 sides); minCount=1 finds the first hit (catches
-- Stormwind where only 1-2 probes hit a named zone).
function MapUtils.FindSurroundingZone(parentMapID, mapID, left, right, top, bottom, minCount)
    if not GetMapInfoAtPosition then return nil end
    local centerX = (left + right) / 2
    local centerY = (top + bottom) / 2
    local offsets = {
        { left - 0.02, centerY },
        { right + 0.02, centerY },
        { centerX, top - 0.02 },
        { centerX, bottom + 0.02 },
    }
    local counts = {}
    local zones = {}
    for i = 1, #offsets do
        local px, py = offsets[i][1], offsets[i][2]
        if px >= 0 and px <= 1 and py >= 0 and py <= 1 then
            local info = GetMapInfoAtPosition(parentMapID, px, py)
            if info and info.mapID ~= mapID and info.mapType == Enum.UIMapType.Zone then
                counts[info.mapID] = (counts[info.mapID] or 0) + 1
                zones[info.mapID] = info
            end
        end
    end
    local bestID, bestCount
    for id, count in pairs(counts) do
        if count >= minCount and (not bestCount or count > bestCount) then
            bestID, bestCount = id, count
        end
    end
    if bestID then return zones[bestID] end
end

function MapUtils.FindContainingZone(targetMapID, viewMapID)
    if not GetMapInfo or not GetMapRectOnMap or not GetMapInfoAtPosition then return nil end

    local ok, cL, cR, cT, cB = pcall(GetMapRectOnMap, targetMapID, viewMapID)
    if not ok or not cL or (cR - cL) <= 0 then return nil end

    local targetArea = (cR - cL) * (cB - cT)
    local cx, cy = (cL + cR) / 2, (cT + cB) / 2
    local candidates = {}

    local containing = GetMapInfoAtPosition(viewMapID, cx, cy)
    if containing and containing.mapID ~= targetMapID and containing.mapType == Enum.UIMapType.Zone then
        candidates[#candidates + 1] = containing
    end

    local surrounding = MapUtils.FindSurroundingZone(viewMapID, targetMapID, cL, cR, cT, cB, 1)
    if surrounding then
        candidates[#candidates + 1] = surrounding
    end

    for i = 1, #candidates do
        local candidate = candidates[i]
        local ok2, sL, sR, sT, sB = pcall(GetMapRectOnMap, candidate.mapID, viewMapID)
        if ok2 and sL and cL >= sL and cR <= sR and cT >= sT and cB <= sB then
            local containArea = (sR - sL) * (sB - sT)
            -- < 25% gates city-sized targets; larger ratios are API bugs.
            if targetArea < containArea * 0.25 then
                return candidate
            end
        end
    end
end

function MapUtils.ExpandZoneAbbrev(token)
    return token and ZONE_ABBREVIATIONS[token] or nil
end

-- A place as the words it answers to (MINOR 7): the map's name and the
-- maps over it up to the continent, the short names typed for any of
-- them (org, kali) and the continent's initials (ek); kept per map.
local abbrevsOf, zoneWords = nil, {}
function MapUtils.ZoneWords(mapID)
    local words = zoneWords[mapID]
    if words then return words end
    if not abbrevsOf then
        abbrevsOf = {}
        for abbrev, target in pairs(ZONE_ABBREVIATIONS) do
            abbrevsOf[target] = abbrevsOf[target] or {}
            local list = abbrevsOf[target]
            list[#list + 1] = abbrev
        end
    end
    words = {}
    local seen = {}
    local function Add(word)
        if not seen[word] then
            seen[word] = true
            words[#words + 1] = word
        end
    end
    local current = mapID
    for _ = 1, 20 do
        local info = GetMapInfo and GetMapInfo(current)
        if not (info and info.mapType and info.mapType > Enum.UIMapType.World) then break end
        local continent = info.mapType == Enum.UIMapType.Continent
        if info.name and info.name ~= "" then
            local name = slower(info.name)
            Add(name)
            for _, abbrev in ipairs(abbrevsOf[name] or {}) do Add(abbrev) end
            local instAbbrs = ns.Database and ns.Database.InstanceAbbrs and ns.Database.InstanceAbbrs(name)
            for _, abbrev in ipairs(instAbbrs or {}) do Add(abbrev) end
            local initials = continent and {}
            for word in name:gmatch("%S+") do
                local letter = initials and word:match("^%a")
                if letter then initials[#initials + 1] = letter else initials = nil end
            end
            if initials and #initials >= 2 then Add(table.concat(initials)) end
        end
        if continent then break end
        current = MapUtils.GetParentMapID(current, info)
        if not current or current == 0 then break end
    end
    zoneWords[mapID] = words
    return words
end

-- A top-level root map (Cosmic, or a World-tier map like Azeroth) that should
-- never show in a displayed breadcrumb. Matched by mapType, not by name, so the
-- stripping works on every locale.
function MapUtils.IsRootMap(mapID)
    if not mapID then return false end
    local info = GetMapInfo(mapID)
    return (info and info.mapType and info.mapType <= Enum.UIMapType.World) or false
end

local topAncestorCache = {}
function MapUtils.GetTopAncestor(mapID)
    if not mapID or mapID == 0 then return nil end
    local cached = topAncestorCache[mapID]
    if cached ~= nil then
        if cached == false then return nil end
        return cached.name, cached.mapID
    end
    local current = mapID
    local resultName, resultID
    for _ = 1, 20 do
        local info = GetMapInfo and GetMapInfo(current)
        if not info then break end
        local parentID = MapUtils.GetParentMapID(current, info)
        local parentInfo = parentID and parentID ~= 0 and GetMapInfo(parentID) or nil
        local parentName = parentInfo and parentInfo.name
        if not parentInfo or not parentName or parentInfo.mapType <= Enum.UIMapType.World or parentID == 0 then
            resultName = info.name
            resultID = current
            break
        end
        current = parentID
    end
    if resultName then
        topAncestorCache[mapID] = { name = resultName, mapID = resultID }
    else
        topAncestorCache[mapID] = false
    end
    return resultName, resultID
end

local zoneUnderAncestorCache = {}
function MapUtils.GetZoneUnderAncestor(mapID, ancestorMapID)
    if not mapID or not ancestorMapID or mapID == ancestorMapID then return nil end
    local cacheKey = mapID .. "_" .. ancestorMapID
    local cached = zoneUnderAncestorCache[cacheKey]
    if cached ~= nil then
        if cached == false then return nil end
        return cached.name, cached.mapID
    end
    -- Bucket the POI under its actual Zone, not the continent's direct child.
    -- Some maps nest a Continent inside another Continent (e.g. Quel'Thalas
    -- inside Eastern Kingdoms), so the direct child can itself be a continent,
    -- which would mislabel a Silvermoon City POI as "Quel'Thalas". Prefer the
    -- deepest Zone-type map at or above the item; fall back to the direct child
    -- only when no zone sits between the item and the ancestor.
    local current = mapID
    local zoneName, zoneID
    for _ = 1, 20 do
        local info = GetMapInfo and GetMapInfo(current)
        if not info then break end
        if not zoneName and info.mapType == Enum.UIMapType.Zone then
            zoneName, zoneID = info.name, current
        end
        local parentID = MapUtils.GetParentMapID(current, info)
        if parentID == ancestorMapID then
            local name = zoneName or info.name
            local id = zoneID or current
            zoneUnderAncestorCache[cacheKey] = { name = name, mapID = id }
            return name, id
        end
        if not parentID or parentID == 0 then break end
        current = parentID
    end
    zoneUnderAncestorCache[cacheKey] = false
    return nil
end

local ancestorNamesCache = {}
function MapUtils.GetAncestorNames(mapID)
    if not mapID or mapID == 0 then return {} end
    local cached = ancestorNamesCache[mapID]
    if cached then return cached end
    local names = {}
    local current = mapID
    for _ = 1, 20 do
        local info = GetMapInfo and GetMapInfo(current)
        if not info then break end
        if info.name and info.name ~= "" then
            names[#names + 1] = slower(info.name)
        end
        local parentID = MapUtils.GetParentMapID(current, info)
        if not parentID or parentID == 0 then break end
        current = parentID
    end
    ancestorNamesCache[mapID] = names
    return names
end

local mapPathCache = {}
function MapUtils.GetMapPath(mapID)
    if not mapID then return {} end
    local cached = mapPathCache[mapID]
    if cached then return cached end
    local path = {}
    local currentID = mapID
    for _ = 1, 15 do
        local info = GetMapInfo and GetMapInfo(currentID)
        if not info then break end
        path[#path + 1] = { mapID = currentID, name = info.name, mapType = info.mapType }
        currentID = MapUtils.GetParentMapID(currentID, info)
        if not currentID or currentID == 0 then break end
    end
    local n = #path
    for i = 1, n / 2 do
        local j = n - i + 1
        path[i], path[j] = path[j], path[i]
    end
    mapPathCache[mapID] = path
    return path
end

-- A map's instance entrances in the journal's shape: the journal's on
-- retail, else the shipped ones (Database/Instances_*.lua, loaded after).
local foreverEntrances = {}
local function ForeverEntrancesForMap(mapID)
    local list = foreverEntrances[mapID]
    if list then return list end
    list = {}
    local seen = {}
    local src = ns.FOREVER_INSTANCES or {}
    for i = 1, #src do
        local e = src[i]
        local x, y
        if e.m == mapID then
            x, y = e.x, e.y
        elseif e.cm == mapID and not seen[e.id] then
            x, y = e.cx, e.cy
        end
        if x then
            seen[e.id] = true
            local ok, name = pcall(GetRealZoneText, e.id)
            list[#list + 1] = {
                name = (ok and type(name) == "string" and name ~= "") and name or e.n,
                position = { x = x, y = y },
                isRaid = e.raid, instanceMapID = e.id,
                zoneMapID = e.m, zoneX = e.x, zoneY = e.y, doorX = e.dx, doorY = e.dy,
            }
        end
    end
    foreverEntrances[mapID] = list
    return list
end

function ns.GetDungeonEntrancesForMap(mapID)
    if not mapID then return nil end
    if ns.Caps and ns.Caps.instanceTable then return ForeverEntrancesForMap(mapID) end
    local fn = C_EncounterJournal and C_EncounterJournal.GetDungeonEntrancesForMap
    if not fn then return nil end
    local ok, list = pcall(fn, mapID)
    return ok and list or nil
end
