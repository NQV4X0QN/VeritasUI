-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
--[[
	Interface for handling the propagation and querying of the state of
	gamepad-considered modifier keys.
]]
local inputModifierCallbacksFrame = Mixin(CreateFrame("Frame"), CallbackRegistryMixin);
inputModifierCallbacksFrame:GenerateCallbackEvents(
{
	"InputModifierStateChanged",
	"CrossBarModifierStateChanged",
	"TargetModifierChanged",
	"TargetModifierStateChanged",
	"TargetModifierStateCancelled",
	"TargetModifierVisualStateChanged",
});
inputModifierCallbacksFrame.OnLoad(inputModifierCallbacksFrame);

-- Note: Used as bit flags
VUIGP_GamepadTargetingState = {
	NONE = 0,
	HOSTILE = 1,
	FRIENDLY = 2,
	BOTH = 3,
};

-- Internal state variables
local inputModifierDown = false;
local targetingModifiersDown = VUIGP_GamepadTargetingState.NONE;
local targetingModifierActive = VUIGP_GamepadTargetingState.NONE;
local targetingModifierVisualState = VUIGP_GamepadTargetingState.NONE;
local overrideAllowLeftRightModifiers = false;
local targetModifierVisualDelayTimer = nil;

-- Input Modifier state registry ---------------
function VUIGP_GamepadMode.RegisterInputModifierStateChangeCallback(callback, owner)
	inputModifierCallbacksFrame:RegisterCallback("InputModifierStateChanged", callback, owner);
end
function VUIGP_GamepadMode.UnregisterInputModifierStateChangeCallback(owner)
	inputModifierCallbacksFrame:UnregisterCallback("InputModifierStateChanged", owner);
end

-- Target modifier state registry --------------

-- Triggered when the active targeting mode has changed.
function VUIGP_GamepadMode.RegisterTargetModifierStateChanged(callback, owner)
	inputModifierCallbacksFrame:RegisterCallback("TargetModifierStateChanged", callback, owner);
end
function VUIGP_GamepadMode.UnregisterTargetModifierStateChanged(owner)
	inputModifierCallbacksFrame:UnregisterCallback("TargetModifierStateChanged", owner);
end

-- Triggered when the active target mode has been cancelled, typically due to the HUD modifier having been triggered.
function VUIGP_GamepadMode.RegisterTargetModifierStateCancelled(callback, owner)
	inputModifierCallbacksFrame:RegisterCallback("TargetModifierStateCancelled", callback, owner);
end

function VUIGP_GamepadMode.UnregisterTargetModifierStateCancelled(owner)
	inputModifierCallbacksFrame:UnregisterCallback("TargetModifierStateCancelled", owner);
end

-- Triggered after a short delay after a new targeting state has become active.
function VUIGP_GamepadMode.RegisterTargetModifierVisualStateChanged(callback, owner)
	inputModifierCallbacksFrame:RegisterCallback("TargetModifierVisualStateChanged", callback, owner);
end

function VUIGP_GamepadMode.UnregisterTargetModifierVisualStateChanged(owner)
	inputModifierCallbacksFrame:UnregisterCallback("TargetModifierVisualStateChanged", owner);
end

-- Triggered whenever a targeting modifier is pressed or released, regardless of whether it became active.
function VUIGP_GamepadMode.RegisterTargetModifierChanged(callback, owner)
	inputModifierCallbacksFrame:RegisterCallback("TargetModifierChanged", callback, owner);
end

function VUIGP_GamepadMode.UnregisterTargetModifierChanged(owner)
	inputModifierCallbacksFrame:UnregisterCallback("TargetModifierChanged", owner);
end

-- Crossbar modifier state registry -------------
function VUIGP_GamepadMode.RegisterCrossBarModifierStateChanged(callback, owner)
	inputModifierCallbacksFrame:RegisterCallback("CrossBarModifierStateChanged", callback, owner);
end
function VUIGP_GamepadMode.UnregisterCrossBarModifierStateChanged(owner)
	inputModifierCallbacksFrame:UnregisterCallback("CrossBarModifierStateChanged", owner);
end

-- Binding.xml handlers -------------------------
function VUIGP_GamepadMode.OnHUDBindingModifierChanged(down)
	local treatModifierAsToggle = CVarCallbackRegistry:GetCVarValueBool("GamepadHudModifierUsesToggle");
	if treatModifierAsToggle then
		if down then
			VUIGP_GamepadMode.SetHUDBindingModifier(not VUIGP_GamepadMode.IsHUDBindingModifierDown());
		end
	else
		VUIGP_GamepadMode.SetHUDBindingModifier(down);
	end
end

function VUIGP_GamepadMode.SetHUDBindingModifier(down)
	if inputModifierDown == down then
		return;
	end

	if down and not VUIGP_GamepadSharedUtility.InputBindingManager:IsOnlyCoreBindingSetActive() then
		return;
	end

	inputModifierDown = down;
	inputModifierCallbacksFrame:TriggerEvent("InputModifierStateChanged", down);
