local _, ns = ...

-- An extension's row with a list of its own (children, MINOR 17), listed
-- in the map's search as that list; a typed number answers a row's level.
local Lists = {}
ns.ProviderLists = Lists

local tinsert, tsort = ns.Utils.tinsert, ns.Utils.tsort
local GetTime = GetTime

local CHILDREN_FOR = 30             -- seconds a list is kept (its order is by distance)

local listOf = setmetatable({}, { __mode = "k" })
local childPlaces = setmetatable({}, { __mode = "k" })

-- A child row as a map place of its parent's provider, one per row.
local function ChildPlace(parent, row)
    local place = childPlaces[row]
    if not place then
        place = { category = parent.category, providerRow = row, placeOf = parent.placeOf,
                  areasOf = parent.areasOf, isChild = true }
        childPlaces[row] = place
    end
    if place.name ~= row.name then place.name, place.nameLower, place.nameNorm = row.name, nil, nil end
    place.icon, place.keywords = row.icon, row.keywords
    place.mapID, place.level, place.note, place.wholeZone = row.mapID, row.level, row.note, row.wholeZone
    place.noteState = row.noteState
    return place
end

function Lists.Children(parent)
    local cached = listOf[parent]
    local now = GetTime()
    if cached and now - cached.at < CHILDREN_FOR then return cached.places end
    local places = {}
    local ok, rows = ns.Extensions.Run(parent.childrenOf, parent.providerRow)
    if ok and type(rows) == "table" then
        for i = 1, #rows do
            local row = rows[i]
            if type(row) == "table" and row.name then places[#places + 1] = ChildPlace(parent, row) end
        end
    end
    listOf[parent] = { at = now, places = places }
    return places
end

local function Key(place) return place.name .. "\31" .. tostring(place.mapID) end

local function Named(place, name, wholeZone)
    if place.name ~= name then place.name, place.nameLower, place.nameNorm = name, nil, nil end
    place.wholeZone = wholeZone
end

-- A child as its provider made it: a search before may have renamed it.
local function AsMade(child)
    local row = child.providerRow
    Named(child, row.name, row.wholeZone)
    child.note, child.noteState, child.kindOf = row.note, row.noteState, nil
end

-- Each row with a list replaced by its list: a kind's places under the kind
-- (kindOf), one place alone under the kind's name, a wholeZone row over its list.
function Lists.Expand(localList, globalList, onViewed)
    local parents = {}
    for _, list in ipairs({ localList, globalList }) do
        for i = 1, #list do
            local r = list[i]
            if r.childrenOf and not r.isChild then parents[#parents + 1] = r end
        end
    end
    if #parents == 0 then return end
    local covered, expanded, held = {}, {}, {}
    for _, parent in ipairs(parents) do
        local children = Lists.Children(parent)
        if #children > 0 then
            expanded[parent] = children
            for _, child in ipairs(children) do AsMade(child) end
            if parent.wholeZone then
                for _, child in ipairs(children) do held[Key(child)] = true end
                if parent.mapID then covered[parent.category .. "\31" .. parent.mapID] = parent end
            end
        end
    end
    if not next(expanded) then return end
    local function Covered(r)
        if r.wholeZone or r.isChild or not r.mapID or not r.category then return false end
        local head = covered[r.category .. "\31" .. r.mapID]
        return head ~= nil and head ~= r
    end
    local toLocal, toGlobal = {}, {}
    for _, list in ipairs({ localList, globalList }) do
        local out = {}
        for i = 1, #list do
            local r = list[i]
            local children = expanded[r]
            if not children then
                if not Covered(r) then out[#out + 1] = r end
            elseif r.wholeZone then
                out[#out + 1] = r
                for _, child in ipairs(children) do
                    if list == globalList and onViewed(child) then
                        toLocal[#toLocal + 1] = child
                    else
                        out[#out + 1] = child
                    end
                end
            else
                local near, far = {}, {}
                for _, child in ipairs(children) do
                    -- A zone's own list that names the kind there shows it already.
                    if not held[r.name .. "\31" .. tostring(child.mapID)] then
                        local side = onViewed(child) and near or far
                        side[#side + 1] = child
                    end
                end
                for _, side in ipairs({ near, far }) do
                    if #side == 1 then
                        Named(side[1], r.name, nil)
                    else
                        for _, child in ipairs(side) do child.kindOf = r end
                    end
                end
                local nearInto = list == localList and out or toLocal
                for _, child in ipairs(near) do nearInto[#nearInto + 1] = child end
                local farInto = list == globalList and out or toGlobal
                for _, child in ipairs(far) do farInto[#farInto + 1] = child end
            end
        end
        for i = #list, 1, -1 do list[i] = nil end
        for i = 1, #out do list[i] = out[i] end
    end
    for i = 1, #toLocal do localList[#localList + 1] = toLocal[i] end
    for i = 1, #toGlobal do globalList[#globalList + 1] = toGlobal[i] end
end

-- A row with spots in several zones: one same-named place in each zone,
-- holding that zone's spots. Spots with no map stay with the row.
local zoneParts = setmetatable({}, { __mode = "k" })

local function ZoneParts(r)
    local cached = zoneParts[r]
    if cached and cached.spots == r.spots then return cached.parts end
    local byMap, order = {}, {}
    for _, s in ipairs(r.spots) do
        local m = s.coordMapID
        if m then
            local here = byMap[m]
            if not here then
                here = {}
                byMap[m], order[#order + 1] = here, m
            end
            here[#here + 1] = s
        end
    end
    local parts = {}
    if #order > 1 then
        for i, m in ipairs(order) do
            local spots = byMap[m]
            parts[i] = { category = r.category, providerRow = r.providerRow, zonePartOf = r, mapID = m,
                         coordMapID = m, x = spots[1].x, y = spots[1].y, allInstances = spots }
        end
    end
    zoneParts[r] = { spots = r.spots, parts = parts }
    return parts
end

function Lists.SplitSpots(localList, globalList, onViewed)
    local toLocal = {}
    for _, list in ipairs({ localList, globalList }) do
        local out, split = {}, false
        for i = 1, #list do
            local r = list[i]
            local parts = r.spots and not r.zonePartOf and ZoneParts(r)
            if parts and #parts > 0 then
                split = true
                for _, part in ipairs(parts) do
                    part.name, part.nameLower, part.nameNorm = r.name, r.nameLower, r.nameNorm
                    part.icon, part.keywords, part.matchNote, part.score = r.icon, r.keywords, r.matchNote, r.score
                    if onViewed(part) then
                        if list == localList then out[#out + 1] = part else toLocal[#toLocal + 1] = part end
                    elseif list == globalList then
                        out[#out + 1] = part
                    else
                        globalList[#globalList + 1] = part
                    end
                end
            else
                out[#out + 1] = r
            end
        end
        if split then
            for i = #list, 1, -1 do list[i] = nil end
            for i = 1, #out do list[i] = out[i] end
        end
    end
    for i = 1, #toLocal do localList[#localList + 1] = toLocal[i] end
end

-- Levels ------------------------------------------------------------------

-- A typed number or range: lo, hi (a lone number: nil, n).
function Lists.LevelWord(token)
    local a, b = token:match("^(%d+)%-(%d+)$")
    if a then
        a, b = tonumber(a), tonumber(b)
        if a > b then a, b = b, a end
        return a, b
    end
    local n = token:match("^%d+$")
    if n then return nil, tonumber(n) end
    return nil
end

-- Whether a row with a level answers the token; nil when the token is no
-- number (its words decide).
function Lists.LevelMatch(place, token)
    if not place.level then return nil end
    local lo, hi = Lists.LevelWord(token)
    if not hi then return nil end
    if lo then return place.level >= lo and place.level <= hi end
    return place.level <= hi
end

function Lists.BestLevel(rows, best)
    best = best or 0
    for _, r in ipairs(rows) do
        if r.level and r.level > best then best = r.level end
    end
    return best
end

local rank = {}
local function LevelLess(a, b)
    if a.level ~= b.level then return a.level < b.level end
    return rank[a] < rank[b]
end

-- A lone number keeps the leveled rows at the highest level (best: over
-- every part of the search); a range sorts them lowest first.
function Lists.KeepLevels(rows, tokens, best)
    local lone, range
    for _, t in ipairs(tokens) do
        local lo, hi = Lists.LevelWord(t)
        if lo then range = true elseif hi then lone = hi end
    end
    if not (lone or range) then return rows end
    best = best or Lists.BestLevel(rows)
    local out, leveled = {}, {}
    for _, r in ipairs(rows) do
        if not r.level then
            out[#out + 1] = r
        elseif range or r.level == best then
            leveled[#leveled + 1] = r
        end
    end
    if range then
        wipe(rank)
        for i, r in ipairs(leveled) do rank[r] = i end
        tsort(leveled, LevelLess)
    end
    for i = #leveled, 1, -1 do tinsert(out, 1, leveled[i]) end
    return out
end
