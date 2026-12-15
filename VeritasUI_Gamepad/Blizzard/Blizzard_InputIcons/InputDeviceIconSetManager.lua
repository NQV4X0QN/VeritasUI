-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
local ACTIVE_INPUT_DEVICE_ICON_SET_UPDATED_EVENT = "ACTIVE_INPUT_DEVICE_ICON_SET_UPDATED";

local INPUT_DEVICE_ICON_SET_MANAGER_EVENTS =
{
	ACTIVE_INPUT_DEVICE_ICON_SET_UPDATED_EVENT,
};

VUIGP_InputDeviceIconSetManager = Mixin(CreateFrame("Frame"), CallbackRegistryMixin);

function VUIGP_InputDeviceIconSetManager:Init()
	self:GenerateCallbackEvents(INPUT_DEVICE_ICON_SET_MANAGER_EVENTS);
	CallbackRegistryMixin.OnLoad(self);

	VUIGP_InputUtil.RegisterInterfaceTransitionCallback(GenerateClosure(self.UpdateActiveInputDeviceIconSet, self));
	VUIGP_InputUtil.RegisterGamepadDeviceConnectedCallback(GenerateClosure(self.OnGamepadDeviceConnected, self));
	CVarCallbackRegistry:RegisterCallback("GamePadSingleActiveID", self.OnGamepadDeviceConnected, self);

	local interfaceStyle = VUIGP_InputUtil.GetCurrentInterfaceStyle();
	self:UpdateActiveInputDeviceIconSet(interfaceStyle);
end

function VUIGP_InputDeviceIconSetManager:UpdateActiveInputDeviceIconSet(interfaceMode)
	if (interfaceMode == Enum.InputDeviceInterfaceType.Gamepad) then
		local newIconSet = self:GetActiveGamepadDeviceIconSet();
		if newIconSet ~= self.activeInputDeviceIconSet then
			self.activeInputDeviceIconSet = newIconSet;
			self:TriggerEvent(ACTIVE_INPUT_DEVICE_ICON_SET_UPDATED_EVENT);
		end
	else
		self.activeInputDeviceIconSet = "Generic"
	end
end

function VUIGP_InputDeviceIconSetManager:GetActiveGamepadDeviceIconSet()
	local activeDeviceID = C_GamePad.GetActiveDeviceID();
	local mappedDevice = C_GamePad.GetDeviceMappedState(activeDeviceID);
	if (mappedDevice) then
		return mappedDevice.labelStyle;
	end
	return "Generic";
end

function VUIGP_InputDeviceIconSetManager:OnGamepadDeviceConnected()
	local interfaceMode = VUIGP_InputUtil.GetCurrentInterfaceStyle();
	if (interfaceMode == Enum.InputDeviceInterfaceType.Gamepad) then
		local activeGamepadDeviceIconSet = self:GetActiveGamepadDeviceIconSet();
		if (activeGamepadDeviceIconSet ~= self.activeInputDeviceIconSet) then
			self.activeInputDeviceIconSet = activeGamepadDeviceIconSet;
			self:TriggerEvent(ACTIVE_INPUT_DEVICE_ICON_SET_UPDATED_EVENT);
		end
	end
end

function VUIGP_InputDeviceIconSetManager:RegisterActiveInputDeviceIconSetUpdatedCallback(callback, owner, ...)
	self:RegisterCallback(ACTIVE_INPUT_DEVICE_ICON_SET_UPDATED_EVENT, callback, owner, ...);
end

function VUIGP_InputDeviceIconSetManager:GetActiveInputDeviceIconSet()
	return self.activeInputDeviceIconSet;
end

VUIGP_InputDeviceIconSetManager:Init();
