-- VeritasUI_Gamepad: WoW Forever's controller UI in Retail. Blizzard/ is Blizzard's Forever code, ported by
-- port_forever.py (PORT.md); this file is the switch Retail lacks. Forever turns its controller UI on with Options >
-- Gamepad > Enable Gamepad UI (CVar InputDeviceInterfaceStyle, absent in Retail -- probe 1); here /gamepad plays the
-- same transition through VUIGP_InputUtil, and the choice is remembered.
local _, NS = ...
local VUI = _G.VeritasUI
if not VUI then print("VeritasUI_Gamepad: VeritasUI_Lib is missing -- disabled."); return end

local TAG = "Gamepad"
local db

local function Apply()
    if VUI.IS_FOREVER then return end      -- Forever has Blizzard's own; this module is for Retail only
    VUIGP_InputUtil.SetGamepadUI(db.enabled)
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" and name == "VeritasUI_Gamepad" then
        _G.VeritasUI_GamepadDB = _G.VeritasUI_GamepadDB or {}
        db = _G.VeritasUI_GamepadDB
        if db.enabled == nil then db.enabled = false end
        db.savedEmulate = nil       -- build 1 only
    elseif event == "PLAYER_LOGIN" then
        if db and db.enabled then Apply() end
    elseif event == "PLAYER_REGEN_ENABLED" and NS.pending then
        NS.pending = nil
        Apply()
    end
end)

SLASH_VERITASUIGAMEPAD1 = "/gamepad"
SLASH_VERITASUIGAMEPAD2 = "/gp"
SlashCmdList["VERITASUIGAMEPAD"] = function()
    if not db then return end
    if VUI.IS_FOREVER then
        VUI.Print(TAG, "WoW Forever has Blizzard's own: Options > Gameplay > Gamepad.")
        return
    end
    db.enabled = not db.enabled
    if InCombatLockdown() then
        NS.pending = true
        VUI.Print(TAG, "Controller UI turns " .. (db.enabled and "on" or "off") .. " when combat ends.")
        return
    end
    Apply()
    VUI.Print(TAG, "Controller UI " .. (db.enabled and VUI.COL.GREEN .. "on|r" or VUI.COL.RED .. "off|r") .. ".")
end

function VeritasUI_Gamepad_OnAddonCompartmentClick()
    SlashCmdList["VERITASUIGAMEPAD"]()
end
