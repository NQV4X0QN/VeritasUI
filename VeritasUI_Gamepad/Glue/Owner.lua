-- Owner of every override binding Blizzard's ported binding manager makes. In Forever it owns them by UIParent
-- (InputActionBinding.lua / InputButtonBinding.lua / InputFunctionBinding.lua / InputBindingManager.lua); an AddOn
-- must not write bindings under Blizzard's UIParent, so port_forever.py points those calls here instead.
VUIGP_BindingOwner = CreateFrame("Frame", "VUIGP_BindingOwner", UIParent)

-- TEMPORARY (test branch): "Interface action failed because of an AddOn" is the controller code's own refusal
-- (SmartNavigation / SecureHelper call DisplayInterfaceActionBlockedMessage); the blocked-action log does not see it.
-- This file loads before the port, so a post-hook here catches refusals made while the port loads. /gamepad debug
-- prints the stacks.
local _, NS = ...
-- luacheck: globals SetGamePadCursorControl IsGamePadCursorControlEnabled
NS.refusals = {}
if type(DisplayInterfaceActionBlockedMessage) == "function" then
    hooksecurefunc("DisplayInterfaceActionBlockedMessage", function()
        local stack = debugstack(2, 12, 0)
        for _, r in ipairs(NS.refusals) do
            if r.stack == stack then r.count = r.count + 1; r.last = GetTime(); return end
        end
        if #NS.refusals < 20 then
            NS.refusals[#NS.refusals + 1] = { time = GetTime(), last = GetTime(), count = 1, stack = stack }
        end
    end)
end

-- TEMPORARY (test branch): who turns the game's stick cursor on or off. /gamepad debug prints it.
NS.cursorLog = {}
if type(SetGamePadCursorControl) == "function" then
    hooksecurefunc("SetGamePadCursorControl", function(on)
        -- Level 3: level 2 is the C function itself (owner's 7ee3d22 output showed only "[C]").
        local by = (debugstack(3, 3, 0) or ""):gsub("Interface/AddOns/", ""):gsub("%s*\n%s*", " < ")
        by = by:gsub("^%s+", ""):gsub(" < $", "")
        table.insert(NS.cursorLog, { time = GetTime(), on = tostring(on), by = by })
        if #NS.cursorLog > 6 then table.remove(NS.cursorLog, 1) end
    end)
end

-- Blizzard's own copies of this code may change protected frames and CVars in combat; ours is AddOn code, so the
-- game refuses those calls in combat. The ported code queues them here instead and they run when combat ends,
-- newest call per owner and name.
local queued = {}
function NS.AfterCombat(owner, name, fn)
    queued[owner] = queued[owner] or {}
    queued[owner][name] = fn
end
local combatEnd = CreateFrame("Frame")
combatEnd:RegisterEvent("PLAYER_REGEN_ENABLED")
combatEnd:SetScript("OnEvent", function()
    local run = queued
    queued = {}
    for _, fns in pairs(run) do
        for _, fn in pairs(fns) do fn() end
    end
end)
