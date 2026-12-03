-- Faces for creatures the catalog has no model for (MapSearch/NpcFaces.lua):
-- Forever's own creatures showed a blank silhouette until met. A model asked
-- for a creature by id makes the game fetch it; asked again, it reports the
-- model (EasyFindDev /efd npcface, 2026-12-03: Cody, Paige and Dalaran's
-- other sellers answered once fetched, an id no creature has never did).
local H = require("Harness")

-- The game: what the client holds, and what the server gives a creature
-- 0.5 s after the client first asks for it. A model shows only what the
-- client held when it was fed, never what lands later.
local function World(opts)
    local env = H.newEnv()
    local ns = H.newNs(env)
    local cache, server = opts.cache or {}, opts.server or {}
    local w = { env = env, asks = {}, feeds = 0, painted = {}, model = nil }
    local model = { shown = true, display = 0 }
    function model:Show() self.shown = true end
    function model:Hide() self.shown = false end
    function model:SetSize() end
    function model:SetPoint() end
    function model:SetFrameStrata() end
    function model:GetDisplayInfo() return self.display end
    function model:SetCreature(id)
        H.assertTrue(self.shown, "fed while shown")
        w.feeds = w.feeds + 1
        w.asks[id] = (w.asks[id] or 0) + 1
        self.display = cache[id] or 0
        if not cache[id] and server[id] and not w.fetching then
            env._clock:after(0.5, function() cache[id] = server[id] end)
        end
    end
    w.model = model
    env.CreateFrame = function(kind) H.assertEq(kind, "PlayerModel") return model end
    env.UIParent = {}
    env.EasyFind = { db = { npcFaceCache = opts.saved or {} } }
    H.loadModule("MapSearch/NpcFaces.lua", env, ns)
    w.Faces, w.db = ns.NpcFaces, env.EasyFind.db
    w.paint = function(row, face) w.painted[#w.painted + 1] = { row = row, face = face } end
    return w
end

local CODY, PAIGE, NOBODY = 267001, 267000, 999999

-- Time walked in small steps: the clock fires only what is due as it jumps.
local function Wait(w, seconds)
    for _ = 1, math.floor(seconds / 0.05 + 0.5) do w.env._clock:advance(0.05) end
end

local tests = {}

function tests.aNeverMetCreature_getsItsFace_fromTheAskAfterTheFetch()
    local w = World({ server = { [CODY] = 144947 } })
    local row, data = {}, { npcID = CODY }
    w.Faces.Watch(row, CODY, data, w.paint)
    H.assertEq(#w.painted, 0, "nothing until the game answers")
    Wait(w, 5)
    H.assertEq(#w.painted, 1, "painted once")
    H.assertTrue(w.painted[1].row == row and w.painted[1].face == 144947, "the row that waits, with Cody's model")
    H.assertEq(data.displayID, 144947, "the row's data keeps it")
    H.assertEq(w.db.npcFaceCache[CODY], 144947, "saved by creature id")
    H.assertTrue(w.asks[CODY] >= 2, "asked again after the fetch")
    H.assertFalse(w.model.shown, "the model goes when the asking is done")
end

function tests.aSavedFace_isPaintedAtOnce_withNoAsk()
    local w = World({ saved = { [PAIGE] = 144946 } })
    local data = { npcID = PAIGE }
    w.Faces.Watch({}, PAIGE, data, w.paint)
    H.assertEq(#w.painted, 1, "at once")
    H.assertEq(data.displayID, 144946)
    H.assertEq(w.feeds, 0, "the game is not asked")
    H.assertEq(w.Faces.Known(PAIGE), 144946)
end

function tests.aRowShowingSomethingElse_isNotPainted_theFaceIsStillKept()
    local w = World({ server = { [CODY] = 144947 } })
    local row = {}
    w.Faces.Watch(row, CODY, { npcID = CODY }, w.paint)
    w.Faces.Watch(row, nil)
    Wait(w, 5)
    H.assertEq(#w.painted, 0, "the row moved on")
    H.assertEq(w.Faces.Known(CODY), 144947, "kept for the next row that shows him")
end

function tests.anIdNoCreatureHas_isGivenUp_andNotAskedAgain()
    local w = World({})
    w.Faces.Watch({}, NOBODY, { npcID = NOBODY }, w.paint)
    Wait(w, 60)
    local asked = w.asks[NOBODY]
    H.assertEq(asked, 8, "a few asks over some seconds")
    H.assertFalse(w.model.shown, "then the model goes")
    w.Faces.Watch({}, NOBODY, { npcID = NOBODY }, w.paint)
    Wait(w, 60)
    H.assertEq(w.asks[NOBODY], asked, "not asked again this session")
    H.assertEq(#w.painted, 0)
end

function tests.manyRows_oneCreatureAskedATick()
    local server = {}
    for id = 1, 20 do server[id] = 1000 + id end
    local w = World({ server = server })
    local rows = {}
    for id = 1, 20 do
        rows[id] = {}
        w.Faces.Watch(rows[id], id, { npcID = id }, w.paint)
    end
    Wait(w, 1)
    H.assertTrue(w.feeds <= 7, "about one ask a tick, not all at once: " .. w.feeds)
    Wait(w, 30)
    H.assertEq(#w.painted, 20, "every row gets its face")
end

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

function tests.everyRowPainter_asksForAMissingFace_theCatalogReadsTheAnswers()
    local place = Read("MapSearch/PlaceList.lua")
    H.assertTrue(place:find("ns.NpcFaces.Watch(row, not data.displayID and data.npcID or nil, data, PaintRowFace)", 1, true) ~= nil,
        "the map's place list")
    local rows = Read("Search/Results/Render/RowContent.lua")
    local start = assert(rows:find("function Render.RowContent(owner, resultRow, entry, state, isInertRow)", 1, true))
    local clear = rows:find("ns.NpcFaces.Watch(resultRow, nil)", start, true)
    H.assertTrue(clear ~= nil and clear < start + 1200, "a results row waits for nothing as it is drawn again")
    H.assertTrue(rows:find("ns.NpcFaces.Watch(resultRow, data.npcID, data, DrawFace)", 1, true) ~= nil, "the search results")
    local npcs = Read("MapSearch/Npcs.lua")
    local _, reads = npcs:gsub("Rec%.display%(i%)", "")
    H.assertEq(reads, 1, "the catalog's model read only through Display(i), which asks the learned faces")
end

local pass, fail, failures = H.runSuite("NpcFaces", tests)
return { pass = pass, fail = fail, failures = failures }
