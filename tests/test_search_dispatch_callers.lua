-- Data that lands while a search runs refreshes through
-- Search:RefreshActiveSearch, which lets a run of the same text finish
-- first. A direct Search:OnSearchTextChanged cancels the run in flight:
-- achievement answers, item names and appearance data did that and the
-- first search after a reload restarted six times (2026-12-13), and data
-- events through a wrapper (RebuildOpenResults). Only a player's own action
-- dispatches directly, a wrapper's call included; a new one is listed here.
local H = require("Harness")

local PLAYER_ACTIONS = {
    ["Apps/Icons/IconGrid.lua"] = { 1, "a chat link clicked: its id typed in" },
    ["Apps/Quicklists/Quicklists.lua"] = { 1, "a list picked" },
    ["MapSearch/MapTab.lua"] = { 1, "map filters changed" },
    ["Search/Aliases.lua"] = { 1, "an alias added" },
    ["Search/Filters/AppearanceItemOptions.lua"] = { 1, "an option changed" },
    ["Search/Filters/Dropdown.lua"] = { 1, "a filter changed" },
    ["Search/Filters/QuickFilter.lua"] = { 3, "a pill taken, cleared or typed" },
    ["Search/History.lua"] = { 1, "a history step" },
    ["Search/Query.lua"] = { 1, "RefreshActiveSearch itself" },
    ["Search/Results/ItemGrid.lua"] = { 1, "a place word taken out" },
    ["Search/Results/Navigation.lua"] = { 1, "the bar cleared" },
    ["Search/Results/Rows/ResultContextMenu.lua"] = { 3, "pin, forget, menu actions" },
    ["Search/Results/Shortcuts.lua"] = { 1, "the bar cleared" },
    ["Search/SearchBar.lua"] = { 6, "keys, refocus, clear, accept" },
    ["Shared/Shortkeys.lua"] = { 1, "a shortkey set" },
}

local function DirectCalls(rel)
    local f = io.open(H.ADDON_ROOT .. "/" .. rel, "rb")
    if not f then return 0 end
    local n = 0
    for line in f:lines() do
        local code = line:gsub("%-%-.*$", "")
        if not code:match("^%s*function ") then
            for _ in code:gmatch("OnSearchTextChanged%(") do n = n + 1 end
        end
    end
    f:close()
    return n
end

local tests = {}

function tests.onlyPlayerActions_dispatchDirectly()
    local bad = {}
    local p = io.popen('git -C "' .. H.ADDON_ROOT .. '" ls-files "*.lua"')
    for rel in p:lines() do
        if not rel:match("^tests/") and not rel:match("^dev/") then
            local n = DirectCalls(rel)
            local allowed = PLAYER_ACTIONS[rel] and PLAYER_ACTIONS[rel][1] or 0
            if n ~= allowed then
                bad[#bad + 1] = string.format("%s: %d direct OnSearchTextChanged, %d listed", rel, n, allowed)
            end
        end
    end
    p:close()
    H.assertEq(#bad, 0, "data refreshes go through Search:RefreshActiveSearch; a player action is listed here: "
        .. table.concat(bad, "; "))
end

local pass, fail, failures = H.runSuite("SearchDispatchCallers", tests)
return { pass = pass, fail = fail, failures = failures }
