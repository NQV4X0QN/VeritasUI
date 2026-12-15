-- Owner of every override binding Blizzard's ported binding manager makes. In Forever it owns them by UIParent
-- (InputActionBinding.lua / InputButtonBinding.lua / InputFunctionBinding.lua / InputBindingManager.lua); an AddOn
-- must not write bindings under Blizzard's UIParent, so port_forever.py points those calls here instead.
VUIGP_BindingOwner = CreateFrame("Frame", "VUIGP_BindingOwner", UIParent)
