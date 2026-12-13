-- The item grid (Search/Results/ItemGrid.lua): a character's containers
-- in slot order, words filtering it, a place word keeping to its place
-- with a chip that says so, and the bar's arrows walking the cells.
local H = require("Harness")

-- A widget that keeps what was set on it and makes children of its own.
local made = {}
local function Widget()
    local w = { _shown = true }
    made[#made + 1] = w
    return setmetatable(w, { __index = function(_, k)
        if k == "SetText" then return function(self, s) self._text = s end end
        if k == "GetText" then return function(self) return self._text end end
        if k == "Show" then return function(self) self._shown = true end end
        if k == "Hide" then return function(self) self._shown = false end end
        if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
        if k == "LockHighlight" then return function(self) self._locked = true end end
        if k == "UnlockHighlight" then return function(self) self._locked = false end end
        if k == "GetWidth" then return function() return 400 end end
        if k == "GetFrameLevel" then return function() return 5 end end
        if k == "GetStringWidth" then return function() return 40 end end
        if k == "GetVerticalScroll" then return function() return 0 end end
        if k == "IsMouseOver" or k == "HasFocus" then return function() return false end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return Widget() end end
        if k == "GetFontString" then return function(self) self._fs = self._fs or Widget() return self._fs end end
        if k == "SetAttribute" then return function(self, a, v) self._attr = self._attr or {}; self._attr[a] = v end end
        if k == "GetAttribute" then return function(self, a) return self._attr and self._attr[a] end end
        if k == "SetScript" then return function(self, n, fn) self._scripts = self._scripts or {}; self._scripts[n] = fn end end
        if k == "SetCooldown" then return function(self, start, duration) self._cd = { start, duration } end end
        if k == "Clear" then return function(self) self._cd = nil end end
        if k == "SetBagItem" then return function(self, bag, slot) self._bagItem = bag .. "/" .. slot end end
        if k == "SetItemByID" then return function(self, id) self._bagItem, self._itemID = nil, id end end
        if k == "SetHyperlink" then return function(self) self._bagItem = nil end end
        -- Methods are capitalized; a plain field is unset.
        if k:find("^%u") then return function() end end
        return nil
    end })
end

local function Cell(name, place, id)
    return { itemID = id, name = name, count = 1, place = place, folded = name:lower(), icon = 1 }
end

local function Grid(sections, setup)
    local env = H.newEnv()
    local ns = H.newNs(env)
    local priced = setup and setup(env, ns)
    env.combat, env.shift = false, false
    env.InCombatLockdown = function() return env.combat end
    env.IsShiftKeyDown = function() return env.shift end
    env.IsControlKeyDown = function() return false end
    env.UnitName = function() return "Thrall" end
    env.GetRealmName = function() return "Realm" end
    -- The Hearthstone (6948) cools down; its bag holds it at 0/1.
    env.C_Container = {
        GetItemCooldown = function(id) if id == 6948 then return 100, 900, 1 end return 0, 0, 1 end,
        GetContainerItemID = function(bag, slot) if bag == 0 and slot == 1 then return 6948 end end,
    }
    env.CreateFrame = function() return Widget() end
    env.GameTooltip = Widget()
    env.EasyFind.db.uiResultsRows = 4
    local resultsFrame = Widget()
    resultsFrame.scrollChild = Widget()
    resultsFrame.scrollFrame = Widget()
    local navFrame = Widget()
    ns.Search.GetResultsFrame = function() return resultsFrame end
    ns.Search.GetResultButtons = function() return {} end
    ns.Search.ClearResultShortcutBindings = function() end
    ns.Search.GetNavFrame = function() return navFrame end
    ns.Search.GetSearchFrame = function() return nil end
    ns.Results.GetActiveTheme = function() return { resultsPadTop = 4, resultsPadBot = 4 } end
    ns.Results.GetRowUnitHeight = function() return 36 end
    ns.ResultRender.ApplyResultsFrameLayout = function() end
    ns.ResultRender.ResultsWidth = function(_, frame) return frame:GetWidth() end
    ns.WarbandBankLabel = function() return "Warband Bank" end
    local Data = {}
    local folded = { bank = "bank", bags = "bags", bag = "bag", voucher = "voucher", potion = "potion" }
    function Data.Fold(s) return (s or ""):lower() end
    function Data.Words(q, out)
        for i = #out, 1, -1 do out[i] = nil end
        for w in (q or ""):lower():gmatch("%S+") do out[#out + 1] = folded[w] or w end
        return out
    end
    function Data.MatchesAll(text, words, skip)
        for i = 1, #words do
            if not (skip and skip[i]) and not text:find(words[i], 1, true) then return false end
        end
        return true
    end
    function Data.PlaceLabel(place) return place == "bank" and "Bank" or "Bags" end
    function Data.Sections() return sections end
    ns.CharacterData = Data
    if priced then H.loadModule("Search/NetWorth.lua", env, ns) end
    H.loadModule("Search/Results/Grids.lua", env, ns)
    made = {}
    H.loadModule("Search/Results/ItemGrid.lua", env, ns)
    return ns, env
end

local function Sections()
    return {
        { header = "Backpack", place = "bags", cells = { Cell("Bank Voucher", "bags", 1), Cell("Mana Potion", "bags", 2) } },
        { header = "Bank", place = "bank", cells = { Cell("Silk Cloth", "bank", 3) } },
    }
end

local function Host()
    for _, w in ipairs(made) do
        if w.countText then return w end
    end
end

local function Focused()
    for _, w in ipairs(made) do
        if w._locked and w.cell then return w.cell.name end
    end
end

local tests = {}

function tests.noWords_everyItem_counted()
    local ns = Grid(Sections())
    ns.Results:ShowItemGrid({ charKey = "Jaina-Realm", gridKind = "items" }, "")
    local host = Host()
    H.assertEq(host.countText._text, "3/3")
    H.assertFalse(host.chip._shown, "no place chosen")
end

function tests.aPlaceWordAlone_keepsToThatPlace_withAChip()
    local ns = Grid(Sections())
    ns.Results:ShowItemGrid({ charKey = "Jaina-Realm", gridKind = "items" }, "bank")
    local host = Host()
    H.assertEq(host.countText._text, "1/3", "the bank's one item")
    H.assertTrue(host.chip._shown)
    H.assertTrue(host.chip._text:find("^Bank") ~= nil)
end

function tests.aPlaceWordInAnItemsName_findsTheItem()
    local ns = Grid(Sections())
    ns.Results:ShowItemGrid({ charKey = "Jaina-Realm", gridKind = "items" }, "bank voucher")
    local host = Host()
    H.assertEq(host.countText._text, "1/3")
    H.assertFalse(host.chip._shown, "the words name an item")
end

function tests.aPlaceWordBesideOthers_narrowsWhenNoItemIsNamedSo()
    local ns = Grid(Sections())
    ns.Results:ShowItemGrid({ charKey = "Jaina-Realm", gridKind = "items" }, "bags potion")
    local host = Host()
    H.assertEq(host.countText._text, "1/3")
    H.assertTrue(host.chip._shown)
end

function tests.arrows_walkTheItems_upFromTheTopLeaves()
    local ns = Grid(Sections())
    local R = ns.Results
    R:ShowItemGrid({ charKey = "Jaina-Realm", gridKind = "items" }, "")
    H.assertTrue(R:IsGridShown())
    H.assertTrue(R:MoveGridFocus(0, 1), "Down from the box enters the grid")
    H.assertEq(Focused(), "Bank Voucher")
    R:MoveGridFocus(1, 0)
    H.assertEq(Focused(), "Mana Potion", "right: the next item")
    R:MoveGridFocus(0, 1)
    H.assertEq(Focused(), "Silk Cloth", "down: the next line's nearest item, past its header")
    R:MoveGridFocus(0, -1)
    H.assertTrue(R:IsGridNavActive())
    R:MoveGridFocus(0, -1)
    H.assertFalse(R:IsGridNavActive(), "up past the top goes back to the box")
end

function tests.hiding_leavesNoGridShown()
    local ns = Grid(Sections())
    ns.Results:ShowItemGrid({ charKey = "Jaina-Realm", gridKind = "items" }, "")
    ns.Results:HideGrids(true)
    H.assertFalse(ns.Results:IsGridShown())
end

-- A cell of the logged-in character's bags uses its item as a bag row
-- does: the secure pad over the hovered cell carries it (2026-11-04).
local function CellButton(name)
    for _, w in ipairs(made) do
        if w.cell and w.cell.name == name and w._shown then return w end
    end
end

local function Pad()
    for _, w in ipairs(made) do
        if w._attr and w._attr.useOnKeyDown then return w end
    end
end

function tests.ownBagCells_useTheirItem_throughTheSecurePad()
    local sections = {
        { header = "Thrall", charKey = "Thrall-Realm", cells = { Cell("Mana Potion", "bags", 2), Cell("Silk Cloth", "bank", 3) } },
        { header = "Jaina", charKey = "Jaina-Realm", cells = { Cell("Bank Voucher", "bags", 1) } },
    }
    local ns, env = Grid(sections)
    ns.CurrentCharacterKey = function() return "Thrall-Realm" end
    ns.ResultHandlers = { GetBagItemActionKind = function(_, d) return d.itemID == 3 and "show" or "use" end }
    ns.Results:ShowItemGrid({ gridKind = "bags" }, "")
    local potion = CellButton("Mana Potion")
    potion._scripts.OnEnter(potion)
    local pad = Pad()
    H.assertNotNil(pad, "a secure pad")
    H.assertTrue(pad._shown, "over the potion")
    H.assertEq(pad._attr.type, "item")
    H.assertEq(pad._attr.item, "Mana Potion", "the bag row's own secure use")
    env.shift = true
    pad._scripts.PreClick(pad, "LeftButton", true)
    H.assertNil(pad._attr.type, "Shift links, never uses")
    env.shift = false
    pad._scripts.PreClick(pad, "LeftButton", true)
    H.assertEq(pad._attr.type, "item", "the next plain click uses again")
    pad._scripts.OnLeave(pad)
    H.assertFalse(pad._shown)
    local voucher = CellButton("Bank Voucher")
    voucher._scripts.OnEnter(voucher)
    H.assertFalse(pad._shown, "another character's bags: nothing to use")
    local cloth = CellButton("Silk Cloth")
    cloth._scripts.OnEnter(cloth)
    H.assertFalse(pad._shown, "the bank: not in reach")
    env.combat = true
    potion._scripts.OnEnter(potion)
    H.assertFalse(pad._shown, "a secure frame moves only out of combat")
end

-- The logged-in character's items show what their bag buttons do: the
-- cooldown on the cell, the bag slot's own tooltip (cooldown remaining,
-- charges); another character's show the item (2026-11-04).
function tests.ownItems_showTheirCooldown_andTheBagSlotsTooltip()
    local hearth = Cell("Hearthstone", "bags", 6948)
    hearth.bag, hearth.slot = 0, 1
    local altHearth = Cell("Hearthstone", "bags", 6948)
    altHearth.bag, altHearth.slot = 0, 1
    local sections = {
        { header = "Thrall", charKey = "Thrall-Realm", cells = { hearth } },
        { header = "Jaina", charKey = "Jaina-Realm", cells = { altHearth } },
    }
    local ns, env = Grid(sections)
    ns.CurrentCharacterKey = function() return "Thrall-Realm" end
    ns.Results:ShowItemGrid({ gridKind = "bags" }, "")
    local own, alt
    for _, w in ipairs(made) do
        if w.cell == hearth and w._shown then own = w end
        if w.cell == altHearth and w._shown then alt = w end
    end
    H.assertNotNil(own.cooldown, "a cooldown on the cell")
    H.assertEq(own.cooldown._cd and own.cooldown._cd[2], 900, "the item's own cooldown")
    H.assertNil(alt.cooldown._cd, "not another character's: theirs is not known")
    own._scripts.OnEnter(own)
    H.assertEq(env.GameTooltip._bagItem, "0/1", "the bag slot's tooltip")
    alt._scripts.OnEnter(alt)
    H.assertNil(env.GameTooltip._bagItem, "the item's, for another character")
end

-- ==== prices ================================================================

-- One auction addon prices items 1, 2, 5 and 6; every item has a vendor
-- price; 4 binds on pickup. A cell shows what net worth counts the item at.
local function Priced(env, ns)
    local prices = { [1] = 23000, [2] = 4500, [5] = 70000, [6] = 100 }
    local sells = { [1] = 10, [2] = 20, [3] = 300, [4] = 900, [5] = 50, [6] = 500 }
    ns.PriceSources = { am = { price = function(_, id) return prices[id] end } }
    ns.PriceChoices = function() return { { id = "am", key = "market", name = "AuctionMaster" } } end
    ns.Extensions = { Decorators = { generation = 1, bySlot = {} }, Run = function(fn, ...) return true, fn(...) end }
    ns.Extensions.prices = prices
    env.C_CurrencyInfo = { GetCoinTextureString = function(c) return c .. " coins" end }
    env.C_Item = { GetItemInfo = function(id)
        return "Item", "link", 1, 1, 1, "t", "s", 1, "", 1, sells[id], 1, 1, id == 4 and 1 or 2
    end }
    return true
end

local function Texts()
    local out = {}
    for _, w in ipairs(made) do
        if w._text and w._shown ~= false then out[w._text] = true end
    end
    return out
end

local function PriceOf(name)
    local btn = CellButton(name)
    return btn and btn.priceText._shown and btn.priceText._text or nil
end

local function PricedSections()
    local potions = Cell("Mana Potion", "bags", 2)
    potions.count = 5
    return {
        { header = "Backpack", place = "bags", cells = { Cell("Bank Voucher", "bags", 1), potions, Cell("Rune", "bags", 6) } },
        { header = "Bank", place = "bank", cells = { Cell("Silk Cloth", "bank", 3) } },
    }
end

function tests.prices_eachCellWhatItFetches_eachHeaderItsTotal()
    local ns = Grid(PricedSections(), Priced)
    ns.Results:ShowItemGrid({ charKey = "Jaina-Realm", gridKind = "items" }, "")
    H.assertEq(PriceOf("Bank Voucher"), "2.1g", "the auction price less the 5% cut")
    H.assertEq(PriceOf("Mana Potion"), "42s", "one of the stack")
    H.assertEq(PriceOf("Rune"), "5s", "its vendor price beats its auction price")
    H.assertEq(PriceOf("Silk Cloth"), "3s", "no auction price: its vendor price")
    H.assertTrue(Texts()["43725 coins"], "the backpack: 21850 + 5 x 4275 + 500")
end

-- Soulbound, bind on pickup or worn: never at auction value.
function tests.prices_boundItems_atTheirVendorPrice()
    local soulbound = Cell("Bound Blade", "bags", 5)
    soulbound.bound = true
    local sections = {
        { header = "Backpack", place = "bags", cells = { soulbound, Cell("Pickup Ring", "bags", 4) } },
        { header = "Equipped", place = "gear", cells = { Cell("Worn Voucher", "gear", 1) } },
    }
    local ns = Grid(sections, Priced)
    ns.Results:ShowItemGrid({ charKey = "Jaina-Realm", gridKind = "items" }, "")
    H.assertEq(PriceOf("Bound Blade"), "50c", "bound in the bags")
    H.assertEq(PriceOf("Pickup Ring"), "9s", "binds on pickup")
    H.assertEq(PriceOf("Worn Voucher"), "10c", "worn")
end

-- Typing narrows the total to the items shown.
function tests.prices_theTotal_ofTheShownItems()
    local ns = Grid(PricedSections(), Priced)
    ns.Results:ShowItemGrid({ charKey = "Jaina-Realm", gridKind = "items" }, "potion")
    H.assertTrue(Texts()["21375 coins"], "the potions alone")
end

function tests.prices_aNewScan_repaintsTheGrid()
    local ns = Grid(PricedSections(), Priced)
    ns.Results:ShowItemGrid({ charKey = "Jaina-Realm", gridKind = "items" }, "")
    ns.Extensions.prices[1] = 50
    ns.Results:ShowItemGrid({ charKey = "Jaina-Realm", gridKind = "items" }, "")
    H.assertEq(PriceOf("Bank Voucher"), "2.1g", "kept while the prices stand")
    ns.Extensions.Decorators.generation = 2
    ns.Results:RefreshItemGrid()
    H.assertEq(PriceOf("Bank Voucher"), "47c", "the new price")
end

local pass, fail, failures = H.runSuite("ItemGrid", tests)
return { pass = pass, fail = fail, failures = failures }