end

function VUIGP_GamepadMode.GetLeftTargetModifierFlag()
	return CVarCallbackRegistry:GetCVarValueBool("GamepadSwapTargetModifiers") and VUIGP_GamepadTargetingState.HOSTILE or VUIGP_GamepadTargetingState.FRIENDLY;
end

function VUIGP_GamepadMode.GetRightTargetModifierFlag()
	return CVarCallbackRegistry:GetCVarValueBool("GamepadSwapTargetModifiers") and VUIGP_GamepadTargetingState.FRIENDLY or VUIGP_GamepadTargetingState.HOSTILE;
end

function VUIGP_GamepadMode.OnLeftTargetModifierChanged(down)
	VUIGP_GamepadMode.OnTargetModifierChanged(VUIGP_GamepadMode.GetLeftTargetModifierFlag(), down);
end

function VUIGP_GamepadMode.OnRightTargetModifierChanged(down)
	VUIGP_GamepadMode.OnTargetModifierChanged(VUIGP_GamepadMode.GetRightTargetModifierFlag(), down);
end

function VUIGP_GamepadMode.OnTargetModifierChanged(flag, down)
	local treatModifierAsToggle = CVarCallbackRegistry:GetCVarValueBool("GamepadHudModifierUsesToggle");
	if treatModifierAsToggle then
		if down then
			VUIGP_GamepadMode.SetTargetModifier(flag, not VUIGP_GamepadMode.IsTargetingModifierDown(flag));
		end
	else
		VUIGP_GamepadMode.SetTargetModifier(flag, down);
	end

	inputModifierCallbacksFrame:TriggerEvent("TargetModifierChanged", flag, down);
end

function VUIGP_GamepadMode.SetTargetModifier(flag, down)
	if bit.band(targetingModifiersDown, flag) == (down and flag or 0) then
		return;
	end

	if down and not VUIGP_GamepadSharedUtility.InputBindingManager:IsOnlyCoreBindingSetActive() then
		return;
	end

	if down then
		targetingModifiersDown = bit.bor(targetingModifiersDown, flag);
	else
		targetingModifiersDown = bit.band(targetingModifiersDown, bit.bnot(flag));
	end

	-- Track a delayed "visual" state to allow rapid tab targeting without updating UI.
	local isOnlyFriendly = targetingModifiersDown == VUIGP_GamepadTargetingState.FRIENDLY;
	local isOnlyHostile = targetingModifiersDown == VUIGP_GamepadTargetingState.HOSTILE;

	if down and (isOnlyFriendly or isOnlyHostile) then
		targetingModifierActive = flag;
		inputModifierCallbacksFrame:TriggerEvent("TargetModifierStateChanged", targetingModifierActive);

		local function ApplyVisualState()
			targetingModifierVisualState = targetingModifierActive;
			inputModifierCallbacksFrame:TriggerEvent("TargetModifierVisualStateChanged", targetingModifierActive);
		end

		local updateImmediately = CVarCallbackRegistry:GetCVarValueBool("GamepadHudModifierUsesToggle");
		if updateImmediately then
			ApplyVisualState();
		else
			targetModifierVisualDelayTimer = C_Timer.NewTimer(CVarCallbackRegistry:GetCVarNumberOrDefault("GamepadTargetingModifierVisualDelay"), function()
				ApplyVisualState();
			end);
		end
	elseif targetingModifierActive ~= VUIGP_GamepadTargetingState.NONE then
		if targetModifierVisualDelayTimer then
			targetModifierVisualDelayTimer:Cancel();
			targetModifierVisualDelayTimer = nil;
		end

		local previousState = targetingModifierActive;
		targetingModifierActive = VUIGP_GamepadTargetingState.NONE;
		targetingModifierVisualState = VUIGP_GamepadTargetingState.NONE;

		if down then
			inputModifierCallbacksFrame:TriggerEvent("TargetModifierStateCancelled", previousState);
		else
			inputModifierCallbacksFrame:TriggerEvent("TargetModifierStateChanged", VUIGP_GamepadTargetingState.NONE);
		end

		inputModifierCallbacksFrame:TriggerEvent("TargetModifierVisualStateChanged", VUIGP_GamepadTargetingState.NONE);
	end

	if down and targetingModifiersDown == VUIGP_GamepadTargetingState.BOTH then
		VUIGP_GamepadMode.SetHUDBindingModifier(true);
	elseif targetingModifiersDown == VUIGP_GamepadTargetingState.NONE then
		VUIGP_GamepadMode.SetHUDBindingModifier(false);
	end
end

function VUIGP_GamepadMode.OnCrossBarModifierChanged(inMod, down)
	inputModifierCallbacksFrame:TriggerEvent("CrossBarModifierStateChanged", inMod, down);
end

