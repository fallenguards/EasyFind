-- EasyFind's page in the game's settings window (ESC > Options > AddOns):
-- one entry with a button that opens EasyFind's own options window. The
-- window was once built inside the page and its nine tabs, a hitch on every
-- visit (2026-12-07).
local H = require("Harness")

local function Read(rel)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
    local src = f:read("*a")
    f:close()
    return src
end

local function Page(inCombat)
    local src = Read("Core/Main.lua")
    local from = assert(src:find("local function RegisterBlizzardOptionsStub()", 1, true))
    local to = assert(src:find("    -- Hide the search bar while Blizzard settings are open", from, true))
    local seen = { categories = 0, subcategories = 0, shown = 0 }
    local buttons = {}
    local function Region()
        local r = {}
        function r:SetPoint() end
        function r:SetText(t) self.text = t end
        function r:GetStringWidth() return 100 end
        function r:SetJustifyH() end
        buttons.texts = buttons.texts or {}
        buttons.texts[#buttons.texts + 1] = r
        return r
    end
    local function Frame(_, _, _, template)
        local f = { scripts = {} }
        function f:Hide() end
        function f:SetScript(which, fn) self.scripts[which] = fn end
        function f:CreateFontString() return Region() end
        function f:SetText(t) self.text = t end
        function f:GetFontString() return Region() end
        function f:SetSize() end
        function f:SetPoint() end
        if template then buttons[#buttons + 1] = f end
        return f
    end
    local settingsPanel = { shown = true }
    function settingsPanel:IsShown() return self.shown end
    local ns = {
        BUILD = "9.9.9",
        Utils = { SecureCall = function(fn, ...) seen.secure = true return fn(...) end },
        RequestOptionsPanel = function() return true end,
        Options = { Show = function() seen.shown = seen.shown + 1 end },
    }
    local env = setmetatable({
        ns = ns, Utils = ns.Utils, L = setmetatable({}, { __index = function(_, k) return k end }),
        CreateFrame = Frame, SettingsPanel = settingsPanel,
        InCombatLockdown = function() return inCombat end,
        HideUIPanel = function(f) f.shown = false end,
        Settings = {
            RegisterCanvasLayoutCategory = function() seen.categories = seen.categories + 1 return {} end,
            RegisterAddOnCategory = function() end,
            RegisterCanvasLayoutSubcategory = function() seen.subcategories = seen.subcategories + 1 end,
        },
    }, { __index = _G })
    local body = src:sub(from, to - 1) .. "end\nreturn RegisterBlizzardOptionsStub"
    assert(load(body, "=RegisterBlizzardOptionsStub", "t", env))()()
    return seen, buttons, settingsPanel
end

local tests = {}

function tests.onePage_noTabsUnderIt()
    local seen = Page(false)
    H.assertEq(seen.categories, 1, "EasyFind listed once")
    H.assertEq(seen.subcategories, 0, "no tabs under it")
end

function tests.theButton_closesTheGamesWindow_andOpensOurs()
    local seen, buttons, settingsPanel = Page(false)
    H.assertEq(#buttons, 1, "one button")
    H.assertEq(buttons[1].text, "CMD_DESC_OPTIONS", "Open EasyFind options")
    buttons[1].scripts.OnClick(buttons[1])
    H.assertEq(settingsPanel.shown, false, "the game's window steps aside")
    H.assertTrue(seen.secure, "through a secure call")
    H.assertEq(seen.shown, 1, "our window opens")
end

-- The other ways in, under the button: the search's settings word, the
-- minimap button, /ef.
function tests.thePage_namesTheOtherWaysIn()
    local _, buttons = Page(false)
    local said = {}
    for _, r in ipairs(buttons.texts) do said[#said + 1] = r.text or "" end
    H.assertTrue(table.concat(said, "|"):find("OPT_PAGE_OTHER_WAYS", 1, true) ~= nil, "the line is on the page")
    local en = Read("Locales/enUS.lua"):match('L%["OPT_PAGE_OTHER_WAYS"%]%s*=%s*"([^"]+)"')
    H.assertTrue(en and en:find("/ef", 1, true) and en:find("minimap", 1, true) and select(2, en:gsub("%%s", "")) == 1,
        "the search word, the minimap button and /ef")
end

function tests.inAFight_ourWindowOpensOverTheGames()
    local seen, buttons, settingsPanel = Page(true)
    buttons[1].scripts.OnClick(buttons[1])
    H.assertEq(settingsPanel.shown, true, "the game's window left as it is")
    H.assertEq(seen.shown, 1)
end

function tests.nothingEmbedsTheWindow()
    local options = Read("Apps/Options/OptionsPanel.lua")
    for _, gone in ipairs({ "EmbedInBlizzardPanel", "SetPagedLayout", "RestoreStandalone", "FitToHost" }) do
        H.assertNil(options:find(gone, 1, true), gone .. " is gone")
    end
end

local pass, fail, failures = H.runSuite("OptionsSettingsPage", tests)
return { pass = pass, fail = fail, failures = failures }
