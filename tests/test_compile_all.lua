-- Compiles every shipped Lua file (core toc plus every companion toc)
-- with loadfile: catches syntax errors and the 200-local main-chunk cap.
-- The game's Lua is 5.1, whose functions hold 60 upvalues at most; 5.4
-- allows 255, so a second pass counts them with luac (Search/Query.lua's
-- search run went to 61 and only luac5.1 refused it, 2026-12-15).
-- Born from a 200-local overflow in Database/Main.lua that 208 green
-- tests and clean luacheck both missed, because nothing compiled the file.

local H = require("Harness")

local ROOT = H.ADDON_ROOT

local tests = {}

function tests.everyShippedFileCompiles()
    local checked = 0
    for _, toc in ipairs(H.TOCS) do
        local files, ok = H.TocFiles(toc)
        H.assertTrue(ok, "toc readable: " .. toc)
        H.assertTrue(#files > 0, "toc lists files: " .. toc)
        for _, rel in ipairs(files) do
            local chunk, err = loadfile(ROOT .. "/" .. rel)
            H.assertTrue(chunk ~= nil, "compile failed: " .. rel .. ": " .. tostring(err))
            checked = checked + 1
        end
    end
    H.assertTrue(checked > 100, "expected the full file set, compiled " .. checked)
end

local WINDOWS = package.config:sub(1, 1) == "\\"

local function Found(cmd)
    local p = io.popen(WINDOWS and ("where " .. cmd .. " 2>nul") or ("command -v " .. cmd .. " 2>/dev/null"))
    local path = p and p:read("*l")
    if p then p:close() end
    return path and path ~= ""
end

-- The output and whether the command exited cleanly.
local function Run(cmd)
    local p = assert(io.popen(cmd .. " 2>&1"))
    local out = p:read("*a")
    local ok = p:close()
    return out, ok
end

local function Quoted(path)
    return WINDOWS and ('"' .. path .. '"') or ("'" .. path .. "'")
end

function tests.everyShippedFunctionHoldsSixtyUpvaluesAtMost()
    local luac = Found("luac5.1") and "luac5.1" or Found("luac5.4") and "luac5.4" or Found("luac") and "luac"
    H.assertTrue(luac ~= nil and luac ~= false, "a luac (5.1 or 5.4) on the path to count upvalues")
    local over = {}
    for _, toc in ipairs(H.TOCS) do
        for _, rel in ipairs((H.TocFiles(toc))) do
            local path = Quoted(ROOT .. "/" .. rel)
            if luac == "luac5.1" then
                local out, ok = Run("luac5.1 -p " .. path)
                if not ok then over[#over + 1] = rel .. ": " .. out end
            else
                -- 5.4 lists _ENV as an upvalue of a function reading globals; 5.1 does not.
                local at, n, left, env
                local headers = 0
                local function Done()
                    if n and n - (env and 1 or 0) > 60 then
                        over[#over + 1] = ("%s:%s: %d upvalues"):format(rel, tostring(at), n - (env and 1 or 0))
                    end
                    n = nil
                end
                local listing, ok = Run(luac .. " -l -l -p " .. path)
                if not ok then over[#over + 1] = rel .. ": " .. listing end
                for line in listing:gmatch("[^\n]+") do
                    at = line:match("^%a+ <[^:]*:(%d+),") or at
                    local count = tonumber(line:match("^upvalues %((%d+)%)"))
                    if count then
                        headers = headers + 1
                        n, left, env = count, count, false
                        if count == 0 then Done() end
                    elseif n and left > 0 then
                        if line:match("^%s+%d+%s+(%S+)") == "_ENV" then env = true end
                        left = left - 1
                        if left == 0 then Done() end
                    end
                end
                if ok and headers == 0 then over[#over + 1] = rel .. ": no functions listed" end
            end
        end
    end
    H.assertEq(table.concat(over, "; "), "", "functions over the game's 60 upvalues")
end

local pass, fail, failures = H.runSuite("CompileAll", tests)
return { pass = pass, fail = fail, failures = failures }
