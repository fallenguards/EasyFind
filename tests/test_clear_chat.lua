-- "Clear Chat" is a row to search and click: an Action like Dismiss Pet, its
-- click a plain call on the chat tab in view (no macro, so no allow-scripts
-- prompt), kept through the tree's flattening (2026-12-09).
local H = require("Harness")

local function Main()
    local f = assert(io.open(H.ADDON_ROOT .. "/Database/Main.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local tests = {}

function tests.theRow_anAction_foundByClear()
    local src = Main()
    local s = assert(src:find('name = L["UITREE_CLEAR_CHAT"],', 1, true))
    local row = src:sub(s, s + 600)
    H.assertTrue(row:find('category = "Action"', 1, true) ~= nil)
    H.assertTrue(row:find('"clear chat", "clear", "chat"', 1, true) ~= nil)
    H.assertNil(row:find("slashCommand", 1, true), "no macro")
end

function tests.itsClick_clearsTheTabInView()
    local src = Main()
    local s = assert(src:find('name = L["UITREE_CLEAR_CHAT"],', 1, true))
    local a = assert(src:find("run = function()", s, true))
    local e = select(2, assert(src:find("\n            end,", a, true)))
    local cleared = {}
    local function Frame(name) return { Clear = function() cleared[#cleared + 1] = name end } end
    local env = { SELECTED_CHAT_FRAME = Frame("tab in view"), DEFAULT_CHAT_FRAME = Frame("general") }
    local row = assert(load("return { " .. src:sub(a, e - 1) .. " }", "=Main.lua clear chat", "t", env))()
    row.run()
    H.assertEq(table.concat(cleared, ","), "tab in view")
    env.SELECTED_CHAT_FRAME = nil
    row.run()
    H.assertEq(cleared[2], "general", "no tab selected: the default window")
end

function tests.flattenKeepsIt_andTheClickRunsIt()
    H.assertTrue(Main():find("if node.run then entry.run = node.run end", 1, true) ~= nil)
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Results/Handlers/Selection.lua", "rb"))
    local sel = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    H.assertTrue(sel:find('if type(data.run) == "function" then', 1, true) ~= nil)
end

local pass, fail, failures = H.runSuite("ClearChat", tests)
return { pass = pass, fail = fail, failures = failures }
