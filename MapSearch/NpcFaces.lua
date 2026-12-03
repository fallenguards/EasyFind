local _, ns = ...

-- Faces for creatures the catalog has no model for (Forever's own, never
-- met): a model asked for a creature by id makes the game fetch it, and
-- asked again it reports the model the face is painted from. Kept per
-- creature id in EasyFindDB.npcFaceCache.
local Faces = {}
ns.NpcFaces = Faces

local Utils = ns.Utils
local CreateFrame = CreateFrame
local GetTime = GetTime
local tremove = table.remove

local TICK = 0.15          -- one creature asked a tick
local TRIES = 8            -- asks before a creature counts as faceless this session
local RETRY_AFTER = 1.5    -- seconds before a creature the game is fetching is asked again

-- Rows waiting for a face (weak: a row let go is forgotten): key -> id, data, painter.
local S = {
    queue = {}, queued = {}, tries = {}, dueAt = {}, none = {}, known = {},
    waitID = setmetatable({}, { __mode = "k" }),
    waitData = setmetatable({}, { __mode = "k" }),
    waitPaint = setmetatable({}, { __mode = "k" }),
}
Faces._state = S

local function Saved()
    local db = EasyFind and EasyFind.db
    local t = db and db.npcFaceCache
    return type(t) == "table" and t or nil
end

-- A creature's model the game told us; nil when not asked yet or none.
function Faces.Known(npcID)
    local saved = Saved()
    local face = saved and saved[npcID] or S.known[npcID]
    return type(face) == "number" and face > 0 and face or nil
end

local function Learned(npcID, face)
    S.known[npcID] = face
    local saved = Saved()
    if saved then saved[npcID] = face end
    for key, id in pairs(S.waitID) do
        if id == npcID then
            local data, paint = S.waitData[key], S.waitPaint[key]
            S.waitID[key], S.waitData[key], S.waitPaint[key] = nil, nil, nil
            if data then data.displayID = face end
            if paint then paint(key, face) end
        end
    end
end

-- The model, shown only while there are creatures to ask (a shown model is
-- what answered in /efd npcface); 1 px at the screen's corner.
local function Model()
    if S.model == nil then
        local model = CreateFrame("PlayerModel", nil, UIParent)
        if not (model.SetCreature and model.GetDisplayInfo) then
            S.model = false
            return nil
        end
        model:Hide()
        model:SetSize(1, 1)
        model:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0)
        model:SetFrameStrata("BACKGROUND")
        S.model = model
    end
    return S.model or nil
end

-- Shown first: a model fed while hidden stays blank.
local function FeedCreature(model, npcID)
    model:Show()
    model:SetCreature(npcID)
end

local Step
local function Run()
    if S.running then return end
    S.running = true
    Utils.SafeAfter(TICK, Step)
end

-- The creature asked last tick read back, then the next one due asked.
function Step()
    S.running = false
    local model = Model()
    if not model then return end
    local asked = S.asked
    if asked then
        S.asked = nil
        local face = model:GetDisplayInfo()
        if type(face) == "number" and face > 0 then
            Learned(asked, face)
        else
            S.tries[asked] = (S.tries[asked] or 0) + 1
            if S.tries[asked] >= TRIES then
                S.none[asked] = true
            else
                S.dueAt[asked] = GetTime() + RETRY_AFTER
                S.queue[#S.queue + 1] = asked
                S.queued[asked] = true
            end
        end
    end
    local now, q = GetTime(), S.queue
    for i = 1, #q do
        local id = q[i]
        if (S.dueAt[id] or 0) <= now then
            tremove(q, i)
            S.queued[id] = nil
            if not Faces.Known(id) then
                FeedCreature(model, id)
                S.asked = id
            end
            break
        end
    end
    if S.asked or #q > 0 then
        Run()
    else
        model:Hide()
    end
end

-- key (a row) shows creature npcID with no face: its painter(key, face) runs
-- once the game answers, and data.displayID is set. npcID nil: key waits for
-- nothing now. A face already known is painted at once.
function Faces.Watch(key, npcID, data, painter)
    if not npcID then
        if S.waitID[key] then S.waitID[key], S.waitData[key], S.waitPaint[key] = nil, nil, nil end
        return
    end
    local face = Faces.Known(npcID)
    if face then
        S.waitID[key], S.waitData[key], S.waitPaint[key] = nil, nil, nil
        if data then data.displayID = face end
        painter(key, face)
        return
    end
    S.waitID[key], S.waitData[key], S.waitPaint[key] = npcID, data, painter
    if S.none[npcID] or S.queued[npcID] or S.asked == npcID or S.model == false then return end
    S.queue[#S.queue + 1] = npcID
    S.queued[npcID] = true
    Run()
end
