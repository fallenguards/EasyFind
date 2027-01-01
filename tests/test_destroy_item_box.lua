-- Search/Results/Handlers/Character.lua DestroyBagItem: the destroy question
-- is asked in the game's words in EasyFind's own box (never the game's
-- popup, tests/test_no_game_popups.lua), a good item asks for the typed
-- word, and only the row's item on the cursor is ever destroyed.
local H = require("Harness")

local ITEM = 55

local function Load(quality)
    local env = H.newEnv()
    env._G = env
    local ns = H.newNs(env)
    local seen = { deleted = 0, cleared = 0 }
    local cursor
    ns.ResultHandlers = {}
    ns.Search, ns.SearchOpeners = {}, {}
    ns.Utils.ClickButton = function() end
    env.C_Container = {
        GetContainerItemInfo = function() return { itemID = ITEM, quality = quality } end,
        GetContainerNumSlots = function() return 16 end,
        PickupContainerItem = function() cursor = ITEM end,
    }
    env.CursorHasItem = function() return cursor ~= nil end
    env.GetCursorInfo = function() if cursor then return "item", cursor end end
    env.ClearCursor = function() cursor = nil seen.cleared = seen.cleared + 1 end
    env.DeleteCursorItem = function() cursor = nil seen.deleted = seen.deleted + 1 end
    env.DELETE_ITEM, env.DELETE_GOOD_ITEM = "Destroy %s?", "Destroy %s? Type DELETE."
    env.DELETE_ITEM_CONFIRM_STRING = "DELETE"
    env.StaticPopup_Show = function() error("a game popup shown") end
    ns.ShowThemedDialog = function(opts) seen.box = opts end
    H.loadModule("Search/Results/Handlers/Character.lua", env, ns)
    function seen.Hold(id) cursor = id end
    function seen.Held() return cursor end
    ns.ResultHandlers:DestroyBagItem({ bagID = 0, bagSlot = 1, itemID = ITEM, name = "Old Boot" })
    return seen
end

local tests = {}

function tests.aPoorItem_isAskedInTheGamesWords_andDestroyedOnYes()
    local seen = Load(0)
    H.assertEq(seen.box.text, "Destroy Old Boot?", "the game's question")
    H.assertTrue(not seen.box.hasEditBox, "nothing to type")
    seen.box.onAccept()
    H.assertEq(seen.deleted, 1, "destroyed")
end

function tests.no_putsTheItemBack()
    local seen = Load(0)
    seen.box.onCancel()
    H.assertEq(seen.deleted, 0)
    H.assertNil(seen.Held(), "off the cursor")
end

function tests.aGoodItem_needsTheGamesWordTyped()
    local seen = Load(2)
    H.assertEq(seen.box.text, "Destroy Old Boot? Type DELETE.")
    H.assertTrue(seen.box.hasEditBox, "a box to type in")
    seen.box.onAccept("delet")
    H.assertEq(seen.deleted, 0, "the wrong word destroys nothing")
    H.assertNil(seen.Held(), "and the item goes back")
    seen = Load(2)
    seen.box.onAccept("delete")
    H.assertEq(seen.deleted, 1, "the word in any case, as the game takes it")
end

function tests.anotherItemOnTheCursor_isLeftAlone()
    local seen = Load(0)
    seen.Hold(77)
    seen.box.onAccept()
    H.assertEq(seen.deleted, 0, "not the row's item: not destroyed")
    seen.box.onCancel()
    H.assertEq(seen.Held(), 77, "nor taken off the cursor")
end

local pass, fail, failures = H.runSuite("DestroyItemBox", tests)
return { pass = pass, fail = fail, failures = failures }
