-- The render skip (Search/Results/Render/Core.lua) passes over a list
-- whose rows are the same as the last one drawn. A page that names a row
-- in place once the game sends an item's name (an item's sources page, a
-- quest's rewards) hands the same rows again: with only each row's data,
-- depth and pin compared, the row kept reading "Item #5095". The name is
-- part of each row's place in the signature, in every writer and the check.
local H = require("Harness")

local function Source()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Results/Render/Core.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local tests = {}

function tests.aRowsNameIsPartOfTheRenderSignature()
    local src = Source()
    local writes = 0
    for _ in src:gmatch("%[stride %+ 4%] = e%.name or false") do writes = writes + 1 end
    H.assertEq(writes, 2, "the full render and the later rows both store each row's name")
    H.assertTrue(src:find("or last[stride + 4] ~= (e.name or false) then", 1, true) ~= nil,
        "the skip compares each row's name")
    H.assertNil(src:find("local stride = (hi - 1) * 3", 1, true), "four places a row, never three")
    local strides = 0
    for _ in src:gmatch("local stride = %(hi %- 1%) %* 4") do strides = strides + 1 end
    H.assertEq(strides, 3, "the check and both writers step four places a row")
end

local pass, fail, failures = H.runSuite("RenderSkipNames", tests)
return { pass = pass, fail = fail, failures = failures }