function VUIGP_GamepadMode.OpenRadial()
	if not VUIGP_InputUtil.IsGamepadUIEnabled() then
		return;
	end

	if (IsInCinematicScene() and CanCancelScene()) then
		CancelScene();
		return;
	end

	if (InCinematic()) then
		StopCinematic();
		return;
	end

	VUIGP_GamepadRadial:SetShown(not VUIGP_GamepadRadial:IsShown());
end

function VUIGP_GamepadMode.ToggleUIFocus()
	if not VUIGP_InputUtil.IsGamepadUIEnabled() then
		return;
	end

	VUIGP_GamepadMode.FrameControlsManager:ToggleUIFocus();
end

-- Query Key State ------------------------------
function VUIGP_GamepadMode.IsHUDBindingModifierDown()
	return inputModifierDown;
end

function VUIGP_GamepadMode.IsTargetingModifierDown(flag)
	if flag == nil then
		return targetingModifierActive ~= VUIGP_GamepadTargetingState.NONE;
	end
	return targetingModifierActive == flag;
end

function VUIGP_GamepadMode.HasTargetingModifierVisualState()
	return targetingModifierVisualState ~= VUIGP_GamepadTargetingState.NONE;
end

function VUIGP_GamepadMode.GetTargetingModifierVisualState()
	return targetingModifierVisualState;
end

function VUIGP_GamepadMode.IsBindingDown(inBinding)
	local keys = { GetBindingKey(inBinding, 1) };
	for _, key in ipairs(keys) do
		if IsKeyDown(key) then
			return true;
		end
	end
	return false;
end

function VUIGP_GamepadMode.IsLeftModifierDown()
	local leftModDown = VUIGP_GamepadMode.IsBindingDown("GAMEPADLEFTMOD");
	return leftModDown and (VUIGP_GamepadSharedUtility.InputBindingManager:IsOnlyCoreBindingSetActive() or VUIGP_GamepadMode.GetOverrideAllowLeftRightModifiers());
end

function VUIGP_GamepadMode.IsRightModifierDown()
	local rightModDown = VUIGP_GamepadMode.IsBindingDown("GAMEPADRIGHTMOD");
	return rightModDown and (VUIGP_GamepadSharedUtility.InputBindingManager:IsOnlyCoreBindingSetActive() or VUIGP_GamepadMode.GetOverrideAllowLeftRightModifiers());
end

-- Override Left/Right Modifiers ----------------
function VUIGP_GamepadMode.SetOverrideAllowLeftRightModifiers(allowUsage)
	overrideAllowLeftRightModifiers = allowUsage;
	VUIGP_GamepadSharedUtility.InputBindingManager:AssumeCoreBindingsAreUsable(allowUsage);
end

function VUIGP_GamepadMode.GetOverrideAllowLeftRightModifiers()
	return overrideAllowLeftRightModifiers;
end

-- Misc Utilities -------------------------------
function VUIGP_GamepadMode.GetHudModifierUsesToggle()
	return not CVarCallbackRegistry:GetCVarValueBool("GamepadHudModifierUsesToggle");
end

function VUIGP_GamepadMode.ResetModifiers()
	VUIGP_GamepadMode.SetHUDBindingModifier(false);
	VUIGP_GamepadMode.SetTargetModifier(VUIGP_GamepadTargetingState.FRIENDLY, false);
	VUIGP_GamepadMode.SetTargetModifier(VUIGP_GamepadTargetingState.HOSTILE, false);
end

--[[
	Calls to the PingListener frame to fire an instant ping on press, or start a pending ping on hold
	isButtonDown: current press state of the bound button
]]
function VUIGP_GamepadMode.TogglePingSystem(down)
	if not VUIGP_InputUtil.IsGamepadUIEnabled() then
		return;
	end

	-- Cancel pending ping on down press.
	if (PingListenerFrame.pendingPingInfo) then
		if (down) then
			PingListenerFrame:TogglePingListener(false);
		end
	else
		PingListenerFrame:TogglePingListener(down);
	end
end

-- System Initialization ------------------------
local function SetUp()
	CVarCallbackRegistry:SetCVarCachable("GamepadHudModifierUsesToggle");
	CVarCallbackRegistry:SetCVarCachable("GamepadSwapTargetModifiers");
	CVarCallbackRegistry:SetCVarCachable("GamepadTargetingModifierVisualDelay");
	CVarCallbackRegistry:SetCVarCachable("GamepadTargetingMode");

	-- Reset modifiers whenever they get swapped, so they don't get stuck if one was currently held
	CVarCallbackRegistry:RegisterCallback("GamepadSwapTargetModifiers", VUIGP_GamepadMode.ResetModifiers);
	CVarCallbackRegistry:RegisterCallback("GamepadSwapFriendlyTargetActions", VUIGP_GamepadMode.ResetModifiers);
	CVarCallbackRegistry:RegisterCallback("GamepadSwapHostileTargetActions", VUIGP_GamepadMode.ResetModifiers);
end

EventUtil.ContinueOnVariablesLoaded(SetUp);
