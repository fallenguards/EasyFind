-- The search bar's first focus must stay cheap: providers, the settings
-- index and the item catalog are loaded by the query funnels (the catalog at
-- login), not by focusing the bar. Extensions still hear searchFocused.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local tests = {}

function tests.firstFocus_doesNotWarmTheSearchDatabase()
    local src = Read("Search/SearchBar.lua")
    local from = assert(src:find('editBox:SetScript("OnEditFocusGained", function(self)', 1, true))
    local body = src:sub(from, src:find("\n    end)\n", from, true))
    H.assertNotNil(body:find('API.Fire("easyfind", "searchFocused")', 1, true), "extensions still hear focus")
    H.assertNil(body:find("LoadDeferredSyncProvidersStaggered", 1, true), "no provider warm on focus")
    H.assertNil(body:find("WarmSearchHotPath()", 1, true), "no result-button warm on focus")
    H.assertNil(body:find("ns.RequestItemCatalog(false)", 1, true), "no item catalog load on focus")
    H.assertNil(body:find("ns.RequestSettingsSearch", 1, true), "no settings search load on focus")
end

function tests.login_doesNotPrewarmProvidersOrSettings()
    local src = Read("Core/Main.lua")
    H.assertNil(src:find("LoadDeferredSyncProvidersStaggered", 1, true), "no provider warm at login")
    H.assertNil(src:find("RequestSettingsSearch(false)", 1, true), "no settings preload at login")
    H.assertNotNil(src:find("ns.RequestItemCatalog(false)", 1, true), "item catalog loaded at login")
end

local pass, fail, failures = H.runSuite("SearchWarmupLazy", tests)
return { pass = pass, fail = fail, failures = failures }
