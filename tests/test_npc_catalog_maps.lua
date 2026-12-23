-- Each client's creatures are placed on that client's own maps: Era's
-- Stormwind, Mulgore, Redridge and Eastern Plaguelands cover other ground
-- than Forever's.
local H = require("Harness")

local OFF_YD = 5       -- the areas' world spots are whole yards, their map spots four digits
local ON_IT = 0.004    -- of the map

local function Source(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a")
    f:close()
    return src
end

local tests = {}

function tests.theCatalogsMaps_areTheClientsOwn()
    for _, client in ipairs({ "Era", "TBC", "Forever" }) do
        local planes = {}
        local line = assert(Source("Database/Npcs_" .. client .. ".lua"):match("\n    planes = ([^\n]+)"), client)
        for m, ci, top, down, left, right in line:gmatch("%[(%d+)%] = { (%d+), ([%d.-]+), ([%d.-]+), ([%d.-]+), ([%d.-]+) }") do
            planes[tonumber(m)] = { tonumber(ci), tonumber(top), tonumber(down), tonumber(left), tonumber(right) }
        end
        local seen, wrong = 0, {}
        local areas = Source("MapSearch/Areas_" .. client .. ".lua")
        for m, x, y, ci, wx, wy in areas:gmatch("m = (%d+), x = ([%d.]+), y = ([%d.]+), ci = (%d+), wx = (-?%d+), wy = (-?%d+)") do
            local p = planes[tonumber(m)]
            if p and p[1] == tonumber(ci) then
                seen = seen + 1
                local dx, dy = p[2] + p[3] * y - wx, p[4] + p[5] * x - wy
                if (dx * dx + dy * dy) ^ 0.5 > OFF_YD then wrong[m] = true end
            end
        end
        H.assertTrue(seen > 100, client .. ": areas read, " .. seen)
        local list = {}
        for m in pairs(wrong) do list[#list + 1] = m end
        table.sort(list)
        H.assertEq(table.concat(list, " "), "", client .. ": maps placed on another client's ground")
    end
end

function tests.erasCreatures_standAtTheirPlaces()
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.EasyFind._ns = ns
    ns.Caps = { era = true, instanceTable = true }
    local function vec(x, y) return { x = x, y = y, GetXY = function(self) return self.x, self.y end } end
    env.CreateVector2D = vec
    env.C_Item = { GetItemSubClassInfo = function() return nil end }
    local side
    env.UnitFactionGroup = function() return side end
    env.C_Map = {
        GetBestMapForUnit = function() return 1453 end,
        GetPlayerMapPosition = function() return vec(0.5, 0.5) end,
        GetWorldPosFromMapPos = function(_, v) return 0, vec(v.x * 1000, v.y * 1000) end,
        GetMapInfo = function(m) return { name = "Map " .. m } end,
    }
    ns.MapSearch = { PlayerFaction = function() end }
    ns.MapSearchSearch = { PreparePOI = function(p) p.nameLower = string.lower(p.name) return p end }
    env.EasyFind.db = {}
    H.loadModule("Database/Npcs_Era.lua", env, ns)
    H.loadModule("MapSearch/Npcs.lua", env, ns)
    ns.Npcs.Load()
    local places = Source("Database/StaticLocations_Era.lua")
    -- One creature of a kind that has one place on each of the four maps' towns.
    for _, case in ipairs({ { 1453, "innkeeper allison", "innkeeper" }, { 1433, "innkeeper brianna", "innkeeper" },
                            { 1412, "innkeeper kauth", "innkeeper", "Horde" }, { 1423, "jessica chambers", "innkeeper" } }) do
        local s = assert(places:find("[" .. case[1] .. "] = {", 1, true))
        local block = places:sub(s, places:find("\n    },", s, true))
        local rows = {}
        side = case[4] or "Alliance"
        ns.MapSearch.AppendNpcRows(rows, {}, case[2], case[1])
        H.assertTrue(#rows > 0, case[2] .. " is listed")
        local nearest = math.huge
        for px, py in block:gmatch('category = "' .. case[3] .. '", x = ([%d.]+), y = ([%d.]+)') do
            nearest = math.min(nearest, ((rows[1].x - px) ^ 2 + (rows[1].y - py) ^ 2) ^ 0.5)
        end
        H.assertTrue(nearest < ON_IT, ("%s: %.4f of the map from the inn"):format(case[2], nearest))
    end
end

local pass, fail, failures = H.runSuite("NpcCatalogMaps", tests)
return { pass = pass, fail = fail, failures = failures }
