-- Our extensions go by their full names in what players read: "with the
-- Questie extension" reads as the Questie addon itself. The newest changelog
-- entry and the What's New text name one only as "EasyFind: <Name> Extension".
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

-- Words before "extension" that name no extension.
local GENERIC = { a = true, an = true, the = true, each = true, every = true, its = true, this = true,
                  that = true, any = true, your = true, our = true, one = true,
                  hide = true }   -- the setting Hide extension recommendations

-- Each "<Word> extension" not inside "EasyFind: ... Extension".
local function BareNames(text)
    local bare = {}
    for at, word in text:gmatch("()([%w']+) [Ee]xtension%f[^%w]") do
        if not GENERIC[word:lower()] then
            local before = text:sub(math.max(1, at - 60), at - 1)
            local full = before:match("EasyFind: [^%.,;%(\n]*$")
            if not full then bare[#bare + 1] = word .. " extension" end
        end
    end
    return bare
end

local tests = {}

function tests.bareNames_areFound()
    H.assertEq(#BareNames("Ctrl on a quest with the Questie extension"), 1)
    H.assertEq(#BareNames("The Notes extension's settings"), 1)
    H.assertEq(#BareNames("With EasyFind: Questie Extension, Ctrl lists the chain"), 0)
    H.assertEq(#BareNames("Get EasyFind: GPS Navigation Extension to navigate here"), 0)
    H.assertEq(#BareNames("each extension may add rows; gear extensions too"), 0)
    H.assertEq(#BareNames("toggle on Hide extension recommendations in the settings"), 0)
end

function tests.theNewestChangelogEntry_usesFullNames()
    local log = Read("CHANGELOG.md")
    local s = assert(log:find("\n## %["), "an entry")
    local e = log:find("\n## %[", s + 1) or #log
    local entry = log:sub(s, e)
    H.assertEq(table.concat(BareNames(entry), ", "), "", "the newest entry names an extension by its full name")
end

function tests.whatsNew_usesFullNames()
    local enUS = Read("Locales/enUS.lua")
    local s = assert(enUS:find('L["WHATSNEW_BODY"]', 1, true))
    local e = enUS:find("\n\n", s, true) or #enUS
    H.assertEq(table.concat(BareNames(enUS:sub(s, e)), ", "), "", "What's New names an extension by its full name")
end

local pass, fail, failures = H.runSuite("PublicExtensionNames", tests)
return { pass = pass, fail = fail, failures = failures }
