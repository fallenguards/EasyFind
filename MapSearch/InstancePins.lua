-- MapSearch/InstancePins.lua
-- Dungeon and raid entrance pins on the world map of WoW Forever, Classic
-- Era and TBC Anniversary. Retail's map draws them from the encounter
-- journal; these clients have none, so EasyFind draws its own from the same
-- entrance list the map search uses (ns.GetDungeonEntrancesForMap). Our own frame watches the map and the
-- zoom; nothing hooks the map's refresh.
local _, ns = ...
if not (ns.Caps and (ns.Caps.forever or ns.Caps.classic)) then return end

local L = ns.L
local Utils = ns.Utils
local CreateFrame = CreateFrame
local GameTooltip = GameTooltip
local GameTooltip_Hide = GameTooltip_Hide

local PIN_SIZE = 20          -- on screen, whatever the zoom
local CHECK_EVERY = 0.1
local FALLBACK_TEX = "Interface\\Minimap\\Dungeon"

local overlay
local pins = {}
local shownMap, shownWidth, shownHold
local since = 0

local function Canvas()
    local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
    return sc and sc.Child
end

-- On unless the player turned them off.
local function Enabled()
    local db = EasyFind and EasyFind.db
    return not (db and db.foreverInstancePins == false)
end

local function HasAtlas(name)
    return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil
end

-- The GPS extension's store name, for the tip to get it.
local function GPSProject()
    for _, e in ipairs(ns.FirstPartyExtensions or {}) do
        if e.addon == "EasyFind_GPS" then return e.project end
    end
    return nil
end

local function PinOnEnter(self)
    local e = self.entry
    if not e then return end
    local API = EasyFind.API
    local navigates = API.CallAction("gps", "mapClickNavigates")
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(e.name or "")
    GameTooltip:AddLine(e.isRaid and (_G["RAID"] or "Raid") or (_G["LFG_TYPE_DUNGEON"] or "Dungeon"), 1, 1, 1)
    GameTooltip:AddLine(L[navigates and "INSTANCE_PIN_TT" or "INSTANCE_PIN_WAYPOINT_TT"], 0.6, 0.6, 0.6, true)
    -- Without the GPS a click only marks the door: where to get it.
    local db = EasyFind.db
    local project = not API.HasAction("gps", "navigate") and not (db and db.instancePinGpsTip == false) and GPSProject()
    if project then GameTooltip:AddLine(L["INSTANCE_PIN_GET_GPS_FMT"]:format(project), 0.45, 0.75, 1, true) end
    GameTooltip:Show()
end

-- A click leads there: the GPS when it is on and set to, else a waypoint at the door.
local function PinOnClick(self)
    local e = self.entry
    if not (e and e.zoneMapID) then return end
    local dest = { name = e.name, mapID = e.zoneMapID, x = e.zoneX, y = e.zoneY, isDungeonEntrance = true,
                   category = e.isRaid and "raid" or "dungeon" }
    local API = EasyFind.API
    if API.CallAction("gps", "mapClickNavigates") and API.CallAction("gps", "navigate", dest) then return end
    local MapSearch = ns.MapSearch
    if MapSearch and MapSearch.PlaceUserWaypoint and UiMapPoint then
        MapSearch:PlaceUserWaypoint(UiMapPoint.CreateFromCoordinates(e.zoneMapID, e.zoneX, e.zoneY))
        if MapSearch.TrackWaypoint then MapSearch.TrackWaypoint(true) end
    end
end

local function NewPin(i)
    local pin = CreateFrame("Button", nil, overlay)
    pin.icon = pin:CreateTexture(nil, "ARTWORK")
    pin.icon:SetAllPoints()
    pin.glow = pin:CreateTexture(nil, "HIGHLIGHT")
    pin.glow:SetAllPoints()
    pin.glow:SetBlendMode("ADD")
    pin:SetScript("OnEnter", PinOnEnter)
    pin:SetScript("OnLeave", GameTooltip_Hide)
    pin:SetScript("OnClick", PinOnClick)
    pins[i] = pin
    return pin
end

local function SetIcon(tex, raid)
    local atlas = raid and "Raid" or "Dungeon"
    if HasAtlas(atlas) then
        tex:SetAtlas(atlas)
    else
        tex:SetTexture(FALLBACK_TEX)
    end
end

local function Refresh(mapID)
    for i = 1, #pins do pins[i]:Hide() end
    local canvas = Canvas()
    if not (canvas and mapID and Enabled()) then return end
    local list = ns.GetDungeonEntrancesForMap(mapID)
    if not list then return end
    local w, h = canvas:GetWidth(), canvas:GetHeight()
    local size = ns.UIToCanvas(PIN_SIZE)
    for i = 1, #list do
        local e = list[i]
        local pin = pins[i] or NewPin(i)
        pin.entry = e
        pin:SetSize(size, size)
        SetIcon(pin.icon, e.isRaid)
        SetIcon(pin.glow, e.isRaid)
        pin:ClearAllPoints()
        pin:SetPoint("CENTER", canvas, "TOPLEFT", e.position.x * w, -e.position.y * h)
        pin:Show()
    end
end

-- The watch: a new map or a new zoom redraws; nothing else does. A zoom
-- is looked at the next frame, so no icon shows a tick at the old size.
local function Watch(_, elapsed)
    since = since + elapsed
    local hold = ns.MapMarkHold()
    if since < CHECK_EVERY and hold == shownHold then return end
    since = 0
    local canvas = Canvas()
    local mapID = WorldMapFrame and WorldMapFrame.GetMapID and WorldMapFrame:GetMapID()
    local width = canvas and canvas:GetWidth()
    if mapID == shownMap and width == shownWidth and hold == shownHold then return end
    shownMap, shownWidth, shownHold = mapID, width, hold
    Refresh(mapID)
end

-- Redraw on the next watch, after a setting change.
function ns.RefreshInstancePins()
    shownMap = nil
end

-- The switch's name: the game's own where it has one (Forever).
function ns.InstancePinsLabel()
    return _G["SHOW_INSTANCE_ENTRANCES_ON_MAP_TEXT"] or L["OPT_INSTANCE_PINS"]
end

local function Build()
    local canvas = Canvas()
    if overlay or not canvas then return end
    overlay = CreateFrame("Frame", "EasyFindInstancePins", canvas)
    overlay:SetAllPoints(canvas)
    overlay:SetFrameLevel(canvas:GetFrameLevel() + 200)
    overlay:EnableMouse(false)
    Utils.SafeOnUpdate(overlay, Watch)
end

-- The world map may load after us: build at login or when it arrives.
local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, event, name)
    if event == "ADDON_LOADED" and name ~= "Blizzard_WorldMap" then return end
    Utils.SafeAfter(0, function()
        Build()
        if overlay then self:UnregisterAllEvents() end
    end)
end)
