local _, ns = ...
local L = ns.L

-- The report every bug report carries (/ef bug, /ef status, a route's
-- report): the client, the addons beside EasyFind, the settings changed and
-- the profile as a share code to import. English: it is read by us.
local Report = {}
ns.Report = Report

local sformat, tconcat, tsort = string.format, table.concat, table.sort
local SUBKEY_CAP = 20

local function Flavor()
    local caps = ns.Caps or {}
    if caps.forever then return "WoW Forever" end
    if caps.era then return "Classic Era" end
    if caps.tbc then return "TBC Classic" end
    if caps.mists then return "Mists Classic" end
    return "Retail"
end

local function Shown(v)
    if type(v) == "string" then return sformat("%q", v) end
    return tostring(v)
end

-- Loaded addons with their versions: EasyFind's own, then the rest.
local function Addons()
    local own, other = {}, {}
    local A = C_AddOns
    for i = 1, A and A.GetNumAddOns and A.GetNumAddOns() or 0 do
        local name = A.GetAddOnInfo(i)
        if name and A.IsAddOnLoaded(name) and not name:find("^Blizzard_") then
            local version = A.GetAddOnMetadata(name, "Version")
            local list = name:find("^EasyFind") and own or other
            list[#list + 1] = (version and version ~= "") and (name .. " " .. version) or name
        end
    end
    tsort(own)
    tsort(other)
    return own, other
end

-- Every setting off its default: a table's own entries one level down.
local function ChangedSettings(out)
    local db, defaults, Profiles = EasyFind.db, ns.DB_DEFAULTS or {}, ns.Profiles
    local keys = {}
    for key in pairs(db) do
        if Profiles.IsSettingKey(key) then keys[#keys + 1] = key end
    end
    tsort(keys)
    for _, key in ipairs(keys) do
        local value, default = db[key], defaults[key]
        if type(value) == "table" then
            local subs = {}
            for sub, v in pairs(value) do
                if type(v) ~= "table" and (type(default) ~= "table" or default[sub] ~= v) then
                    subs[#subs + 1] = sformat("%s.%s = %s", key, tostring(sub), Shown(v))
                end
            end
            tsort(subs)
            for i = 1, math.min(#subs, SUBKEY_CAP) do out[#out + 1] = subs[i] end
            if #subs > SUBKEY_CAP then out[#out + 1] = sformat("%s: %d more", key, #subs - SUBKEY_CAP) end
        elseif value ~= default then
            out[#out + 1] = sformat("%s = %s", key, Shown(value))
        end
    end
end

-- The profile as a share code, remembered picks in; snippets stay out.
local function ProfileCode()
    local Profiles = ns.Profiles
    local include = {}
    for _, sec in ipairs(Profiles.SECTIONS) do
        if sec.id ~= "snippets" then include[sec.id] = true end
    end
    return Profiles:Export(include)
end

-- extra: lines about the report's subject (a route), after the header.
function Report.Build(extra)
    local lines = {}
    local function Add(text) lines[#lines + 1] = text end
    Add("EasyFind " .. tostring(ns.version))
    for _, line in ipairs(extra or {}) do Add(line) end
    local version, build, _, toc = GetBuildInfo()
    Add(sformat("Client: %s %s (%s), toc %s, %s", Flavor(), tostring(version), tostring(build), tostring(toc),
        tostring(GetLocale())))
    local width, height = GetPhysicalScreenSize()
    local db = EasyFind.db or {}
    Add(sformat("Display: %sx%s, UI scale %.2f, bar %.2f, results %.2f", tostring(width), tostring(height),
        UIParent:GetScale(), db.uiSearchScale or 1, db.uiResultsScale or 1))
    local map = C_Map.GetBestMapForUnit("player")
    local info = map and C_Map.GetMapInfo(map)
    local _, class = UnitClass("player")
    Add(sformat("Where: %s (map %s), %s level %s %s", info and info.name or "?", tostring(map),
        tostring(UnitFactionGroup("player")), tostring(UnitLevel("player")), tostring(class)))
    local own, other = Addons()
    Add("EasyFind parts: " .. tconcat(own, ", "))
    Add(sformat("Other addons (%d): %s", #other, #other > 0 and tconcat(other, ", ") or "none"))
    Add("")
    Add("Settings changed:")
    local changed = {}
    if EasyFind.db then ChangedSettings(changed) end
    if #changed == 0 then Add("none") end
    for _, line in ipairs(changed) do Add(line) end
    local code = EasyFind.db and ProfileCode()
    if code then
        Add("")
        Add("Settings code (Options > Profiles > Import):")
        Add(code)
    end
    return tconcat(lines, "\n")
end

-- The report to copy; its button shows the form's link (onForm).
function Report.Open(extra, onForm)
    ns.ShowPasteDialog({
        title = L["OPT_REPORT_BUG"],
        hint = L["REPORT_HINT"],
        acceptText = L["REPORT_FORM"],
        text = Report.Build(extra),
        onAccept = onForm,
    })
end
