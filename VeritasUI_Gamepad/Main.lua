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

-- /gamepad debug (temporary, test branch): what the ported code thinks is going on, read only. The modifier labels
-- (L2 / R2 / L2 + R2) show only while Blizzard's binding stack holds core sets alone (MainActionBarFrame.lua
-- AreActionBarsUsable -> InputBindingManager:IsOnlyCoreBindingSetActive), so the stack is the first thing to read.
local function Debug()
    local mgr = VUIGP_GamepadSharedUtility and VUIGP_GamepadSharedUtility.InputBindingManager
    if not mgr then VUI.Print(TAG, "Binding manager not loaded."); return end
    local parts = {}
    for i, set in ipairs(mgr.bindingSetStack or {}) do
        parts[#parts + 1] = i .. ":" .. tostring(set.name) .. (set.treatBindsAsCore and "(core)" or "")
    end
    VUI.Print(TAG, "style=" .. tostring(VUIGP_InputUtil.GetCurrentInterfaceStyle()) .. "  onlyCore="
        .. tostring(mgr:IsOnlyCoreBindingSetActive()) .. "  assume=" .. tostring(mgr.assumeCoreBindingsUsable))
    VUI.Print(TAG, "stack (" .. #parts .. "): " .. (#parts > 0 and table.concat(parts, "  ") or "empty"))
    local bar = _G.VUIGP_GamepadMainActionBarFrame
    local pu = bar and bar.PageUnit
    if pu and pu.ModifierIcons then
        local shown = {}
        for _, icon in pairs(pu.ModifierIcons) do shown[#shown + 1] = tostring(icon:IsShown()) end
        VUI.Print(TAG, "modifier labels shown: " .. table.concat(shown, " ") .. "  bar shown="
            .. tostring(bar:IsShown()))
    end
    local fcm = VUIGP_GamepadMode and VUIGP_GamepadMode.FrameControlsManager
    VUI.Print(TAG, "UI focused=" .. tostring(fcm and fcm.isUIFocused) .. "  focused frame="
        .. tostring(fcm and fcm.focusedFrame and (fcm.focusedFrame.GetName and fcm.focusedFrame:GetName()) or "none"))
    -- The left trigger label (PageUnit.LeftIcon, ActionBarTemplates.xml): what each of its state textures draws.
    local icon = pu and pu.LeftIcon
    if icon then
        local ok, w, h = pcall(icon.GetSize, icon)
        VUI.Print(TAG, ("L2 label: visible=%s alpha=%.2f eff=%.2f size=%sx%s key=%s"):format(tostring(icon:IsVisible()),
            icon:GetAlpha(), icon:GetEffectiveAlpha(), tostring(ok and w), tostring(ok and h),
            tostring(icon.mappedButtonKey)))
        for _, k in ipairs({ "NormalTexture", "PressedTexture", "DisabledTexture", "ActiveTexture" }) do
            local t = icon[k]
            if t then
                local tw, th = t:GetSize()
                VUI.Print(TAG, ("  %s shown=%s alpha=%.2f %dx%d atlas=%s tex=%s"):format(k, tostring(t:IsShown()),
                    t:GetAlpha(), tw or 0, th or 0, tostring(t.vuiAtlas or t:GetAtlas()), tostring(t:GetTexture())))
            end
        end
    end
    for i, r in ipairs(NS.refusals or {}) do
        VUI.Print(TAG, ("refusal %d at %.1f:"):format(i, r.time))
        for line in r.stack:gmatch("[^\n]+") do print("   " .. line) end
    end
end

SLASH_VERITASUIGAMEPAD1 = "/gamepad"
SLASH_VERITASUIGAMEPAD2 = "/gp"
SlashCmdList["VERITASUIGAMEPAD"] = function(msg)
    if not db then return end
    if (msg or ""):lower():match("^%s*debug") then Debug(); return end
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
