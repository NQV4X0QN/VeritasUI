-- Options > AddOns > VeritasUI > Gamepad: WoW Forever's Gamepad page (owner 2026-12-17: "We need to have these for
-- ours as well"). Retail ships Forever's page file unchanged (Blizzard_SettingsDefinitions_Shared/Gamepad.lua,
-- live and forever byte-identical, checked 2026-12-17) but registers it only when InputUtil.IsGamepadUISupported()
-- (:306), which Retail never reports. Every setting on it but the first is a CVar, and all 24 exist in Retail
-- (KethoDoc Resources/CVars.lua, live, 2026-12-17). So this is that page, row for row, in Forever's order, with
-- Forever's labels, tooltips, ranges and defaults (the defaults Forever's own Defaults button restores: the value it
-- registers, or the CVar's default where it uses SetupCVar*).
-- Built the way every VeritasUI page is (ui-conventions.md "Options pages after v1.59.0"): settings on a table we
-- own with the CVar written from the value-changed callback -- never Blizzard's proxy / CVar settings, whose getter
-- and setter functions Blizzard calls in its secure handlers (landmine 150) -- dropdowns as VUI.AddCoverDropdown,
-- plain Blizzard checkboxes, sliders and section headers.
-- Live or not: the game itself reads the camera and movement CVars; the ported controller code reads the rest and
-- follows each change (CVarCallbackRegistry, or the client's GAMEPAD_*_BAR_OVERRIDE_CHANGED events for the two bar
-- overrides; Raid Hover Mode is read each time raid targeting starts, GroupTargeting.lua:84). The focus glow is
-- ours (Prompts.lua) and follows the two Frame Focus Style settings.
local _, NS = ...
-- luacheck: globals CreateSettingsListSectionHeaderInitializer MinimalSliderWithSteppersMixin RoundToSignificantDigits
local VUI = _G.VeritasUI
if not VUI or VUI.IS_FOREVER then return end   -- Forever has Blizzard's own page (Options > Gameplay > Gamepad)

local PAGE = "Gamepad"
local G = _G
local function L(key, fallback) local s = G[key]; return type(s) == "string" and s ~= "" and s or fallback end

local store = {}      -- the page's values; the truth is the CVar, read in when the page is built
local category, layout

local function Header(text)
    if layout and layout.AddInitializer and CreateSettingsListSectionHeaderInitializer then
        layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(text))
    end
end

local function CVarDefault(cvar)
    return C_CVar.GetCVarDefault and C_CVar.GetCVarDefault(cvar)
end

-- Writes the CVar; the focus glow is ours, so it is restyled at once too (Prompts.lua ApplyFocusStyle).
local function Write(cvar, value)
    C_CVar.SetCVar(cvar, value)
    if cvar:find("^GamepadFocusState") and NS.ApplyFocusStyle then NS.ApplyFocusStyle() end
end

-- A checkbox bound to a CVar ("0" / "1").
local function Check(cvar, label, tip, default)
    if default == nil then default = CVarDefault(cvar) == "1" end
    store[cvar] = C_CVar.GetCVarBool(cvar) and true or false
    local setting = Settings.RegisterAddOnSetting(category, "VeritasUI_Gamepad_" .. cvar, cvar, store, "boolean",
        label, default)
    setting:SetValueChangedCallback(function(_, value) Write(cvar, value and "1" or "0") end)
    return Settings.CreateCheckbox(category, setting, tip), setting
end

-- A slider bound to a numeric CVar; the value shown as Forever shows it (RoundToSignificantDigits(value, 5), or
-- to one tenth for Focus Opacity).
local function Slider(cvar, label, tip, default, min, max, step, digits)
    if default == nil then default = tonumber(CVarDefault(cvar)) or min end
    store[cvar] = tonumber(GetCVar(cvar)) or default
    local setting = Settings.RegisterAddOnSetting(category, "VeritasUI_Gamepad_" .. cvar, cvar, store, "number",
        label, default)
    setting:SetValueChangedCallback(function(_, value) Write(cvar, tostring(value)) end)
    local options = Settings.CreateSliderOptions(min, max, step)
    local right = MinimalSliderWithSteppersMixin and MinimalSliderWithSteppersMixin.Label
        and MinimalSliderWithSteppersMixin.Label.Right
    if right and options.SetLabelFormatter then
        options:SetLabelFormatter(right, function(value)
            if RoundToSignificantDigits then return RoundToSignificantDigits(value, digits or 5) end
            return tostring(value)
        end)
    end
    return Settings.CreateSlider(category, setting, options, tip)
