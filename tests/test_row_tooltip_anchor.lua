-- A row's tooltip is owned with ANCHOR_PRESERVE (Search/Results/Tooltips.lua
-- AnchorRowTooltip). The client's comparison manager slides a tooltip whose
-- compare frames do not fit beside it with SetAnchorType(anchorType,
-- slide, 0); on a tooltip owned with ANCHOR_NONE that drops the points the
-- edge placement set, and the tooltip was up with its lines and no
-- rectangle from the second gear hover on (retail, 2026-11-02, /efd
-- iconwatch). ANCHOR_PRESERVE is the one anchor the manager leaves alone.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local tests = {}

function tests.theRowTooltipIsOwnedWithAnchorPreserve()
    local src = Read("Search/Results/Tooltips.lua")
    local s = assert(src:find("function Tooltips:AnchorRowTooltip(tooltip, ownerFrame)", 1, true))
    local body = src:sub(s, assert(src:find("\nend\n", s, true)))
    H.assertTrue(body:find('tooltip:SetOwner(ownerFrame, "ANCHOR_PRESERVE")', 1, true) ~= nil, "owned with ANCHOR_PRESERVE")
    H.assertNil(body:find('SetOwner(ownerFrame, "ANCHOR_NONE")', 1, true), "never ANCHOR_NONE: the compare slide drops its points")
    H.assertTrue(body:find("self:PlaceAtPanelEdge(tooltip, ownerFrame)", 1, true) ~= nil, "the edge placement stays")
end

-- The equipped item's compare frames show beside a row's tooltip only
-- while the compare key is held, as Classic shows them; the client's
-- always-compare option doubled every gear row's tooltip width. A compare
-- hidden is emptied by the client and never shows again: shown again on
-- the key, nothing stuck, 70 tries a press (comparekey, 2026-12-08: "hold
-- shift, move OFF the item, then back on"); the key's edge draws the row's
-- tooltip anew, as a hover does.
function tests.comparesFollowTheKeyByDrawingTheRowAgain()
    local src = Read("Search/Results/Tooltips.lua")
    local s = assert(src:find("local function HookCompareTooltip(compare, tooltip)", 1, true))
    local body = src:sub(s, assert(src:find("\nend\n", s, true)))
    H.assertTrue(body:find('if not IsModifiedClick("COMPAREITEMS") and not tooltip._efCompareAlways then\n'
        .. '            self:Hide()\n            if ns.WatchCompareKey then ns.WatchCompareKey() end\n            return\n'
        .. '        end', 1, true) ~= nil, "a compare shown without the key is hidden and the key watched")
    H.assertTrue(body:find("ReassertCompareAnchors()", 1, true) ~= nil, "with the key it sits outward of the tooltip")
    H.assertNil(src:find("compare:SetShown(want)", 1, true), "never shown again: the client emptied it")
    local rows = Read("Search/Results/Rows/Tooltips.lua")
    H.assertTrue(rows:find("function ns.WatchCompareKey()", 1, true) ~= nil)
    H.assertTrue(rows:find("if own and self.data.itemID then WatchHeldKeys(self) end", 1, true) ~= nil,
        "an item row's tooltip watches the key from its hover")
    H.assertTrue(rows:find("        row:_efRedrawTooltip()", 1, true) ~= nil, "the key's edge draws it again")
end

-- A provider's compare (API, MINOR 16): its rows show the worn piece with
-- no key, every other row keeps the key; set after the anchor clears it.
function tests.aProvidersCompare_onItsRowsOnly()
    local src = Read("Search/Results/Tooltips.lua")
    local at = assert(src:find("function Tooltips:AnchorRowTooltip(tooltip, ownerFrame)", 1, true))
    local anchor = src:sub(at)
    H.assertTrue(anchor:find('tooltip:SetOwner(ownerFrame, "ANCHOR_PRESERVE")\n    tooltip._efCompareAlways = nil', 1, true)
        ~= nil, "every row's tooltip starts without it")
    local hooks = src:sub(assert(src:find("local function InstallEdgeHooks(tooltip)", 1, true)), at)
    H.assertTrue(hooks:find("self._efCompareAlways = nil", 1, true) ~= nil, "and it goes with the tooltip")
    H.assertTrue(src:find("tooltip._efCompareAlways = ns.Extensions.CompareAlways(provider, data) or nil\n"
        .. "        local ok, filled = ns.Extensions.Run(provider.tooltip, data, tooltip)", 1, true) ~= nil,
        "a link's hover of a provider's row")
    H.assertTrue(Read("Search/Results/Rows/Tooltips.lua"):find("AnchorRowTooltip(GameTooltip, self)\n"
        .. "            GameTooltip._efCompareAlways = ns.Extensions.CompareAlways(provider, self.data) or nil\n"
        .. "            local ok, filled = ns.Extensions.Run(provider.tooltip, self.data, GameTooltip)", 1, true) ~= nil,
        "a provider's row")
end

-- The fit shrinks from the base scale, never from the last showing's: a
-- tooltip re-owned while up keeps its scale, and a fit from a shrunk scale
-- shrank it again at every re-hover (retail, 2026-11-02).
function tests.theScaleIsResetBeforeEveryFit()
    local src = Read("Search/Results/Tooltips.lua")
    local s = assert(src:find("local function ApplySearchTooltipScale(tooltip)", 1, true))
    local body = src:sub(s, assert(src:find("\nend\n", s, true)))
    H.assertNil(body:find("if s == 1.0 then return end", 1, true), "no early return at scale 1: the reset must run")
    H.assertTrue(body:find("tooltip:SetScale(tooltip._efBaseScale * s)", 1, true) ~= nil)
end

local pass, fail, failures = H.runSuite("RowTooltipAnchor", tests)
return { pass = pass, fail = fail, failures = failures }
