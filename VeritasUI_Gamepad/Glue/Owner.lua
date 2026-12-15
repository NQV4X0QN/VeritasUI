-- Owner of every override binding Blizzard's ported binding manager makes. In Forever it owns them by UIParent
-- (InputActionBinding.lua / InputButtonBinding.lua / InputFunctionBinding.lua / InputBindingManager.lua); an AddOn
-- must not write bindings under Blizzard's UIParent, so port_forever.py points those calls here instead.
VUIGP_BindingOwner = CreateFrame("Frame", "VUIGP_BindingOwner", UIParent)

-- TEMPORARY (test branch): "Interface action failed because of an AddOn" is the controller code's own refusal
-- (SmartNavigation / SecureHelper call DisplayInterfaceActionBlockedMessage); the blocked-action log does not see it.
-- This file loads before the port, so a post-hook here catches refusals made while the port loads. /gamepad debug
-- prints the stacks.
local _, NS = ...
NS.refusals = {}
if type(DisplayInterfaceActionBlockedMessage) == "function" then
    hooksecurefunc("DisplayInterfaceActionBlockedMessage", function()
        if #NS.refusals < 5 then
            NS.refusals[#NS.refusals + 1] = { time = GetTime(), stack = debugstack(2, 12, 0) }
        end
    end)
end