end

-- A dropdown bound to a numeric CVar. choices = { { value, label }, ... } in Forever's order.
local function Choice(cvar, label, tip, default, choices)
    if default == nil then default = tonumber(CVarDefault(cvar)) or choices[1][1] end
    store[cvar] = tonumber(GetCVar(cvar)) or default
    local setting = Settings.RegisterAddOnSetting(category, "VeritasUI_Gamepad_" .. cvar, cvar, store, "number",
        label, default)
    setting:SetValueChangedCallback(function(_, value) Write(cvar, tostring(value)) end)
    local function GetOptions()
        local c = Settings.CreateControlTextContainer()
        for _, ch in ipairs(choices) do c:Add(ch[1], ch[2]) end
        return c:GetData()
    end
    return VUI.AddCoverDropdown(layout, { category = category, setting = setting, name = label,
        getOptions = GetOptions, tooltip = tip })
end

local BAR_PAGES = {   -- Gamepad.lua:194-204 / 223-233; values match the client's GamepadPossess/StanceBarOverride
    { 2, L("GAMEPAD_BAR_PAGE1_LEFT", "Page 1 Left Bar") }, { 3, L("GAMEPAD_BAR_PAGE1_RIGHT", "Page 1 Right Bar") },
    { 4, L("GAMEPAD_BAR_PAGE1_BOTTOM", "Page 1 Bottom Bar") }, { 5, L("GAMEPAD_BAR_PAGE2_TOP", "Page 2 Top Bar") },
    { 6, L("GAMEPAD_BAR_PAGE2_LEFT", "Page 2 Left Bar") }, { 7, L("GAMEPAD_BAR_PAGE2_RIGHT", "Page 2 Right Bar") },
    { 8, L("GAMEPAD_BAR_PAGE2_BOTTOM", "Page 2 Bottom Bar") }, { 9, L("GAMEPAD_BAR_PAGE3_TOP", "Page 3 Top Bar") },
    { 10, L("GAMEPAD_BAR_PAGE3_LEFT", "Page 3 Left Bar") }, { 11, L("GAMEPAD_BAR_PAGE3_RIGHT", "Page 3 Right Bar") },
    { 12, L("GAMEPAD_BAR_PAGE3_BOTTOM", "Page 3 Bottom Bar") },
}
local function WithFirst(value, label)
    local t = { { value, label } }
    for _, p in ipairs(BAR_PAGES) do t[#t + 1] = p end
    return t
end

local function Build()
    category, layout = VUI.RegisterSettingsCategory(PAGE)
    if not category then return end

    -- Enable Gamepad UI (Gamepad.lua:274-291): Forever's switches the client's interface style; Retail has no such
    -- CVar, so it is our controller UI's own switch, the same as /gamepad. Turning it either way reloads.
    store.enabled = NS.IsGamepadUIOn and NS.IsGamepadUIOn() or false
    local enable = Settings.RegisterAddOnSetting(category, "VeritasUI_Gamepad_enabled", "enabled", store, "boolean",
        L("ENABLE_GAMEPAD_UI", "Enable Gamepad UI"), false)
    enable:SetValueChangedCallback(function(_, value)
        if value == (NS.IsGamepadUIOn and NS.IsGamepadUIOn()) then return end
        if not (NS.ToggleGamepadUI and NS.ToggleGamepadUI()) then
            store.enabled = NS.IsGamepadUIOn and NS.IsGamepadUIOn() or false
        end
    end)
    local enableTip = L("OPTION_TOOLTIP_ENABLE_GAMEPAD_UI", "")
    Settings.CreateCheckbox(category, enable,
        (enableTip ~= "" and enableTip .. "\n\n" or "") .. "Reloads the interface.")

    -- RegisterGamepadSettings (Gamepad.lua:137-256), in its order.
    Check("GamepadShowPersistentInputLegend", L("GAMEPAD_SHOW_LEGEND", "Show Input Legend"),
        L("OPTION_TOOLTIP_GAMEPAD_SHOW_LEGEND", nil))

    Header(L("CAMERA_LABEL", "Camera"))
    Slider("GamePadCameraYawSpeed", L("GAMEPAD_YAW_SPEED", "Horizontal Speed"), L("GAMEPAD_YAW_SPEED_TOOLTIP", nil),
        1.3, 0.5, 5, 0.1)
    Slider("GamePadCameraPitchSpeed", L("GAMEPAD_PITCH_SPEED", "Vertical Speed"),
        L("GAMEPAD_PITCH_SPEED_TOOLTIP", nil), 1, 0.5, 5, 0.1)
    Check("gamepadInvertYaw", L("INVERT_GAMEPAD_YAW", "Invert Horizontal Axis"),
        L("OPTION_TOOLTIP_INVERT_GAMEPAD_YAW", nil))
    Check("gamepadInvertPitch", L("INVERT_GAMEPAD_PITCH", "Invert Vertical Axis"),
        L("OPTION_TOOLTIP_INVERT_GAMEPAD_PITCH", nil))
    local _, follow = Check("GamepadCameraFollowOnStick", L("GAMEPAD_FOLLOW_CAMERA", "Follow Camera"),
        L("OPTION_TOOLTIP_GAMEPAD_FOLLOW_CAMERA", nil), false)
    local pitch = Slider("GamepadCameraFollowPitchOffset", L("GAMEPAD_FOLLOW_CAMERA_PITCH_OFFSET", "Pitch Offset"),
        L("OPTION_TOOLTIP_GAMEPAD_FOLLOW_CAMERA_PITCH_OFFSET", nil), 15, 0, 45, 1)
    -- Shown only with Follow Camera on (Gamepad.lua:70-74 AddShownPredicate).
    if pitch and pitch.AddShownPredicate then
        pitch:AddShownPredicate(function() return follow:GetValue() end)
    end
    Choice("GamePadTurnWithCamera", L("GAMEPAD_TURN_WITH_CAMERA", "Turn Player with Camera"), nil, 3, {
        { 0, L("GAMEPAD_TURN_WITH_CAMERA_OPTION_MOVING", "Player turns with camera when moving") },
        { 1, L("GAMEPAD_TURN_WITH_CAMERA_OPTION_MOVING_COMBAT", "Player turns with camera when moving or in combat") },
        { 3, L("GAMEPAD_TURN_WITH_CAMERA_OPTION_MOVING_COMBAT_CASTING",
            "Player turns with camera when moving, in combat or casting") },
        { 2, L("GAMEPAD_TURN_WITH_CAMERA_OPTION_ALWAYS", "Player always turns with camera") },
    })
    Slider("GamePadFaceMovementMaxAngle", L("GAMEPAD_MOVEMENT_FACE_ANGLE", "Movement Face Angle"),
        L("OPTION_TOOLTIP_GAMEPAD_MOVEMENT_FACE_ANGLE", nil), 0, 0, 180, 1)
    Slider("GamePadFaceMovementMaxAngleCombat", L("GAMEPAD_MOVEMENT_FACE_ANGLE_COMBAT", "Movement Face Angle Combat"),
        L("OPTION_TOOLTIP_GAMEPAD_MOVEMENT_FACE_ANGLE_COMBAT", nil), 105, 0, 180, 1)
    Slider("GamePadBackPedalThreshold", L("GAMEPAD_BACK_PEDAL_THRESHOLD", "Backpedal Stick Threshold"),
        L("OPTION_TOOLTIP_GAMEPAD_BACK_PEDAL_THRESHOLD", nil), 0.6, 0, 1, 0.05)
    Slider("GamePadRunThreshold", L("GAMEPAD_RUN_THRESHOLD", "Stick Run Threshold"),
        L("OPTION_TOOLTIP_GAMEPAD_RUN_THRESHOLD", nil), 0.5, 0, 1, 0.1)
    Check("GamePadFaceMovementMount", L("GAMEPAD_FACE_MOVEMENT_MOUNTED", "Face Movement while Mounted"),
        L("OPTION_TOOLTIP_GAMEPAD_FACE_MOVEMENT_MOUNTED", nil))
    Check("GamePadFaceMovementSwimming", L("GAMEPAD_FACE_MOVEMENT_SWIMMING", "Face Movement while Swimming"),
        L("OPTION_TOOLTIP_GAMEPAD_FACE_MOVEMENT_SWIMMING", nil))
    Check("GamePadFaceMovementFreeFlying", L("GAMEPAD_FACE_MOVEMENT_GLIDING", "Face Movement while Gliding"),
        L("OPTION_TOOLTIP_GAMEPAD_FACE_MOVEMENT_GLIDING", nil))

    Header(L("GAMEPAD_MODIFIER_LABEL", "HUD Modifier"))
    Check("GamepadHudModifierUsesToggle", L("GAMEPAD_MODIFIER_TOGGLE", "Press to Toggle"),
        L("OPTIONS_TOOLTIP_GAMEPAD_MODIFIER_TOGGLE", nil))

    Header(L("FOCUS_MODIFICATIONS_HEADER", "Frame Focus Style"))
    Choice("GamepadFocusStateColor", L("FOCUS_GLOW_COLOR", "Focus Glow Color"),
        L("OPTION_TOOLTIP_FOCUS_GLOW_COLOR", nil), nil, {
        { 1, L("COLOR_GOLD", "Gold") }, { 2, L("COLOR_BLACK", "Black") }, { 3, L("COLOR_BLUE", "Blue") },
    })
    Slider("GamepadFocusStateOpacity", L("FOCUS_OPACITY", "Focus Opacity"), L("OPTION_TOOLTIP_FOCUS_OPACITY", nil),
        nil, 0, 1, 0.1, 1)

    Header(L("ACTIONBARS_LABEL", "Action Bars"))
    Choice("GamepadPossessBarOverride", L("GAMEPAD_POSSESS_BAR_OVERRIDE", "Possess Bar Override"),
        L("OPTIONS_TOOLTIP_GAMEPAD_POSSESS_BAR_OVERRIDE", nil), nil,
        WithFirst(1, L("GAMEPAD_POSSESS_BAR_SPECIAL_PAGE", "Special Page")))
    Choice("GamepadStanceBarOverride", L("GAMEPAD_STANCE_BAR_OVERRIDE", "Stance Bar Override"),
        L("OPTIONS_TOOLTIP_GAMEPAD_STANCE_BAR_OVERRIDE", nil), nil,
        WithFirst(1, L("GAMEPAD_STANCE_BAR_NONE", "None")))

    Header(L("TARGETING_HEADER", "Targeting"))
    Check("GamepadUsePartyTargeting", L("GAMEPAD_PARTY_TARGETING_TOGGLE", "Fixed Party Targeting"),
        L("GAMEPAD_PARTY_TARGETING_TOGGLE_TOOLTIP", nil))
    Check("GamepadSwapTargetModifiers", L("GAMEPAD_SWAP_TARGET_MODIFIERS", "Swap Target Modifier Sides"),
        L("GAMEPAD_SWAP_TARGET_MODIFIERS_TOOLTIP", nil))
    Check("GamepadSwapFriendlyTargetActions", L("GAMEPAD_SWAP_FRIENDLY_TARGET_ACTIONS",
        "Swap Friendly Targeting Actions"), L("GAMEPAD_SWAP_FRIENDLY_TARGET_ACTIONS_TOOLTIP", nil))
    Check("GamepadSwapHostileTargetActions", L("GAMEPAD_SWAP_HOSTILE_TARGET_ACTIONS",
        "Swap Hostile Targeting Actions"), L("GAMEPAD_SWAP_HOSTILE_TARGET_ACTIONS_TOOLTIP", nil))

    -- RegisterRaidSettings (Gamepad.lua:257-266).
    Header(L("RAID_TARGETING_OPTIONS", "Raid Targeting Options"))
    Check("GamepadRaidTargetingHoverMode", L("RAID_TARGETING_OPTIONS_HOVER_MODE", "Hover Mode"),
        L("OPTIONS_TOOLTIP_RAID_TARGETING_OPTIONS_HOVER_MODE", nil))

    Settings.RegisterAddOnCategory(category)
    VUI.RegisterSettingsLabel(PAGE)
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    Build()
end)

-- This page, as the other modules' AddOn-compartment entries open theirs (QualityOfLife.lua
-- VeritasUI_QualityOfLife_OnAddonCompartmentClick). Owner 2026-12-17: the Gamepad entry switched the controller UI
-- off and on instead; Enable Gamepad UI is the page's first setting. False when there is no page.
function NS.OpenOptions()
    if not (category and category.GetID) then return false end
    if InCombatLockdown() then return true end   -- Options refuses AddOn opens in combat (the caller says so)
    Settings.OpenToCategory(category:GetID())
    return true
end
