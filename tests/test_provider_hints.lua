-- Every search provider of EasyFind's own says on hover what a click does.
local H = require("Harness")

local function Read(rel)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

-- The provider tables a file registers: key and body.
local function Providers(src)
    local out, at = {}, 1
    while true do
        local _, open = src:find("RegisterSearchProvider({\n", at, true)
        if not open then break end
        local close = assert(src:find("\n})", open, true), "a provider table left open")
        local body = src:sub(open, close)
        out[#out + 1] = { key = body:match('key = "([%w_-]+)"') or "?", body = body }
        at = close
    end
    return out
end

-- GetActionHint alone, over the real hint words.
local function LoadHints(providerOf)
    local env = H.newEnv()
    env._G = env
    local ns = H.newNs(env)
    H.loadModule("Search/Results/Gestures.lua", env, ns)
    local src = Read("Search/Results/ActionHints.lua")
    local s = assert(src:find("\nfunction Handlers:GetActionHint(data)\n", 1, true))
    local e = select(2, assert(src:find("\n    return nil\nend\n", s, true)))
    local Gestures = ns.ResultGestures
    local function Hint(...)
        local parts = {}
        for i = 1, select("#", ...), 2 do parts[#parts + 1] = select(i, ...) .. ": " .. select(i + 1, ...) end
        return table.concat(parts, " | ")
    end
    local Handlers = {}
    local fenv = setmetatable({
        Handlers = Handlers, Gestures = Gestures, V = Gestures.V, Hint = Hint, HINTS = {},
        ns = { Extensions = { ProviderOf = providerOf } },
    }, { __index = _G })
    assert(load(src:sub(s, e), "=ActionHints.lua GetActionHint", "t", fenv))()
    return Handlers, ns
end

-- The hint field a provider's source gives, run against row.
local function HintOf(rel, key, ns, extra)
    for _, p in ipairs(Providers(Read(rel))) do
        if p.key == key then
            local expr = assert(p.body:match("\n    hint = (.-),\n"), key .. " gives no hint")
            local env = setmetatable({ L = ns.L, _G = {} }, { __index = _G })
            for k, v in pairs(extra or {}) do env[k] = v end
            return assert(load("return " .. expr, "=" .. key .. " hint", "t", env))()
        end
    end
    error(key .. " not registered in " .. rel)
end

local tests = {}

function tests.everyProviderOfOursGivesAHint()
    local missing, seen = {}, 0
    local p = io.popen('git -C "' .. H.ADDON_ROOT .. '" ls-files "*.lua"')
    for rel in p:lines() do
        if not rel:match("^tests/") and not rel:match("^Locales/") and not rel:match("^dev/") then
            for _, provider in ipairs(Providers(Read(rel))) do
                seen = seen + 1
                if not provider.body:find("\n    hint = ", 1, true) then
                    missing[#missing + 1] = rel .. " (" .. provider.key .. ")"
                end
            end
        end
    end
    p:close()
    H.assertTrue(seen >= 4, "providers found: " .. seen)
    H.assertEq(#missing, 0, "no hover hint: " .. table.concat(missing, ", "))
end

function tests.aQuicklistRowSaysAClickOpensIt()
    local provider = {}
    local Handlers, ns = LoadHints(function(data) return data.category == "Quicklist" and provider or nil end)
    provider.hint = HintOf("Apps/Quicklists/Quicklists.lua", "quicklists", ns)
    H.assertEq(Handlers:GetActionHint({ name = "Daily", category = "Quicklist", quicklistID = 3 }),
        ns.L["HINT_CLICK"] .. ": " .. ns.L["HINT_OPEN"])
end

function tests.aSnippetRowSaysAClickEditsIt()
    local provider = {}
    local Handlers, ns = LoadHints(function(data) return data.category == "Snippet" and provider or nil end)
    local hints = { open = { click = ns.L["HINT_OPEN"] }, edit = { click = "Edit" } }
    provider.hint = HintOf("Apps/Snippets/Snippets.lua", "snippets", ns, { ROW_HINTS = hints })
    local click = ns.L["HINT_CLICK"] .. ": "
    H.assertEq(Handlers:GetActionHint({ name = "gg", category = "Snippet", snippetIndex = 1 }), click .. "Edit")
    H.assertEq(Handlers:GetActionHint({ name = "Create Snippet", category = "Snippet", createRow = true }),
        click .. ns.L["HINT_OPEN"], "the create row")
    H.assertEq(Handlers:GetActionHint({ name = "Snippets", category = "Snippet", snippetsLauncher = true }),
        click .. ns.L["HINT_OPEN"], "the launcher row")
    local src = Read("Apps/Snippets/Snippets.lua")
    H.assertTrue(src:find('local ROW_HINTS = { open = { click = L["HINT_OPEN"] }, edit = { click = _G["EDIT"] or "Edit" } }',
        1, true) ~= nil, "the hint words")
end

function tests.aNoteRowSaysAClickOpensIt_andALinkRowKeepsItsOwn()
    local provider = {}
    local Handlers, ns = LoadHints(function(data) return data.category == "Notes" and provider or nil end)
    provider.hint = HintOf("Core/Extensions.lua", "notes", ns)
    H.assertEq(Handlers:GetActionHint({ name = "Shopping", category = "Notes", noteID = 7 }),
        ns.L["HINT_CLICK"] .. ": " .. ns.L["HINT_OPEN"])
    H.assertEq(Handlers:GetActionHint({ name = "Shopping", category = "Notes", noteLink = "x", hint = "its own" }),
        "its own")
end

local pass, fail, failures = H.runSuite("ProviderHints", tests)
return { pass = pass, fail = fail, failures = failures }
