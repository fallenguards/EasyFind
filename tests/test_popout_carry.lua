-- Pop out as a button: the new button rides the cursor above every menu
-- until a left click drops it (2026-12-09: "currently it just seems to
-- place in a random spot buried beneath all the menus"). The press lands
-- on the carried button, so nothing under it is clicked; Escape removes it.
local H = require("Harness")

local function Read(rel)
    local fh = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
    local text = fh:read("a"):gsub("\r\n", "\n")
    fh:close()
    return text
end

local tests = {}

function tests.popOut_carriesTheNewButton()
    local src = Read("Search/ExtensionButtons.lua")
    local row = src:match('label = L%["EXTBTN_POP_OUT"%],(.-)\n        }')
    H.assertTrue(row ~= nil, "the Pop out row")
    H.assertTrue(row:find("ExtensionButtons:Carry(btn)", 1, true) ~= nil, "the row carries the button it made")
end

function tests.aCarriedButton_ridesAboveMenus_andAPressDropsIt()
    local src = Read("Search/ExtensionButtons.lua")
    local carry = src:match("function ExtensionButtons:Carry%(btn%)(.-)\nend")
    H.assertTrue(carry ~= nil, "Carry")
    H.assertTrue(carry:find('SetFrameStrata("TOOLTIP")', 1, true) ~= nil, "above every menu")
    H.assertTrue(carry:find("ArmDragEscape", 1, true) ~= nil, "Escape takes it away")
    local press = src:match("local function ButtonPress%(self, button%)(.-)\nend")
    H.assertTrue(press ~= nil and press:find("if self._carrying then", 1, true) ~= nil, "a press on it drops it")
end

local pass, fail, failures = H.runSuite("PopoutCarry", tests)
return { pass = pass, fail = fail, failures = failures }
