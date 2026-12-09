local _, ns = ...

local MapSearch = ns.MapSearch

-- Handle click on a map search result from the UI search bar.
-- Local results:
--   Fast mode: place waypoint without opening map.
--   Standard mode: guide to open the world map, then show pin.
-- Global results (zones, instances):
--   Fast mode: open map directly and run SelectResult (highlight/waypoint).
--   Standard mode: guide to open map, then run SelectResult.
function MapSearch:HandleUISearchClick(data, forceGuide)
    if not data then return end
    if data.placeOf then self.ResolvePlace(data) end
    self._selected = data

    local isGlobalResult = data.isZone or data.isDungeonEntrance
    -- Game Waypoint Only: the map tab's own branch, from the bar too (a
    -- player's "only use game waypoint is not working", 2026-12-04).
    local waypointOnly = not forceGuide and not data.isZone and MapSearch.WaypointOnly()

    -- Activate the MapTab + populate the search box with the originating
    -- query. Mirrors the end state the user would have if they'd typed
    -- the same query inside the MapTab and clicked the same row: tab
    -- active, results visible, search bar showing the query (unfocused
    -- so the click doesn't trap WASD). MapTab.OpenWithQuery handles
    -- ToggleWorldMap itself, so the per-branch ToggleWorldMap calls
    -- below become no-ops when the MapTab path runs.
    if ns.MapTab and ns.MapTab.OpenWithQuery and data.query then
        ns.MapTab:OpenWithQuery(data.query)
    end

    if waypointOnly then
        MapSearch.OpenMap(data.entranceMapID or data.mapID)
        self:SelectResult(data)
    elseif isGlobalResult then
        -- Open the world map at the target and show a waypoint/zone.
        -- Guide/breadcrumb mode (forceGuide=true) walks parent zones via
        -- breadcrumb arrows; fast mode jumps straight to the entrance.
        MapSearch.OpenMap()
        if forceGuide then
            -- Reuse the MapSearch SelectResult path with directOverride=false
            -- so breadcrumb/teaching mode kicks in (HighlightBreadcrumb...).
            self:SelectResult(data, false)
        elseif data.entranceMapID and data.entranceX and data.entranceY then
            MapSearch.TurnMap(data.entranceMapID)
            self:ShowWaypointAt(data.entranceX, data.entranceY,
                data.entranceIcon or data.icon, data.entranceCategory or data.category)
        elseif data.zoneMapID then
            MapSearch.TurnMap(data.zoneMapID)
        end
    else
        -- Local POI: open the world map at the POI's zone and show the
        -- visual pin on the canvas. In Fast mode also drop a real native
        -- waypoint (super-tracked) via TrackActivePin, matching the Map tab's
        -- SelectResult so a POI clicked from the search bar pins the same way.
        -- In Guide mode the user still starts tracking from the on-canvas pin.
        local x, y = data.x, data.y
        if data.mapID and x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
            self:SetActivePinState({
                mapID = data.mapID,
                x = x, y = y,
                icon = data.icon, category = data.category, displayID = data.displayID,
                isLocal = true,
            })
            self:RefreshAllClearButtons()
            MapSearch.OpenMap(data.mapID)
            self:ShowWaypointAt(x, y, data.icon, data.category, nil, data.displayID)
            if not forceGuide and EasyFind.db.localMapDirectOpen then
                self:TrackActivePin()
            end
        end
    end
end

-- The spot nearest the player by the world's yards; nil when the player's
-- place is unknown or no spot shares its continent.
function MapSearch.NearestSpot(spots)
    local m = C_Map.GetBestMapForUnit("player")
    local pos = m and C_Map.GetPlayerMapPosition(m, "player")
    local pci, wp
    if pos then pci, wp = C_Map.GetWorldPosFromMapPos(m, pos) end
    if not (pci and wp) then return nil end
    local px, py = wp:GetXY()
    local best, bestD
    for i = 1, #spots do
        local s = spots[i]
        local ci, sp = C_Map.GetWorldPosFromMapPos(s.coordMapID or s.mapID, CreateVector2D(s.x, s.y))
        if ci == pci and sp then
            local sx, sy = sp:GetXY()
            local d = (sx - px) ^ 2 + (sy - py) ^ 2
            if not bestD or d < bestD then best, bestD = s, d end
        end
    end
    return best
end

-- An extension's row from its own click (API.ShowPlaces): the map tab
-- searched for it, its spots pinned on the viewed map, else the nearest
-- one's map opened; its place(row), when it has one, leads the GPS. A row
-- with water or a list (MINOR 17): the map tab lists it, its water drawn
-- and kept on the map of its nearest piece.
function MapSearch:ShowProviderPlaces(p, row)
    if not p.places and (p.areas or p.children) then
        local data = { name = row.name, category = p.category, providerRow = row, placeOf = p.place,
                       areasOf = p.areas, mapID = row.mapID }
        if ns.MapTab and ns.MapTab.OpenWithQuery then ns.MapTab:OpenWithQuery(row.name) end
        MapSearch.OpenMap()
        self.ResolvePlace(data)
        local mapID = data.mapID or (ns.MapRegions and ns.MapRegions.MapOf(data))
        if mapID and WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame:GetMapID() ~= mapID then
            MapSearch.TurnMap(mapID)
        end
        if ns.MapRegions then ns.MapRegions.Pick(data) end
        return true
    end
    local spots = p.places and self.ProviderSpots(p, row)
    if not spots then return false end
    local data = { name = row.name, category = p.category, icon = row.icon, matchNote = p.label,
                   providerRow = row, placeOf = p.place, spots = spots, allInstances = spots }
    local near = self.NearestSpot(spots) or spots[1]
    data.mapID, data.coordMapID, data.x, data.y = near.mapID, near.mapID, near.x, near.y
    data.step, data.destName = near.step, near.destName
    if ns.MapTab and ns.MapTab.OpenWithQuery then ns.MapTab:OpenWithQuery(row.name) end
    MapSearch.OpenMap()
    self:SelectResult(data)
    return true
end
